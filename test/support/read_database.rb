# DB の中身を JSON で書き出す。どの Ruby でも動く。vector は比べられるよう数の列にする。
require "json"
require "sqlite3"
require "sqlite_vec"

db = SQLite3::Database.new(ARGV.fetch(0))
db.results_as_hash = true
db.enable_load_extension(true)
SqliteVec.load(db)
db.enable_load_extension(false)
memories = db.execute("SELECT * FROM memories ORDER BY id")
memories.each { |row| row["created_at"] = row["created_at"].sub(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/, "<time>") if row["created_at"] }
vectors = db.execute("SELECT memory_id, embedding FROM memories_vec ORDER BY memory_id").map { |row| [row["memory_id"], [row["embedding"]].pack("m0")] }
fts = db.execute("SELECT name FROM sqlite_master WHERE name = 'memories_fts'").empty? ? [] : db.execute("SELECT rowid, content, tags FROM memories_fts ORDER BY rowid")
puts JSON.generate({ "memories" => memories, "vectors" => vectors, "fts" => fts })
