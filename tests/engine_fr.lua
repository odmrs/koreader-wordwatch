-- SPDX-License-Identifier: GPL-3.0-or-later
-- French elision against the real engine. Run like tests/engine.lua, with the
-- French test book: make_fixture.py <out> fr
require("setupkoenv")
local root, fixture = assert(arg[1]), assert(arg[2])
package.path = root .. "/wordwatch.koplugin/?.lua;" .. package.path
local cre = require("libs/libkoreader-cre")
local adapter = require("wordwatch/document")
local French = require("wordwatch/languages/french")
local Store = require("wordwatch/store")
local Tracker = require("wordwatch/tracker")
cre.registerFont("fonts/noto/NotoSerif-Regular.ttf")
local function open(size, width, height)
	local doc = cre.newDocView(width, height, 0)
	doc:setFontFace("Noto Serif")
	doc:setFontSize(size)
	doc:setStyleSheet("./data/epub.css", "")
	assert(doc:loadDocument(fixture))
	doc:renderDocument()
	local d = { file = fixture }
	for _, key in ipairs({
		"getDocumentFormat",
		"getDocumentFileContent",
		"getCurrentPage",
		"getVisiblePageCount",
		"getPageFlow",
		"getPageXPointer",
		"compareXPointers",
		"getNextVisibleWordStart",
		"getNextVisibleWordEnd",
		"getPrevVisibleWordStart",
		"getPrevVisibleWordEnd",
		"getNextVisibleChar",
		"getPrevVisibleChar",
		"getTextFromXPointers",
		"getNormalizedXPointer",
	}) do
		d[key] = function(_, ...)
			return doc[key](doc, ...)
		end
	end
	function d:getPageCount()
		return doc:getPages()
	end
	function d:getScreenBoxesFromPositions(a, b)
		local result = {}
		for _, box in ipairs(doc:getWordBoxesFromPositions(a, b, true) or {}) do
			result[#result + 1] = { x = box.x0, y = box.y0, w = box.x1 - box.x0, h = box.y1 - box.y0 }
		end
		return result
	end
	local ui = { document = d, rolling = {}, view = { view_mode = "page", dimen = { w = width, h = height } } }
	assert(adapter.supported(ui) and adapter.reflowable(d))
	return doc, ui
end
local function scan(ui)
	local task = adapter.collect(ui, French, { homme = true })
	while true do
		local ok, rows = coroutine.resume(task)
		assert(ok, rows)
		if coroutine.status(task) == "dead" then
			return rows
		end
	end
end
local store = assert(Store.open(":memory:"))
local tracker = Tracker.new(store, French)
local doc, ui = open(24, 600, 800)
assert(doc:getPages() == 3, "fixture should occupy three pages")
local anchors = {}
local function read(page)
	doc:gotoPage(page)
	local rows = scan(ui)
	for _, r in ipairs(rows) do
		local text = doc:getTextFromXPointers(r.start, r.finish)
		assert(text == "homme", "anchor covers '" .. tostring(text) .. "' instead of the word alone")
		anchors[r.anchor] = true
	end
	return rows
end
local baseline = read(1)
assert(#baseline == 3, "page 1 should show three occurrences, got " .. #baseline)
assert(tracker:watch("homme", "book", baseline, "L’Homme du pont"))
assert(assert(tracker:record("book", "L’Homme du pont", read(2))) == 2)
assert(assert(tracker:record("book", "L’Homme du pont", read(3))) == 1)
doc:close()
doc, ui = open(32, 435, 520)
for page = 1, doc:getPages() do
	doc:gotoPage(page)
	for _, r in ipairs(scan(ui)) do
		assert(anchors[r.anchor], "new anchor after reflow: " .. r.anchor)
	end
	assert(assert(tracker:record("book", "L’Homme du pont", scan(ui))) == 0)
end
assert(store:list()[1].count == 3)
doc:close()
print("PASS real French EPUB: elided words anchored on their own letters, baseline, reflow")
