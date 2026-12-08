std = "luajit"
max_line_length = 120
globals = { "G_reader_settings" }
files["tests/"] = { std = "+busted" }
exclude_files = { ".deps/", "dist/" }
self = false
