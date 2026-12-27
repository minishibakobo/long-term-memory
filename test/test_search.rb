require_relative "test_helper"

class TestMemoryStoreSearch < Test::Unit::TestCase
  def setup
    @store = MemoryStore.new(":memory:", embedder: StubEmbedder.new)
    @store.store(content: "Rubyでのメタプログラミングの考え方", source: "claude_code", project: "myapp", tags: ["ruby"])
    @store.store(content: "SQLiteのFTS5を使った全文検索", source: "claude_code", tags: ["sqlite", "fts"])
    @store.store(content: "ObsidianでのZettelkasten手法", source: "obsidian", tags: ["obsidian", "メモ"])
  end

  def teardown
    @store.close
  end

  def test_search_returns_array
    results = @store.search(query: "Ruby")
    assert_instance_of Array, results
  end

  def test_search_result_has_required_keys
    results = @store.search(query: "Ruby")
    assert results.size > 0
    result = results.first
    assert_include result.keys, "id"
    assert_include result.keys, "summary"
    assert_include result.keys, "keywords"
    assert_include result.keys, "source"
    assert_include result.keys, "score"
    assert_include result.keys, "created_at"
    assert_not_include result.keys, "content"
  end

  def test_search_fts_finds_keyword_match
    results = @store.search(query: "全文検索")
    assert results.any? { |r| r["summary"]&.include?("全文検索") || r["keywords"]&.include?("全文検索") }, "FTS5 でキーワードが見つかること"
  end

  def test_search_scope_filters_by_source
    results = @store.search(query: "Obsidian", scope: "obsidian")
    assert results.size > 0, "obsidian scope で結果が1件以上返ること"
    assert results.all? { |r| r["source"] == "obsidian" }, "scope フィルタが機能すること"
  end

  def test_search_project_filters
    results = @store.search(query: "Ruby", project: "myapp")
    assert results.all? { |r| r["project"] == "myapp" || r["project"].nil? }
    assert results.any? { |r| r["project"] == "myapp" }
  end

  def test_search_respects_limit
    @store.store(content: "SQLiteのWALモードについて", source: "claude_code")
    # now 2 records match "SQLite" — verify limit caps results
    unlimited = @store.search(query: "SQLite", limit: 10)
    assert unlimited.size >= 2, "limit なしなら2件以上ヒットすること"
    limited = @store.search(query: "SQLite", limit: 1)
    assert_equal 1, limited.size
  end

  def test_search_scores_are_positive
    results = @store.search(query: "Ruby")
    assert results.all? { |r| r["score"] > 0 }, "スコアは正の値"
  end

  def test_search_with_hyphenated_query
    @store.store(content: "dotfiles-status スキルでstowのリンク状態を確認した", source: "claude_code")
    results = @store.search(query: "dotfiles-status")
    assert results.size > 0, "ハイフン付きクエリでも FTS5 が結果を返すこと"
  end
end

# 言葉ごとに決めた向きの vector を返し、意味の近さを作る。
class DirectionEmbedder
  VECTOR_SIZE = StubEmbedder::VECTOR_SIZE
  ANGLES = { "犬" => 0.0, "いぬ" => 0.05, "子犬" => 0.1, "猫" => 0.5, "車" => 1.5 }.freeze

  def name = "direction"

  def embed_query(text) = embed(text)

  def embed(text)
    angle = ANGLES.fetch(ANGLES.keys.sort_by { |word| -word.size }.find { |word| text.include?(word) })
    [Math.cos(angle), Math.sin(angle)] + [0.0] * (VECTOR_SIZE - 2)
  end
end

class TestMemoryStoreVectorSearch < Test::Unit::TestCase
  def setup
    @store = MemoryStore.new(":memory:", embedder: DirectionEmbedder.new)
    @store.store(content: "車を洗う", source: "diary", project: "home")
    @store.store(content: "猫と遊ぶ", source: "diary", project: "home")
    @store.store(content: "子犬が来た", source: "diary", project: "pets")
  end

  def teardown
    @store.close
  end

  def summaries(...)
    @store.search(...).map { |row| row["summary"] }
  end

  def test_finds_near_meanings_without_shared_words
    assert_equal ["子犬が来た", "猫と遊ぶ", "車を洗う"], summaries(query: "いぬ")
  end

  def test_applies_filters_before_taking_the_nearest
    20.times { |n| @store.store(content: "犬の話 その#{n}", source: "other", project: "other") }
    assert_equal ["子犬が来た"], summaries(query: "いぬ", scope: "diary", limit: 1)
    assert_equal ["猫と遊ぶ"], summaries(query: "いぬ", project: "home", limit: 1)
    assert_equal ["子犬が来た"], summaries(query: "いぬ", scope: "diary", project: "pets")
    assert_equal [], summaries(query: "いぬ", scope: "nothing")
  end

  def test_accepts_a_limit_above_that_of_sqlite_vec
    assert_equal 3, summaries(query: "いぬ", limit: 5000).size
  end

  def test_blank_query_finds_nothing
    assert_equal [], summaries(query: "")
    assert_equal [], summaries(query: " \n")
  end

  def test_does_not_hide_errors_of_the_vector_search
    @store.db.execute("DROP TABLE memories_vec")
    assert_raise(SQLite3::SQLException) { @store.search(query: "いぬ") }
  end
end

# vector の近さに頼らず、全文検索に当たった分だけ score が上がることで見る。
class TestMemoryStoreTextSearch < Test::Unit::TestCase
  def setup
    @store = MemoryStore.new(":memory:", embedder: StubEmbedder.new)
    ["what's new in lib/memory_store.rb", "記憶: 検索の方法？", "rock AND roll", "無関係な話"].each do |content|
      @store.store(content: content, source: "test")
    end
  end

  def teardown
    @store.close
  end

  { "what's" => 1, "memory_store.rb" => 1, "lib/memory_store" => 1, "記憶: 検索の" => 2, "検索の方法？" => 2, "AND" => 3, "rock \"AND\" roll" => 3, "NEAR(roll)" => nil, "new\0lib" => 1 }.each do |query, id|
    define_method("test_text_search_accepts_#{query.inspect}") do
      # 全文検索と vector の両方に当たると、片方だけの時の最高 (1/61) を超える。
      found = @store.search(query: query).select { |row| row["score"] > 1.0 / 61 }.map { |row| row["id"] }
      assert_equal [id].compact, found
    end
  end
end
