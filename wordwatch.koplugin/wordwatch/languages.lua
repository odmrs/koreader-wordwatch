-- SPDX-License-Identifier: GPL-3.0-or-later
local English = require("wordwatch/languages/english")
local French = require("wordwatch/languages/french")

local Languages = { English, French }

-- Pick the module for a book's language tag ("fr", "fr-CA"). Other Latin-script
-- languages use the English rules, which keep accented letters.
function Languages.forBook(tag)
	local code = type(tag) == "string" and tag:lower():match("^%a+") or nil
	for _, language in ipairs(Languages) do
		if language.code == code then
			return language
		end
	end
	return English
end

return Languages
