-- What Stoich's capture reads against what the machines did (test-world/run_headless.sh
-- capture), without a player: machines are built on a lab surface, fed and emptied by script,
-- and read through Stoich's debug interface (scan: the scanner on an area). The report goes
-- to script-output/stoich-capture/report.txt (then done.txt).
--
-- Each cell is one kind of machine in an area of its own. What a burner used is counted in
-- joules (fuel put in, less what is left in the slot and in the fire), so a short run reads
-- it to a fraction of an item.

local SURFACE = "stoich-capture"
local OUT = "stoich-capture/"
local D = "stoich-debug"
local SETUP = 2
local FROM, TO = 36060, 36060 + 6 * 18000 -- after two growth times of a plant, six more
local TOLERANCE = 0.01

local function surface() return game.surfaces[SURFACE] end
local function say(fmt, ...) storage.report[#storage.report + 1] = select("#", ...) > 0 and string.format(fmt, ...) or fmt end

local function place(name, x, y, opts)
  opts = opts or {}
  local e = surface().create_entity({ name = name, position = { x, y }, force = "player", create_build_effect_smoke = false })
  if not e then error("could not place " .. name .. " at " .. x .. "," .. y) end
  if opts.recipe then e.set_recipe(opts.recipe) end
  for _, m in ipairs(opts.modules or {}) do e.get_module_inventory().insert({ name = m, count = 1 }) end
  return e
end

--- A machine in a cell: what to keep in it, what to take out of it.
--- feed: { [item] = count kept in it }; fuel: the item kept in its burner; take: items
--- taken out and counted.
local function cell(name, e, opts)
  local c = { name = name, entity = e, feed = opts.feed or {}, fuel = opts.fuel, take = opts.take or {}, taken = {}, fuel_in = 0,
    area = { { e.position.x - 2.4, e.position.y - 2.4 }, { e.position.x + 2.4, e.position.y + 2.4 } }, expect = opts.expect }
  storage.cells[#storage.cells + 1] = c
  return c
end

local function setup()
  storage.report, storage.cells = {}, {}
  local s = game.create_surface(SURFACE)
  s.generate_with_lab_tiles = true
  s.always_day = true
  s.request_to_generate_chunks({ 40, 40 }, 6)
  s.force_generate_chunk_requests()
  local force = game.forces.player
  for _, name in ipairs({ "yumako-processing", "nutrients-from-yumako-mash", "iron-plate" }) do
    if force.recipes[name] then force.recipes[name].enabled = true end
  end
  -- power for the beacons and the tower (the substation takes one of the tower's squares)
  place("electric-energy-interface", 20, 8)
  place("substation", 20, 12)
  place("substation", 30, 24)
  place("substation", 38, 35)

  -- burners
  cell("stone furnace on coal", place("stone-furnace", 4, 4), { feed = { ["iron-ore"] = 20 }, fuel = "coal", take = { "iron-plate" } })
  cell("stone furnace on wood", place("stone-furnace", 12, 4), { feed = { ["iron-ore"] = 20 }, fuel = "wood", take = { "iron-plate" } })
  cell("biochamber on nutrients", place("biochamber", 4, 12, { recipe = "yumako-processing" }),
    { feed = { yumako = 20 }, fuel = "nutrients", take = { "yumako-mash", "yumako-seed" } })
  cell("biochamber, two efficiency modules", place("biochamber", 12, 12, { recipe = "yumako-processing", modules = { "efficiency-module", "efficiency-module" } }),
    { feed = { yumako = 20 }, fuel = "nutrients", take = { "yumako-mash", "yumako-seed" } })
  cell("biochamber, speed modules and beacons",
    place("biochamber", 4, 22, { recipe = "yumako-processing", modules = { "speed-module-3", "speed-module-3", "speed-module-3", "speed-module-3" } }),
    { feed = { yumako = 40 }, fuel = "nutrients", take = { "yumako-mash", "yumako-seed" } })
  for _, x in ipairs({ 0, 8 }) do
    place("beacon", x, 22, { modules = { "speed-module-3", "speed-module-3" } })
  end
  for dx = -2, 2 do
    for dy = -2, 2 do s.create_entity({ name = "iron-ore", position = { 12 + dx, 22 + dy }, amount = 1000000 }) end
  end
  local drill = place("burner-mining-drill", 12, 22)
  cell("burner mining drill on coal", drill, { fuel = "coal", take = {} })
  storage.drill_chest = place("steel-chest", drill.drop_position.x, drill.drop_position.y)

  -- an agricultural tower on yumako soil: every square in its reach
  local tiles = {}
  for x = 26, 50 do
    for y = 28, 52 do tiles[#tiles + 1] = { name = "natural-yumako-soil", position = { x, y } } end
  end
  s.set_tiles(tiles)
  local ok, tower = pcall(place, "agricultural-tower", 38, 40)
  if ok then
    local c = cell("agricultural tower, yumako", tower, { feed = { ["yumako-seed"] = 20 }, take = { "yumako" } })
    c.area = { { 36, 38 }, { 40, 42 } }
  else
    say("agricultural tower: could not build: %s", tostring(tower))
  end
end

local function joules(c)
  local burner = c.entity.burner
  local item = prototypes.item[c.fuel]
  return burner.inventory.get_item_count(c.fuel) * item.fuel_value + burner.remaining_burning_fuel
end

--- Keep every cell fed and emptied.
local function tend(counting)
  for _, c in ipairs(storage.cells) do
    local e = c.entity
    for name, keep in pairs(c.feed) do
      local have = e.get_item_count(name)
      if have < keep then e.insert({ name = name, count = keep - have }) end
    end
    if c.fuel then
      local inv = e.burner.inventory
      local have = inv.get_item_count(c.fuel)
      if have < 3 then
        local n = inv.insert({ name = c.fuel, count = 3 - have })
        if counting then c.fuel_in = c.fuel_in + n * prototypes.item[c.fuel].fuel_value end
      end
      -- (what spoiled in the slot would block it)
      for _, x in ipairs(inv.get_contents()) do
        if x.name ~= c.fuel then inv.remove({ name = x.name, count = x.count }) end
      end
    end
    local out = e.get_output_inventory()
    for _, name in ipairs(c.take) do
      local n = out and out.get_item_count(name) or 0
      if n > 0 then
        out.remove({ name = name, count = n })
        if counting then c.taken[name] = (c.taken[name] or 0) + n end
      end
    end
    local trash = e.get_inventory(defines.inventory.crafter_trash)
    if trash then trash.clear() end
  end
  if storage.drill_chest and storage.drill_chest.valid then
    local inv = storage.drill_chest.get_inventory(defines.inventory.chest)
    local n = inv.get_item_count("iron-ore")
    inv.clear()
    if counting then storage.drill_ore = (storage.drill_ore or 0) + n end
  end
end

--- @param rolled number? seconds counted, for a product that comes by chance: within 4
---   standard deviations of the count expected (a rare one: its square root)
local function compare(label, measured, planned, rolled)
  local off = planned ~= 0 and (measured - planned) / math.abs(planned) or (measured == 0 and 0 or 1)
  local tolerance = TOLERANCE
  if rolled and planned > 0 then tolerance = math.max(tolerance, 4 / math.sqrt(planned * rolled)) end
  local ok = math.abs(off) <= tolerance
  if not ok then storage.failed = (storage.failed or 0) + 1 end
  say("  %-34s the game %10.5f/s   Stoich %10.5f/s   %+6.2f%%  %s%s", label, measured, planned, off * 100, ok and "ok" or "OFF",
    rolled and string.format(" (by chance: within %.1f%%)", tolerance * 100) or "")
end

-- products that come by chance (2% of a yumako is a seed)
local ROLLED = { ["yumako-seed"] = true }

local function finish()
  local seconds = (TO - FROM) / 60
  say("Stoich's capture against the machines, over %d s (pass: within %g%%)", seconds, TOLERANCE * 100)
  for _, c in ipairs(storage.cells) do
    say("")
    say("== " .. c.name)
    local scan = remote.call(D, "scan", SURFACE, c.area)
    local line
    for _, l in ipairs(scan.lines) do
      if not l.idle then line = l end
    end
    if not line then
      local e = c.entity
      local status = "?"
      for k, v in pairs(defines.entity_status) do if v == e.status then status = k end end
      say("  nothing captured (%d lines); status %s", #scan.lines, status)
      storage.failed = (storage.failed or 0) + 1
    else
      say("  captured: %s %s on %s x%s%s", line.kind, tostring(line.recipe or line.resource), tostring(line.machine), tostring(line.count),
        line.plants and (", " .. line.plants .. " plants") or "")
      if c.fuel then
        local used = c.fuel_in + c.fuel_start - joules(c)
        compare(c.fuel .. " burnt", used / prototypes.item[c.fuel].fuel_value / seconds, -(line.flow["item/" .. c.fuel] or 0))
      end
      for _, name in ipairs(c.take) do compare(name, (c.taken[name] or 0) / seconds, line.flow["item/" .. name] or 0, ROLLED[name] and seconds) end
      if c.name:find("drill") then compare("iron-ore", (storage.drill_ore or 0) / seconds, line.flow["item/iron-ore"] or 0) end
      if line.kind == "plant" then compare("yumako-seed planted", (c.seeds_start - c.entity.get_item_count("yumako-seed") + (c.seeds_in or 0)) / seconds, -(line.flow["item/yumako-seed"] or 0)) end
    end
  end
  say("")
  say(storage.failed and ("FAILED: " .. storage.failed .. " off") or "ALL WITHIN TOLERANCE")
end

script.on_event(defines.events.on_tick, function()
  storage.t = (storage.t or 0) + 1
  local t = storage.t
  local ok, err = pcall(function()
    if t == SETUP then setup() end
    if t > SETUP and t <= TO and t % 60 == 0 then
      -- seeds put in during the window count as planted
      local before = {}
      for i, c in ipairs(storage.cells) do before[i] = c.entity.get_item_count("yumako-seed") end
      tend(t > FROM)
      for i, c in ipairs(storage.cells) do
        if t > FROM and c.feed["yumako-seed"] then c.seeds_in = (c.seeds_in or 0) + c.entity.get_item_count("yumako-seed") - before[i] end
      end
      if t == FROM then
        for _, c in ipairs(storage.cells) do
          if c.fuel then c.fuel_start = joules(c) end
          c.seeds_start = c.entity.get_item_count("yumako-seed")
        end
      end
    end
    if t == TO + 1 then
      finish()
      helpers.write_file(OUT .. "report.txt", table.concat(storage.report, "\n") .. "\n")
      helpers.write_file(OUT .. "done.txt", storage.failed and "failed\n" or "done\n")
    end
  end)
  if not ok and not storage.crashed then
    storage.crashed = true
    storage.report = storage.report or {}
    say("ERROR at tick %d: %s", t, tostring(err))
    helpers.write_file(OUT .. "report.txt", table.concat(storage.report, "\n") .. "\n")
    helpers.write_file(OUT .. "done.txt", "failed\n")
  end
end)
