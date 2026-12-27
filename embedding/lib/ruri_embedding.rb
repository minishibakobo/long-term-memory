require "json"
require "onnxruntime"
require_relative "ruri_embedding/model_files"
require_relative "ruri_embedding/unigram_tokenizer"

# mochiya98/ruri-v3-310m-onnx で、文を 768 次元の正規化した vector にする。
#
#   RuriEmbedding.new.embed("文")                                  # token_embeddings の平均
#   RuriEmbedding.new(output: "sentence_embedding").embed("文")    # model が出す文の vector
class RuriEmbedding
  VECTOR_SIZE = 768
  MODEL = "mochiya98/ruri-v3-310m-onnx".freeze
  OUTPUTS = %w[token_embeddings sentence_embedding].freeze

  def initialize(model: MODEL, output: "token_embeddings")
    raise ArgumentError, "unknown output: #{output}" unless OUTPUTS.include?(output)
    @output = output
    files = ModelFiles.new(model)
    config = JSON.parse(File.read(files.path("tokenizer_config.json"), encoding: "UTF-8"))
    definition = JSON.parse(File.read(files.path("tokenizer.json"), encoding: "UTF-8"))
    @tokenizer = UnigramTokenizer.new(definition, max_length: config["model_max_length"])
    @session = OnnxRuntime::InferenceSession.new(files.path("onnx/model_quantized.onnx"), log_severity_level: 4)
  end

  def tokenize(text) = @tokenizer.encode(text)

  def embed(text)
    ids = tokenize(text)
    value = @session.run([@output], { input_ids: [ids], attention_mask: [Array.new(ids.size, 1)] }, output_type: :ort_value).first
    size = value.shape.inject(:*)
    normalize(mean(value.data_ptr.read_array_of_float(size), value.shape.last))
  end

  private

  # 行 (token) ごとに width 個ずつ並んだ数の、列ごとの平均。sentence_embedding は1行なので、そのままの値になる。
  # 長い文では数十万個になるので、block を使わずに回す。
  def mean(values, width)
    rows = values.size / width
    Array.new(width) do |column|
      sum = 0.0
      index = column
      while index < values.size
        sum += values[index]
        index += width
      end
      sum / rows
    end
  end

  def normalize(vector)
    norm = Math.sqrt(vector.sum { |value| value * value })
    vector.map { |value| value / norm }
  end
end
