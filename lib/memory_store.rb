require "sqlite3"
require "sqlite_vec"
require "json"
require "digest"
require "time"
require_relative "embedder"
require_relative "keyword_extractor"

class MemoryStore
  # sqlite-vec が1度に返せる件数の上限。
  MAX_NEIGHBORS = 4096

  attr_reader :db

  def initialize(db_path, embedder: nil)
    @db = SQLite3::Database.new(db_path)
    @db.results_as_hash = true
    @db.busy_timeout = 5000
    # 渡さなければ、この DB のベクトルを作った model を使う。
    @embedder = embedder
    @embedders = {}
    setup_extensions
    setup_pragmas
    create_schema
  end

  def close
    @db.close
  end

  def store(content:, source:, project: nil, tags: nil)
    # PicoRuby の Digest は String でない物も受け取る。
    raise TypeError, "no implicit conversion of #{content.inspect} into String" unless content.is_a?(String)
    content_hash = Digest::SHA256.hexdigest(content)

    existing = find_by_hash(content_hash)
    return existing["id"] if existing && vector?(existing["id"])

    summary  = existing&.fetch("summary") || KeywordExtractor.summarize(content)
    keywords = existing&.fetch("keywords") ? JSON.parse(existing["keywords"]) : KeywordExtractor.extract(content)

    # 埋め込みを先に済ませ、記憶とベクトルを一緒に書く。どこで止まっても片方だけは残らない。
    # 埋め込む間に rebuild が model を替えたら、ベクトルを作り直す。
    loop do
      embedder  = current_embedder
      embedding = embedder.embed("#{summary} #{keywords.join(' ')}").pack("f*")
      id = @db.transaction(:immediate) do
        next unless embedder.equal?(current_embedder)
        # 埋め込む間にほかの server が同じ記憶を書くことがあるので、書く前にもう一度探す。
        id = find_by_hash(content_hash)&.fetch("id")
        unless id
          @db.execute(
            "INSERT INTO memories (content, source, project, tags, content_hash, created_at, summary, keywords) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            [content, source, project, tags ? JSON.generate(tags) : nil, content_hash, Time.now.iso8601, summary, JSON.generate(keywords)]
          )
          id = @db.last_insert_row_id
        end
        @db.execute("INSERT INTO memories_vec(memory_id, embedding) VALUES (?, ?)", [id, embedding]) unless vector?(id)
        id
      end
      return id if id
    end
  end

  def search(query:, scope: nil, project: nil, limit: 5)
    return [] if query.strip.empty?

    conditions = []
    condition_params = []
    if scope
      conditions << "m.source = ?"
      condition_params << scope
    end
    if project
      conditions << "m.project = ?"
      condition_params << project
    end
    where_clause = conditions.map { |condition| "AND #{condition}" }.join(" ")

    fts_ids  = search_text(query, where_clause, condition_params, limit * 2)
    vec_rows = search_vectors(query, where_clause, condition_params, limit * 2)

    k = 60
    scores = Hash.new(0.0)

    fts_ids.each_with_index do |row, rank|
      id = row["id"] || row[0]
      scores[id] += 1.0 / (k + rank + 1)
    end

    vec_rows.each_with_index do |row, rank|
      id = row["memory_id"] || row[0]
      scores[id] += 1.0 / (k + rank + 1)
    end

    return [] if scores.empty?

    all_ids      = scores.keys
    placeholders = all_ids.map { "?" }.join(",")
    meta_rows    = @db.execute(
      "SELECT id, summary, keywords, source, project, created_at FROM memories WHERE id IN (#{placeholders})",
      all_ids
    )
    meta_by_id = meta_rows.each_with_object({}) { |r, h| h[r["id"]] = r }

    scored = scores.map do |id, rrf|
      row = meta_by_id[id]
      next unless row
      age_days = (Time.now - Time.parse(row["created_at"])).abs / 86400.0
      decay    = 0.5 ** (age_days / 30.0)
      row.merge("score" => rrf * decay)
    end.compact

    scored.sort_by { |r| -r["score"] }.first(limit).map do |r|
      kw = begin
        r["keywords"] ? JSON.parse(r["keywords"]) : []
      rescue JSON::ParserError
        []
      end
      {
        "id"         => r["id"],
        "score"      => r["score"],
        "summary"    => r["summary"],
        "keywords"   => kw,
        "source"     => r["source"],
        "project"    => r["project"],
        "created_at" => r["created_at"]
      }
    end
  end

  def list(scope: nil, project: nil, limit: 20)
    conditions = []
    params = []
    if scope
      conditions << "source = ?"
      params << scope
    end
    if project
      conditions << "project = ?"
      params << project
    end
    where = conditions.empty? ? "" : "WHERE #{conditions.join(' AND ')}"
    params << limit
    @db.execute(
      "SELECT id, summary, keywords, source, project, created_at FROM memories #{where} ORDER BY created_at DESC LIMIT ?",
      params
    ).map do |r|
      kw = begin
        r["keywords"] ? JSON.parse(r["keywords"]) : []
      rescue JSON::ParserError
        []
      end
      {
        "id"         => r["id"],
        "summary"    => r["summary"],
        "keywords"   => kw,
        "source"     => r["source"],
        "project"    => r["project"],
        "created_at" => r["created_at"]
      }
    end
  end

  def delete(id)
    @db.transaction do
      @db.execute("DELETE FROM memories_vec WHERE memory_id = ?", [id])
      @db.execute("DELETE FROM memories WHERE id = ?", [id])
    end
  end

  def get(id)
    row = @db.execute(
      "SELECT id, content, summary, keywords, source, project, tags, created_at FROM memories WHERE id = ?",
      [id]
    ).first
    return nil unless row
    kw = begin
      row["keywords"] ? JSON.parse(row["keywords"]) : []
    rescue JSON::ParserError
      []
    end
    {
      "id"         => row["id"],
      "content"    => row["content"],
      "summary"    => row["summary"],
      "keywords"   => kw,
      "source"     => row["source"],
      "project"    => row["project"],
      "tags"       => row["tags"],
      "created_at" => row["created_at"]
    }
  end

  def stats
    @db.transaction(:deferred) do
      total = @db.execute("SELECT COUNT(*) as c FROM memories").first["c"]
      by_source = @db.execute("SELECT source, COUNT(*) as c FROM memories GROUP BY source")
        .each_with_object({}) { |r, h| h[r["source"]] = r["c"] }
      oldest = @db.execute("SELECT MIN(created_at) as t FROM memories").first["t"]
      newest = @db.execute("SELECT MAX(created_at) as t FROM memories").first["t"]
      { total: total, by_source: by_source, oldest_at: oldest, newest_at: newest }
    end
  end

  private

  def current_embedder
    return @embedder if @embedder
    name = Embedder.model_of(@db, "memories_vec")
    @embedders[name] ||= Embedder.new(name)
  end

  def find_by_hash(content_hash)
    @db.execute("SELECT id, summary, keywords FROM memories WHERE content_hash = ?", [content_hash]).first
  end

  def vector?(id)
    !@db.execute("SELECT memory_id FROM memories_vec WHERE memory_id = ?", [id]).empty?
  end

  # 語ごとに引用符で囲む。囲まないと、FTS5 は記号や AND を検索式として読み、error にする。
  def search_text(query, where_clause, params, limit)
    words = query.gsub(/[-+*^"()\0]/, " ").split
    return [] if words.empty?
    @db.execute(<<~SQL, [words.map { |word| "\"#{word}\"" }.join(" ")] + params + [limit])
      SELECT m.id
      FROM memories m
      JOIN memories_fts ON memories_fts.rowid = m.id
      WHERE memories_fts MATCH ? #{where_clause}
      ORDER BY rank
      LIMIT ?
    SQL
  end

  # 絞り込みに合う記憶の中で近い順に取る。
  def search_vectors(query, where_clause, params, limit)
    filter = where_clause.empty? ? "" : "AND memory_id IN (SELECT m.id FROM memories m WHERE 1=1 #{where_clause})"
    @db.execute(<<~SQL, [current_embedder.embed_query(query).pack("f*"), [limit, MAX_NEIGHBORS].min] + params)
      SELECT memory_id, distance
      FROM memories_vec
      WHERE embedding MATCH ? AND k = ? #{filter}
      ORDER BY distance
    SQL
  end

  def setup_extensions
    @db.enable_load_extension(true)
    SqliteVec.load(@db)
    @db.enable_load_extension(false)
  end

  def setup_pragmas
    @db.execute("PRAGMA journal_mode=WAL")
    @db.execute("PRAGMA synchronous=NORMAL")
  end

  def create_schema
    @db.execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS memories (
        id           INTEGER PRIMARY KEY,
        content      TEXT    NOT NULL,
        source       TEXT    NOT NULL,
        project      TEXT,
        tags         TEXT,
        content_hash TEXT,
        created_at   TEXT    NOT NULL,
        summary      TEXT,
        keywords     TEXT
      )
    SQL

    @db.execute(<<~SQL)
      CREATE UNIQUE INDEX IF NOT EXISTS uix_content_hash
        ON memories(content_hash)
        WHERE content_hash IS NOT NULL
    SQL

    @db.execute(<<~SQL)
      CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
        content,
        tags,
        content='memories',
        content_rowid='id',
        tokenize='trigram'
      )
    SQL

    @db.execute(<<~SQL)
      CREATE VIRTUAL TABLE IF NOT EXISTS memories_vec USING vec0(
        memory_id INTEGER PRIMARY KEY,
        embedding FLOAT[#{Embedder::VECTOR_SIZE}]
      )
    SQL

    @db.execute(<<~SQL)
      CREATE TRIGGER IF NOT EXISTS memories_ai
        AFTER INSERT ON memories BEGIN
          INSERT INTO memories_fts(rowid, content, tags)
            VALUES (new.id, new.content, COALESCE(new.tags, ''));
        END
    SQL

    @db.execute(<<~SQL)
      CREATE TRIGGER IF NOT EXISTS memories_ad
        AFTER DELETE ON memories BEGIN
          INSERT INTO memories_fts(memories_fts, rowid, content, tags)
            VALUES ('delete', old.id, old.content, COALESCE(old.tags, ''));
        END
    SQL

    Embedder.record_model_once(@db, "memories_vec", default: @embedder ? @embedder.name : Embedder::DEFAULT)
  end
end
