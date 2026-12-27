require_relative "support/golden_test_case"
require_relative "support/script_cases"

# scripts の CLI が、出力・終了 status・DB の中身とも元と同じか。
class ScriptsTest < GoldenTestCase
  # analyze_memories が案内する削除の command だけは、動かす Ruby が違う。
  compare_with("scripts", ScriptCases.all) do |steps|
    results = Workspace.open { |workspace| steps.call(workspace) }
    replace(results) { |text| text.sub("削除: .picoruby/bin/ruby -rbundler/setup -e ", "削除: bundle exec ruby -e ") }
  end

  # 埋め込みを変えた時に気付くための script。元の server には無い。
  test "check_embeddingsは同じvectorを確かめ、違うvectorを見つける" do
    Workspace.open do |workspace|
      workspace.write("fill.rb", ScriptCases::LIBRARY)
      workspace.run("fill.rb")
      same = workspace.run("scripts/check_embeddings.rb")
      assert_equal([0, ["checked: 4, different: 0, min cosine: 1.0"], []], same.values_at("status", "output", "errors"))
      assert_equal(["checked: 2, different: 0, min cosine: 1.0"], workspace.run("scripts/check_embeddings.rb", "--limit", "2")["output"])
      workspace.write("spoil.rb", <<~RUBY)
        $LOAD_PATH.unshift("lib")
        require "memory_store"
        store = MemoryStore.new("db/memory.db")
        store.db.execute("UPDATE memories_vec SET embedding = ? WHERE memory_id = 3", [([1.0] + [0.0] * 767).pack("f*")])
        store.close
      RUBY
      assert_equal([0, []], workspace.run("spoil.rb").values_at("status", "errors"))
      different = workspace.run("scripts/check_embeddings.rb")
      assert_equal(1, different["status"])
      assert_match(/\ANG: id=3 cosine=.*checked: 4, different: 1/m, different["output"].join("\n"))
    end
  end

  test "check_embeddingsはDBが無ければ作らずに止まる" do
    Workspace.open do |workspace|
      result = workspace.run("scripts/check_embeddings.rb")
      assert_equal([1, ["DB not found: <base>/repo/db/memory.db"]], result.values_at("status", "errors"))
      assert_equal([], Dir.children(File.join(workspace.directory, "db")))
    end
  end
end
