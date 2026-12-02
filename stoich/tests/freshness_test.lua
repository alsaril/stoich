local t = require("tests.t")
local fake = require("tests.fake_game")
local freshness = require("scripts.freshness")
local model = require("scripts.model")
local plan = require("scripts.plan")
local draft = require("scripts.draft")
local plans = require("tests.plans")

local function fresh(entry) return 1 - entry.lost end

t.test("freshness: an item held h seconds comes out h / T less fresh; a product takes the average by count", function()
  local spoil = { a = 100, b = 200, c = 400 }
  -- 9 of a and 1 of b make c; a waits 20 s (a fifth of its time), c 40 s
  local lines = { { id = 1, rate = { a = -9, b = -1, c = 2 }, time = 8 } }
  local r = freshness.block(lines, { a = 9, b = 1 }, { a = 20, c = 40 }, spoil)
  t.near(fresh(r.a), 0.8)
  t.near(fresh(r.b), 1)
  -- c: 9 parts at 80% and 1 fresh = 82%, less the craft (8 of 400 s) and its own wait (40 of 400 s)
  t.near(fresh(r.c), 0.82 - 0.02 - 0.1)
  -- what it takes in less fresh, it sends out less fresh by the ingredient's share
  t.near(r.c.outside.a, 0.9)
  t.near(r.c.outside.b, 0.1)
  t.near(freshness.lost_in(r.c, { a = { lost = 0.5 }, b = { lost = 0 } }), 0.3 + 0.45)
  -- why: the losses, the largest first, and they add up
  t.eq(r.c.why[1].kind, "hold") t.eq(r.c.why[1].item, "a") t.near(r.c.why[1].points, 0.18)
  t.eq(r.c.why[2].item, "c") t.near(r.c.why[2].points, 0.1)
  t.eq(r.c.why[3].kind, "craft") t.near(r.c.why[3].points, 0.02)
  local sum = 0
  for _, term in ipairs(r.c.why) do sum = sum + term.points end
  t.near(sum, r.c.lost)
  -- what doesn't spoil is left out of the average; a recipe's own share comes on top
  lines = { { id = 1, rate = { plate = -5, a = -1, c = 1 }, made = { c = 0.5 } } }
  r = freshness.block(lines, { a = 1, plate = 5 }, { a = 60 }, spoil)
  t.near(r.c.lost, 0.6 + 0.5, 1e-9, "60% spoiled and half on top: past 0")
  -- fresh whatever went in
  lines[1].made = { c = "always" }
  t.near(fresh(freshness.block(lines, { a = 1, plate = 5 }, { a = 60 }, spoil).c), 1)
  -- only some inputs count (a fuel doesn't)
  lines = { { id = 1, rate = { a = -1, b = -1, c = 1 }, counted = { a = 1 } } }
  r = freshness.block(lines, { a = 1, b = 1 }, { b = 100 }, spoil)
  t.near(fresh(r.c), 1, 1e-9, "b is half spoiled, and no part of c")
  t.near(fresh(r.b), 0.5)
  t.eq(freshness.block({ { id = 1, rate = { plate = -1, gear = 1 } } }, { plate = 1 }, {}, spoil), nil, "nothing spoils")
end)

t.test("freshness: two makers mix by rate; a loop has one answer; a loop nothing fresh enters is stuck", function()
  local spoil = { a = 100, egg = 900 }
  -- a made here (held 10 s) and brought in, one to three
  local r = freshness.block({ { id = 1, rate = { a = 1 } }, { id = 2, rate = { a = -4, x = 1 } } }, { a = 3 }, { a = 10 }, spoil)
  t.near(r.a.outside.a, 0.75)
  t.near(freshness.lost_in(r.a, { a = { lost = 0.4 } }), 0.1 + 0.3)
  -- eggs from eggs: two of three in the pool are made of the pool, the third comes in
  r = freshness.solve({ egg = { sources = { { rate = 2, weights = { egg = 1 }, losses = { { id = "c", points = 0.01 } } }, { rate = 1, outside = { egg = 1 } } },
    losses = { { id = "h", points = 0.05 } } } })
  -- e = 2/3 (e + 0.01) + 1/3 in + 0.05  =>  e = 0.02 + in + 0.15
  t.near(r.egg.lost, 0.17)
  t.near(r.egg.outside.egg, 1)
  -- nothing comes in: fresh if nothing is lost on the way round, spoiled otherwise
  r = freshness.solve({ egg = { sources = { { rate = 2, weights = { egg = 1 } } } } })
  t.eq(r.egg.stuck, true) t.near(r.egg.lost, 0)
  r = freshness.solve({ egg = { sources = { { rate = 2, weights = { egg = 1 } } }, losses = { { id = "h", points = 0.05 } } } })
  t.eq(r.egg.stuck, true) t.near(r.egg.lost, 1)
end)

t.test("freshness: the Gleba chain of the plan document, by hand", function()
  fake.reset()
  local blocks, sink = plans.gleba()
  local r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  local function pct(key) return 100 * (1 - r.fresh["item/" .. key].lost) end
  t.near(pct("yumako"), 99.4, 0.05)
  t.near(pct("yumako-mash"), 95.6, 0.05)
  t.near(pct("jelly"), 96.2, 0.05)
  t.near(pct("bioflux"), 83.1, 0.05)
  t.near(pct("pentapod-egg"), 96.7, 0.05)
  t.near(pct("agricultural-science-pack"), 85.4, 0.05)
  -- the labs take packs by their freshness: more of everything behind them
  local lab = r.labs[sink.id]["item/agricultural-science-pack"]
  t.near(lab.factor, 1 / (pct("agricultural-science-pack") / 100), 1e-9)
  t.near(r.counts[blocks.Science.id], lab.factor / 1.5, 1e-9)
  t.eq(r.rounds, 2, "one maker each: the freshness doesn't follow from the rates")
  -- what costs freshness, the most first: bioflux waits in the science block
  local why = r.fresh["item/agricultural-science-pack"].why
  t.eq(why[1].kind, "hold")
  t.near(why[1].points, 0.039, 0.0005) t.eq(why[1].block, blocks.Bioflux.id) t.eq(why[1].item, "item/yumako-mash")
  t.near(why[2].points, 0.033, 0.0005) t.eq(why[2].block, blocks.Science.id) t.eq(why[2].item, "item/pentapod-egg")
  -- on the way to the labs for 300 s
  model.get(sink.id).sink_items[1].transit = 300
  r = plan.rebalance("gleba")
  lab = r.labs[sink.id]["item/agricultural-science-pack"]
  t.near(100 * (1 - lab.lost), 77.0, 0.05)
  t.near(lab.factor, 1.298, 0.001)
  t.near(r.counts[blocks.Mash.id], 1.623, 0.001, "1.250 with fresh packs")
  -- typed as packs, not research: the rate is the rate
  model.get(sink.id).sink_items[1].lab = false
  r = plan.rebalance("gleba")
  t.eq(r.labs, nil)
  t.near(r.counts[blocks.Mash.id], 1.250, 0.001)
  t.near(pct("agricultural-science-pack"), 85.4, 0.05, "the freshness is worked out all the same")
end)

t.test("freshness: an item held longer than it keeps can't be used: a problem that names the block", function()
  fake.reset()
  local blocks = plans.gleba()
  -- mash (180 s) waits 200 s in the bioflux block
  local f = model.get(blocks.Bioflux.id)
  f.holds["item/yumako-mash"] = 200
  local own = plan.balance_factory(f)
  t.eq(own.status, "EXACT")
  local found
  for _, p in ipairs(own.problems) do
    if p.type == "spoils" then found = p end
  end
  t.truthy(found, "the block says so itself")
  t.eq(found.item, "item/yumako-mash")
  t.near(found.seconds, 20, 1e-6)
  local r = plan.rebalance("gleba")
  found = nil
  for _, p in ipairs(r.problems) do
    if p.type == "spoils" then found = p end
  end
  t.eq(found.id, blocks.Bioflux.id)
  t.eq(found.item, "item/yumako-mash")
  -- as it arrives (95.6% fresh): 8 s more
  t.near(found.seconds, 20 + 0.0444 * 180, 0.1)
  -- held 175 s it would do if it arrived fresh; it doesn't
  f.holds["item/yumako-mash"] = 175
  own = plan.balance_factory(f)
  for _, p in ipairs(own.problems) do t.truthy(p.type ~= "spoils", "fine on its own") end
  r = plan.rebalance("gleba")
  found = nil
  for _, p in ipairs(r.problems) do
    if p.type == "spoils" then found = p end
  end
  t.truthy(found, "but not in this plan")
  -- packs that spoil on the way never reach the labs
  f.holds["item/yumako-mash"] = 25
  plan.balance_factory(f)
  local sink = draft.boundary_of("gleba", "sink")
  sink.sink_items[1].transit = 4000
  r = plan.rebalance("gleba")
  found = nil
  for _, p in ipairs(r.problems) do
    if p.type == "spoils" then found = p end
  end
  t.eq(found.id, sink.id)
  t.eq(r.labs, nil, "no rate to ask for")
end)

t.test("freshness: two makers of an item: the mix follows the rates, the rates the mix", function()
  fake.reset()
  fake.spoils("agricultural-science-pack", 3600, "spoilage")
  fake.lab({ "agricultural-science-pack" })
  -- packs made here (held ten minutes) and imported at 50%
  local maker = plans.factory("gleba", "Science", { ["item/agricultural-science-pack"] = 1 })
  model.get(maker.id).holds = { ["item/agricultural-science-pack"] = 600 }
  plan.balance_factory(model.get(maker.id))
  local sink = plans.sink("gleba", "Research", { ["item/agricultural-science-pack"] = 2 })
  plans.boundary("gleba", "import", { "item/agricultural-science-pack" })
  local import = draft.boundary_of("gleba", "import")
  import.sink_items[1].fresh = 50
  model.plan("gleba").splits[1] = { item = "item/agricultural-science-pack", shares = { [maker.id] = 50, [plan.unit_id(import.id, "item/agricultural-science-pack")] = 50 } }
  local r = plan.rebalance("gleba")
  t.eq(r.status, "EXACT")
  -- half at 5/6, half at 1/2: two thirds fresh, so three packs for two of research
  t.near(1 - r.fresh["item/agricultural-science-pack"].lost, 2 / 3, 1e-9)
  t.near(r.labs[sink.id]["item/agricultural-science-pack"].factor, 1.5, 1e-9)
  t.near(r.counts[maker.id], 1.5, 1e-9)
  local kinds = {}
  for _, term in ipairs(r.fresh["item/agricultural-science-pack"].why) do kinds[term.kind] = term.points end
  t.near(kinds.arrives, 0.25, 1e-9)
  t.near(kinds.hold, 1 / 12, 1e-9)
  -- quality: a rare pack keeps 1.6 times longer
  fake.reset({ quality = true })
  fake.spoils("agricultural-science-pack", 3600, "spoilage")
  fake.lab({ "agricultural-science-pack" })
  maker = plans.factory("gleba", "Science", { ["item/agricultural-science-pack|rare"] = 1 })
  model.get(maker.id).holds = { ["item/agricultural-science-pack|rare"] = 576 }
  plan.balance_factory(model.get(maker.id))
  plans.sink("gleba", "Research", { ["item/agricultural-science-pack|rare"] = 1 })
  r = plan.rebalance("gleba")
  t.near(1 - r.fresh["item/agricultural-science-pack|rare"].lost, 0.9, 1e-9)
end)

t.test("freshness: a plan with nothing that spoils is untouched", function()
  fake.reset()
  plans.factory("nauvis", "Gears", { ["item/iron-plate"] = -2, ["item/iron-gear-wheel"] = 1 })
  plans.factory("nauvis", "Plates", { ["item/iron-plate"] = 1 })
  plans.sink("nauvis", "Mall", { ["item/iron-gear-wheel"] = 1 })
  local r = plan.rebalance("nauvis")
  t.eq(r.status, "EXACT")
  t.eq(r.fresh, nil) t.eq(r.labs, nil) t.eq(r.rounds, nil)
  for _, id in ipairs(model.factory_ids("nauvis")) do t.eq(model.get(id).result.fresh, nil) end
end)
