require_relative "messages"

# mcp gem の振る舞い。PicoRuby でも CRuby と同じかを見る。gem の中身の正しさは gem の test に任せる。
# 名前 => 送る行
module SdkCases
  extend Messages
  include Messages

  module_function

  def all = { "handshake" => handshake, "methods" => methods_of_mcp, "malformed lines" => malformed, "arguments of tools" => arguments }

  def handshake
    with = ->(version) { request("initialize", { "protocolVersion" => version, "capabilities" => {}, "clientInfo" => { "name" => "test", "version" => "0" } }) }
    [request("initialize"), request("initialize", {}), with.("2099-01-01"), with.("2025-06-18")]
  end

  def methods_of_mcp
    [
      *%w[prompts/list resources/list resources/templates/list].map { request(it) },
      request("tools/list", { "cursor" => "x" }), request("tools/list", []),
      request("resources/read", { "uri" => "x://y" }), request("prompts/get", { "name" => "p" }),
      request("resources/subscribe", { "uri" => "x://y" }), request("resources/unsubscribe", { "uri" => "x://y" }),
      request("completion/complete", {}), request("elicitation/create", {}),
      request("logging/setLevel", { "level" => "info" }), request("logging/setLevel", { "level" => "loud" }), request("logging/setLevel"),
      request("notifications/progress", {}), request("notifications/cancelled", {}),
      *%w[notifications/initialized notifications/cancelled notifications/progress tools/list nothing].map { { "jsonrpc" => "2.0", "method" => it } },
      request("Ping"), request(""), request("server/discover"), request("ping")
    ]
  end

  def malformed
    [
      "{", "", "   ", "nonsense", "{\"a\":1} x", "\"\\ud800\"", "\xFF\xFE", "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"\xFF\"}",
      "1", "null", "\"text\"", "{}", "[]", "[{}]", [1, request("ping")],
      *["abc-1_X", "a b", "", 1.5, true, [], {}, 12_345_678_901_234_567_890, -1, "日本語"].map { request("ping", id: it) }, '{"jsonrpc":"2.0","id":null,"method":"ping"}',
      { "id" => 1, "method" => "ping" }, { "jsonrpc" => "1.0", "id" => 1, "method" => "ping" }, { "jsonrpc" => 2.0, "id" => 1, "method" => "ping" },
      request("rpc.x"), { "jsonrpc" => "2.0", "id" => 1 }, { "jsonrpc" => "2.0", "id" => 1, "method" => 3 },
      request("ping", "text"), request("ping", 1), request("ping", [1]), request("tools/call"), request("tools/call", []), request("tools/call", {}),
      [request("ping", id: 1), request("ping", id: 2)], [request("ping")], [request("ping"), { "jsonrpc" => "2.0", "method" => "ping" }], [{ "jsonrpc" => "2.0", "method" => "ping" }],
      "  #{JSON.generate(request("ping"))}\t\r", "{\"jsonrpc\" : \"2.0\",\t\"id\":1, \"method\":\"pi\\u006eg\"}", '{"jsonrpc":"2.0","id":1,"id":2,"method":"ping"}',
      request("ping")
    ]
  end

  def arguments
    memory = { "content" => "c", "source" => "s" }
    [
      tool("long_term_memory_stats", {}, "_meta" => { "progressToken" => "t" }), stats("limit" => 1), stats([]), stats("text"), stats(nil), stats(false),
      tool("nothing", {}), tool(nil, {}), tool("Long_term_memory_stats", {}),
      store({}), store({ "content" => "c" }), store({ "source" => "s" }), store(nil), store([]), store("content source"), tool("long_term_memory_store", nil, "_meta" => { "progressToken" => 1 }),
      store(memory.merge("wip" => true)), store({ "content" => 1, "source" => 2 }), store({ "content" => nil, "source" => nil }),
      store(memory.merge("tags" => "x")), store(memory.merge("tags" => [1, "a", nil])), store(memory.merge("project" => 1)), store(memory.merge("tags" => { "a" => 1 })),
      delete({}), delete(nil), delete({ "id" => "1" }), delete({ "id" => 1.5 }), delete({ "id" => nil }), delete({ "id" => [1] }), delete({ "id" => true }), delete({ "id" => 1.0 }),
      stats
    ]
  end
end
