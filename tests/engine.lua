-- SPDX-License-Identifier: GPL-3.0-or-later
-- Run with the release's own LuaJIT, from the KOReader runtime directory.
require("setupkoenv")
local root, fixture = assert(arg[1]), assert(arg[2])
package.path = root .. "/wordwatch.koplugin/?.lua;" .. package.path
local cre = require("libs/libkoreader-cre")
local adapter = require("wordwatch/document")
local English = require("wordwatch/languages/english")
local Store = require("wordwatch/store")
local Tracker = require("wordwatch/tracker")
local sha256 = require("ffi/sha2").sha256
local book = assert(io.open(fixture, "rb"))
local hash = sha256()
while true do
	local chunk = book:read(65536)
	if not chunk then
		break
	end
	hash(chunk)
end
book:close()
local identity = hash()
cre.registerFont("fonts/noto/NotoSerif-Regular.ttf")
local function open(size, width, height)
	local doc = cre.newDocView(width, height, 0)
	doc:setFontFace("Noto Serif")
	doc:setFontSize(size)
	doc:setStyleSheet("./data/epub.css", "")
	assert(doc:loadDocument(fixture))
	doc:renderDocument()
	-- Only the methods renamed or adapted by frontend/document/credocument.lua.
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
		"getHTMLFromXPointers",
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
local function scan(ui, active)
	local task = adapter.collect(ui, English, active)
	local turns = 0
	while true do
		local ok, rows = coroutine.resume(task)
		assert(ok, rows)
		turns = turns + 1
		if coroutine.status(task) == "dead" then
			return rows, turns
		end
	end
end
local words = {
	lantern = true,
	self = true,
	["self-aware"] = true,
	can = true,
	["can't"] = true,
	he = true,
	land = true,
	landmark = true,
	signpost = true,
	at = true,
}
local store = assert(Store.open(":memory:"))
local tracker = Tracker.new(store)
local doc, ui = open(24, 600, 800)
assert(doc:getPages() == 3, "fixture should occupy three pages with this layout")
local baseline = scan(ui, words)
assert(tracker:watch("lantern", identity, baseline, "The Lantern Crossing"))
local totals, anchors = {}, {}
local turns = 0
local function read(page, first_pass)
	doc:gotoPage(page)
	local rows, n = scan(ui, words)
	turns = turns + n
	for _, r in ipairs(rows) do
		if first_pass then
			assert(not anchors[r.anchor], "two pages claimed the same complete source occurrence in reference layout")
			anchors[r.anchor] = true
			totals[r.word] = (totals[r.word] or 0) + 1
		else
			assert(anchors[r.anchor], "new anchor after reopening/reflow: " .. r.word .. " " .. r.anchor)
		end
	end
	return assert(tracker:record(identity, "The Lantern Crossing", rows))
end
assert(read(1, true) == 0)
assert(read(2, true) == 2)
assert(read(3, true) == 1)
assert((totals["self-aware"] or 0) == 1 and totals["can't"] == 1 and totals.he == 1 and totals.landmark == 1)
assert(not totals.self and not totals.can and not totals.land)
assert(totals.at == 1 and totals.signpost == 1 and turns > 3)
local expected = 0
for _ in pairs(anchors) do
	expected = expected + 1
end
for _, size in ipairs({ 24, 36, 20 }) do
	doc:close()
	doc, ui = open(size, 435, 520)
	local seen = {}
	for page = 1, doc:getPages() do
		assert(read(page, false) == 0)
		for _, r in ipairs(scan(ui, words)) do
			seen[r.anchor] = true
		end
	end
	for anchor in pairs(anchors) do
		assert(seen[anchor], "missing after reflow: " .. anchor)
	end
end
local row = assert(store:list())[1]
assert(row.count == 3 and row.book_count == 1)
doc:close()
assert(store:close())
print(
	("PASS real EPUB baseline, two new occurrences, hidden text, compounds, reflow/reopen, %d anchors, %d slices"):format(
		expected,
		turns
	)
)
