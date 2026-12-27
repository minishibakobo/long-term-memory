require "fileutils"
require "json"

# mochiya98/ruri-v3-310m-onnx と同じ形の小さな model。tokenizer.json の部品の種類、ONNX の入出力の名前と型、次元が同じ。
# 語彙は CORPUS に出る語だけ、重みは式で決まる数で、意味は持たない。
module FixtureModel
  NAME = "mochiya98/ruri-v3-310m-onnx".freeze
  MAX_LENGTH = 512
  WIDTH = 768
  INNER = 16
  CORPUS = [
    "日本語の長い文を、短い語に区切って番号の列にする。記憶を保存して検索する。東京都の天気は晴れです。",
    "The quick brown fox jumps over the lazy dog. Ruby and SQLite store memories in vectors.",
    "コンピュータサイエンスとメタプログラミング、ブロックとクロージャの違い。0123456789 ()[]{}<>!?-_/:\"'",
    "改行\nタブ\t空白  全角　空白 😀🎉"
  ].freeze
  SPECIAL = %w[<unk> <s> </s> <mask> <pad> <sep> <cls>].freeze

  module_function

  # cache の directory の下に、informers gem と同じ配置で書く。
  def write(cache)
    directory = File.join(cache, "informers", NAME)
    files.each do |name, content|
      path = File.join(directory, name)
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, content)
    end
    directory
  end

  def files
    @files ||= {
      "config.json" => JSON.generate("model_type" => "modernbert"),
      "tokenizer_config.json" => JSON.generate("model_max_length" => MAX_LENGTH, "tokenizer_class" => "PreTrainedTokenizer"),
      "tokenizer.json" => JSON.generate(tokenizer),
      "onnx/model_quantized.onnx" => onnx(vocabulary.size + 4)
    }
  end

  def tokenizer
    added = SPECIAL.each_with_index.map { |content, id| added_token(id, content, "special" => true, "lstrip" => content == "<mask>") }
    size = vocabulary.size
    added << added_token(size, "[単語]", "single_word" => true, "normalized" => true)
    added << added_token(size + 1, "[右]", "rstrip" => true)
    added << added_token(size + 2, "[右]左", "normalized" => true)
    added << added_token(size + 3, "[単語]録", "normalized" => true)
    {
      "version" => "1.0", "truncation" => nil, "padding" => nil, "added_tokens" => added, "normalizer" => nil,
      "pre_tokenizer" => { "type" => "Metaspace", "replacement" => "▁", "prepend_scheme" => "never", "split" => false },
      "post_processor" => {
        "type" => "TemplateProcessing",
        "single" => [special_token("<s>"), { "Sequence" => { "id" => "A", "type_id" => 0 } }, special_token("</s>")],
        "pair" => [special_token("<s>"), { "Sequence" => { "id" => "A", "type_id" => 0 } }, special_token("</s>"), { "Sequence" => { "id" => "B", "type_id" => 1 } }],
        "special_tokens" => { "<s>" => { "id" => "<s>", "ids" => [1], "tokens" => ["<s>"] }, "</s>" => { "id" => "</s>", "ids" => [2], "tokens" => ["</s>"] } }
      },
      "decoder" => nil,
      "model" => { "type" => "Unigram", "unk_id" => 0, "vocab" => vocabulary, "byte_fallback" => true }
    }
  end

  def added_token(id, content, flags)
    { "id" => id, "content" => content, "single_word" => false, "lstrip" => false, "rstrip" => false, "normalized" => false, "special" => false }.merge(flags)
  end

  def special_token(name) = { "SpecialToken" => { "id" => name, "type_id" => 0 } }

  # 5文字までの語を間引いて並べる。score は粗い段にして同点を作る。
  def vocabulary
    @vocabulary ||= begin
      pieces = CORPUS.flat_map do |text|
        chars = text.tr(" ", "▁").chars
        (1..5).flat_map { |size| chars.each_cons(size).map(&:join) }
      end
      kept = pieces.uniq.select { |piece| piece.size == 1 || (piece.sum % 3).zero? }
      control = [*SPECIAL, *(0..255).map { format("<0x%02X>", it) }].map { [it, 0.0] }
      control + kept.map { |piece| [piece, -((piece.sum % 17) / 2.0) - 3 - (piece.size * 0.7)] }
    end
  end

  # token_embeddings[i] = tanh((語の vector の i までの和) * 重み)、sentence_embedding はその最大値。
  def onnx(tokens)
    floats = ->(count, seed) { Array.new(count) { |n| Math.sin((n + 1) * seed) }.pack("e*") }
    graph = Proto.message do |g|
      g.bytes 1, node(%w[embedding input_ids], %w[words], "Gather")
      g.bytes 1, node(%w[words one], %w[running], "CumSum")
      g.bytes 1, node(%w[running weight], %w[projected], "MatMul")
      g.bytes 1, node(%w[projected], %w[shaped], "Tanh")
      g.bytes 1, node(%w[attention_mask], %w[mask], "Cast", attribute("to", 1))
      g.bytes 1, node(%w[mask last], %w[mask_column], "Unsqueeze")
      g.bytes 1, node(%w[shaped mask_column], %w[token_embeddings], "Mul")
      g.bytes 1, node(%w[token_embeddings axis], %w[sentence_embedding], "ReduceMax", attribute("keepdims", 0))
      g.bytes 2, "fixture"
      g.bytes 5, tensor("embedding", 1, [tokens, INNER], floats.(tokens * INNER, 1.7))
      g.bytes 5, tensor("weight", 1, [INNER, WIDTH], floats.(INNER * WIDTH, 0.9))
      g.bytes 5, tensor("one", 7, [], [1].pack("q<"))
      g.bytes 5, tensor("axis", 7, [1], [1].pack("q<"))
      g.bytes 5, tensor("last", 7, [1], [2].pack("q<"))
      %w[input_ids attention_mask].each { |name| g.bytes 11, value(name, 7, %w[batch tokens]) }
      g.bytes 12, value("token_embeddings", 1, ["batch", "tokens", WIDTH])
      g.bytes 12, value("sentence_embedding", 1, ["batch", WIDTH])
    end
    Proto.message do |m|
      m.varint 1, 8
      m.bytes 7, graph
      m.bytes(8, Proto.message { |opset| opset.varint 2, 18 })
    end
  end

  def node(inputs, outputs, operator, *attributes)
    Proto.message do |n|
      inputs.each { n.bytes 1, it }
      outputs.each { n.bytes 2, it }
      n.bytes 4, operator
      attributes.each { n.bytes 5, it }
    end
  end

  def attribute(name, integer)
    Proto.message do |a|
      a.bytes 1, name
      a.varint 3, integer
      a.varint 20, 2
    end
  end

  def tensor(name, type, dimensions, data)
    Proto.message do |t|
      dimensions.each { t.varint 1, it }
      t.varint 2, type
      t.bytes 8, name
      t.bytes 9, data
    end
  end

  def value(name, type, dimensions)
    shape = Proto.message do |s|
      dimensions.each { |size| s.bytes(1, Proto.message { |d| size.is_a?(String) ? d.bytes(2, size) : d.varint(1, size) }) }
    end
    tensor_type = Proto.message do |t|
      t.varint 1, type
      t.bytes 2, shape
    end
    Proto.message do |v|
      v.bytes 1, name
      v.bytes(2, Proto.message { |t| t.bytes 1, tensor_type })
    end
  end

  # Protocol Buffers の書き手。ONNX の file に要る2種類だけ。
  class Proto
    def self.message = new.tap { yield it }.data

    attr_reader :data

    def initialize
      @data = +"".b
    end

    def varint(field, value) = @data << encode(field << 3) << encode(value)

    def bytes(field, value) = @data << encode((field << 3) | 2) << encode(value.bytesize) << value.b

    private

    def encode(value)
      bytes = []
      while value > 127
        bytes << ((value & 127) | 128)
        value >>= 7
      end
      [*bytes, value].pack("C*")
    end
  end
end
