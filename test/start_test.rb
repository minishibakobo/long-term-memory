require_relative "support/golden_test_case"
require_relative "support/messages"

# scripts/start_mcp.sh: Claude Desktop と同じく repo の外から起動する。
class StartTest < GoldenTestCase
  include Messages

  def start(workspace)
    workspace.execute(["/bin/bash", File.join(workspace.directory, "scripts/start_mcp.sh")], input: Messages.lines([request("ping"), remember("起動の確認")]), chdir: "/")
  end

  test "どのdirectoryからでも起動し、repoのDBに保存する" do
    Workspace.open do |workspace|
      result = start(workspace)
      assert_equal([0, 2, []], [result["status"], result["output"].size, result["errors"]])
      assert_equal(["起動の確認"], workspace.database["memories"].map { it["content"] })
    end
  end

  test "PicoRubyが無ければ作り方を示して起動しない" do
    Workspace.open(built: false) do |workspace|
      assert_equal([1, [], ["ERROR: PicoRuby is not built. Run: rake runtime"]], start(workspace).values_at("status", "output", "errors"))
    end
  end
end
