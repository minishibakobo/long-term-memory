require_relative "support/embedding_cases"
require_relative "support/fake_hub"
require_relative "support/golden_test_case"

# embedding/: 文の区切りと vector が informers と同じか。
class EmbeddingTest < GoldenTestCase
  EMBED = File.join(Workspace::ROOT, "test/support/embed_texts.rb")

  def self.startup
    Workspace.open do |workspace|
      result = workspace.run(EMBED, input: JSON.generate(EmbeddingCases::TEXTS.values))
      raise result["errors"].join("\n") unless result["status"].zero?
      @@embedded = EmbeddingCases::TEXTS.keys.zip(JSON.parse(result["output"].last)).to_h
    end
  end

  compare_with("embedding", EmbeddingCases::TEXTS.to_h { |name, _| [name, name] }) { |name| @@embedded.fetch(name) }

  test "違う文は違うvectorになる" do
    japanese, english = @@embedded.values_at("日本語", "英語")
    assert_operator(cosine(japanese[1], english[1]), :<, 0.99)
    assert_operator(cosine(japanese[1], japanese[2]), :<, 0.99)
  end
end

# model の file を取る所。
class ModelFilesTest < GoldenTestCase
  MODEL = "/#{FixtureModel::NAME}/resolve/main/".freeze
  NEEDED = FixtureModel.files.reject { |name, _| name == "config.json" }.transform_keys { "#{MODEL}#{it}" }.freeze
  CODE = %(require "ruri_embedding"; p RuriEmbedding.new.tokenize("日本語"))

  # model の無い cache で始め、結果と、cache に残った file の名前を返す。
  def embed_with(files, runs: 1)
    hub = FakeHub.new(files)
    Workspace.open(model: false) do |workspace|
      results = Array.new(runs) { workspace.run("-e", CODE, environment: hub.environment) }
      cache = File.join(workspace.environment["XDG_CACHE_HOME"], "informers", FixtureModel::NAME)
      kept = Dir.glob("**/*", base: cache).select { File.file?(File.join(cache, it)) }
      return [results, kept.sort, hub.requests]
    end
  ensure
    hub&.close
  end

  test "無いfileだけをinformersと同じ場所に取り、次は取らない" do
    results, kept, requests = embed_with(NEEDED, runs: 2)
    assert_equal([["[1, 300, 265, 2]"]] * 2, results.map { it["output"] }, results.first["errors"].join("\n"))
    assert_equal(NEEDED.keys.map { it.delete_prefix(MODEL) }.sort, kept)
    assert_equal(NEEDED.keys.flat_map { ["huggingface.co#{it}", "store.example#{it}"] }.sort, requests.sort)
    assert_equal([], results.last["errors"])
  end

  test "取れなければ理由を示して止まり、半端なfileを残さない" do
    [NEEDED.except("#{MODEL}tokenizer.json"), NEEDED.merge("#{MODEL}tokenizer.json" => nil)].each do |files|
      (result,), kept, = embed_with(files)
      assert_equal(1, result["status"])
      assert_match(%r{could not download https://huggingface.co#{MODEL}tokenizer.json}, result["errors"].join("\n"))
      assert_equal(["tokenizer_config.json"], kept)
    end
  end
end

# 設定の違う model。
class ModelSettingsTest < GoldenTestCase
  test "長さの上限が桁外れに大きければ切らない" do
    Workspace.open do |workspace|
      config = { "model_max_length" => 1_000_000_000_000_000_019_884_624_838_656 }
      File.write(File.join(workspace.environment["XDG_CACHE_HOME"], "informers", FixtureModel::NAME, "tokenizer_config.json"), JSON.generate(config))
      assert_equal(["2002"], workspace.run("-e", %(require "ruri_embedding"; puts RuriEmbedding.new.tokenize("a" * 2_000).size))["output"])
    end
  end
end

# 扱えない tokenizer.json を、違う列を返さずに断る。
class UnsupportedTokenizerTest < GoldenTestCase
  metaspace = FixtureModel.tokenizer["pre_tokenizer"]
  {
    "BPE" => { "model" => { "type" => "BPE" } }, "normalizer" => { "normalizer" => { "type" => "NFKC" } },
    "空白を足すMetaspace" => { "pre_tokenizer" => metaspace.merge("prepend_scheme" => "always") },
    "空白で分けるMetaspace" => { "pre_tokenizer" => metaspace.merge("split" => true) },
    "ほかのpost_processor" => { "post_processor" => { "type" => "ByteLevel" } }
  }.each do |name, change|
    test("#{name}を断る") do
      Workspace.open do |workspace|
        File.write(File.join(workspace.environment["XDG_CACHE_HOME"], "informers", FixtureModel::NAME, "tokenizer.json"), JSON.generate(FixtureModel.tokenizer.merge(change)))
        result = workspace.run("-e", ModelFilesTest::CODE)
        assert_equal(1, result["status"])
        assert_match(/tokenizer.json has an unsupported #{change.keys.first}/, result["errors"].join("\n"))
      end
    end
  end
end
