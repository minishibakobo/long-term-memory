---
name: long-term-memory-register
description: long-term-memory の PicoRuby を用意し、MCP を登録する。新しい Mac での初回と、git pull の後に実行する。
---

# long-term-memory 登録セットアップ

> コマンドは repo の root で実行する。

保存は MCP ツール経由で明示的に行うので、hook は登録しない。登録対象は MCP サーバーのみ。

## Step 1: PicoRuby と gem を用意する

CRuby 4.1.0 (`.ruby-version`)、git、C compiler、OpenSSL、libffi が要る。server は PicoRuby で動き、CRuby は build と検査にだけ使う。

```bash
rake runtime
```

入力が変わっていなければ何もしない。build は数分かかる。macOS で OpenSSL が見つからない時は、`CFLAGS="-I$(brew --prefix openssl@3)/include" LDFLAGS="-L$(brew --prefix openssl@3)/lib"` を前に付ける。

## Step 2: 埋め込みモデルを用意する

```bash
.picoruby/bin/ruby -rbundler/setup -e 'require "ruri_embedding"; puts RuriEmbedding.new.embed("確認").size'
```

`768` と出れば良い。モデルが `~/.cache/informers/mochiya98/ruri-v3-310m-onnx/` に無ければ、この時に Hugging Face から取る。

## Step 3: 持っている記憶の vector と比べる

`db/memory.db` がある時だけ行う。DB は読むだけ。

```bash
.picoruby/bin/ruby -rbundler/setup scripts/check_embeddings.rb
```

`different: 0` なら、記憶の vector はそのまま使える。

## Step 4: Claude Desktop MCP を登録

```bash
DESKTOP_CONFIG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
COMMAND="$(git rev-parse --show-toplevel)/scripts/start_mcp.sh"

[ -f "$DESKTOP_CONFIG" ] || echo '{}' > "$DESKTOP_CONFIG"

if jq -e '.mcpServers["long-term-memory"]' "$DESKTOP_CONFIG" > /dev/null 2>&1; then
  echo "Claude Desktop MCP はすでに登録済み。"
else
  jq --arg command "$COMMAND" '.mcpServers["long-term-memory"] = { "command": $command }' "$DESKTOP_CONFIG" > "$DESKTOP_CONFIG.new" && mv "$DESKTOP_CONFIG.new" "$DESKTOP_CONFIG"
  echo "Claude Desktop MCP を登録しました。"
fi
```

## Step 5: Claude Code MCP 確認

```bash
jq '.mcpServers["long-term-memory"]' .claude/settings.json
```

`command` がこの Mac の `scripts/start_mcp.sh` を指していれば OK。

## Step 6: 起動確認

```bash
echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | scripts/start_mcp.sh
```

3つのツールが返れば OK。**Claude Desktop** と **Claude Code** を再起動すると反映される。

---

## トラブルシューティング

| 症状 | 原因 | 対処 |
|---|---|---|
| `PicoRuby is not built` | `.picoruby` が無い | Step 1 を実施 |
| `could not download https://huggingface.co/...` | モデルを取れない | network を確認して Step 2 を再実施 |
| `tokenizer.json has an unsupported ...` | モデルの tokenizer の形が変わった | `embedding/lib/ruri_embedding/unigram_tokenizer.rb` が扱う形か確認 |
| ツールが Claude に出ない | 設定の JSON の誤り、または再起動していない | Step 4〜6 を確認 |

### DB の状態確認（モデルのロードなし）

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/memory_store'
class StubEmbedder
  VECTOR_SIZE = 768
  def embed(t); [0.0] * 768; end
end
store = MemoryStore.new('db/memory.db', embedder: StubEmbedder.new)
puts store.stats.inspect
store.close
"
```
