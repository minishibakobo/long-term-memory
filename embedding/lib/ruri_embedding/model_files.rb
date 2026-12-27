require "fileutils"

class RuriEmbedding
  # Hugging Face の model の file。手元に無い物だけを、最初に使う時に取る。
  # 置き場は informers gem と同じなので、informers が取った物はそのまま使える。
  class ModelFiles
    HOST = "https://huggingface.co".freeze

    def initialize(model)
      @model = model
      cache = ENV["XDG_CACHE_HOME"] || File.join(ENV.fetch("HOME"), ".cache")
      @directory = File.join(cache, "informers", model)
    end

    def path(name)
      path = File.join(@directory, name)
      download(name, path) unless File.exist?(path)
      path
    end

    private

    # 途中で止まった file を使わないよう、別の名前で取り終えてから置く。
    def download(name, path)
      url = "#{HOST}/#{@model}/resolve/main/#{name}"
      warn "downloading #{url}"
      FileUtils.mkdir_p(File.dirname(path))
      temporary = "#{path}.#{Process.pid}"
      done = system("curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3", "--retry-all-errors", "--output", temporary, url)
      raise "could not download #{url}" unless done
      File.rename(temporary, path)
    ensure
      FileUtils.rm_f(temporary) if temporary
    end
  end
end
