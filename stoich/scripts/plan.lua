-- Factory balance, plan balance, shortage and belt chokes (pure but for prototype reads).

local solver = require("scripts.solver")
local belts = require("scripts.belts")
local model = require("scripts.model")
local fp_util = require("scripts.util")
local conditions = require("scripts.conditions")
local plan_lp = require("scripts.plan_lp")
local spoilage = require("scripts.spoilage")
local freshness = require("scripts.freshness")
local scanner = require("scripts.scanner")

local plan = {}

plan.TOLERANCE = 0.05 -- shortage within ±this is "ok"

local function flow_items(flow)
  local set = {}
  for k in pairs(flow) do set[k] = true end
  return set
end
plan.flow_items = flow_items

--- A sink, void or import: a list of items instead of recipe lines.
function plan.is_list(f)
  return model.LIST_KINDS[f.kind] == true
end

--- A void or import: its items' rates come from the plan balance.
function plan.is_boundary(f)
  return model.BOUNDARY_KINDS[f.kind] == true
end

--- Rows of a void or import that name an item.
local function list_rows(f)
  local n = 0
  for _, row in ipairs(f.sink_items or {}) do
    if row.key then n = n + 1 end
  end
  return n
end

--- Plan unit of one item of a void or import: "<factory id>:<item key>".
function plan.unit_id(id, key)
  return id .. ":" .. key
end

--- The factory id (and the item, for a void or import unit) behind a plan unit id.
--- @return integer? id, string? item
function plan.unit_owner(uid)
  if type(uid) == "number" then return uid, nil end
  local id, key = tostring(uid):match("^(%d+):(.+)$")
  return tonumber(id), key
end

--- Custom keys marked as fluid on any line of a factory (or row of a sink, void or import).
function plan.fluid_keys(factory)
  local set = {}
  for _, line in ipairs(factory.lines) do
    for k in pairs(line.fluid_keys or {}) do set[k] = true end
  end
  for _, row in ipairs(plan.is_list(factory) and factory.sink_items or {}) do
    if row.key and row.fluid then set[row.key] = true end
  end
  return set
end

--- Lines of a factory that take part in its balance.
function plan.solvable_lines(factory)
  local out = {}
  for _, line in ipairs(factory.lines) do
    if not line.idle and not line.invalid and next(line.flow) then out[#out + 1] = line end
  end
  return out
end

--- Consumption of a sink as a flow map (per second, negative): its items and rates.
--- @param labs table? { [key] = { factor } }: the packs a row typed as research takes for one
---   of research (1 ÷ their freshness at the labs; plan.solve works it out)
function plan.sink_flow(sink, labs)
  local flow = {}
  for _, row in ipairs(sink.sink_items or {}) do
    if row.key and row.rate and row.rate ~= 0 then
      local factor = labs and labs[row.key] and labs[row.key].factor or 1
      flow[row.key] = (flow[row.key] or 0) - math.abs(row.rate) * factor
    end
  end
  return flow
end

--- Is a sink's row typed as research? Labs use a pack that spoils by its freshness, so the
--- row's rate is the research and the packs it takes follow from their freshness there.
--- A row says no with `lab = false` (packs that leave for somewhere else).
function plan.lab_row(row)
  return row.key ~= nil and row.lab ~= false and spoilage.lab_pack(row.key)
end

--- A sink's row of an item, the first.
function plan.sink_row(sink, key)
  for _, row in ipairs(sink.sink_items or {}) do
    if row.key == key then return row end
  end
  return nil
end

--- How much of a sink's rates the plan delivers, 0 to 1 (as typed when not set).
function plan.sink_scale(sink)
  return sink.scale or 1
end

--- Spoil times of the keys of some flows that spoil, in seconds; nil when none does.
function plan.spoil_times(flows)
  local spoil
  for _, flow in ipairs(flows) do
    for key in pairs(flow) do
      if not (spoil and spoil[key]) then
        local seconds = spoilage.seconds(key)
        if seconds then
          spoil = spoil or {}
          spoil[key] = seconds
        end
      end
    end
  end
  return spoil
end

--- The freshness of what spoils in a factory at its balanced counts: of each such item where
--- the factory uses it or sends it out (freshness.block), from its lines' recipes and what it
--- holds for how long (`factory.holds`, seconds per item). nil: nothing in it spoils.
function plan.block_freshness(factory, result)
  local lines = plan.solvable_lines(factory)
  local flows = {}
  for i, line in ipairs(lines) do flows[i] = line.flow end
  local spoil = plan.spoil_times(flows)
  if not spoil then return nil end
  local inflow = {}
  for key, v in pairs(result.net) do
    if v < 0 then inflow[key] = -v end
  end
  return freshness.block(plan.fresh_lines(lines, result.counts), inflow, factory.holds, spoil), spoil
end

--- Lines as freshness.block takes them: their rates at some counts, and what their recipes
--- say of the freshness of what they make (scanner.line_fresh).
--- @param counts table { [line id] = count }
function plan.fresh_lines(lines, counts)
  local blocks = {}
  for _, line in ipairs(lines) do
    local count = counts[line.id]
    if count and count > 1e-12 then
      local info = scanner.line_fresh(line)
      local rate, counted, made = {}, info.counted and {} or nil, {}
      -- the tiers of an ingredient share its weight, by what the line takes of each
      local taken = {}
      for key, v in pairs(line.flow) do
        rate[key] = v * count
        if v < 0 then
          local base = fp_util.base_key(key)
          taken[base] = (taken[base] or 0) - v
        end
      end
      for key, v in pairs(line.flow) do
        local base = fp_util.base_key(key)
        if v < 0 and counted and info.counted[base] then counted[key] = info.counted[base] * -v / taken[base] end
        if v > 0 then made[key] = info.made[base] end
      end
      blocks[#blocks + 1] = { id = line.id, rate = rate, counted = counted, time = info.time, made = made }
    end
  end
  return blocks
end

--- Items a factory can't use: held longer than they keep. Where it happens only: not what
--- is made of such an item, nor what arrives spoiled already (its maker says that).
--- @param fresh table plan.block_freshness's answer
--- @param plan_fresh table? the plan's freshness of what it takes in (nil: fresh)
--- @return table[] { item, lost (1 or more), seconds over }, by item key
function plan.spoiled_in(fresh, spoil, plan_fresh)
  local lost = {}
  for key, entry in pairs(fresh) do
    local at = freshness.lost_in(entry, plan_fresh)
    if at >= 1 - 1e-9 then lost[key] = at end
  end
  local function made_of(key, other)
    for _, k in ipairs(fresh[key].of or {}) do
      if k == other then return true end
    end
    return false
  end
  local out = {}
  for _, key in ipairs(fp_util.sorted_keys(lost)) do
    local entry, follows = fresh[key], false
    for _, other in ipairs(entry.of or {}) do
      -- (two items made of each other both say so)
      if lost[other] and not made_of(other, key) then follows = true end
    end
    for input, w in pairs(entry.outside) do
      if w > 1e-9 and plan_fresh and plan_fresh[input] and plan_fresh[input].lost >= 1 - 1e-9 then follows = true end
    end
    if not follows then out[#out + 1] = { item = key, lost = lost[key], seconds = (lost[key] - 1) * (spoil[key] or spoilage.seconds(key) or 0) } end
  end
  return out
end

--- Balance one factory (or sink) and store the result on it.
function plan.balance_factory(factory)
  local result
  if plan.is_boundary(factory) then
    -- nothing to solve: its rates come from the plan; it only needs an item
    local any = list_rows(factory) > 0
    result = solver.balance({}, {}, {}, {})
    result.status = any and "EXACT" or "NEEDS_SPLIT"
    result.problems = any and {} or { { type = "empty_list" } }
  elseif factory.kind == "sink" then
    local flow = plan.sink_flow(factory)
    local status = next(flow) and "EXACT" or "NEEDS_SPLIT"
    local problems = {}
    if status ~= "EXACT" then problems[1] = { type = "empty_sink" } end
    local lines = { { id = 1, flow = flow } }
    result = solver.balance(lines, { [1] = 1 }, {}, flow_items(flow))
    result.status = status
    result.problems = problems
  else
    local lines = plan.solvable_lines(factory)
    local anchors = {}
    for _, line in ipairs(lines) do
      if factory.anchors[line.id] ~= nil then anchors[line.id] = factory.anchors[line.id] end
    end
    result = solver.balance(lines, anchors, factory.splits, factory.external, { require_anchor = true })
    if result.status == "EXACT" then
      -- what spoils: how fresh it is where the factory uses it, as far as it is the factory's doing
      local fresh, spoil = plan.block_freshness(factory, result)
      result.fresh = fresh
      for _, s in ipairs(fresh and plan.spoiled_in(fresh, spoil) or {}) do
        result.problems[#result.problems + 1] = { type = "spoils", item = s.item, seconds = s.seconds }
      end
    end
  end
  -- Invalid follows the current lines: deleting or overriding the broken ones repairs the factory.
  factory.invalid = model.collect_invalid(factory)
  if factory.invalid then
    result.status = "INVALID"
    table.insert(result.problems, 1, { type = "invalid", missing = factory.invalid })
  end
  factory.result = result
  return result
end

--- Can this factory take part in the plan balance?
function plan.usable(f)
  if f.invalid then return false end
  if not f.result or f.result.status ~= "EXACT" then return false end
  if f.kind == "sink" then return next(plan.sink_flow(f)) ~= nil end
  if plan.is_boundary(f) then return list_rows(f) > 0 end
  return next(f.result.net) ~= nil
end

--- What a void's item turns into there: its spoil result (what is left over of an item that
--- spoils, spoils), unless its row says it is burnt. nil: nothing is left of it.
function plan.void_result(f, item)
  if f.kind ~= "void" or conditions.row_burnt(f, item) then return nil end
  return spoilage.result(item)
end

--- The plan as the solver sees it: one unit per usable factory or sink (flow per copy),
--- one per item of a void or import (one item per second each), and the factories it
--- leaves out (invalid, not balanced, nothing in or out). A void's unit of an item that
--- spoils also makes its spoil result, one for one.
--- @param override table? { [id] = factory } used instead of the saved ones (what-if balances)
--- @param labs table? { [sink id] = { [key] = { factor } } }: the packs of rows typed as research
--- @return table[] units { id, flow, count, factory, item? (void/import), spoils? (the result
---   key of a void's item left to spoil), sink? }, number[] excluded
function plan.units(key, override, labs)
  local p = model.plan(key)
  local units, excluded = {}, {}
  -- what the factories and sinks make and use: a void or import row with a quality
  -- condition stands for those of its tiers
  local present = {}
  for _, id in ipairs(model.factory_ids(key)) do
    local f = override and override[id] or p.factories[id]
    if plan.usable(f) and not plan.is_boundary(f) then
      for k in pairs(f.kind == "sink" and plan.sink_flow(f) or f.result.net) do present[k] = true end
    end
  end
  -- ... and what the voids' items spoil into (a row "spoilage, any quality" takes those too)
  for _ = 1, 3 do
    local more = false
    for _, id in ipairs(model.factory_ids(key)) do
      local f = override and override[id] or p.factories[id]
      if f.kind == "void" and plan.usable(f) then
        for _, item in ipairs(conditions.boundary_items(f, present)) do
          local result = plan.void_result(f, item)
          if result and not present[result] then
            present[result] = true
            more = true
          end
        end
      end
    end
    if not more then break end
  end
  for _, id in ipairs(model.factory_ids(key)) do
    local f = override and override[id] or p.factories[id]
    if not plan.usable(f) then
      excluded[#excluded + 1] = id
    elseif plan.is_boundary(f) then
      local sign = f.kind == "import" and 1 or -1
      for _, item in ipairs(conditions.boundary_items(f, present)) do
        local flow = { [item] = sign }
        local result = plan.void_result(f, item)
        if result then flow[result] = 1 end
        units[#units + 1] = { id = plan.unit_id(id, item), flow = flow, count = 0, factory = id, item = item, spoils = result,
          condition = conditions.row_condition(f, item) }
      end
    else
      local sink = f.kind == "sink"
      units[#units + 1] = { id = id, flow = sink and plan.sink_flow(f, labs and labs[id]) or f.result.net, count = f.copies or 1, factory = id, sink = sink or nil }
    end
  end
  return units, excluded
end

--- Shares of a split that matches usage: each factory's built capacity of the item
--- (copies × output per copy), so all of them run at the same share of what is built.
--- Every unit that makes the item takes part, a new one too; when none is built, each
--- counts as one copy.
function plan.usage_shares(item, units)
  local ids, flows, counts, built = {}, {}, {}, false
  for _, unit in ipairs(units) do
    -- an import has nothing built: it covers what the factories don't
    if not unit.item and (unit.flow[item] or 0) > 0 then
      ids[#ids + 1] = unit.id
      flows[unit.id] = unit.flow
      counts[unit.id] = unit.count or 0
      if counts[unit.id] > 0 then built = true end
    end
  end
  if not built then
    for _, id in ipairs(ids) do counts[id] = 1 end
  end
  return solver.shares_from_counts(item, ids, flows, counts)
end

--- Does an import of the plan bring this item in? Its split can't match usage (an import
--- has nothing built).
function plan.imported(item, units)
  for _, unit in ipairs(units) do
    -- (a void that leaves a spoil result makes that item too: not an import)
    if unit.item == item and (unit.flow[item] or 0) > 0 then return true end
  end
  return false
end

--- Re-run the balance of a plan and cache it in the plan. Sinks are the anchors, at
--- their scale; the plan is closed but for its voids and imports. A void or import
--- takes only what the plan can't do without: where the balance leaves its rate free, the
--- linear program settles it (the least voided and imported, every factory forwards).
function plan.rebalance(key)
  local r = plan.solve(key)
  model.plan(key).result = r
  return r
end

-- The balance is run again while the freshness it gives moves what the labs take: at most
-- this many times (who makes how much of an item can follow from the rates).
plan.FRESH_ROUNDS = 3
-- What is said of an item's freshness: its largest losses, this many.
plan.FRESH_WHY = 8

--- The freshness of what spoils in a balanced plan: of each item as its makers send it out
--- (freshness.plan, from the factories' own and the rates), what that makes of the rows typed
--- as research, and what can't be used at all.
--- @return table? fresh { [key] = { lost, why } }, table labs { [sink id] = { [key] = { lost, factor } } },
---   table[] problems. nil: nothing in the plan spoils
local function plan_freshness(p, factory, units, r)
  local blocks, others, flows, any = {}, {}, {}, false
  for _, unit in ipairs(units) do
    local f = factory(unit.factory)
    local count = r.counts[unit.id] or 0
    flows[#flows + 1] = unit.flow
    if unit.item then
      if count > 0 then
        local row = f.kind == "import" and conditions.row_of(f, unit.item)
        -- (an import: as fresh as its row says it arrives; what spoiled into an item: fresh)
        others[#others + 1] = { key = f.kind == "import" and unit.item or unit.spoils, rate = count, id = unit.factory,
          lost = row and row.fresh and math.max(0, 1 - row.fresh / 100) or nil }
      end
    elseif not unit.sink and f.result.fresh and count > 0 then
      local out = {}
      for k, v in pairs(unit.flow) do
        if v > 0 then out[k] = v * count end
      end
      blocks[#blocks + 1] = { id = unit.factory, out = out, fresh = f.result.fresh }
      any = true
    end
  end
  local spoil = plan.spoil_times(flows)
  if not (any or spoil) then return nil end
  spoil = spoil or {}
  for i = #others, 1, -1 do
    if not (others[i].key and spoil[others[i].key]) then table.remove(others, i) end
  end
  local fresh = freshness.plan(blocks, others)
  local problems, labs = {}, {}
  -- an item a factory holds longer than it keeps, as it arrives
  for _, block in ipairs(blocks) do
    for _, s in ipairs(plan.spoiled_in(block.fresh, spoil, fresh)) do
      problems[#problems + 1] = { type = "spoils", id = block.id, item = s.item, seconds = s.seconds }
    end
  end
  -- what leaves: the way takes its time too; labs then use packs by what is left
  for _, unit in ipairs(units) do
    local f = unit.sink and factory(unit.factory)
    for _, key in ipairs(f and fp_util.sorted_keys(unit.flow) or {}) do
      local row = plan.sink_row(f, key)
      if spoil[key] and row then
        local made = fresh[key] and fresh[key].lost or 0
        local lost = made + (row.transit or 0) / spoil[key]
        if lost >= 1 - 1e-9 then
          -- (spoiled before it left: its maker says so)
          if made < 1 - 1e-9 then problems[#problems + 1] = { type = "spoils", id = unit.factory, item = key, seconds = (lost - 1) * spoil[key] } end
        elseif plan.lab_row(row) then
          labs[unit.factory] = labs[unit.factory] or {}
          labs[unit.factory][key] = { lost = lost, factor = 1 / (1 - lost) }
        end
      end
    end
  end
  for _, entry in pairs(fresh) do
    for i = #entry.why, plan.FRESH_WHY + 1, -1 do entry.why[i] = nil end
    entry.outside, entry.of = nil, nil
  end
  return fresh, labs, problems
end

local function same_labs(a, b)
  for _, pair in ipairs({ { a, b }, { b, a } }) do
    for id, rows in pairs(pair[1] or {}) do
      for key, lab in pairs(rows) do
        local other = pair[2] and pair[2][id] and pair[2][id][key]
        if math.abs(lab.factor - (other and other.factor or 1)) > 1e-9 then return false end
      end
    end
  end
  return true
end

local solve_once

--- The plan balance (see plan.rebalance), not stored.
--- @param override table? { [id] = factory } in place of the saved ones; the plan's splits
---   are then left as they are (a copy takes the usage shares)
--- @param opts table? { diagnose = "full" | "none" }: when the plan can't balance, what to
---   search for what would close it. By default a small budget (AUTO_WORK): a plan that
---   needs more is marked complicated (Find a fix runs the full search).
--- @return table the balance; with items that spoil also `fresh` ({ [key] = { lost, why } }:
---   each as its makers send it out) and `labs` ({ [sink id] = { [key] = { lost, factor } } }:
---   the packs its rows typed as research take)
function plan.solve(key, override, opts)
  local p = model.plan(key)
  local function factory(id) return override and override[id] or p.factories[id] end
  local labs, r
  for round = 1, plan.FRESH_ROUNDS do
    local units
    r, units = solve_once(key, override, opts, labs)
    r.labs = labs
    if r.status ~= "EXACT" then break end
    local fresh, now, problems = plan_freshness(p, factory, units, r)
    if not fresh then break end
    r.fresh, r.rounds = fresh, round
    for _, problem in ipairs(problems) do r.problems[#r.problems + 1] = problem end
    -- the packs the labs take follow from the freshness, the rates from the packs: again,
    -- until they agree
    if same_labs(labs, now) then break end
    labs = now
  end
  return r
end

solve_once = function(key, override, opts, labs)
  local p = model.plan(key)
  local function factory(id) return override and override[id] or p.factories[id] end
  local lines, excluded = plan.units(key, override, labs)
  local splits = override and fp_util.deep_copy(p.splits) or p.splits
  for _, split in ipairs(splits) do
    if split.match_usage and not plan.imported(split.item, lines) then split.shares = plan.usage_shares(split.item, lines) end
  end
  local anchors, boundary = {}, {}
  for _, line in ipairs(lines) do
    local f = factory(line.factory)
    if f.kind == "sink" then anchors[line.id] = plan.sink_scale(f) end
    if line.item then boundary[#boundary + 1] = line.id end
  end
  -- solves are counted (a plan with many quality tiers needs more of them)
  local solves = 0
  local function balance()
    solves = solves + 1
    return solver.balance(lines, anchors, splits, {}, {})
  end
  local r = balance()
  -- free void or import rates: the linear program settles them (the least voided and
  -- imported with every factory forwards); then the equations again, and what stays free is
  -- a choice between factories, the player's (a split)
  local any_free = false
  for _, uid in ipairs(boundary) do
    if r.undetermined[uid] then any_free = true end
  end
  local how = opts and opts.diagnose
  local budget = plan_lp.new_budget(how == "full" and plan_lp.FULL_WORK or plan_lp.AUTO_WORK)
  if any_free and r.status ~= "CONFLICT" then
    local rates, out = plan_lp.settle_boundaries(lines, anchors, splits, budget)
    if rates then
      for _, uid in ipairs(boundary) do anchors[uid] = rates[uid] or 0 end
      local settled = balance()
      -- (the equations rejecting the program's rates would be rounding: the plan as it was)
      if settled.status ~= "CONFLICT" then r = settled else for _, uid in ipairs(boundary) do anchors[uid] = nil end end
    elseif out then
      -- out of budget: not worked out, Find a fix does it (out of pivots, or of Find a fix's
      -- own budget: nothing will). Its free rates are a question of budget, not a choice to
      -- ask the player for
      r.status = "UNSETTLED"
      for i = #r.problems, 1, -1 do
        local kind = r.problems[i].type
        if kind == "split" or kind == "anchor" or kind == "negative" then table.remove(r.problems, i) end
      end
      if budget.pivots or how == "full" then r.too_complicated = true elseif how ~= "none" then r.complicated = true end
    else
      -- no rates keep every factory forwards: the plan can't balance, and the diagnosis says
      -- what would close it (a split asked for here would only pin a ratio of factories that
      -- can't run)
      r.status = "CONFLICT"
      for i = #r.problems, 1, -1 do
        local kind = r.problems[i].type
        -- (prompts about a free choice or a count below 0 mean nothing here)
        if kind == "split" or kind == "anchor" or kind == "negative" then table.remove(r.problems, i) end
      end
    end
  end
  -- a void or import the equations put below 0: the plan is short of the item, or has too
  -- much of it
  for _, problem in ipairs(r.problems) do
    if problem.type == "negative" then
      local rest = {}
      for _, uid in ipairs(problem.lines) do
        local id, item = plan.unit_owner(uid)
        local f = item and factory(id)
        if f then
          r.problems[#r.problems + 1] = { type = f.kind == "void" and "void_short" or "import_surplus", item = item, id = id }
        else
          rest[#rest + 1] = uid
        end
      end
      problem.lines = rest
    end
  end
  for i = #r.problems, 1, -1 do
    if r.problems[i].type == "negative" and #r.problems[i].lines == 0 then table.remove(r.problems, i) end
  end
  -- can't balance: say which items would close it, and how much of each is left or missing
  if r.status == "CONFLICT" and how ~= "none" then
    local fixes, closed, solves, exhausted, counts, in_way = plan_lp.diagnose(lines, anchors, splits, budget)
    if in_way and #in_way > 0 then r.splits_in_way = in_way end
    r.diagnose_solves = solves
    if exhausted and (budget.pivots or how == "full") then
      r.too_complicated = true -- the simplex gave up, or Find a fix ran out: no search will do better
    elseif exhausted then
      r.complicated = true -- the full search waits for Find a fix
    else
      r.fixes, r.fixes_close = fixes, closed
    end
    -- the equations' counts mean nothing here (some below 0): the copies the fixes would
    -- need, or unknown
    for _, line in ipairs(lines) do
      if anchors[line.id] == nil or not line.sink then
        if counts and counts[line.id] then
          r.counts[line.id] = counts[line.id]
          r.undetermined[line.id] = nil
        else
          r.undetermined[line.id] = true
        end
      end
    end
    r.with_fixes = counts ~= nil or nil
  end
  r.solves = solves
  r.lp_work = budget.spent -- linear-program work of this balance (pivots x rows x columns)
  r.excluded = excluded
  r.binding = plan.binding(lines, r)
  r.shortage = {}
  local order = {}
  for _, line in ipairs(lines) do
    local f = factory(line.factory)
    if not plan.is_list(f) then
      local needed = r.counts[line.id]
      if r.undetermined[line.id] then needed = nil end
      r.shortage[line.id] = needed and (needed - f.copies) or nil
      order[#order + 1] = line.id
    end
  end
  table.sort(order, function(a, b)
    local sa, sb = r.shortage[a], r.shortage[b]
    if sa == nil and sb ~= nil then return true end
    if sb == nil and sa ~= nil then return false end
    if sa and sb and sa ~= sb then return sa > sb end
    local na, nb = factory(a).name, factory(b).name
    if na ~= nb then return na < nb end
    return a < b
  end)
  r.order = order
  return r, lines
end

--- Find a fix: balance the plan again with the search for what would close it, and keep it
--- as the plan's result (until the next change balances it again).
function plan.find_fix(key)
  local r = plan.solve(key, nil, { diagnose = "full" })
  model.plan(key).result = r
  return r
end

--- What each factory with several outputs runs for: the outputs none of whose surplus goes to
--- a void (scrap recycling runs for electronic circuits; its holmium ore is left over). Only
--- for factories that have some output voided, with the plan determined there.
--- @return table<integer, string[]> { [factory id] = keys, by key order }
function plan.binding(lines, r)
  local voided = {}
  local scales = solver.item_scales(lines, r.counts)
  for _, line in ipairs(lines) do
    if line.item and not r.undetermined[line.id] then
      local rate = r.counts[line.id] or 0
      -- (a void of a legendary byproduct at 1e-7/s is a void too)
      for k, f in pairs(line.flow) do
        if f < 0 and rate > solver.negative_tol(line, scales) then voided[k] = true end
      end
    end
  end
  local out = {}
  for _, line in ipairs(lines) do
    if not line.item and not line.sink and not r.undetermined[line.id] and (r.counts[line.id] or 0) > solver.NEGATIVE_TOL then
      local outputs, any_voided = {}, false
      for k, f in pairs(line.flow) do
        if f > 0 then
          if voided[k] then any_voided = true else outputs[#outputs + 1] = k end
        end
      end
      if any_voided and #outputs > 0 then
        table.sort(outputs, fp_util.key_less)
        out[line.id] = outputs
      end
    end
  end
  return out
end

--- Rebalance every plan (after a mod update).
function plan.rebalance_all()
  for _, key in ipairs(model.plan_keys()) do plan.rebalance(key) end
end

-- Quality -------------------------------------------------------------------------------------

--- Does a plan show quality (its pickers, badges, filters)? When some factory has it, or a
--- player turned it on before any capture.
function plan.has_quality(key)
  local p = model.plan(key)
  if p.quality then return true end
  for _, f in pairs(p.factories) do
    if conditions.factory_has_quality(f) then return true end
  end
  return false
end

--- Item keys the plan's factories and sinks make or use.
function plan.present_keys(key)
  local present = {}
  for _, unit in ipairs((plan.units(key))) do
    if not unit.item then
      for k in pairs(unit.flow) do present[k] = true end
    end
  end
  return present
end

--- Rate of each item of a void or import in its plan's balance (per second, never
--- negative unless the plan is short of it).
function plan.boundary_rates(f, r)
  local rates = {}
  for _, item in ipairs(conditions.boundary_items(f)) do rates[item] = 0 end
  -- the items a quality condition stands for are the plan's units of this void or import
  local prefix = tostring(f.id) .. ":"
  for uid, c in pairs(r and r.counts or {}) do
    if type(uid) == "string" and uid:sub(1, #prefix) == prefix then rates[uid:sub(#prefix + 1)] = c end
  end
  return rates
end

--- What a void's items leave when they spoil there, by result key (per second).
function plan.boundary_results(f, r)
  local out = {}
  if f.kind ~= "void" then return out end
  for item, rate in pairs(plan.boundary_rates(f, r)) do
    local result = plan.void_result(f, item)
    if result and rate > 0 then out[result] = (out[result] or 0) + rate end
  end
  return out
end

--- "short" when more copies are needed, "ok" when demand is covered (overbuilt counts as ok).
function plan.shortage_class(shortage)
  if shortage == nil then return nil end
  if shortage > plan.TOLERANCE then return "short" end
  return "ok"
end

--- Belt check of one copy: external item flows above the allowed tier. The qualities of
--- an item share its belt: their flows (each way) are checked together.
--- @return table[] { item (a key, or the base key of several tiers), rate, check } for chokes
function plan.chokes(factory, tiers, max_index, one_lane)
  local out = {}
  local net = factory.result and factory.result.net or {}
  local fluid_keys = plan.fluid_keys(factory)
  local groups, order = {}, {}
  for _, key in ipairs(fp_util.sorted_keys(net, fp_util.key_less)) do
    if not belts.is_fluid(key, fluid_keys) then
      local id = fp_util.base_key(key) .. (net[key] > 0 and ">" or "<")
      local g = groups[id]
      if not g then
        g = { item = key, rate = 0, n = 0 }
        groups[id] = g
        order[#order + 1] = g
      end
      g.rate = g.rate + net[key]
      g.n = g.n + 1
      if g.n > 1 then g.item = fp_util.base_key(key) end
    end
  end
  for _, g in ipairs(order) do
    local check = belts.tier_for(g.rate, tiers, max_index, one_lane)
    if check and check.exceeds then out[#out + 1] = { item = g.item, rate = g.rate, check = check } end
  end
  return out
end

return plan
