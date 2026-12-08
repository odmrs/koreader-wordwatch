-- SPDX-License-Identifier: GPL-3.0-or-later
local English = require("wordwatch/languages/english")

local Tracker = {}
Tracker.__index = Tracker

function Tracker.new(store, language)
	return setmetatable({ store = store, language = language or English }, Tracker)
end

function Tracker:watch(selection, book_id, occurrences, title)
	local word, err = self.language.normalize(selection)
	if not word then
		return nil, err
	end
	return self.store:watch(word, self.language.code, book_id, occurrences, title)
end

function Tracker:record(book_id, title, occurrences)
	return self.store:record(book_id, title, occurrences, self.language.code)
end

function Tracker:activeWords()
	return self.store:activeWords(self.language.code)
end

return Tracker
