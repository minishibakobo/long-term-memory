require "test/unit"
require_relative "started_server"

# start_mcp.sh で起動し、MCP の client と同じ話し方で、保存から削除まで通す。
class TestStart < Test::Unit::TestCase
  include StartedServer

  def results(replies) = replies.map { |reply| [reply.dig("result", "isError"), JSON.parse(reply.dig("result", "content", 0, "text"))] }

  def test_store_stats_and_delete_from_any_directory
    memory = { content: "Rubyの記憶", source: "claude_desktop", tags: ["ruby"] }
    replies, errors, status = converse([
      request("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "0" } }),
      { jsonrpc: "2.0", method: "notifications/initialized" },
      request("tools/list"),
      tool("long_term_memory_store", memory), tool("long_term_memory_store", memory),
      tool("long_term_memory_store", { content: "別の記憶", source: "obsidian" }),
      tool("long_term_memory_delete", { id: 1 }), tool("long_term_memory_stats", {})
    ])
    assert_equal ["", 0], [errors, status.exitstatus]
    assert_equal({ "name" => "long-term-memory", "version" => "1.0.0" }, replies[0].dig("result", "serverInfo"))
    assert_equal %w[long_term_memory_store long_term_memory_delete long_term_memory_stats], replies[1].dig("result", "tools").map { |tool| tool["name"] }
    *writes, stats = results(replies.drop(2))
    assert_equal [[false, { "id" => 1, "status" => "stored" }], [false, { "id" => 1, "status" => "stored" }], [false, { "id" => 2, "status" => "stored" }], [false, { "id" => 1, "status" => "deleted" }]], writes
    assert_equal [1, { "obsidian" => 1 }], stats[1].values_at("total", "by_source")
  end

  def test_unknown_and_missing_arguments_are_refused
    replies, = converse([tool("long_term_memory_store", { content: "a", source: "b", tag: ["x"] }), tool("long_term_memory_store", { content: "a" }), tool("long_term_memory_stats", {})])
    assert_equal [true, true, false], replies.map { |reply| reply.dig("result", "isError") }
    assert_equal 0, JSON.parse(replies[2].dig("result", "content", 0, "text"))["total"]
  end

  def test_without_picoruby
    replies, errors, status = converse([request("ping")], built: false)
    assert_equal [[], "ERROR: PicoRuby is not built. Run: rake runtime\n", 1], [replies, errors, status.exitstatus]
  end
end
