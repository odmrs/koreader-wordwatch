-- SPDX-License-Identifier: GPL-3.0-or-later
return function(test, equal)
	local function english()
		local ok, module = pcall(require, "wordwatch/languages/english")
		assert(ok, "English normalization and tokenization are unavailable")
		return module
	end

	test("English selections fold Latin case and normalize internal connectors", function()
		local language = english()
		equal(language.code, "en")
		equal(language.normalize("  “CAFÉ”  "), "café")
		equal(language.normalize("ŒUVRE"), "œuvre")
		equal(language.normalize("‘CAN’T’"), "can't")
		equal(language.normalize("Mother‑in‐law"), "mother-in-law")
		equal(language.normalize("it's—fine"), nil)
	end)

	test("English selections reject phrases, mixed alphabets, digits and damaged UTF-8", function()
		local language = english()
		for _, input in ipairs({ "", "two words", "heλlo", "élan猫", "123he", "42 he", "a_b", "a--b", "a\255" }) do
			local word, err = language.normalize(input)
			equal(word, nil)
			assert(err, "Unsupported selections must explain the failure")
		end
	end)

	test("English tokenizer uses whole words and reports source byte offsets", function()
		local text = "The ‘HE’, running run; can't can. Café—RUN. café猫! heλlo"
		local tokens = english().tokens(text)
		local words, sources = {}, {}
		for i, token in ipairs(tokens) do
			words[i] = token.word
			sources[i] = text:sub(token.start, token.finish)
		end
		equal(table.concat(words, "|"), "the|he|running|run|can't|can|café|run")
		equal(table.concat(sources, "|"), "The|HE|running|run|can't|can|Café|RUN")
	end)

	test("Unicode numbers and joiners never create partial English words", function()
		local language = english()
		equal(language.normalize("“--ENGLISH--”"), "english")
		equal(language.normalize("run〇"), nil)
		equal(#language.tokens("H₂O he⁠llo he‍llo run〇"), 0)
	end)

	test("A soft hyphen stays inside the word it splits", function()
		local language = english()
		local text = "un\194\173familiar words"
		local words = {}
		for i, token in ipairs(language.tokens(text)) do
			words[i] = token.word
		end
		equal(table.concat(words, "|"), "unfamiliar|words")
		equal(language.normalize("un\194\173familiar"), "unfamiliar")
	end)

	test("A double hyphen dash separates the words on either side", function()
		local words = {}
		for i, token in ipairs(english().tokens("he said--watching the lantern--and left")) do
			words[i] = token.word
		end
		equal(table.concat(words, "|"), "he|said|watching|the|lantern|and|left")
	end)

	test("French splits elided articles and pronouns from the word that follows", function()
		local ok, French = pcall(require, "wordwatch/languages/french")
		assert(ok, "French is unavailable")
		equal(French.code, "fr")
		local text = "L’homme d'accord qu'il aujourd'hui jusqu'à peut-être"
		local words, sources = {}, {}
		for i, token in ipairs(French.tokens(text)) do
			words[i] = token.word
			sources[i] = text:sub(token.start, token.finish)
		end
		equal(table.concat(words, "|"), "homme|accord|il|aujourd'hui|à|peut-être")
		equal(table.concat(sources, "|"), "homme|accord|il|aujourd'hui|à|peut-être")
		equal(French.normalize("l'Homme"), "homme")
		equal(French.normalize("homme"), "homme")
		equal(english().normalize("l'homme"), "l'homme")
	end)

	test("A book's language picks its module, and English is the fallback", function()
		local Languages = require("wordwatch/languages")
		equal(Languages.forBook("fr").code, "fr")
		equal(Languages.forBook("fr-CA").code, "fr")
		equal(Languages.forBook("FR_fr").code, "fr")
		equal(Languages.forBook("en-GB").code, "en")
		equal(Languages.forBook(nil).code, "en")
		equal(Languages.forBook("pt-BR").code, "en")
	end)

	test("Latin-1 superscripts and fractions never create partial English words", function()
		local language = english()
		for _, input in ipairs({ "¹run", "run²", "h³o", "run¼", "run½", "run¾" }) do
			equal(#language.tokens(input), 0)
			equal(language.normalize(input), nil)
		end
		equal(language.normalize("«run»"), "run")
	end)

	test("Tracker normalizes selections through an interchangeable language", function()
		local ok, Tracker = pcall(require, "wordwatch/tracker")
		assert(ok, "Occurrence tracker is unavailable")
		local SQLite = require("tests.sqlite")
		local Store = require("wordwatch/store")
		local store = assert(Store.open(":memory:", SQLite))
		local language = {
			code = "test",
			normalize = function(text)
				return "fixture-" .. text
			end,
		}
		local tracker = Tracker.new(store, language)
		assert(tracker:watch("word", "book-a", { { word = "fixture-word", anchor = "/a.1" } }, "A"))
		equal(tracker:activeWords()["fixture-word"], true)
		equal(
			tracker:record("book-a", "A", {
				{ word = "fixture-word", anchor = "/a.1" },
				{ word = "fixture-word", anchor = "/a.2" },
			}),
			1
		)
		equal(store:list()[1].language, "test")
		equal(store:list()[1].count, 1)
		assert(store:close())
	end)

	local function exporter()
		local ok, module = pcall(require, "wordwatch/export")
		assert(ok, "Word Watch CSV/JSON exports are unavailable")
		return module
	end

	test("CSV preserves multilingual text, embedded quotes, commas and multiline context", function()
		local rows = {
			{
				word = "café",
				language = "en",
				status = "active",
				epoch = 2,
				count = 3,
				book_count = 1,
				books = { { id = "opaque-id", title = 'Téa, "Vol. 1" 📘', count = 3 } },
				context = 'She said, "Café!"\nAgain.',
				created_at = 1,
				updated_at = 2,
				started_at = 2,
				last_seen_at = 3,
			},
		}
		local csv = exporter().csv(rows)
		equal(
			csv,
			"word,language,status,epoch,count,book_count,book_titles,context,created_at,updated_at,started_at,last_seen_at\r\n"
				.. '"café","en","active",2,3,1,"Téa, ""Vol. 1"" 📘","She said, ""Café!""\nAgain.",1,2,2,3\r\n'
		)
	end)

	test("CSV neutralizes formula triggers at the start of text cells", function()
		local export = exporter()
		local triggers =
			{ "=2+2", "+2+2", "-2+2", "@SUM(1)", "  =2+2", "\ttext", "\rtext", "\ntext", " ＝2+2", "​+2" }
		for _, trigger in ipairs(triggers) do
			local csv = export.csv({
				{
					word = trigger,
					language = "en",
					status = "active",
					epoch = 1,
					count = 1,
					book_count = 1,
					books = { { title = trigger, count = 1 } },
					context = trigger,
				},
			})
			local guard = "\"'" .. trigger .. '"'
			assert(csv:find(guard .. ',"en"', 1, true), "Word cell has an active formula prefix")
			assert(csv:find(guard .. "," .. guard .. ",", 1, true), "Title or context has an active formula prefix")
		end
	end)

	test("JSON uses valid escaping and includes only public export fields", function()
		local export = exporter()
		local json = export.json({
			{
				word = "café",
				language = "en",
				status = "stopped",
				epoch = 2,
				count = 1,
				book_count = 1,
				books = {
					{ title = 'Téa, "Vol. 1" 📘', count = 1, id = "opaque-id", path = "/private/synthetic.epub" },
				},
				context = 'Quote " slash \\ newline\n tab\t carriage\r null\0 ctrl\1 invalid\255 next line',
				anchor = "/xpointer.17",
				path = "/private/synthetic.epub",
				created_at = 1,
				updated_at = 2,
				started_at = 2,
			},
		})
		equal(
			json,
			'[{"word":"café","language":"en","status":"stopped","epoch":2,"count":1,"book_count":1,'
				.. '"books":[{"title":"Téa, \\"Vol. 1\\" 📘","count":1}],'
				.. '"context":"Quote \\" slash \\\\ newline\\n tab\\t carriage\\r null\\u0000 ctrl\\u0001 '
				.. 'invalid� next\\u2028line",'
				.. '"created_at":1,"updated_at":2,"started_at":2,"last_seen_at":null}]\n'
		)
		equal(export.json({}), "[]\n")
	end)
end
