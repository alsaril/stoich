-- Checks of the game's spoilage mechanics for Stoich's Gleba plans (docs/plan-gleba-*.md,
-- phase 0), without a player: run by test-world/run_headless.sh in the headless game.
-- Builds small experiments on a lab surface, lets them run, and writes what the game did to
-- script-output/stoich-mechanics/report.txt (then done.txt).

local SURFACE = "stoich-mechanics"
local OUT = "stoich-mechanics/"
local SETUP, FEED = 2, 60 -- ticks after the first
local FLOW_FROM, FLOW_TO = 30000, 66000 -- the flow check's window (after 500 s to settle, 600 s)
-- the long window, once the stock that doesn't move has spoiled (x spoils in 72 000 ticks):
-- 26 whole cycles of the buffers that swing (21 600 ticks each)
local LONG_FROM, LONG_TO = 86400, 86400 + 26 * 21600
local END = LONG_TO + 60

local function surface() return game.surfaces[SURFACE] end
local function say(fmt, ...) storage.report[#storage.report + 1] = select("#", ...) > 0 and string.format(fmt, ...) or fmt end
local function head(title) say("") say("== " .. title) end

local function place(name, x, y, opts)
  opts = opts or {}
  local e = surface().create_entity({ name = name, position = { x, y }, force = "player", direction = opts.direction,
    create_build_effect_smoke = false })
  if not e then error("could not place " .. name .. " at " .. x .. "," .. y) end
  if opts.recipe then e.set_recipe(opts.recipe) end
  return e
end

--- An inserter at x, y that takes from the west and drops to the east.
local function inserter(x, y)
  local e = place("fast-inserter", x, y, { direction = defines.direction.west })
  if e.drop_position.x < e.position.x then e.direction = defines.direction.east end
  return e
end

local function count_of(inv, name)
  return inv and inv.get_item_count(name) or 0
end

--- Count and count-weighted spoil percent of an item's stacks in an inventory.
local function freshness_of(inv, name)
  local n, sum = 0, 0
  for i = 1, #inv do
    local s = inv[i]
    if s.valid_for_read and s.name == name then
      n = n + s.count
      sum = sum + s.count * s.spoil_percent
    end
  end
  return n, sum
end

-- Experiments ---------------------------------------------------------------------------------

--- A crafter fed once by script; its first product is read as it appears.
--- feed: { { name, count, spoil_percent } }
local function craft(key, y, recipe, feed, expect, machine, fuel)
  local e = place(machine or "assembling-machine-2", 2, y, { recipe = recipe })
  storage.crafts[#storage.crafts + 1] = { key = key, entity = e, feed = feed, expect = expect, recipe = recipe, fuel = fuel }
end

local function flow(key, y, build)
  local function window() return { y = 0, y_spoil = 0, samples = 0, stock = 0, spoilage = 0, in_craft = 0, a_n = 0, a_sum = 0, b_n = 0, b_sum = 0 } end
  local f = { key = key, x = {}, short = window(), long = window() }
  f.plates = place("steel-chest", 0, y)
  f.plates.get_inventory(defines.inventory.chest).insert({ name = "iron-plate", count = 1000 })
  f.ins1 = inserter(1, y)
  f.a = place("assembling-machine-2", 3, y, { recipe = "sm-make-x" })
  f.ins2 = inserter(5, y)
  local x = build(f, 6, y)
  f.ins3 = inserter(x, y)
  f.b = place("assembling-machine-2", x + 2, y, { recipe = "sm-use-x" })
  storage.flows[#storage.flows + 1] = f
end

local function build()
  local s = game.create_surface(SURFACE)
  s.generate_with_lab_tiles = true
  s.always_day = true
  s.request_to_generate_chunks({ 40, 96 }, 8)
  s.force_generate_chunk_requests()
  for _, e in pairs(s.find_entities()) do e.destroy() end
  for x = -6, 58, 16 do
    for y = -4, 204, 16 do place("substation", x, y) end
  end
  place("electric-energy-interface", -9, 2)

  storage.crafts, storage.flows = {}, {}
  -- (spoil percents: 0 is fresh)
  craft("9 a fresh + 1 b at 80%", 0, "sm-mix", { { "sm-a", 9, 0 }, { "sm-b", 1, 0.8 } }, "by count 8%, by kind 40%")
  craft("9 a at 80% + 1 b fresh", 8, "sm-mix", { { "sm-a", 9, 0.8 }, { "sm-b", 1, 0 } }, "by count 72%, by kind 40%")
  craft("5 plates + 1 b at 60%", 16, "sm-mix-plate", { { "iron-plate", 5 }, { "sm-b", 1, 0.6 } }, "60% if what doesn't spoil is left out")
  craft("a (spoils in 10 h) at 50% into a product that spoils in 1000 s", 24, "sm-carry", { { "sm-a", 1, 0.5 } }, "50% if the fraction carries")
  craft("a 30 s craft (40 s in this machine) of c (spoils in 120 s), fresh", 32, "sm-slow", { { "sm-c", 1, 0 } }, "0% if a craft's time doesn't age, 33% if it does")
  craft("the same with c at 50%", 40, "sm-slow", { { "sm-c", 1, 0.5 } }, "50% if not, 83% if it does")
  craft("the 40 s craft, c (120 s) fresh into a product of 10 h", 48, "sm-slow-to-long", { { "sm-c", 1, 0 } }, "33% at the ingredient's rate, 0.1% at the product's")
  craft("the 40 s craft, a (10 h) fresh into a product of 120 s", 56, "sm-slow-from-long", { { "sm-a", 1, 0 } }, "0.1% at the ingredient's rate, 33% at the product's")
  craft("reset_freshness_on_craft, b at 70%", 64, "sm-reset", { { "sm-b", 1, 0.7 } }, "0%")
  craft("percent_spoiled 0.5, from plates", 72, "sm-half", { { "iron-plate", 1 } }, "50%")
  craft("percent_spoiled 0.5, from b at 20%", 80, "sm-half-of-spoiled", { { "sm-b", 1, 0.2 } }, "50% replaces, 70% adds, 60% of what is left")
  craft("percent_spoiled 0.5, from b at 40%", 88, "sm-half-of-spoiled", { { "sm-b", 1, 0.4 } }, "50% replaces, 90% adds, 70% of what is left")
  craft("percent_spoiled 0.5, from b at 80%", 96, "sm-half-of-spoiled", { { "sm-b", 1, 0.8 } }, "50% replaces, spoilage if it adds, 90% of what is left")
  craft("the 40 s craft into a product of 120 s, reset_freshness_on_craft", 120, "sm-slow-reset", { { "sm-a", 1, 0.5 } }, "0% if the craft's time doesn't count, 33% if it does")
  craft("the 40 s craft into a product of 120 s, always_fresh, b at 50%", 128, "sm-slow-fresh", { { "sm-b", 1, 0.5 } }, "0%, 33%, or 50% and more")
  craft("the 40 s craft into a product of 120 s, percent_spoiled 0.5", 136, "sm-slow-half", { { "iron-plate", 1 } }, "50%, or 83% with the craft's time")
  for _, name in ipairs({ "bioflux", "nutrients-from-spoilage" }) do
    if game.forces.player.recipes[name] then game.forces.player.recipes[name].enabled = true end
  end
  if prototypes.entity.biochamber then
    craft("bioflux: 15 mash fresh + 12 jelly at 50%", 104, "bioflux", { { "yumako-mash", 15, 0 }, { "jelly", 12, 0.5 } },
      "by count 22.2%, by kind 25% (plus the wait)", "biochamber", true)
    craft("nutrients from spoilage", 112, "nutrients-from-spoilage", { { "spoilage", 10 } }, "50%", "biochamber", true)
  end

  -- merging
  storage.merge = place("steel-chest", 30, 0)
  -- a belt
  storage.belts = {}
  for x = 30, 35 do storage.belts[#storage.belts + 1] = place("transport-belt", x, 8, { direction = defines.direction.east }) end
  -- statistics
  storage.stats_chest = place("steel-chest", 30, 16)
  -- a lab
  storage.lab = place("sm-lab", 31, 24)
  -- a biochamber's fuel
  if prototypes.entity.biochamber then
    local ok, e = pcall(place, "biochamber", 31, 32, { recipe = "nutrients-from-spoilage" })
    storage.fuel = ok and { entity = e, inserted = 0 } or nil
    if not ok then say("biochamber fuel: could not build: %s", tostring(e)) end
  end

  -- flows: made fresh, held, used
  flow("a belt of 20 tiles, backed up", 152, function(f, x, y)
    for i = 0, 19 do f.x[#f.x + 1] = place("transport-belt", x + i, y, { direction = defines.direction.east }) end
    return x + 20
  end)
  flow("a belt of 5 tiles, backed up", 160, function(f, x, y)
    for i = 0, 4 do f.x[#f.x + 1] = place("transport-belt", x + i, y, { direction = defines.direction.east }) end
    return x + 5
  end)
  flow("a chest of one slot (stacks merge)", 168, function(f, x, y)
    f.chest = place("steel-chest", x, y)
    f.chest.get_inventory(defines.inventory.chest).set_bar(2)
    return x + 1
  end)
  flow("a chest of four slots", 176, function(f, x, y)
    f.chest = place("steel-chest", x, y)
    f.chest.get_inventory(defines.inventory.chest).set_bar(5)
    return x + 1
  end)
  flow("a chest of four slots, the user off 1 min in 2", 184, function(f, x, y)
    f.chest = place("steel-chest", x, y)
    f.chest.get_inventory(defines.inventory.chest).set_bar(5)
    f.pulse = true
    return x + 1
  end)
  flow("a chest of four slots, the maker on 1 min in 6", 192, function(f, x, y)
    f.chest = place("steel-chest", x, y)
    f.chest.get_inventory(defines.inventory.chest).set_bar(5)
    f.pulse_maker = true
    return x + 1
  end)
end

-- Prototypes ----------------------------------------------------------------------------------

local function dump_prototypes()
  head("Items that spoil (prototypes)")
  local names = {}
  for name, p in pairs(prototypes.item) do
    if p.get_spoil_ticks() > 0 and name:sub(1, 3) ~= "sm-" then names[#names + 1] = name end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local p = prototypes.item[name]
    say("%-28s %7d ticks (%5d s)  -> %s%s%s", name, p.get_spoil_ticks(), p.get_spoil_ticks() / 60,
      p.spoil_result and p.spoil_result.name or (p.spoil_to_trigger_result and "a trigger (no item)" or "nothing"),
      p.fuel_value > 0 and string.format("  fuel %.3g MJ", p.fuel_value / 1e6) or "",
      p.type == "tool" and ("  lab_ignores_spoil_percent=" .. tostring(p.lab_ignores_spoil_percent)) or "")
  end
  local q = {}
  for name, proto in pairs(prototypes.quality) do
    if not proto.hidden or name == "normal" then q[#q + 1] = { name, proto.level, prototypes.item.nutrients and prototypes.item.nutrients.get_spoil_ticks(name) } end
  end
  table.sort(q, function(a, b) return a[2] < b[2] end)
  for _, e in ipairs(q) do say("nutrients, %-10s (level %d): %s ticks", e[1], e[2], tostring(e[3])) end

  head("Recipes: what they say of a spoilable product, and those with several spoilable ingredients")
  local rnames = {}
  for name in pairs(prototypes.recipe) do
    if name:sub(1, 3) ~= "sm-" and not name:find("recycling", 1, true) then rnames[#rnames + 1] = name end
  end
  table.sort(rnames)
  for _, name in ipairs(rnames) do
    local r = prototypes.recipe[name]
    local spoilable = {}
    for _, i in ipairs(r.ingredients) do
      if i.type == "item" and prototypes.item[i.name].get_spoil_ticks() > 0 then spoilable[#spoilable + 1] = i.amount .. " " .. i.name end
    end
    for _, p in ipairs(r.products) do
      if p.type == "item" and prototypes.item[p.name].get_spoil_ticks() > 0 then
        local flags = {}
        if p.always_fresh then flags[#flags + 1] = "always_fresh" end
        if p.reset_freshness_on_craft then flags[#flags + 1] = "reset_freshness_on_craft" end
        if p.percent_spoiled and p.percent_spoiled ~= 0 then flags[#flags + 1] = "percent_spoiled=" .. p.percent_spoiled end
        if #flags > 0 or #spoilable > 1 then
          say("%-34s -> %-26s %-40s from: %s", name, p.name, table.concat(flags, " "), #spoilable > 0 and table.concat(spoilable, ", ") or "nothing that spoils")
        end
      end
    end
  end

  head("Burners of crafting machines, plants, towers, labs (prototypes)")
  for name, p in pairs(prototypes.entity) do
    local b = p.burner_prototype
    if b and p.crafting_categories then
      local cats = {}
      for c in pairs(b.fuel_categories) do cats[#cats + 1] = c end
      say("%-26s energy_usage %s  get_max_energy_usage() %s (per tick: x60 = %.4g W)  effectivity %s  fuel %s",
        name, tostring(p.energy_usage), tostring(p.get_max_energy_usage()), p.get_max_energy_usage() * 60, tostring(b.effectivity), table.concat(cats, ","))
    end
    if p.type == "plant" then
      local products = {}
      for _, pr in ipairs(p.mineable_properties.products or {}) do products[#products + 1] = (pr.amount or (pr.amount_min .. "-" .. pr.amount_max)) .. " " .. pr.name end
      say("plant %-20s growth_ticks %s (%s s)  harvest: %s", name, tostring(p.growth_ticks), tostring(p.growth_ticks and p.growth_ticks / 60), table.concat(products, ", "))
    end
    if p.type == "agricultural-tower" then
      say("tower %-20s agricultural_tower_radius %s  growth_grid_tile_size %s  growth_area_radius %s  accepted_seeds %s", name,
        tostring(p.agricultural_tower_radius), tostring(p.growth_grid_tile_size), tostring(p.growth_area_radius), serpent.line(p.accepted_seeds))
    end
    if p.type == "lab" and name ~= "sm-lab" then
      say("lab %-22s science_pack_drain_rate_percent %s  researching speed %s", name, tostring(p.science_pack_drain_rate_percent), tostring(p.get_researching_speed()))
    end
  end
  for _, seed in ipairs({ "yumako-seed", "jellynut-seed", "tree-seed" }) do
    local p = prototypes.item[seed]
    if p then say("seed %-20s plant_result %s", seed, tostring(p.plant_result and p.plant_result.name)) end
  end
end

-- Steps ---------------------------------------------------------------------------------------

local function feed_crafts()
  for _, c in ipairs(storage.crafts) do
    local ok, err = pcall(function()
      if c.fuel then c.entity.get_fuel_inventory().insert({ name = "nutrients", count = 5 }) end
      local inv = c.entity.get_inventory(defines.inventory.crafter_input)
      for _, f in ipairs(c.feed) do
        local n = inv.insert({ name = f[1], count = f[2], spoil_percent = f[3] })
        if n ~= f[2] then error("only " .. n .. " of " .. f[2] .. " " .. f[1] .. " went in") end
      end
    end)
    c.fed = game.tick
    if not ok then c.error = tostring(err) end
  end
end

local function read_crafts()
  for _, c in ipairs(storage.crafts) do
    if not c.result and not c.error and c.fed then
      local inv = c.entity.get_inventory(defines.inventory.crafter_output)
      for i = 1, #inv do
        local s = inv[i]
        if s.valid_for_read then
          c.result = { name = s.name, count = s.count, percent = s.spoil_percent, ticks = game.tick - c.fed }
          break
        end
      end
    end
  end
end

local function stats_line(label)
  local st = game.forces.player.get_item_production_statistics(surface())
  say("%-22s sm-quick: made %s, used %s;  spoilage: made %s, used %s", label,
    tostring(st.get_input_count("sm-quick")), tostring(st.get_output_count("sm-quick")),
    tostring(st.get_input_count("spoilage")), tostring(st.get_output_count("spoilage")))
end

local function lab_reading()
  local inv = storage.lab.get_inventory(defines.inventory.lab_input)
  local s = inv[1]
  local packs = s.valid_for_read and (s.count - 1 + s.durability) or 0
  return { packs = packs, progress = game.forces.player.research_progress, percent = s.valid_for_read and s.spoil_percent or -1 }
end

local function lab_fill(percent)
  local inv = storage.lab.get_inventory(defines.inventory.lab_input)
  inv.clear()
  inv.insert({ name = "sm-pack", count = 2000, spoil_percent = percent })
end

local function lab_say(label, a, b)
  local units = (b.progress - a.progress) * prototypes.technology["sm-tech"].research_unit_count
  local packs = a.packs - b.packs
  say("%-18s research units %.2f, packs used %.2f: %.3f packs a unit (the packs read %.1f%% spoiled)", label, units, packs, packs / units, 100 * b.percent)
end

local function fuel_tick(t)
  local f = storage.fuel
  if not f or not f.entity.valid then return end
  local e = f.entity
  if t % 30 == 0 then
    local input = e.get_inventory(defines.inventory.crafter_input)
    local have = input.get_item_count("spoilage")
    if have < 100 then input.insert({ name = "spoilage", count = 100 - have }) end
    e.get_inventory(defines.inventory.crafter_output).clear()
    local trash = e.get_inventory(defines.inventory.crafter_trash)
    if trash then trash.clear() end
    local fuel = e.get_fuel_inventory()
    local n = fuel.get_item_count("nutrients")
    if n < 10 then f.inserted = f.inserted + fuel.insert({ name = "nutrients", count = 10 - n }) end
  end
  local function reading()
    return { inserted = f.inserted, slot = e.get_fuel_inventory().get_item_count("nutrients"),
      burning = e.burner.remaining_burning_fuel, crafts = e.products_finished, tick = game.tick }
  end
  if t == 1200 then f.from = reading() end
  if t == 1200 + 14400 then f.to = reading() end
end

local WINDOWS = { { "short", FLOW_FROM, FLOW_TO }, { "long", LONG_FROM, LONG_TO } }

local function flow_stock(f, name)
  local stock = count_of(f.a.get_inventory(defines.inventory.crafter_output), name)
    + count_of(f.b.get_inventory(defines.inventory.crafter_input), name)
  for _, ins in ipairs({ f.ins2, f.ins3 }) do
    local h = ins.held_stack
    if h.valid_for_read and h.name == name then stock = stock + h.count end
  end
  for _, belt in ipairs(f.x) do
    for line = 1, 2 do stock = stock + belt.get_transport_line(line).get_item_count(name) end
  end
  if f.chest then stock = stock + count_of(f.chest.get_inventory(defines.inventory.chest), name) end
  return stock
end

--- Where the held items are, as text: a chest's slots, or the last belt's items.
local function flow_where(f)
  local out = {}
  if f.chest then
    local inv = f.chest.get_inventory(defines.inventory.chest)
    for i = 1, #inv do
      local st = inv[i]
      if st.valid_for_read then out[#out + 1] = string.format("slot %d: %d %s at %.1f%%", i, st.count, st.name, 100 * st.spoil_percent) end
    end
  else
    local last = f.x[#f.x]
    for line = 1, 2 do
      for _, d in ipairs(last.get_transport_line(line).get_detailed_contents()) do
        out[#out + 1] = string.format("%s at %.1f%% (position %.2f)", d.stack.name, 100 * d.stack.spoil_percent, d.position)
      end
    end
    out[#out + 1] = "(the last belt tile; the inserter takes from its middle)"
  end
  return table.concat(out, "; ")
end

local function flow_tick(t)
  for _, f in ipairs(storage.flows) do
    if t % 600 == 0 then
      local plates = f.plates.get_inventory(defines.inventory.chest)
      local have = plates.get_item_count("iron-plate")
      if have < 1000 then plates.insert({ name = "iron-plate", count = 1000 - have }) end
    end
    if f.pulse_maker and t % 3600 == 0 then f.ins1.disabled_by_script = (t % 21600 ~= 0) end
    if f.pulse and t % 3600 == 0 then f.ins3.disabled_by_script = (t % 7200 ~= 0) end
    -- what B made this tick: read and taken out
    local out = f.b.get_inventory(defines.inventory.crafter_output)
    local n, sum = freshness_of(out, "sm-y")
    if n > 0 then
      for _, w in ipairs(WINDOWS) do
        if t >= w[2] and t < w[3] then
          local v = f[w[1]]
          v.y, v.y_spoil = v.y + n, v.y_spoil + sum
        end
      end
      out.clear()
    end
    for _, w in ipairs(WINDOWS) do
      local v = f[w[1]]
      if t >= w[2] and t < w[3] and t % 6 == 0 then
        v.stock = v.stock + flow_stock(f, "sm-x")
        v.spoilage = v.spoilage + flow_stock(f, "spoilage")
        v.in_craft = v.in_craft + (f.b.is_crafting() and 1 or 0)
        v.samples = v.samples + 1
        local an, asum = freshness_of(f.a.get_inventory(defines.inventory.crafter_output), "sm-x")
        v.a_n, v.a_sum = v.a_n + an, v.a_sum + asum
        local bn, bsum = freshness_of(f.b.get_inventory(defines.inventory.crafter_input), "sm-x")
        v.b_n, v.b_sum = v.b_n + bn, v.b_sum + bsum
      end
      if t == w[3] then
        v.where = flow_where(f)
        v.made = f.a.products_finished
      end
      if t == w[2] then v.made0 = f.a.products_finished end
    end
  end
end

local function finish()
  head("A product's freshness from its ingredients (spoil percent: 0 is fresh)")
  for _, c in ipairs(storage.crafts) do
    if c.result then
      say("%-64s -> %d %s at %.2f%% spoiled, %d ticks after feeding   [%s]", c.key, c.result.count, c.result.name, 100 * c.result.percent, c.result.ticks, c.expect)
    else
      say("%-64s -> NO PRODUCT (%s)   [%s]", c.key, c.error or ("status " .. tostring(c.entity.valid and c.entity.status)), c.expect)
    end
  end

  if storage.fuel and storage.fuel.from and storage.fuel.to then
    head("A biochamber's fuel")
    local a, b = storage.fuel.from, storage.fuel.to
    local value = prototypes.item.nutrients.fuel_value
    local burnt = (b.inserted - a.inserted) - (b.slot - a.slot) - (b.burning - a.burning) / value
    local seconds = (b.tick - a.tick) / 60
    local p = prototypes.entity.biochamber
    say("measured: %.2f nutrients burnt in %d s (%.4f a second), %d crafts", burnt, seconds, burnt / seconds, b.crafts - a.crafts)
    say("formula: get_max_energy_usage() x 60 / (fuel value x effectivity) = %.4f a second", p.get_max_energy_usage() * 60 / (value * p.burner_prototype.effectivity))
  end

  local T = prototypes.item["sm-x"].get_spoil_ticks() / 60
  for _, w in ipairs(WINDOWS) do
    local seconds = (w[3] - w[2]) / 60
    head(string.format("Freshness against time held: stock / flow (Little's law), %d s from %d s on", seconds, w[2] / 60))
    say("x is made fresh, held, and used at once into y (y is read as it is made); x spoils in %d s", T)
    for _, f in ipairs(storage.flows) do
      local v = f[w[1]]
      if v.samples > 0 and v.y > 0 then
        local rate = v.y / seconds
        local stock = v.stock / v.samples
        local crafting = v.in_craft / v.samples
        say("%-36s flow %.4f/s  stock of x %.2f (+%.2f in the craft)  held %.1f s  spoilage lying there %.2f", f.key, rate, stock, crafting, stock / rate, v.spoilage / v.samples)
        say("%-36s   predicted %.3f%% spoiled (with the one in the craft: %.3f%%)   measured %.3f%% (%d items)", "",
          100 * stock / rate / T, 100 * (stock + crafting) / rate / T, 100 * v.y_spoil / v.y, v.y)
        say("%-36s   x in the maker's output %.3f%% spoiled, in the user's input %.3f%%; x made %d, y made %d", "",
          v.a_n > 0 and 100 * v.a_sum / v.a_n or -1, v.b_n > 0 and 100 * v.b_sum / v.b_n or -1, (v.made or 0) - (v.made0 or 0), v.y)
        say("%-36s   at the end: %s", "", v.where or "?")
      else
        say("%-36s NOTHING MADE (a %s, b %s)", f.key, tostring(f.a.status), tostring(f.b.status))
      end
    end
  end
  helpers.write_file(OUT .. "report.txt", table.concat(storage.report, "\n") .. "\n")
  helpers.write_file(OUT .. "done.txt", "done\n")
end

script.on_init(function()
  storage.report = { "Stoich mechanics checks, Factorio " .. script.active_mods.base }
end)

script.on_event(defines.events.on_tick, function()
  storage.t = (storage.t or 0) + 1
  local t = storage.t
  if t == SETUP then
    local ok, err = pcall(build)
    if not ok then
      say("BUILD FAILED: %s", tostring(err))
      helpers.write_file(OUT .. "report.txt", table.concat(storage.report, "\n") .. "\n")
      helpers.write_file(OUT .. "done.txt", "failed\n")
      storage.failed = true
    else
      dump_prototypes()
    end
    return
  end
  if storage.failed or t < SETUP then return end

  if t == FEED then
    feed_crafts()
    head("Stacks that merge")
    local inv = storage.merge.get_inventory(defines.inventory.chest)
    inv.insert({ name = "sm-a", count = 10, spoil_percent = 0.5 })
    inv.insert({ name = "sm-a", count = 1, spoil_percent = 0 })
    say("10 at 50%% spoiled + 1 fresh: %d at %.4f%% spoiled (by count: 45.4545%%)", inv[1].count, 100 * inv[1].spoil_percent)

    head("An item on a belt (sm-quick spoils in 600 ticks)")
    local line = storage.belts[1].get_transport_line(1)
    local ok = line.insert_at_back({ name = "sm-quick", count = 1, spoil_percent = 0.3 })
    say("put on the belt at 30%% spoiled: %s", tostring(ok))

    head("Production statistics (100 sm-quick put in a chest by script, left to spoil)")
    storage.stats_chest.get_inventory(defines.inventory.chest).insert({ name = "sm-quick", count = 100 })
    stats_line("before")

    game.forces.player.add_research("sm-tech")
    lab_fill(0)
  end
  if t > FEED then read_crafts() end

  if t == FEED + 120 or t == FEED + 500 then
    local found = {}
    for _, belt in ipairs(storage.belts) do
      for i = 1, 2 do
        for _, d in ipairs(belt.get_transport_line(i).get_detailed_contents()) do
          found[#found + 1] = string.format("%s at %.2f%% spoiled (spoil_tick %d, now %d)", d.stack.name, 100 * d.stack.spoil_percent, d.stack.spoil_tick, game.tick)
        end
      end
    end
    say("after %d ticks, get_detailed_contents(): %s   [after 120: 50%%; after 500: spoilage]", t - FEED, #found > 0 and table.concat(found, "; ") or "nothing")
  end
  if t == FEED + 800 then
    local inv = storage.stats_chest.get_inventory(defines.inventory.chest)
    stats_line("after they spoiled")
    say("the chest now holds: %s", serpent.line(inv.get_contents()))
  end

  -- the lab: fresh packs, then packs at 50%
  if t == 300 then storage.lab_a = lab_reading() end
  if t == 2100 then
    head("A lab's use of packs by their freshness (a technology of this pack alone)")
    lab_say("fresh packs", storage.lab_a, lab_reading())
    lab_fill(0.5)
  end
  if t == 2400 then storage.lab_a = lab_reading() end
  if t == 4200 then
    lab_say("packs at 50%", storage.lab_a, lab_reading())
    lab_fill(0.8)
  end
  if t == 4500 then storage.lab_a = lab_reading() end
  if t == 6300 then
    lab_say("packs at 80%", storage.lab_a, lab_reading())
    storage.lab.get_inventory(defines.inventory.lab_input).clear()
  end

  fuel_tick(t)
  flow_tick(t)
  if t == END then finish() end
end)
