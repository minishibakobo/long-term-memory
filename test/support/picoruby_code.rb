# PicoRuby で動く Ruby の file。mrbc で構文を調べる。ほかの Ruby の file は CRuby で動き、RuboCop で調べる。
PICORUBY_CODE = Dir.glob(
  %w[lib/**/*.rb scripts/**/*.rb test/test_*.rb test/fake_model.rb test/model_check.rb test/support/embed_texts.rb test/support/old_model.rb test/support/read_database.rb],
  base: File.expand_path("../..", __dir__)
).freeze
