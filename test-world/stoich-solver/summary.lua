-- One balance of a plan as text lines: what the game's Lua and plain Lua must agree on.
-- Shared by the mod (in the game) and solver_plans.lua (offline), so both write the same.

local function num(v)
  if v == nil then return "nil" end
  if math.abs(v) < 1e-9 then return "0" end
  return string.format("%.6g", v)
end

--- @param r table a plan balance (plan.rebalance, plan.find_fix)
--- @param factories table { [id] = factory } of the plan
--- @return string[] lines
return function(r, factories)
  local out = { "status " .. r.status .. (r.complicated and " complicated" or "") .. (r.too_complicated and " too_complicated" or "")
    .. (r.with_fixes and " with_fixes" or "") .. (r.fixes and (r.fixes_close and " fixes_close" or " fixes_partial") or "") }
  for _, fix in ipairs(r.fixes or {}) do
    local keys = {}
    for _, k in ipairs(fix.keys) do keys[#keys + 1] = k .. "=" .. num(fix.rates[k]) end
    out[#out + 1] = "fix " .. table.concat(keys, " ") .. (#fix.alternatives > 0 and (" or " .. table.concat(fix.alternatives, ",")) or "")
  end
  for _, item in ipairs(r.splits_in_way or {}) do out[#out + 1] = "split in the way " .. item end
  -- copies by factory name, a void's or import's rate by item (ids differ between runs)
  local lines = {}
  for id, f in pairs(factories) do
    if f.kind == "factory" then
      lines[#lines + 1] = "copies " .. f.name .. " " .. (r.undetermined[id] and "?" or num(r.counts[id]))
    end
  end
  for uid, count in pairs(r.counts) do
    if type(uid) == "string" then
      local id, key = uid:match("^(%d+):(.+)$")
      local f = factories[tonumber(id)]
      lines[#lines + 1] = (f and f.kind or "?") .. " " .. key .. " " .. (r.undetermined[uid] and "?" or num(count))
    end
  end
  table.sort(lines)
  for _, line in ipairs(lines) do out[#out + 1] = line end
  return out
end
