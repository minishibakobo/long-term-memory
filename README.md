# long-term-memory

Claude Code / Claude Desktop のやりとりを SQLite + ベクトル DB に長期保存し、MCP ツール経由で検索・参照できるようにするシステム。[PicoRuby](https://github.com/picoruby/picoruby) で動く。

**特徴:**
- SQLite FTS5（trigram）+ sqlite-vec による日本語対応ハイブリッド検索
- RRF融合 + 時間減衰スコアリング
- Google の埋め込みモデル `embeddinggemma-2`（4bit の ONNX, 768次元）
- MCP サーバー（3ツール: 書き込み専用）で Claude Code / Claude Desktop から保存・削除・統計操作
- 読み取りは **chiebukuro-mcp** に `memory.db` を登録して使う（推奨: DB名 `long_term_memory`）
- 複数 Mac 間の記憶を iCloud Drive 経由で同期（NDJSON dump/merge）

---

## 要件

- CRuby 4.1.0、git、C compiler、OpenSSL、libffi（PicoRuby の build と検査に使う。server は CRuby を使わない）

---

## セットアップ

新しい Mac での初回と、`git pull` の後に呼び出す:

```
/long-term-memory-register
```

PicoRuby と gem の用意、モデルの用意、保存済みのベクトルとの比較、Claude Desktop への MCP 登録をカバーする。

---

## 保存ポリシー

**hook による自動キャプチャを行わない**。保存は MCP ツール（`long_term_memory_store`）経由で明示的に行う。ノイズを溜め込むより、残すべき記憶を意識的に選ぶ。セッションの保存には [claude-session-saver-mcp](https://github.com/minishibakobo/claude-session-saver-mcp) を使う。

---

## Claude Code MCP サーバー設定

`.claude/settings.json` に設定済み。MCP ツールが Claude Code から利用できる。

```json
{
  "mcpServers": {
    "long-term-memory": {
      "command": "/path/to/long-term-memory/scripts/start_mcp.sh"
    }
  }
}
```

`scripts/start_mcp.sh` は repo の `.picoruby` の PicoRuby を使うので、`PATH` や rbenv の設定に依存しない。

---

## Claude Desktop MCP サーバー設定

`~/Library/Application Support/Claude/claude_desktop_config.json` に追加する:

```json
{
  "mcpServers": {
    "long-term-memory": {
      "command": "/path/to/long-term-memory/scripts/start_mcp.sh"
    }
  }
}
```

再起動後に以下の3ツール（書き込み専用）が使えるようになる:

| ツール名 | 説明 |
|---|---|
| `long_term_memory_store` | 記憶を手動保存 |
| `long_term_memory_delete` | 指定 ID の記憶を削除 |
| `long_term_memory_stats` | DB の統計情報 |

**読み取り（検索・一覧・取得）は chiebukuro-mcp を使う。**
`memory.db` を chiebukuro-mcp の `chiebukuro.json` に登録することで、
`chiebukuro_query_<db名>` / `chiebukuro_semantic_search_<db名>` ツールが自動生成される。
推奨 DB 名: `long_term_memory`（→ `chiebukuro_query_long_term_memory` 等）

---

## 複数 Mac 間の同期

iCloud Drive を経由した分散記憶スタイルの同期（各 Mac が独自の記憶を持ち、相互に取り込む）。

```
# 各 Mac でそれぞれ dump
/long-term-memory-dump

# 全台 dump 完了後、各 Mac でそれぞれ sync
/long-term-memory-sync
```

- dump 先: `~/Library/Mobile Documents/com~apple~CloudDocs/chiebukuro-mcp/dump/long-term-memory/`
- dump: `{hostname}_{timestamp}.ndjson` 形式で iCloud Drive へ書き出し
- sync: iCloud Drive 上の各ホスト最新ファイルを取り込み（`content_hash` による冪等処理で重複スキップ）
- 自 Mac 分を再取り込みしても安全（ゼロからの再構築に対応）

---

## 初回 Obsidian vault 取り込み

```bash
.picoruby/bin/ruby -rbundler/setup scripts/ingest_directory.rb ~/Documents/ObsidianVault \
  --source obsidian \
  --project my-vault
```

詳細は `/long-term-memory-ingest-vault` スキルを参照。

---

## skills（メンテナンス用スキル）

Claude Code のチャットでスキルを呼び出してメンテナンス操作を実行できる。
すべて `long-term-memory-` prefix 付き（タブ補完対応）。

| スキル | 用途 |
|---|---|
| `/long-term-memory-maintenance` | 何をしたいか伝えると適切なスキルに誘導（オーケストレーター） |
| `/long-term-memory-register` | PicoRuby の用意・MCP 登録 |
| `/long-term-memory-stats` | 統計・健全性チェック・チューニング確認 |
| `/long-term-memory-search` | FTS5 + ベクトル + RRF スコア付き検索 |
| `/long-term-memory-cleanup` | 不要記憶の特定・削除ワークフロー |
| `/long-term-memory-backup` | バックアップ・リストア・古いバックアップ整理 |
| `/long-term-memory-ingest-vault` | ディレクトリ一括取り込み（Obsidian vault・コードリポジトリ等） |
| `/long-term-memory-rebuild-embeddings` | モデル変更後の全件再ベクトル化 |
| `/long-term-memory-migrate` | DB スキーマのマイグレーション |
| `/long-term-memory-dump` | 複数Mac同期用 — iCloud へ NDJSON dump |
| `/long-term-memory-sync` | 複数Mac同期用 — iCloud dump を取り込み |

---

## ディレクトリ構成

```
long-term-memory/
├── lib/
│   ├── embedder.rb             # 埋め込みモデルの取得と実行、DB ごとのモデルの記録
│   ├── sentence_piece.rb       # 埋め込みモデルの tokenizer
│   ├── keyword_extractor.rb    # 要約とキーワード
│   └── memory_store.rb         # SQLite DB 操作（FTS5 + sqlite-vec + ハイブリッド検索）
├── scripts/
│   ├── start_mcp.sh            # Claude Desktop / Claude Code 起動用シェルスクリプト
│   ├── mcp_server.rb           # MCP サーバー（3ツール: Store/Delete/Stats）
│   ├── ingest_directory.rb     # ディレクトリ一括取り込み CLI
│   ├── rebuild_embeddings.rb   # 全レコード再ベクトル化
│   ├── check_embeddings.rb     # 保存済みのベクトルと、いまの埋め込みを比べる（読むだけ）
│   ├── dump_memories.rb        # DB を iCloud へ NDJSON export（複数Mac同期用）
│   ├── merge_memories.rb       # iCloud dump を DB へ取り込み（複数Mac同期用）
│   ├── analyze_memories.rb     # コサイン類似度で類似・重複記憶を検出
│   └── migrate_add_summary_keywords.rb # summary / keywords の列を足す
├── picoruby/
│   ├── Gemfile                 # PicoRuby を build する道具（commit を固定）
│   └── runtime.rb              # 入力が変わった時だけ .picoruby を用意する
├── test/                       # Development を参照
├── db/                         # memory.db は .gitignore 対象
├── .claude/                    # Claude Code の設定と、メンテナンス用スキル
├── Gemfile                     # PicoRuby で動く gem
└── Rakefile                    # .picoruby の用意と検査
```

---

## 埋め込み

`lib/embedder.rb` が公式の onnxruntime gem でモデルを動かし、`lib/sentence_piece.rb` が文を区切る。Rust の拡張は要らない。claude-session-saver-mcp と chiebukuro-mcp も、同じ中身の2つの file を持つ。

モデルは最初に使う時に、commit と sha256 を固定して `~/.cache/picoruby-mcp-server/models` に取る。先に取っておくなら `rake model`。

どのモデルで作った DB かは、`embedding_model` テーブルに記録する。記録の無い DB は `ruri-v3-310m` で作った物として扱い、追加も検索もそのモデルで続ける。1つの DB に2つのモデルのベクトルは混ざらない。

`embeddinggemma-2` へ移すには、先に chiebukuro-mcp を更新してから、1回だけ実行する:

```bash
.picoruby/bin/ruby -rbundler/setup scripts/rebuild_embeddings.rb
```

先に全件のベクトルを作り、最後に一度で入れ替える。途中で止めても DB は変わらない。

onnxruntime の版と CPU が変わっても、ベクトルは少し変わる（`ruri-v3-310m` の8bit版の実測で、0.11.1 と 0.11.9 のコサイン類似度は 0.983〜0.997）。検索はそのまま働くので、版は記録しない。`Gemfile` の onnxruntime を上げた時は、`scripts/check_embeddings.rb` で確かめ、`different` が出たら上の script で作り直す。

---

## 検索の仕組み

1. **FTS5 trigram** でクエリに部分一致するレコードを取得（3文字以上の語。記号や `AND` も文字として扱う）
2. **sqlite-vec** でクエリの埋め込みに近いベクトルを取得
3. **RRF（Reciprocal Rank Fusion）** で両結果を融合: `score = Σ 1/(60 + rank + 1)`
4. **時間減衰** を適用: `score × 0.5^(age_days / 30)`（30日で半減）
5. スコア降順でソートして返す

---

## Development

```sh
rake runtime   # CRuby 4.1.0 で PicoRuby と gem を .picoruby に用意する
rake           # 入力が変わっていれば用意し直し、静的検査の後、残りの test を並べて回す
```

`picoruby/runtime.rb` は、`picoruby/` の file、Ruby・compiler・library の版、compiler が読む環境変数の中身が変わった時だけ PicoRuby を build する。binary は入力の指紋を名前にして `~/.cache/picoruby-mcp-server` に置くので、同じ入力の clone や server は build し直さない。[ccache](https://ccache.dev) が `PATH` にあれば、build は違う所だけを compile する。

| 検査 | 見る物 |
| --- | --- |
| `test/test_*.rb` | `lib` と `scripts` の class と method（PicoRuby の中で動かす） |
| `test/embedding_test.rb` | `ruri-v3-310m` の token の列が記録と完全に一致し、ベクトルのコサイン類似度が 0.999999 以上か。モデルの取得 |
| `rake test:model` | 本物の2つのモデルが、公式の tokenizers gem と onnxruntime を CRuby で動かした答えと同じか（モデルを取るので、`rake` には入れない） |
| `test/scripts_test.rb` | CLI の出力、終了 status、DB の中身 |
| `test/start_test.rb` | `start_mcp.sh`: どの directory からでも起動するか |
| `test/server_test.rb` | この server: ツール、DB に残る物、signal、同時の保存 |
| `test/sdk_test.rb` | mcp gem が PicoRuby でも CRuby と同じに動くか |
| `test/runtime_test.rb` | PicoRuby を作り直す条件 |
| RuboCop（`Lint` だけ） | CRuby で動く code の誤り |
| `mrbc -c` | PicoRuby で動く code の構文 |
| `test/contents_test.rb` | commit する file への token や個人の path の混入と、静的検査から漏れる file |

`test/golden_*.json` は、CRuby と informers gem で動かした時の`ruri-v3-310m` の頃の結果の記録（作り方は commit 0b61479 の `test/record.rb`）。test は code を写した一時の directory で動くので、`db/memory.db` に触らない。モデルは `test/support/fixture_model.rb` が作る、同じ形の小さな物を使う。本物のモデルでは `scripts/check_embeddings.rb` で確かめる。

### PicoRuby の注意

- `.picoruby/bin/bundle` は `PATH` の `ruby` で動く。PicoRuby の gem を入れる時は `.picoruby/bin/ruby .picoruby/bin/bundle` と呼ぶ。
- `$stdin.gets` が待つ間は SIGTERM と SIGINT を処理しないので、server は両方を `SYSTEM_DEFAULT` にする。
- `Digest::SHA256.hexdigest(nil)` が例外にならない。
- `HOME` が無いと起動しない。

---

## 謝辞

sqlite-vec を使ったハイブリッド検索の実装にあたり、以下の記事を参考にしました。

- [sqlite-vec で作る全文検索×ベクトル検索ハイブリッドシステム](https://zenn.dev/noprogllama/articles/7c24b2c2410213) — noprogllama

---

## License

[MIT License](LICENSE) © 2026 Toshiaki "bash" KOSHIBA
