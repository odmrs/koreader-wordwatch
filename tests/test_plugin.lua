-- SPDX-License-Identifier: GPL-3.0-or-later
local English = require("wordwatch/languages/english")

-- CRe's comparator returns positive when its second argument is later.
local function reader(text, pieces, second_page)
	text = text or "First can't self-aware he中文. lantern lantern Last"
	pieces = pieces or { "First", "can", "t", "self", "aware", "he", "文", "lantern", "lantern", "Last" }
	second_page = second_page or 8
	local words, p = {}, 1
	for _, piece in ipairs(pieces) do
		local s, e = assert(text:find(piece, p, true))
		words[#words + 1] = { s, e + 1 }
		p = e + 1
	end
	local d = { file = "fixture.epub", page = 1 }
	function d:getDocumentFormat()
		return "EPUB"
	end
	function d:getDocumentFileContent(path)
		if path == "META-INF/container.xml" then
			return '<container><rootfile full-path="book.opf"/></container>'
		end
		if path == "book.opf" then
			return "<package><spine/></package>"
		end
	end
	function d:getVisiblePageCount()
		return 1
	end
	function d:getCurrentPage()
		return self.page
	end
	function d:getPageCount()
		return 2
	end
	function d:getPageFlow()
		return 0
	end
	function d:getPageXPointer(n)
		return tostring(n == 1 and 1 or words[second_page][1])
	end
	function d:compareXPointers(a, b)
		return tonumber(b) - tonumber(a)
	end
	function d:getTextFromXPointers(a, b)
		return text:sub(tonumber(a), tonumber(b) - 1)
	end
	function d:getNextVisibleWordEnd(x)
		for _, w in ipairs(words) do
			if w[2] > tonumber(x) then
				return tostring(w[2])
			end
		end
	end
	function d:getNextVisibleWordStart(x)
		for _, w in ipairs(words) do
			if w[1] > tonumber(x) then
				return tostring(w[1])
			end
		end
	end
	function d:getPrevVisibleWordStart(x)
		for i = #words, 1, -1 do
			if words[i][1] < tonumber(x) then
				return tostring(words[i][1])
			end
		end
	end
	function d:getPrevVisibleWordEnd(x)
		for i = #words, 1, -1 do
			if words[i][2] < tonumber(x) then
				return tostring(words[i][2])
			end
		end
	end
	function d:getNextVisibleChar(x)
		if tonumber(x) <= #text then
			return tostring(tonumber(x) + 1)
		end
	end
	function d:getPrevVisibleChar(x)
		if tonumber(x) > 1 then
			return tostring(tonumber(x) - 1)
		end
	end
	function d:getScreenBoxesFromPositions(a, b)
		if
			tonumber(b) > tonumber(self:getPageXPointer(self.page))
			and (self.page == 2 or tonumber(a) < tonumber(self:getPageXPointer(2)))
		then
			return { { x = 0, y = 10, w = 10, h = 10 } }
		end
		return {}
	end
	return { document = d, rolling = {}, view = { view_mode = "page", dimen = { w = 600, h = 800 } } }
end

local function collect(ui, active, language)
	local task = require("wordwatch/document").collect(ui, language or English, active)
	local turns = 0
	while coroutine.status(task) ~= "dead" do
		turns = turns + 1
		local ok, result = coroutine.resume(task)
		assert(ok, result)
		if result then
			return result, turns
		end
	end
	error("no complete viewport")
end

return function(test, equal)
	test("visible source ranges join split compounds, reject mixed script and preserve first and last", function()
		local ui = reader()
		local active = {
			first = true,
			["can't"] = true,
			can = true,
			self = true,
			["self-aware"] = true,
			he = true,
			lantern = true,
			last = true,
		}
		local one = collect(ui, active)
		equal(#one, 3)
		equal(one[1].word, "first")
		equal(one[2].word, "can't")
		equal(one[3].word, "self-aware")
		ui.document.page = 2
		local two = collect(ui, active)
		equal(#two, 3)
		equal(two[1].word, "lantern")
		equal(two[2].word, "lantern")
		equal(two[3].word, "last")
		assert(two[1].anchor ~= two[2].anchor)
		equal(collect(ui, active)[1].anchor, two[1].anchor)
	end)
	test("unsupported scroll, fixed document, spreads and package layout are rejected", function()
		local adapter = require("wordwatch/document")
		local ui = reader()
		assert(adapter.supported(ui))
		assert(adapter.reflowable(ui.document))
		ui.view.view_mode = "scroll"
		assert(not adapter.supported(ui))
		ui.view.view_mode = "page"
		ui.document.getVisiblePageCount = function()
			return 2
		end
		assert(not adapter.supported(ui))
		ui = reader()
		ui.paging = {}
		assert(not adapter.supported(ui))
		ui = reader()
		ui.document.getDocumentFormat = function()
			return "PDF"
		end
		assert(not adapter.supported(ui))
		ui = reader()
		local read = ui.document.getDocumentFileContent
		ui.document.getDocumentFileContent = function(d, p)
			if p == "book.opf" then
				return '<package><meta property="rendition:layout">pre-paginated</meta></package>'
			end
			return read(d, p)
		end
		assert(not adapter.reflowable(ui.document))
	end)
	test("an elided French word is anchored on its own letters inside the engine's word", function()
		local French = require("wordwatch/languages/french")
		local text = "Voici l'homme et l'homme. Fin"
		local ui = reader(text, { "Voici", "l'homme", "et", "l'homme", "Fin" }, 5)
		local rows = collect(ui, { homme = true }, French)
		equal(#rows, 2)
		for _, row in ipairs(rows) do
			equal(row.word, "homme")
			equal(ui.document:getTextFromXPointers(row.start, row.finish), "homme")
		end
		assert(rows[1].anchor ~= rows[2].anchor)
	end)

	test("an empty cursor at either end of the book keeps the first and last words", function()
		-- CRe returns "" rather than nil when no character precedes or follows.
		local ui = reader()
		local prev, nxt = ui.document.getPrevVisibleChar, ui.document.getNextVisibleChar
		ui.document.getPrevVisibleChar = function(d, x)
			return prev(d, x) or ""
		end
		ui.document.getNextVisibleChar = function(d, x)
			return nxt(d, x) or ""
		end
		local text_of = ui.document.getTextFromXPointers
		ui.document.getTextFromXPointers = function(d, a, b)
			if a == "" or b == "" then
				return "First can't"
			end
			-- An empty range still yields the character at that position.
			if a == b then
				return text_of(d, a, tostring(tonumber(a) + 1))
			end
			return text_of(d, a, b)
		end
		local active = { first = true, last = true }
		equal(collect(ui, active)[1].word, "first")
		ui.document.page = 2
		local two = collect(ui, active)
		equal(two[#two].word, "last")
	end)
end
