-- SPDX-License-Identifier: GPL-3.0-or-later
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Screen = require("device").screen
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local Size = require("ui/size")
local logger = require("logger")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local sha256 = require("ffi/sha2").sha256
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local Document = require("wordwatch/document")
local English = require("wordwatch/languages/english")
local Export = require("wordwatch/export")
local Languages = require("wordwatch/languages")
local Store = require("wordwatch/store")
local Tracker = require("wordwatch/tracker")

local HASH_CHUNK = 1024 * 1024
local SCAN_DELAY = 0.4

local WordWatch = WidgetContainer:extend({
	name = "wordwatch",
	is_doc_only = true,
})

function WordWatch:init()
	self.generation = 0
	self.ui.menu:registerToMainMenu(self)
	if self.ui.highlight then
		self:addToHighlightDialog()
	end
	local path = DataStorage:getSettingsDir() .. "/wordwatch.sqlite3"
	local store, err = Store.open(path)
	if not store then
		-- The file is never replaced automatically: it may hold the only copy of the counts.
		self.unavailable = T(
			_("Word Watch storage is unavailable (%1). Reading is not affected. To start over, move %2 elsewhere."),
			tostring(err),
			path
		)
		return
	end
	self.store = store
	self.tracker = Tracker.new(store, English)
end

function WordWatch:warn(text)
	-- One warning per reading session: a failing database must not nag every page.
	if self.warned then
		return
	end
	self.warned = true
	UIManager:show(InfoMessage:new({ text = text }))
end

function WordWatch:reason()
	if self.unavailable then
		return self.unavailable
	end
	local checked, supported = pcall(Document.supported, self.ui)
	if not checked or not supported then
		return _("Word Watch counts only reflowable EPUB books in single-page view.")
	end
	if self.reflowable == nil then
		local ok, result = pcall(Document.reflowable, self.ui.document)
		self.reflowable = ok and result or false
	end
	if not self.reflowable then
		return _("Word Watch does not count fixed-layout books.")
	end
	if not self.identity then
		return _("Word Watch is still identifying this book.")
	end
end

function WordWatch:title()
	local props = self.ui.doc_props
	return props and (props.display_title or props.title) or nil
end

-- Hash the whole file in slices between UI ticks, so identical copies keep
-- one identity without blocking the first page.
function WordWatch:onReaderReady()
	-- The book's language is known only once the reader is ready.
	local props = self.ui.doc_props
	self.language = Languages.forBook(props and props.language)
	if self.unavailable then
		return
	end
	self.tracker.language = self.language
	self.ui.view:registerViewModule("wordwatch", self)
	local file = io.open(self.ui.document.file, "rb")
	if not file then
		return
	end
	local hash = sha256()
	local function step()
		if self.closed then
			file:close()
			return
		end
		local chunk = file:read(HASH_CHUNK)
		if chunk then
			hash(chunk)
			UIManager:nextTick(step)
			return
		end
		file:close()
		self.identity = "sha256:" .. hash()
		self:schedule()
	end
	UIManager:nextTick(step)
end

function WordWatch:schedule()
	self.generation = self.generation + 1
	-- Underlines belong to the page they were read on.
	self.underlined = nil
	if self.pending then
		UIManager:unschedule(self.pending)
	end
	if self:reason() then
		self.pending = nil
		return
	end
	local generation = self.generation
	self.pending = function()
		self.pending = nil
		self:scan(generation)
	end
	UIManager:scheduleIn(SCAN_DELAY, self.pending)
end

WordWatch.onPageUpdate = WordWatch.schedule
WordWatch.onPosUpdate = WordWatch.schedule
WordWatch.onDocumentRerendered = WordWatch.schedule

-- Run the bounded extraction in slices. A page turn, close or newer scan makes
-- this generation stale, and its result is dropped. Without a generation the
-- slices run at once and nothing can make them stale.
function WordWatch:collect(generation, active, done)
	local created, task = pcall(Document.collect, self.ui, self.language or English, active)
	if not created then
		return done(nil, task)
	end
	local function step()
		if self.closed or (generation and generation ~= self.generation) then
			return
		end
		local ok, rows = coroutine.resume(task)
		if not ok then
			return done(nil, rows)
		end
		if coroutine.status(task) == "dead" then
			return done(rows)
		end
		if generation then
			UIManager:nextTick(step)
		else
			return step()
		end
	end
	step()
end

function WordWatch:scan(generation)
	local active, err = self.tracker:activeWords()
	if not active then
		return self:warn(T(_("Word Watch could not read its database: %1"), tostring(err)))
	end
	if next(active) == nil then
		return
	end
	self:collect(generation, active, function(rows, collect_err)
		if not rows then
			-- Without an exact source position nothing is counted.
			logger.warn("Word Watch skipped a page:", collect_err)
			return
		end
		local ok, record_err = self.tracker:record(self.identity, self:title(), rows)
		if not ok then
			self:warn(T(_("Word Watch could not save this page: %1"), tostring(record_err)))
		end
		self:underline(rows)
	end)
end

function WordWatch:underlining()
	return not G_reader_settings:isFalse("wordwatch_underline")
end

function WordWatch:boxes(row)
	local ok, boxes = pcall(self.ui.document.getScreenBoxesFromPositions, self.ui.document, row.start, row.finish, true)
	return ok and boxes or {}
end

-- Keep the page's occurrences and refresh only the area they cover.
function WordWatch:underline(rows)
	self.underlined = rows
	if not self:underlining() then
		return
	end
	local region
	for _, row in ipairs(rows) do
		for _, box in ipairs(self:boxes(row)) do
			-- The line sits on the box's last row and is thicker than one pixel.
			local area = Geom:new({ x = box.x, y = box.y, w = box.w, h = box.h + Size.line.thick })
			region = region and region:combine(area) or area
		end
	end
	if region then
		UIManager:setDirty(self.ui.view.dialog, "ui", region)
	end
end

-- Called by ReaderView after the page is drawn. The line is dashed, so it
-- never looks like a highlight drawn with KOReader's solid underline.
function WordWatch:paintTo(bb, x, y)
	if not self.underlined or not self:underlining() then
		return
	end
	local dash, gap, thick = Screen:scaleBySize(6), Screen:scaleBySize(4), Size.line.thick
	for _, row in ipairs(self.underlined) do
		for _, box in ipairs(self:boxes(row)) do
			if box.h ~= 0 then
				local left, right, bottom = x + box.x, x + box.x + box.w, y + box.y + box.h - 1
				for at = left, right - 1, dash + gap do
					bb:paintRect(at, bottom, math.min(dash, right - at), thick, Blitbuffer.COLOR_BLACK)
				end
			end
		end
	end
end

function WordWatch:find(word)
	local rows = self.store and self.store:list()
	for _, row in ipairs(rows or {}) do
		if row.word == word and row.language == (self.language or English).code then
			return row
		end
	end
end

function WordWatch:watch(word)
	local reason = self:reason()
	if reason then
		return UIManager:show(InfoMessage:new({ text = reason }))
	end
	local active = self.tracker:activeWords() or {}
	active[word] = true
	-- The visible page is baseline: nothing already on screen counts later.
	-- It is read in one go, so a page event cannot drop the watch halfway.
	self:collect(nil, active, function(rows, err)
		if not rows then
			return UIManager:show(InfoMessage:new({ text = T(_("Could not read this page: %1"), tostring(err)) }))
		end
		local ok, watch_err = self.tracker:watch(word, self.identity, rows, self:title())
		UIManager:show(InfoMessage:new({
			text = ok and T(_("Watching “%1”."), word)
				or T(_("Could not watch “%1”: %2"), word, tostring(watch_err)),
			timeout = ok and 2 or nil,
		}))
		if ok then
			-- Read the page again so the new word is underlined right away.
			self:schedule()
		end
	end)
end

function WordWatch:showStatus(row, on_change)
	local dialog
	local function change(action)
		UIManager:close(dialog)
		local ok, err = action()
		if not ok then
			UIManager:show(InfoMessage:new({ text = tostring(err) }))
		end
		if on_change then
			on_change()
		end
	end
	local buttons = {}
	if row.status == "active" then
		buttons[#buttons + 1] = {
			{
				text = _("Mark learned"),
				callback = function()
					change(function()
						return self.store:setStatus(row.word, row.language, "learned")
					end)
				end,
			},
			{
				text = _("Stop watching"),
				callback = function()
					change(function()
						return self.store:setStatus(row.word, row.language, "stopped")
					end)
				end,
			},
		}
	end
	buttons[#buttons + 1] = {
		{
			text = _("Delete"),
			callback = function()
				UIManager:close(dialog)
				UIManager:show(ConfirmBox:new({
					text = T(_("Delete “%1” and its counts?"), row.word),
					ok_text = _("Delete"),
					ok_callback = function()
						change(function()
							return self.store:delete(row.word, row.language)
						end)
					end,
				}))
			end,
		},
		{
			text = _("Close"),
			callback = function()
				UIManager:close(dialog)
			end,
		},
	}
	local status = ({ active = _("watching"), learned = _("learned"), stopped = _("stopped") })[row.status]
	dialog = ButtonDialog:new({
		title = T(
			_("%1 (%2)\nNew occurrences displayed: %3\nBooks: %4\nExact form only; looking it up again does not count."),
			row.word,
			status or row.status,
			row.count,
			row.book_count
		),
		buttons = buttons,
	})
	UIManager:show(dialog)
end

-- The same button serves the dictionary popup and the selection menu.
function WordWatch:button(word, close)
	local row = self:find(word)
	local watching = row and row.status == "active"
	return {
		id = "wordwatch",
		text = watching and T(_("Watched: %1"), row.count) or _("Watch word"),
		callback = function()
			if watching then
				self:showStatus(row)
			else
				close()
				self:watch(word)
			end
		end,
	}
end

function WordWatch:onDictButtonsReady(popup, buttons)
	if popup.is_wiki or popup.is_wiki_fullpage then
		return
	end
	if not self.store and self.unavailable then
		self:warn(self.unavailable)
	end
	local word = (self.language or English).normalize(popup.word or "")
	if not word then
		return
	end
	table.insert(buttons, 1, {
		self:button(word, function()
			popup:onClose()
		end),
	})
end

-- Selecting with a drag opens the selection menu instead of the dictionary,
-- e.g. for a French "l'homme". The button shows only for a single word.
function WordWatch:addToHighlightDialog()
	-- Sorts just before "12_search", the menu's last entry.
	self.ui.highlight:addToHighlightDialog("11_wordwatch", function(highlight)
		local text = highlight.selected_text and highlight.selected_text.text or ""
		local word = self.store and (self.language or English).normalize(text)
		if not word then
			return {
				text = _("Watch word"),
				show_in_highlight_dialog_func = function()
					return false
				end,
			}
		end
		return self:button(word, function()
			highlight:onClose()
		end)
	end)
end

function WordWatch:exportTo(kind)
	local rows, err = self.store:list()
	if not rows then
		return nil, err
	end
	local data = kind == "csv" and Export.csv(rows) or Export.json(rows)
	local dir = DataStorage:getDataDir() .. "/wordwatch"
	util.makePath(dir)
	local path = ("%s/wordwatch-%s.%s"):format(dir, os.date("%Y%m%d-%H%M%S"), kind)
	-- Write a temporary file and rename it, so a failure never leaves half an export.
	local temp = path .. ".part"
	local file, open_err = io.open(temp, "wb")
	if not file then
		return nil, open_err
	end
	local ok, write_err = file:write(data)
	local closed = file:close()
	if not ok or not closed then
		os.remove(temp)
		return nil, write_err or "write failed"
	end
	local renamed, rename_err = os.rename(temp, path)
	if not renamed then
		os.remove(temp)
		return nil, rename_err
	end
	return path
end

function WordWatch:export(kind)
	local path, err = self:exportTo(kind)
	UIManager:show(InfoMessage:new({
		text = path and T(_("Exported to:\n%1"), path) or T(_("Export failed: %1"), tostring(err)),
	}))
end

function WordWatch:showList()
	local rows, err = self.store:list()
	if not rows then
		return UIManager:show(InfoMessage:new({ text = tostring(err) }))
	end
	table.sort(rows, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.word < b.word
	end)
	local menu
	local items = {}
	for _, row in ipairs(rows) do
		items[#items + 1] = {
			text = row.word,
			mandatory = row.status == "active" and tostring(row.count) or T("%1 · %2", row.count, row.status),
			callback = function()
				self:showStatus(row, function()
					UIManager:close(menu)
					self:showList()
				end)
			end,
		}
	end
	if #items == 0 then
		return UIManager:show(
			InfoMessage:new({ text = _("No watched words yet. Long-press a word and choose Watch word.") })
		)
	end
	menu = Menu:new({ title = _("Watched words"), item_table = items, covers_fullscreen = true, is_borderless = true })
	UIManager:show(menu)
end

function WordWatch:addToMainMenu(menu_items)
	menu_items.wordwatch = {
		text = _("Word Watch"),
		sorting_hint = "tools",
		sub_item_table_func = function()
			local reason = self:reason()
			return {
				{
					text = _("Watched words"),
					enabled_func = function()
						return self.store ~= nil
					end,
					callback = function()
						self:showList()
					end,
				},
				{
					text = _("Export CSV"),
					enabled_func = function()
						return self.store ~= nil
					end,
					callback = function()
						self:export("csv")
					end,
				},
				{
					text = _("Export JSON"),
					enabled_func = function()
						return self.store ~= nil
					end,
					callback = function()
						self:export("json")
					end,
				},
				{
					text = _("Underline watched words"),
					checked_func = function()
						return self:underlining()
					end,
					callback = function()
						G_reader_settings:flipNilOrTrue("wordwatch_underline")
						UIManager:setDirty(self.ui.view.dialog, "ui")
					end,
				},
				{
					text = reason or _("Counting pages in this book"),
					enabled = false,
					separator = true,
				},
			}
		end,
	}
end

function WordWatch:onCloseDocument()
	self.closed = true
	self.generation = self.generation + 1
	if self.pending then
		UIManager:unschedule(self.pending)
		self.pending = nil
	end
	if self.store then
		self.store:close()
		self.store = nil
	end
end

return WordWatch
