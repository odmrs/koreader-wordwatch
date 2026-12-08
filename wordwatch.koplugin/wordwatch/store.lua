-- SPDX-License-Identifier: GPL-3.0-or-later
local Store = {}
Store.__index = Store

local MAX_ACTIVE = 500
local APPLICATION_ID = 0x57574348 -- WWCH
local SCHEMA_VERSION = 1
local DEFAULT_LANGUAGE = "en"

local schema = [[
    CREATE TABLE watches (
        id INTEGER PRIMARY KEY,
        word TEXT NOT NULL,
        language TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('active', 'learned', 'stopped')),
        epoch INTEGER NOT NULL CHECK (epoch > 0),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE (word, language)
    );
    CREATE INDEX active_watches ON watches (status, language);
    CREATE TABLE epochs (
        watch_id INTEGER NOT NULL REFERENCES watches (id) ON DELETE CASCADE,
        epoch INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        count INTEGER NOT NULL DEFAULT 0 CHECK (count >= 0),
        last_seen_at INTEGER,
        context TEXT,
        PRIMARY KEY (watch_id, epoch)
    ) WITHOUT ROWID;
    CREATE TABLE books (
        id TEXT PRIMARY KEY NOT NULL,
        title TEXT
    ) WITHOUT ROWID;
    CREATE TABLE encounters (
        watch_id INTEGER NOT NULL,
        epoch INTEGER NOT NULL,
        book_id TEXT NOT NULL REFERENCES books (id),
        anchor TEXT NOT NULL,
        baseline INTEGER NOT NULL CHECK (baseline IN (0, 1)),
        PRIMARY KEY (watch_id, epoch, book_id, anchor),
        FOREIGN KEY (watch_id, epoch) REFERENCES epochs (watch_id, epoch) ON DELETE CASCADE
    ) WITHOUT ROWID;
    CREATE INDEX encounters_by_book ON encounters (book_id);
    CREATE TABLE book_counts (
        watch_id INTEGER NOT NULL,
        epoch INTEGER NOT NULL,
        book_id TEXT NOT NULL REFERENCES books (id),
        count INTEGER NOT NULL CHECK (count > 0),
        PRIMARY KEY (watch_id, epoch, book_id),
        FOREIGN KEY (watch_id, epoch) REFERENCES epochs (watch_id, epoch) ON DELETE CASCADE
    ) WITHOUT ROWID;
    CREATE INDEX book_counts_by_book ON book_counts (book_id);
    PRAGMA application_id = 0x57574348;
    PRAGMA user_version = 1;
]]

local insert_encounter = [[
    INSERT INTO encounters (watch_id, epoch, book_id, anchor, baseline)
    VALUES (?, ?, ?, ?, ?)
    ON CONFLICT (watch_id, epoch, book_id, anchor) DO NOTHING
    RETURNING 1
]]

local function withStatement(conn, sql, action, ...)
	local statement = conn:prepare(sql)
	local ok, result = pcall(action, statement, ...)
	statement:close()
	if not ok then
		error(result, 0)
	end
	return result
end

local function collectRows(statement, ...)
	local rows = {}
	statement:bind(...)
	for row in statement:rows() do
		rows[#rows + 1] = row
	end
	return rows
end

local function query(conn, sql, ...)
	return withStatement(conn, sql, collectRows, ...)
end

local function firstRow(conn, sql, ...)
	return query(conn, sql, ...)[1]
end

local function scalar(conn, sql, ...)
	local row = firstRow(conn, sql, ...)
	return row and row[1]
end

local function perform(action)
	local ok, result = pcall(action)
	if ok then
		return result
	end
	return nil, result
end

local function transaction(conn, action)
	return perform(function()
		query(conn, "BEGIN IMMEDIATE")
		local ok, result = pcall(function()
			local value = action()
			query(conn, "COMMIT")
			return value
		end)
		if not ok then
			local rolled_back, rollback_error = pcall(query, conn, "ROLLBACK")
			if not rolled_back then
				-- Some SQLite errors already roll back. Preserve the original error.
				result = tostring(result) .. "\n" .. tostring(rollback_error)
			end
			error(result, 0)
		end
		return result
	end)
end

local function initialize(conn)
	conn:set_busy_timeout(100)
	conn:exec("PRAGMA foreign_keys = ON")
	local ok, err = transaction(conn, function()
		assert(scalar(conn, "PRAGMA quick_check(1)") == "ok", "database_integrity_check_failed")
		local version = tonumber(scalar(conn, "PRAGMA user_version"))
		local application_id = tonumber(scalar(conn, "PRAGMA application_id"))
		if version == 0 and application_id == 0 then
			local objects = scalar(conn, "SELECT COUNT(*) FROM sqlite_master")
			assert(tonumber(objects) == 0, "unrecognized_database")
			conn:exec(schema)
		else
			assert(application_id == APPLICATION_ID, "unrecognized_database")
			assert(version == SCHEMA_VERSION, "unsupported_schema_version")
			local tables = scalar(
				conn,
				[[
                SELECT COUNT(*) FROM sqlite_master
                WHERE type = 'table' AND name IN ('watches', 'epochs', 'books', 'encounters', 'book_counts')
            ]]
			)
			assert(tonumber(tables) == 5, "incomplete_database_schema")
			assert(
				not scalar(conn, "SELECT 1 FROM pragma_foreign_key_check LIMIT 1"),
				"database_foreign_key_check_failed"
			)
			local missing_epoch = scalar(
				conn,
				[[
                SELECT 1 FROM watches w
                WHERE NOT EXISTS (
                    SELECT 1 FROM epochs e WHERE e.watch_id = w.id AND e.epoch = w.epoch
                )
                LIMIT 1
            ]]
			)
			assert(not missing_epoch, "database_current_epoch_missing")
		end
		return true
	end)
	assert(ok, err)
end

function Store.open(path, sqlite)
	local conn
	local store, err = perform(function()
		sqlite = sqlite or require("lua-ljsqlite3/init")
		conn = sqlite.open(path)
		initialize(conn)
		return setmetatable({ conn = conn }, Store)
	end)
	if not store and conn then
		pcall(conn.close, conn)
	end
	return store, err
end

local function nonempty(text)
	return type(text) == "string" and text ~= "" and not text:find("\0", 1, true)
end

local function isPath(text)
	return text:match("^%s*[/\\]") or text:match("^%s*%a:[/\\]") or text:lower():match("^%s*file:")
end

local function validateBook(book_id)
	assert(nonempty(book_id) and not book_id:find("[/\\]") and not isPath(book_id), "invalid_book_identity")
end

local function upsertBook(conn, book_id, title)
	if not nonempty(title) or isPath(title) then
		title = nil
	end
	query(
		conn,
		[[
        INSERT INTO books (id, title) VALUES (?, ?)
        ON CONFLICT (id) DO UPDATE SET title = excluded.title
        WHERE excluded.title IS NOT NULL AND excluded.title IS NOT books.title
    ]],
		book_id,
		title
	)
end

local function validateOccurrences(occurrences)
	assert(type(occurrences) == "table", "invalid_occurrences")
	local length, seen = #occurrences, 0
	for index, occurrence in pairs(occurrences) do
		assert(type(index) == "number" and index % 1 == 0 and index >= 1 and index <= length, "invalid_occurrences")
		assert(
			type(occurrence) == "table"
				and nonempty(occurrence.word)
				and nonempty(occurrence.anchor)
				and (occurrence.context == nil or type(occurrence.context) == "string"),
			"invalid_occurrence"
		)
		seen = seen + 1
	end
	assert(seen == length, "invalid_occurrences")
end

local function assertWatchKey(word, language)
	assert(nonempty(word) and nonempty(language), "invalid_watch_key")
end

local function watchRow(conn, word, language)
	return firstRow(conn, "SELECT id, status, epoch FROM watches WHERE word = ? AND language = ?", word, language)
end

local function saveEncounter(statement, watch_id, epoch, book_id, anchor, baseline)
	statement:reset():bind(watch_id, epoch, book_id, anchor, baseline)
	if statement:step() then
		statement:step()
		return true
	end
	return false
end

function Store:watch(word, language, book_id, baseline_occurrences, title)
	local conn = self.conn
	return transaction(conn, function()
		assertWatchKey(word, language)
		validateBook(book_id)
		validateOccurrences(baseline_occurrences)

		local existing = watchRow(conn, word, language)
		if existing and existing[2] == "active" then
			return true
		end
		local active_count = scalar(conn, "SELECT COUNT(*) FROM watches WHERE status = 'active'")
		if tonumber(active_count) >= MAX_ACTIVE then
			error("active_watch_limit", 0)
		end

		local now = os.time()
		local watch_id, epoch
		if existing then
			watch_id, epoch = existing[1], tonumber(existing[3]) + 1
			query(
				conn,
				"UPDATE watches SET status = 'active', epoch = ?, updated_at = ? WHERE id = ?",
				epoch,
				now,
				watch_id
			)
		else
			epoch = 1
			watch_id = scalar(
				conn,
				[[
                INSERT INTO watches (word, language, status, epoch, created_at, updated_at)
                VALUES (?, ?, 'active', 1, ?, ?)
                RETURNING id
            ]],
				word,
				language,
				now,
				now
			)
		end

		query(conn, "INSERT INTO epochs (watch_id, epoch, started_at) VALUES (?, ?, ?)", watch_id, epoch, now)
		if #baseline_occurrences > 0 then
			withStatement(conn, insert_encounter, function(statement)
				local book_saved = false
				for _, occurrence in ipairs(baseline_occurrences) do
					if occurrence.word == word then
						if not book_saved then
							upsertBook(conn, book_id, title)
							book_saved = true
						end
						saveEncounter(statement, watch_id, epoch, book_id, occurrence.anchor, 1)
					end
				end
			end)
		end
		return true
	end)
end

local function activeWatchRows(conn, language)
	local watches = {}
	for _, row in
		ipairs(query(conn, "SELECT word, id, epoch FROM watches WHERE status = 'active' AND language = ?", language))
	do
		watches[row[1]] = row
	end
	return watches
end

function Store:record(book_id, title, occurrences, language)
	local conn = self.conn
	local valid, err = perform(function()
		assert(conn, "store_closed")
		validateBook(book_id)
		validateOccurrences(occurrences)
		return true
	end)
	if not valid then
		return nil, err
	end
	if #occurrences == 0 then
		return 0
	end
	return transaction(conn, function()
		local watches = activeWatchRows(conn, language or DEFAULT_LANGUAGE)
		local aggregates, total = {}, 0
		withStatement(conn, insert_encounter, function(statement)
			local book_saved = false
			for _, occurrence in ipairs(occurrences) do
				local watch = watches[occurrence.word]
				if watch then
					if not book_saved then
						upsertBook(conn, book_id, title)
						book_saved = true
					end
					if saveEncounter(statement, watch[2], watch[3], book_id, occurrence.anchor, 0) then
						local aggregate = aggregates[occurrence.word]
						if not aggregate then
							aggregate = { watch_id = watch[2], epoch = watch[3], count = 0 }
							aggregates[occurrence.word] = aggregate
						end
						aggregate.count = aggregate.count + 1
						aggregate.context = occurrence.context or aggregate.context
						total = total + 1
					end
				end
			end
		end)

		local now = os.time()
		for _, aggregate in pairs(aggregates) do
			query(
				conn,
				[[
                UPDATE epochs SET count = count + ?, last_seen_at = ?, context = COALESCE(?, context)
                WHERE watch_id = ? AND epoch = ?
            ]],
				aggregate.count,
				now,
				aggregate.context,
				aggregate.watch_id,
				aggregate.epoch
			)
			query(
				conn,
				[[
                INSERT INTO book_counts (watch_id, epoch, book_id, count) VALUES (?, ?, ?, ?)
                ON CONFLICT (watch_id, epoch, book_id) DO UPDATE SET count = count + excluded.count
            ]],
				aggregate.watch_id,
				aggregate.epoch,
				book_id,
				aggregate.count
			)
		end
		return total
	end)
end

function Store:activeWords(language)
	return perform(function()
		local words = {}
		for word in pairs(activeWatchRows(self.conn, language or DEFAULT_LANGUAGE)) do
			words[word] = true
		end
		return words
	end)
end

function Store:list()
	return perform(function()
		-- This single query gives the menu and the exporters a consistent snapshot.
		local rows = query(
			self.conn,
			[[
            SELECT w.id, w.word, w.language, w.status, w.epoch, e.count,
                   w.created_at, w.updated_at, e.started_at, e.last_seen_at, e.context,
                   bc.book_id, b.title, bc.count
            FROM watches w
            JOIN epochs e ON e.watch_id = w.id AND e.epoch = w.epoch
            LEFT JOIN book_counts bc ON bc.watch_id = w.id AND bc.epoch = w.epoch
            LEFT JOIN books b ON b.id = bc.book_id
            ORDER BY w.word, w.language, bc.book_id
        ]]
		)
		local result, current, current_id = {}, nil, nil
		for _, row in ipairs(rows) do
			local id = tonumber(row[1])
			if id ~= current_id then
				current = {
					word = row[2],
					language = row[3],
					status = row[4],
					epoch = tonumber(row[5]),
					count = tonumber(row[6]),
					created_at = tonumber(row[7]),
					updated_at = tonumber(row[8]),
					started_at = tonumber(row[9]),
					last_seen_at = tonumber(row[10]),
					context = row[11],
					books = {},
					book_count = 0,
				}
				result[#result + 1] = current
				current_id = id
			end
			if row[12] then
				current.book_count = current.book_count + 1
				current.books[current.book_count] = { id = row[12], title = row[13], count = tonumber(row[14]) }
			end
		end
		return result
	end)
end

function Store:setStatus(word, language, status)
	local conn = self.conn
	return transaction(conn, function()
		assertWatchKey(word, language)
		assert(status == "active" or status == "learned" or status == "stopped", "invalid_status")
		local existing = assert(watchRow(conn, word, language), "watch_not_found")
		if existing[2] ~= status then
			assert(status ~= "active", "rewatch_requires_baseline")
			query(conn, "UPDATE watches SET status = ?, updated_at = ? WHERE id = ?", status, os.time(), existing[1])
		end
		return true
	end)
end

function Store:delete(word, language)
	local conn = self.conn
	return transaction(conn, function()
		assertWatchKey(word, language)
		local existing = assert(watchRow(conn, word, language), "watch_not_found")
		query(conn, "DELETE FROM watches WHERE id = ?", existing[1])
		query(conn, "DELETE FROM books WHERE NOT EXISTS (SELECT 1 FROM encounters WHERE encounters.book_id = books.id)")
		return true
	end)
end

function Store:close()
	return perform(function()
		if self.conn then
			self.conn:close()
			self.conn = nil
		end
		return true
	end)
end

return Store
