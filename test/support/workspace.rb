require "digest"
require "fileutils"
require "json"
require "open3"
require "socket"
require "timeout"
require "tmpdir"
require_relative "fixture_model"
require_relative "../fake_model"

# 持ち主の DB・home・model の cache に触らずに program を動かす場所。
# script は自分の file の隣の db/memory.db を開くので、code を写した directory で動かす。
class Workspace
  ROOT = File.expand_path("../..", __dir__)
  PICORUBY = [".picoruby/bin/ruby", "-rbundler/setup"].freeze
  CODE = %w[Gemfile Gemfile.lock lib scripts].freeze
  # test を動かす CRuby の RUBYOPT などを program に渡さない。
  CLEAN = %w[RUBYOPT RUBYLIB GEM_HOME GEM_PATH BUNDLE_GEMFILE BUNDLE_BIN_PATH BUNDLER_VERSION BUNDLER_SETUP].to_h { [it, nil] }.freeze

  # これより長い文字列は、始めと長さと digest で記録する。vector はそのまま残る長さ。
  LONG = 5_000

  attr_reader :directory, :environment

  def self.open(...)
    workspace = new(...)
    yield workspace
  ensure
    workspace&.close
  end

  # old_model を付けると、記録を取った時と同じ model と条件で動かす。
  def initialize(environment: {}, old_model: false, built: true)
    @base = File.realpath(Dir.mktmpdir("long-term-memory"))
    @directory = File.join(@base, "repo")
    @ruby = old_model ? [*PICORUBY, "-r#{File.join(ROOT, "test/support/old_model.rb")}"] : PICORUBY
    FileUtils.mkdir_p([File.join(@directory, "db"), home])
    CODE.each { |name| FileUtils.cp_r(File.join(ROOT, name), @directory) }
    File.symlink(File.join(ROOT, ".picoruby"), File.join(@directory, ".picoruby")) if built
    FakeModel.install(models)
    FixtureModel.write(models)
    @environment = { **CLEAN, "HOME" => home, "XDG_CACHE_HOME" => File.join(@base, "cache"), "TZ" => "Asia/Tokyo", "LANG" => "C.UTF-8", "COLUMNS" => nil, **environment }
  end

  def close = FileUtils.remove_entry(@base)

  # Embedder が model を置く所。
  def models = File.join(@base, "cache/picoruby-mcp-server/models")

  def home = File.join(@base, "home")

  def command(*arguments) = [*@ruby, *arguments]

  def run(*arguments, input: "", environment: {}, chdir: @directory) = execute(command(*arguments), input: input, environment: environment, chdir: chdir)

  def execute(command, input: "", environment: {}, chdir: @directory)
    output, errors, status = Timeout.timeout(60) do
      Open3.capture3({ **@environment, **environment }, *command, stdin_data: input, binmode: true, chdir: chdir)
    end
    { "status" => status.exitstatus, "output" => lines(output), "errors" => lines(errors) }
  end

  def write(path, content)
    path = File.join(@directory, path)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
  end

  # DB の中身。program と同じ Ruby で読む。
  def database
    result = run(File.join(ROOT, "test/support/read_database.rb"), "db/memory.db")
    raise result["errors"].join("\n") unless result["status"].zero?
    shorten(JSON.parse(result["output"].join("\n")))
  end

  private

  def shorten(value)
    case value
    when Hash then value.transform_values { shorten(it) }
    when Array then value.map { shorten(it) }
    when String then value.bytesize > LONG ? "#{value[0, 200]}... (#{value.bytesize} bytes, sha256 #{Digest::SHA256.hexdigest(value)})" : value
    else value
    end
  end

  # 動かすたびに変わる所 (host の名前は dump の file の名前に出る) と、uncaught の例外の backtrace を落とす。
  def lines(text)
    text = text.dup.force_encoding("UTF-8").gsub(@base, "<base>").gsub(/#{Regexp.escape(Socket.gethostname)}(?=_\d{8}T\d{6}|\))/, "<host>")
    text = text.gsub(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?=[+-]\d\d:\d\d)/, "<time>").gsub(/(?<=_)\d{8}T\d{6}/, "<time>").gsub(/(?<=: )\d+ms$/, "<time>ms")
    text.lines(chomp: true).reject { it.match?(/\A\s+(?:\d+: )?from /) }.map { it.sub(/\A.+?:\d+:in ['`].*?': /, "") }
  end
end
