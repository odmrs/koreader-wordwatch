-- SPDX-License-Identifier: GPL-3.0-or-later
-- Explicit stubs for KOReader's widgets and scheduler. These tests check the
-- plugin's lifecycle, not rendering; tests/engine.lua covers the real engine.
local SQLite = require("tests.sqlite")

local function harness(options)
	options = options or {}
	local dir = os.tmpname()
	os.remove(dir)
	assert(os.execute("mkdir -p '" .. dir .. "'") == 0 or true)
	local queue, shown = {}, {}
	local UIManager = {}
	function UIManager:nextTick(action)
		queue[#queue + 1] = action
	end
	function UIManager:scheduleIn(_, action)
		queue[#queue + 1] = action
	end
	function UIManager:unschedule(action)
		for i = #queue, 1, -1 do
			if queue[i] == action then
				table.remove(queue, i)
			end
		end
	end
	function UIManager:show(widget)
		shown[#shown + 1] = widget
	end
	function UIManager:close() end
	local function widget()
		local class = {}
		function class:new(o)
			return o
		end
		return class
	end
	local stubs = {
		["ui/uimanager"] = UIManager,
		["ui/widget/buttondialog"] = widget(),
		["ui/widget/confirmbox"] = widget(),
		["ui/widget/infomessage"] = widget(),
		["ui/widget/menu"] = widget(),
		["ui/widget/container/widgetcontainer"] = {
			extend = function(_, o)
				o.__index = o
				o.new = function(class, t)
					local self = setmetatable(t, class)
					self:init()
					return self
				end
				return o
			end,
		},
		["datastorage"] = {
			getSettingsDir = function()
				return dir
			end,
			getDataDir = function()
				return dir
			end,
		},
		["util"] = {
			makePath = function(path)
				os.execute("mkdir -p '" .. path .. "'")
			end,
		},
		["logger"] = { warn = function() end },
		["gettext"] = function(text)
			return text
		end,
		["ffi/util"] = {
			template = function(text, ...)
				local args = { ... }
				return (text:gsub("%%(%d)", function(n)
					return tostring(args[tonumber(n)])
				end))
			end,
		},
		["ffi/sha2"] = {
			sha256 = function()
				local parts = {}
				return function(chunk)
					if chunk then
						parts[#parts + 1] = chunk
					else
						return ("%08x"):format(#table.concat(parts)) .. table.concat(parts):sub(1, 8)
					end
				end
			end,
		},
		["lua-ljsqlite3/init"] = SQLite,
	}
	-- The document adapter is replaced too: the page holds whatever the test sets.
	local page = { supported = options.supported ~= false, words = {} }
	stubs["wordwatch/document"] = {
		supported = function()
			if page.supported_error then
				error("supported failed")
			end
			return page.supported
		end,
		reflowable = function()
			return true
		end,
		collect = function(_, _, active)
			if page.collect_error then
				error("ambiguous page bounds")
			end
			-- The page is read when the scan starts, like a real viewport.
			local words = page.words
			return coroutine.create(function()
				coroutine.yield()
				local rows = {}
				for _, occurrence in ipairs(words) do
					if active[occurrence.word] then
						rows[#rows + 1] = occurrence
					end
				end
				return rows
			end)
		end,
	}
	local saved = {}
	for name, value in pairs(stubs) do
		saved[name] = package.loaded[name]
		package.loaded[name] = value
	end
	package.loaded["main"] = nil
	if options.broken_db then
		os.execute("mkdir -p '" .. dir .. "/wordwatch.sqlite3'")
	end
	local book = dir .. "/book.epub"
	local f = assert(io.open(book, "wb"))
	f:write(options.bytes or "synthetic book bytes")
	f:close()
	local WordWatch = dofile("wordwatch.koplugin/main.lua")
	for name in pairs(stubs) do
		package.loaded[name] = saved[name]
	end
	local registered
	local plugin = WordWatch:new({
		ui = {
			document = { file = book },
			doc_props = { display_title = "The Lantern Crossing" },
			menu = {
				registerToMainMenu = function(_, p)
					registered = p
				end,
			},
		},
	})
	local h = { plugin = plugin, page = page, shown = shown, queue = queue, dir = dir, registered = registered }
	function h.run()
		local guard = 0
		while #queue > 0 do
			guard = guard + 1
			assert(guard < 1000, "scheduler did not settle")
			table.remove(queue, 1)()
		end
	end
	function h.buttons(word, extra)
		local popup = { word = word, closed = false }
		for k, v in pairs(extra or {}) do
			popup[k] = v
		end
		function popup:onClose()
			self.closed = true
		end
		local buttons = {}
		plugin:onDictButtonsReady(popup, buttons)
		return buttons, popup
	end
	function h.cleanup()
		plugin:onCloseDocument()
		os.execute("rm -rf '" .. dir .. "'")
	end
	return h
end

local function count(h, word)
	for _, row in ipairs(assert(h.plugin.store:list())) do
		if row.word == word then
			return row.count, row
		end
	end
end

return function(test, equal)
	test("watching from the dictionary keeps the visible page as baseline", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		assert(h.plugin.identity, "book identity not computed")
		h.page.words = { { word = "lantern", anchor = "a1" }, { word = "lantern", anchor = "a2" } }
		local buttons, popup = h.buttons("Lantern")
		equal(buttons[1][1].text, "Watch word")
		buttons[1][1].callback()
		assert(popup.closed)
		h.run()
		equal(count(h, "lantern"), 0)
		h.plugin:onPageUpdate()
		h.run()
		equal(count(h, "lantern"), 0)
		h.page.words = { { word = "lantern", anchor = "a1" }, { word = "lantern", anchor = "b1" } }
		h.plugin:onPageUpdate()
		h.run()
		equal(count(h, "lantern"), 1)
		equal(h.buttons("lantern")[1][1].text, "Watched: 1")
		h.cleanup()
	end)

	test("a newer page event drops the older scan before it records", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.page.words = {}
		h.buttons("lantern")[1][1].callback()
		h.run()
		h.page.words = { { word = "lantern", anchor = "old" } }
		h.plugin:onPageUpdate()
		-- Start the first scan, then turn the page before it finishes.
		table.remove(h.queue, 1)()
		h.page.words = { { word = "lantern", anchor = "new" } }
		h.plugin:onPageUpdate()
		h.run()
		local n, row = count(h, "lantern")
		equal(n, 1)
		equal(row.books[1].count, 1)
		h.cleanup()
	end)

	test("closing the book cancels pending scans and hashing", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.plugin:onCloseDocument()
		h.run()
		equal(h.plugin.identity, nil)
		os.execute("rm -rf '" .. h.dir .. "'")
	end)

	test("unsupported documents explain why and never count", function()
		local h = harness({ supported = false })
		h.plugin:onReaderReady()
		h.run()
		h.buttons("lantern")[1][1].callback()
		h.run()
		assert(h.shown[#h.shown].text:find("reflowable EPUB"), h.shown[#h.shown].text)
		equal(#assert(h.plugin.store:list()), 0)
		local menu = {}
		h.registered:addToMainMenu(menu)
		local items = menu.wordwatch.sub_item_table_func()
		assert(items[4].text:find("reflowable EPUB"))
		h.cleanup()
	end)

	test("wiki popups and non-words get no Watch button", function()
		local h = harness()
		equal(#h.buttons("lantern", { is_wiki = true }), 0)
		equal(#h.buttons("lantern", { is_wiki_fullpage = true }), 0)
		equal(#h.buttons("中文"), 0)
		h.cleanup()
	end)

	test("exports are written whole under the data directory without temp files", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.buttons("lantern")[1][1].callback()
		h.run()
		for _, kind in ipairs({ "csv", "json" }) do
			local path = assert(h.plugin:exportTo(kind))
			assert(path:sub(1, #h.dir + 11) == h.dir .. "/wordwatch/", path)
			local data = assert(io.open(path, "rb")):read("*a")
			assert(data:find("lantern"), data)
			assert(not data:find(h.dir, 1, true), "export leaks a local path")
			assert(not io.open(path .. ".part", "rb"), "temporary file left behind")
		end
		h.cleanup()
	end)

	test("a failed export leaves no partial file", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		-- A file where the export directory should be makes every write fail.
		local blocker = assert(io.open(h.dir .. "/wordwatch", "wb"))
		blocker:close()
		local path, err = h.plugin:exportTo("csv")
		equal(path, nil)
		assert(err)
		local listing = io.popen("ls '" .. h.dir .. "'"):read("*a")
		assert(not listing:find("%.part"), listing)
		h.cleanup()
	end)

	test("an adapter that fails before slicing skips the page instead of crashing", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.buttons("lantern")[1][1].callback()
		h.run()
		h.page.collect_error = true
		h.plugin:onPageUpdate()
		h.run()
		equal(count(h, "lantern"), 0)
		h.buttons("harbor")[1][1].callback()
		h.run()
		assert(h.shown[#h.shown].text:find("ambiguous page bounds"), h.shown[#h.shown].text)
		h.page.collect_error, h.page.supported_error = nil, true
		h.plugin:onPageUpdate()
		h.run()
		h.cleanup()
	end)

	test("a page event while Watch reads the baseline still saves the watch", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.page.words = { { word = "lantern", anchor = "a1" } }
		h.buttons("lantern")[1][1].callback()
		h.plugin:onPageUpdate()
		h.run()
		equal(count(h, "lantern"), 0)
		h.cleanup()
	end)

	test("an unusable database is explained once and the Watch button says why", function()
		local h = harness({ broken_db = true })
		local before = #h.shown
		local buttons = h.buttons("lantern")
		equal(#h.shown, before + 1)
		assert(h.shown[#h.shown].text:find("wordwatch.sqlite3", 1, true), h.shown[#h.shown].text)
		h.buttons("lantern")
		equal(#h.shown, before + 1)
		buttons[1][1].callback()
		assert(h.shown[#h.shown].text:find("storage is unavailable"), h.shown[#h.shown].text)
		h.cleanup()
	end)

	test("identical book bytes share one identity", function()
		local a = harness({ bytes = "same bytes" })
		a.plugin:onReaderReady()
		a.run()
		local b = harness({ bytes = "same bytes" })
		b.plugin:onReaderReady()
		b.run()
		equal(a.plugin.identity, b.plugin.identity)
		a.cleanup()
		b.cleanup()
	end)
end
