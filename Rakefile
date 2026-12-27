require_relative "picoruby/runtime"
require_relative "test/support/picoruby_code"

LINT = { "BUNDLE_GEMFILE" => File.expand_path("test/Gemfile", __dir__) }.freeze
PICORUBY = [".picoruby/bin/ruby", "-rbundler/setup"].freeze

desc "PicoRuby と gem を .picoruby に用意する (入力が変わった時だけ作る)"
task :runtime do
  Runtime.new(__dir__).prepare
end

desc "埋め込みの model を取っておく (無くても、最初に使う時に取る)"
task model: :runtime do
  sh(*PICORUBY, "-Ilib", "-rembedder", "-e", "Embedder.new.fetch")
end

namespace :test do
  task :tools do
    sh(LINT, "bundle check >/dev/null 2>&1 || bundle install", verbose: false)
  end

  # CRuby で動く code の誤り。
  task lint: :tools do
    sh LINT, "bundle", "exec", "rubocop"
  end

  # commit する file への混入と、静的検査から漏れる file。
  task contents: :tools do
    ruby "test/contents_test.rb"
  end

  multitask static: %i[lint contents]

  # PicoRuby で動く code の構文。
  task compile: "^runtime" do
    sh ".picoruby/bin/mrbc", "-c", *PICORUBY_CODE
  end

  # .picoruby を作り直す条件。
  task :runtime do
    ruby "test/runtime_test.rb", "--parallel=thread"
  end

  # lib と scripts の class と method。PicoRuby の中で動かす。
  task unit: :compile do
    files = Dir.glob("test/test_*.rb", base: __dir__).map { "./#{it}" }
    sh(*PICORUBY, "-e", "ARGV.each { |file| require file }; ARGV.clear", *files)
  end

  # PicoRuby で動かす program の外からの振る舞い: 埋め込み、CLI、起動、server、SDK。
  task programs: :compile do
    layers = %w[embedding scripts start sdk].map { "-r./test/#{it}_test.rb" }
    # locale の無い環境でも同じに読む。-r の後では、file の中の Encoding.default_external= は残らない。
    ruby("-EUTF-8", *layers, "test/server_test.rb", "--parallel=thread")
  end

  desc "本物の model を取り、CRuby で動かした答えと比べる"
  task model: "^runtime" do
    sh(*PICORUBY, "test/model_check.rb")
  end

  multitask behavior: %i[runtime unit programs]
end

desc "静的検査の後、残りを並べて調べる"
task test: %w[test:static test:behavior]

task default: :test
