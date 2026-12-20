std = "lua52"

-- Factorio 2.0 read-only runtime / data-stage globals
read_globals = {
  "commands",
  "data",
  "defines",
  "game",
  "helpers",
  "log",
  "mods",
  "prototypes",
  "rcon",
  "remote",
  "rendering",
  "script",
  "serpent",
  "settings",
  "storage",
  "table_size",
}

exclude_files = {
  "assets/**",
  "dist/**",
}

max_line_length = 120

-- Pure-Lua modules must not depend on Factorio engine globals
files["scripts/lib"] = {
  std = "lua52",
  read_globals = {},
  globals = {},
}

-- Busted test specs
files["spec"] = {
  std = "lua52+busted",
  read_globals = {},
  globals = {},
}
