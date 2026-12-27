require "json"

# scripts の CLI。1組は1つの作業場所で、上から順に動かす。
# 名前 => workspace を受け取り、結果の列を返す手順
module ScriptCases
  OLD_SCHEMA = <<~RUBY.freeze
    require "sqlite3"
    db = SQLite3::Database.new("db/memory.db")
    db.execute("CREATE TABLE memories (id INTEGER PRIMARY KEY, content TEXT NOT NULL, source TEXT NOT NULL, project TEXT, tags TEXT, content_hash TEXT, created_at TEXT NOT NULL)")
    db.enable_load_extension(true)
    require "sqlite_vec"
    SqliteVec.load(db)
    db.execute("CREATE VIRTUAL TABLE memories_vec USING vec0(memory_id INTEGER PRIMARY KEY, embedding FLOAT[768])")
    12.times { |n| db.execute("INSERT INTO memories (content, source, created_at) VALUES (?, ?, ?)", ["古い記憶 \#{n} Ruby and SQLite", "claude_code", "2026-03-01T00:00:00+09:00"]) }
  RUBY
  # MCP を通らずに記憶を入れ、検索と一覧の結果も見る。
  LIBRARY = <<~RUBY.freeze
    $LOAD_PATH.unshift("lib")
    require "memory_store"
    store = MemoryStore.new("db/memory.db")
    [["Rubyでのメタプログラミングの考え方", "claude_code", "app", ["ruby"]], ["SQLiteのFTS5を使った全文検索", "claude_code", nil, nil],
     ["ObsidianでのZettelkasten手法", "obsidian", "vault", ["メモ"]], ["dotfiles-status スキルでstowの状態を確認した", "claude_code", "app", nil]].each do |content, source, project, tags|
      store.store(content: content, source: source, project: project, tags: tags)
    end
    show = ->(rows) { puts JSON.generate(rows.map { |row| row.key?("score") ? row.merge("score" => row["score"].round(5)) : row }) }
    ["Ruby", "全文検索", "dotfiles-status", "\\"x* ^(y)", "", "あ"].each { |query| show.(store.search(query: query)) }
    show.(store.search(query: "Ruby", scope: "obsidian"))
    show.(store.search(query: "Ruby", project: "app", limit: 1))
    show.(store.search(query: "Ruby", scope: "claude_code", project: "app"))
    show.(store.list(scope: "claude_code", limit: 9).sort_by { |row| row["id"] })
    puts JSON.generate([store.get(1), store.get(99), store.stats])
    store.close
  RUBY

  module_function

  def all
    {
      "ingest" => method(:ingest), "ingest options" => method(:ingest_options), "dump and merge" => method(:dump_and_merge), "merge broken dumps" => method(:merge_broken),
      "analyze" => method(:analyze), "rebuild" => method(:rebuild), "migrate" => method(:migrate), "library" => method(:library)
    }
  end

  def notes(workspace)
    {
      "note.md" => "# Zettelkasten\nノート管理の手法", "idea.TXT" => "アイデアのメモ", "code.rb" => "puts 'hello'\n", "conf.yml" => "a: 1\n", "conf.yaml" => "b: 2\n",
      "empty.md" => " \n\t\n", "broken.md" => "\xFF\xFE壊れた", "image.png" => "binary", "noext" => "x", "sub/deep 深い.md" => "深いノート", "sub/same.md" => "深いノート",
      ".hidden/a.md" => "隠れたノート", ".dot.md" => "点で始まる", "bom.md" => "\uFEFFBOM付き", "crlf.txt" => "一行目\r\n二行目\r\n"
    }.each { |name, content| workspace.write("notes/#{name}", content) }
    Dir.mkdir(File.join(workspace.directory, "notes/directory.md"))
  end

  def ingest(workspace)
    notes(workspace)
    [workspace.run("scripts/ingest_directory.rb", "notes"), workspace.run("scripts/ingest_directory.rb", "notes"), workspace.database]
  end

  def ingest_options(workspace)
    notes(workspace)
    [
      [], ["missing"], ["notes/note.md"], ["--help"], ["--unknown", "notes"], ["notes", "--source"],
      ["notes", "--source", "vault", "--project", "箱", "--ext", "md,.yml"], ["--ext=rb", "notes"]
    ].map { workspace.run("scripts/ingest_directory.rb", *it) } + [workspace.database]
  end

  def dump_and_merge(workspace)
    workspace.write("fill.rb", LIBRARY)
    filled = workspace.run("fill.rb")
    results = [filled["errors"], workspace.run("scripts/dump_memories.rb", "out"), workspace.run("scripts/dump_memories.rb"), dumped(workspace)]
    FileUtils.rm(Dir.glob(File.join(workspace.directory, "db/memory.db*")))
    results + [workspace.run("scripts/merge_memories.rb", "out"), workspace.run("scripts/merge_memories.rb"), workspace.database]
  end

  def dumped(workspace)
    files = Dir.glob([File.join(workspace.directory, "out/*"), File.join(workspace.home, "**/*.ndjson")])
    files.map { |file| File.readlines(file, chomp: true).map { JSON.parse(it).merge("created_at" => "") } }
  end

  def merge_broken(workspace)
    record = ->(content, **rest) { JSON.generate({ "content" => content, "source" => "session", "project" => nil, "tags" => nil, "created_at" => "2026-04-03T12:00:00+09:00" }.merge(rest.transform_keys(&:to_s))) }
    workspace.write("in/mac-a_20260403T100000.ndjson", "#{record.("古い")}\n")
    workspace.write("in/mac-a_20260403T120000.ndjson", "#{record.("新しい", tags: %w[a b])}\n\n{broken\n#{record.("二つ目", project: "p")}\n  #{record.("二つ目")}  \n{}\n")
    workspace.write("in/mac_b_20260403T115500.ndjson", record.("改行で終わらない"))
    workspace.write("in/other.ndjson", "")
    workspace.write("in/ignored.json", record.("読まない"))
    [workspace.run("scripts/merge_memories.rb", "in"), workspace.run("scripts/merge_memories.rb", "missing"), workspace.database]
  end

  def analyze(workspace)
    same = %w[一 二 三].map { |n| JSON.generate({ "content" => "#{"同じ書き出しの長い記憶です。" * 20}#{n}", "source" => "s" }) }
    other = ["Ruby and SQLite", "東京都の天気は晴れです。"].map { JSON.generate({ "content" => it, "source" => "t" }) }
    workspace.write("in/mac_20260403T100000.ndjson", [*same, *other].join("\n"))
    [workspace.run("scripts/merge_memories.rb", "in")] + [[], ["--threshold", "0.999"], ["--threshold=-1", "--limit", "1"], ["--limit", "0"], ["--threshold", "x"], ["--help"]].map { workspace.run("scripts/analyze_memories.rb", *it) }
  end

  def rebuild(workspace)
    workspace.write("fill.rb", LIBRARY)
    workspace.run("fill.rb")
    workspace.write("spoil.rb", <<~RUBY)
      $LOAD_PATH.unshift("lib")
      require "memory_store"
      store = MemoryStore.new("db/memory.db")
      store.db.execute("UPDATE memories_vec SET embedding = ?", [([0.0] * 768).pack("f*")])
      store.db.execute("UPDATE memories SET summary = NULL, keywords = NULL WHERE id = 2")
      store.close
    RUBY
    [workspace.run("spoil.rb"), workspace.run("scripts/rebuild_embeddings.rb"), workspace.database]
  end

  def migrate(workspace)
    workspace.write("old.rb", OLD_SCHEMA)
    missing = workspace.run("scripts/migrate_add_summary_keywords.rb")
    [missing, workspace.run("old.rb"), workspace.run("scripts/migrate_add_summary_keywords.rb"), workspace.run("scripts/migrate_add_summary_keywords.rb"), workspace.database]
  end

  def library(workspace)
    workspace.write("library.rb", LIBRARY)
    [workspace.run("library.rb"), workspace.database]
  end
end
