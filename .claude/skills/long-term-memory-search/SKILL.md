---
name: long-term-memory-search
description: 長期記憶 DB をハイブリッド検索（FTS5 + ベクトル + RRF + 時間減衰）で照会する
---

# 長期記憶検索

> コマンドは repo の root で実行する。

FTS5 全文検索 + ベクトル検索を RRF で融合し、時間減衰スコアで並べ替えて返す。

## 基本検索

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
s = MemoryStore.new('db/memory.db')
s.search(query: 'QUERY_HERE', limit: 10).each do |r|
  puts \"[#{r['id']}] score=#{r['score'].round(4)} source=#{r['source']} project=#{r['project']}\"
  puts \"  #{r['summary'][0, 120]}\"
  puts
end
s.close
"
```

## source で絞り込む

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
s = MemoryStore.new('db/memory.db')
s.search(query: 'QUERY_HERE', scope: 'obsidian', limit: 5).each do |r|
  puts \"[#{r['id']}] #{r['summary'][0, 120]}\"
end
s.close
"
```

## project で絞り込む

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
s = MemoryStore.new('db/memory.db')
s.search(query: 'QUERY_HERE', project: 'my-vault', limit: 5).each do |r|
  puts \"[#{r['id']}] #{r['summary'][0, 120]}\"
end
s.close
"
```

## 検索のコツ

- **日本語**: 3文字以上のフレーズが FTS5 trigram にヒットしやすい
- **scope ワード**: `obsidian`・`claude_code` などをクエリに含めると暗黙の絞り込みになる
- **プロジェクト名**: クエリにプロジェクト名を入れると関連記憶が浮上しやすい
- **score**: 新しい記憶では、`0.017` を超えれば FTS5 とベクトルの両方でヒット。ベクトル検索は関連が弱くても近い順に返すので、`0.0164` 以下は要約を見て判断する。30日で半減する

## MCP ツール経由（Claude Desktop / Claude Code）

この repo の MCP サーバーは書き込み専用。検索は `memory.db` を登録した chiebukuro-mcp の
`chiebukuro_semantic_search_long_term_memory` / `chiebukuro_query_long_term_memory` を使う。
