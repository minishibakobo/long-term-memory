require_relative "support/golden_test_case"
require_relative "support/sdk_cases"

# 公式の SDK (mcp gem) が、PicoRuby でも CRuby と同じに動くか。
class SdkTest < GoldenTestCase
  compare_with("sdk", SdkCases.all) do |lines|
    Workspace.open { |workspace| workspace.run("scripts/mcp_server.rb", input: Messages.lines(lines)) }
  end

  test "PicoRubyで動いている" do
    Workspace.open { |workspace| assert_equal(["mruby"], workspace.run("-e", "puts RUBY_ENGINE")["output"]) }
  end
end
