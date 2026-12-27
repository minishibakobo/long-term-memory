Gem::Specification.new do |spec|
  spec.name = "ruri_embedding"
  spec.version = "0.1.0"
  spec.summary = "Text embeddings of ruri-v3-310m-onnx, without a native tokenizer"
  spec.authors = ["minishibakobo"]
  spec.license = "MIT"
  spec.files = %w[lib/ruri_embedding.rb lib/ruri_embedding/model_files.rb lib/ruri_embedding/unigram_tokenizer.rb]
  spec.add_dependency "onnxruntime", "~> 0.11.9"
end
