-- SPDX-License-Identifier: GPL-3.0-or-later
local UTF8 = {}

-- A malformed byte advances by one so the caller can preserve word boundaries
-- or insert a replacement character without losing following valid text.
function UTF8.decode(text, position)
	local lead = text:byte(position)
	if lead < 0x80 then
		return lead, position + 1
	end

	local codepoint, width, minimum
	if lead >= 0xC2 and lead <= 0xDF then
		codepoint, width, minimum = lead - 0xC0, 2, 0x80
	elseif lead >= 0xE0 and lead <= 0xEF then
		codepoint, width, minimum = lead - 0xE0, 3, 0x800
	elseif lead >= 0xF0 and lead <= 0xF4 then
		codepoint, width, minimum = lead - 0xF0, 4, 0x10000
	else
		return nil, position + 1
	end

	for i = position + 1, position + width - 1 do
		local byte = text:byte(i)
		if not byte or byte < 0x80 or byte > 0xBF then
			return nil, position + 1
		end
		codepoint = codepoint * 0x40 + byte - 0x80
	end
	if codepoint < minimum or codepoint > 0x10FFFF or (codepoint >= 0xD800 and codepoint <= 0xDFFF) then
		return nil, position + 1
	end
	return codepoint, position + width
end

-- This encoder is only used for lowercase Latin codepoints (up to U+1EFF).
function UTF8.encode(codepoint)
	if codepoint < 0x80 then
		return string.char(codepoint)
	elseif codepoint < 0x800 then
		return string.char(0xC0 + math.floor(codepoint / 0x40), 0x80 + codepoint % 0x40)
	end
	return string.char(
		0xE0 + math.floor(codepoint / 0x1000),
		0x80 + math.floor(codepoint / 0x40) % 0x40,
		0x80 + codepoint % 0x40
	)
end

return UTF8
