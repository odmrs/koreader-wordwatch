-- SPDX-License-Identifier: GPL-3.0-or-later
local Document = {}
local MAX_PIECES, MAX_BYTES = 4096, 256 * 1024

function Document.supported(ui)
	local d = ui.document
	return ui.rolling
		and not ui.paging
		and ui.view
		and ui.view.view_mode == "page"
		and not ui.view.flipping_visible
		and not (ui.search and ui.search.skim_mode)
		and d
		and d.getDocumentFormat
		and d:getDocumentFormat() == "EPUB"
		and d:getVisiblePageCount() == 1
		and d:getPageFlow(d:getCurrentPage()) == 0
end

-- CRe exposes package entries in the already-open EPUB container.
function Document.reflowable(d)
	local container = d:getDocumentFileContent("META-INF/container.xml")
	if not container or #container > 65536 then
		return false
	end
	local root = container:match('<[%w_:.-]*rootfile%s+[^>]-full%-path%s*=%s*"([^"]+)"')
		or container:match("<[%w_:.-]*rootfile%s+[^>]-full%-path%s*=%s*'([^']+)'")
	if not root or root:match("^[/\\]") or root:find("..", 1, true) or root:find(":", 1, true) then
		return false
	end
	local package_xml = d:getDocumentFileContent(root)
	if not package_xml or #package_xml > 2 * 1024 * 1024 then
		return false
	end
	package_xml = package_xml:lower()
	return package_xml:find("<[%w_:.-]*package[%s>]") ~= nil
		and not package_xml:find("pre%-paginated")
		and not package_xml:find("fixed%-layout[^>]*>%s*true")
end

local function ordered(d, a, b)
	return assert(d:compareXPointers(a, b), "invalid source position") > 0
end

local function onScreen(ui, first, last)
	local dim = ui.view.dimen
	for _, box in ipairs(ui.document:getScreenBoxesFromPositions(first, last, true)) do
		if box.w > 0 and box.h > 0 and box.x < dim.w and box.y < dim.h and box.x + box.w > 0 and box.y + box.h > 0 then
			return true
		end
	end
	return false
end

-- Map complete language tokens to their original CRe ranges. A gap by itself
-- can lose the newline between paragraphs; a range including both words keeps it.
function Document.collect(ui, language, active)
	local d = ui.document
	local page = d:getCurrentPage()
	local left = assert(d:getPageXPointer(page))
	local right
	if page < d:getPageCount() then
		right = assert(d:getPageXPointer(page + 1))
		assert(ordered(d, left, right), "ambiguous page bounds")
	end
	return coroutine.create(function()
		local count = 0
		local function budget()
			count = count + 1
			assert(count <= MAX_PIECES, "viewport exceeds extraction limit")
			if count % 24 == 0 then
				coroutine.yield()
			end
		end
		local function piece(finish)
			if not finish then
				return
			end
			budget()
			local start = assert(d:getPrevVisibleWordStart(finish))
			assert(ordered(d, start, finish), "invalid word range")
			local text = assert(d:getTextFromXPointers(start, finish))
			assert(#text > 0 and #text <= MAX_BYTES, "invalid word size")
			return { start = start, finish = finish, text = text }
		end
		local function gap(a, b)
			assert(not ordered(d, b.start, a.finish), "overlapping word ranges")
			local text = assert(d:getTextFromXPointers(a.start, b.finish))
			assert(
				#text <= MAX_BYTES and text:sub(1, #a.text) == a.text and text:sub(-#b.text) == b.text,
				"ambiguous source text"
			)
			return text:sub(#a.text + 1, #text - #b.text)
		end
		local function boundary(between)
			if between:match("^%s+$") then
				return true
			end
			local tokens = language.tokens("a" .. between .. "b")
			return #tokens >= 2 and tokens[1].finish == 1 and tokens[#tokens].start == #between + 2
		end
		-- CRe occasionally skips a final CJK glyph when moving to the next
		-- word. Preserve unclassified characters at either end of the book.
		local function fringe(x, backward)
			local move = backward and d.getPrevVisibleChar or d.getNextVisibleChar
			local edge = x
			while true do
				budget()
				-- CRe answers "" rather than nil at either end of the book.
				local adjacent = move(d, edge)
				if not adjacent or adjacent == "" then
					break
				end
				assert(adjacent ~= edge, "stationary character cursor")
				edge = adjacent
				local raw = d:getTextFromXPointers(backward and edge or x, backward and x or edge)
				assert(raw and #raw <= 4096, "excessive end margin")
				if raw:find("%s") then
					return raw
				end
			end
			-- An empty range would still return the character at x.
			if edge == x then
				return ""
			end
			return assert(d:getTextFromXPointers(backward and edge or x, backward and x or edge))
		end
		local first = piece(d:getNextVisibleWordEnd(left))
		if not first then
			return {}
		end
		local prefix
		while true do
			local prev = piece(d:getPrevVisibleWordEnd(first.start))
			if not prev then
				prefix = fringe(first.start, true)
				break
			end
			local between = gap(prev, first)
			if boundary(between) then
				prefix = between
				break
			end
			first = prev
		end

		local chunks, starts, ends = {}, {}, {}
		local size = 0
		local function append(text)
			size = size + #text
			assert(size <= MAX_BYTES, "viewport exceeds text limit")
			chunks[#chunks + 1] = text
		end
		append(prefix)
		local current = first
		while true do
			starts[size + 1] = current.start
			append(current.text)
			ends[size] = current.finish
			local following = d:getNextVisibleWordStart(current.finish)
			if not following then
				append(fringe(current.finish, false))
				break
			end
			local next_word = assert(piece(d:getNextVisibleWordEnd(following)))
			assert(ordered(d, current.start, next_word.start), "stationary word cursor")
			local between = gap(current, next_word)
			append(between)
			if right and not ordered(d, next_word.start, right) and boundary(between) then
				break
			end
			current = next_word
		end
		local result = {}
		for _, token in ipairs(language.tokens(table.concat(chunks))) do
			if active[token.word] then
				budget()
				local start, finish = starts[token.start], ends[token.finish]
				-- An elided French word ("l'homme") starts inside the engine's word:
				-- step over the prefix one character at a time.
				if not start and token.unit_start and starts[token.unit_start] then
					start = starts[token.unit_start]
					for _ = 1, token.skip do
						start = start and d:getNextVisibleChar(start)
					end
				end
				if
					start
					and finish
					and ordered(d, left, finish)
					and (not right or ordered(d, start, right))
					and onScreen(ui, start, finish)
				then
					local a = d.getNormalizedXPointer and d:getNormalizedXPointer(start) or start
					local b = d.getNormalizedXPointer and d:getNormalizedXPointer(finish) or finish
					result[#result + 1] = { word = token.word, anchor = a .. "|" .. b, start = start, finish = finish }
				end
			end
		end
		return result
	end)
end

return Document
