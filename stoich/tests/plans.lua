-- Plans for the solver tests, built in the fake game (tests/fake_game.lua): real saves from
-- tests/fixtures/*.json and small hand-made ones.

local model = require("scripts.model")
local plan = require("scripts.plan")
local conditions = require("scripts.conditions")
local draft = require("scripts.draft")
local fp_util = require("scripts.util")

local plans = {}

--- Make the prototypes a key names, if the fake game hasn't got them.
local function known(key)
  local kind, name = fp_util.parse_key(key)
  prototypes[kind][name] = prototypes[kind][name] or { name = name }
end

--- A real plan from tests/fixtures (factories as their net per copy), into plan "fulgora".
function plans.load(file)
  local json = require("tests.json")
  local data = json.read_file(TEST_ROOT .. "/tests/fixtures/" .. file)
  -- the fake game knows only a few prototypes: make the ones this plan uses
  for _, e in ipairs(data.factories) do
    for key in pairs(e.net or {}) do known(key) end
    for _, row in ipairs(e.items or {}) do known(row.key) end
  end
  local ids = {}
  for _, e in ipairs(data.factories) do
    local f
    if e.kind == "factory" then
      f = model.new_factory("factory")
      local line = model.add_line(f, { kind = "custom", label = e.name, count = 1, flow = e.net })
      f.anchors[line.id] = 1
      f.external = plan.flow_items(e.net)
    else
      f = e.kind == "sink" and draft.new_sink() or draft.new_boundary(e.kind)
      for _, row in ipairs(e.items) do f.sink_items[#f.sink_items + 1] = { key = row.key, rate = row.rate, quality = row.quality } end
    end
    f.name, f.copies = e.name, e.copies
    plan.balance_factory(f)
    local _, saved = model.save_factory(f, {}, 1, false, "fulgora")
    ids[#ids + 1] = saved.id
  end
  -- splits: shares by the factory's place in the list
  for _, sp in ipairs(data.splits or {}) do
    local shares = {}
    for pos, share in pairs(sp.shares) do shares[ids[tonumber(pos)]] = share end
    local p = model.plan("fulgora")
    p.splits[#p.splits + 1] = { item = sp.item, shares = shares, match_usage = sp.match_usage or nil }
  end
end

--- A factory of one custom line (its net per copy), saved into a plan.
function plans.factory(key, name, net)
  for k in pairs(net) do known(k) end
  local f = model.new_factory("factory")
  local line = model.add_line(f, { kind = "custom", label = name, count = 1, flow = net })
  f.anchors[line.id] = 1
  f.external = plan.flow_items(net)
  f.name = name
  plan.balance_factory(f)
  local _, saved = model.save_factory(f, {}, 1, false, key)
  return saved
end

--- The Gleba chain of docs/plan-gleba-freshness.md in plan "gleba": farms, mash, jelly,
--- bioflux, nutrients, eggs (a recipe that makes them fresh), science, and a sink of one
--- research a second. Each block holds its items as the document's example does.
--- @param opts table? { holds = false: nothing waits anywhere }
--- @return table factories by name, the sink
function plans.gleba(opts)
  opts = opts or {}
  local fake = require("tests.fake_game")
  for name, seconds in pairs({ yumako = 3600, jellynut = 3600, ["yumako-mash"] = 180, jelly = 240, bioflux = 7200, nutrients = 300,
    ["agricultural-science-pack"] = 3600 }) do
    fake.spoils(name, seconds, "spoilage")
  end
  fake.spoils("pentapod-egg", 900, nil)
  fake.lab({ "automation-science-pack", "agricultural-science-pack" })
  -- eggs come out fresh whatever went in
  prototypes.recipe["pentapod-egg"] = { name = "pentapod-egg", energy = 15,
    ingredients = { { type = "item", name = "nutrients", amount = 30 } },
    products = { { type = "item", name = "pentapod-egg", amount = 2, reset_freshness_on_craft = true } } }
  local blocks = {
    { "Yumako farm", { ["item/yumako"] = 8 }, { ["item/yumako"] = 20 } },
    { "Jellynut farm", { ["item/jellynut"] = 8 }, { ["item/jellynut"] = 20 } },
    { "Mash", { ["item/yumako"] = -1, ["item/yumako-mash"] = 3 }, { ["item/yumako"] = 40, ["item/yumako-mash"] = 5 } },
    { "Jelly", { ["item/jellynut"] = -1, ["item/jelly"] = 6 }, { ["item/jellynut"] = 40, ["item/jelly"] = 5 } },
    { "Bioflux", { ["item/yumako-mash"] = -15, ["item/jelly"] = -12, ["item/bioflux"] = 6 },
      { ["item/yumako-mash"] = 25, ["item/jelly"] = 25, ["item/bioflux"] = 30 } },
    { "Nutrients", { ["item/bioflux"] = -5, ["item/nutrients"] = 60 }, { ["item/bioflux"] = 60, ["item/nutrients"] = 10 } },
    { "Eggs", { ["item/nutrients"] = -30, ["item/pentapod-egg"] = 2 }, { ["item/nutrients"] = 45, ["item/pentapod-egg"] = 30 }, "pentapod-egg" },
    { "Science", { ["item/bioflux"] = -1, ["item/pentapod-egg"] = -1, ["item/agricultural-science-pack"] = 1.5 },
      { ["item/bioflux"] = 90, ["item/pentapod-egg"] = 60, ["item/agricultural-science-pack"] = 20 } },
  }
  local out = {}
  for _, b in ipairs(blocks) do
    local name, net, holds, recipe = b[1], b[2], b[3], b[4]
    local f = model.new_factory("factory")
    local line
    if recipe then
      -- (a recipe line, for what its recipe says of freshness)
      line = model.add_line(f, { kind = "recipe", recipe = recipe, machine = "assembling-machine-2", count = 1, flow = net })
    else
      for k in pairs(net) do known(k) end
      line = model.add_line(f, { kind = "custom", label = name, count = 1, flow = net })
    end
    f.anchors[line.id] = 1
    f.external = plan.flow_items(line.flow)
    f.name = name
    if opts.holds ~= false then f.holds = holds end
    plan.balance_factory(f)
    local _, saved = model.save_factory(f, {}, 1, false, "gleba")
    out[name] = saved
  end
  local sink = plans.sink("gleba", "Research", { ["item/agricultural-science-pack"] = 1 })
  return out, sink
end

--- A sink of these rates { [key] = per second }, saved into a plan.
--- @param scale number? how much of its rates the plan delivers (default 1)
function plans.sink(key, name, rates, scale)
  local f = draft.new_sink()
  f.scale = scale
  for _, k in ipairs(fp_util.sorted_keys(rates, fp_util.key_less)) do
    known(k)
    f.sink_items[#f.sink_items + 1] = { key = k, rate = rates[k] }
  end
  f.name = name
  plan.balance_factory(f)
  local _, saved = model.save_factory(f, {}, 1, false, key)
  return saved
end

--- Rows in the plan's void or import: keys, or { key, quality } with a quality condition.
function plans.boundary(key, kind, keys)
  for _, k in ipairs(keys) do
    local item, quality = k, nil
    if type(k) == "table" then item, quality = k[1], k[2] end
    known(item)
    draft.add_boundary_item(key, kind, item, 1, quality)
  end
end

--- Apply the fixes a balance suggested (a void or import row each, with its quality condition).
function plans.apply_fixes(key, r)
  local present = plan.present_keys(key)
  for _, fix in ipairs(r.fixes or {}) do
    for _, row in ipairs(conditions.condition_rows(fix.keys, present)) do
      draft.add_boundary_item(key, fix.rate < 0 and "import" or "void", row.key, 1, row.quality)
    end
  end
end

return plans
