---
name: long-term-memory-rebuild-embeddings
description: 埋め込みモデル変更後に全レコードのベクトルを再構築する
---

# 埋め込みベクトル再構築

> コマンドは repo の root で実行する。

既存の DB は、作った時のモデルのまま使い続けられる。
このスキルで全レコードを新しいモデルへ移す。どのモデルで作ったかは `embedding_model` テーブルに記録される。

## いつ使うか

- `ruri-v3-310m` で作った DB を `embeddinggemma-2` へ移すとき（先に chiebukuro-mcp を更新する）
- `lib/embedder.rb` の `DEFAULT` を変更したとき
- `scripts/check_embeddings.rb` が `NG` を出したとき
- `Embedder::VECTOR_SIZE` が変わったとき（スキーマ再作成も必要、下記参照）

## 通常の再構築（次元数が同じ場合）

```bash
.picoruby/bin/ruby -rbundler/setup scripts/rebuild_embeddings.rb
```

進捗は stderr に出力される。件数が多い場合は時間がかかる。

## 完了確認

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
s = MemoryStore.new('db/memory.db')
total = s.stats[:total]
vec_count = s.db.execute('SELECT COUNT(*) AS c FROM memories_vec').first['c']
puts \"memories: #{total}, memories_vec: #{vec_count}\"
puts vec_count == total ? 'OK: 件数一致' : 'NG: 件数不一致'
s.close
"
```

> **注意:** `MemoryStore#db` は `results_as_hash = true` で初期化されているため、
> `execute(...).first[0]` は `nil` になる。必ず `SELECT ... AS alias` + `first['alias']` を使うこと。

## 次元数が変わる場合（スキーマ再作成が必要）

次元数変更は破壊的操作。**必ず事前バックアップを取ること。**

```bash
# 1. バックアップ
cp db/memory.db db/memory_backup_before_migration_$(date +%Y%m%d).db

# 2. memories_vec テーブルを削除して再作成
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
db = SQLite3::Database.new('db/memory.db')
db.results_as_hash = true
db.enable_load_extension(true)
require 'sqlite_vec'
SqliteVec.load(db)
db.enable_load_extension(false)
db.execute('DROP TABLE IF EXISTS memories_vec')
puts 'memories_vec dropped'
db.close
"

# 3. MemoryStore を開き直すと新しい VECTOR_SIZE でテーブルが再作成される
# 4. 全件再ベクトル化
.picoruby/bin/ruby -rbundler/setup scripts/rebuild_embeddings.rb
```

## 注意

- 再構築中も DB は読み取り可能（WAL モード）
- 新しいベクトルは最後に一度で入れ替える。それまでは古いモデルのまま検索でき、途中で止めても DB は変わらない
- 動いている MCP サーバーは、入れ替わった後は新しいモデルを使う。再起動は要らない
- 大規模 DB（10万件超）では数時間かかる場合がある
