class RuriEmbedding
  # tokenizer.json の Unigram を読み、文を token の番号の列にする。Hugging Face の tokenizers 0.22 と同じ列を返す。
  # ruri-v3 の組み合わせ (normalizer 無し、Metaspace、前後の特別な token) だけを扱い、ほかの形は読む時に断る。
  class UnigramTokenizer
    UNKNOWN_PENALTY = 10.0
    METASPACE = { "type" => "Metaspace", "prepend_scheme" => "never", "split" => false }.freeze
    # tokenizers の \w と \s。
    WORD = '[\p{Alpha}\p{M}\p{Nd}\p{Pc}\u200c\u200d]'.freeze
    SPACES_AT_START = /\A[[:space:]]+/
    SPACES_AT_END = /[[:space:]]+\z/
    WORD_AT_START = /\A#{WORD}/
    WORD_AT_END = /#{WORD}\z/

    def initialize(definition, max_length: nil)
      @max_length = max_length
      read_model(definition["model"])
      read_metaspace(definition["normalizer"], definition["pre_tokenizer"])
      @before, @after = read_template(definition["post_processor"])
      # tokenizers は normalized でない物を先に、残りを後に切り出す。
      @added = (definition["added_tokens"] || []).partition { |token| !token["normalized"] }.map { |tokens| matcher(tokens) }.compact
    end

    def encode(text)
      parts = @added.inject([text]) do |pieces, (pattern, tokens)|
        pieces.flat_map { |piece| piece.is_a?(String) ? split_added(piece, pattern, tokens) : [piece] }
      end
      ids = parts.flat_map { |part| part.is_a?(String) ? encode_piece(part.gsub(" ", @replacement)) : [part] }
      # 上限の無い model では、桁外れに大きな数が入っている。
      ids = ids.first(@max_length - @before.size - @after.size) if @max_length && ids.size > @max_length - @before.size - @after.size
      @before + ids + @after
    end

    private

    def read_model(model)
      unsupported("model", model&.fetch("type", nil)) unless model && model["type"] == "Unigram" && model["unk_id"]
      @unknown = model["unk_id"]
      @ids = {}
      @scores = []
      @longest = 1
      model["vocab"].each_with_index do |(piece, score), id|
        @ids[piece] = id
        @scores << score.to_f
        size = piece.size
        @longest = size if size > @longest
      end
      @unknown_score = @scores.min - UNKNOWN_PENALTY
      @bytes = Array.new(256) { |byte| @ids[format("<0x%02X>", byte)] } if model["byte_fallback"]
    end

    def read_metaspace(normalizer, metaspace)
      unsupported("normalizer", normalizer) if normalizer
      unsupported("pre_tokenizer", metaspace) unless metaspace && METASPACE.all? { |key, value| metaspace[key] == value }
      @replacement = metaspace["replacement"]
    end

    # 文の前と後に足す token の番号。
    def read_template(processor)
      unsupported("post_processor", processor) unless processor && processor["type"] == "TemplateProcessing"
      special = processor["special_tokens"]
      ids = processor["single"].map { |part| part["Sequence"] ? nil : special.fetch(part.dig("SpecialToken", "id"))["ids"] }
      unsupported("post_processor", processor) unless ids.count(nil) == 1
      [ids.take_while { |part| part }.flatten, ids.drop_while { |part| part }.compact.flatten]
    end

    def unsupported(name, value) = raise(ArgumentError, "tokenizer.json has an unsupported #{name}: #{value.inspect}")

    # 文に現れたらそのまま1つの token にする語。同じ所から始まる語は長い方を取る。
    def matcher(tokens)
      return if tokens.empty?
      contents = tokens.map { |token| token["content"] }.sort_by { |content| -content.bytesize }
      [Regexp.union(contents), tokens.to_h { |token| [token["content"], token] }]
    end

    def split_added(text, pattern, tokens)
      parts = []
      done = position = 0
      while (match = text.match(pattern, position))
        start = match.begin(0)
        position = stop = match.end(0)
        token = tokens.fetch(match[0])
        next if token["single_word"] && (text[0, start].match?(WORD_AT_END) || text[stop..].match?(WORD_AT_START))
        start = [start - text[0, start][SPACES_AT_END].to_s.size, done].max if token["lstrip"]
        stop += text[stop..][SPACES_AT_START].to_s.size if token["rstrip"]
        parts << text[done...start] if done < start
        parts << (@ids[token["content"]] || token["id"])
        done = stop
      end
      parts << text[done..] if done < text.size
      parts
    end

    # score の和が最大になる区切り (Viterbi)。同点なら先に見つけた方を残す。
    def encode_piece(text)
      ends = [0]
      text.each_char { |char| ends << (ends.last + char.bytesize) }
      size = ends.size - 1
      best = [0.0]
      from = []
      chosen = []
      start = 0
      while start < size
        base = best[start]
        offset = ends[start]
        single = false
        stop = start + 1
        limit = start + @longest
        limit = size if limit > size
        while stop <= limit
          id = @ids[text.byteslice(offset, ends[stop] - offset)]
          if id
            single = true if stop == start + 1
            score = base + @scores[id]
            if from[stop].nil? || score > best[stop]
              best[stop] = score
              from[stop] = start
              chosen[stop] = id
            end
          end
          stop += 1
        end
        unless single
          stop = start + 1
          score = base + @unknown_score
          if from[stop].nil? || score > best[stop]
            best[stop] = score
            from[stop] = start
            chosen[stop] = @unknown
          end
        end
        start += 1
      end
      read_path(text, ends, from, chosen)
    end

    # 続いた未知の文字は1つにまとめ、語彙の語、byte の token、<unk> の順に当てはめる。
    def read_path(text, ends, from, chosen)
      ids = []
      stop = ends.size - 1
      unknown_stop = nil
      while stop > 0
        start = from[stop]
        if chosen[stop] == @unknown
          unknown_stop ||= stop
        else
          ids.concat(unknown_ids(text, ends[stop], ends[unknown_stop]).reverse) if unknown_stop
          unknown_stop = nil
          ids << chosen[stop]
        end
        stop = start
      end
      ids.concat(unknown_ids(text, 0, ends[unknown_stop]).reverse) if unknown_stop
      ids.reverse
    end

    def unknown_ids(text, start, stop)
      piece = text.byteslice(start, stop - start)
      return [@ids[piece]] if @ids[piece]
      ids = piece.bytes.map { |byte| @bytes[byte] } if @bytes
      ids&.all? ? ids : [@unknown]
    end
  end
end
