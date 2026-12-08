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
	local dirty = {}
	function UIManager:setDirty(widget, kind, region)
		dirty[#dirty + 1] = { widget = widget, kind = kind, region = region }
	end
	local settings = {}
	_G.G_reader_settings = {
		isFalse = function(_, key)
			return settings[key] == false
		end,
		flipNilOrTrue = function(_, key)
			if settings[key] == nil then
				settings[key] = false
			else
				settings[key] = nil
			end
		end,
	}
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
		["ffi/blitbuffer"] = { COLOR_BLACK = "black" },
		["device"] = {
			screen = {
				scaleBySize = function(_, n)
					return n
				end,
			},
		},
		["ui/size"] = { line = { thick = 2 } },
		["ui/geometry"] = {
			new = function(_, rect)
				function rect.combine(a, b)
					local x, y = math.min(a.x, b.x), math.min(a.y, b.y)
					local w = math.max(a.x + a.w, b.x + b.w) - x
					local h2 = math.max(a.y + a.h, b.y + b.h) - y
					return { x = x, y = y, w = w, h = h2, combine = a.combine }
				end
				return rect
			end,
		},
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
						rows[#rows + 1] = {
							word = occurrence.word,
							anchor = occurrence.anchor,
							start = occurrence.anchor,
							finish = occurrence.anchor,
						}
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
	local modules = {}
	local view = { dialog = {} }
	function view:registerViewModule(name, module)
		modules[name] = module
	end
	local highlight_buttons = {}
	local highlight = {}
	function highlight:addToHighlightDialog(key, make)
		highlight_buttons[key] = make
	end
	local plugin = WordWatch:new({
		ui = {
			view = view,
			highlight = highlight,
			document = {
				file = book,
				getScreenBoxesFromPositions = function(_, a)
					return { { x = #a, y = 10, w = 20, h = 12 } }
				end,
			},
			doc_props = { display_title = "The Lantern Crossing", language = options.language },
			menu = {
				registerToMainMenu = function(_, p)
					registered = p
				end,
			},
		},
	})
	local h = {
		plugin = plugin,
		page = page,
		shown = shown,
		queue = queue,
		dir = dir,
		registered = registered,
		dirty = dirty,
		modules = modules,
	}
	-- Build the selection menu's Word Watch button for the selected text.
	function h.selection(text)
		local closed = false
		local this = {
			selected_text = { text = text },
			onClose = function()
				closed = true
			end,
		}
		local _, make = next(highlight_buttons)
		local button = make(this)
		local visible = not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()
		return visible and button or nil, function()
			return closed
		end
	end
	-- Paint the page and return the underlined boxes, each with its dashes.
	function h.paint()
		local lines = {}
		local bb = {}
		function bb.paintRect(_, x, y, w, height, color)
			local line = lines[#lines]
			if not line or line.y ~= y or x < line.dashes[#line.dashes].x then
				line = { y = y, dashes = {} }
				lines[#lines + 1] = line
			end
			line.dashes[#line.dashes + 1] = { x = x, w = w, h = height, color = color }
		end
		plugin:paintTo(bb, 0, 0)
		return lines
	end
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
		assert(items[#items].text:find("reflowable EPUB"))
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

	test("watched words on the page are underlined once the page is read", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		equal(h.modules.wordwatch, h.plugin)
		h.page.words = { { word = "lantern", anchor = "a1" }, { word = "lantern", anchor = "a22" } }
		h.buttons("lantern")[1][1].callback()
		h.run()
		h.plugin:onPageUpdate()
		h.run()
		-- Dashed, so it never looks like KOReader's solid highlight underline.
		local lines = h.paint()
		equal(#lines, 2)
		local dashes = lines[1].dashes
		assert(#dashes > 1, "the underline is not dashed")
		equal(lines[1].y, 10 + 12 - 1)
		for i, dash in ipairs(dashes) do
			equal(dash.color, "black")
			equal(dash.h, 2)
			assert(dash.x >= 2 and dash.x + dash.w <= 2 + 20, "a dash leaves the word")
			if i > 1 then
				assert(dash.x > dashes[i - 1].x + dashes[i - 1].w, "no gap between dashes")
			end
		end
		local region = h.dirty[#h.dirty].region
		equal(region.x, 2)
		equal(region.w, 3 + 20 - 2)
		h.cleanup()
	end)

	test("a page turn drops the old underlines before the new page is read", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.page.words = { { word = "lantern", anchor = "a1" } }
		h.buttons("lantern")[1][1].callback()
		h.run()
		h.plugin:onPageUpdate()
		h.run()
		equal(#h.paint(), 1)
		h.plugin:onPageUpdate()
		equal(#h.paint(), 0)
		h.cleanup()
	end)

	test("underlining can be turned off from the menu", function()
		local h = harness()
		h.plugin:onReaderReady()
		h.run()
		h.page.words = { { word = "lantern", anchor = "a1" } }
		h.buttons("lantern")[1][1].callback()
		h.run()
		h.plugin:onPageUpdate()
		h.run()
		local menu = {}
		h.registered:addToMainMenu(menu)
		local toggle
		for _, item in ipairs(menu.wordwatch.sub_item_table_func()) do
			if item.checked_func then
				toggle = item
			end
		end
		assert(toggle and toggle.checked_func(), "underline toggle missing or off by default")
		toggle.callback()
		assert(not toggle.checked_func())
		equal(#h.paint(), 0)
		toggle.callback()
		equal(#h.paint(), 1)
		h.cleanup()
	end)

	test("a French book watches the word without its elided article", function()
		local h = harness({ language = "fr-FR" })
		h.plugin:onReaderReady()
		h.run()
		local buttons = h.buttons("L'homme")
		buttons[1][1].callback()
		h.run()
		local rows = assert(h.plugin.store:list())
		equal(rows[1].word, "homme")
		equal(rows[1].language, "fr")
		equal(h.buttons("homme")[1][1].text, "Watched: 0")
		h.cleanup()
	end)

	test("a word selected with the selection menu can be watched", function()
		local h = harness({ language = "fr" })
		h.plugin:onReaderReady()
		h.run()
		local button, closed = h.selection("L’homme")
		assert(button, "no Watch word button for a single selected word")
		equal(button.text, "Watch word")
		button.callback()
		assert(closed(), "selection menu stayed open")
		h.run()
		equal(assert(h.plugin.store:list())[1].word, "homme")
		equal(h.selection("homme").text, "Watched: 0")
		equal(h.selection("l'homme et la femme"), nil)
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
