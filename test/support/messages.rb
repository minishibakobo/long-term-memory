require "json"

# MCP の client が送る message。
module Messages
  LONG = "長い記憶 0123456789 🗂\n" * 3_000

  module_function

  def request(method, params = nil, id: 1)
    { "jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params }.compact
  end

  def tool(name, arguments, **rest) = request("tools/call", { "name" => name, "arguments" => arguments }.merge(rest))

  def store(arguments) = tool("long_term_memory_store", arguments)

  def delete(arguments) = tool("long_term_memory_delete", arguments)

  def stats(arguments = {}) = tool("long_term_memory_stats", arguments)

  def remember(content, **rest) = store({ "content" => content, "source" => "claude_desktop" }.merge(rest.transform_keys(&:to_s)))

  # 1行に1つの message。文字列はそのまま送る。
  def lines(messages) = messages.map { |message| "#{message.is_a?(String) ? message : JSON.generate(message)}\n".b }.join
end
