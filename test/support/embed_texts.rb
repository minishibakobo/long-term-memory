# 標準入力の文の列 (JSON) を、token の列と vector にして書き出す。PicoRuby で動かす。
$LOAD_PATH.unshift("lib")
require "json"
require "embedder"

embedder = Embedder.new
embedder.embed("")
tokenizer = embedder.instance_variable_get(:@tokenizer)
puts JSON.generate(JSON.parse($stdin.read).map { |text| [tokenizer.encode(text), [embedder.embed(text).pack("e*")].pack("m0")] })
