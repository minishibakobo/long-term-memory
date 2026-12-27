# 標準入力の文の列 (JSON) を、token の列と2種類の vector にして書き出す。PicoRuby で動かす。
require "json"
require "ruri_embedding"

embeddings = %w[token_embeddings sentence_embedding].map { |output| RuriEmbedding.new(output: output) }
puts JSON.generate(JSON.parse($stdin.read).map { |text| [embeddings.first.tokenize(text), *embeddings.map { |embedding| [embedding.embed(text).pack("e*")].pack("m0") }] })
