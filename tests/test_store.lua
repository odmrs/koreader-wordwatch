-- SPDX-License-Identifier: GPL-3.0-or-later
local SQLite = require("tests.sqlite")

local function open(path, binding)
	local ok, Store = pcall(require, "wordwatch/store")
	assert(ok, "Word Watch SQLite store is unavailable")
	return Store.open(path, binding or SQLite)
end

local function occurrence(anchor, word, context)
	return { word = word or "run", anchor = anchor, context = context }
end

local function temporaryDatabase(action)
	local path = os.tmpname()
	local ok, err = xpcall(function()
		action(path)
	end, debug.traceback)
	os.remove(path)
	os.remove(path .. "-journal")
	os.remove(path .. "-wal")
	os.remove(path .. "-shm")
	assert(ok, err)
end

local function execute(conn, sql)
	local stmt = conn:prepare(sql)
	local ok, err = pcall(stmt.step, stmt)
	stmt:close()
	assert(ok, err)
end

local function databaseBytes(path)
	local file = assert(io.open(path, "rb"))
	local content = assert(file:read("*a"))
	assert(file:close())
	return content
end

return function(test, equal)
	test("Watching excludes every matching baseline anchor and leaves the book count at zero", function()
		local store = assert(open(":memory:"))
		assert(store:watch("run", "en", "a", {
			occurrence("/a.1"),
			occurrence("/a.9"),
			occurrence("/a.9"),
			occurrence("/b.0", "runs"),
		}, "A"))
		local row = store:list()[1]
		equal(row.count, 0)
		equal(row.book_count, 0)
		equal(#row.books, 0)
		equal(row.last_seen_at, nil)
		equal(row.context, nil)
		equal(type(row.started_at), "number")
		equal(type(row.created_at), "number")
		equal(type(row.updated_at), "number")
		equal(
			store:record("a", "A", {
				occurrence("/a.1"),
				occurrence("/a.9"),
				occurrence("/b.0"),
				occurrence("/a.20", "running"),
			}),
			1
		)
		equal(store:list()[1].count, 1)
		assert(store:close())
	end)

	test("Revisits and reopens deduplicate but distinct anchors and books count", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			local page = {
				occurrence("/a.1", "run", "Run away."),
				occurrence("/a.9", "run", "Run again."),
				occurrence("/a.1"),
			}
			equal(store:record("a", "A", page), 2)
			equal(store:record("a", "A", page), 0)
			assert(store:close())
			store = assert(open(path))
			equal(store:record("a", "A", { occurrence("/a.9"), occurrence("/a.12") }), 1)
			equal(store:record("b", "B", { occurrence("/a.1") }), 1)
			local row = store:list()[1]
			equal(row.status, "active")
			equal(row.count, 4)
			equal(row.book_count, 2)
			equal(row.books[1].id, "a")
			equal(row.books[1].title, "A")
			equal(row.books[1].count, 3)
			equal(row.books[2].id, "b")
			equal(row.books[2].title, "B")
			equal(row.books[2].count, 1)
			equal(row.context, "Run again.")
			equal(type(row.last_seen_at), "number")
			assert(store:close())
		end)
	end)

	test("Each watch counts its own anchors within the same book", function()
		local store = assert(open(":memory:"))
		assert(store:watch("go", "en", "a", {}, "A"))
		assert(store:watch("run", "en", "a", {}, "A"))
		equal(store:record("a", "A", { occurrence("/a", "go"), occurrence("/a"), occurrence("/a", "gone") }), 2)
		equal(store:list()[1].count, 1)
		equal(store:list()[2].count, 1)
		assert(store:close())
	end)

	test("Learned and stopped watches pause counts, then rewatch begins a clean epoch", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			equal(store:record("a", "A", { occurrence("/a.1") }), 1)
			assert(store:setStatus("run", "en", "learned"))
			equal(store:list()[1].status, "learned")
			equal(store:activeWords().run, nil)
			equal(store:record("a", "A", { occurrence("/a.20") }), 0)
			equal(store:list()[1].count, 1)
			assert(store:setStatus("run", "en", "stopped"))
			equal(store:list()[1].status, "stopped")
			equal(store:setStatus("run", "en", "active"), nil)
			equal(store:setStatus("run", "en", "invalid"), nil)
			assert(store:watch("run", "en", "a", { occurrence("/a.20") }, "A"))
			equal(store:list()[1].epoch, 2)
			equal(store:list()[1].count, 0)
			equal(store:list()[1].book_count, 0)
			equal(store:record("a", "A", { occurrence("/a.1"), occurrence("/a.20") }), 1)
			assert(store:watch("run", "en", "a", { occurrence("/a.1") }, "A"))
			equal(store:list()[1].epoch, 2)
			equal(store:list()[1].count, 1)
			assert(store:close())
			local conn = SQLite.open(path)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM epochs WHERE count = 1")), 2)
			conn:close()
		end)
	end)

	test("Deletion frees a watch and removes all of its epochs and anchors", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", { occurrence("/baseline") }, "A"))
			equal(store:record("a", "A", { occurrence("/a") }), 1)
			assert(store:setStatus("run", "en", "stopped"))
			assert(store:watch("run", "en", "a", {}, "A"))
			assert(store:delete("run", "en"))
			equal(#store:list(), 0)
			assert(store:close())
			local conn = SQLite.open(path)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM epochs")), 0)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM encounters")), 0)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM book_counts")), 0)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM books")), 0)
			conn:close()
		end)
	end)

	test("At most 500 watches are active and stopping one makes room", function()
		local store = assert(open(":memory:"))
		for i = 1, 500 do
			assert(store:watch("word" .. i, "en", "a", {}, "A"))
		end
		local result, err = store:watch("extra", "en", "a", {}, "A")
		equal(result, nil)
		equal(err, "active_watch_limit")
		equal(#store:list(), 500)
		assert(store:watch("word500", "en", "a", {}, "A"))
		assert(store:setStatus("word500", "en", "stopped"))
		assert(store:watch("extra", "en", "a", {}, "A"))
		equal(store:watch("word500", "en", "a", {}, "A"), nil)
		equal(#store:list(), 501)
		assert(store:close())
	end)

	test("User values containing SQL syntax are bound as literal data", function()
		local store = assert(open(":memory:"))
		local word = "x'); DROP TABLE watches; --"
		local id = "quote's edition;2"
		local title = "Reader's Guide;"
		local text = "It's his “quote”;\nnext line"
		assert(store:watch(word, "en", id, {}, title))
		equal(store:record(id, title, { occurrence("/a.1';", word, text) }), 1)
		local row = store:list()[1]
		equal(row.word, word)
		equal(row.books[1].title, title)
		equal(row.context, text)
		assert(store:close())
	end)

	test("Absolute document paths never become book IDs or titles", function()
		local store = assert(open(":memory:"))
		equal(store:watch("run", "en", "/synthetic/local/book.epub", {}, nil), nil)
		assert(store:watch("run", "en", "a", {}, "/synthetic/local/book.epub"))
		equal(store:record("a", "C:\\synthetic\\book.epub", { occurrence("/a") }), 1)
		equal(store:list()[1].books[1].title, nil)
		equal(store:record("b", "file:///synthetic/local/book.epub", { occurrence("/a") }), 1)
		equal(store:list()[1].books[2].title, nil)
		assert(store:close())
	end)

	test("Corrupt files and unrelated or unsupported databases are refused intact", function()
		temporaryDatabase(function(path)
			local original = "This synthetic data must be preserved.\n"
			local file = assert(io.open(path, "wb"))
			assert(file:write(original))
			assert(file:close())
			local store, err = open(path)
			equal(store, nil)
			assert(err)
			file = assert(io.open(path, "rb"))
			equal(file:read("*a"), original)
			assert(file:close())

			assert(os.remove(path))
			local conn = SQLite.open(path)
			conn:exec("CREATE TABLE outside_wordwatch (text TEXT)")
			conn:close()
			equal(open(path), nil)
			conn = SQLite.open(path)
			equal(conn:rowexec("SELECT name FROM sqlite_master WHERE type = 'table'"), "outside_wordwatch")
			conn:close()

			assert(os.remove(path))
			store = assert(open(path))
			assert(store:close())
			conn = SQLite.open(path)
			conn:exec("PRAGMA user_version = 99")
			conn:close()
			equal(open(path), nil)
			conn = SQLite.open(path)
			equal(tonumber(conn:rowexec("PRAGMA user_version")), 99)
			conn:close()
		end)
	end)

	test("Database open refuses orphaned encounters and counts without modifying the file", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			equal(store:record("a", "A", { occurrence("/encounter") }), 1)
			assert(store:close())

			local conn = SQLite.open(path)
			conn:exec("PRAGMA foreign_keys = OFF; DELETE FROM books")
			equal(conn:rowexec("PRAGMA quick_check(1)"), "ok")
			conn:close()

			local before = databaseBytes(path)
			local result, err = open(path)
			equal(result, nil)
			assert(err and err:find("database_foreign_key_check_failed", 1, true))
			equal(databaseBytes(path), before)
		end)
	end)

	test("Database open refuses a watch with a missing current epoch without modifying the file", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			assert(store:close())

			local conn = SQLite.open(path)
			conn:exec("UPDATE watches SET epoch = epoch + 1")
			equal(conn:rowexec("PRAGMA quick_check(1)"), "ok")
			equal(conn:rowexec("PRAGMA foreign_key_check"), nil)
			conn:close()

			local before = databaseBytes(path)
			local result, err = open(path)
			equal(result, nil)
			assert(err and err:find("database_current_epoch_missing", 1, true))
			equal(databaseBytes(path), before)
		end)
	end)

	test("An SQLite write failure rolls back all encounter and aggregate changes", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			local conn = SQLite.open(path)
			execute(
				conn,
				[[
                CREATE TRIGGER fail_synthetic_insert BEFORE INSERT ON encounters
                WHEN NEW.anchor = '/failed' BEGIN SELECT RAISE(ABORT, 'synthetic write failure'); END
            ]]
			)
			local result, err = store:record("a", "A", { occurrence("/ok"), occurrence("/failed") })
			equal(result, nil)
			assert(err and err:find("synthetic write failure", 1, true), "Expected the real SQLite write failure")
			equal(store:list()[1].count, 0)
			equal(store:list()[1].book_count, 0)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM encounters")), 0)
			conn:exec("DROP TRIGGER fail_synthetic_insert")
			equal(store:record("a", "A", { occurrence("/ok"), occurrence("/failed") }), 2)
			equal(store:list()[1].count, 2)
			assert(store:close())
			conn:close()
		end)
	end)

	test("An SQLite aggregate failure rolls back updates and allows a clean retry", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			equal(store:record("a", "A", { occurrence("/old", "run", "Original context") }), 1)
			local conn = SQLite.open(path)
			execute(
				conn,
				[[
                CREATE TRIGGER fail_synthetic_book_count BEFORE UPDATE ON book_counts
                BEGIN SELECT RAISE(ABORT, 'synthetic aggregate failure'); END
            ]]
			)
			local result, err = store:record("a", "Changed title", { occurrence("/new", "run", "New context") })
			equal(result, nil)
			assert(err and err:find("synthetic aggregate failure", 1, true))
			local row = store:list()[1]
			equal(row.count, 1)
			equal(row.books[1].count, 1)
			equal(row.books[1].title, "A")
			equal(row.context, "Original context")
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM encounters")), 1)
			conn:exec("DROP TRIGGER fail_synthetic_book_count")
			equal(store:record("a", "A", { occurrence("/new") }), 1)
			assert(store:close())
			conn:close()
		end)
	end)

	test("Concurrent connections cannot double count and recover when a write lock clears", function()
		temporaryDatabase(function(path)
			local first = assert(open(path))
			local second = assert(open(path))
			local page = { occurrence("/a") }
			assert(first:watch("run", "en", "a", {}, "A"))
			local lock = SQLite.open(path)
			lock:exec("BEGIN IMMEDIATE")
			equal(second:record("a", "A", {}), 0)
			local result, err = second:record("a", "A", page)
			equal(result, nil)
			assert(err and err:find("locked", 1, true))
			lock:exec("ROLLBACK")
			lock:close()
			equal(second:record("a", "A", page), 1)
			equal(first:record("a", "A", page), 0)
			equal(second:list()[1].count, 1)
			assert(first:close())
			assert(second:close())
		end)
	end)

	test("A failed rewatch rolls back its new epoch and retains the stopped state", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			equal(store:record("a", "A", { occurrence("/a") }), 1)
			assert(store:setStatus("run", "en", "stopped"))
			local conn = SQLite.open(path)
			execute(
				conn,
				[[
                CREATE TRIGGER fail_baseline BEFORE INSERT ON encounters
                WHEN NEW.anchor = '/failed' BEGIN SELECT RAISE(ABORT, 'synthetic baseline failure'); END
            ]]
			)
			equal(store:watch("run", "en", "a", { occurrence("/b"), occurrence("/failed") }, "A"), nil)
			local row = store:list()[1]
			equal(row.status, "stopped")
			equal(row.epoch, 1)
			equal(row.count, 1)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM epochs")), 1)
			equal(tonumber(conn:rowexec("SELECT COUNT(*) FROM encounters")), 1)
			conn:close()
			assert(store:close())
		end)
	end)

	test("Closing an interrupted SQLite write preserves the last committed counts", function()
		temporaryDatabase(function(path)
			local store = assert(open(path))
			assert(store:watch("run", "en", "a", {}, "A"))
			equal(store:record("a", "A", { occurrence("/a") }), 1)
			assert(store:close())
			local conn = SQLite.open(path)
			conn:exec("BEGIN IMMEDIATE; UPDATE epochs SET count = 100")
			conn:close()
			store = assert(open(path))
			equal(store:list()[1].count, 1)
			equal(store:record("a", "A", { occurrence("/a") }), 0)
			assert(store:close())
		end)
	end)
end
