require_relative "support/golden_test_case"
require_relative "support/server_cases"

# この server の振る舞い: tool、DB に残る物、process としての動き。
class ServerTest < GoldenTestCase
  include Messages

  SERVER = "scripts/mcp_server.rb"

  compare_with("server", ServerCases.all) do |lines|
    Workspace.open(old_model: true) { |workspace| [workspace.run(SERVER, input: Messages.lines(lines)), workspace.database] }
  end

  # 動いている server に1行ずつ送り、1行ずつ受け取る。
  def talk(workspace)
    Open3.popen3(workspace.environment, *workspace.command(SERVER), chdir: workspace.directory) do |input, output, _errors, process|
      yield(->(message) { input.puts(JSON.generate(message)) || JSON.parse(Timeout.timeout(10) { output.gets }) }, process)
    ensure
      Process.kill("KILL", process.pid) if process.alive?
    end
  end

  %w[TERM INT].each do |signal|
    test "入力を待つ間にSIG#{signal}で終わる" do
      Workspace.open do |workspace|
        talk(workspace) do |ask, process|
          ask.(request("ping"))
          sleep 0.1
          Process.kill(signal, process.pid)
          assert_not_nil(process.join(5), "#{signal}の後も動いている")
          assert_equal(Signal.list[signal], process.value.termsig)
        end
      end
    end
  end

  test "1行ごとにすぐ答える" do
    Workspace.open do |workspace|
      talk(workspace) { |ask,| 3.times { |id| assert_equal(id, ask.(request("ping", id: id))["id"]) } }
    end
  end

  # Claude Desktop と Claude Code は、同じ DB の server を1つずつ起動する。
  test "2つのserverが同時に保存しても失わない" do
    Workspace.open do |workspace|
      inputs = %w[a b].map { |name| Messages.lines(Array.new(30) { |n| remember("同時の記憶 #{name}#{n}") }) }
      results = inputs.map { |input| Thread.new { workspace.run(SERVER, input: input) } }.map(&:value)
      assert_equal([30, 30], results.map { |result| result["output"].count { it.include?("stored") } }, results.to_s[0, 2_000])
      database = workspace.database
      assert_equal([60, 60, 60], %w[memories vectors fts].map { database[it].size })
    end
  end

  test "localeの無い環境でも同じ" do
    Workspace.open(environment: { "LANG" => nil, "LC_ALL" => "C" }, old_model: true) do |workspace|
      golden = JSON.parse(File.read(File.join(__dir__, "golden_server.json"))).fetch("store characters")
      assert_same_result(golden, [workspace.run(SERVER, input: Messages.lines(ServerCases.all.fetch("store characters"))), workspace.database])
    end
  end
end
