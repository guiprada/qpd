-- Unit tests for qpd itself, runnable with plain Lua (no LÖVE needed).
-- From the repository root:  luajit tests/run_tests.lua
-- (lua5.1 and later work too.) Exits non-zero if any test fails.

-- Work out the repository root from this script's own path, so the suite
-- runs from any directory.
local script_dir = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local root = script_dir .. "/.."

package.path = script_dir .. "/?.lua;" .. package.path

-- qpd modules require each other as "qpd.<name>", which assumes the repo is
-- checked out in a folder named qpd (as a submodule usually is). Resolve
-- "qpd.<name>" against the repo root instead, whatever its folder is called.
local loaders = package.loaders or package.searchers
table.insert(loaders, 2, function(name)
	local rest = name:match("^qpd%.(.+)$")
	if not rest then return nil end
	local path = root .. "/" .. rest:gsub("%.", "/") .. ".lua"
	local f = io.open(path, "r")
	if not f then return "\n\tno file '" .. path .. "'" end
	f:close()
	return assert(loadfile(path))
end)

local suites = {
	"test_ann_neat",
	"test_population_io",
}

local total_failures = 0

for _, suite in ipairs(suites) do
	print("\n=== " .. suite .. " ===")
	local failures = require(suite)
	total_failures = total_failures + (failures or 0)
end

print(string.rep("=", 40))
if total_failures == 0 then
	print("ALL TESTS PASSED")
else
	print(total_failures .. " TOTAL FAILURE(S)")
	os.exit(1)
end
