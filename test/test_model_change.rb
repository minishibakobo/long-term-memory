require "tmpdir"
require_relative "test_helper"
require_relative "fake_model"
require_relative "../scripts/rebuild_embeddings"

# 古い model の DB を使い続け、rebuild で一度に新しい model へ移る。
class TestModelChange < Test::Unit::TestCase
  # Embedder と同じ物を、偽の model の cache で作る。
  def setup
    @directory = Dir.mktmpdir
    FakeModel.install(@directory)
    @path = File.join(@directory, "memory.db")
    @original = Embedder::CACHE
    use_cache(@directory)
  end

  def teardown
    use_cache(@original)
    FileUtils.remove_entry(@directory)
  end

  def use_cache(path)
    Embedder.send(:remove_const, :CACHE)
    Embedder.const_set(:CACHE, path)
  end

  def open_store
    store = MemoryStore.new(@path)
    yield store
  ensure
    store&.close
  end

  # 記録を始める前の版が作った DB
  def make_old_db
    open_store do |store|
      store.db.execute("UPDATE embedding_model SET name = ?", [Embedder::LEGACY])
      store.store(content: "古い記憶", source: "test")
      store.db.execute("DROP TABLE embedding_model")
    end
  end

  def vector(store, id) = store.db.execute("SELECT embedding FROM memories_vec WHERE memory_id = ?", [id]).first["embedding"]

  def expected(model, text) = Embedder.new(model).embed("#{text} #{KeywordExtractor.extract(text).join(" ")}").pack("f*")

  def test_new_db_uses_the_default_model
    open_store do |store|
      id = store.store(content: "新しい記憶", source: "test")
      assert_equal Embedder::DEFAULT, Embedder.model_of(store.db, "memories_vec")
      assert_equal expected(Embedder::DEFAULT, "新しい記憶"), vector(store, id)
    end
  end

  # 探す文は、保存する文と違う前置きで embedding にする。
  def test_search_embeds_the_query_as_a_query
    open_store do |store|
      store.store(content: "記憶", source: "test")
      texts = []
      store.send(:current_embedder).define_singleton_method(:embed_query) { |text| texts << text; super(text) }
      store.search(query: "探す文")
      assert_equal ["探す文"], texts
    end
  end

  def test_old_db_keeps_the_old_model
    make_old_db
    open_store do |store|
      id = store.store(content: "追加の記憶", source: "test")
      assert_equal expected(Embedder::LEGACY, "追加の記憶"), vector(store, id)
      assert_equal [1, 2], store.search(query: "記憶を探す", limit: 5).map { |row| row["id"] }.sort
    end
  end

  def test_old_db_emptied_and_filled_again_keeps_the_old_model
    make_old_db
    open_store { |store| store.delete(1) }
    open_store do |store|
      id = store.store(content: "追加の記憶", source: "test")
      assert_equal expected(Embedder::LEGACY, "追加の記憶"), vector(store, id)
    end
  end

  def test_rebuild_moves_every_vector_and_a_running_server_follows
    make_old_db
    open_store do |running|
      running.store(content: "二つめの記憶", source: "test")
      open_store { |store| RebuildEmbeddings.run(store: store) }
      id = running.store(content: "三つめの記憶", source: "test")
      { 1 => "古い記憶", 2 => "二つめの記憶", id => "三つめの記憶" }.each { |key, text| assert_equal expected(Embedder::DEFAULT, text), vector(running, key), text }
    end
  end

  # 古い model で作っている間に rebuild が終わったら、そのベクトルを入れない。
  def test_model_changed_while_embedding
    make_old_db
    open_store do |running|
      old = running.send(:current_embedder)
      path = @path
      changed = false
      old.define_singleton_method(:embed) do |text|
        super(text).tap do
          unless changed
            changed = true
            other = MemoryStore.new(path)
            RebuildEmbeddings.run(store: other)
            other.close
          end
        end
      end
      id = running.store(content: "同時の記憶", source: "test")
      assert_equal expected(Embedder::DEFAULT, "同時の記憶"), vector(running, id)
    end
  end

  # 作り直しの間に、動いている server が追加した分も移す。
  def test_added_while_rebuilding
    make_old_db
    open_store do |running|
      id = nil
      open_store do |store|
        RebuildEmbeddings.run(store: store) { id ||= running.store(content: "途中の記憶", source: "test") }
      end
      assert_equal expected(Embedder::DEFAULT, "途中の記憶"), vector(running, id)
      assert_equal 2, running.db.get_first_value("SELECT COUNT(*) FROM memories_vec")
    end
  end

  def test_stopped_rebuild_changes_nothing
    make_old_db
    open_store do |store|
      store.store(content: "二つめの記憶", source: "test")
      before = [1, 2].map { |id| vector(store, id) }
      assert_raise(RuntimeError) { RebuildEmbeddings.run(store: store) { |message| raise "stopped" if message.end_with?("id=2") } }
      assert_equal before, [1, 2].map { |id| vector(store, id) }
      assert_equal Embedder::LEGACY, Embedder.model_of(store.db, "memories_vec")
    end
  end

  def test_memory_is_not_kept_without_its_vector
    open_store do |store|
      store.send(:current_embedder).define_singleton_method(:embed) { |_text| raise "no model" }
      assert_raise(RuntimeError) { store.store(content: "残らない記憶", source: "test") }
      assert_equal 0, store.stats[:total]
    end
  end
end
