-- SPDX-License-Identifier: GPL-3.0-or-later
-- Render the quick-test pages side by side for the README with the real engine. Words the
-- adapter reports are boxed: thin on the first page (baseline), thick after.
-- Run from a KOReader Linux release's lib/koreader directory:
--   ./luajit scripts/render_pages.lua <repo> <book.epub> <output dir>
require("setupkoenv")
local root, fixture, out = arg[1], arg[2], arg[3]
package.path = root .. "/wordwatch.koplugin/?.lua;" .. package.path
local cre = require("libs/libkoreader-cre")
local Blitbuffer = require("ffi/blitbuffer")
local adapter = require("wordwatch/document")
local English = require("wordwatch/languages/english")
cre.registerFont("fonts/noto/NotoSerif-Regular.ttf")
cre.registerFont("fonts/noto/NotoSansCJKsc-Regular.otf")
local W, H = 600, 800
local doc = cre.newDocView(W, H, 0)
doc:setFontFace("Noto Serif")
doc:setFontSize(24)
doc:setStringProperty("crengine.font.fallback.faces", "Noto Sans CJK SC")
doc:setStyleSheet("./data/epub.css", "")
assert(doc:loadDocument(fixture))
doc:renderDocument()
local d = {}
for _, k in ipairs({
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
	d[k] = function(_, ...)
		return doc[k](doc, ...)
	end
end
function d:getPageCount()
	return doc:getPages()
end
function d:getScreenBoxesFromPositions(a, b)
	local r = {}
	for _, x in ipairs(doc:getWordBoxesFromPositions(a, b, true) or {}) do
		r[#r + 1] = { x = x.x0, y = x.y0, w = x.x1 - x.x0, h = x.y1 - x.y0 }
	end
	return r
end
local ui = { document = d, rolling = {}, view = { view_mode = "page", dimen = { w = W, h = H } } }
local function scan()
	local t = adapter.collect(ui, English, { lantern = true })
	local ok, r
	repeat
		ok, r = coroutine.resume(t)
		assert(ok, r)
	until coroutine.status(t) == "dead"
	return r
end
local CROP, GAP = 270, 24
local sheet = Blitbuffer.new(3 * W + 2 * GAP, CROP, Blitbuffer.TYPE_BB8)
sheet:fill(Blitbuffer.COLOR_WHITE)
for page = 1, 3 do
	doc:gotoPage(page)
	local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
	bb:fill(Blitbuffer.COLOR_WHITE)
	doc:drawCurrentPage(bb, false)
	-- The engine draws on past the page end; blank what belongs to the next page.
	if page < doc:getPages() then
		local nxt = doc:getPageXPointer(page + 1)
		local boxes = doc:getWordBoxesFromPositions(nxt, doc:getNextVisibleWordEnd(nxt), true) or {}
		if boxes[1] then
			bb:paintRect(0, boxes[1].y0 - 6, W, H, Blitbuffer.COLOR_WHITE)
		end
	end
	for _, row in ipairs(scan()) do
		local a, b = row.anchor:match("^(.-)|(.*)$")
		for _, x in ipairs(doc:getWordBoxesFromPositions(a, b, true) or {}) do
			local thick = page == 1 and 1 or 3
			bb:paintBorder(x.x0 - 4, x.y0 - 2, x.x1 - x.x0 + 8, x.y1 - x.y0 + 4, thick, Blitbuffer.COLOR_BLACK)
		end
	end
	local x = (page - 1) * (W + GAP)
	sheet:blitFrom(bb, x, 0, 0, 0, W, CROP)
	sheet:paintBorder(x, 0, W, CROP, 2, Blitbuffer.COLOR_GRAY)
end
sheet:writePNG(out .. "/pages.png")
print("ok")
