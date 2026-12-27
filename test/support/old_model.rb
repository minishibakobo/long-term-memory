# 記録 (golden_*.json) を取った時の条件を、PicoRuby の program に -r で足す。
require "json"
require File.expand_path("lib/embedder")

class Embedder
  # 新しい DB でも ruri-v3 を使う。
  remove_const :DEFAULT
  DEFAULT = LEGACY
end

# 記録は、語の点数を64bitで持つ tokenizer.json で取った。tokenizer.model の点数は32bitなので、
# 偽の model のわざと作った同点では、丸めで答えが変わる。本物の model では、2つの点数は同じ。
module OldModel
  def initialize(path, **)
    super
    scores = File.join(File.dirname(path), "scores.json")
    return unless File.exist?(scores)
    @scores = JSON.parse(File.read(scores))
    @unknown_score = @scores.min - SentencePiece::UNKNOWN_PENALTY
  end

  # 偽の model は512 token で切り、<mask> の左の空白を取る。本物は、どちらも違う。
  def encode(text) = super(text.gsub(/[[:space:]]+<mask>/, "<mask>"), limit: 512)
end
SentencePiece.prepend(OldModel)
