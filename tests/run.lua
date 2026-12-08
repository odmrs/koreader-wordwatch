-- SPDX-License-Identifier: GPL-3.0-or-later
package.path = "./wordwatch.koplugin/?.lua;./?.lua;./.deps/?.lua;" .. package.path

local passed, failed = 0, 0

local function test(name, action)
	local ok, err = xpcall(action, debug.traceback)
	if ok then
		passed = passed + 1
		print("PASS " .. name)
	else
		failed = failed + 1
		io.stderr:write("FAIL " .. name .. "\n" .. tostring(err) .. "\n")
	end
end

local function equal(actual, expected)
	if actual ~= expected then
		error(("Expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
	end
end

local suites = { ... }
if #suites == 0 then
	suites = { "tests/test_core.lua", "tests/test_store.lua" }
	suites[#suites + 1] = "tests/test_plugin.lua"
	suites[#suites + 1] = "tests/test_ui.lua"
end

for _, suite in ipairs(suites) do
	local register = assert(loadfile(suite))()
	register(test, equal)
end

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	os.exit(1)
end
