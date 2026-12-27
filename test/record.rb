# PicoRuby に置き換える前の code (commit 2d168b5) を CRuby と informers で動かし、返す物を記録する。
# PicoRuby 版の test がこれと比べる。
#
#   git worktree add <directory> 2d168b5
#   BUNDLE_GEMFILE=<mcp 1.15.0 と informers 1.2.1 と sqlite-vec と sqlite3 の Gemfile> bundle exec ruby test/record.rb <directory> [組の種類...]
#
# server の組は、当時の mcp 0.10.0 で動かした応答とも同じ。違うのは、mcp 1.15.0 が tools/list の inputSchema に足す $schema だけ。
# scripts の組は、<directory> の lib/memory_store.rb の search を今の物に替えて記録した。元の search は、
# sqlite-vec に無い <-> を使うのでベクトル検索が働かず、記号のあるクエリでは全文検索も働かない。
Encoding.default_external = Encoding::UTF_8
require_relative "support/embedding_cases"
require_relative "support/script_cases"
require_relative "support/sdk_cases"
require_relative "support/server_cases"
require_relative "support/workspace"

source, *kinds = ARGV
ruby = [RbConfig.ruby, "-rbundler/setup"]
bundle = { "BUNDLE_GEMFILE" => ENV.fetch("BUNDLE_GEMFILE"), "RUBYOPT" => ENV.fetch("RUBYOPT", nil) }
open = ->(&block) { Workspace.open(source: source, ruby: ruby, environment: bundle, &block) }
serve = ->(lines) { open.() { |workspace| workspace.run("scripts/mcp_server.rb", input: Messages.lines(lines)) } }

records = {
  "sdk" => -> { SdkCases.all.transform_values(&serve) },
  "server" => -> { ServerCases.all.transform_values { |lines| open.() { |workspace| [workspace.run("scripts/mcp_server.rb", input: Messages.lines(lines)), workspace.database] } } },
  "scripts" => -> { ScriptCases.all.transform_values { |steps| open.() { |workspace| steps.call(workspace) } } },
  "embedding" => lambda {
    open.() do |workspace|
      result = workspace.run(File.join(__dir__, "support/embed_texts_informers.rb"), input: JSON.generate(EmbeddingCases::TEXTS.values))
      raise result["errors"].join("\n") unless result["status"].zero?
      EmbeddingCases::TEXTS.keys.zip(JSON.parse(result["output"].last)).to_h
    end
  }
}
(kinds.empty? ? records.keys : kinds).each do |kind|
  File.write(File.join(__dir__, "golden_#{kind}.json"), "#{JSON.pretty_generate(records.fetch(kind).call)}\n")
end
