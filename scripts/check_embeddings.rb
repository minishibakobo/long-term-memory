# DB にある vector と、いまの埋め込みが作る vector を比べる。DB は読むだけ。
# DB に記録された model で比べる。vector が変わる変更 (token の区切り、onnxruntime の版) が無いことを、持っている記憶で確かめるために使う。
$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "optparse"
require "embedder"
require "sqlite3"
require "sqlite_vec"

module CheckEmbeddings
  DB_PATH = File.expand_path("../../db/memory.db", __FILE__).freeze
  SAME = 0.999

  def self.cosine(a, b)
    dot = a.zip(b).sum { |x, y| x * y }
    dot / Math.sqrt(a.sum { |x| x * x } * b.sum { |x| x * x })
  end

  # 記憶を id の範囲に散らして limit 件選び、[id, cosine 類似度] の列を返す。
  def self.compare(db, embedder, limit:)
    ids = db.execute("SELECT m.id FROM memories m JOIN memories_vec mv ON mv.memory_id = m.id WHERE m.keywords IS NOT NULL ORDER BY m.id").map { |row| row["id"] }
    step = [ids.size.fdiv(limit), 1.0].max
    chosen = Array.new([ids.size, limit].min) { |n| ids[(n * step).floor] }
    chosen.map do |id|
      row = db.execute("SELECT m.summary, m.keywords, mv.embedding FROM memories m JOIN memories_vec mv ON mv.memory_id = m.id WHERE m.id = ?", [id]).first
      text = "#{row["summary"]} #{JSON.parse(row["keywords"]).join(" ")}"
      [id, cosine(row["embedding"].unpack("f*"), embedder.embed(text))]
    end
  end

  def self.run(db_path: DB_PATH, limit: 200)
    abort "DB not found: #{db_path}" unless File.exist?(db_path)
    db = SQLite3::Database.new(db_path, readonly: true)
    db.results_as_hash = true
    db.enable_load_extension(true)
    SqliteVec.load(db)
    db.enable_load_extension(false)
    results = compare(db, Embedder.new(Embedder.model_of(db, "memories_vec") || Embedder::DEFAULT), limit: limit)
    different = results.reject { |_, similarity| similarity >= SAME }
    different.each { |id, similarity| puts "NG: id=#{id} cosine=#{similarity.round(6)}" }
    puts "checked: #{results.size}, different: #{different.size}, min cosine: #{results.map(&:last).min&.round(6)}"
    different.empty?
  ensure
    db&.close
  end
end

if __FILE__ == $0
  options = {}
  OptionParser.new do |opts|
    opts.banner = "Usage: check_embeddings.rb [options]"
    opts.on("--limit N", Integer, "比べる件数の上限 (default: 200)") { |v| options[:limit] = v }
  end.parse!
  exit(CheckEmbeddings.run(**options) ? 0 : 1)
end
