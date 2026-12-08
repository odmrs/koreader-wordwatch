-- SPDX-License-Identifier: GPL-3.0-or-later
-- French uses the Latin word rules of the English module, then splits an
-- elided article or pronoun ("l'homme", "qu'il") from the word it precedes.
local English = require("wordwatch/languages/english")

local French = { code = "fr" }

local elisions = {
	c = true,
	d = true,
	j = true,
	l = true,
	m = true,
	n = true,
	s = true,
	t = true,
	qu = true,
	jusqu = true,
	lorsqu = true,
	puisqu = true,
	quoiqu = true,
}

local function split(word)
	local prefix, rest = word:match("^([^']+)'(.+)$")
	if prefix and elisions[prefix] then
		return rest, prefix
	end
	return word
end

-- The apostrophe in the source may be any of the forms English folds to "'".
local apostrophes = { "'", "\226\128\153", "\202\188", "\226\128\152" }

function French.tokens(text)
	local tokens = English.tokens(text)
	for _, token in ipairs(tokens) do
		local word, prefix = split(token.word)
		if prefix then
			local source = text:sub(token.start, token.finish)
			local after
			for _, mark in ipairs(apostrophes) do
				local at = source:find(mark, 1, true)
				if at and (not after or at + #mark < after) then
					after = at + #mark
				end
			end
			-- The prefix is ASCII, so its length in bytes is its length in characters.
			token.unit_start, token.skip = token.start, #prefix + 1
			token.word, token.start = word, token.start + after - 1
		end
	end
	return tokens
end

function French.normalize(text)
	local word, err = English.normalize(text)
	if not word then
		return nil, err
	end
	return (split(word))
end

return French
