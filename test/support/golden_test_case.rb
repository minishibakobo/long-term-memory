Encoding.default_external = Encoding::UTF_8
require "test/unit"
require_relative "workspace"

# CRuby と informers で動いていた時の記録 (test/golden_*.json) と、PicoRuby の結果を比べる test の土台。
class GoldenTestCase < Test::Unit::TestCase
  # 同じ文の vector とみなす cosine 類似度の下限。
  SAME = 0.999999

  def self.compare_with(kind, cases, &actual)
    raise ArgumentError, "no cases for #{kind}" if cases.empty?
    golden = JSON.parse(File.read(File.join(__dir__, "../golden_#{kind}.json")))
    test("golden_#{kind}.jsonと組の名前がそろっている") { assert_equal(golden.keys, cases.keys) }
    cases.each do |name, value|
      test("記録と同じ: #{name}") { assert_same_result(golden.fetch(name), instance_exec(value, &actual)) }
    end
  end

  # vector は cosine 類似度で、ほかは完全に一致するかで比べる。
  def assert_same_result(expected, actual)
    vectors, others = [expected, actual].map { take_vectors(it) }.transpose
    assert_equal(*others)
    assert_equal(*vectors.map(&:size))
    vectors.transpose.each_with_index { |pair, index| assert_operator(cosine(*pair), :>=, SAME, "vector #{index}") }
  end

  def cosine(*packed)
    a, b = packed.map { it.unpack1("m0").unpack("e*") }
    a.zip(b).sum { |x, y| x * y } / Math.sqrt(a.sum { it * it } * b.sum { it * it })
  end

  private

  # 値から vector (768個の float の base64) を抜き、[vector の列, 残り] を返す。
  def take_vectors(value)
    vectors = []
    rest = replace(value) { |text| text.size == 4096 && text.match?(%r{\A[A-Za-z0-9+/]+\z}) ? vectors.push(text) && "<vector>" : text }
    [vectors, rest]
  end

  def replace(value, &)
    case value
    when Hash then value.transform_values { replace(it, &) }
    when Array then value.map { replace(it, &) }
    when String then yield(value)
    else value
    end
  end
end
