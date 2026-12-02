-- Balances the test suite's plans in the game (test-world/run_headless.sh solver): each plan
-- of plans.lua (made by solver_plans.lua from stoich/tests/fixtures) goes into Stoich through
-- its debug interface as a plan string's table, and is balanced as after a change and as
-- Find a fix does. The answers go to script-output/stoich-solver/report.txt, to compare with
-- what plain Lua gives offline; the game's profiler times each balance in times.txt.

local summary = require("summary")
local PLANS = require("plans")
local D = "stoich-debug"
local OUT = "stoich-solver/"

script.on_event(defines.events.on_tick, function()
  storage.t = (storage.t or 0) + 1
  if storage.t ~= 2 then return end
  local out = {}
  local ok, err = pcall(function()
    for _, p in ipairs(PLANS) do
      local key = "solver-" .. p.name
      out[#out + 1] = "== " .. p.name
      local n, why = remote.call(D, "import_plan", key, helpers.json_to_table(p.json))
      if not n then error(p.name .. ": " .. tostring(why)) end
      for _, full in ipairs({ false, true }) do
        local label = full and "find a fix" or "a change"
        local r = remote.call(D, "balance", key, full, OUT .. "times.txt", string.format("%-28s %-11s", p.name, label))
        out[#out + 1] = "-- " .. label
        for _, line in ipairs(summary(r, remote.call(D, "factories", key))) do out[#out + 1] = line end
        helpers.write_file(OUT .. "work.txt", string.format("%-28s %-11s work %.2f M\n", p.name, label, (r.lp_work or 0) / 1e6), true)
      end
    end
  end)
  if not ok then out[#out + 1] = "ERROR " .. tostring(err) end
  helpers.write_file(OUT .. "report.txt", table.concat(out, "\n") .. "\n")
  helpers.write_file(OUT .. "done.txt", ok and "done\n" or "failed\n")
end)
