-- Freshness of items that spoil, worked out from the time they wait. Pure: no game API;
-- spoil times come in as plain tables.
--
-- Three rules of the game make the average freshness of a flow exact (docs/solver.md):
-- an item loses 1 ÷ its spoil time of its freshness a second, wherever it is; stacks that
-- merge take the average by count; a product starts at the average of its ingredients that
-- spoil. So an item held h seconds comes out h ÷ T less fresh, whatever holds it, and the
-- freshness of every item is the answer of a linear system on the plan's own graph.
--
-- Everything here is counted in freshness lost: 0 is fresh, 1 is spoiled.

local linalg = require("scripts.linalg")

local freshness = {}

-- A share of freshness below this is nothing (rounding of the elimination).
freshness.EPS = 1e-9

local function sorted_keys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

--- Solve a system of pools. A pool is an item at one place: what comes into it mixes by
--- rate, then waits there. A source's loss is that of the pools it is made from (by its
--- weights) and of what comes from outside, plus its own.
--- @param pools table<string, table> { [key] = {
---   sources = { { rate, weights = { [pool key] = w }?, outside = { [key] = w }?, losses = term[]? } },
---   losses = term[]? (the pool's own: what it waits) } }
---   term = { id = string (the same loss by two ways is one), points = number, ... }
--- @return table<string, table> { [key] = { lost = points with everything from outside fresh,
---   outside = { [key] = weight of what the item from outside has lost },
---   why = term[] (copies, points as they reach this pool; the most first),
---   of = { pool key... } (the other pools it is made of, at any remove),
---   stuck = true? (made only of itself: nothing fresh ever comes in) } }
function freshness.solve(pools)
  local keys = sorted_keys(pools)
  local n = #keys
  local index = {}
  for i, key in ipairs(keys) do index[key] = i end
  -- per pool: its weights on the pools (A), on the outside (B), its own terms
  local A, B, own = {}, {}, {}
  for i, key in ipairs(keys) do
    local pool = pools[key]
    local row, outside, terms = {}, {}, {}
    local total = 0
    for _, s in ipairs(pool.sources or {}) do
      if s.rate > 0 then total = total + s.rate end
    end
    for _, s in ipairs(pool.sources or {}) do
      if s.rate > 0 then
        local share = s.rate / total
        for _, k in ipairs(sorted_keys(s.weights or {})) do
          -- (a weight on what isn't a pool: that comes fresh)
          local j = index[k]
          if j then row[j] = (row[j] or 0) + share * s.weights[k] end
        end
        for _, k in ipairs(sorted_keys(s.outside or {})) do outside[k] = (outside[k] or 0) + share * s.outside[k] end
        for _, term in ipairs(s.losses or {}) do terms[#terms + 1] = { term = term, points = term.points * share } end
      end
    end
    for _, term in ipairs(pool.losses or {}) do terms[#terms + 1] = { term = term, points = term.points } end
    A[i], B[i], own[i] = row, outside, terms
  end
  -- (I − A) lost = own losses; the inverse says what each pool's loss costs every other
  local function reduce(fixed)
    local M, b = {}, {}
    for i = 1, n do
      local row = {}
      for j = 1, n do row[j] = 0 end
      row[i] = 1
      if fixed[i] then
        b[i] = fixed[i]
      else
        for j, w in pairs(A[i]) do row[j] = row[j] - w end
        local sum = 0
        for _, t in ipairs(own[i]) do sum = sum + t.points end
        b[i] = sum
      end
      M[i] = row
    end
    return linalg.rref(M, b, n)
  end
  local fixed = {}
  local R = reduce(fixed)
  if #R.free > 0 then
    -- an item made only of itself (a loop nothing fresh comes into): fresh if nothing is
    -- lost on the way round, spoiled otherwise
    local lost = #R.inconsistent > 0 and 1 or 0
    for _, col in ipairs(R.free) do fixed[col] = lost end
    R = reduce(fixed)
  end
  local out = {}
  for i, key in ipairs(keys) do
    local row = R.matrix[R.pivot_row[i]]
    local entry = { lost = R.solution[i], outside = {}, why = {}, of = {}, stuck = fixed[i] and true or nil }
    local by_id = {}
    for k = 1, n do
      local share = row[n + 1 + k]
      if k ~= i and math.abs(share) > freshness.EPS then entry.of[#entry.of + 1] = keys[k] end
      if math.abs(share) > freshness.EPS and not fixed[k] then
        for _, e in ipairs(sorted_keys(B[k])) do entry.outside[e] = (entry.outside[e] or 0) + share * B[k][e] end
        for _, t in ipairs(own[k]) do
          local id = t.term.id
          local seen = by_id[id]
          if not seen then
            seen = {}
            for f, v in pairs(t.term) do seen[f] = v end
            seen.points = 0
            by_id[id] = seen
            entry.why[#entry.why + 1] = seen
          end
          seen.points = seen.points + share * t.points
        end
      end
    end
    for j = #entry.why, 1, -1 do
      if math.abs(entry.why[j].points) <= freshness.EPS then table.remove(entry.why, j) end
    end
    table.sort(entry.why, function(a, b)
      if a.points ~= b.points then return a.points > b.points end
      return a.id < b.id
    end)
    if math.abs(entry.lost) <= freshness.EPS then entry.lost = 0 end
    out[key] = entry
  end
  return out
end

--- One block (a factory at its balanced counts): the freshness of each item that spoils
--- where the block uses it or sends it out, after it waited there.
--- @param lines table[] { id, rate = { [key] = per second at the line's count: + made, − used },
---   counted = { [key] = weight }? (the inputs a product's freshness is the average of;
---     nil: every input, by its rate),
---   time = seconds a craft takes (the product ages from its start),
---   made = { [key] = "always" (fresh whatever went in) | share spoiled on top (0 to 1) }? }
--- @param inflow table { [key] = per second that comes in from outside the block }
--- @param holds table { [key] = seconds the block holds the item }
--- @param spoil table { [key] = seconds } of each key that spoils
--- @return table? freshness.solve's answer per key that spoils; `outside` weighs the block's
---   own inputs. Terms: { kind = "hold", item, seconds }, { kind = "craft", item, line, seconds },
---   { kind = "recipe", item, line }. nil: nothing here spoils
function freshness.block(lines, inflow, holds, spoil)
  local pools = {}
  local function pool(key)
    local p = pools[key]
    if not p then
      p = { sources = {}, losses = {} }
      local held = holds and holds[key] or 0
      if held > 0 then p.losses[1] = { id = "hold|" .. key, kind = "hold", item = key, seconds = held, points = held / spoil[key] } end
      pools[key] = p
    end
    return p
  end
  for _, key in ipairs(sorted_keys(inflow or {})) do
    if spoil[key] and inflow[key] > 0 then table.insert(pool(key).sources, { rate = inflow[key], outside = { [key] = 1 } }) end
  end
  for _, line in ipairs(lines) do
    -- what its products' freshness is the average of
    local weights, total = {}, 0
    for _, key in ipairs(sorted_keys(line.rate)) do
      local w = line.counted and (line.counted[key] or 0) or -line.rate[key]
      if spoil[key] and line.rate[key] < 0 then
        pool(key)
        if w > 0 then
          weights[key] = w
          total = total + w
        end
      end
    end
    for key, w in pairs(weights) do weights[key] = w / total end
    for _, key in ipairs(sorted_keys(line.rate)) do
      if spoil[key] and line.rate[key] > 0 then
        local made = line.made and line.made[key]
        local source = { rate = line.rate[key], losses = {} }
        if made ~= "always" then
          source.weights = weights
          if (line.time or 0) > 0 then
            source.losses[#source.losses + 1] = { id = "craft|" .. tostring(line.id) .. "|" .. key, kind = "craft", item = key, line = line.id,
              seconds = line.time, points = line.time / spoil[key] }
          end
          if type(made) == "number" and made > 0 then
            source.losses[#source.losses + 1] = { id = "recipe|" .. tostring(line.id) .. "|" .. key, kind = "recipe", item = key, line = line.id, points = made }
          end
        end
        table.insert(pool(key).sources, source)
      end
    end
  end
  if next(pools) == nil then return nil end
  return freshness.solve(pools)
end

--- A plan: the freshness of each item that spoils as its makers send it out.
--- @param blocks table[] { id, out = { [key] = per second the block sends out },
---   fresh = freshness.block's answer for it }
--- @param others table[] what else brings an item in: { key, rate, lost = points?, id? }
---   (an import: `lost` is what it has lost on arrival; what spoiled into the item: fresh)
--- @return table { [key] = { lost, why } } (freshness.solve's answer). Terms carry `block`
function freshness.plan(blocks, others)
  local pools = {}
  local function pool(key)
    pools[key] = pools[key] or { sources = {} }
    return pools[key]
  end
  for _, block in ipairs(blocks) do
    for _, key in ipairs(sorted_keys(block.fresh or {})) do
      local entry = block.fresh[key]
      -- what the block takes in is an item of the plan, made or not
      for input in pairs(entry.outside) do pool(input) end
      local rate = block.out[key] or 0
      if rate > 0 then
        local losses = {}
        for _, term in ipairs(entry.why) do
          local copy = {}
          for f, v in pairs(term) do copy[f] = v end
          copy.block = block.id
          copy.id = tostring(block.id) .. "|" .. term.id
          losses[#losses + 1] = copy
        end
        -- (a block's item made only of itself has no terms that say so)
        local known = 0
        for _, term in ipairs(entry.why) do known = known + term.points end
        if entry.lost - known > freshness.EPS then
          losses[#losses + 1] = { id = tostring(block.id) .. "|stuck|" .. key, kind = "stuck", item = key, block = block.id, points = entry.lost - known }
        end
        table.insert(pool(key).sources, { rate = rate, weights = entry.outside, losses = losses })
      end
    end
  end
  for _, other in ipairs(others or {}) do
    if other.rate > 0 then
      local losses = {}
      if (other.lost or 0) > 0 then losses[1] = { id = "arrives|" .. tostring(other.id or "") .. "|" .. other.key, kind = "arrives", item = other.key, block = other.id, points = other.lost } end
      table.insert(pool(other.key).sources, { rate = other.rate, losses = losses })
    end
  end
  return freshness.solve(pools)
end

--- What an item has lost where a block uses it or sends it out, with the plan's freshness of
--- what the block takes in.
--- @param entry table the block's answer for the item (freshness.block)
--- @param plan_fresh table? freshness.plan's answer (nil: everything arrives fresh)
function freshness.lost_in(entry, plan_fresh)
  local lost = entry.lost
  for _, key in ipairs(sorted_keys(entry.outside)) do
    local at = plan_fresh and plan_fresh[key]
    if at then lost = lost + entry.outside[key] * at.lost end
  end
  return lost
end

return freshness
