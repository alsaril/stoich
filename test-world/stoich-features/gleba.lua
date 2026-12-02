-- The Gleba part of the features check (0.6): what spoils. Two lab surfaces, each its own
-- plan:
--
--   stoich-seeds   one biochamber that mashes yumako. A plan that wants its seeds has mash
--                  left over: the fix reads "Let it spoil", the Void's row leaves spoilage.
--   stoich-gleba   an agricultural tower with its trees, and two biochambers with a belt
--                  between them (yumako -> mash -> nutrients; the yumako they are given is
--                  a third spoiled already). Captured, then: science by the recipe dialog,
--                  a research sink that is on the way for five minutes, an import that
--                  arrives at 70%, and a hold too long for the mash.
--
-- gleba.build and gleba.feed are the world (the scenario's on_init and on_tick);
-- gleba.steps(h) is the driver's steps, on the driver's own helpers.

local gleba = {}

gleba.SURFACE = "stoich-gleba"
gleba.SEEDS = "stoich-seeds"

-- where things are
gleba.TOWER = { x = 0, y = 0 }
gleba.CHAIN = { x = 30, y = 0 } -- the first chamber; the second is 13 to its right
gleba.CHAIN_LENGTH = 13
gleba.LONE = { x = 0, y = 0 } -- the lone chamber of stoich-seeds
-- how much of the yumako the chain is given has spoiled
gleba.YUMAKO_SPOILED = 0.3

local function box(l, t, r, b) return { left_top = { x = l, y = t }, right_bottom = { x = r, y = b } } end

--- What the capture tool is dragged over, by zone.
gleba.zones = {
  seeds = { surface = gleba.SEEDS, area = box(-3, -3, 3, 3) },
  farm = { surface = gleba.SURFACE, area = box(-2, -2, 2, 2) },
  chain = { surface = gleba.SURFACE, area = box(27, -3, 46, 3) },
}

-- World ---------------------------------------------------------------------------------------------

--- An inserter that takes from the side `from_x` is on.
local function inserter(surface, x, y, from_x, filter)
  local e = surface.create_entity({ name = "fast-inserter", position = { x, y }, force = "player", create_build_effect_smoke = false })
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

--- Build both surfaces.
--- @param tools table the scenario's own helpers: clear(surface, l, t, r, b),
---   place(surface, name, x, y, opts), power(surface, x, y)
function gleba.build(tools)
  local function lab_surface(name, width, height)
    local s = game.create_surface(name, { width = width, height = height, default_enable_all_autoplace_controls = false,
      autoplace_settings = { entity = { treat_missing_as_default = false, settings = {} } } })
    s.always_day = true
    return s
  end
  local world = {}

  -- one chamber, alone
  local seeds = lab_surface(gleba.SEEDS, 64, 64)
  tools.clear(seeds, -12, -12, 12, 12)
  tools.power(seeds, gleba.LONE.x, gleba.LONE.y)
  world.lone = tools.place(seeds, "biochamber", gleba.LONE.x, gleba.LONE.y, { recipe = "yumako-processing" })

  local s = lab_surface(gleba.SURFACE, 192, 96)
  tools.clear(s, -14, -14, 50, 14)
  -- the farm: soil under everything the tower reaches, a tree on every square it has
  local T = gleba.TOWER
  local tiles = {}
  for x = T.x - 12, T.x + 12 do
    for y = T.y - 12, T.y + 12 do tiles[#tiles + 1] = { name = "natural-yumako-soil", position = { x, y } } end
  end
  s.set_tiles(tiles)
  tools.power(s, T.x, T.y)
  local tower = tools.place(s, "agricultural-tower", T.x, T.y)
  local at = tower.position
  local reach = tower.prototype.agricultural_tower_radius or 3
  local grid = tower.prototype.growth_grid_tile_size or 3
  for dx = -reach, reach do
    for dy = -reach, reach do
      local position = { at.x + dx * grid, at.y + dy * grid }
      if not (dx == 0 and dy == 0) and s.can_place_entity({ name = "yumako-tree", position = position, force = "player" }) then
        s.create_entity({ name = "yumako-tree", position = position, force = "player", create_build_effect_smoke = false })
      end
    end
  end
  world.tower = tower

  -- the chain: mash, eight belts, nutrients
  local C = gleba.CHAIN
  tools.power(s, C.x + 6, C.y)
  world.first = tools.place(s, "biochamber", C.x, C.y, { recipe = "yumako-processing" })
  world.second = tools.place(s, "biochamber", C.x + gleba.CHAIN_LENGTH, C.y, { recipe = "nutrients-from-yumako-mash" })
  inserter(s, C.x + 2, C.y, C.x + 1, "yumako-mash")
  for x = C.x + 3, C.x + gleba.CHAIN_LENGTH - 3 do
    s.create_entity({ name = "transport-belt", position = { x, C.y }, direction = defines.direction.east, force = "player", create_build_effect_smoke = false })
  end
  inserter(s, C.x + gleba.CHAIN_LENGTH - 2, C.y, C.x + gleba.CHAIN_LENGTH - 3)
  storage.gleba = world
end

local function keep(e, name, n, spoiled)
  local have = e.get_item_count(name)
  if have < n then e.insert({ name = name, count = n - have, spoil_percent = spoiled }) end
end

-- three nutrients in the burner, and nothing that has spoiled there
local function fuel(e)
  local inv = e.burner and e.burner.inventory
  if not inv then return end
  local have = inv.get_item_count("nutrients")
  if have < 3 then inv.insert({ name = "nutrients", count = 3 - have }) end
  for _, x in ipairs(inv.get_contents()) do
    if x.name ~= "nutrients" then inv.remove({ name = x.name, count = x.count }) end
  end
end

local function take(e, names)
  local out = e.get_output_inventory()
  for _, name in ipairs(names) do
    local n = out and out.get_item_count(name) or 0
    if n > 0 then out.remove({ name = name, count = n }) end
  end
  local trash = e.get_inventory(defines.inventory.crafter_trash)
  if trash then trash.clear() end
end

--- Every tick: the machines fed, their products taken away.
function gleba.feed(tick)
  local w = storage.gleba
  if not w then return end
  if w.lone.valid then
    keep(w.lone, "yumako", 20)
    fuel(w.lone)
    take(w.lone, { "yumako-mash", "yumako-seed" })
  end
  if w.tower.valid then
    keep(w.tower, "yumako-seed", 10)
    take(w.tower, { "yumako" })
  end
  if w.first.valid and w.second.valid then
    keep(w.first, "yumako", 20, gleba.YUMAKO_SPOILED)
    fuel(w.first)
    take(w.first, { "yumako-seed" }) -- (the mash leaves by the inserter)
    fuel(w.second)
    -- nutrients wait in the second chamber's output, as they would for an inserter
    if tick % 180 == 0 then take(w.second, { "nutrients" }) end
  end
end

-- Steps -------------------------------------------------------------------------------------------------

local MASH, YUMAKO, NUTRIENTS, SEED = "item/yumako-mash", "item/yumako", "item/nutrients", "item/yumako-seed"
local SPOILAGE, BIOFLUX, EGG, PACK = "item/spoilage", "item/bioflux", "item/pentapod-egg", "item/agricultural-science-pack"

--- The driver's steps.
--- @param h table the driver's helpers: act(action, match, value) -> pressed?, shot(name),
---   check(ok, what), note(text), draft(), dialog(), open_plan(), open(what) (a child
---   window: "statistics"), go(surface name) (the player there, windows closed),
---   capture(area), plan_status(key) -> "STATUS [problems]", plan_result(key),
---   factories(key) -> { [id] = factory }
--- @return function[] run in order, a few ticks apart; a screenshot ends its step
function gleba.steps(h)
  local act, shot, check, note = h.act, h.shot, h.check, h.note
  local steps = {}
  local function step(fn) steps[#steps + 1] = fn end

  local function factory() return h.draft() and h.draft().factory end
  local function status() return factory() and factory().result and factory().result.status end
  local function line_where(test)
    for _, line in ipairs(factory() and factory().lines or {}) do
      if not line.idle and test(line) then return line end
    end
  end
  local function row_index(key)
    for i, row in ipairs(factory() and factory().sink_items or {}) do
      if row.key == key then return i end
    end
  end
  local function seconds(v) return v and string.format("%.1f s", v) or "-" end
  local function percent(lost) return lost and string.format("%.1f%%", 100 * (1 - lost)) or "?" end
  local function holds_note()
    local f = factory()
    local parts = {}
    for _, key in ipairs({ YUMAKO, MASH, NUTRIENTS }) do
      local fresh = f.result.fresh and f.result.fresh[key]
      local read = f.read and f.read.used[key]
      parts[#parts + 1] = string.format("%s held %s, fresh here %s%s", key:sub(6), seconds(f.holds and f.holds[key]), percent(fresh and fresh.lost),
        read and (", read where used " .. percent(read)) or "")
    end
    note("  " .. table.concat(parts, "; "))
  end
  local function boundary(key, kind)
    for _, f in pairs(h.factories(key)) do
      if f.kind == kind then return f end
    end
  end
  local function boundary_row(key, kind, item)
    local f = boundary(key, kind)
    for _, row in ipairs(f and f.sink_items or {}) do
      if row.key == item then return row end
    end
  end
  local function factory_named(key, name)
    for id, f in pairs(h.factories(key)) do
      if f.name == name then return id end
    end
  end
  -- press the plan's fixes until it closes: what is left over to the Void, what is short
  -- from the Import
  local function close(key)
    local pressed = {}
    for _ = 1, 10 do
      if not h.plan_status(key):find("^CONFLICT") then break end
      if act("problem_boundary", { mode = "plan", kind = "void" }) then pressed[#pressed + 1] = "void"
      elseif act("problem_boundary", { mode = "plan", kind = "import" }) then pressed[#pressed + 1] = "import"
      else break end
    end
    note("  fixes pressed: " .. table.concat(pressed, ", "))
    local rows = {}
    for _, kind in ipairs({ "void", "import" }) do
      local f = boundary(key, kind)
      for _, row in ipairs(f and f.sink_items or {}) do rows[#rows + 1] = kind .. " " .. tostring(row.key) .. (row.burnt and " (burnt)" or "") end
    end
    note("  rows: " .. table.concat(rows, "; "))
    local now = h.plan_status(key)
    note("  plan " .. key .. ": " .. now)
    check(now:find("^EXACT") ~= nil, "the plan closes")
  end

  -- Seeds: what is left over spoils ----------------------------------------------------------
  local S = gleba.SEEDS
  step(function() h.go(S) end)
  step(function()
    h.capture(gleba.zones.seeds.area)
    local d = h.draft()
    check(d and d.plan == S, "the lone chamber's capture belongs to its surface's plan")
    local line = line_where(function(l) return l.recipe == "yumako-processing" end)
    check(line ~= nil, "captured the lone biochamber")
    check(line and (line.flow[NUTRIENTS] or 0) < 0, "it burns nutrients (" .. tostring(line and line.flow[NUTRIENTS]) .. "/s)")
    check(line and (line.flow[MASH] or 0) > 0 and (line.flow[SEED] or 0) > 0, "and makes mash and seeds")
    act("editor_name", {}, "Yumako processing")
  end)
  step(function() shot("g01-editor-processing") end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    act("fac_new_sink")
  end)
  step(function() act("row_signal", { mode = "sink", i = 1 }, { type = "item", name = "yumako-seed" }) end)
  step(function() act("row_rate", { mode = "sink", i = 1 }, 6) end)
  step(function() act("editor_name", {}, "Seeds") end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    local r = h.plan_result(S)
    note("  seeds plan: " .. h.plan_status(S))
    local fixes, mash = {}, false
    for _, fix in ipairs(r and r.fixes or {}) do
      -- (a fix's rate: above 0 is left over, below 0 is short)
      fixes[#fixes + 1] = string.format("%s %+.3f/s", tostring(fix.item), fix.rate or 0)
      if fix.item == MASH and (fix.rate or 0) > 0 then mash = true end
    end
    note("  fixes: " .. table.concat(fixes, "; "))
    check(r and r.status == "CONFLICT" and mash, "mash is left over: its fix is the Void (the button reads Let it spoil)")
    shot("g02-plan-let-it-spoil")
  end)
  step(function()
    close(S)
    local mash, spoilage = boundary_row(S, "void", MASH), boundary_row(S, "void", SPOILAGE)
    check(mash ~= nil and not mash.burnt, "the Void's mash row spoils")
    check(spoilage ~= nil, "and its spoilage needed a row of its own")
    shot("g03-plan-spoils-closed")
  end)
  step(function() act("fac_boundary", { kind = "void" }) end)
  step(function() shot("g04-void-spoils") end)
  step(function()
    local i = row_index(MASH)
    check(i ~= nil and act("row_burnt", { mode = "boundary", i = i }, true), "Burnt on the mash row")
    local row = factory() and factory().sink_items[i or 0]
    check(row and row.burnt == true, "the row is burnt")
    shot("g05-void-burnt")
  end)
  -- back to spoiling, and an item that hatches
  step(function()
    act("row_burnt", { mode = "boundary", i = row_index(MASH) }, false)
    act("row_add", { mode = "boundary" })
  end)
  step(function()
    act("row_signal", { mode = "boundary", i = #factory().sink_items }, { type = "item", name = "pentapod-egg" })
    check(row_index(EGG) ~= nil, "an egg row")
    shot("g06-void-hatches")
  end)
  step(function()
    act("row_delete", { mode = "boundary", i = row_index(EGG) })
    act("editor_save")
  end)
  step(function()
    h.open_plan()
    check(h.plan_status(S):find("^EXACT") ~= nil, "the seeds plan is closed as before (" .. h.plan_status(S) .. ")")
  end)

  -- Gleba: captures -------------------------------------------------------------------------
  local G = gleba.SURFACE
  step(function() h.go(G) end)
  step(function()
    h.capture(gleba.zones.farm.area)
    local d = h.draft()
    check(d and d.plan == G, "the farm's capture belongs to its surface's plan")
    local line = line_where(function(l) return l.kind == "plant" end)
    check(line ~= nil and (line.plants or 0) > 0, "the tower with its trees (" .. tostring(line and line.plants) .. ")")
    if line then note("  farm: " .. serpent.line(line.flow)) end
    act("editor_name", {}, "Yumako farm")
  end)
  step(function() shot("g07-editor-farm") end)
  step(function() act("editor_save") end)
  step(function()
    h.capture(gleba.zones.chain.area)
    check(line_where(function(l) return l.recipe == "yumako-processing" end) ~= nil, "captured the chain's first chamber")
    check(line_where(function(l) return l.recipe == "nutrients-from-yumako-mash" end) ~= nil, "and its second")
    -- the chambers burn nutrients and one makes them: as captured that can't balance
    note("  the chain as captured: " .. tostring(status()))
    shot("g08-editor-chain-captured")
  end)
  step(function()
    if status() ~= "EXACT" then act("editor_external", { item = NUTRIENTS }, true) end
    check(status() == "EXACT", "with nutrients external the chain balances (" .. tostring(status()) .. ")")
    local f = factory()
    check(f.holds and (f.holds[MASH] or 0) > 0, "the capture read how long the mash is held")
    check(f.read and f.read.used[YUMAKO] and f.read.used[YUMAKO] > 0.2, "and the yumako where it is used: " .. percent(f.read and f.read.used[YUMAKO]))
    holds_note()
    shot("g09-editor-chain-held-fresh")
  end)
  -- the yumako was read a third spoiled, the plan has it fresh: the + takes the difference
  step(function()
    local before = factory().holds[YUMAKO] or 0
    check(act("editor_hold_gap", { item = YUMAKO }), "a + where the yumako was read less fresh than planned")
    local after = factory().holds[YUMAKO] or 0
    check(after > before + 60, "it adds the time that explains it (" .. seconds(before) .. " -> " .. seconds(after) .. ")")
    holds_note()
    shot("g10-editor-chain-gap")
  end)
  step(function()
    act("editor_hold", { item = NUTRIENTS }, 20)
    check(factory().holds[NUTRIENTS] == 20, "a hold typed")
    act("editor_name", {}, "Mash and nutrients")
  end)
  step(function() act("editor_save") end)

  -- Gleba: the recipe dialog ------------------------------------------------------------------
  step(function()
    h.open_plan()
    act("fac_new_recipe")
  end)
  step(function()
    act("dlg_item", {}, "yumako")
    local dlg = h.dialog()
    check(dlg and dlg.plant == "yumako-tree", "yumako: its tree first (" .. tostring(dlg and dlg.plant) .. ")")
    shot("g11-dialog-grown")
  end)
  step(function()
    act("dlg_item", {}, "iron-ore")
    local dlg = h.dialog()
    local at
    for i, name in ipairs(dlg and dlg.spoiling or {}) do
      if name == "iron-bacteria" then at = #dlg.grown.makes + #dlg.recipes + i end
    end
    check(at ~= nil, "iron ore: bacteria left to spoil is offered")
    if at then act("dlg_recipe_pick", {}, at) end
    dlg = h.dialog()
    check(dlg and dlg.spoil == "iron-bacteria", "and picked")
    act("dlg_num", { field = "count" }, 4)
    shot("g12-dialog-spoils")
  end)
  step(function()
    act("dlg_recipe_ok")
    local line = line_where(function(l) return l.kind == "spoil" end)
    check(line ~= nil and line.count == 4, "a line of four chests")
    check(line and (line.flow["item/iron-ore"] or 0) > 0 and (line.flow["item/iron-bacteria"] or 0) < 0, "bacteria in, ore out")
    shot("g13-editor-spoil-line")
  end)
  step(function() act("editor_cancel") end)
  -- science, in a biochamber that burns nutrients
  step(function()
    h.open_plan()
    act("fac_new_recipe")
  end)
  step(function()
    act("dlg_item", {}, "agricultural-science-pack")
    -- (an item that can be recycled lists its recycling first)
    local dlg = h.dialog()
    for i, name in ipairs(dlg and dlg.recipes or {}) do
      if name == "agricultural-science-pack" then act("dlg_recipe_pick", {}, #dlg.grown.makes + i) end
    end
    dlg = h.dialog()
    check(dlg and dlg.recipe == "agricultural-science-pack", "the science recipe (" .. tostring(dlg and dlg.recipe) .. ")")
    note("  machines: " .. table.concat(dlg and dlg.machines or {}, ", ") .. "; fuel " .. tostring(dlg and dlg.fuel))
    check(dlg and dlg.fuel == "nutrients", "the dialog picks the chamber's fuel")
    shot("g14-dialog-fuel")
  end)
  step(function()
    act("dlg_recipe_ok")
    local line = line_where(function(l) return l.recipe == "agricultural-science-pack" end)
    check(line and (line.flow[NUTRIENTS] or 0) < 0, "the line burns nutrients")
    -- not built: what it holds is typed
    act("editor_hold", { item = BIOFLUX }, 600)
    check(factory().holds and factory().holds[BIOFLUX] == 600, "bioflux held ten minutes")
    shot("g15-editor-science")
  end)
  step(function() act("editor_save") end)

  -- Gleba: research, on its way ---------------------------------------------------------------
  step(function()
    h.open_plan()
    act("fac_new_sink")
  end)
  step(function() act("row_signal", { mode = "sink", i = 1 }, { type = "item", name = "agricultural-science-pack" }) end)
  step(function() act("row_rate", { mode = "sink", i = 1 }, 60) end)
  step(function()
    act("editor_name", {}, "Research")
    shot("g16-sink-research")
  end)
  step(function()
    check(act("row_value", { mode = "sink", i = 1, field = "transit" }, 300), "seconds on the way")
    local row = factory().sink_items[1]
    check(row.transit == 300 and row.lab ~= false, "five minutes to the labs, used as research")
    shot("g17-sink-on-the-way")
  end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    note("  gleba plan: " .. h.plan_status(G))
    shot("g18-plan-fixes")
  end)
  step(function()
    close(G)
    check(boundary_row(G, "import", BIOFLUX) ~= nil, "bioflux is imported")
    shot("g19-plan-closed")
  end)
  step(function() act("fac_boundary", { kind = "import" }) end)
  step(function()
    local i = row_index(BIOFLUX)
    check(i ~= nil and act("row_value", { mode = "boundary", i = i, field = "fresh" }, 70), "the bioflux arrives at 70%")
    local row = factory() and factory().sink_items[i or 0]
    check(row and row.fresh == 70, "kept on its row")
    shot("g20-import-arrives-at")
  end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    local r = h.plan_result(G)
    note("  gleba plan: " .. h.plan_status(G))
    local pack = r and r.fresh and r.fresh[PACK]
    check(pack ~= nil, "the plan knows how fresh the science is: " .. percent(pack and pack.lost))
    local factor
    for _, by_key in pairs(r and r.labs or {}) do
      if by_key[PACK] then factor = by_key[PACK].factor end
    end
    check(factor and factor > 1, "the labs take more packs than the research rate (x" .. tostring(factor and string.format("%.3f", factor)) .. ")")
    local bioflux = r and r.fresh and r.fresh[BIOFLUX]
    check(bioflux and math.abs(bioflux.lost - 0.3) < 1e-6, "the imported bioflux at 70% (" .. percent(bioflux and bioflux.lost) .. ")")
    shot("g21-plan-gleba")
  end)
  step(function() h.open("statistics") end)
  step(function()
    act("items_toggle", { item = PACK })
    shot("g22-statistics-fresh")
  end)

  -- Gleba: held longer than it keeps ----------------------------------------------------------
  local chain_id
  step(function()
    h.open_plan()
    chain_id = factory_named(G, "Mash and nutrients")
    check(chain_id ~= nil and act("fac_edit", { id = chain_id }), "the chain's factory, opened")
  end)
  step(function()
    act("editor_hold", { item = MASH }, 400)
    shot("g23-editor-held-too-long")
  end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    local r = h.plan_result(G)
    local named
    for _, p in ipairs(r and r.problems or {}) do
      if p.type == "spoils" and p.item == MASH then named = p end
    end
    check(named ~= nil, "the plan names the mash that spoils before it is used")
    shot("g24-plan-held-too-long")
  end)
  -- (the problem's Open button and the plan row's pencil are the same action)
  step(function() act("fac_edit", { id = chain_id }) end)
  step(function() act("editor_hold", { item = MASH }, 60) end)
  step(function() act("editor_save") end)
  step(function()
    h.open_plan()
    note("  gleba plan at the end: " .. h.plan_status(G))
    check(h.plan_status(G):find("^EXACT") ~= nil, "the plan is balanced again")
    shot("g25-plan-gleba-end")
  end)
  return steps
end

return gleba
