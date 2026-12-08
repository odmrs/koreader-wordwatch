-- SPDX-License-Identifier: GPL-3.0-or-later
local UTF8 = require("wordwatch/utf8")

local Export = {}

local columns = {
	"word",
	"language",
	"status",
	"epoch",
	"count",
	"book_count",
	"books",
	"context",
	"created_at",
	"updated_at",
	"started_at",
	"last_seen_at",
}

local function escapeText(text, escape)
	local pieces = {}
	local position, start = 1, 1
	while position <= #text do
		local codepoint, next_position = UTF8.decode(text, position)
		local replacement
		if codepoint then
			replacement = escape(codepoint)
		else
			replacement = "�"
		end
		if replacement then
			pieces[#pieces + 1] = text:sub(start, position - 1)
			pieces[#pieces + 1] = replacement
			start = next_position
		end
		position = next_position
	end
	pieces[#pieces + 1] = text:sub(start)
	return table.concat(pieces)
end

local function finiteNumber(value)
	return type(value) == "number" and value > -math.huge and value < math.huge
end

local hazardous_start = {
	[0x09] = true, -- tab
	[0x0A] = true, -- line feed
	[0x0D] = true, -- carriage return
	[0x2B] = true, -- +
	[0x2D] = true, -- -
	[0x3D] = true, -- =
	[0x40] = true, -- @
	[0x2212] = true, -- minus sign
	[0xFF0B] = true, -- full-width +
	[0xFF0D] = true, -- full-width -
	[0xFF1D] = true, -- full-width =
	[0xFF20] = true, -- full-width @
}

local function isLeadingSpace(codepoint)
	return codepoint <= 0x20
		or codepoint == 0x7F
		or codepoint == 0x85
		or codepoint == 0xA0
		or codepoint == 0xAD
		or codepoint == 0x1680
		or (codepoint >= 0x2000 and codepoint <= 0x200F)
		or (codepoint >= 0x2028 and codepoint <= 0x202F)
		or codepoint == 0x205F
		or (codepoint >= 0x2060 and codepoint <= 0x206F)
		or codepoint == 0x3000
		or codepoint == 0xFEFF
end

local function startsFormula(text)
	local position = 1
	while position <= #text do
		local codepoint, next_position = UTF8.decode(text, position)
		if codepoint and hazardous_start[codepoint] then
			return true
		end
		if not codepoint or not isLeadingSpace(codepoint) then
			break
		end
		position = next_position
	end
	return false
end

local function escapeCSV(codepoint)
	if codepoint == 0x22 then
		return '""'
	elseif codepoint < 0x20 and codepoint ~= 0x09 and codepoint ~= 0x0A and codepoint ~= 0x0D then
		return "�"
	end
end

local function csvCell(value)
	if type(value) == "string" then
		local prefix = startsFormula(value) and "'" or ""
		return '"' .. prefix .. escapeText(value, escapeCSV) .. '"'
	end
	return finiteNumber(value) and tostring(value) or ""
end

local function bookTitles(books)
	local titles = {}
	for _, book in ipairs(books) do
		titles[#titles + 1] = book.title
	end
	return table.concat(titles, "\n")
end

function Export.csv(rows)
	local header = {}
	for index, column in ipairs(columns) do
		header[index] = column == "books" and "book_titles" or column
	end

	local lines = { table.concat(header, ",") }
	for _, row in ipairs(rows) do
		local cells = {}
		for index, column in ipairs(columns) do
			local value = column == "books" and bookTitles(row.books) or row[column]
			cells[index] = csvCell(value)
		end
		lines[#lines + 1] = table.concat(cells, ",")
	end
	return table.concat(lines, "\r\n") .. "\r\n"
end

local json_escapes = {
	[0x08] = "\\b",
	[0x09] = "\\t",
	[0x0A] = "\\n",
	[0x0C] = "\\f",
	[0x0D] = "\\r",
	[0x22] = '\\"',
	[0x5C] = "\\\\",
}

local function escapeJSON(codepoint)
	if json_escapes[codepoint] then
		return json_escapes[codepoint]
	end
	if codepoint < 0x20 or codepoint == 0x2028 or codepoint == 0x2029 then
		return ("\\u%04x"):format(codepoint)
	end
end

local function jsonScalar(value)
	if type(value) == "string" then
		return '"' .. escapeText(value, escapeJSON) .. '"'
	end
	return finiteNumber(value) and tostring(value) or "null"
end

local function jsonBooks(books)
	local entries = {}
	for _, book in ipairs(books) do
		entries[#entries + 1] = '{"title":' .. jsonScalar(book.title) .. ',"count":' .. jsonScalar(book.count) .. "}"
	end
	return "[" .. table.concat(entries, ",") .. "]"
end

function Export.json(rows)
	local objects = {}
	for _, row in ipairs(rows) do
		local fields = {}
		for index, column in ipairs(columns) do
			local value = column == "books" and jsonBooks(row.books) or jsonScalar(row[column])
			fields[index] = '"' .. column .. '":' .. value
		end
		objects[#objects + 1] = "{" .. table.concat(fields, ",") .. "}"
	end
	return "[" .. table.concat(objects, ",") .. "]\n"
end

return Export
