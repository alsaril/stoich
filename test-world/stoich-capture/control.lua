-- What Stoich's capture reads against what the machines did (test-world/run_headless.sh
-- capture), without a player: machines are built on a lab surface, fed and emptied by script,
-- and read through Stoich's debug interface (scan: the scanner on an area). The report goes
-- to script-output/stoich-capture/report.txt (then done.txt).
--
-- Each cell is one kind of machine in an area of its own. What a burner used is counted in
-- joules (fuel put in, less what is left in the slot and in the fire), so a short run reads
-- it to a fraction of an item.
--
-- The chain is two biochambers with a belt between them: the first makes more mash than
-- the inserters carry, so mash waits in its output. Stoich's capture of it (the debug
-- interface's capture_area: holds, freshness) is set against the stacks themselves.

local SURFACE = "stoich-capture"
local OUT = "stoich-capture/"
local D = "stoich-debug"
local SETUP = 2
local FROM, TO = 36060, 36060 + 6 * 18000 -- after two growth times of a plant, six more
local TOLERANCE = 0.01
local CHAIN_AT = 143760 -- the chain is read here: 2 s after its nutrients were last taken
local CHAIN_AREA = { { 45, 5 }, { 64, 11 } }
local CHAIN_POINTS = 2.5 -- pass: freshness within this many points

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

--- An inserter that takes from one side and gives to the other.
local function inserter(name, x, y, from_x, filter)
  local e = place(name, x, y)
  for _, d in ipairs({ defines.direction.east, defines.direction.west }) do
    e.direction = d
    if math.abs(e.pickup_position.x - from_x) < math.abs(e.drop_position.x - from_x) then break end
  end
  if filter then
    e.use_filters = true
    e.set_filter(1, filter)
  end
  return e
end

--- Two biochambers: yumako into mash, then over a belt, mash into nutrients.
local function chain()
  place("substation", 38, 12)
  place("substation", 54, 12)
  local a = place("biochamber", 48, 8, { recipe = "yumako-processing" })
  local b = place("biochamber", 61, 8, { recipe = "nutrients-from-yumako-mash" })
  inserter("fast-inserter", 50, 8, 49, "yumako-mash")
  for x = 51, 58 do surface().create_entity({ name = "transport-belt", position = { x, 8 }, direction = defines.direction.east, force = "player" }) end
  inserter("fast-inserter", 59, 8, 58)
  local ca = cell("chain: mash", a, { feed = { yumako = 20 }, fuel = "nutrients", take = { "yumako-seed" } })
  local cb = cell("chain: nutrients", b, { fuel = "nutrients", take = { "nutrients" } })
  ca.chain, cb.chain, cb.take_every = true, true, 180
  storage.chain = { a = a, b = b }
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
  chain()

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

  -- a captive biter spawner: eggs of the bioflux it burns
  local ok_spawner, spawner = pcall(place, "captive-biter-spawner", 6, 34)
  if ok_spawner then
    cell("captive biter spawner on bioflux", spawner, { fuel = "bioflux", take = { "biter-egg" } })
  else
    say("captive biter spawner: could not build: %s", tostring(spawner))
  end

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
    for _, name in ipairs((not c.take_every or storage.t % c.take_every == 0) and c.take or {}) do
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

--- The average of what the stacks of an item in an inventory have lost (0 to 1), and how many.
local function stacks_lost(inv, name)
  local n, lost = 0, 0
  for i = 1, #inv do
    local s = inv[i]
    if s.valid_for_read and s.name == name then
      n = n + s.count
      lost = lost + s.count * s.spoil_percent
    end
  end
  return n > 0 and lost / n or nil, n
end

local function points(label, game_lost, stoich_lost)
  if not (game_lost and stoich_lost) then
    say("  %-44s the game %s   Stoich %s   NOT READ", label, tostring(game_lost), tostring(stoich_lost))
    storage.failed = (storage.failed or 0) + 1
    return
  end
  local off = 100 * (stoich_lost - game_lost)
  local ok = math.abs(off) <= CHAIN_POINTS
  if not ok then storage.failed = (storage.failed or 0) + 1 end
  say("  %-44s the game %6.2f%%   Stoich %6.2f%%   %+5.2f points  %s", label, 100 * (1 - game_lost), 100 * (1 - stoich_lost), -off, ok and "ok" or "OFF")
end

--- The chain as Stoich captures it, against its stacks.
local function chain_check()
  local a, b = storage.chain.a, storage.chain.b
  local chain_report = {}
  local report = storage.report
  storage.report = chain_report
  say("")
  say("== the chain: yumako -> mash -> belt -> nutrients (freshness; pass: within %g points)", CHAIN_POINTS)
  local MASH, NUTRIENTS, YUMAKO = "item/yumako-mash", "item/nutrients", "item/yumako"
  -- (the chambers burn nutrients the script gives them: not the block's own)
  local f = remote.call(D, "capture_area", SURFACE, CHAIN_AREA, { NUTRIENTS })
  for _, line in ipairs(f.lines) do
    say("  captured: %s %s on %s x%s", line.kind, tostring(line.recipe), tostring(line.machine), tostring(line.count))
  end
  say("  balance: %s", f.result.status)
  local read = f.read or { stock = {}, used = {}, made = {} }
  for _, key in ipairs({ YUMAKO, MASH, NUTRIENTS }) do
    say("  %-18s here %5s   read %s where made, %s where used   held %s s", key:sub(6), tostring(read.stock[key]),
      read.made[key] and string.format("%.2f%%", 100 * (1 - read.made[key])) or "-",
      read.used[key] and string.format("%.2f%%", 100 * (1 - read.used[key])) or "-", tostring(f.holds and f.holds[key] or 0))
  end
  -- the stacks themselves
  local mash_in = stacks_lost(b.get_inventory(defines.inventory.crafter_input), "yumako-mash")
  local mash_out = stacks_lost(a.get_output_inventory(), "yumako-mash")
  local nutrients_out, n = stacks_lost(b.get_output_inventory(), "nutrients")
  local fresh = f.result.fresh or {}
  say("  spoil_percent as the game gives it: mash in the taker's slot %s", tostring(mash_in))
  points("mash where the first chamber makes it", mash_out, read.made[MASH])
  points("mash where the second chamber uses it", mash_in, fresh[MASH] and fresh[MASH].lost)
  -- nutrients start as fresh as the mash they are made of, less their craft's own time
  local recipe = b.get_recipe()
  local craft = recipe.energy / b.crafting_speed
  local planned = fresh[MASH] and (fresh[MASH].lost + craft / (prototypes.item.nutrients.get_spoil_ticks() / 60))
  points(string.format("nutrients as made (%d in the slot)", n or 0), nutrients_out, planned)
  -- what the belt's stock would say at the built counts
  local line_mash
  for _, line in ipairs(f.lines) do
    if (line.flow[MASH] or 0) > 0 then line_mash = line end
  end
  if line_mash and read.stock[MASH] then
    say("  mash: %d here / %.2f a second the chambers could make = %.1f s; read at the machines: %s s", read.stock[MASH], line_mash.flow[MASH] * line_mash.count,
      read.stock[MASH] / (line_mash.flow[MASH] * line_mash.count), tostring(f.holds and f.holds[MASH]))
  end
  storage.chain_report = chain_report
  storage.report = report
end

--- What this game's prototypes say of freshness (what Stoich reads of them).
local function prototypes_report()
  local always, spoiled, weights = {}, {}, {}
  for name, r in pairs(prototypes.recipe) do
    if not r.hidden then
      for _, p in ipairs(r.products) do
        if p.type == "item" and prototypes.item[p.name].get_spoil_ticks() > 0 then
          if p.always_fresh or p.reset_freshness_on_craft then always[#always + 1] = name end
          if (p.percent_spoiled or 0) > 0 then spoiled[#spoiled + 1] = string.format("%s (%s %g)", name, p.name, p.percent_spoiled) end
        end
      end
      for _, i in ipairs(r.ingredients) do
        -- (every ingredient that spoils has one: 1 means by count)
        if i.spoil_weight and i.spoil_weight ~= 1 then weights[#weights + 1] = string.format("%s (%s %g)", name, i.name, i.spoil_weight) end
      end
    end
  end
  table.sort(always) table.sort(spoiled) table.sort(weights)
  local packs = {}
  for _, lab in pairs(prototypes.get_entity_filtered({ { filter = "type", type = "lab" } })) do
    for _, name in pairs(lab.lab_inputs or {}) do
      local item = prototypes.item[name]
      if item.get_spoil_ticks() > 0 then packs[name] = item.lab_ignores_spoil_percent and "ignored by labs" or "used by freshness" end
    end
  end
  say("")
  say("== what the prototypes say of freshness")
  say("  recipes whose product is fresh whatever goes in: %s", #always > 0 and table.concat(always, ", ") or "none")
  say("  recipes whose product is made partly spoiled: %s", #spoiled > 0 and table.concat(spoiled, ", ") or "none")
  say("  ingredients whose weight in the average isn't 1: %s", #weights > 0 and table.concat(weights, ", ") or "none")
  for name, how in pairs(packs) do say("  science pack that spoils: %s, %s", name, how) end
end

local function finish()
  local seconds = (TO - FROM) / 60
  say("Stoich's capture against the machines, over %d s (pass: within %g%%)", seconds, TOLERANCE * 100)
  for _, c in ipairs(storage.cells) do
   if not c.chain then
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
  end
  for _, line in ipairs(storage.chain_report or { "", "== the chain: NOT READ" }) do say("%s", line) end
  if not storage.chain_report then storage.failed = (storage.failed or 0) + 1 end
  prototypes_report()
  say("")
  say(storage.failed and ("FAILED: " .. storage.failed .. " off") or "ALL WITHIN TOLERANCE")
end

script.on_event(defines.events.on_tick, function()
  storage.t = (storage.t or 0) + 1
  local t = storage.t
  local ok, err = pcall(function()
    if t == SETUP then setup() end
    if t == CHAIN_AT then chain_check() end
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
