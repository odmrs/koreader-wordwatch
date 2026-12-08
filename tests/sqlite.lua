-- SPDX-License-Identifier: GPL-3.0-or-later
-- Use KOReader's unmodified binding with the system SQLite library on desktop.
local ffi = require("ffi")
local downloaded = io.open(".deps/lua-ljsqlite3/init.lua", "rb")
assert(downloaded, "Run python3 tests/setup_sqlite.py before running the SQLite tests")
downloaded:close()

local function loadPosix()
	-- These are the only POSIX declarations needed by the SQLite binding.
	ffi.cdef("void free(void *ptr);")
	return true
end

local old_loader = ffi.loadlib
local old_posix = package.preload["ffi/posix_h"]
ffi.loadlib = function(name)
	return ffi.load(name)
end
package.preload["ffi/posix_h"] = loadPosix

local ok, sqlite = pcall(require, "lua-ljsqlite3/init")
ffi.loadlib = old_loader
package.preload["ffi/posix_h"] = old_posix
assert(ok, sqlite)
return sqlite
