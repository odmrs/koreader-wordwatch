-- SPDX-License-Identifier: GPL-3.0-or-later
local UTF8 = require("wordwatch/utf8")

local English = { code = "en" }

local SOFT_HYPHEN = 0xAD

local connectors = {
	[0x27] = "'",
	[0x2D] = "-",
	[0x02BC] = "'",
	[0x2010] = "-",
	[0x2011] = "-",
	[0x2018] = "'",
	[0x2019] = "'",
}

local function between(value, first, last)
	return value >= first and value <= last
end

local function lowerLatin(codepoint)
	if between(codepoint, 0x41, 0x5A) or between(codepoint, 0xC0, 0xD6) or between(codepoint, 0xD8, 0xDE) then
		return codepoint + 0x20
	end
	if between(codepoint, 0x61, 0x7A) or between(codepoint, 0xDF, 0xF6) or between(codepoint, 0xF8, 0xFF) then
		return codepoint
	end
	if codepoint == 0x130 then
		return 0x69
	elseif codepoint == 0x178 then
		return 0xFF
	elseif codepoint == 0x17F then
		return 0x73
	elseif codepoint == 0x1E9E then
		return 0xDF
	end
	-- Upper/lower pairs in Latin Extended-A and Latin Extended Additional.
	if
		between(codepoint, 0x100, 0x137)
		or between(codepoint, 0x14A, 0x177)
		or between(codepoint, 0x1E00, 0x1E95)
		or between(codepoint, 0x1EA0, 0x1EFF)
	then
		return codepoint + (1 - codepoint % 2)
	end
	if between(codepoint, 0x139, 0x148) or between(codepoint, 0x179, 0x17E) then
		return codepoint + codepoint % 2
	end
	if codepoint == 0x138 or codepoint == 0x149 or between(codepoint, 0x1E96, 0x1E9D) or codepoint == 0x1E9F then
		return codepoint
	end
end

local function isBoundary(codepoint)
	if not codepoint then
		return false
	end
	if codepoint < 0x80 then
		return codepoint ~= 0x5F and not between(codepoint, 0x30, 0x39)
	end
	if between(codepoint, 0xA0, 0xBF) then
		-- Keep ordinal letters, the micro sign, superscript digits and fractions inside the unit.
		return codepoint ~= 0xAA
			and codepoint ~= 0xBA
			and codepoint ~= 0xB5
			and not between(codepoint, 0xB2, 0xB3)
			and codepoint ~= 0xB9
			and not between(codepoint, 0xBC, 0xBE)
	end
	return codepoint == 0x85
		or codepoint == 0xD7
		or codepoint == 0xF7
		or codepoint == 0x1680
		or between(codepoint, 0x2000, 0x200B)
		or (between(codepoint, 0x2010, 0x205F) and codepoint ~= 0x203F and codepoint ~= 0x2040 and codepoint ~= 0x2054)
		or between(codepoint, 0x20A0, 0x20CF)
		or between(codepoint, 0x2190, 0x2BFF)
		or between(codepoint, 0x3000, 0x3004)
		or between(codepoint, 0x3008, 0x3020)
		or between(codepoint, 0x1F300, 0x1FAFF)
end

-- A unit with unsupported letters or digits is skipped as a whole so that
-- an English substring of an unsupported word cannot be counted.
local function scan(text)
	local tokens, pieces = {}, {}
	local first, last, pending
	local invalid, skipped = false, false

	local function emit()
		if first then
			if invalid then
				skipped = true
			else
				tokens[#tokens + 1] = { word = table.concat(pieces), start = first, finish = last }
			end
		end
		first, last, pending = nil, nil, nil
		invalid, pieces = false, {}
	end

	local position = 1
	while position <= #text do
		local codepoint, next_position = UTF8.decode(text, position)
		local letter = codepoint and lowerLatin(codepoint)
		local connector = connectors[codepoint]
		-- A soft hyphen is an invisible hyphenation hint, not part of the word.
		if codepoint == SOFT_HYPHEN then -- luacheck: ignore 542
		elseif connector then
			if pending then
				-- Two connectors in a row, as in "said--watching", are a dash.
				emit()
			elseif first then
				pending = connector
			end
		elseif letter or not isBoundary(codepoint) then
			first, last = first or position, next_position - 1
			if pending then
				pieces[#pieces + 1], pending = pending, nil
			end
			if letter then
				pieces[#pieces + 1] = UTF8.encode(letter)
			else
				invalid = true
			end
		elseif first then
			emit()
		end
		position = next_position
	end
	emit()
	return tokens, skipped
end

-- Positions are inclusive, one-based byte offsets into the original UTF-8.
function English.tokens(text)
	local tokens = scan(text)
	return tokens
end

function English.normalize(text)
	if type(text) == "string" then
		local tokens, skipped = scan(text)
		if #tokens == 1 and not skipped then
			return tokens[1].word
		end
	end
	return nil, "single_english_word_required"
end

return English
