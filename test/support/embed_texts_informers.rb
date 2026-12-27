# embed_texts.rb と同じ事を informers gem で行う。CRuby で記録する時だけ使う。
require "json"
require "informers"

pipeline = Informers.pipeline("feature-extraction", "mochiya98/ruri-v3-310m-onnx")
tokenizer = pipeline.instance_variable_get(:@tokenizer)
puts JSON.generate(JSON.parse($stdin.read).map { |text|
  vectors = [
    pipeline.(text, model_output: "token_embeddings", pooling: "mean", normalize: true),
    pipeline.(text, model_output: "sentence_embedding", normalize: true)
  ]
  [tokenizer.(text, truncation: true)[:input_ids].first, *vectors.map { [it.flatten.pack("e*")].pack("m0") }]
})
