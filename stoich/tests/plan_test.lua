local t = require("tests.t")
local fake = require("tests.fake_game")
local model = require("scripts.model")
local plan = require("scripts.plan")
local conditions = require("scripts.conditions")
local plan_lp = require("scripts.plan_lp")
local research = require("scripts.research")
local draft = require("scripts.draft")
local scanner = require("scripts.scanner")
local fp_util = require("scripts.util")

local function find_problem(result, kind)
  for _, p in ipairs(result.problems) do
    if p.type == kind then return p end
  end
end

-- A captured gear + circuit build: 5 gear assemblers where 4.3 would do.
local function gear_scan()
  return {
    lines = scanner.group({
      { kind = "recipe", recipe = "copper-cable", machine = "assembling-machine-2", flow = { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 } },
      { kind = "recipe", recipe = "copper-cable", machine = "assembling-machine-2", flow = { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 } },
      { kind = "recipe", recipe = "copper-cable", machine = "assembling-machine-2", flow = { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 } },
      { kind = "recipe", recipe = "electronic-circuit", machine = "assembling-machine-2", flow = { ["item/iron-plate"] = -1, ["item/copper-cable"] = -3, ["item/electronic-circuit"] = 1 } },
      { kind = "recipe", recipe = "electronic-circuit", machine = "assembling-machine-2", flow = { ["item/iron-plate"] = -1, ["item/copper-cable"] = -3, ["item/electronic-circuit"] = 1 } },
      { kind = "recipe", machine = "assembling-machine-2", idle = true },
    }),
  }
end

t.test("draft: capture defaults name, icon, anchor and externals", function()
  fake.reset()
  local f = draft.from_scan(gear_scan(), { surface_index = 1, areas = { { left_top = { x = 0, y = 0 }, right_bottom = { x = 10, y = 10 } } } })
  t.eq(f.name, "Electronic circuit")
  t.eq(f.icon.name, "electronic-circuit")
  t.truthy(f.external["item/iron-plate"])
  t.truthy(f.external["item/copper-plate"])
  t.truthy(f.external["item/electronic-circuit"])
  t.eq(f.external["item/copper-cable"], nil)
  -- anchored at the scanned 2 circuit assemblers
  local circuit_line
  for _, l in ipairs(f.lines) do if l.recipe == "electronic-circuit" then circuit_line = l end end
  t.eq(f.anchors[circuit_line.id], 2)
  local r = f.result
  t.eq(r.status, "EXACT")
  -- 3 cable assemblers are scanned, 3 needed (2 circuits × 3 cable / 2 per cable assembler)
  for _, l in ipairs(f.lines) do
    if l.recipe == "copper-cable" then t.near(r.counts[l.id], 3) end
  end
  t.near(r.net["item/electronic-circuit"], 2)
  t.near(r.net["item/iron-plate"], -2)
  t.near(r.net["item/copper-plate"], -3)
end)

-- Oil build: 6 refineries + 2 liquefaction, crackers and plastic.
local function oil_scan(n_ref, n_liq)
  local entries = {}
  for _ = 1, n_ref do
    entries[#entries + 1] = { kind = "recipe", recipe = "advanced-oil-processing", machine = "oil-refinery",
      flow = { ["fluid/crude-oil"] = -20, ["fluid/water"] = -10, ["fluid/heavy-oil"] = 5, ["fluid/light-oil"] = 9, ["fluid/petroleum-gas"] = 11 } }
  end
  for _ = 1, n_liq do
    entries[#entries + 1] = { kind = "recipe", recipe = "coal-liquefaction", machine = "oil-refinery",
      flow = { ["item/coal"] = -2, ["fluid/steam"] = -10, ["fluid/heavy-oil"] = 13, ["fluid/light-oil"] = 4, ["fluid/petroleum-gas"] = 2 } }
  end
  for _ = 1, 3 do
    entries[#entries + 1] = { kind = "recipe", recipe = "heavy-oil-cracking", machine = "chemical-plant", flow = { ["fluid/heavy-oil"] = -20, ["fluid/water"] = -15, ["fluid/light-oil"] = 15 } }
  end
  for _ = 1, 7 do
    entries[#entries + 1] = { kind = "recipe", recipe = "light-oil-cracking", machine = "chemical-plant", flow = { ["fluid/light-oil"] = -15, ["fluid/water"] = -15, ["fluid/petroleum-gas"] = 10 } }
  end
  for _ = 1, 8 do
    entries[#entries + 1] = { kind = "recipe", recipe = "plastic-bar", machine = "chemical-plant", flow = { ["fluid/petroleum-gas"] = -20, ["item/coal"] = -1, ["item/plastic-bar"] = 2 } }
  end
  return { lines = scanner.group(entries) }
end

t.test("draft: captured oil setup is EXACT at once with a pre-filled split", function()
  fake.reset()
  local f = draft.from_scan(oil_scan(6, 2))
  t.eq(f.icon.name, "plastic-bar")
  t.eq(f.result.status, "EXACT")
  t.eq(#f.splits, 1)
  local split = f.splits[1]
  local ref, liq
  for _, l in ipairs(f.lines) do
    if l.recipe == "advanced-oil-processing" then ref = l end
    if l.recipe == "coal-liquefaction" then liq = l end
  end
  t.near(split.shares[ref.id] + split.shares[liq.id], 100)
  -- shares follow the scanned build: 6 x 5 vs 2 x 13 heavy oil
  t.near(split.shares[ref.id], 100 * 30 / 56)
  t.near(f.result.counts[ref.id] / f.result.counts[liq.id], 3, 1e-9)
end)

t.test("draft: moving a split share changes solved counts and keeps 100%", function()
  fake.reset()
  local f = draft.from_scan(oil_scan(6, 2))
  local ref, liq
  for _, l in ipairs(f.lines) do
    if l.recipe == "advanced-oil-processing" then ref = l end
    if l.recipe == "coal-liquefaction" then liq = l end
  end
  local ids = draft.split_lines(f.lines, f.splits[1])
  t.eq(#ids, 2)
  local first, last = ids[1], ids[2]
  draft.set_share(f, 1, first, 70)
  t.near(f.splits[1].shares[first], 70)
  t.near(f.splits[1].shares[last], 30)
  draft.set_share(f, 1, first, 140)
  t.near(f.splits[1].shares[first], 100)
  t.near(f.splits[1].shares[last], 0)
  draft.set_share(f, 1, first, 50)
  local r = plan.balance_factory(f)
  t.eq(r.status, "EXACT")
  t.near(r.counts[ref.id] * 5, r.counts[liq.id] * 13, 1e-9)
end)

t.test("draft: switching the split item keeps the ratio", function()
  fake.reset()
  local f = draft.from_scan(oil_scan(6, 2))
  local before = f.result.counts
  local cands = draft.split_candidates(f.lines, f.splits[1])
  t.eq(#cands, 3)
  draft.switch_split_item(f, 1, "fluid/petroleum-gas", nil, before)
  local r = plan.balance_factory(f)
  t.eq(r.status, "EXACT")
  for id, c in pairs(before) do t.near(r.counts[id], c, 1e-9) end
end)

t.test("draft: byproduct conflict fixed by marking it external", function()
  fake.reset()
  local f = draft.from_scan(gear_scan())
  local cable
  for _, l in ipairs(f.lines) do if l.recipe == "copper-cable" then cable = l end end
  cable.flow["fluid/steam"] = 1 -- a byproduct nothing consumes
  local r = plan.balance_factory(f)
  t.eq(r.status, "CONFLICT")
  local p = find_problem(r, "conflict")
  t.eq(p.items[1], "fluid/steam")
  draft.set_external(f, "fluid/steam", true)
  t.eq(plan.balance_factory(f).status, "EXACT")
end)

t.test("draft: rescan updates counts, keeps overrides, follows anchors", function()
  fake.reset()
  local f = draft.from_scan(gear_scan())
  local circuit, cable
  for _, l in ipairs(f.lines) do
    if l.recipe == "electronic-circuit" then circuit = l end
    if l.recipe == "copper-cable" then cable = l end
  end
  cable.overridden = true
  cable.flow = { ["item/copper-plate"] = -2, ["item/copper-cable"] = 4 }
  local scan = gear_scan()
  -- one more circuit assembler appeared
  for _, l in ipairs(scan.lines) do if l.recipe == "electronic-circuit" then l.count = 3 end end
  local stats = draft.apply_rescan(f, scan)
  t.eq(circuit.count, 3)
  t.eq(f.anchors[circuit.id], 3)
  t.near(cable.flow["item/copper-cable"], 4) -- overridden line untouched
  t.eq(stats.added, 0)
end)

t.test("model: save, revision conflict, overwrite", function()
  fake.reset()
  game.tick = 100
  local f = draft.from_scan(gear_scan())
  local ok, saved = model.save_factory(f, {}, 1, false, "nauvis")
  t.truthy(ok)
  t.eq(saved.revision, 1)
  t.eq(saved.modified_by, 1)
  local id = saved.id

  local d1 = draft.open(1, model.get(id))
  local d2 = draft.open(2, model.get(id))
  d2.factory.name = "Player 2 name"
  game.tick = 200
  t.truthy(model.save_factory(d2.factory, d2.base, 2, false, "nauvis"))
  d1.factory.name = "Player 1 name"
  local ok1, conflict = model.save_factory(d1.factory, d1.base, 1, false, "nauvis")
  t.eq(ok1, false)
  t.eq(conflict.modified_by, 2)
  t.eq(conflict.modified_tick, 200)
  t.eq(model.get(id).name, "Player 2 name")
  t.truthy(model.save_factory(d1.factory, d1.base, 1, true, "nauvis"))
  t.eq(model.get(id).name, "Player 1 name")
  t.eq(model.get(id).revision, 3)
end)

t.test("model: copies changed live survive a draft save", function()
  fake.reset()
  local ok, saved = model.save_factory(draft.from_scan(gear_scan()), {}, 1, false, "nauvis")
  local d = draft.open(1, saved)
  model.set_copies(saved.id, 4, 2)
  d.factory.name = "renamed"
  t.truthy(model.save_factory(d.factory, d.base, 1, false, "nauvis"))
  t.eq(model.get(saved.id).copies, 4)
  t.truthy(ok)
end)

t.test("model: saving a factory deleted meanwhile is a conflict", function()
  fake.reset()
  local _, saved = model.save_factory(draft.from_scan(gear_scan()), {}, 1, false, "nauvis")
  local d = draft.open(1, saved)
  model.delete_factory(saved.id, 2)
  local ok, conflict = model.save_factory(d.factory, d.base, 1, false, "nauvis")
  t.eq(ok, false)
  t.truthy(conflict.deleted)
end)

t.test("model: log keeps the last 50 actions", function()
  fake.reset()
  for i = 1, 60 do model.log(1, "a" .. i, "f") end
  t.eq(#storage.log, 50)
  t.eq(storage.log[1].action, "a11")
end)

t.test("model: permissions", function()
  fake.reset({ edit = "admins" })
  local admin = fake.add_player(1, true)
  local other = fake.add_player(2, false)
  t.eq(model.can_edit(admin), true)
  t.eq(model.can_edit(other), false)
  settings.global["stoich-edit-permission"].value = "everyone"
  t.eq(model.can_edit(other), true)
end)

-- Plan -------------------------------------------------------------------------------------------

local function save(f)
  plan.balance_factory(f)
  local ok, saved = model.save_factory(f, {}, 1, false, "nauvis")
  assert(ok)
  return saved
end

local function custom_factory(name, net, copies)
  local f = model.new_factory("factory")
  local line = model.add_line(f, { kind = "custom", label = name, count = 1, flow = net })
  f.name = name
  f.anchors[line.id] = 1
  f.external = plan.flow_items(net)
  f.copies = copies or 1
  return save(f)
end

local function sink(name, rates_per_min)
  local f = draft.new_sink()
  f.name = name
  for _, key in ipairs(fp_util.sorted_keys(rates_per_min)) do
    f.sink_items[#f.sink_items + 1] = { key = key, rate = rates_per_min[key] / 60 }
  end
  draft.sink_icon(f)
  return save(f)
end

t.test("plan: science and boiler sinks drive the plan", function()
  fake.reset()
  local gears = custom_factory("gears", { ["item/iron-plate"] = -2, ["item/iron-gear-wheel"] = 1 }, 1)
  local sci = custom_factory("red science", { ["item/iron-gear-wheel"] = -1, ["item/copper-plate"] = -1, ["item/automation-science-pack"] = 1 }, 1)
  local plates = custom_factory("plates", { ["item/iron-plate"] = 5, ["item/copper-plate"] = 2.5, ["item/coal"] = -1 }, 1)
  local coal = custom_factory("coal", { ["item/coal"] = 2 }, 1)
  sink("science", { ["item/automation-science-pack"] = 600 }) -- 10/s
  sink("boilers", { ["item/coal"] = 30 }) -- 0.5/s
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[sci.id], 10)
  t.near(r.counts[gears.id], 10)
  t.near(r.counts[plates.id], 4) -- 20 iron/s for gears, 10 copper/s for science
  t.near(r.counts[coal.id], (4 + 0.5) / 2) -- plates burn 4 coal/s, boilers 0.5
end)

t.test("plan: the plan is closed: a surplus is a conflict until a sink takes it", function()
  fake.reset()
  local gears = custom_factory("gears", { ["item/iron-plate"] = -2, ["item/iron-gear-wheel"] = 1 }, 1)
  local sci = custom_factory("red science", { ["item/iron-gear-wheel"] = -1, ["item/copper-plate"] = -1, ["item/automation-science-pack"] = 1 }, 1)
  local plates = custom_factory("plates", { ["item/iron-plate"] = 5, ["item/copper-plate"] = 5 }, 1)
  sink("science", { ["item/automation-science-pack"] = 600 })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "CONFLICT")
  local p = find_problem(r, "conflict")
  t.truthy(p)
  -- a void for the surplus: whatever copper the plates make goes into it
  local void = custom_factory("copper void", { ["item/copper-plate"] = -1 }, 1)
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[plates.id], 4)
  t.near(r.shortage[plates.id], 3)
  t.near(r.shortage[gears.id], 9)
  t.near(r.shortage[sci.id], 9)
  t.near(r.counts[void.id], 10) -- 20 copper/s made, 10 used by science
  -- sorted by shortage, largest first; ties by name
  t.eq(r.order[1], void.id)
  t.eq(r.order[2], gears.id)
  t.eq(r.order[3], sci.id)
  t.eq(r.order[4], plates.id)
end)

t.test("plan: research does not change sinks (fixed rates)", function()
  fake.reset()
  local sci = custom_factory("red science", { ["item/automation-science-pack"] = 0.5 }, 2)
  sink("science", { ["item/automation-science-pack"] = 60 })
  local r = plan.rebalance("nauvis")
  t.near(r.counts[sci.id], 2)
  t.near(r.shortage[sci.id], 0)
  t.eq(plan.shortage_class(r.shortage[sci.id]), "ok")
end)

t.test("plan: old saves lose fixed copies and plan externals; sinks keep only their items", function()
  fake.reset()
  local a = custom_factory("a", { ["item/iron-plate"] = 1 }, 3)
  local s = sink("use", { ["item/iron-plate"] = 60 })
  -- as schema 1 stored them
  storage.schema = 1
  storage.settings = {}
  model.plan("nauvis").external = { ["item/iron-plate"] = true }
  model.get(a.id).pinned = true
  local old = model.get(s.id)
  old.lines = { { id = 1, kind = "custom", label = "consumption", count = 1, flow = { ["item/iron-plate"] = -1 } } }
  old.anchors, old.external = { [1] = 1 }, { ["item/iron-plate"] = true }
  old.sink_items[1].signal = { type = "item", name = "iron-plate" }
  model.migrate()
  t.eq(storage.schema, model.SCHEMA)
  t.eq(model.plan("nauvis").external, nil)
  t.eq(model.get(a.id).pinned, nil)
  t.eq(#model.get(s.id).lines, 0)
  t.eq(next(model.get(s.id).anchors), nil)
  t.eq(model.get(s.id).sink_items[1].signal, nil, "editing state dropped")
  t.eq(model.get(s.id).sink_items[1].key, "item/iron-plate")
  plan.balance_factory(model.get(s.id))
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[a.id], 1) -- needed copies from the sink, not fixed at 3
end)

t.test("plan: two designs for one item need a plan split", function()
  fake.reset()
  local a = custom_factory("circuits A", { ["item/electronic-circuit"] = 1 }, 1)
  local b = custom_factory("circuits B", { ["item/electronic-circuit"] = 2 }, 1)
  sink("use", { ["item/electronic-circuit"] = 180 }) -- 3/s
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "NEEDS_SPLIT")
  local p = find_problem(r, "split")
  t.eq(p.item, "item/electronic-circuit")
  local p_ = model.plan("nauvis")
  local units = {}
  for _, id in ipairs({ a.id, b.id }) do units[#units + 1] = { id = id, flow = model.get(id).result.net, count = model.get(id).copies } end
  draft.add_split(p_, p.item, p.lines, units)
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  -- copies 1 and 1 -> shares 1/3 and 2/3 of 3/s
  t.near(r.counts[a.id], 1)
  t.near(r.counts[b.id], 1)
end)

t.test("plan: a split that matches usage follows copies, edits and new factories", function()
  fake.reset()
  local ore = "item/iron-ore"
  local a = custom_factory("mine A", { [ore] = 30 }, 4) -- 120/s built
  local b = custom_factory("mine B", { [ore] = 45 }, 2) -- 90/s built
  sink("smelting", { [ore] = 150 * 60 })
  local p = model.plan("nauvis")
  p.splits = { { item = ore, shares = { [a.id] = 50, [b.id] = 50 }, match_usage = true } }
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  -- 150 of 210/s built: both at 5/7, whatever the shares said
  t.near(p.splits[1].shares[a.id], 100 * 120 / 210)
  t.near(r.counts[a.id], 4 * 150 / 210)
  t.near(r.counts[b.id], 2 * 150 / 210)
  -- another copy of B: 255/s built
  model.set_copies(b.id, 3, 1)
  r = plan.rebalance("nauvis")
  t.near(r.counts[a.id] / 4, 150 / 255)
  t.near(r.counts[b.id] / 3, 150 / 255)
  -- B upgraded to 60/s per copy: saved, the split follows
  local edited = fp_util.deep_copy(model.get(b.id))
  edited.lines[1].flow = { [ore] = 60 }
  plan.balance_factory(edited)
  assert(model.save_factory(edited, { revision = edited.revision }, 1, false, "nauvis"))
  r = plan.rebalance("nauvis")
  t.near(r.counts[a.id] / 4, 150 / 300)
  t.near(r.counts[b.id] / 3, 150 / 300)
  -- a third mine joins without a prompt
  local c = custom_factory("mine C", { [ore] = 30 }, 5)
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.truthy(p.splits[1].shares[c.id])
  t.near(r.counts[c.id] / 5, 150 / 450)
  -- a mine with no copies gets nothing; none built at all counts one copy each
  model.set_copies(c.id, 0, 1)
  t.near(plan.rebalance("nauvis").counts[c.id], 0)
  model.set_copies(a.id, 0, 1)
  model.set_copies(b.id, 0, 1)
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[a.id], r.counts[c.id])
  t.near(r.counts[a.id] * 30 + r.counts[b.id] * 60 + r.counts[c.id] * 30, 150)
end)

t.test("plan: a split set by hand keeps its shares when copies change", function()
  fake.reset()
  local ore = "item/iron-ore"
  local a = custom_factory("mine A", { [ore] = 30 }, 4)
  local b = custom_factory("mine B", { [ore] = 45 }, 2)
  sink("smelting", { [ore] = 150 * 60 })
  model.plan("nauvis").splits = { { item = ore, shares = { [a.id] = 50, [b.id] = 50 } } }
  model.set_copies(b.id, 3, 1)
  local r = plan.rebalance("nauvis")
  t.near(model.plan("nauvis").splits[1].shares[a.id], 50)
  t.near(r.counts[a.id] * 30, 75)
  t.near(r.counts[b.id] * 45, 75)
end)

t.test("plan: a sink's scale multiplies its demand; 0 asks for nothing", function()
  fake.reset()
  local a = custom_factory("plates", { ["item/iron-plate"] = 1 }, 1)
  local s = sink("use", { ["item/iron-plate"] = 180 }) -- 3/s
  t.near(plan.rebalance("nauvis").counts[a.id], 3)
  model.get(s.id).scale = 0.4
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[a.id], 1.2)
  model.get(s.id).scale = 0
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[a.id], 0)
end)

t.test("plan: removed mod marks factory invalid, keeps data, drops it from the plan", function()
  fake.reset()
  local f = draft.from_scan(gear_scan())
  local saved = save(f)
  sink("use", { ["item/electronic-circuit"] = 60 })
  t.eq(plan.rebalance("nauvis").status, "CONFLICT") -- plates are not produced in this plan
  prototypes.recipe["copper-cable"] = nil
  local bad = model.validate_all()
  t.eq(bad, 1)
  local kept = model.get(saved.id)
  t.truthy(kept.invalid)
  t.eq(#kept.lines, 3)
  plan.balance_factory(kept)
  t.eq(kept.result.status, "INVALID")
  local r = plan.rebalance("nauvis")
  t.contains(r.excluded, saved.id)
end)

t.test("draft: rescan keeps deleted lines deleted and follows assigned idle machines", function()
  fake.reset()
  local f = draft.from_scan(gear_scan())
  local cable, idle
  for _, l in ipairs(f.lines) do
    if l.recipe == "copper-cable" then cable = l end
    if l.idle then idle = l end
  end
  model.remove_line(f, cable.id)
  -- assign a recipe to the idle machine line, as the editor does
  idle.recipe, idle.idle, idle.manual, idle.assigned_from, idle.key = "copper-cable", nil, true, idle.key, nil
  idle.flow = { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 }
  local scan = gear_scan()
  for _, l in ipairs(scan.lines) do if l.idle then l.count = 4 end end
  local stats = draft.apply_rescan(f, scan)
  t.eq(stats.added, 0, "deleted cable line not re-added, idle not re-added")
  t.eq(idle.count, 4)
  for _, l in ipairs(f.lines) do t.truthy(l.id ~= cable.id) end
end)

t.test("draft: raising a share shrinks the other shares proportionally", function()
  fake.reset()
  local holder = { lines = {
    { id = 1, flow = { h = 1 } }, { id = 2, flow = { h = 2 } }, { id = 3, flow = { h = 3 } }, { id = 4, flow = { h = 1 } },
  }, splits = { { item = "h", shares = { [1] = 20, [2] = 30, [3] = 10, [4] = 40 } } } }
  draft.set_share(holder, 1, 1, 70)
  local s = holder.splits[1].shares
  -- 2 and 3 had 40 together, 30 is left: they keep their 3:1 ratio; the last gets 0
  t.near(s[1], 70)
  t.near(s[2], 22.5)
  t.near(s[3], 7.5)
  t.near(s[4], 0)
  draft.set_share(holder, 1, 1, 10)
  t.near(s[1] + s[2] + s[3] + s[4], 100)
  t.near(s[4], 60)
end)

-- Voids and imports -------------------------------------------------------------------------------

local function boundary(kind, items, key)
  local f = draft.new_boundary(kind)
  for _, item in ipairs(items) do f.sink_items[#f.sink_items + 1] = { key = item } end
  plan.balance_factory(f)
  local ok, saved = model.save_factory(f, {}, 1, false, key or "nauvis")
  assert(ok)
  return saved
end

t.test("plan: a void takes the surplus the plan can't avoid, and nothing more", function()
  fake.reset()
  -- plates make iron and copper together; science uses iron only
  local plates = custom_factory("plates", { ["item/iron-plate"] = 5, ["item/copper-plate"] = 5 }, 1)
  local sci = custom_factory("science", { ["item/iron-plate"] = -1, ["item/automation-science-pack"] = 1 }, 1)
  sink("science", { ["item/automation-science-pack"] = 600 })
  t.eq(plan.rebalance("nauvis").status, "CONFLICT")
  local void = boundary("void", { "item/copper-plate", "item/iron-plate" })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[plates.id], 2)
  t.near(r.counts[sci.id], 10)
  local rates = plan.boundary_rates(void, r)
  t.near(rates["item/copper-plate"], 10, nil, "all the copper")
  -- iron could be made for the void too: it isn't
  t.near(rates["item/iron-plate"], 0, nil, "no extra iron")
  t.eq(plan.is_list(void), true)
  t.eq(plan.is_boundary(void), true)
  -- a void is never short of copies
  t.eq(r.shortage[void.id], nil)
  t.eq(model.set_copies(void.id, 3, 1), false)
end)

t.test("plan: an import brings in what nothing makes; factories make what they can", function()
  fake.reset()
  local sci = custom_factory("science", { ["item/iron-plate"] = -1, ["item/copper-plate"] = -1, ["item/automation-science-pack"] = 1 }, 1)
  local plates = custom_factory("iron", { ["item/iron-plate"] = 2 }, 1)
  sink("science", { ["item/automation-science-pack"] = 60 })
  t.eq(plan.rebalance("nauvis").status, "CONFLICT")
  local import = boundary("import", { "item/copper-plate", "item/iron-plate" })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  local rates = plan.boundary_rates(import, r)
  t.near(rates["item/copper-plate"], 1)
  t.near(rates["item/iron-plate"], 0, nil, "the iron factory makes the iron")
  t.near(r.counts[plates.id], 0.5)
  t.near(r.counts[sci.id], 1)
end)

t.test("plan: an item in a void and an import: the import covers what is missing", function()
  fake.reset()
  custom_factory("science", { ["item/iron-plate"] = -1, ["item/automation-science-pack"] = 1 }, 1)
  sink("science", { ["item/automation-science-pack"] = 60 })
  -- the void comes first (the lower id): held at 0 it would leave the import... it must not go negative
  local void = boundary("void", { "item/iron-plate" })
  local import = boundary("import", { "item/iron-plate" })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(plan.boundary_rates(import, r)["item/iron-plate"], 1)
  t.near(plan.boundary_rates(void, r)["item/iron-plate"], 0)
end)

t.test("plan: what is left over of an item that spoils, spoils: the void makes its spoil result", function()
  fake.reset()
  fake.spoils("yumako-mash", 180, "spoilage")
  local plans = require("tests.plans")
  -- mash and jelly from one fruit; only the jelly is used: the mash is left over
  local mash = plans.factory("gleba", "Fruit", { ["item/yumako"] = -1, ["item/yumako-mash"] = 2, ["item/jelly"] = 1 })
  plans.factory("gleba", "Farm", { ["item/yumako"] = 5 })
  plans.sink("gleba", "Jelly", { ["item/jelly"] = 3 })
  local r = plan.rebalance("gleba")
  t.eq(r.status, "CONFLICT")
  t.eq(r.fixes[1].item, "item/yumako-mash")
  -- left to spoil: the plan now has spoilage to get rid of
  plans.boundary("gleba", "void", { "item/yumako-mash" })
  r = plan.rebalance("gleba")
  t.eq(r.status, "CONFLICT", "the spoilage must go somewhere")
  t.eq(r.fixes[1].item, "item/spoilage")
  t.near(r.fixes[1].rate, 6, 1e-9, "one for one")
  plans.boundary("gleba", "void", { "item/spoilage" })
  local void = draft.boundary_of("gleba", "void")
  r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  t.near(r.counts[mash.id], 3)
  local rates = plan.boundary_rates(void, r)
  t.near(rates["item/yumako-mash"], 6, 1e-9)
  t.near(rates["item/spoilage"], 6, 1e-9)
  t.near(plan.boundary_results(void, r)["item/spoilage"], 6, 1e-9)
  -- burnt instead: nothing is left of it, and the void of spoilage takes nothing
  void.sink_items[1].burnt = true
  r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  rates = plan.boundary_rates(void, r)
  t.near(rates["item/yumako-mash"], 6, 1e-9)
  t.near(rates["item/spoilage"], 0, 1e-9)
  t.eq(next(plan.boundary_results(void, r)), nil)
  -- a factory that uses spoilage takes what the surplus leaves, no more is made for it
  void.sink_items[1].burnt = nil
  plans.factory("gleba", "Nutrients", { ["item/spoilage"] = -2, ["item/nutrients"] = 1 })
  plans.sink("gleba", "Fuel", { ["item/nutrients"] = 1 })
  r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  t.near(r.counts[mash.id], 3, 1e-9, "the fruit block isn't run for spoilage")
  t.near(plan.boundary_rates(void, r)["item/spoilage"], 4, 1e-9, "6 spoil, 2 are used")
end)

t.test("plan: an item left to spoil into something the plan uses keeps its maker running", function()
  fake.reset()
  fake.spoils("iron-bacteria", 60, "iron-ore")
  local plans = require("tests.plans")
  -- bacteria are only ever left to spoil into ore; ore could also be imported
  local culture = plans.factory("gleba", "Bacteria", { ["item/bioflux"] = -1, ["item/iron-bacteria"] = 4 })
  plans.factory("gleba", "Smelter", { ["item/iron-ore"] = -1, ["item/iron-plate"] = 1 })
  plans.factory("gleba", "Bioflux", { ["item/bioflux"] = 1 })
  plans.sink("gleba", "Plates", { ["item/iron-plate"] = 8 })
  plans.boundary("gleba", "void", { "item/iron-bacteria" })
  plans.boundary("gleba", "import", { "item/iron-ore" })
  local r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  t.near(r.counts[culture.id], 2, 1e-9, "not stopped as a factory that runs only to void")
  t.near(plan.boundary_rates(draft.boundary_of("gleba", "import"), r)["item/iron-ore"], 0, 1e-9, "nothing imported that the plan makes")
  t.near(plan.boundary_rates(draft.boundary_of("gleba", "void"), r)["item/iron-bacteria"], 8, 1e-9)
  -- not an import of ore for a split's purposes
  t.eq(plan.imported("item/iron-ore", (plan.units("gleba"))), true, "the import is")
  model.delete_factory(draft.boundary_of("gleba", "import").id, 1)
  t.eq(plan.imported("item/iron-ore", (plan.units("gleba"))), false, "the void that makes ore isn't")
  -- with quality: a condition row's tiers each spoil into their own tier
  fake.reset({ quality = true })
  fake.spoils("iron-bacteria", 60, "iron-ore")
  plans.factory("gleba", "Bacteria", { ["item/bioflux"] = -1, ["item/iron-bacteria"] = 3, ["item/iron-bacteria|rare"] = 1 })
  plans.boundary("gleba", "void", { { "item/iron-bacteria", "any" }, { "item/iron-ore", "any" } })
  local units = plan.units("gleba")
  local spoils = {}
  for _, u in ipairs(units) do
    if u.spoils then spoils[u.item] = u.spoils end
  end
  t.eq(spoils["item/iron-bacteria"], "item/iron-ore")
  t.eq(spoils["item/iron-bacteria|rare"], "item/iron-ore|rare")
  local ore_rows = 0
  for _, u in ipairs(units) do
    if u.item and fp_util.base_key(u.item) == "item/iron-ore" then ore_rows = ore_rows + 1 end
  end
  t.eq(ore_rows, 2, "the ore row takes what the bacteria spoil into, by tier")
  -- an item that hatches leaves nothing
  fake.spoils("pentapod-egg", 900, nil)
  local spoilage = require("scripts.spoilage")
  t.eq(spoilage.result("item/pentapod-egg"), nil)
  t.eq(spoilage.triggers("item/pentapod-egg"), true)
  t.eq(spoilage.triggers("item/iron-plate"), false)
  t.near(spoilage.seconds("item/iron-bacteria|rare"), 96)
  t.eq(spoilage.seconds("fluid/water"), nil)
  t.eq(spoilage.sources("item/iron-ore")[1], "item/iron-bacteria")
end)

t.test("model: voids from before spoiling keep taking all of their items (burnt)", function()
  fake.reset()
  fake.spoils("yumako-mash", 180, "spoilage")
  local plans = require("tests.plans")
  plans.factory("gleba", "Fruit", { ["item/yumako-mash"] = 2 })
  plans.boundary("gleba", "void", { "item/yumako-mash" })
  storage.schema = 4
  model.migrate()
  local void = draft.boundary_of("gleba", "void")
  t.eq(void.sink_items[1].burnt, true)
  t.eq(plan.rebalance("gleba").status, "EXACT", "as it was")
  -- a row added now is left to spoil; added as burnt, it isn't
  draft.add_boundary_item("gleba", "void", "item/yumako", 1)
  draft.add_boundary_item("gleba", "void", "item/nutrients", 1, nil, true)
  void = draft.boundary_of("gleba", "void")
  t.eq(void.sink_items[2].burnt, nil)
  t.eq(void.sink_items[3].burnt, true)
end)

t.test("plan: a void the plan is short for is named, with its item", function()
  fake.reset()
  -- iron is made only alongside copper, which the sink fixes; science wants more iron
  custom_factory("plates", { ["item/iron-plate"] = 1, ["item/copper-plate"] = 1 }, 1)
  custom_factory("science", { ["item/iron-plate"] = -2, ["item/automation-science-pack"] = 1 }, 1)
  sink("demand", { ["item/copper-plate"] = 60, ["item/automation-science-pack"] = 60 })
  boundary("void", { "item/iron-plate" })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "NEGATIVE")
  local p = find_problem(r, "void_short")
  t.truthy(p, "void_short")
  t.eq(p.item, "item/iron-plate")
  t.eq(find_problem(r, "negative"), nil, "not also a plain negative count")
end)

t.test("plan: a void or import needs an item; one click adds to the plan's own", function()
  fake.reset()
  local f = draft.new_boundary("void")
  t.eq(plan.balance_factory(f).status, "NEEDS_SPLIT")
  t.truthy(find_problem(f.result, "empty_list"))
  t.eq(draft.add_boundary_item("nauvis", "void", "item/coal", 1), true)
  t.eq(draft.add_boundary_item("nauvis", "void", "item/iron-plate", 1), true)
  t.eq(draft.add_boundary_item("nauvis", "void", "item/coal", 1), false, "already there")
  local voids = {}
  for _, id in ipairs(model.factory_ids("nauvis")) do
    if model.get(id).kind == "void" then voids[#voids + 1] = model.get(id) end
  end
  t.eq(#voids, 1, "one void, two items")
  t.eq(#voids[1].sink_items, 2)
  t.eq(voids[1].revision, 2)
  t.eq(voids[1].name, "Void", "the plan's void, not named after its first item")
  t.eq(voids[1].icon, nil, "no item icon: it shows the bin")
end)

-- Plans per surface -----------------------------------------------------------------------------------

t.test("model: each surface has its own plan; ids are unique across them", function()
  fake.reset()
  local a = custom_factory("iron", { ["item/iron-plate"] = 1 }, 1)
  sink("use", { ["item/iron-plate"] = 60 })
  local f = model.new_factory("factory")
  local line = model.add_line(f, { kind = "custom", label = "x", count = 1, flow = { ["item/iron-plate"] = 2 } })
  f.name, f.anchors[line.id], f.external = "fulgora iron", 1, { ["item/iron-plate"] = true }
  plan.balance_factory(f)
  local _, b, key = model.save_factory(f, {}, 1, false, "fulgora")
  t.eq(key, "fulgora")
  t.truthy(a.id ~= b.id)
  t.eq(model.plan_of(a.id), "nauvis")
  t.eq(model.plan_of(b.id), "fulgora")
  t.eq(model.get(b.id).name, "fulgora iron")
  -- a saved factory stays in its plan whatever key the save names
  local copy = fp_util.deep_copy(model.get(b.id))
  copy.name = "renamed"
  local ok, _, key2 = model.save_factory(copy, { revision = copy.revision }, 1, false, "nauvis")
  t.truthy(ok)
  t.eq(key2, "fulgora")
  t.eq(#model.factory_ids("fulgora"), 1)
  -- the plans balance apart: Nauvis's sink doesn't pull Fulgora's iron
  t.near(plan.rebalance("nauvis").counts[a.id], 1)
  t.near(plan.rebalance("fulgora").counts[b.id], 0)
  t.eq(model.has_plan("fulgora"), true)
  t.eq(model.has_plan("vulcanus"), false)
  local deleted, from = model.delete_factory(b.id, 1)
  t.truthy(deleted)
  t.eq(from, "fulgora")
  t.eq(model.has_plan("fulgora"), false)
  t.eq(storage.log[#storage.log].plan, "fulgora")
end)

t.test("model: a save from before plans per surface becomes the plan of Nauvis", function()
  fake.reset()
  local a = custom_factory("iron", { ["item/iron-plate"] = 1 }, 2)
  -- as schema 2 stored it: one plan, "main"
  storage.schema = 2
  storage.plans = { main = storage.plans.nauvis }
  storage.players[1] = { draft = { factory = model.new_factory("factory"), base = {} } }
  model.migrate()
  t.eq(storage.schema, model.SCHEMA)
  t.eq(storage.plans.main, nil)
  t.eq(model.get(a.id).copies, 2)
  t.eq(model.plan_of(a.id), "nauvis")
  t.eq(storage.players[1].draft.plan, "nauvis")
end)

t.test("model: a renamed surface takes its plan along", function()
  fake.reset()
  local a = custom_factory("iron", { ["item/iron-plate"] = 1 }, 1)
  storage.players[1] = { plan = "nauvis", draft = { plan = "nauvis" } }
  t.eq(model.rename_plan("nauvis", "home"), true)
  t.eq(model.plan_of(a.id), "home")
  t.eq(storage.players[1].plan, "home")
  t.eq(storage.players[1].draft.plan, "home")
  -- never over a plan that has something in it
  custom_factory("other", { ["item/coal"] = 1 }, 1)
  t.eq(model.rename_plan("home", "nauvis"), false)
  -- its research notice goes along
  storage.pending = { home = { factories = { { id = a.id } } } }
  t.eq(model.rename_plan("home", "base"), true)
  t.eq(storage.pending.home, nil)
  t.eq(storage.pending.base.factories[1].id, a.id)
end)

t.test("model: two splits on one item (a string imported before 0.5.3) become one", function()
  fake.reset()
  local p = model.plan("nauvis")
  p.splits = {
    { item = "item/iron-plate", shares = { [1] = 50, [2] = 50 } },
    { item = "item/coal", shares = { [5] = 30, [6] = 70 } },
    { item = "item/iron-plate", shares = { [3] = 20, [4] = 80 } },
  }
  t.eq(model.merge_splits("nauvis"), true)
  t.eq(#p.splits, 2)
  t.eq(p.splits[1].item, "item/iron-plate")
  local shares = p.splits[1].shares
  t.near(shares[1], 25) t.near(shares[2], 25) t.near(shares[3], 10) t.near(shares[4], 40)
  t.near(p.splits[2].shares[6], 70)
  t.eq(model.merge_splits("nauvis"), false, "nothing left to merge")
  t.eq(model.merge_splits("no such plan"), false)
end)

t.test("model: deleting a void or import takes its shares out of the splits", function()
  fake.reset()
  local c = custom_factory("copper", { ["item/copper-plate"] = 1 }, 1)
  local d = custom_factory("copper too", { ["item/copper-plate"] = 1 }, 1)
  draft.add_boundary_item("nauvis", "import", "item/copper-plate", 1)
  local import = draft.boundary_of("nauvis", "import")
  local unit = plan.unit_id(import.id, "item/copper-plate")
  local p = model.plan("nauvis")
  -- (a factory whose id starts like the import's keeps its share: "<id>:" is the whole id)
  local other = plan.unit_id(import.id * 10 + 1, "item/copper-plate")
  p.splits = { { item = "item/copper-plate", shares = { [c.id] = 30, [d.id] = 10, [unit] = 60, [other] = 5 } } }
  t.truthy(model.delete_factory(import.id, 1))
  local shares = p.splits[1].shares
  t.eq(shares[unit], nil)
  t.eq(shares[c.id], 30)
  t.eq(shares[other], 5)
  t.truthy(model.delete_factory(d.id, 1))
  t.eq(shares[d.id], nil)
  t.eq(shares[c.id], 30)
end)

t.test("plan: what a sink asks for is imported only when nothing else closes the plan, whatever the rates", function()
  -- science from 200 water, water from 100 steam, nothing makes steam: 20 000 steam a second
  -- for one pack. With an import weighing 1000 voids the pack itself was "cheaper" to import.
  fake.reset()
  local science = custom_factory("science", { ["fluid/water"] = -200, ["item/automation-science-pack"] = 1 }, 1)
  local water = custom_factory("water", { ["fluid/steam"] = -100, ["fluid/water"] = 1 }, 1)
  sink("out", { ["item/automation-science-pack"] = 60 })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "CONFLICT")
  t.eq(#r.fixes, 1)
  t.eq(r.fixes[1].item, "fluid/steam")
  t.near(r.fixes[1].rate, -20000)
  t.near(r.counts[science.id], 1)
  t.near(r.counts[water.id], 200)
  -- the others are still there to choose: the water, or the packs themselves
  t.eq(table.concat(r.fixes[1].alternatives, ","), "fluid/water,item/automation-science-pack")
end)

t.test("plan: Find a fix has a budget too; out of it, the plan is too complicated", function()
  fake.reset()
  custom_factory("mine", { ["item/iron-ore"] = 2, ["item/stone"] = 1 }, 1)
  custom_factory("plates", { ["item/iron-ore"] = -1, ["item/iron-plate"] = 1 }, 1)
  sink("out", { ["item/iron-plate"] = 60 })
  local auto, full = plan_lp.AUTO_WORK, plan_lp.FULL_WORK
  plan_lp.AUTO_WORK, plan_lp.FULL_WORK = 0, 0
  local r = plan.rebalance("nauvis")
  t.eq(r.complicated, true, "after a change: Find a fix")
  r = plan.find_fix("nauvis")
  t.eq(r.complicated, nil, "no Find a fix again: it would end the same way")
  t.eq(r.too_complicated, true)
  t.eq(r.fixes, nil)
  plan_lp.FULL_WORK = full
  r = plan.find_fix("nauvis")
  t.eq(r.too_complicated, nil)
  t.eq(r.fixes[1].item, "item/stone")
  t.truthy(r.lp_work <= full)
  plan_lp.AUTO_WORK = auto
end)

t.test("plan: an import the plan needs is settled, never driving a factory negative", function()
  fake.reset()
  -- cables from plates; a recycler turns cables back into an eighth of a plate
  local cables = custom_factory("cables", { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 }, 1)
  local recycler = custom_factory("recycler", { ["item/copper-cable"] = -1, ["item/copper-plate"] = 0.125 }, 1)
  sink("use", { ["item/copper-cable"] = 60 })
  local import = boundary("import", { "item/copper-plate" })
  local r = plan.rebalance("nauvis")
  -- held at 0 the import would make the recycler make every plate (negative counts): the
  -- linear program settles it instead: recycling the cable the sink needs only raises the
  -- import, so the recycler runs at 0 and the plates come in
  t.eq(r.status, "EXACT")
  t.eq(find_problem(r, "negative"), nil)
  t.near(r.counts[recycler.id], 0, 1e-9)
  t.near(r.counts[cables.id], 0.5)
  t.near(plan.boundary_rates(import, r)["item/copper-plate"], 0.5)
  -- a split set by hand (100% import) gives the same
  model.plan("nauvis").splits = { { item = "item/copper-plate", shares = { [recycler.id] = 0, [import.id .. ":item/copper-plate"] = 100 } } }
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[cables.id], 0.5)
  t.near(plan.boundary_rates(import, r)["item/copper-plate"], 0.5)
end)

t.test("draft: strays merge into the plan's one void and import, split shares too", function()
  fake.reset()
  local cables = custom_factory("cables", { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 }, 1)
  local recycler = custom_factory("recycler", { ["item/copper-cable"] = -1, ["item/copper-plate"] = 0.125 }, 1)
  sink("use", { ["item/copper-cable"] = 60 })
  local a = boundary("import", { "item/coal" })
  local b = boundary("import", { "item/copper-plate", "item/coal" })
  local v1 = boundary("void", { "item/iron-plate" })
  local v2 = boundary("void", { "item/stone" })
  local stray = b.id .. ":item/copper-plate"
  model.plan("nauvis").splits = { { item = "item/copper-plate", shares = { [recycler.id] = 0, [stray] = 100 } } }
  t.eq(draft.merge_boundaries("nauvis", 1), true)
  t.eq(model.get(b.id), nil)
  t.eq(model.get(v2.id), nil)
  local items = {}
  for _, row in ipairs(model.get(a.id).sink_items) do items[#items + 1] = row.key end
  t.eq(table.concat(items, ","), "item/coal,item/copper-plate")
  t.eq(#model.get(v1.id).sink_items, 2)
  t.eq(model.get(a.id).revision, 2, "an open editor on it sees the change")
  local shares = model.plan("nauvis").splits[1].shares
  t.eq(shares[stray], nil)
  t.eq(shares[a.id .. ":item/copper-plate"], 100)
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[cables.id], 0.5)
  t.eq(draft.merge_boundaries("nauvis", 1), false, "nothing left to merge")
end)

-- Diagnosis ----------------------------------------------------------------------------------------

--- Load a plan fixture (net flow per factory, sink and void rows) into the "fulgora" plan.
local load_plan_fixture = require("tests.plans").load

t.test("plan: a plan that can't balance says which items would close it (a real Fulgora plan)", function()
  fake.reset()
  load_plan_fixture("fulgora_plan.json")
  local r = plan.find_fix("fulgora")
  t.eq(r.status, "CONFLICT")
  t.eq(r.fixes_close, true)
  local by = {}
  for _, fix in ipairs(r.fixes) do
    by[fix.item] = fix
    t.truthy(fix.rate and fix.rate > 0, fix.item .. " is a surplus: nothing the plan makes is imported")
  end
  -- scrap's byproducts the plan can't use up, voided as they come: no recycler runs beyond
  -- what its outputs are needed for (so cable and circuits are voided rather than recycled
  -- into plates to void), and ice rather than the water it would be melted into
  t.truthy(by["item/ice"] and by["item/copper-cable"] and by["item/advanced-circuit"], "ice, cable, circuits")
  t.eq(by["item/copper-plate"], nil, "no plates recycled only to be voided")
  t.eq(by["fluid/water"], nil)
  -- never the science the sink asks for
  t.eq(by["item/electromagnetic-science-pack"], nil)
  -- voided, the plan balances with every factory running forwards
  for _, fix in ipairs(r.fixes) do draft.add_boundary_item("fulgora", "void", fix.item, 1) end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT")
  for id, c in pairs(r.counts) do t.truthy(c > -1e-6, "count of " .. tostring(id)) end
  t.eq(r.fixes, nil)
end)

-- Quality ---------------------------------------------------------------------------------------

t.test("plan: quality conditions match tiers as the game's filters", function()
  fake.reset({ quality = true })
  local m = conditions.matches_condition
  t.truthy(m("item/gear|rare", "item/gear", "any"))
  t.truthy(m("item/gear", "item/gear", "any"))
  t.truthy(not m("item/plate|rare", "item/gear", "any"), "another item")
  t.truthy(m("item/gear|rare", "item/gear", "=rare"))
  t.truthy(not m("item/gear|epic", "item/gear", "=rare"))
  t.truthy(m("item/gear|epic", "item/gear", ">=rare"))
  t.truthy(m("item/gear|rare", "item/gear", ">=rare"))
  t.truthy(not m("item/gear|uncommon", "item/gear", ">=rare"))
  t.truthy(m("item/gear|legendary", "item/gear", ">rare"))
  t.truthy(not m("item/gear|rare", "item/gear", ">rare"))
  t.truthy(m("item/gear", "item/gear", "<rare"))
  t.truthy(m("item/gear|rare", "item/gear", "<=rare"))
  t.truthy(not m("item/gear|legendary", "item/gear", "<=rare"))
  t.truthy(not m("item/gear|rare", "item/gear", "nonsense"))
  -- rows that stand for exactly some tiers
  local present = { ["item/gear"] = true, ["item/gear|uncommon"] = true, ["item/gear|rare"] = true, ["item/gear|epic"] = true }
  local rows = conditions.condition_rows({ "item/gear|rare", "item/gear|epic" }, present)
  t.eq(#rows, 1) t.eq(rows[1].key, "item/gear") t.eq(rows[1].quality, ">=rare")
  rows = conditions.condition_rows({ "item/gear", "item/gear|uncommon" }, present)
  t.eq(rows[1].quality, "<=uncommon")
  rows = conditions.condition_rows({ "item/gear", "item/gear|uncommon", "item/gear|rare", "item/gear|epic" }, present)
  t.eq(rows[1].quality, "any")
  rows = conditions.condition_rows({ "item/gear", "item/gear|rare" }, present)
  t.eq(#rows, 2, "a set no condition covers: a row per tier")
  rows = conditions.condition_rows({ "item/gear|rare" }, present)
  t.eq(rows[1].key, "item/gear|rare") t.eq(rows[1].quality, nil)
end)

--- A plan of plates in (an import), gears with quality modules, a sink for normal gears.
local function gear_quality_plan()
  local function save(f)
    plan.balance_factory(f)
    local _, saved = model.save_factory(f, {}, 1, false, "nauvis")
    return saved
  end
  local f = model.new_factory("factory")
  local line = model.add_line(f, { kind = "custom", label = "gears", count = 1, flow = {
    ["item/iron-plate"] = -2, ["item/iron-gear-wheel"] = 0.9, ["item/iron-gear-wheel|uncommon"] = 0.09,
    ["item/iron-gear-wheel|rare"] = 0.009, ["item/iron-gear-wheel|epic"] = 0.0009, ["item/iron-gear-wheel|legendary"] = 0.0001 } })
  f.name, f.anchors[line.id], f.external = "Gears", 1, plan.flow_items(line.flow)
  local gears = save(f)
  local sink = draft.new_sink()
  sink.name = "Demand"
  sink.sink_items = { { key = "item/iron-gear-wheel", rate = 1.8 } }
  save(sink)
  draft.add_boundary_item("nauvis", "import", "item/iron-plate", 1)
  return gears
end

t.test("plan: one void row with a quality condition takes every byproduct tier", function()
  fake.reset({ quality = true })
  local gears = gear_quality_plan()
  local r = plan.find_fix("nauvis")
  t.eq(r.status, "CONFLICT", "four byproduct tiers nothing uses")
  -- the problem's fix: one base item, its four tiers
  t.eq(#r.fixes, 1)
  local fix = r.fixes[1]
  t.eq(fix.item, "item/iron-gear-wheel")
  t.eq(#fix.keys, 4)
  t.near(fix.rates["item/iron-gear-wheel|uncommon"], 0.18, 1e-9)
  t.near(fix.rate, 0.2, 1e-9)
  -- one row covers them: >= uncommon
  local rows = conditions.condition_rows(fix.keys, plan.present_keys("nauvis"))
  t.eq(#rows, 1)
  t.eq(rows[1].quality, ">=uncommon")
  t.truthy(draft.add_boundary_item("nauvis", "void", rows[1].key, 1, rows[1].quality))
  t.eq(draft.add_boundary_item("nauvis", "void", rows[1].key, 1, rows[1].quality), false, "once")
  r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[gears.id], 2, 1e-9)
  local void = draft.boundary_of("nauvis", "void")
  local rates = plan.boundary_rates(void, r)
  t.near(rates["item/iron-gear-wheel|legendary"], 0.0002, 1e-12)
  t.near(rates["item/iron-gear-wheel|uncommon"], 0.18, 1e-9)
  t.eq(rates["item/iron-gear-wheel"], nil, "normal gears go to the sink, not the void")
end)

t.test("plan: free tiers of a condition are held at 0 together, in one solve", function()
  fake.reset({ quality = true })
  gear_quality_plan()
  -- a void and an import of every tier: each rate is free
  draft.add_boundary_item("nauvis", "void", "item/iron-gear-wheel", 1, ">=uncommon")
  draft.add_boundary_item("nauvis", "import", "item/iron-gear-wheel", 1, ">=uncommon")
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.truthy(r.solves <= 3, "one solve for all tiers, not one per tier: " .. r.solves)
  for id, c in pairs(r.counts) do t.truthy(c > -1e-9, "count of " .. tostring(id)) end
end)

t.test("plan: quality on the Fulgora plan: fixes by base item, and what it costs", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_quality_plan.json")
  local r = plan.find_fix("fulgora")
  t.eq(r.status, "CONFLICT")
  t.eq(r.fixes_close, true)
  local tiered = 0
  for _, fix in ipairs(r.fixes) do
    if #fix.keys > 1 then tiered = tiered + 1 end
    for _, k in ipairs(fix.keys) do t.eq(require("scripts.util").base_key(k), require("scripts.util").base_key(fix.keys[1])) end
  end
  t.truthy(tiered > 0, "some fixes are several tiers of one item")
  -- nothing the plan makes is imported: every fix voids a surplus
  for _, fix in ipairs(r.fixes) do t.truthy(fix.rate and fix.rate > 0, "a surplus: " .. fix.item) end
  -- the fixes as rows close the plan
  local present = plan.present_keys("fulgora")
  for _, fix in ipairs(r.fixes) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do draft.add_boundary_item("fulgora", "void", row.key, 1, row.quality) end
  end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT")
  for id, c in pairs(r.counts) do t.truthy(c > -1e-6, "count of " .. tostring(id)) end
end)

t.test("plan: the qualities of an item share its belt", function()
  fake.reset({ quality = true })
  local tiers = require("scripts.belts").tiers_from({ { name = "transport-belt", speed = 15 / 480 } })
  local f = { lines = {}, kind = "factory", result = { net = { ["item/iron-gear-wheel"] = 10, ["item/iron-gear-wheel|rare"] = 6, ["item/iron-plate"] = -12 } } }
  local chokes = plan.chokes(f, tiers, 1, false)
  t.eq(#chokes, 1, "16/s of gears on a 15/s belt; plates fit")
  t.eq(chokes[1].item, "item/iron-gear-wheel")
  t.near(chokes[1].rate, 16)
end)

t.test("plan: conditions never take a tier the plan doesn't have yet; nonsense isn't one", function()
  fake.reset({ quality = true })
  local present = { ["item/gear|uncommon"] = true, ["item/gear|rare"] = true }
  local rows = conditions.condition_rows({ "item/gear|uncommon", "item/gear|rare" }, present)
  t.eq(rows[1].quality, ">=uncommon", "not any: normal gears may come later")
  t.eq(conditions.parse_condition(">="), nil)
  t.eq(conditions.parse_condition("=>rare"), nil)
  t.eq(select(2, conditions.parse_condition(">=rare")), "rare")
  t.eq(conditions.parse_condition("any"), "any")
end)

t.test("draft: a merged import's tiers keep their split shares", function()
  fake.reset({ quality = true })
  local p = model.plan("nauvis")
  local function boundary(rows)
    local f = draft.new_boundary("import")
    f.sink_items = rows
    plan.balance_factory(f)
    local _, saved = model.save_factory(f, {}, 1, false, "nauvis")
    return saved
  end
  local a = boundary({ { key = "item/iron-plate" } })
  local b = boundary({ { key = "item/iron-gear-wheel", quality = ">=rare" } })
  p.splits = { { item = "item/iron-gear-wheel|rare", shares = { [plan.unit_id(b.id, "item/iron-gear-wheel|rare")] = 40, [7] = 60 } } }
  t.truthy(draft.merge_boundaries("nauvis", 1))
  local shares = p.splits[1].shares
  t.eq(shares[plan.unit_id(b.id, "item/iron-gear-wheel|rare")], nil)
  t.eq(shares[plan.unit_id(a.id, "item/iron-gear-wheel|rare")], 40, "moved to the import that stays")
  t.eq(a.sink_items[2].quality, ">=rare")
end)

t.test("plan: fixes keep the factories running: scrap's byproducts out, what nothing makes in (a real save)", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_scrap_plan.json")
  local r = plan.rebalance("fulgora")
  t.eq(r.status, "CONFLICT")
  t.eq(r.complicated, nil, "within the search that runs by itself")
  t.eq(r.fixes_close, true)
  local imports, voids = {}, 0
  for _, fix in ipairs(r.fixes) do
    if fix.rate < 0 then imports[#imports + 1] = fix.item else voids = voids + 1 end
  end
  table.sort(imports)
  -- not "import the science's ingredients and build nothing"
  t.eq(table.concat(imports, ","), "item/copper-plate,item/electronic-circuit,item/iron-plate,item/plastic-bar")
  t.truthy(voids >= 12, "scrap's byproducts, by item: " .. voids)
  local present = plan.present_keys("fulgora")
  for _, fix in ipairs(r.fixes) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do
      draft.add_boundary_item("fulgora", fix.rate < 0 and "import" or "void", row.key, 1, row.quality)
    end
  end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT")
  for _, id in ipairs(model.factory_ids("fulgora")) do
    local f = model.get(id)
    if not plan.is_list(f) and f.name == "Scrap" then t.truthy(r.counts[id] > 0.1, "scrap runs") end
    if type(id) == "number" then t.truthy((r.counts[id] or 0) > -1e-6, "no factory backwards") end
  end
end)

t.test("plan: a plan of recyclers closes by voiding, never by importing what it makes (a real save)", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_recyclers_plan.json")
  local r = plan.rebalance("fulgora")
  t.eq(r.status, "CONFLICT")
  t.eq(r.complicated, nil)
  -- it once said: import the science's ingredients (accumulators, supercapacitors...)
  for _, fix in ipairs(r.fixes) do t.truthy(fix.rate > 0, "a void, not an import: " .. fix.item) end
  local present = plan.present_keys("fulgora")
  for _, fix in ipairs(r.fixes) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do draft.add_boundary_item("fulgora", "void", row.key, 1, row.quality) end
  end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT", "settled: no split left to choose")
  for _, id in ipairs(model.factory_ids("fulgora")) do
    local f = model.get(id)
    if f.name == "Scrap" then t.truthy(r.counts[id] > 0.1, "scrap runs") end
    if type(id) == "number" and not plan.is_list(f) then t.truthy((r.counts[id] or 0) > -1e-6, "no factory backwards: " .. f.name) end
  end
end)

t.test("plan: a factory with several outputs says what it runs for", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_recyclers_plan.json")
  local r = plan.rebalance("fulgora")
  local present = plan.present_keys("fulgora")
  for _, fix in ipairs(r.fixes) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do draft.add_boundary_item("fulgora", "void", row.key, 1, row.quality) end
  end
  r = plan.rebalance("fulgora")
  local scrap
  for _, id in ipairs(model.factory_ids("fulgora")) do
    if model.get(id).name == "Iron gear wheel (Rare)" then scrap = id end
  end
  -- scrap recycling runs for what the plan uses up (circuits among them); holmium ore is left over
  local binding = r.binding[scrap]
  t.truthy(binding and #binding > 0, "what scrap runs for")
  local set = {}
  for _, k in ipairs(binding) do set[k] = true end
  t.truthy(set["item/advanced-circuit"], "advanced circuits (for the circuits recycled from them)")
  t.eq(set["item/holmium-ore"], nil, "holmium ore is left over")
end)

t.test("plan: recyclers of every quality: scrap runs, nothing imported, no copies below 0 (a real save)", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_every_quality_plan.json")
  local r = plan.rebalance("fulgora")
  t.eq(r.status, "CONFLICT")
  t.eq(r.complicated, nil)
  t.truthy(r.with_fixes, "the copies are the ones the fixes need")
  -- the rare plates of a recycler of normal gears go nowhere: voided, which doesn't stop the
  -- recycler (it once imported accumulators and copper plate instead)
  for _, fix in ipairs(r.fixes) do t.truthy(fix.rate > 0, "a void, not an import: " .. fix.item) end
  local function check(res, what)
    for _, id in ipairs(model.factory_ids("fulgora")) do
      local f = model.get(id)
      if not plan.is_list(f) then
        t.truthy(not res.undetermined[id], what .. ": known: " .. f.name)
        t.truthy(res.counts[id] > -1e-6, what .. ": no copies below 0: " .. f.name .. " " .. res.counts[id])
        if f.name == "Scrap recycling" then t.truthy(res.counts[id] > 0.3, what .. ": scrap runs") end
      end
    end
  end
  check(r, "can't balance")
  local present = plan.present_keys("fulgora")
  for _, fix in ipairs(r.fixes) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do draft.add_boundary_item("fulgora", "void", row.key, 1, row.quality) end
  end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT")
  check(r, "balanced")
end)

t.test("plan: splits that pin recyclers to a ratio are named, the fixes are without them; then no split is asked (a real save)", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_voided_plan.json")
  local r = plan.rebalance("fulgora")
  -- "match usage" splits of rare byproducts (every recycler at the same copies) tie scrap to a
  -- recycler of rare processing units nothing feeds: it once imported accumulators and more
  t.eq(r.status, "CONFLICT")
  t.eq(r.complicated, nil)
  t.eq(#(r.splits_in_way or {}), 4)
  t.eq(#r.fixes, 1)
  t.eq(r.fixes[1].item, "item/iron-plate")
  t.truthy(r.fixes[1].rate > 0, "the rare and uncommon plates nothing uses: voided")
  for _, id in ipairs(model.factory_ids("fulgora")) do
    local f = model.get(id)
    if not plan.is_list(f) then
      t.truthy(r.counts[id] > -1e-6, "no copies below 0: " .. f.name)
      if f.name == "Scrap recycling" then t.truthy(r.counts[id] > 0.3, "scrap runs") end
    end
  end
  -- removed, and the iron plate voided: it balances, with no split to choose
  model.plan("fulgora").splits = {}
  local present = plan.present_keys("fulgora")
  for _, row in ipairs(conditions.condition_rows(r.fixes[1].keys, present)) do draft.add_boundary_item("fulgora", "void", row.key, 1, row.quality) end
  r = plan.rebalance("fulgora")
  t.eq(r.status, "EXACT")
  for _, id in ipairs(model.factory_ids("fulgora")) do
    local f = model.get(id)
    if not plan.is_list(f) then
      t.truthy(r.counts[id] > -1e-6, "balanced: no copies below 0: " .. f.name)
      if f.name == "Scrap recycling" then t.truthy(r.counts[id] > 0.3, "balanced: scrap runs") end
    end
  end
end)

t.test("plan: without a forward answer, a plan with voids can't balance rather than ask for a split (a real save)", function()
  fake.reset({ quality = true })
  load_plan_fixture("fulgora_voided_plan.json")
  model.plan("fulgora").splits = {}
  local r = plan.rebalance("fulgora")
  -- uncommon and rare iron plate go nowhere: holding void rates at 0 asked for splits of the
  -- recyclers' rare byproducts, with recyclers below 0
  t.eq(r.status, "CONFLICT")
  for _, p in ipairs(r.problems) do t.truthy(p.type ~= "split" and p.type ~= "negative", p.type) end
  t.eq(#r.fixes, 1)
  t.eq(r.fixes[1].item, "item/iron-plate")
  t.eq(r.splits_in_way, nil)
end)

t.test("plan: a plan that balances with its void isn't called unbalanced by a split (the review's case)", function()
  fake.reset()
  local function fac(name, net)
    local f = model.new_factory("factory")
    local line = model.add_line(f, { kind = "custom", label = name, count = 1, flow = net })
    f.anchors[line.id] = 1
    f.external = plan.flow_items(net)
    f.name = name
    plan.balance_factory(f)
    local _, saved = model.save_factory(f, {}, 1, false, "nauvis")
    return saved
  end
  for _, n in ipairs({ "iron-plate", "copper-plate", "iron-gear-wheel", "electronic-circuit", "automation-science-pack", "copper-cable" }) do
    prototypes.item[n] = prototypes.item[n] or { name = n }
  end
  -- F1 and F3 both make gears; F1's iron and copper and some science are left over
  local f1 = fac("F1", { ["item/iron-plate"] = 1, ["item/copper-plate"] = 1, ["item/iron-gear-wheel"] = 1 })
  local f3 = fac("F3", { ["item/iron-gear-wheel"] = 1, ["item/electronic-circuit"] = 1 })
  fac("G", { ["item/iron-plate"] = -1, ["item/automation-science-pack"] = 1 })
  fac("G2", { ["item/iron-plate"] = -2, ["item/automation-science-pack"] = 1 })
  fac("H", { ["item/copper-plate"] = -1, ["item/copper-cable"] = 1 })
  local sink = draft.new_sink()
  sink.sink_items = { { key = "item/iron-gear-wheel", rate = 1 }, { key = "item/electronic-circuit", rate = 1 },
    { key = "item/automation-science-pack", rate = 0.2 }, { key = "item/copper-cable", rate = 0.1 } }
  sink.name = "S"
  plan.balance_factory(sink)
  model.save_factory(sink, {}, 1, false, "nauvis")
  for _, k in ipairs({ "item/iron-plate", "item/copper-plate", "item/iron-gear-wheel", "item/automation-science-pack" }) do
    draft.add_boundary_item("nauvis", "void", k, 1)
  end
  t.eq(plan.rebalance("nauvis").status, "EXACT")
  -- a 50/50 gear split: settling the voids once banned the plan's own gear void outright,
  -- found no answer and said "can't balance" with nothing to do
  model.plan("nauvis").splits = { { item = "item/iron-gear-wheel", shares = { [f1.id] = 50, [f3.id] = 50 } } }
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.near(r.counts[f1.id], 1)
  t.near(r.counts[f3.id], 1)
end)

t.test("plan: one balance's linear programs share one budget", function()
  for _, name in ipairs({ "fulgora_voided_plan.json", "fulgora_every_quality_plan.json", "fulgora_quality_plan.json" }) do
    fake.reset({ quality = true })
    load_plan_fixture(name)
    local r = plan.rebalance("fulgora")
    -- the program that crosses the line finishes: at most one over
    t.truthy(r.lp_work <= plan_lp.AUTO_WORK * 1.5, name .. ": " .. r.lp_work)
    t.truthy(r.fixes and #r.fixes > 0, name .. ": its fixes, without Find a fix")
  end
  -- Find a fix has no limit
  local r = plan.find_fix("fulgora")
  t.truthy(r.lp_work > plan_lp.AUTO_WORK, "the full search: " .. r.lp_work)
end)

t.test("research: each factory follows the research of the force that saved it (PvP)", function()
  fake.reset()
  local plans = require("tests.plans")
  local player_force, team = { name = "player", valid = true }, { name = "team2", valid = true }
  game.forces = { player = player_force, team2 = team }
  -- teams share the surface's plan
  local plates = plans.factory("nauvis", "plates", { ["item/iron-plate"] = 1 })
  t.eq(research.force_of(plates), player_force, "saved by nobody of a team: the player force")
  local p2 = fake.add_player(2)
  p2.force = team
  local f = model.new_factory("factory")
  model.add_line(f, { kind = "custom", label = "gears", count = 1, flow = { ["item/iron-gear-wheel"] = 1 } })
  f.name = "gears"
  plan.balance_factory(f)
  local _, gears = model.save_factory(f, {}, 2, false, "nauvis")
  t.eq(research.force_of(gears), team, "the team that saved it")
  t.eq(research.force_of(model.get(plates.id)), player_force, "the other team's factory keeps its force")
end)

t.test("plan: a real plan taken apart, void row by void row: fixes at once, never past the budget", function()
  fake.reset({ quality = true })
  local plans = require("tests.plans")
  -- "at fulgora": recyclers of every quality, balanced by 16 void rows
  plans.load("fulgora_balanced_plan.json")
  t.eq(plan.rebalance("fulgora").status, "EXACT")
  local void
  for _, id in ipairs(model.factory_ids("fulgora")) do
    if model.get(id).kind == "void" then void = model.get(id) end
  end
  for n = #void.sink_items, 1, -1 do
    table.remove(void.sink_items, n)
    plan.balance_factory(void)
    local r = plan.rebalance("fulgora")
    t.eq(r.status, "CONFLICT", n - 1 .. " rows")
    t.eq(r.complicated, nil, n - 1 .. " rows: its fixes without Find a fix")
    t.truthy(r.fixes and #r.fixes > 0, n - 1 .. " rows: fixes")
    -- a program stops inside when the budget is spent: one pivot over at most
    t.truthy(r.lp_work <= plan_lp.AUTO_WORK * 1.01, n - 1 .. " rows: " .. r.lp_work)
  end
end)
