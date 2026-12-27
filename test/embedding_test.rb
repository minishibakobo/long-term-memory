require_relative "support/embedding_cases"
require_relative "support/fake_hub"
require_relative "support/golden_test_case"

# lib/embedder.rb: ruri-v3 の文の区切りと vector が、informers で動いていた時の記録と同じか。
# model の選び方は test_embedder.rb、本物の model との比較は model_check.rb で見る。
class EmbeddingTest < GoldenTestCase
  EMBED = File.join(Workspace::ROOT, "test/support/embed_texts.rb")
  GOLDEN = JSON.parse(File.read(File.join(__dir__, "golden_embedding.json"))).freeze
  # 右の空白を取る token と、単語だけを切り出す token。本物の ruri-v3 と EmbeddingGemma 2 には無いので、扱わない。
  NOT_USED = %w[単語だけ切り出すtoken 右の空白を取るtoken 重なるtoken].freeze
  TEXTS = EmbeddingCases::TEXTS.except(*NOT_USED).freeze

  def self.startup
    Workspace.open(old_model: true) do |workspace|
      result = workspace.run(EMBED, input: JSON.generate(TEXTS.values))
      raise result["errors"].join("\n") unless result["status"].zero?
      @@embedded = TEXTS.keys.zip(JSON.parse(result["output"].last)).to_h
    end
  end

  test "記録と組の名前がそろっている" do
    assert_equal(GOLDEN.keys, EmbeddingCases::TEXTS.keys)
    assert_equal([], NOT_USED - GOLDEN.keys)
  end

  TEXTS.each_key do |name|
    test("記録と同じ: #{name}") { assert_same_result(GOLDEN.fetch(name).first(2), @@embedded.fetch(name)) }
  end

  test "違う文は違うvectorになる" do
    japanese, english = @@embedded.values_at("日本語", "英語")
    assert_operator(cosine(japanese[1], english[1]), :<, 0.99)
  end
end

# model の file を取る所。本物の Hugging Face と同じく、TLS で、別の host へ転送される。
class DownloadTest < GoldenTestCase
  URL = "/owner/model/resolve/commit/model.onnx".freeze
  BODY = ("model" * 50_000).freeze
  CODE = <<~RUBY.freeze
    $LOAD_PATH.unshift("lib")
    require "embedder"
    Embedder.new.send(:download, "https://huggingface.co#{URL}", "model.onnx", ARGV[0])
  RUBY

  def download(body, digest: Digest::SHA256.hexdigest(BODY))
    hub = FakeHub.new(body == :missing ? {} : { URL => body })
    Workspace.open do |workspace|
      workspace.write("download.rb", CODE)
      result = workspace.run("download.rb", digest, environment: hub.environment)
      left = Dir.glob("model.onnx*", base: workspace.directory).to_h { [it, File.binread(File.join(workspace.directory, it))] }
      return [result, left, hub.requests]
    end
  ensure
    hub&.close
  end

  test "転送の先から取る" do
    result, left, requests = download(BODY)
    assert_equal([0, ["downloading https://huggingface.co#{URL}"]], result.values_at("status", "errors"))
    assert_equal({ "model.onnx" => BODY }, left)
    assert_equal(["huggingface.co#{URL}", "store.example#{URL}"], requests)
  end

  test "無い、途中で切れた、中身の違うfileは残さない" do
    { missing: /returned HTTP 404/, nil => /./, "other" => /is not the expected file/ }.each do |body, message|
      result, left, = download(body)
      assert_equal([1, {}], [result["status"], left], body.inspect)
      assert_match(message, result["errors"].drop(1).join("\n"))
    end
  end
end
