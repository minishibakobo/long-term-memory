$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "memory_store"
require "embedder"
require "keyword_extractor"

module RebuildEmbeddings
  DB_PATH = File.expand_path("../../db/memory.db", __FILE__).freeze

  # 全件のベクトルを embedder の model で作り直す。先に全部作り、1つの transaction で入れ替えるので、
  # 途中で止まっても、2つの model のベクトルが混ざることは無い。
  def self.run(store: nil, embedder: nil, &on_progress)
    store ||= MemoryStore.new(DB_PATH)
    embedder ||= Embedder.new
    blobs = {}
    embed = lambda do
      ids = store.db.execute("SELECT id FROM memories ORDER BY id").map { |row| row["id"] }
      (ids - blobs.keys).each do |id|
        row = store.db.execute("SELECT content, summary, keywords FROM memories WHERE id = ?", [id]).first or next
        summary  = row["summary"] || KeywordExtractor.summarize(row["content"])
        keywords = row["keywords"] ? JSON.parse(row["keywords"]) : KeywordExtractor.extract(row["content"])
        blobs[id] = embedder.embed("#{summary} #{keywords.join(' ')}").pack("f*")
        on_progress&.call("rebuilt embedding: id=#{id}")
      end
      ids
    end

    embed.call
    store.db.transaction(:immediate) do
      ids = embed.call # 作る間に増えた分
      store.db.execute("DELETE FROM memories_vec")
      ids.each { |id| store.db.execute("INSERT INTO memories_vec(memory_id, embedding) VALUES (?, ?)", [id, blobs.fetch(id)]) }
      Embedder.record_model(store.db, embedder.name)
    end
  end
end

if __FILE__ == $0
  RebuildEmbeddings.run { |msg| warn msg }
end
