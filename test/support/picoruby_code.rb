# PicoRuby で動く Ruby の file。mrbc で構文を調べる。ほかの Ruby の file は CRuby で動き、RuboCop で調べる。
PICORUBY_CODE = Dir.glob(
  %w[lib/**/*.rb scripts/**/*.rb embedding/lib/**/*.rb test/test_*.rb test/support/embed_texts.rb test/support/read_database.rb],
  base: File.expand_path("../..", __dir__)
).freeze
