require_relative "messages"

# この server の振る舞い: 3つの tool と、DB に残る物。
# 名前 => 送る行
module ServerCases
  extend Messages
  include Messages

  module_function

  def all
    {
      "session" => [
        request("initialize", { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test", "version" => "0" } }),
        { "jsonrpc" => "2.0", "method" => "notifications/initialized" },
        request("tools/list", {}, id: "list-1"), request("ping", id: 2), stats.merge("id" => 3)
      ],
      "store" => [
        remember("RubyのブロックはProcとlambdaの違いを理解することが重要です"),
        remember("Ruby and SQLite store memories in vectors", project: "app", tags: %w[ruby 記憶]), remember("tagは空", tags: []),
        remember("Ruby and SQLite store memories in vectors", project: "another"), stats
      ],
      "store characters" => [
        "", " ", "\n", "改\n行\r\n\tタブ", "絵文字 😀👨‍👩‍👧 𠮷 e\u0301 ｶﾞ", "\u0001\u2028\u007f </script> \\u0041 \"引用\"", "<s> [MASK] <mask> </s>",
        "見て https://example.com/a?b=c 「括弧」【太い】（丸）[角]{波}<山>", "a I x9 _y the THE The Ruby ruby RUBY"
      ].map { remember(it) } + [stats],
      # 同じ回数の語の並びは CRuby では OS の qsort_r で決まるので、回数に差のある文にする。
      "store counted keywords" => [remember((1..7).flat_map { |count| ["w#{"abcdefg"[count - 1]}#{count}"] * count }.join(" ")), remember("検索の検索と、検索の保存と保存。" * 3)],
      "store a long memory" => [remember(LONG), stats],
      "store a null character" => [remember("前\u0000後"), stats],
      "delete" => [remember("消す記憶その一"), remember("残す記憶その二"), delete({ "id" => 1 }), delete({ "id" => 1 }), delete({ "id" => 99 }), delete({ "id" => -1 }), delete({ "id" => 0 }), stats, remember("消す記憶その一"), stats],
      "delete numbers" => [delete({ "id" => 9_223_372_036_854_775_807 }), delete({ "id" => 9_223_372_036_854_775_808 }), delete({ "id" => 99_999_999_999_999_999_999_999 }), stats],
      "stats by source" => [store({ "content" => "一", "source" => "obsidian" }), store({ "content" => "二", "source" => "claude_code" }), store({ "content" => "三", "source" => "obsidian" }), store({ "content" => "四", "source" => "" }), stats]
    }
  end
end
