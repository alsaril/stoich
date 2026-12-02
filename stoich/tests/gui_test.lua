-- End-to-end scenarios: control.lua driven through the strict mock runtime.

local t = require("tests.t")
local mock = require("tests.mock_runtime")

local TOOL = "stoich-selection-tool"

local function boot(opts)
  mock.reset(opts)
  require("control")
  mock.init.on_init()
  local p1 = mock.new_player(1, { admin = true })
  mock.fire("on_player_joined_game", { player_index = 1 })
  return p1
end

local function win(p) return p.gui.screen.stoich_window end
local function dialog(p) return p.gui.screen.stoich_dialog end

local function open(p)
  if not win(p) then mock.fire("on_lua_shortcut", { player_index = p.index, prototype_name = "stoich-toggle-window" }) end
  t.truthy(win(p), "window open")
end

local function scr(p) return p.gui.screen end
local function editor_win(p) return p.gui.screen.stoich_editor end
local function stats_win(p) return p.gui.screen.stoich_stats end
local function split_win(p) return p.gui.screen.stoich_split end

-- Show a window: "plan" (the main window), "stats" (statistics), "split" (the first plan split).
local function go(p, what)
  open(p)
  if what == "stats" then
    mock.click(p, mock.find(scr(p), "open_stats"))
  elseif what == "split" then
    mock.click(p, mock.find(scr(p), "plan_split_edit"))
  end
end

local function click(p, action, match, root)
  local e = mock.find(root or p.gui.screen, action, match)
  t.truthy(e, "element " .. action .. " " .. t.fmt(match or {}))
  mock.click(p, e)
  return e
end

local function oil_build()
  local list = {}
  local x = 0
  local function add(n, type, name, recipe)
    for _ = 1, n do
      list[#list + 1] = mock.crafter(type, name, recipe, x, 0)
      x = x + 1
    end
  end
  add(6, "assembling-machine", "oil-refinery", "advanced-oil-processing")
  add(2, "assembling-machine", "oil-refinery", "coal-liquefaction")
  add(3, "assembling-machine", "chemical-plant", "heavy-oil-cracking")
  add(7, "assembling-machine", "chemical-plant", "light-oil-cracking")
  add(8, "assembling-machine", "chemical-plant", "plastic-bar")
  list[#list + 1] = mock.crafter("assembling-machine", "assembling-machine-2", nil, x, 0, { idle = true })
  return list
end

local AREA = { left_top = { x = -1, y = -1 }, right_bottom = { x = 100, y = 10 } }

local function capture(p, entities)
  mock.fire("on_player_selected_area", { player_index = p.index, item = TOOL, entities = entities, area = AREA, surface = mock.surface })
end

local function draft_of(p) return storage.players[p.index].draft end
local function model_of() return require("scripts.model") end

t.test("gui: window opens, statistics opens over it, hotkey toggles", function()
  local p = boot()
  open(p)
  t.truthy(mock.text(scr(p)):find("<stoich.empty-title>", 1, true), "empty plan guide")
  t.eq(mock.find(win(p), "open_stats").enabled, false, "nothing to show yet")
  capture(p, oil_build())
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- a child window takes the plan's place; Esc / E closes it and the plan comes back
  go(p, "stats")
  t.truthy(stats_win(p))
  t.eq(win(p).visible, false, "the plan hides under it")
  mock.press_esc(p)
  t.eq(stats_win(p), nil)
  t.eq(win(p).visible, true, "and comes back")
  t.truthy(p.opened == win(p))
  mock.fire_custom("stoich-toggle-window", 1)
  t.eq(win(p), nil)
  mock.fire_custom("stoich-toggle-window", 1)
  t.truthy(win(p))
  -- Esc / E closes it
  mock.fire("on_gui_closed", { player_index = 1, element = win(p) })
  t.eq(win(p), nil)
end)

t.test("gui: capture an oil build, balance live, save", function()
  local p = boot()
  capture(p, oil_build())
  t.truthy(win(p), "editor opened")
  local d = draft_of(p)
  t.eq(d.factory.result.status, "EXACT")
  t.eq(#d.factory.splits, 1)
  t.truthy(mock.named(scr(p), "stoich_lines"), "lines table")
  t.eq(p.cursor, nil)

  -- move the split slider: counts change, the slider element survives (no rebuild)
  local slider = mock.find(scr(p), "split_slider", { mode = "factory" })
  local before = {}
  for k, v in pairs(d.factory.result.counts) do before[k] = v end
  mock.slide(p, slider, 70)
  t.truthy(slider.valid, "slider not rebuilt")
  t.near(d.factory.splits[1].shares[slider.tags.line], 70)
  local changed = false
  for k, v in pairs(d.factory.result.counts) do if math.abs(v - before[k]) > 1e-9 then changed = true end end
  t.truthy(changed, "solved counts changed")
  local field = mock.named(scr(p), "f_" .. slider.tags.line)
  t.eq(field.text, "70")

  -- type a share
  mock.type_text(p, field, "55")
  t.near(d.factory.splits[1].shares[slider.tags.line], 55)

  -- anchor a line and let it go again
  local free
  for _, e in ipairs(mock.find_all(scr(p), "editor_anchor")) do
    if not e.state then free = e end
  end
  local free_line = free.tags.line
  mock.click(p, free)
  t.truthy(d.factory.anchors[free_line] ~= nil, "anchored")
  mock.click(p, mock.find(scr(p), "editor_anchor", { line = free_line }))
  t.eq(d.factory.anchors[free_line], nil, "free again")

  -- anchor value
  local anchor_field
  for _, e in ipairs(mock.find_all(scr(p), "editor_anchor_value")) do
    if e.enabled then anchor_field = e end
  end
  t.truthy(anchor_field, "anchored line")
  mock.type_text(p, anchor_field, "4")
  t.eq(d.factory.anchors[anchor_field.tags.line], 4)

  -- untick an external -> conflict -> tick again
  local ext = mock.find(scr(p), "editor_external", { item = "item/plastic-bar" })
  mock.click(p, ext)
  t.eq(d.factory.result.status, "CONFLICT")
  t.eq(mock.find(scr(p), "stoich_save" ) == nil, true) -- save is found by name, not action
  local save = mock.named(scr(p), "stoich_save")
  t.eq(save.enabled, false)
  -- the reason is on its own line above the buttons, only while there is one
  t.eq(mock.named(scr(p), "stoich_save_note").visible, true)
  t.eq(mock.named(scr(p), "stoich_save_reason").caption[1], "stoich.save-not-exact")
  click(p, "problem_external", { item = "item/plastic-bar" })
  t.eq(draft_of(p).factory.result.status, "EXACT")
  save = mock.named(scr(p), "stoich_save")
  t.eq(save.enabled, true)
  t.eq(mock.named(scr(p), "stoich_save_note").visible, false)

  -- the localised product name arrives and fills the default name
  t.eq(#p.translations, 1)
  mock.fire("on_string_translated", { player_index = 1, id = 1, translated = true, result = "Plastic bar (localised)", localised_string = p.translations[1] })
  t.eq(d.factory.name, "Plastic bar (localised)")
  t.eq(mock.named(scr(p), "stoich_name").text, "Plastic bar (localised)")

  -- /stoich-lines prints the lines
  mock.commands["stoich-lines"]({ player_index = 1 })
  t.truthy(#p.printed > 3)

  mock.click(p, save)
  t.eq(draft_of(p), nil)
  local plan = storage.plans.nauvis
  local n = 0
  for _ in pairs(plan.factories) do n = n + 1 end
  t.eq(n, 1)
  t.truthy(mock.text(scr(p)):find("Plastic bar", 1, true), "factory listed")
  t.eq(#storage.log, 1)
end)

local function saved_oil(p)
  capture(p, oil_build())
  mock.click(p, mock.named(scr(p), "stoich_save"))
  for id in pairs(storage.plans.nauvis.factories) do return id end
end

-- A factory with one custom line, saved straight into the plan (what capturing a mine,
-- a pump or a void would give).
local function custom_factory(name, net)
  local model, plan = require("scripts.model"), require("scripts.plan")
  local f = model.new_factory("factory")
  local line = model.add_line(f, { kind = "custom", label = name, count = 1, flow = net })
  f.name = name
  f.anchors[line.id] = 1
  f.external = plan.flow_items(net)
  plan.balance_factory(f)
  local _, saved = model.save_factory(f, {}, 1, false, "nauvis")
  require("scripts.gui.window").plan_changed("nauvis")
  return saved
end

-- The plan is closed: what nothing in these small test plans makes (crude oil, coal...)
-- gets a source factory, what nothing uses a void, as a player would capture a pump.
local function close_plan()
  local plan = require("scripts.plan")
  for _ = 1, 10 do
    local made, used, missing = {}, {}, {}
    for _, u in ipairs(plan.units("nauvis")) do
      for k, v in pairs(u.flow) do
        if v > 0 then made[k] = true else used[k] = true end
      end
    end
    for _, problem in ipairs(storage.plans.nauvis.result.problems) do
      if problem.type == "conflict" then
        for _, key in ipairs(problem.items) do missing[#missing + 1] = key end
      end
    end
    if #missing == 0 then return end
    table.sort(missing)
    for _, key in ipairs(missing) do
      if not made[key] then custom_factory(key .. " source", { [key] = 1 })
      elseif not used[key] then custom_factory(key .. " void", { [key] = -1 }) end
    end
  end
end

local function add_sink(p, item, per_min)
  go(p, "plan")
  click(p, "fac_new_sink")
  local sig = mock.find(scr(p), "row_signal", { mode = "sink" })
  mock.pick(p, sig, { type = "item", name = item })
  local rate = mock.find(scr(p), "row_rate", { mode = "sink" })
  mock.type_text(p, rate, tostring(per_min))
  mock.type_text(p, mock.find(scr(p), "editor_name"), "Demand")
  t.eq(draft_of(p).factory.result.status, "EXACT")
  mock.click(p, mock.named(scr(p), "stoich_save"))
end

t.test("gui: a sink's scale sets what the plan delivers", function()
  local p = boot()
  local plates = custom_factory("plates", { ["item/iron-plate"] = 1 }) -- 60/min a copy
  add_sink(p, "iron-plate", 120)
  local sink
  for id, f in pairs(storage.plans.nauvis.factories) do if f.kind == "sink" then sink = id end end
  t.near(storage.plans.nauvis.result.counts[plates.id], 2)
  go(p, "plan")
  click(p, "fac_edit", { id = sink })
  local slider = mock.named(scr(p), "stoich_scale_slider")
  t.eq(slider.slider_value, 1, "as typed")
  mock.slide(p, slider, 0.5)
  t.truthy(slider.valid, "the slider survives a drag")
  t.eq(mock.named(scr(p), "stoich_scale_field").text, "0.5")
  t.truthy(require("scripts.draft").is_dirty(draft_of(p)), "an unsaved change")
  mock.type_text(p, mock.named(scr(p), "stoich_scale_field"), "0.25")
  t.near(slider.slider_value, 0.25)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.near(storage.plans.nauvis.factories[sink].scale, 0.25)
  t.near(storage.plans.nauvis.result.counts[plates.id], 0.5)
  t.truthy(mock.text(win(p)):find("<stoich.sink-mark-scale>", 1, true), "the plan row shows the scale")
  -- back to 1: stored as nothing, the sink as it was
  click(p, "fac_edit", { id = sink })
  mock.slide(p, mock.named(scr(p), "stoich_scale_slider"), 1)
  t.eq(draft_of(p).factory.scale, nil)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.near(storage.plans.nauvis.result.counts[plates.id], 2)
end)

t.test("gui: an item icon in the plan opens statistics; a closed child window sorts the plan afresh", function()
  local p = boot()
  local a = custom_factory("a iron", { ["item/iron-plate"] = 1 })
  local b = custom_factory("b copper", { ["item/copper-plate"] = 1 })
  add_sink(p, "iron-plate", 120)
  local sink
  for id, f in pairs(storage.plans.nauvis.factories) do if f.kind == "sink" then sink = id end end
  storage.plans.nauvis.factories[sink].sink_items[2] = { key = "item/copper-plate", rate = 2 }
  require("scripts.plan").balance_factory(storage.plans.nauvis.factories[sink])
  require("scripts.gui.window").plan_changed("nauvis")
  go(p, "plan")
  local function order() return table.concat(storage.players[1].plan_order, ",") end
  t.eq(order(), a.id .. "," .. b.id, "equal shortage: by name")
  -- a gets more than it needs: it stays put while the player clicks
  for _ = 1, 4 do click(p, "plan_copies", { id = a.id, delta = 1 }, win(p)) end
  t.eq(order(), a.id .. "," .. b.id)
  -- the item icon opens statistics on it; closing it sorts at once, not on the next click
  click(p, "plan_item", { item = "item/copper-plate" }, win(p))
  t.truthy(stats_win(p), "statistics window")
  t.eq(storage.players[1].expanded["item/copper-plate"], true)
  click(p, "child_close", nil, stats_win(p))
  t.eq(order(), b.id .. "," .. a.id, "short first")
  click(p, "plan_copies", { id = a.id, delta = 1 }, win(p))
  t.eq(order(), b.id .. "," .. a.id, "no jump on the next click")
end)

t.test("gui: a save that changes the shortages sorts the plan by the new ones", function()
  local p = boot()
  local a = custom_factory("a iron", { ["item/iron-plate"] = 1 })
  local b = custom_factory("b copper", { ["item/copper-plate"] = 1 })
  add_sink(p, "iron-plate", 120) -- a short by 1
  add_sink(p, "copper-plate", 240) -- b short by 3
  local copper_sink
  for id, f in pairs(storage.plans.nauvis.factories) do
    if f.kind == "sink" and f.sink_items[1].key == "item/copper-plate" then copper_sink = id end
  end
  go(p, "plan")
  local function order() return table.concat(storage.players[1].plan_order, ",") end
  t.eq(order(), b.id .. "," .. a.id, "most short first")
  -- a quarter of the copper: b needs 1 copy, covered; a is short now
  click(p, "fac_edit", { id = copper_sink })
  mock.slide(p, mock.named(scr(p), "stoich_scale_slider"), 0.25)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(order(), a.id .. "," .. b.id, "sorted by the saved scale")
end)

t.test("gui: sink drives the plan; conflicts fixed in one click; copies and pins", function()
  local p = boot()
  local id = saved_oil(p)
  add_sink(p, "plastic-bar", 60)
  go(p, "plan")
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  -- an item in a plan problem opens the statistics window on it
  local item = mock.find(win(p), "problem_item", { mode = "plan" }).tags.item
  click(p, "problem_item", { mode = "plan", item = item })
  t.truthy(stats_win(p), "statistics window")
  t.eq(storage.players[1].expanded[item], true)
  t.truthy(p.opened == stats_win(p), "Esc / E goes to the statistics window")
  click(p, "child_close", nil, stats_win(p))
  t.eq(stats_win(p), nil)
  t.truthy(p.opened == win(p), "and back to the main window")
  -- the plan has no "comes from outside" button; these test plans lack the mines and pumps
  t.eq(mock.find(win(p), "problem_external", { mode = "plan" }), nil, "no external buttons in the plan")
  close_plan()
  r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT")
  -- 8 plastic plants make 16/s per copy at the anchored count; demand 1/s
  t.truthy(r.counts[id] > 0)
  local before = r.shortage[id]
  local pane = mock.named(win(p), "stoich_plan_pane")
  local filter_field = mock.find(win(p), "plan_filter")
  click(p, "plan_copies", { id = id, delta = 1 })
  t.eq(storage.plans.nauvis.factories[id].copies, 2)
  -- the list is refilled, not rebuilt: its scroll pane (and scroll position) stays
  t.truthy(pane and pane.valid, "the scroll pane outlives − / +")
  t.truthy(filter_field.valid, "so does the filter field")
  t.near(storage.plans.nauvis.result.shortage[id], before - 1)
  -- with no copies built the whole need is short, shown with one decimal
  click(p, "plan_copies", { id = id, delta = -1 })
  click(p, "plan_copies", { id = id, delta = -1 })
  t.eq(storage.plans.nauvis.factories[id].copies, 0)
  t.near(storage.plans.nauvis.result.shortage[id], 0.0625)
  local shown = false
  for _, e in ipairs(mock.all(scr(p))) do
    if e.type == "label" and e.caption == "+0.1" then shown = true end
  end
  t.truthy(shown, "shortage 0.0625 shows as +0.1, not +1")
  click(p, "plan_copies", { id = id, delta = 1 })
  -- filter hides rows
  mock.type_text(p, mock.find(scr(p), "plan_filter"), "zzz")
  t.truthy(mock.text(scr(p)):find("<stoich.plan-filtered>", 1, true))
  mock.type_text(p, mock.find(scr(p), "plan_filter"), "")
  -- items tab: expand plastic, open the factory from it
  go(p, "stats")
  click(p, "items_toggle", { item = "item/plastic-bar" })
  t.truthy(mock.find(scr(p), "items_open"))
  click(p, "items_open")
  t.truthy(draft_of(p), "editor opened from items tab")
  click(p, "editor_cancel")
  t.eq(draft_of(p), nil)
end)

t.test("gui: rows keep their place while the window is open; sorted again when it reopens", function()
  local p = boot()
  open(p)
  local a = custom_factory("a plates", { ["item/iron-plate"] = 1 })
  local b = custom_factory("b gears", { ["item/iron-plate"] = -1, ["item/iron-gear-wheel"] = 1 })
  add_sink(p, "iron-gear-wheel", 120) -- 2/s: 2 copies of each
  click(p, "plan_copies", { id = b.id, delta = 1 }) -- b: 2 short -> 1 short, a stays 2 short
  local function order()
    local out = {}
    for _, e in ipairs(mock.find_all(win(p), "fac_edit")) do
      if e.tags.id == a.id or e.tags.id == b.id then out[#out + 1] = e.tags.id end
    end
    return out
  end
  local first = order()
  click(p, "plan_copies", { id = first[1], delta = 1 })
  click(p, "plan_copies", { id = first[1], delta = 1 })
  click(p, "plan_copies", { id = first[1], delta = 1 })
  local now = order()
  t.eq(now[1], first[1], "the clicked row stays where it was")
  click(p, "window_close")
  open(p)
  t.eq(order()[1], first[2], "reopened: the one still short comes first")
  -- the same after the editor (a save, a recapture) took the window's place
  for _ = 1, 4 do click(p, "plan_copies", { id = first[2], delta = 1 }) end
  t.eq(order()[1], first[2], "kept while clicking")
  click(p, "fac_edit", { id = first[2] })
  t.eq(win(p).visible, false)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(win(p).visible, true)
  t.eq(order()[1], first[1], "back from the editor: sorted afresh")
end)

t.test("gui: a long problem list shows its first rows; split prompts come first", function()
  local p = boot()
  open(p)
  -- six products, each from an input nothing makes; gears from two designs (a split)
  local sink = require("scripts.draft").new_sink()
  for i = 1, 6 do
    custom_factory("maker " .. i, { ["custom/input " .. i] = -1, ["custom/product " .. i] = 1 })
    sink.sink_items[i] = { key = "custom/product " .. i, rate = 1 }
  end
  custom_factory("gears A", { ["item/iron-gear-wheel"] = 1 })
  custom_factory("gears B", { ["item/iron-gear-wheel"] = 2 })
  sink.sink_items[7] = { key = "item/iron-gear-wheel", rate = 1 }
  require("scripts.plan").balance_factory(sink)
  require("scripts.model").save_factory(sink, {}, 1, false, "nauvis")
  require("scripts.gui.window").plan_changed("nauvis")
  local list = mock.named(win(p), "stoich_problems")
  local first = list.children[1]
  t.eq(first.children[#first.children].tags.fp, "problem_split", "the split prompt first")
  -- rows: the list's own, and an item table's (four cells a row: icon, problem, actions, alternatives)
  local function rows_of(l)
    local n = 0
    for _, c in ipairs(l.children) do
      if c.type == "table" then n = n + #c.children / 4 else n = n + 1 end
    end
    return n
  end
  t.eq(rows_of(list), 4, "four rows")
  local items = mock.named(list, "stoich_problem_items")
  t.truthy(items, "the items' rows in one table")
  t.eq(items.column_count, 4)
  -- the rest behind a toggle under the list, which scrolls in a pane of its own
  t.eq(list.parent.name, "stoich_problems_pane")
  t.eq(list.parent.style.maximal_height, 220)
  click(p, "plan_all_problems")
  t.truthy(rows_of(mock.named(win(p), "stoich_problems")) > 5, "all of them")
  t.truthy(mock.find(win(p), "plan_all_problems"), "the toggle is still there to go back")
  click(p, "plan_all_problems")
  t.eq(rows_of(mock.named(win(p), "stoich_problems")), 4, "back to four")
end)

t.test("gui: plan split between two factories, slider in its window", function()
  local p = boot()
  saved_oil(p)
  saved_oil(p) -- a second design making the same items
  add_sink(p, "plastic-bar", 60)
  go(p, "plan")
  close_plan()
  t.eq(storage.plans.nauvis.result.status, "NEEDS_SPLIT")
  click(p, "problem_split", { mode = "plan" })
  t.eq(storage.plans.nauvis.result.status, "EXACT")
  local split = storage.plans.nauvis.splits[1]
  t.truthy(split.match_usage, "a new plan split matches usage")
  local ids = {}
  for id in pairs(split.shares) do ids[#ids + 1] = id end
  table.sort(ids)
  -- two alike designs, one copy each: half each; the sliders show it, frozen
  t.near(split.shares[ids[1]], 50)
  t.eq(mock.find(scr(p), "split_slider", { mode = "plan" }).enabled, false)
  t.eq(mock.find(scr(p), "split_share", { mode = "plan" }).enabled, false)
  t.truthy(mock.text(split_win(p)):find("<stoich.needed-count>", 1, true), "what each factory needs")
  -- a second copy of the first design: the shares follow, both run at the same usage
  click(p, "child_close", nil, split_win(p))
  click(p, "plan_copies", { id = ids[1], delta = 1 }, win(p))
  split = storage.plans.nauvis.splits[1]
  t.near(split.shares[ids[1]], 200 / 3)
  local r = storage.plans.nauvis.result
  t.near(r.counts[ids[1]] / 2, r.counts[ids[2]] / 1)
  -- unticked, the shares stay and the sliders work again
  click(p, "plan_split_edit")
  click(p, "split_match_usage", { mode = "plan" }, split_win(p))
  t.eq(storage.plans.nauvis.splits[1].match_usage, nil)
  t.near(storage.plans.nauvis.splits[1].shares[ids[1]], 200 / 3)
  local slider = mock.find(scr(p), "split_slider", { mode = "plan" })
  t.truthy(slider and slider.enabled)
  mock.slide(p, slider, 80)
  t.truthy(slider.valid, "plan slider survives")
  t.near(storage.plans.nauvis.splits[1].shares[slider.tags.line], 80)
  t.eq(storage.plans.nauvis.result.status, "EXACT")
end)

t.test("gui: export and import a factory string", function()
  local p = boot()
  saved_oil(p)
  go(p, "plan")
  t.eq(mock.text(scr(p)):find("<stoich.col-status>", 1, true), nil, "no status column")
  click(p, "fac_export_all")
  local text = mock.all(dialog(p))
  local box
  for _, e in ipairs(text) do if e.type == "text-box" then box = e end end
  local s = box.text
  t.truthy(#s > 10)
  click(p, "dialog_close")
  click(p, "fac_import")
  mock.type_text(p, mock.named(dialog(p), "stoich_import_text"), s)
  click(p, "fac_import_ok")
  t.eq(dialog(p), nil)
  local n = 0
  for _, f in pairs(storage.plans.nauvis.factories) do
    n = n + 1
    t.eq(f.result.status, "EXACT")
  end
  t.eq(n, 2)
  -- garbage shows an error, keeps the dialog
  click(p, "fac_import")
  mock.type_text(p, mock.named(dialog(p), "stoich_import_text"), "nonsense")
  click(p, "fac_import_ok")
  t.truthy(dialog(p))
  t.truthy(mock.text(dialog(p)):find("import-error", 1, true))
end)

t.test("gui: a hand-edited import is cleaned before anything is saved; every factory opens", function()
  local p = boot()
  open(p)
  local data = { fp = 1, kind = "factories", factories = {
    { kind = "sink", name = 5, icon = { type = "bogus", name = "x" },
      sink_items = { { key = 5 }, { key = "item/coal", rate = "x" }, "junk", { key = "item/plastic-bar", rate = 1, signal = { type = "item", name = "plastic-bar" } } } },
    { name = "dup ids", icon = { type = "item", name = "no-such-item" },
      lines = { { id = 1, kind = "weird", flow = { ["item/iron-plate"] = 1, ["item/x"] = "a" } }, { id = 1, flow = { ["item/iron-gear-wheel"] = -1 } }, { id = "q", flow = {} } },
      anchors = { { 1, 1 }, { "z", 2 }, { 99, 1 } },
      splits = { { item = 7, shares = {} }, { item = "item/iron-plate", shares = { { 1, "x" } } } },
      external = { 5, "item/iron-gear-wheel" } },
  } }
  click(p, "fac_import")
  mock.type_text(p, mock.named(dialog(p), "stoich_import_text"), require("scripts.exchange").encode(data))
  click(p, "fac_import_ok")
  t.eq(dialog(p), nil, "imported")
  local sink, f
  for _, x in pairs(storage.plans.nauvis.factories) do
    if x.kind == "sink" then sink = x else f = x end
  end
  t.eq(sink.name, "Imported")
  t.eq(sink.icon, nil, "unknown icon type dropped")
  t.eq(#sink.sink_items, 2, "rows without a valid key dropped")
  t.eq(sink.sink_items[1].rate, 0)
  t.eq(sink.sink_items[2].signal, nil, "no editing state")
  t.eq(f.icon, nil, "icon of a missing item dropped")
  t.eq(#f.lines, 3)
  t.eq(f.lines[1].id ~= f.lines[2].id and f.lines[2].id ~= f.lines[3].id and f.lines[1].id ~= f.lines[3].id, true, "unique line ids")
  t.eq(f.lines[1].kind, "custom")
  t.eq(f.lines[1].flow["item/x"], nil, "non-numeric flow dropped")
  t.eq(#f.splits, 1, "split on a non-key item dropped")
  t.eq(next(f.splits[1].shares), nil)
  t.eq(f.external["item/iron-gear-wheel"], true)
  -- everything opens in the editor
  for _, id in ipairs(require("scripts.model").factory_ids("nauvis")) do
    click(p, "fac_edit", { id = id })
    t.truthy(editor_win(p), "opens")
    click(p, "editor_cancel")
  end
end)

t.test("gui: a saved sink opens unchanged; it stores and exports only items and rates", function()
  local p = boot()
  add_sink(p, "plastic-bar", 60)
  local id
  for fid, x in pairs(storage.plans.nauvis.factories) do if x.kind == "sink" then id = fid end end
  for k in pairs(storage.plans.nauvis.factories[id].sink_items[1]) do
    t.truthy(k == "key" or k == "rate" or k == "fluid", "stored row field " .. k)
  end
  click(p, "fac_edit", { id = id })
  t.eq(require("scripts.draft").is_dirty(draft_of(p)), false)
  click(p, "child_close", nil, editor_win(p))
  t.eq(dialog(p), nil, "no question for an unchanged sink")
  t.eq(editor_win(p), nil)
  click(p, "fac_export_all")
  local box
  for _, e in ipairs(mock.all(dialog(p))) do if e.type == "text-box" then box = e end end
  local exported = require("scripts.exchange").decode(box.text)
  for k in pairs(exported.factories[1].sink_items[1]) do
    t.truthy(k == "key" or k == "rate" or k == "fluid", "exported row field " .. k)
  end
end)

t.test("gui: changing the rate unit rebuilds the open editor", function()
  local p = boot()
  open(p)
  click(p, "fac_new_sink")
  mock.pick(p, mock.find(editor_win(p), "row_signal", { mode = "sink", i = 1 }), { type = "item", name = "coal" })
  mock.type_text(p, mock.find(editor_win(p), "row_rate", { mode = "sink", i = 1 }), "60") -- /min
  t.near(draft_of(p).factory.sink_items[1].rate, 1)
  p.mod_settings["stoich-rate-unit"] = { value = "s" }
  t.eq(mock.find(editor_win(p), "row_rate", { mode = "sink", i = 1 }).text, "1", "shown in the new unit")
  mock.type_text(p, mock.find(editor_win(p), "row_rate", { mode = "sink", i = 1 }), "2")
  t.near(draft_of(p).factory.sink_items[1].rate, 2, 1e-9, "typed in the new unit")
end)

t.test("gui: generators-only selection opens a sink with their fuel", function()
  local p = boot()
  capture(p, { mock.boiler(1, 1, "coal"), mock.boiler(2, 1, "coal") })
  local d = draft_of(p)
  t.eq(d.factory.kind, "sink")
  t.eq(d.factory.sink_items[1].key, "item/coal")
  mock.type_text(p, mock.find(scr(p), "row_rate", { mode = "sink" }), "30")
  t.near(d.factory.sink_items[1].rate, 0.5)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(draft_of(p), nil)
end)

t.test("gui: admins-only mode blocks edits but not viewing", function()
  local p1 = boot({ edit = "admins" })
  local id = saved_oil(p1)
  local p2 = mock.new_player(2, { admin = false })
  mock.fire("on_player_joined_game", { player_index = 2 })
  open(p2)
  t.truthy(mock.text(scr(p2)):find("Plastic bar", 1, true), "viewer sees the plan")
  local plus = mock.find(scr(p2), "plan_copies", { id = id, delta = 1 })
  t.eq(plus.enabled, false)
  capture(p2, oil_build())
  t.eq(draft_of(p2), nil)
  t.truthy(#p2.printed > 0)
  -- an admin switches to everyone in the settings dialog
  click(p1, "open_settings")
  mock.select(p1, mock.find(dialog(p1), "set_edit_mode"), 1)
  t.eq(settings.global["stoich-edit-permission"].value, "everyone")
  plus = mock.find(scr(p2), "plan_copies", { id = id, delta = 1 })
  t.eq(plus.enabled, true, "p2's window refreshed after the setting changed")
  -- back to admins only: p2 made an admin has the buttons at once, and loses them again
  settings.global["stoich-edit-permission"].value = "admins"
  mock.fire("on_runtime_mod_setting_changed", { setting = "stoich-edit-permission", setting_type = "runtime-global" })
  t.eq(mock.find(scr(p2), "plan_copies", { id = id, delta = 1 }).enabled, false)
  p2.admin = true
  mock.fire("on_player_promoted", { player_index = 2 })
  t.eq(mock.find(scr(p2), "plan_copies", { id = id, delta = 1 }).enabled, true)
  p2.admin = false
  mock.fire("on_player_demoted", { player_index = 2 })
  t.eq(mock.find(scr(p2), "plan_copies", { id = id, delta = 1 }).enabled, false)
  settings.global["stoich-edit-permission"].value = "everyone"
end)

t.test("gui: stale save shows the conflict dialog; overwrite and reload work", function()
  local p1 = boot()
  local id = saved_oil(p1)
  local p2 = mock.new_player(2, { admin = false })
  mock.fire("on_player_joined_game", { player_index = 2 })
  open(p2)
  go(p1, "plan")
  go(p2, "plan")
  click(p1, "fac_edit", { id = id })
  click(p2, "fac_edit", { id = id })
  mock.type_text(p2, mock.find(scr(p2), "editor_name"), "by p2")
  mock.click(p2, mock.named(scr(p2), "stoich_save"))
  t.eq(storage.plans.nauvis.factories[id].name, "by p2")
  -- p1 is in the editor, so only its status refreshes; p2 saved fine.
  mock.type_text(p1, mock.find(scr(p1), "editor_name"), "by p1")
  mock.click(p1, mock.named(scr(p1), "stoich_save"))
  t.truthy(dialog(p1), "conflict dialog")
  t.truthy(mock.text(dialog(p1)):find("player2", 1, true))
  click(p1, "conflict_reload")
  t.eq(draft_of(p1).factory.name, "by p2")
  mock.type_text(p1, mock.find(scr(p1), "editor_name"), "by p1")
  mock.click(p2, mock.find(scr(p2), "fac_edit", { id = id }))
  mock.type_text(p2, mock.find(scr(p2), "editor_name"), "again p2")
  mock.click(p2, mock.named(scr(p2), "stoich_save"))
  mock.click(p1, mock.named(scr(p1), "stoich_save"))
  click(p1, "conflict_overwrite")
  t.eq(storage.plans.nauvis.factories[id].name, "by p1")
end)

t.test("gui: other players' plan window refreshes live", function()
  local p1 = boot()
  local id = saved_oil(p1)
  local p2 = mock.new_player(2, {})
  mock.fire("on_player_joined_game", { player_index = 2 })
  open(p2)
  go(p1, "plan")
  local label_before = mock.text(scr(p2))
  click(p1, "plan_copies", { id = id, delta = 1 })
  t.truthy(mock.text(scr(p2)) ~= label_before, "p2 sees the new copy count")
end)

t.test("gui: delete with confirmation, rescan, show on map, add recipe and custom line", function()
  local p = boot()
  local id = saved_oil(p)
  go(p, "plan")
  click(p, "fac_edit", { id = id })
  -- one more plastic plant appears, rescan picks it up
  mock.crafter("assembling-machine", "chemical-plant", "plastic-bar", 50, 0)
  click(p, "editor_rescan")
  local plastic
  for _, l in ipairs(draft_of(p).factory.lines) do if l.recipe == "plastic-bar" then plastic = l end end
  t.eq(plastic.count, 9)
  click(p, "editor_show_map")
  t.eq(p.controller.type, defines.controllers.remote)
  t.eq(#mock.drawn, 1)
  -- add recipe dialog
  click(p, "editor_add_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_recipe"), "electronic-circuit")
  mock.select(p, mock.find(dialog(p), "dlg_machine"), 1)
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "count" }), "2")
  click(p, "dlg_recipe_ok")
  local circuit
  for _, l in ipairs(draft_of(p).factory.lines) do if l.recipe == "electronic-circuit" then circuit = l end end
  t.truthy(circuit, "manual recipe line")
  t.near(circuit.flow["item/electronic-circuit"], 0.75 / 0.5)
  -- custom line dialog with a custom key marked fluid
  click(p, "editor_add_custom")
  mock.type_text(p, mock.find(dialog(p), "dlg_label"), "import")
  mock.type_text(p, mock.find(dialog(p), "row_text", { mode = "dialog" }), "space data", true)
  mock.type_text(p, mock.find(dialog(p), "row_rate", { mode = "dialog" }), "60")
  click(p, "row_fluid", { mode = "dialog" })
  click(p, "dlg_line_ok")
  local custom
  for _, l in ipairs(draft_of(p).factory.lines) do if l.label == "import" then custom = l end end
  t.truthy(custom)
  t.near(custom.flow["custom/space data"], 1)
  t.truthy(custom.fluid_keys["custom/space data"])
  -- override the flow of a scanned line
  click(p, "editor_edit_flow", { line = plastic.id })
  mock.type_text(p, mock.find_all(dialog(p), "row_rate")[1], "1")
  click(p, "dlg_line_ok")
  t.truthy(plastic.overridden)
  click(p, "editor_cancel")
  -- delete with confirmation
  click(p, "fac_delete", { id = id })
  t.truthy(dialog(p))
  click(p, "fac_delete_ok", { id = id })
  t.eq(storage.plans.nauvis.factories[id], nil)
end)

t.test("gui: Clear plan asks, then empties the plan and logs it", function()
  local p = boot()
  saved_oil(p)
  open(p)
  go(p, "plan")
  local n = 0
  for _ in pairs(storage.plans.nauvis.factories) do n = n + 1 end
  t.truthy(n > 0)
  click(p, "fac_clear_plan")
  t.truthy(dialog(p))
  click(p, "dialog_close")
  t.truthy(next(storage.plans.nauvis.factories), "cancel keeps the plan")
  click(p, "fac_clear_plan")
  click(p, "fac_clear_plan_ok", { plan = "nauvis" })
  t.eq(dialog(p), nil)
  t.eq(next(storage.plans.nauvis.factories), nil)
  t.eq(#storage.plans.nauvis.splits, 0)
  t.eq(storage.log[#storage.log].action[1], "stoich.log-cleared")
  t.truthy(win(p), "window rebuilt")
  t.eq(mock.find(win(p), "fac_clear_plan").enabled, false, "nothing left to clear")
end)

t.test("gui: removed mod marks factories invalid and the GUI still builds", function()
  local p = boot()
  local id = saved_oil(p)
  open(p)
  prototypes.recipe["coal-liquefaction"] = nil
  mock.init.on_configuration_changed({})
  t.truthy(storage.plans.nauvis.factories[id].invalid)
  t.eq(storage.plans.nauvis.factories[id].result.status, "INVALID")
  t.truthy(win(p), "window rebuilt")
  go(p, "plan")
  go(p, "plan")
  go(p, "stats")
  t.truthy(#game.printed > 0)
end)

-- Fuzz: fire the natural event on every interactive element, re-reading the
-- GUI after each one (actions rebuild it), including dialogs.
local SKIP = { window_close = true, child_close = true }

local function act(p, e)
  local kind = e.type
  if kind == "button" or kind == "sprite-button" or kind == "checkbox" then
    mock.click(p, e)
  elseif kind == "textfield" or kind == "text-box" then
    mock.type_text(p, e, "1", true)
  elseif kind == "slider" then
    mock.slide(p, e, 33)
  elseif kind == "drop-down" then
    if #e.items > 0 then mock.select(p, e, #e.items) end
  elseif kind == "choose-elem-button" then
    mock.pick(p, e, e.elem_type == "recipe" and "copper-cable" or { type = "item", name = "iron-plate" })
  end
end

local function poke_all(p, limit)
  local count, i = 0, 1
  while count < (limit or 300) do
    local list = {}
    for _, e in ipairs(mock.all(p.gui.screen)) do
      if e.tags.fp and e.enabled and not SKIP[e.tags.fp] then list[#list + 1] = e end
    end
    if i > #list then break end
    act(p, list[i])
    count = count + 1
    i = i + 1
    if not win(p) then open(p) end
  end
  return count
end

t.test("gui: fuzz every control on every screen", function()
  local p = boot()
  saved_oil(p)
  add_sink(p, "plastic-bar", 60)
  local total = 0
  for _, what in ipairs({ "plan", "stats" }) do
    go(p, what)
    total = total + poke_all(p)
  end
  -- the factory editor after a capture, then the sink editor
  capture(p, oil_build())
  total = total + poke_all(p)
  go(p, "plan")
  if storage.players[1].draft then click(p, "editor_cancel") end
  click(p, "fac_new_sink")
  total = total + poke_all(p)
  t.truthy(total > 60, "poked " .. total .. " controls")
end)

t.test("gui: remaining controls", function()
  local p = boot()
  local id = saved_oil(p)
  go(p, "plan")
  click(p, "fac_capture")
  t.eq(p.cursor, TOOL)
  click(p, "fac_export_all")
  t.truthy(dialog(p))
  click(p, "dialog_close")
  click(p, "show_map", { id = id })
  t.eq(p.controller.type, defines.controllers.remote)
  t.truthy(win(p), "the switch to the map view doesn't close the window")
  click(p, "fac_new")
  local d = draft_of(p)
  t.eq(d.factory.kind, "factory")
  click(p, "editor_add_custom")
  click(p, "row_add", { mode = "dialog" })
  t.eq(#storage.players[1].dialog.rows, 2)
  click(p, "row_delete", { mode = "dialog", i = 2 })
  t.eq(#storage.players[1].dialog.rows, 1)
  mock.pick(p, mock.find(dialog(p), "row_signal", { mode = "dialog", i = 1 }), { type = "item", name = "iron-plate" })
  mock.type_text(p, mock.find(dialog(p), "row_rate", { mode = "dialog", i = 1 }), "60")
  click(p, "dlg_line_ok")
  local count = mock.find(scr(p), "editor_line_count")
  mock.type_text(p, count, "2")
  t.eq(d.factory.lines[1].count, 2)
  click(p, "editor_cancel")
  -- split dropdown and removal on a captured oil build
  capture(p, oil_build())
  d = draft_of(p)
  local dd = mock.find(scr(p), "split_item", { mode = "factory" })
  t.truthy(dd, "split item dropdown")
  local before = d.factory.splits[1].item
  local target = 1
  if dd.tags.cands[1] == before then target = 2 end
  mock.select(p, dd, target)
  t.truthy(d.factory.splits[1].item ~= before, "split item switched")
  t.eq(d.factory.result.status, "EXACT")
  click(p, "split_remove", { mode = "factory" })
  t.eq(#d.factory.splits, 0)
  t.eq(d.factory.result.status, "NEEDS_SPLIT")
  click(p, "problem_split", { mode = "factory" })
  t.eq(d.factory.result.status, "EXACT")
  click(p, "editor_cancel")
  -- settings: belt tier and one lane
  click(p, "open_settings")
  mock.select(p, mock.find(dialog(p), "set_max_belt"), 2)
  t.eq(settings.global["stoich-max-belt"].value, "transport-belt")
  click(p, "set_one_lane")
  t.eq(settings.global["stoich-one-lane"].value, true)
  click(p, "dialog_close")
  -- items tab collapse
  go(p, "stats")
  click(p, "items_collapse")
  click(p, "window_close")
  t.eq(win(p), nil)
end)

t.test("gui: idle machines can be deleted; add sink fixes surpluses", function()
  local p = boot()
  capture(p, oil_build())
  local d = draft_of(p)
  local idle
  for _, l in ipairs(d.factory.lines) do if l.idle then idle = l end end
  t.truthy(idle, "idle line from the empty assembler")
  click(p, "editor_delete_line", { line = idle.id })
  -- factory mode: a byproduct nobody consumes gets a void line
  mock.click(p, mock.find(scr(p), "editor_external", { item = "item/plastic-bar" }))
  t.eq(d.factory.result.status, "CONFLICT")
  click(p, "problem_sink", { mode = "factory", item = "item/plastic-bar" })
  t.eq(draft_of(p).factory.result.status, "EXACT")
  local void
  for _, l in ipairs(draft_of(p).factory.lines) do if l.label == "void plastic-bar" then void = l end end
  t.truthy(void, "void line added")
  click(p, "editor_delete_line", { line = void.id })
  mock.click(p, mock.find(scr(p), "editor_external", { item = "item/plastic-bar" }))
  t.eq(draft_of(p).factory.result.status, "EXACT")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- plan mode: a byproduct nothing uses offers a sink for it, a missing input nothing
  custom_factory("gear press", { ["item/plastic-bar"] = -1, ["item/iron-gear-wheel"] = 1, ["item/sulfur"] = 1 })
  add_sink(p, "iron-gear-wheel", 60)
  t.eq(mock.find(scr(p), "problem_sink", { mode = "plan", item = "fluid/crude-oil" }), nil, "no sink offered for a missing input")
  -- what the plan needs comes in and its byproduct goes out, all listed at once: show them all
  click(p, "plan_all_problems")
  click(p, "problem_sink", { mode = "plan", item = "item/sulfur" })
  t.eq(draft_of(p).factory.kind, "sink")
  t.eq(draft_of(p).factory.sink_items[1].key, "item/sulfur")
end)

t.test("gui: discard question for unsaved captures and edits", function()
  local p = boot()
  local id = saved_oil(p)
  capture(p, oil_build()) -- a new capture counts as unsaved work
  local captured = draft_of(p)
  -- capturing again over the unsaved capture asks; keep editing keeps it
  capture(p, oil_build())
  t.truthy(dialog(p), "discard question")
  t.truthy(draft_of(p) == captured, "capture kept while asking")
  click(p, "discard_keep")
  t.eq(dialog(p), nil)
  t.truthy(draft_of(p) == captured)
  t.truthy(p.opened == editor_win(p), "Esc / E back on the editor")
  -- asked again, discard: the new capture opens
  capture(p, oil_build())
  click(p, "discard_ok")
  t.truthy(draft_of(p) ~= captured, "new capture opened after discarding")
  t.eq(#p.translations, 3, "default-name translation requested for each capture")
  click(p, "editor_cancel")
  -- editing a saved factory: unchanged, another capture opens without a question
  click(p, "fac_edit", { id = id })
  capture(p, oil_build())
  t.eq(dialog(p), nil, "nothing to lose")
  click(p, "editor_cancel")
  -- changed, it asks
  click(p, "fac_edit", { id = id })
  mock.type_text(p, mock.find(scr(p), "editor_name"), "changed")
  capture(p, oil_build())
  t.truthy(dialog(p), "asks before capturing over a changed draft")
  t.eq(draft_of(p).factory.name, "changed")
  click(p, "discard_ok")
  t.truthy(draft_of(p).factory.name ~= "changed", "new capture opened")
end)

t.test("gui: the editor is its own window; closing it asks about unsaved changes", function()
  local p = boot()
  -- a capture opens the main window with the editor over it; Esc / E goes to the editor
  capture(p, oil_build())
  t.truthy(win(p) and editor_win(p), "both windows")
  t.truthy(p.opened == editor_win(p))
  t.truthy(mock.find(win(p), "fac_new"), "the plan stays usable under the editor")
  -- Esc on a fresh capture: asked, keep editing
  mock.press_esc(p)
  t.truthy(editor_win(p), "still open while asking")
  t.truthy(dialog(p), "discard question")
  t.truthy(mock.text(dialog(p)):find("<stoich.discard-close>", 1, true))
  click(p, "discard_keep")
  t.truthy(draft_of(p), "kept")
  t.truthy(p.opened == editor_win(p), "Esc / E back on the editor")
  -- the close button: asked, discard
  click(p, "child_close", nil, editor_win(p))
  click(p, "discard_ok")
  t.eq(editor_win(p), nil)
  t.eq(draft_of(p), nil)
  t.truthy(win(p), "the main window stays")
  t.truthy(p.opened == win(p))
  -- an unchanged saved factory closes without a question
  local id = saved_oil(p)
  click(p, "fac_edit", { id = id })
  mock.press_esc(p)
  t.eq(dialog(p), nil)
  t.eq(editor_win(p), nil)
  t.eq(draft_of(p), nil)
  -- closing the main window takes the editor with it, asking first when it has changes
  click(p, "fac_new_sink")
  mock.pick(p, mock.find(editor_win(p), "row_signal", { mode = "sink", i = 1 }), { type = "item", name = "coal" })
  mock.fire_custom("stoich-toggle-window", 1)
  t.truthy(win(p) and editor_win(p) and dialog(p), "asked before closing everything")
  click(p, "discard_ok")
  t.eq(win(p), nil)
  t.eq(editor_win(p), nil)
  t.eq(draft_of(p), nil, "sink draft dropped")
  -- and quietly when nothing changed
  open(p)
  click(p, "fac_edit", { id = id })
  click(p, "window_close")
  t.eq(win(p), nil)
  t.eq(editor_win(p), nil)
  t.eq(draft_of(p), nil)
  -- recapture: the windows hide while the tool is out, Esc / E don't close them
  open(p)
  click(p, "fac_edit", { id = id })
  click(p, "editor_recapture")
  t.eq(win(p).visible, false)
  t.eq(editor_win(p).visible, false)
  t.truthy(scr(p).stoich_hint, "a hint says what to do")
  mock.press_esc(p)
  t.truthy(draft_of(p), "kept while recapturing")
  capture(p, oil_build())
  t.truthy(editor_win(p).visible, "back with the new area")
  t.eq(scr(p).stoich_hint, nil, "hint gone")
  t.eq(win(p).visible, false, "the plan stays hidden under the editor")
  t.truthy(draft_of(p).factory.id == id, "same factory, recaptured")
  -- show on map closes the open GUI in the same tick; the editor stays
  click(p, "editor_show_map")
  t.truthy(editor_win(p) and draft_of(p), "kept for the trip to the map")
  game.tick = game.tick + 1
  click(p, "editor_cancel")
  t.eq(draft_of(p), nil)
end)

t.test("gui: an invalid factory is repaired by deleting its broken line", function()
  local p = boot()
  local id = saved_oil(p)
  prototypes.recipe["coal-liquefaction"] = nil
  mock.init.on_configuration_changed({})
  t.eq(storage.plans.nauvis.factories[id].result.status, "INVALID")
  go(p, "plan")
  click(p, "fac_edit", { id = id })
  local d = draft_of(p)
  t.eq(d.factory.result.status, "INVALID")
  local broken
  for _, l in ipairs(d.factory.lines) do if l.invalid then broken = l end end
  t.truthy(broken and broken.recipe == "coal-liquefaction")
  click(p, "editor_delete_line", { line = broken.id })
  t.eq(d.factory.invalid, nil)
  t.truthy(d.factory.result.status ~= "INVALID", "status " .. d.factory.result.status)
  -- the split on heavy oil lost a line; whatever is left to choose, choose it and save
  for _ = 1, 3 do
    if d.factory.result.status == "EXACT" then break end
    click(p, "problem_split", { mode = "factory" })
  end
  t.eq(d.factory.result.status, "EXACT")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(storage.plans.nauvis.factories[id].invalid, nil)
  t.eq(storage.plans.nauvis.factories[id].result.status, "EXACT")
end)

t.test("gui: split prompt offers every useful item in a dropdown", function()
  local p = boot()
  capture(p, oil_build())
  click(p, "split_remove", { mode = "factory" })
  local d = draft_of(p)
  t.eq(d.factory.result.status, "NEEDS_SPLIT")
  local cand = mock.named(scr(p), "stoich_cand")
  t.truthy(cand, "candidate dropdown")
  local cands = mock.find(scr(p), "problem_split", { mode = "factory" }).tags.cands
  t.truthy(#cands > 1)
  mock.select(p, cand, #cands)
  mock.click(p, mock.find(scr(p), "problem_split", { mode = "factory" }))
  t.eq(d.factory.splits[1].item, cands[#cands])
end)

t.test("gui: picker maps recipes to products; fluid flag only for custom names", function()
  local p = boot()
  open(p)
  go(p, "plan")
  click(p, "fac_new_sink")
  t.eq(mock.find(scr(p), "row_fluid", { mode = "sink" }), nil, "no fluid flag for an empty row")
  -- picking a recipe (as the signal picker allows) stores what it makes
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "sink", i = 1 }), { type = "recipe", name = "plastic-bar" })
  t.eq(draft_of(p).factory.sink_items[1].key, "item/plastic-bar")
  t.eq(mock.find(scr(p), "row_fluid", { mode = "sink" }), nil, "no fluid flag for a real item")
  click(p, "row_add", { mode = "sink" })
  mock.type_text(p, mock.find(scr(p), "row_text", { mode = "sink", i = 2 }), "space data", true)
  t.truthy(mock.find(scr(p), "row_fluid", { mode = "sink", i = 2 }), "fluid flag for the custom name")
  t.eq(mock.find(scr(p), "row_fluid", { mode = "sink", i = 1 }), nil)
end)

t.test("gui: editor groups items; shortage never shows below 0", function()
  local p = boot()
  capture(p, oil_build())
  local text = mock.text(scr(p))
  t.truthy(text:find("<stoich.items-inputs>", 1, true) and text:find("<stoich.items-outputs>", 1, true) and text:find("<stoich.items-inside>", 1, true))
  mock.click(p, mock.named(scr(p), "stoich_save"))
  local id
  for fid in pairs(storage.plans.nauvis.factories) do id = fid end
  add_sink(p, "plastic-bar", 60)
  go(p, "plan")
  close_plan()
  local r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT")
  t.truthy(r.shortage[id] < 0, "overbuilt in this plan")
  -- the "to build" cell reads a green tick, with the surplus in its tooltip
  local found = false
  for _, e in ipairs(mock.all(win(p))) do
    local tip = e.type == "label" and e.style.name == "bold_label" and e.tooltip
    -- { "", { "stoich.shortage-tooltip", ... }, "\n", { "stoich.surplus-tooltip", ... } }
    if type(tip) == "table" and type(tip[4]) == "table" and tip[4][1] == "stoich.surplus-tooltip" then
      found = true
      t.eq(e.caption, "✓")
      t.eq(e.style.font_color, require("scripts.gui.common").GREEN)
    end
  end
  t.truthy(found, "surplus shown in a tooltip")
end)

t.test("gui: belt display is a plain number, the slowest belt and how full it is", function()
  local p = boot()
  local common = require("scripts.gui.common")
  local ctx = common.ctx(p) -- mock: express belts not researched, so fast is the highest allowed
  local d = common.rate_display(ctx, 10, "item/iron-plate")
  t.eq(d.color, nil, "number not tinted")
  t.eq(d.belt, "[entity=transport-belt]", "the basic belt has its icon too")
  t.eq(common.rate_display(ctx, 20, "item/iron-plate").belt, "[entity=fast-transport-belt]")
  t.eq(d.fill, "67%")
  t.eq(d.tooltip[1], "stoich.belt-tooltip")
  local over = common.rate_display(ctx, 40, "item/iron-plate")
  t.eq(over.exceeds, true)
  t.eq(over.color, common.RED)
  t.eq(over.belt, "[entity=fast-transport-belt]")
  t.eq(over.fill, "1.33×")
  -- a plan-wide total may take several belts by design: same numbers, not red
  local total = common.rate_display(ctx, 40, "item/iron-plate", nil, { total = true })
  t.eq(total.color, nil)
  t.eq(total.fill_color, nil)
  t.eq(total.fill, "1.33×")
  t.eq(total.tooltip[1], "stoich.belt-total-tooltip")
  local fluid = common.rate_display(ctx, 400, "fluid/water")
  t.eq(fluid.belt, "—")
  t.eq(fluid.fill, "")
  -- the editor shows them as three columns, updated in place while balancing
  capture(p, oil_build())
  local lines = mock.named(scr(p), "stoich_lines")
  local any_rate = false
  for _, e in ipairs(mock.all(lines)) do
    if e.name and e.name:match("^out_%d+_belt$") and e.caption ~= "" then any_rate = true end
  end
  t.truthy(any_rate, "output belt cells filled")
end)

t.test("gui: statistics in its own window; one window size", function()
  local p = boot()
  saved_oil(p)
  open(p)
  go(p, "stats")
  t.truthy(stats_win(p) and win(p), "statistics over the main window")
  click(p, "items_collapse")
  -- closing the main window closes the statistics with it
  click(p, "window_close")
  t.eq(stats_win(p), nil)
  open(p)
  -- the same size on any screen, no size toggle
  t.eq(win(p).style.width, 960)
  t.eq(win(p).style.height, 680)
  t.eq(mock.find(win(p), "window_size"), nil)
  -- hide satisfied factories
  click(p, "plan_hide_ok")
  t.eq(storage.players[1].hide_ok, true)
end)

t.test("gui: a plan split is a row of the plan; its pencil opens the split window", function()
  local p = boot()
  saved_oil(p)
  saved_oil(p) -- a second design making the same items
  -- two factories with the same name, like several identical mines
  for _, f in pairs(storage.plans.nauvis.factories) do f.name = "Plastic bar" end
  add_sink(p, "plastic-bar", 60)
  go(p, "plan")
  close_plan()
  click(p, "problem_split", { mode = "plan" })
  t.truthy(split_win(p), "adding a plan split opens its window")
  t.truthy(p.opened == split_win(p))
  local text = mock.text(split_win(p))
  t.truthy(text:find("#", 1, true), "same-named factories get their id")
  click(p, "child_close", nil, split_win(p))
  t.eq(split_win(p), nil)
  -- the plan lists the split as a row: a "split" mark, one chip per factory with its share
  t.eq(mock.find(win(p), "split_slider", { mode = "plan" }), nil, "no sliders in the main window")
  t.truthy(mock.text(win(p)):find("<stoich.split-mark-usage>", 1, true), "a new plan split matches usage")
  local function chips()
    local out = {}
    for _, e in ipairs(mock.all(win(p))) do
      -- a split row's chips: a flow of factory icons (and its usage), no "→" as in a recipe
      local kids, arrow = e.parent and e.parent.children or {}, false
      for _, k in ipairs(kids) do if k.type == "label" and k.caption == "→" then arrow = true end end
      if e.type == "sprite-button" and e.style.name == "slot_button" and not arrow then out[#out + 1] = e end
    end
    return out
  end
  t.eq(#chips(), 2, "one icon per factory")
  t.eq(chips()[1].number + chips()[2].number, 100, "whole percents")
  -- the pencil opens the window again; set by hand, a dragged slider survives, the row follows
  click(p, "plan_split_edit")
  click(p, "split_match_usage", { mode = "plan" }, split_win(p))
  t.near(chips()[1].number + chips()[2].number, 100) -- by hand the shares show
  local slider = mock.find(split_win(p), "split_slider", { mode = "plan" })
  mock.slide(p, slider, 25)
  t.truthy(slider.valid, "slider survives")
  local found = false
  for _, e in ipairs(mock.all(win(p))) do
    if e.type == "sprite-button" and e.number and math.abs(e.number - 25) < 1e-9 then found = true end
  end
  t.truthy(found, "the plan row shows the new share")
  t.truthy(mock.text(win(p)):find("<stoich.split-mark>", 1, true), "set by hand")
  -- removing the split from its row closes its window
  click(p, "split_remove", { mode = "plan" }, win(p))
  t.eq(#storage.plans.nauvis.splits, 0)
  t.eq(split_win(p), nil, "window closed with its split")
end)

t.test("gui: one rate unit selector, in the settings dialog", function()
  local p = boot()
  open(p)
  t.eq(#mock.find_all(scr(p), "set_unit"), 0, "none in the window")
  click(p, "open_settings")
  local all = mock.find_all(p.gui.screen, "set_unit")
  t.eq(#all, 1, "only the one in settings")
  mock.select(p, all[1], 1)
  t.eq(p.mod_settings["stoich-rate-unit"].value, "s")
  t.eq(mock.named(dialog(p), "stoich_unit").selected_index, 1)
end)

t.test("gui: a new sink is named after its first item; the list marks sinks without renaming them", function()
  local p = boot()
  open(p)
  go(p, "plan")
  click(p, "fac_new_sink")
  local d = draft_of(p)
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "sink", i = 1 }), { type = "item", name = "coal" })
  t.eq(d.factory.name, "Coal")
  t.eq(mock.named(scr(p), "stoich_name").text, "Coal")
  local id = #p.translations
  mock.fire("on_string_translated", { player_index = 1, id = id, translated = true, result = "Coal (localised)", localised_string = p.translations[id] })
  t.eq(d.factory.name, "Coal (localised)")
  -- a typed name wins over later picks
  mock.type_text(p, mock.find(scr(p), "editor_name"), "Boilers")
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "sink", i = 1 }), { type = "item", name = "iron-plate" })
  t.eq(d.factory.name, "Boilers")
  mock.type_text(p, mock.find(scr(p), "row_rate", { mode = "sink", i = 1 }), "30")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  local name_label
  for _, e in ipairs(mock.all(scr(p))) do
    if e.type == "label" and e.caption == "Boilers" then name_label = e end
  end
  t.truthy(name_label, "name shown as is, no suffix")
  t.truthy(mock.text(scr(p)):find("<stoich.sink-mark>", 1, true), "marked next to the name")
  -- the sink row shows what it takes in as slots and an arrow with nothing after it; no rate fields
  local chip
  for _, e in ipairs(mock.all(scr(p))) do
    if e.type == "sprite-button" and e.sprite == "item/iron-plate" then chip = e end
  end
  t.truthy(chip, "iron plate slot")
  local chips = chip.parent.children
  t.eq(chips[#chips].caption, "→")
  for _, e in ipairs(mock.all(scr(p))) do t.truthy(e.type ~= "textfield" or e.tags.fp == "plan_filter", "only the filter is a text field") end
end)

local function gear_build(x0)
  local list = {}
  for i = 1, 3 do list[#list + 1] = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", x0 + i * 4, 40) end
  for i = 1, 2 do list[#list + 1] = mock.crafter("assembling-machine", "assembling-machine-2", "electronic-circuit", x0 + i * 4, 44) end
  return list
end

t.test("gui: recapture area replaces the open factory's contents", function()
  local p = boot()
  local id = saved_oil(p)
  go(p, "plan")
  click(p, "plan_copies", { id = id, delta = 1 })
  go(p, "plan")
  click(p, "fac_edit", { id = id })
  local d = draft_of(p)
  local name = d.factory.name
  click(p, "editor_recapture")
  t.eq(p.cursor, TOOL)
  t.eq(storage.players[1].recapture, true)
  -- select a different build: it replaces the lines in the open editor, no new factory, no question
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = gear_build(200), area = AREA, surface = mock.surface })
  t.eq(dialog(p), nil)
  t.truthy(draft_of(p) == d, "same draft")
  t.eq(d.factory.id, id)
  t.eq(d.factory.name, name, "name kept")
  local recipes = {}
  for _, l in ipairs(d.factory.lines) do recipes[l.recipe or "?"] = true end
  t.truthy(recipes["electronic-circuit"] and not recipes["plastic-bar"], "new contents")
  t.eq(storage.players[1].recapture, nil)
  t.eq(d.factory.result.status, "EXACT")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  local n = 0
  for _ in pairs(storage.plans.nauvis.factories) do n = n + 1 end
  t.eq(n, 1, "replaced in place")
  t.eq(storage.plans.nauvis.factories[id].copies, 2, "copies kept")
end)

t.test("gui: dropping the tool cancels a recapture", function()
  local p = boot()
  local id = saved_oil(p)
  go(p, "plan")
  click(p, "fac_edit", { id = id })
  click(p, "editor_recapture")
  t.eq(storage.players[1].recapture, true)
  p.clear_cursor() -- Q
  t.eq(storage.players[1].recapture, nil)
  click(p, "editor_cancel")
  -- a later capture opens a new factory as usual
  capture(p, gear_build(300))
  t.eq(draft_of(p).factory.id, nil)
end)

t.test("gui: a factory without an anchor offers to anchor its first line", function()
  local p = boot()
  open(p)
  go(p, "plan")
  click(p, "fac_new")
  click(p, "editor_add_custom")
  mock.pick(p, mock.find(dialog(p), "row_signal", { mode = "dialog", i = 1 }), { type = "item", name = "iron-plate" })
  mock.type_text(p, mock.find(dialog(p), "row_rate", { mode = "dialog", i = 1 }), "60")
  click(p, "dlg_line_ok")
  local d = draft_of(p)
  d.factory.anchors = {}
  click(p, "editor_external", { item = "item/iron-plate" })
  t.eq(d.factory.result.status, "NEEDS_SPLIT")
  click(p, "problem_anchor", { mode = "factory" })
  t.eq(d.factory.anchors[d.factory.lines[1].id], 1)
  t.eq(d.factory.result.status, "EXACT")
end)

t.test("gui: the editor window is one column, as tall as the main window", function()
  local p = boot()
  open(p)
  capture(p, oil_build())
  t.truthy(mock.named(editor_win(p), "stoich_lines"))
  t.truthy(mock.named(editor_win(p), "stoich_items_table"), "one items table")
  t.eq(editor_win(p).style.width, 900)
  t.eq(editor_win(p).style.height, 680)
end)

t.test("gui: the debug interface only exists when its hidden setting is on", function()
  boot()
  t.truthy(mock.interfaces["stoich"])
  t.eq(mock.interfaces["stoich-debug"], nil)
  local p = boot({ debug_interface = true })
  local debug = mock.interfaces["stoich-debug"]
  t.truthy(debug)
  -- act toggles a checkbox both ways when no value is given
  saved_oil(p)
  debug.open(p.index, "plan")
  local hide_ok = function() return mock.find(scr(p), "plan_hide_ok").state end
  local before = hide_ok()
  t.eq(debug.act(p.index, "plan_hide_ok", {}), true)
  t.eq(hide_ok(), not before)
  t.eq(debug.act(p.index, "plan_hide_ok", {}), true)
  t.eq(hide_ok(), before)
  -- the test world lacks mines for some inputs: sources (and voids) close its plan
  add_sink(p, "plastic-bar", 60)
  t.truthy(debug.plan_sources() > 0)
  t.truthy(next(debug.factories()), "the factories, for the screenshot driver")
  t.eq(table.concat(debug.plan_keys(), ","), "nauvis")
  t.eq(type(debug.splits("nauvis")), "table")
  -- a plan for a test without a player: a string's table in, balanced on demand
  local exchange, model = require("scripts.exchange"), require("scripts.model")
  local all = {}
  for _, id in ipairs(model.factory_ids("nauvis")) do all[#all + 1] = model.get(id) end
  t.eq(debug.import_plan("copy", exchange.pack(all, "nauvis")), #all)
  t.eq(debug.balance("copy").status, storage.plans.nauvis.result.status)
  t.eq(debug.balance("copy", true).status, storage.plans.nauvis.result.status)
  local none, why = debug.import_plan("copy", { fp = 99, factories = {} })
  t.eq(none, nil)
  t.eq(why, "newer-format")
  t.eq(debug.dialog(p.index), nil)
  click(p, "fac_new_recipe")
  t.eq(debug.dialog(p.index).kind, "recipe", "the open dialog's state")
  click(p, "dialog_close")
  t.truthy(storage.plans.nauvis.result.status ~= "CONFLICT")
  -- the two captures: a player's opens the editor on what the area has (the drivers'), the
  -- one without a player returns the factory
  local q = boot({ debug_interface = true })
  debug = mock.interfaces["stoich-debug"]
  mock.crafter("assembling-machine", "assembling-machine-2", "yumako-processing", 2, 2, { input = { { name = "yumako", count = 10, spoiled = 0.2 } } })
  debug.capture(q.index, { left_top = { x = 0, y = 0 }, right_bottom = { x = 4, y = 4 } })
  t.truthy(draft_of(q), "the player's capture opens a draft")
  t.eq(draft_of(q).factory.lines[1].recipe, "yumako-processing")
  local f = debug.capture_area("nauvis", { left_top = { x = 0, y = 0 }, right_bottom = { x = 4, y = 4 } })
  t.eq(f.lines[1].recipe, "yumako-processing")
  t.eq(f.result.status, "EXACT")
  t.truthy(f.holds["item/yumako"] > 0, "with what the machines hold")
end)

-- Plans per surface ---------------------------------------------------------------------------------

local function plan_count(key)
  local n = 0
  for _ in pairs(storage.plans[key] and storage.plans[key].factories or {}) do n = n + 1 end
  return n
end

local function selector(p) return mock.named(win(p), "stoich_plan_select") end

local function select_plan(p, key)
  local dd = selector(p)
  for i, k in ipairs(dd.tags.keys) do
    if k == key then return mock.select(p, dd, i) end
  end
  error("no plan " .. key .. " in the selector")
end

t.test("gui: each surface has its own plan; the window opens on the player's surface", function()
  local p = boot()
  local fulgora = mock.add_surface("fulgora", { planet = true })
  local floor = mock.add_surface("factory-floor-1") -- a modded surface, no planet
  p.surface = fulgora
  open(p)
  t.eq(storage.players[1].plan, "fulgora")
  local dd = selector(p)
  t.eq(#dd.items, 2, "the planets: nauvis and fulgora")
  t.eq(dd.items[dd.selected_index][2], "[planet=fulgora] ")
  -- a capture on Fulgora goes to Fulgora's plan
  local build = {}
  for i = 1, 3 do build[i] = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", i, 0, { surface = fulgora }) end
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = build, area = AREA, surface = fulgora })
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(plan_count("fulgora"), 1)
  t.eq(plan_count("nauvis"), 0)
  -- on the map of Nauvis (remote view: player.surface is the viewed one), it opens there
  mock.fire_custom("stoich-toggle-window", 1)
  p.surface = mock.surface
  open(p)
  t.eq(storage.players[1].plan, "nauvis")
  t.truthy(mock.text(win(p)):find("<stoich.empty-title>", 1, true), "Nauvis has nothing yet")
  select_plan(p, "fulgora")
  t.eq(storage.players[1].plan, "fulgora")
  t.truthy(mock.find(win(p), "fac_edit"), "Fulgora's factory listed")
  -- a surface that isn't a planet keeps the last choice...
  mock.fire_custom("stoich-toggle-window", 1)
  p.surface = floor
  open(p)
  t.eq(storage.players[1].plan, "fulgora")
  -- ...until something is captured there: then it has a plan, listed after the planets
  local m = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", 1, 0, { surface = floor })
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = { m }, area = AREA, surface = floor })
  t.eq(storage.players[1].plan, "factory-floor-1", "the editor's plan is the one shown")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(plan_count("factory-floor-1"), 1)
  t.eq(#selector(p).items, 3)
  -- the log says where each edit happened
  click(p, "open_log")
  t.truthy(mock.text(dialog(p)):find("[planet=fulgora]", 1, true), "planet icon in the log")
  t.truthy(mock.text(dialog(p)):find("factory-floor-1: ", 1, true), "surface name in the log")
  click(p, "dialog_close")
  -- a renamed surface keeps its plan; a deleted one is marked
  game.surfaces["factory-floor-1"] = nil
  floor.name = "floor-a"
  game.surfaces["floor-a"] = floor
  mock.fire("on_surface_renamed", { surface_index = floor.index, old_name = "factory-floor-1", new_name = "floor-a" })
  t.eq(plan_count("floor-a"), 1)
  t.eq(storage.players[1].plan, "floor-a")
  game.surfaces["floor-a"] = nil
  require("scripts.gui.window").refresh(p)
  local captions = selector(p).items
  local gone = false
  for _, c in ipairs(captions) do
    if type(c) == "table" and c[2] == "floor-a" then gone = true end
  end
  t.truthy(gone, "a surface that is gone still lists its plan")
end)

t.test("gui: voids and imports close the plan, from the toolbar or a problem", function()
  local p = boot()
  -- plates make iron and copper; science uses only iron, and copper cable nobody makes
  custom_factory("plates", { ["item/iron-plate"] = 1, ["item/copper-plate"] = 1 })
  custom_factory("science", { ["item/iron-plate"] = -1, ["item/copper-cable"] = -1, ["item/automation-science-pack"] = 1 })
  add_sink(p, "automation-science-pack", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  go(p, "plan")
  -- the missing cable comes in and the surplus copper goes out: both listed at once
  t.truthy(mock.find(win(p), "problem_boundary", { item = "item/copper-plate", kind = "void" }), "the copper byproduct, at once")
  t.eq(mock.find(win(p), "problem_boundary", { item = "item/copper-cable", kind = "void" }), nil, "nothing makes cable: no void")
  click(p, "problem_boundary", { item = "item/copper-cable", kind = "import" })
  t.eq(storage.plans.nauvis.result.status, "CONFLICT")
  click(p, "problem_boundary", { item = "item/copper-plate", kind = "void" })
  r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT")
  local void, import
  for _, f in pairs(storage.plans.nauvis.factories) do
    if f.kind == "void" then void = f elseif f.kind == "import" then import = f end
  end
  t.truthy(void and import)
  t.truthy(mock.text(win(p)):find("<stoich.void-button>", 1, true), "void row")
  t.truthy(mock.text(win(p)):find("<stoich.import-button>", 1, true), "import row")
  -- no copies for them
  t.eq(mock.find(win(p), "plan_copies", { id = void.id }), nil)
  -- statistics names them
  go(p, "stats")
  click(p, "items_toggle", { item = "item/copper-plate" })
  t.truthy(mock.find(scr(p), "items_open", { id = void.id }), "the void under copper plate")
  mock.press_esc(p)
  -- the toolbar's Void opens the plan's one void: items only, no rates
  click(p, "fac_boundary", { kind = "void" })
  t.eq(draft_of(p).factory.id, void.id, "the existing void")
  t.eq(mock.find(scr(p), "row_rate"), nil, "no rate column")
  click(p, "row_add", { mode = "boundary" })
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary", i = 2 }), { type = "item", name = "coal" })
  mock.click(p, mock.named(scr(p), "stoich_save"))
  local voids = {}
  for _, f in pairs(storage.plans.nauvis.factories) do
    if f.kind == "void" then voids[#voids + 1] = f end
  end
  t.eq(#voids, 1)
  t.eq(#voids[1].sink_items, 2)
  t.eq(storage.plans.nauvis.result.status, "EXACT")
  -- export / import strings are the icons now
  click(p, "fac_export_all")
  click(p, "dialog_close")
end)

t.test("gui: a void the plan is short for: can't balance, and the fix makes more instead", function()
  local p = boot()
  custom_factory("plates", { ["item/iron-plate"] = 1, ["item/copper-plate"] = 1 })
  custom_factory("science", { ["item/iron-plate"] = -2, ["item/automation-science-pack"] = 1 })
  add_sink(p, "copper-plate", 60)
  local draft = require("scripts.draft")
  draft.add_boundary_item("nauvis", "void", "item/iron-plate", 1)
  draft.add_boundary_item("nauvis", "void", "item/automation-science-pack", 1)
  require("scripts.gui.window").plan_changed("nauvis")
  go(p, "plan")
  t.eq(storage.plans.nauvis.result.status, "EXACT", "science is free: its void and the science held at 0")
  -- a sink on science fixes it: now iron is short and the void would have to make it; no
  -- rates keep every factory forwards, so the plan can't balance and says what closes it
  add_sink(p, "automation-science-pack", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  -- not "import iron plate": the plates factory runs more (the plan makes what it can) and
  -- the extra copper plate goes to the void
  t.eq(#r.fixes, 1)
  t.eq(r.fixes[1].item, "item/copper-plate")
  t.truthy(r.fixes[1].rate > 0, "left over: a void")
  local void = mock.find(win(p), "problem_boundary", { kind = "void" })
  t.truthy(void, "Void, one click")
  mock.click(p, void)
  t.eq(storage.plans.nauvis.result.status, "EXACT")
end)

t.test("gui: a void the equations put below 0 is named void short, with Import", function()
  local p = boot()
  -- nothing makes the plates the science uses, and the void has them: its rate is -2/s
  custom_factory("science", { ["item/iron-plate"] = -2, ["item/automation-science-pack"] = 1 })
  add_sink(p, "automation-science-pack", 60)
  require("scripts.draft").add_boundary_item("nauvis", "void", "item/iron-plate", 1)
  require("scripts.gui.window").plan_changed("nauvis")
  go(p, "plan")
  t.eq(storage.plans.nauvis.result.status, "NEGATIVE")
  t.truthy(mock.text(win(p)):find("<stoich.void-short>", 1, true), "named")
  click(p, "problem_boundary", { item = "item/iron-plate", kind = "import" })
  t.eq(storage.plans.nauvis.result.status, "EXACT")
end)

t.test("gui: a recipe factory, picked by item, with modules and beacons", function()
  local p = boot()
  open(p)
  click(p, "fac_new_recipe")
  t.eq(mock.find(dialog(p), "dlg_recipe_ok").enabled, false, "nothing picked yet")
  -- an item lists its recipes: its recycling first, then what makes it, then what uses it
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
  local dlg = storage.players[1].dialog
  t.eq(table.concat(dlg.recipes, ","), "copper-cable-recycling,copper-cable,electronic-circuit")
  t.eq(dlg.recipe, "copper-cable-recycling", "the recycling, picked at once")
  t.eq(dlg.machines[1], "recycler")
  t.eq(#mock.find_all(dialog(p), "dlg_module"), 4, "the recycler's four slots")
  mock.select(p, mock.find(dialog(p), "dlg_recipe_pick"), 3)
  t.eq(dlg.recipe, "electronic-circuit")
  t.eq(#mock.find_all(dialog(p), "dlg_module"), 2, "an assembler's two")
  mock.select(p, mock.find(dialog(p), "dlg_recipe_pick"), 1)
  -- a speed module, and two beacons with one each: 0.2 + 2 × 1.5 × 0.7071 × 0.2
  mock.pick(p, mock.find(dialog(p), "dlg_module", { slot = 1 }), "speed-module")
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "beacon_count" }), "2")
  mock.select(p, mock.find(dialog(p), "dlg_beacon"), 1)
  mock.pick(p, mock.find(dialog(p), "dlg_beacon_module", { slot = 1 }), "speed-module")
  local speed = 100 * (0.2 + 2 * 1.5 * 0.7071 * 0.2)
  t.truthy(mock.text(dialog(p)):find("<stoich.module-result>", 1, true), "the result shows")
  -- another machine keeps only the modules that still fit (the recycler has one machine)
  mock.select(p, mock.find(dialog(p), "dlg_machine"), 1)
  t.eq(dlg.modules[1], "speed-module")
  click(p, "dlg_recipe_ok")
  -- the editor opens on a factory of one line: a copy is one recycler
  local d = draft_of(p)
  t.truthy(d, "editor open")
  t.eq(#d.factory.lines, 1)
  local line = d.factory.lines[1]
  -- the line keeps its configuration, not totals
  t.eq(line.speed_pct, nil)
  t.eq(line.config.machine, "recycler")
  t.eq(line.config.modules[1].name, "speed-module")
  t.eq(line.config.beacon_count, 2)
  t.eq(line.config.beacon_modules[1].name, "speed-module")
  t.eq(line.machine, "recycler")
  -- 0.5 speed / 0.03125 s = 16 cables a second at base speed, an eighth of a plate each
  local crafts = 16 * (1 + speed / 100)
  t.near(line.flow["item/copper-cable"], -crafts, 1e-6)
  t.near(line.flow["item/copper-plate"], crafts / 8, 1e-6)
  -- worked out again from it: the same flow
  local again = require("scripts.scanner").line_flow(line, mock.force)
  t.map_near(again, line.flow, 1e-9, "recomputed")
  t.eq(d.factory.result.status, "EXACT")
  t.eq(d.factory.icon.type, "recipe")
  t.eq(#p.translations, 1, "named after the recipe once translated")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(draft_of(p), nil)
  t.eq(plan_count("nauvis"), 1)
end)

t.test("gui: a split between a factory and an import is set by hand, the import first", function()
  local p = boot()
  -- cables from plates; a recycler gives plates back; plates are also imported
  local cables = custom_factory("cables", { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 })
  local recycler = custom_factory("recycler", { ["item/copper-cable"] = -1, ["item/copper-plate"] = 0.125 })
  add_sink(p, "copper-cable", 120)
  require("scripts.draft").add_boundary_item("nauvis", "import", "item/copper-plate", 1)
  require("scripts.gui.window").plan_changed("nauvis")
  go(p, "plan")
  -- the plan settles it: recycling cable it needs would only raise the import
  t.eq(storage.plans.nauvis.result.status, "EXACT")
  t.near(storage.plans.nauvis.result.counts[recycler.id], 0, 1e-9)
  -- a split the player sets (or an older save has): the import first
  require("scripts.gui.scopes").plan.add_split(p, "item/copper-plate")
  local split = storage.plans.nauvis.splits[1]
  t.eq(split.match_usage, nil, "nothing built to match")
  t.eq(split.shares[recycler.id], 0)
  t.eq(storage.plans.nauvis.result.status, "EXACT")
  t.near(storage.plans.nauvis.result.counts[cables.id], 1)
  -- the plan's split row shows the import's share with the import's icon
  mock.press_esc(p)
  local import_chip = false
  for _, chip in ipairs(mock.find_all(win(p), "plan_split_edit")) do
    if chip.type == "sprite-button" and chip.sprite == "virtual-signal/signal-input" then import_chip = true end
  end
  t.truthy(import_chip, "the import's share shows its icon")
  click(p, "plan_split_edit", { item = "item/copper-plate" })
  local box = mock.find(split_win(p), "split_match_usage")
  t.eq(box.enabled, false)
  t.eq(box.tooltip[1], "stoich.split-match-usage-import")
  -- the import's share shows its rate
  t.truthy(mock.text(split_win(p)):find("/min", 1, true), "a rate, not copies")
  -- an old split that matched usage before the import came: a share moved by hand takes over
  split.match_usage = true
  require("scripts.gui.window").plan_changed("nauvis")
  mock.slide(p, mock.find(split_win(p), "split_slider", { line = recycler.id }), 10)
  t.eq(storage.plans.nauvis.splits[1].match_usage, nil)
end)

t.test("gui: one void per plan: made on first use, then opened; an imported one joins it", function()
  local p = boot()
  open(p)
  click(p, "fac_boundary", { kind = "void" })
  t.eq(draft_of(p).factory.id, nil, "a new void")
  t.eq(mock.named(scr(p), "stoich_save").enabled, false, "needs an item")
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary" }), { type = "item", name = "coal" })
  t.eq(draft_of(p).factory.name, "Void", "the plan's void, not named after its first item")
  t.eq(draft_of(p).factory.icon, nil)
  t.eq(mock.named(scr(p), "stoich_name"), nil, "no name field: one void per plan")
  t.truthy(mock.text(scr(p)):find("<stoich.void-button>", 1, true))
  mock.click(p, mock.named(scr(p), "stoich_save"))
  local id = next(storage.plans.nauvis.factories)
  click(p, "fac_boundary", { kind = "void" })
  t.eq(draft_of(p).factory.id, id, "opened, not made again")
  click(p, "editor_cancel")
  -- a string with a void of its own: its items join the plan's void
  local exchange = require("scripts.exchange")
  local other = require("scripts.draft").new_boundary("void")
  other.id, other.sink_items = 999, { { key = "item/iron-plate" }, { key = "item/coal" } }
  local text = exchange.encode(exchange.pack({ other }, "nauvis"))
  click(p, "fac_import")
  mock.type_text(p, mock.named(dialog(p), "stoich_import_text"), text)
  click(p, "fac_import_ok")
  local voids = {}
  for _, f in pairs(storage.plans.nauvis.factories) do
    if f.kind == "void" then voids[#voids + 1] = f end
  end
  t.eq(#voids, 1, "still one void")
  t.eq(#voids[1].sink_items, 2, "coal once, iron plate added")
  t.eq(storage.log[#storage.log].action[1], "stoich.log-merged")
  -- a save from before with two voids: the update merges them
  local stray = require("scripts.draft").new_boundary("void")
  stray.sink_items = { { key = "item/copper-plate" } }
  require("scripts.plan").balance_factory(stray)
  storage.plans.nauvis.factories[5000] = stray
  stray.id = 5000
  mock.init.on_configuration_changed({})
  voids = {}
  for _, f in pairs(storage.plans.nauvis.factories) do
    if f.kind == "void" then voids[#voids + 1] = f end
  end
  t.eq(#voids, 1, "merged on update")
  t.eq(#voids[1].sink_items, 3)
end)

t.test("gui: a plan that can't balance lists what would close it, with one-click fixes", function()
  local p = boot()
  -- a mine gives ore and stone together; stone becomes bricks nobody uses; ore is used
  custom_factory("mine", { ["item/iron-ore"] = 2, ["custom/stone"] = 1 })
  custom_factory("bricks", { ["custom/stone"] = -2, ["custom/brick"] = 1 })
  custom_factory("plates", { ["item/iron-ore"] = -1, ["item/iron-plate"] = 1 })
  add_sink(p, "iron-plate", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  t.eq(#r.fixes, 1, "a small plan: the search runs by itself")
  t.eq(r.complicated, nil)
  -- void the stone where it comes out, rather than make bricks only to void them
  t.eq(r.fixes[1].item, "custom/stone")
  t.near(r.fixes[1].rate, 0.5)
  t.eq(r.fixes[1].alternatives[1], "custom/brick")
  go(p, "plan")
  local text = mock.text(win(p))
  t.truthy(text:find("<stoich.fixes-explain>", 1, true), "explained")
  t.truthy(text:find("<stoich.fix-surplus>", 1, true), "a surplus row")
  t.eq(text:find("<stoich.conflict-item>", 1, true), nil, "not every item of the loop")
  t.truthy(mock.find(win(p), "problem_item", { item = "custom/brick" }), "the alternative, clickable")
  t.eq(mock.find(win(p), "problem_boundary", { item = "custom/stone", kind = "import" }), nil, "a surplus isn't imported")
  click(p, "problem_boundary", { item = "custom/stone", kind = "void" })
  t.eq(storage.plans.nauvis.result.status, "EXACT")
end)

t.test("gui: a recipe with many outputs still shows its input in the plan", function()
  local p = boot()
  -- one input, twelve outputs (scrap recycling): eight slots in the plan's recipe column
  local net = { ["custom/scrap"] = -15 }
  for i = 1, 12 do net["custom/out " .. i] = i end
  local f = custom_factory("scrap recycling", net)
  go(p, "plan")
  local shown = {}
  for _, chip in ipairs(mock.find_all(win(p), "plan_item")) do shown[chip.tags.item] = true end
  t.truthy(shown["custom/scrap"], "the input keeps a slot")
  local n = 0
  for _ in pairs(shown) do n = n + 1 end
  t.eq(n, 8, "one input and seven outputs")
  t.truthy(mock.text(win(p)):find("+5", 1, true), "the rest counted")
  -- and the other way round: many inputs, one output
  net = { ["custom/product"] = 1 }
  for i = 1, 12 do net["custom/in " .. i] = -i end
  custom_factory("assembly", net)
  go(p, "plan")
  shown = {}
  for _, chip in ipairs(mock.find_all(win(p), "plan_item")) do shown[chip.tags.item] = true end
  t.truthy(shown["custom/product"], "the output keeps a slot")
end)

t.test("gui: research changes nothing by itself; the plan offers Update all", function()
  local p = boot()
  local id = saved_oil(p)
  -- a factory captured before 0.5: its lines have no inputs and never change
  local old = custom_factory("old plastic", { ["item/plastic-bar"] = 2, ["fluid/petroleum-gas"] = -20, ["item/coal"] = -1 })
  local f = storage.plans.nauvis.factories[id]
  local plastic
  for _, line in ipairs(f.lines) do
    if line.recipe == "plastic-bar" then plastic = line end
    if line.recipe and not line.idle then t.truthy(line.variants, "a new capture keeps its inputs: " .. line.recipe) end
  end
  local before_flow = plastic.flow["item/plastic-bar"]
  go(p, "plan")
  mock.run_ticks(120)
  t.eq(mock.find(win(p), "notice_update_all"), nil, "nothing changed yet")
  -- research: +10% plastic
  mock.force.recipes["plastic-bar"].productivity_bonus = 0.1
  mock.fire("on_research_finished", { research = { name = "plastics-productivity" }, by_script = false })
  t.eq(plastic.flow["item/plastic-bar"], before_flow, "research changes nothing by itself")
  mock.run_ticks(60)
  t.truthy(mock.text(win(p)):find("<stoich.research-changes>", 1, true), "the notice")
  local pending = storage.pending.nauvis
  t.eq(#pending.factories, 1)
  t.eq(pending.factories[1].id, id)
  t.eq(pending.factories[1].lines, 1)
  -- another player has the factory open meanwhile
  local p2 = mock.new_player(2, { admin = true })
  mock.fire("on_player_joined_game", { player_index = 2 })
  go(p2, "plan")
  click(p2, "fac_edit", { id = id })
  t.truthy(draft_of(p2))
  local revision = f.revision
  click(p, "notice_update_all")
  f = storage.plans.nauvis.factories[id]
  for _, line in ipairs(f.lines) do
    if line.recipe == "plastic-bar" then plastic = line end
  end
  t.near(plastic.flow["item/plastic-bar"], before_flow * 1.1, 1e-9)
  t.eq(f.revision, revision + 1)
  t.eq(storage.plans.nauvis.factories[old.id].revision, old.revision, "the old factory is left alone")
  local last = storage.log[#storage.log]
  t.eq(last.action[1], "stoich.log-research-update")
  mock.run_ticks(60)
  t.eq(mock.find(win(p), "notice_update_all"), nil, "taken in")
  t.eq(storage.pending.nauvis, nil)
  -- their save would undo the update: the stale-save question
  mock.type_text(p2, mock.find(scr(p2), "editor_name"), "Oil 2")
  mock.click(p2, mock.named(scr(p2), "stoich_save"))
  t.truthy(mock.find(dialog(p2), "conflict_overwrite"), "stale save")
end)

t.test("gui: only players who can edit see Update all", function()
  local p = boot({ edit = "admins" })
  local p2 = mock.new_player(2, { admin = false })
  mock.fire("on_player_joined_game", { player_index = 2 })
  saved_oil(p)
  mock.force.recipes["plastic-bar"].productivity_bonus = 0.2
  mock.fire("on_research_finished", { research = { name = "x" }, by_script = true })
  mock.run_ticks(60)
  go(p2, "plan")
  t.truthy(mock.text(win(p2)):find("<stoich.research-changes>", 1, true), "they see the notice")
  t.eq(mock.find(win(p2), "notice_update_all"), nil, "but not the button")
  go(p, "plan")
  t.truthy(mock.find(win(p), "notice_update_all"))
end)

t.test("gui: the recipe dialog with quality: recipe, machine, module and beacon tiers", function()
  local p = boot({ quality = true })
  open(p)
  click(p, "fac_new_recipe")
  t.eq(mock.find(dialog(p), "dlg_quality"), nil, "no quality in the plan: no pickers")
  -- quality before anything has it, for this dialog
  mock.check(p, mock.find(dialog(p), "dlg_quality_toggle"), true)
  t.truthy(mock.find(dialog(p), "dlg_quality", { field = "recipe_quality" }))
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
  local dlg = storage.players[1].dialog
  t.eq(dlg.recipe, "copper-cable-recycling")
  local function pick_tier(field, name)
    local dd = mock.find(dialog(p), "dlg_quality", { field = field })
    for i, q in ipairs(dd.tags.choices) do
      if q == name then mock.select(p, dd, i) end
    end
  end
  pick_tier("recipe_quality", "rare")
  t.eq(dlg.recipe_quality, "rare")
  pick_tier("machine_quality", "uncommon")
  t.eq(dlg.machine_quality, "uncommon")
  pick_tier("recipe_quality", "normal")
  t.eq(dlg.recipe_quality, nil, "normal is no tier")
  pick_tier("recipe_quality", "rare")
  -- module pickers carry a tier
  local slot = mock.find(dialog(p), "dlg_module", { slot = 1 })
  t.eq(slot.elem_type, "item-with-quality")
  mock.pick(p, slot, { name = "quality-module", quality = "legendary" })
  t.eq(dlg.modules[1], "quality-module")
  t.eq(dlg.module_qualities[1], "legendary")
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "beacon_count" }), "1")
  pick_tier("beacon_quality", "epic")
  t.eq(dlg.beacon_quality, "epic")
  mock.pick(p, mock.find(dialog(p), "dlg_beacon_module", { slot = 1 }), { name = "speed-module", quality = "normal" })
  t.eq(dlg.beacon_module_qualities[1], nil)
  t.truthy(mock.text(dialog(p)):find("<stoich.quality-split>", 1, true), "where the products land")
  click(p, "dlg_recipe_ok")
  local line = draft_of(p).factory.lines[1]
  t.eq(line.recipe_quality, "rare")
  t.eq(line.config.machine_quality, "uncommon")
  t.eq(line.config.modules[1].quality, "legendary")
  -- rare cable in; rare plates out and some epic and legendary
  t.truthy(line.flow["item/copper-cable|rare"] < 0, "rare cable in")
  t.truthy(line.flow["item/copper-plate|rare"] > 0)
  t.truthy(line.flow["item/copper-plate|epic"] > 0)
  t.truthy(line.flow["item/copper-plate|legendary"] > 0)
  t.eq(line.flow["item/copper-plate"], nil)
  -- an uncommon recycler at 0.5 × 1.3 speed, the epic beacon's speed module
  local speed = 0.5 * 1.3 * (1 + (-0.05) + (1.5 + 0.2 * 3) * 0.2)
  local crafts = speed / 0.03125
  t.near(line.flow["item/copper-cable|rare"], -crafts, 1e-9)
  -- the chance: the legendary module's 2.5%, less the beacon's speed module malus (1% × 2.1)
  local chance = 0.025 - 0.01 * (1.5 + 0.2 * 3)
  t.near(line.flow["item/copper-plate|epic"], crafts / 8 * chance * 0.9, 1e-9)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- now the plan has quality: the next dialog shows the pickers at once
  go(p, "plan")
  click(p, "fac_new_recipe")
  t.truthy(mock.find(dialog(p), "dlg_quality"), "the plan has quality")
  t.eq(mock.find(dialog(p), "dlg_quality_toggle"), nil)
  click(p, "dialog_close")
end)

t.test("gui: the recipe dialog's Every quality makes a line (a factory) per unlocked quality", function()
  local p = boot({ quality = true })
  mock.force.locked.legendary = true
  open(p)
  local function every_quality()
    mock.check(p, mock.find(dialog(p), "dlg_quality_toggle"), true)
    mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
    local dd = mock.find(dialog(p), "dlg_quality", { field = "recipe_quality" })
    t.eq(dd.tags.choices[#dd.tags.choices], "*", "the last choice")
    for _, q in ipairs(dd.tags.choices) do t.truthy(q ~= "legendary", "locked: not offered") end
    local n = #dd.tags.choices
    mock.select(p, dd, n)
    local dlg = storage.players[1].dialog
    t.truthy(dlg.every_quality)
    t.eq(dlg.recipe_quality, nil)
    t.eq(mock.find(dialog(p), "dlg_quality", { field = "recipe_quality" }).selected_index, n, "stays picked")
    mock.pick(p, mock.find(dialog(p), "dlg_module", { slot = 1 }), { name = "quality-module", quality = "rare" })
    click(p, "dlg_recipe_ok")
  end
  -- in the editor: four lines of one factory, each its own recipe quality, the same modules
  click(p, "fac_new")
  click(p, "editor_add_recipe")
  every_quality()
  local lines = draft_of(p).factory.lines
  t.eq(#lines, 4)
  local tiers = {}
  for i, line in ipairs(lines) do
    tiers[i] = line.recipe_quality or "normal"
    t.eq(line.config.modules[1].quality, "rare")
    t.truthy(line.flow["item/copper-cable" .. (line.recipe_quality and ("|" .. line.recipe_quality) or "")] < 0, "its own quality of cable in")
  end
  t.eq(table.concat(tiers, " "), "normal uncommon rare epic")
  click(p, "editor_cancel")
  -- from the toolbar: four factories saved at once, the plan balance sets their copies
  go(p, "plan")
  click(p, "fac_new_recipe")
  every_quality()
  t.eq(dialog(p), nil)
  local names = {}
  for _, f in pairs(storage.plans.nauvis.factories) do
    names[#names + 1] = f.name
    t.eq(f.result.status, "EXACT")
  end
  table.sort(names)
  t.eq(table.concat(names, ", "), "Copper cable recycling, Copper cable recycling (Epic), Copper cable recycling (Rare), Copper cable recycling (Uncommon)")
  t.eq(p.printed[#p.printed][1], "stoich.every-quality-added")
end)

t.test("gui: a capture reads recipe, machine and quality chance; research of a tier changes it", function()
  local p = boot({ quality = true })
  local list = {}
  for i = 1, 3 do
    list[#list + 1] = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", i * 3, 0,
      { recipe_quality = "rare", quality = "legendary", effects = { quality = 0.1 } })
  end
  list[#list + 1] = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", 12, 0)
  capture(p, list)
  local f = draft_of(p).factory
  local rare, plain
  for _, line in ipairs(f.lines) do
    if line.recipe_quality == "rare" then rare = line else plain = line end
  end
  t.eq(rare.count, 3)
  t.eq(rare.machine_quality, "legendary")
  t.eq(rare.key, "recipe|copper-cable|assembling-machine-2|rare|legendary")
  t.eq(plain.key, "recipe|copper-cable|assembling-machine-2", "a normal machine keeps its old key")
  -- legendary assembler 2: 0.75 × 2.5 speed; 2 cables a craft, rolled from rare at 10%
  local crafts = 0.75 * 2.5 / 0.5
  t.near(rare.flow["item/copper-plate|rare"], -crafts, 1e-9)
  t.near(rare.flow["item/copper-cable|rare"], 2 * crafts * 0.9, 1e-9)
  t.near(rare.flow["item/copper-cable|epic"], 2 * crafts * 0.09, 1e-9)
  t.near(rare.flow["item/copper-cable|legendary"], 2 * crafts * 0.01, 1e-9)
  t.eq(rare.variants[1].quality_chance, 0.1)
  local scanner = require("scripts.scanner")
  t.map_near(scanner.line_flow(rare, mock.force), rare.flow, 1e-12, "worked out again")
  t.map_near(plain.flow, { ["item/copper-plate"] = -1.5, ["item/copper-cable"] = 3 }, 1e-12, "no quality: as before")
  -- the build is named and anchored after its highest output tier: the rare line's
  t.eq(f.anchors[rare.id], 3)
  t.eq(f.icon.name, "copper-cable")
  -- legendary locked (a modded reset, say): rolls stop at epic
  mock.force.locked.legendary = true
  local after = scanner.line_flow(rare, mock.force)
  t.near(after["item/copper-cable|epic"], 2 * crafts * 0.1, 1e-9)
  t.eq(after["item/copper-cable|legendary"], nil)
end)

t.test("gui: a plan without quality looks exactly as before quality (0.4)", function()
  local now = require("tests.no_quality_scenario")(mock)
  local h = assert(io.open(TEST_ROOT .. "/tests/fixtures/no_quality_snapshot.txt"))
  local before = h:read("*a")
  h:close()
  if now ~= before then
    -- the first line that differs
    local a, b = {}, {}
    for line in before:gmatch("[^\n]*") do a[#a + 1] = line end
    for line in now:gmatch("[^\n]*") do b[#b + 1] = line end
    for i = 1, math.max(#a, #b) do
      if a[i] ~= b[i] then t.eq(b[i], a[i], "line " .. i) end
    end
  end
end)

t.test("gui: a plan with quality: switch, conditions, Void all, any-quality marks, filters", function()
  local p = boot({ quality = true })
  -- a void before anything has quality: the switch turns quality on for the plan
  go(p, "plan")
  click(p, "fac_boundary", { kind = "void" })
  t.eq(mock.find(scr(p), "row_quality"), nil, "no quality yet")
  mock.click(p, mock.find(scr(p), "editor_quality_toggle"))
  t.eq(storage.plans.nauvis.quality, true)
  -- the picker gives the tier (as the game's do); a comparator next to it the condition
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary" }), { type = "item", name = "copper-plate", quality = "rare" })
  local row = draft_of(p).factory.sink_items[1]
  t.eq(row.key, "item/copper-plate|rare") t.eq(row.quality, nil)
  local function compare(op)
    local dd = mock.find(scr(p), "row_quality", { mode = "boundary" })
    t.truthy(dd, "the comparator")
    for i, c in ipairs(require("scripts.gui.common").COMPARATORS) do
      if c == op then mock.select(p, dd, i) return end
    end
  end
  compare(">=")
  t.eq(row.key, "item/copper-plate") t.eq(row.quality, ">=rare")
  t.truthy(mock.text(editor_win(p)):find("<stoich.quality-at-least>", 1, true), "the row says which qualities")
  t.eq(mock.find(scr(p), "row_signal", { mode = "boundary" }).elem_value.quality, "rare", "the picker shows the tier")
  -- another tier on the picker keeps the comparator
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary" }), { type = "item", name = "copper-plate", quality = "epic" })
  t.eq(row.key, "item/copper-plate") t.eq(row.quality, ">=epic")
  compare("=")
  t.eq(row.key, "item/copper-plate|epic", "one tier is the item's own key") t.eq(row.quality, nil)
  compare("any")
  t.eq(row.key, "item/copper-plate") t.eq(row.quality, "any")
  click(p, "editor_cancel")

  -- gears with quality modules: four tiers nothing uses
  local gears = custom_factory("Gears", { ["item/iron-plate"] = -2, ["item/iron-gear-wheel"] = 0.9, ["item/iron-gear-wheel|uncommon"] = 0.09,
    ["item/iron-gear-wheel|rare"] = 0.009, ["item/iron-gear-wheel|epic"] = 0.0009, ["item/iron-gear-wheel|legendary"] = 0.0001 })
  custom_factory("Plates", { ["item/iron-plate"] = 1 })
  -- a sink for normal gears: its row picks a tier
  go(p, "plan")
  click(p, "fac_new_sink")
  -- a sink row has no comparator: its picker's tier is what it asks for
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "sink" }), { type = "item", name = "iron-gear-wheel", quality = "rare" })
  t.eq(draft_of(p).factory.sink_items[1].key, "item/iron-gear-wheel|rare")
  t.eq(mock.find(scr(p), "row_quality", { mode = "sink" }), nil)
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "sink" }), { type = "item", name = "iron-gear-wheel", quality = "normal" })
  t.eq(draft_of(p).factory.sink_items[1].key, "item/iron-gear-wheel")
  mock.type_text(p, mock.find(scr(p), "row_rate", { mode = "sink" }), "54")
  mock.type_text(p, mock.find(scr(p), "editor_name"), "Gears out")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  go(p, "plan")
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  -- one problem row for the four tiers, with Void all
  local voids = {}
  for _, b in ipairs(mock.find_all(win(p), "problem_boundary")) do
    if b.tags.kind == "void" and b.tags.keys and #b.tags.keys == 4 then voids[#voids + 1] = b end
  end
  t.eq(#voids, 1, "one Void all for the tiers")
  t.truthy(mock.text(win(p)):find("<stoich.void-all>", 1, true))
  mock.click(p, voids[1])
  r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT", "one click closes the plan")
  local void
  for _, f in pairs(storage.plans.nauvis.factories) do if f.kind == "void" then void = f end end
  t.eq(#void.sink_items, 1, "one row (the void was made by the click)")
  t.eq(void.sink_items[1].key, "item/iron-gear-wheel")
  t.eq(void.sink_items[1].quality, ">=uncommon")
  -- the plan's chips: the gears' outputs as one icon with the any-quality mark
  go(p, "plan")
  local marks = 0
  for _, e in ipairs(mock.all(win(p))) do
    if e.type == "sprite" and e.sprite == "utility/any_quality" then marks = marks + 1 end
  end
  t.truthy(marks >= 2, "the gears' tiers and the void's items carry the mark")
  -- statistics: gears as one row, opening to their tiers; the filter lists some tiers only
  click(p, "open_stats")
  local base = mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel", base = true })
  t.truthy(base, "a row for the item")
  t.eq(mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|rare" }), nil, "its tiers closed")
  local pane = mock.named(stats_win(p), "stoich_items_pane")
  mock.click(p, base)
  t.truthy(mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|rare" }), "open")
  -- opened in place: the same scroll pane (a rebuild scrolls away from the row)
  t.truthy(pane.valid, "not rebuilt")
  mock.click(p, mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|rare" }))
  t.truthy(pane.valid)
  local function table_text() return mock.text(mock.named(stats_win(p), "stoich_items_table")) end
  local in_place = table_text()
  require("scripts.gui.items").refresh(p)
  t.eq(table_text(), in_place, "the same rows as a rebuild")
  -- closed again in place: the rare gears' sources and then the qualities go
  pane = mock.named(stats_win(p), "stoich_items_pane")
  mock.click(p, mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|rare" }))
  mock.click(p, mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel", base = true }))
  t.truthy(pane.valid)
  t.eq(mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|rare" }), nil, "closed")
  local closed = table_text()
  require("scripts.gui.items").refresh(p)
  t.eq(table_text(), closed, "the same rows as a rebuild, closed")
  mock.click(p, mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel", base = true }))
  -- a drop-down of Any quality (first, the default) or one quality
  local function filter() return mock.find(stats_win(p), "items_quality") end
  t.eq(filter().tags.choices[1], "*")
  t.eq(filter().selected_index, 1, "any quality")
  local epic
  for i, q in ipairs(filter().tags.choices) do if q == "epic" then epic = i end end
  mock.select(p, filter(), epic)
  t.eq(storage.players[1].stats_quality, "epic")
  t.eq(filter().selected_index, epic, "stays picked")
  t.eq(mock.find(stats_win(p), "items_toggle", { item = "item/iron-plate" }), nil, "normal plates filtered out")
  t.truthy(mock.find(stats_win(p), "items_toggle", { item = "item/iron-gear-wheel|epic" }), "epic gears, a row of their own")
  mock.select(p, filter(), 1)
  t.eq(storage.players[1].stats_quality, nil, "back to any quality")
  t.truthy(mock.find(stats_win(p), "items_toggle", { item = "item/iron-plate" }), "every quality again")
  mock.press_esc(p)
  -- the editor's items: one row for the tiers, External for all of them
  click(p, "fac_edit", { id = gears.id })
  local toggle = mock.find(scr(p), "editor_items_toggle", { item = "item/iron-gear-wheel" })
  t.truthy(toggle)
  mock.click(p, toggle)
  t.truthy(mock.find(scr(p), "editor_external", { item = "item/iron-gear-wheel|epic" }), "the tiers' rows")
  local all
  for _, e in ipairs(mock.find_all(scr(p), "editor_external")) do
    if e.tags.keys then all = e end
  end
  t.eq(all.state, true, "all external (as custom_factory makes them)")
  mock.click(p, all)
  local f = draft_of(p).factory
  for _, q in ipairs({ "", "|uncommon", "|rare", "|epic", "|legendary" }) do
    t.eq(f.external["item/iron-gear-wheel" .. q], nil, "every tier: " .. q)
  end
  t.eq(f.external["item/iron-plate"], true, "the other item stays")
end)

t.test("gui: a string from Space Age with tiers this game lacks: invalid, never a crash", function()
  local p = boot() -- no quality mod: normal only
  local exchange = require("scripts.exchange")
  local data = { fp = 2, kind = "plan", splits = {}, factories = { {
    name = "Rare gears", kind = "factory", copies = 1, next_line_id = 2, anchors = { { 1, 1 } }, external = { "item/iron-plate", "item/iron-gear-wheel" },
    lines = { { id = 1, kind = "recipe", recipe = "copper-cable", machine = "assembling-machine-2", count = 1, manual = true,
      flow = { ["item/copper-plate"] = -1, ["item/copper-cable"] = 2 },
      recipe_quality = "rare",
      config = { machine = "assembling-machine-2", machine_quality = "epic", modules = { { slot = 1, name = "speed-module", quality = "legendary" } } } } },
  } } }
  local unpacked = assert(exchange.unpack(data))
  exchange.add_to_plan(unpacked, 1, "nauvis")
  local f
  for _, x in pairs(storage.plans.nauvis.factories) do f = x end
  t.truthy(f.invalid, "its tiers don't exist here")
  -- research and the once-a-second check: no error
  mock.fire("on_research_finished", { research = { name = "x" }, by_script = true })
  mock.run_ticks(120)
  t.eq(storage.pending.nauvis, nil)
  mock.init.on_configuration_changed()
  go(p, "plan")
end)

t.test("gui: tiers picked in the dialog don't count once its Quality is off", function()
  local p = boot({ quality = true })
  open(p)
  click(p, "fac_new_recipe")
  mock.check(p, mock.find(dialog(p), "dlg_quality_toggle"), true)
  mock.pick(p, mock.find(dialog(p), "dlg_recipe"), "copper-cable")
  local dd = mock.find(dialog(p), "dlg_quality", { field = "machine_quality" })
  mock.select(p, dd, 3)
  local dlg = storage.players[1].dialog
  t.truthy(dlg.machine_quality)
  mock.check(p, mock.find(dialog(p), "dlg_quality_toggle"), false)
  t.eq(dlg.machine_quality, nil)
  click(p, "dlg_recipe_ok")
  t.eq(draft_of(p).factory.lines[1].config.machine_quality, nil)
end)

t.test("gui: a plan too complicated to search after every change gets Find a fix", function()
  local p = boot()
  local plan = require("scripts.plan")
  local plan_lp = require("scripts.plan_lp")
  local budget = plan_lp.AUTO_WORK
  plan_lp.AUTO_WORK = 0 -- no work allowed: the search waits for the button
  custom_factory("mine", { ["item/iron-ore"] = 2, ["custom/stone"] = 1 })
  custom_factory("bricks", { ["custom/stone"] = -2, ["custom/brick"] = 1 })
  custom_factory("plates", { ["item/iron-ore"] = -1, ["item/iron-plate"] = 1 })
  add_sink(p, "iron-plate", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  t.eq(r.complicated, true)
  t.eq(r.fixes, nil)
  go(p, "plan")
  t.truthy(mock.text(win(p)):find("<stoich.find-fix-explain>", 1, true))
  click(p, "problem_find_fix", { mode = "plan" })
  r = storage.plans.nauvis.result
  t.eq(#r.fixes, 1, "the full search")
  t.eq(r.fixes[1].item, "custom/stone")
  t.eq(mock.find(win(p), "problem_find_fix"), nil, "found: the button is gone")
  -- the next change balances again: complicated again
  click(p, "plan_copies", { delta = 1 })
  t.eq(storage.plans.nauvis.result.complicated, true)
  -- the search is an edit (its result is the plan's, for everyone): not for a viewer
  settings.global["stoich-edit-permission"].value = "admins"
  local p2 = mock.new_player(2, { admin = false })
  mock.fire("on_player_joined_game", { player_index = 2 })
  go(p2, "plan")
  local button = mock.find(win(p2), "problem_find_fix")
  t.eq(button.enabled, false)
  -- (and the handler checks again: the setting can change under an open window)
  require("scripts.gui.common").handlers.problem_find_fix(p2, button)
  t.eq(storage.plans.nauvis.result.complicated, true, "nothing searched")
  t.eq(storage.plans.nauvis.result.fixes, nil)
  settings.global["stoich-edit-permission"].value = "everyone"
  plan_lp.AUTO_WORK = budget
end)

t.test("gui: a void named after its first item by an older version shows as the plan's Void", function()
  local p = boot()
  custom_factory("plates", { ["item/iron-plate"] = 1, ["item/copper-plate"] = 1 })
  local draft = require("scripts.draft")
  draft.add_boundary_item("nauvis", "void", "item/copper-plate", 1)
  local void = draft.boundary_of("nauvis", "void")
  -- as 0.4 left it
  void.name, void.icon = "Copper plate", { type = "item", name = "copper-plate" }
  require("scripts.gui.window").plan_changed("nauvis")
  go(p, "plan")
  local text = mock.text(win(p))
  t.truthy(text:find("<stoich.void-button>", 1, true), "shown as Void")
  t.eq(text:find("Copper plate", 1, true), nil, "not by its old name")
  local bin = false
  for _, e in ipairs(mock.all(win(p))) do
    if e.type == "sprite" and e.sprite == "virtual-signal/signal-trash-bin" then bin = true end
  end
  t.truthy(bin, "with the bin icon")
end)

t.test("gui: the recipe dialog copies a machine's modules and beacons from the map; the recipe stays", function()
  local p = boot({ quality = true })
  local recycler = mock.crafter("furnace", "recycler", nil, 5, 5, {
    modules = { { "quality-module", "legendary" }, { "quality-module", "legendary" }, { "speed-module" } },
    beacons = { { name = "beacon", quality = "rare", modules = { { "speed-module" }, { "speed-module" } } },
      { name = "beacon", quality = "rare", modules = { { "speed-module" }, { "speed-module" } } } },
  })
  open(p)
  click(p, "fac_new_recipe")
  t.eq(mock.find(dialog(p), "dlg_pick_machine").enabled, false, "a recipe first")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
  local dlg = storage.players[1].dialog
  t.eq(dlg.recipe, "copper-cable-recycling")
  click(p, "dlg_pick_machine")
  t.eq(dialog(p), nil, "out of the way while picking")
  t.eq(p.cursor, TOOL)
  t.truthy(p.gui.screen.stoich_hint, "a hint says what to do")
  -- the player drags over the recycler
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = { recycler }, area = AREA, surface = mock.surface })
  t.truthy(dialog(p), "back")
  dlg = storage.players[1].dialog
  t.eq(dlg.recipe, "copper-cable-recycling", "the recipe stays")
  t.eq(dlg.machines[dlg.machine_index], "recycler")
  t.eq(dlg.modules[1], "quality-module") t.eq(dlg.module_qualities[1], "legendary")
  t.eq(dlg.modules[3], "speed-module") t.eq(dlg.module_qualities[3], nil)
  t.eq(dlg.modules[4], nil, "an empty slot")
  t.eq(dlg.beacon, "beacon") t.eq(dlg.beacon_quality, "rare") t.eq(dlg.beacon_count, 2)
  t.eq(dlg.beacon_modules[2], "speed-module")
  t.eq(dlg.quality, true, "tiers show")
  t.eq(p.cursor, nil)
  click(p, "dlg_recipe_ok")
  local line = draft_of(p).factory.lines[1]
  t.eq(line.config.modules[1].quality, "legendary")
  t.eq(line.config.beacon_count, 2)
  -- a machine that can't make the recipe: said so, nothing copied
  click(p, "editor_cancel")
  go(p, "plan")
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
  click(p, "dlg_pick_machine")
  local am = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", 9, 9, { modules = { { "speed-module" } } })
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = { am }, area = AREA, surface = mock.surface })
  t.eq(storage.players[1].dialog.modules[1], nil)
  t.truthy(#p.printed > 0, "told")
  -- dropping the tool brings the dialog back as it was
  click(p, "dlg_pick_machine")
  p.clear_cursor()
  t.truthy(dialog(p), "back after Q")
  t.eq(storage.players[1].pick_machine, nil)
end)

t.test("gui: a machine with a burner takes its fuel: captured, in the dialog, copied from a machine", function()
  local p = boot()
  -- two furnaces on coal and one on wood: 90 kW each, 4 MJ and 2 MJ an item
  local furnaces = {
    mock.crafter("furnace", "stone-furnace", "iron-plate", 0, 0, { fuel = "coal" }),
    mock.crafter("furnace", "stone-furnace", "iron-plate", 1, 0, { fuel = "coal" }),
    mock.crafter("furnace", "stone-furnace", "iron-plate", 2, 0, { fuel = "wood", consumption = 0.5 }),
  }
  capture(p, furnaces)
  local line = draft_of(p).factory.lines[1]
  t.eq(line.count, 3)
  t.near(line.flow["item/iron-plate"], 1 / 3.2)
  t.near(line.flow["item/coal"], -(2 * 90000 / 4e6) / 3, 1e-12, "the average of the three")
  t.near(line.flow["item/wood"], -(90000 * 1.5 / 2e6) / 3, 1e-12, "with its consumption effect")
  t.eq(#line.variants, 2, "the fuel is part of what a machine is worked out from")
  t.map_near(require("scripts.scanner").line_flow(line, mock.force), line.flow, 1e-12, "worked out again: the same")
  t.eq(draft_of(p).factory.external["item/coal"], true, "an input of the factory")
  t.eq(draft_of(p).factory.result.status, "EXACT")
  click(p, "editor_cancel")
  -- by hand: the dialog asks what a furnace burns (the first by name until the player picks)
  open(p)
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "iron-ore")
  local dlg = storage.players[1].dialog
  t.eq(dlg.recipe, "iron-plate")
  t.eq(dlg.fuel, "coal")
  mock.pick(p, mock.find(dialog(p), "dlg_fuel"), "wood")
  t.eq(storage.players[1].dialog.fuel, "wood")
  -- copied from a machine: its fuel too
  click(p, "dlg_pick_machine")
  mock.fire("on_player_selected_area", { player_index = 1, item = TOOL, entities = { furnaces[1] }, area = AREA, surface = mock.surface })
  t.eq(storage.players[1].dialog.fuel, "coal")
  mock.pick(p, mock.find(dialog(p), "dlg_fuel"), "wood")
  click(p, "dlg_recipe_ok")
  line = draft_of(p).factory.lines[1]
  t.eq(line.config.fuel, "wood")
  t.near(line.flow["item/wood"], -90000 / 2e6, 1e-12)
  t.map_near(require("scripts.scanner").line_flow(line, mock.force), line.flow, 1e-12)
  click(p, "editor_cancel")
  -- the next furnace of this player starts on wood; a machine without a burner has no fuel
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "iron-ore")
  t.eq(storage.players[1].dialog.fuel, "wood")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "copper-cable")
  t.eq(mock.find(dialog(p), "dlg_fuel"), nil)
  click(p, "dlg_recipe_ok")
  t.eq(draft_of(p).factory.lines[1].config.fuel, nil)
  -- a string keeps both; a fuel this game lacks makes the line invalid, not a crash
  local exchange = require("scripts.exchange")
  local f = model_of().new_factory("factory")
  model_of().add_line(f, { kind = "recipe", recipe = "iron-plate", machine = "stone-furnace", count = 1, flow = { ["item/iron-plate"] = 1 },
    config = { machine = "stone-furnace", fuel = "no-such-fuel" },
    variants = { { n = 1, speed = 1, productivity = 0, quality_chance = 0, fuel = { ["item/coal"] = -0.0225 } } } })
  local back = exchange.deserialize_factory(exchange.serialize_factory(f))
  t.eq(back.lines[1].config.fuel, "no-such-fuel")
  t.near(back.lines[1].variants[1].fuel["item/coal"], -0.0225)
  model_of().validate_factory(back)
  t.eq(back.invalid[1], "fuel no-such-fuel")
end)

t.test("gui: agricultural towers are captured with their plants, and added by hand", function()
  local p = boot()
  -- two towers: 10 plants each, and one more that both have registered
  local shared = mock.plant("yumako-tree", 50, 50)
  local towers = { mock.tower(0, 0, { shared, ["yumako-tree"] = 10 }), mock.tower(20, 0, { shared, ["yumako-tree"] = 10 }) }
  capture(p, towers)
  local d = draft_of(p)
  local line = d.factory.lines[1]
  t.eq(line.kind, "plant") t.eq(line.resource, "yumako-tree") t.eq(line.machine, "agricultural-tower")
  t.eq(line.count, 2)
  t.near(line.plants, 10.5, 1e-12, "the shared plant counts once between them")
  -- a plant: 50 fruit and a seed every 300 s
  t.near(line.flow["item/yumako"], 10.5 * 50 / 300, 1e-12)
  t.near(line.flow["item/yumako-seed"], -10.5 / 300, 1e-12)
  t.eq(d.factory.result.status, "EXACT")
  t.eq(d.factory.icon.name, "yumako", "named after the fruit")
  t.truthy(mock.text(editor_win(p)):find("item-name.yumako-tree", 1, true), "the line is the plant")
  click(p, "editor_cancel")
  -- a tower with nothing planted is idle
  capture(p, { mock.tower(0, 0, {}), towers[1] })
  t.eq(draft_of(p).factory.lines[2].idle, true)
  click(p, "editor_cancel")
  -- by hand: the fruit lists its plant first; a tower's squares in reach by default
  open(p)
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "yumako")
  local dlg = storage.players[1].dialog
  t.eq(dlg.plant, "yumako-tree") t.eq(dlg.recipe, nil)
  t.eq(dlg.plants, 48, "7 x 7 squares less the tower's own")
  t.eq(mock.find(dialog(p), "dlg_module"), nil, "no modules, no fuel")
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "plants" }), "24")
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "count" }), "3")
  click(p, "dlg_recipe_ok")
  line = draft_of(p).factory.lines[1]
  t.eq(line.kind, "plant") t.eq(line.count, 3) t.eq(line.plants, 24) t.eq(line.manual, true)
  t.near(line.flow["item/yumako"], 24 * 50 / 300, 1e-12)
  t.eq(draft_of(p).factory.anchors[line.id], 3)
  t.eq(draft_of(p).factory.result.status, "EXACT")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- the seed lists the plant as what uses it, after its recipes; a string keeps the line
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "yumako-seed")
  dlg = storage.players[1].dialog
  t.eq(dlg.grown.uses[1], "yumako-tree")
  mock.select(p, mock.find(dialog(p), "dlg_recipe_pick"), 1)
  t.eq(storage.players[1].dialog.plant, "yumako-tree")
  click(p, "dialog_close")
  local exchange = require("scripts.exchange")
  local saved = model_of().get(model_of().factory_ids("nauvis")[1])
  local back = exchange.deserialize_factory(exchange.serialize_factory(saved))
  t.eq(back.lines[1].kind, "plant") t.eq(back.lines[1].plants, 24)
  -- a game without the plant: the line is invalid
  prototypes.entity["yumako-tree"] = nil
  model_of().validate_factory(back)
  t.eq(back.invalid[1], "plant yumako-tree")
end)

t.test("gui: a surplus that spoils is left to spoil in the void, or burnt; the plan shows what it leaves", function()
  local p = boot()
  custom_factory("fruit", { ["item/yumako"] = -1, ["item/yumako-mash"] = 2, ["item/iron-plate"] = 1 })
  custom_factory("farm", { ["item/yumako"] = 1 })
  custom_factory("eggs", { ["item/iron-plate"] = -1, ["item/pentapod-egg"] = 1, ["item/copper-plate"] = 1 })
  add_sink(p, "copper-plate", 60)
  go(p, "plan")
  -- the mash is left over: the fix lets it spoil; the eggs hatch, so they are only voided
  local fix = mock.find(win(p), "problem_boundary", { item = "item/yumako-mash", kind = "void" })
  t.eq(fix.caption[1], "stoich.spoil-it")
  t.eq(mock.find(win(p), "problem_boundary", { item = "item/pentapod-egg", kind = "void" }).caption[1], "stoich.void-it")
  mock.click(p, fix)
  click(p, "problem_boundary", { item = "item/pentapod-egg", kind = "void" })
  -- now there is spoilage: a plain void for that
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  fix = mock.find(win(p), "problem_boundary", { item = "item/spoilage", kind = "void" })
  t.eq(fix.caption[1], "stoich.void-it")
  mock.click(p, fix)
  r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT")
  local void = require("scripts.draft").boundary_of("nauvis", "void")
  t.near(require("scripts.plan").boundary_results(void, r)["item/spoilage"], 2, 1e-9)
  -- statistics: the void is where the spoilage comes from, and where it goes
  go(p, "stats")
  click(p, "items_toggle", { item = "item/spoilage" })
  t.eq(#mock.find_all(scr(p), "items_open", { id = void.id }) >= 1, true)
  mock.press_esc(p)
  -- the void's editor: a Burnt box on the row that spoils, a warning on the one that hatches
  click(p, "fac_boundary", { kind = "void" })
  local boxes = mock.find_all(scr(p), "row_burnt")
  t.eq(#boxes, 1, "only the mash spoils into an item")
  t.eq(boxes[1].state, false)
  t.truthy(mock.text(editor_win(p)):find("<stoich.row-burnt>", 1, true))
  mock.check(p, boxes[1], true)
  t.eq(draft_of(p).factory.sink_items[1].burnt, true)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  r = storage.plans.nauvis.result
  t.eq(r.status, "EXACT")
  t.eq(next(require("scripts.plan").boundary_results(require("scripts.draft").boundary_of("nauvis", "void"), r)), nil, "burnt: no spoilage")
  -- an import has no such box
  click(p, "fac_boundary", { kind = "import" })
  click(p, "row_add", { mode = "boundary" })
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary", i = 1 }), { type = "item", name = "yumako-mash" })
  t.eq(mock.find(scr(p), "row_burnt"), nil)
end)

t.test("gui: an item left to spoil on purpose is a line of chests", function()
  local p = boot({ quality = true })
  open(p)
  click(p, "fac_new_recipe")
  -- iron ore lists what spoils into it; bacteria list their own spoiling
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "iron-ore")
  local dlg = storage.players[1].dialog
  t.eq(dlg.spoiling[1], "iron-bacteria")
  local index
  for i, c in ipairs(mock.find(dialog(p), "dlg_recipe_pick").items) do
    if c[3] and c[3][1] == "stoich.spoil-line" then index = i end
  end
  t.truthy(index, "listed")
  mock.select(p, mock.find(dialog(p), "dlg_recipe_pick"), index)
  dlg = storage.players[1].dialog
  t.eq(dlg.spoil, "iron-bacteria") t.eq(dlg.recipe, nil)
  t.eq(dlg.machines[dlg.machine_index], "steel-chest", "the largest plain chest")
  t.eq(mock.find(dialog(p), "dlg_module"), nil)
  t.truthy(mock.text(dialog(p)):find("<stoich.spoil-result>", 1, true))
  mock.type_text(p, mock.find(dialog(p), "dlg_num", { field = "count" }), "2")
  click(p, "dlg_recipe_ok")
  local d = draft_of(p)
  local line = d.factory.lines[1]
  t.eq(line.kind, "spoil") t.eq(line.resource, "iron-bacteria") t.eq(line.machine, "steel-chest") t.eq(line.count, 2)
  -- 48 stacks of 50 turn over in 60 s
  t.near(line.flow["item/iron-bacteria"], -40, 1e-9)
  t.near(line.flow["item/iron-ore"], 40, 1e-9)
  t.eq(d.factory.result.status, "EXACT")
  t.truthy(mock.text(editor_win(p)):find("<stoich.spoil-line>", 1, true), "the line says what spoils")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- in a block with what makes the bacteria: the count is the chests it takes
  local f = model_of().new_factory("factory")
  local grow = model_of().add_line(f, { kind = "custom", label = "cultivation", count = 1, flow = { ["item/iron-bacteria"] = 10 } })
  local spoil = model_of().add_line(f, { kind = "spoil", resource = "iron-bacteria", machine = "steel-chest", count = 1,
    flow = { ["item/iron-bacteria"] = -40, ["item/iron-ore"] = 40 }, manual = true })
  f.anchors[grow.id], f.external["item/iron-ore"] = 3, true
  local r = require("scripts.plan").balance_factory(f)
  t.eq(r.status, "EXACT")
  t.near(r.counts[spoil.id], 0.75, 1e-9, "30 bacteria a second fill three quarters of a chest")
  t.near(r.net["item/iron-ore"], 30, 1e-9)
  -- a rare one, in a wooden chest
  click(p, "fac_new_recipe")
  mock.pick(p, mock.find(dialog(p), "dlg_item"), "iron-bacteria")
  dlg = storage.players[1].dialog
  for i, c in ipairs(mock.find(dialog(p), "dlg_recipe_pick").items) do
    if c[3] and c[3][1] == "stoich.spoil-line" then index = i end
  end
  mock.select(p, mock.find(dialog(p), "dlg_recipe_pick"), index)
  mock.check(p, mock.find(dialog(p), "dlg_quality_toggle"), true)
  mock.select(p, mock.find(dialog(p), "dlg_quality", { field = "recipe_quality" }), 3)
  mock.select(p, mock.find(dialog(p), "dlg_machine"), 1)
  click(p, "dlg_recipe_ok")
  line = draft_of(p).factory.lines[1]
  t.eq(line.recipe_quality, "rare") t.eq(line.machine, "wooden-chest")
  t.near(line.flow["item/iron-ore|rare"], 16 * 50 / 96, 1e-9)
  t.map_near(require("scripts.scanner").line_flow(line, mock.force), line.flow, 1e-9)
  -- a game without the item: the line is invalid
  local copy = require("scripts.util").deep_copy(draft_of(p).factory)
  prototypes.item["iron-bacteria"] = nil
  model_of().validate_factory(copy)
  t.eq(copy.invalid[1], "item iron-bacteria")
end)

t.test("gui: what spoils shows how fresh it is: seconds held, research rows, the way, an import", function()
  local p = boot()
  local science = custom_factory("science", { ["item/bioflux"] = -1, ["item/agricultural-science-pack"] = 1 })
  custom_factory("bioflux", { ["item/bioflux"] = 1 })
  add_sink(p, "agricultural-science-pack", 60)
  local function result() return storage.plans.nauvis.result end
  local sink = require("scripts.draft").boundary_of("nauvis", "sink")
  t.eq(result().status, "EXACT")
  t.near(result().counts[science.id], 1, 1e-9, "everything fresh")
  -- the science block holds its bioflux 720 s (a tenth of its two hours)
  click(p, "fac_edit", { id = science.id })
  t.truthy(mock.text(editor_win(p)):find("<stoich.col-held>", 1, true))
  local field = mock.find(scr(p), "editor_hold", { item = "item/bioflux" })
  mock.type_text(p, field, "720")
  t.truthy(field.valid, "typing doesn't rebuild the panel")
  t.eq(draft_of(p).factory.holds["item/bioflux"], 720)
  local items = mock.named(scr(p), "stoich_items_table")
  t.eq(items["fresh:item/agricultural-science-pack"].stoich_fresh.caption, "90%")
  t.eq(items["fresh:item/bioflux"].stoich_fresh.caption, "90%")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- the labs take packs by their freshness: 1 / 0.9 of them
  t.near(result().fresh["item/agricultural-science-pack"].lost, 0.1, 1e-9)
  t.near(result().counts[science.id], 1 / 0.9, 1e-9)
  go(p, "stats")
  t.truthy(mock.text(stats_win(p)):find("<stoich.fresh-at>", 1, true), "statistics say how fresh")
  mock.press_esc(p)
  -- the sink: typed as research, 360 s on the way
  click(p, "fac_edit", { id = sink.id })
  local box = mock.find(scr(p), "row_flag", { field = "lab" })
  t.eq(box.state, true)
  t.truthy(mock.text(editor_win(p)):find("<stoich.row-lab-packs>", 1, true))
  t.truthy(mock.text(editor_win(p)):find("<stoich.row-arrives>", 1, true))
  mock.type_text(p, mock.find(scr(p), "row_value", { field = "transit" }), "360", true)
  t.eq(draft_of(p).factory.sink_items[1].transit, 360)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.near(result().labs[sink.id]["item/agricultural-science-pack"].factor, 1 / 0.8, 1e-9)
  t.near(result().counts[science.id], 1.25, 1e-9)
  -- typed as packs: the rate is the rate
  click(p, "fac_edit", { id = sink.id })
  mock.check(p, mock.find(scr(p), "row_flag", { field = "lab" }), false)
  t.eq(draft_of(p).factory.sink_items[1].lab, false)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.eq(result().labs, nil)
  t.near(result().counts[science.id], 1, 1e-9)
  -- held longer than it keeps: the plan names the block, and opens it
  click(p, "fac_edit", { id = science.id })
  mock.type_text(p, mock.find(scr(p), "editor_hold", { item = "item/bioflux" }), "8000", true)
  t.truthy(mock.text(editor_win(p)):find("<stoich.spoils-before-use>", 1, true), "the block says so")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  t.truthy(mock.text(win(p)):find("<stoich.spoils-before-use-in>", 1, true))
  local problem
  for _, e in ipairs(mock.find_all(win(p), "fac_edit")) do
    if e.caption and e.caption[1] == "stoich.open" then problem = e end
  end
  mock.click(p, problem)
  t.eq(draft_of(p).factory.id, science.id)
  mock.type_text(p, mock.find(scr(p), "editor_hold", { item = "item/bioflux" }), "", true)
  t.eq(draft_of(p).factory.holds, nil, "emptied: nothing held")
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- an import says how fresh it arrives
  click(p, "fac_boundary", { kind = "import" })
  click(p, "row_add", { mode = "boundary" })
  mock.pick(p, mock.find(scr(p), "row_signal", { mode = "boundary", i = 1 }), { type = "item", name = "bioflux" })
  mock.type_text(p, mock.find(scr(p), "row_value", { field = "fresh" }), "50", true)
  t.eq(draft_of(p).factory.sink_items[1].fresh, 50)
  mock.type_text(p, mock.find(scr(p), "row_value", { field = "fresh" }), "250", true)
  t.eq(draft_of(p).factory.sink_items[1].fresh, nil, "fresh is nothing to say")
  mock.type_text(p, mock.find(scr(p), "row_value", { field = "fresh" }), "50", true)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- it travels in a string
  local exchange = require("scripts.exchange")
  local import = require("scripts.draft").boundary_of("nauvis", "import")
  t.eq(exchange.deserialize_factory(exchange.serialize_factory(import)).sink_items[1].fresh, 50)
  local saved = model_of().get(science.id)
  saved.holds = { ["item/bioflux"] = 30 }
  t.eq(exchange.deserialize_factory(exchange.serialize_factory(saved)).holds["item/bioflux"], 30)
  local s = exchange.deserialize_factory(exchange.serialize_factory(model_of().get(sink.id)))
  t.eq(s.sink_items[1].lab, false) t.eq(s.sink_items[1].transit, 360)
end)

t.test("gui: a capture reads what the block holds: its machines' slots, belts, hands and chests", function()
  local p = boot()
  -- two machines mash yumako, one makes nutrients of the mash
  local machines = {
    mock.crafter("assembling-machine", "assembling-machine-2", "yumako-processing", 0, 0,
      { input = { { name = "yumako", count = 10, spoiled = 0.2 } }, output = { { name = "yumako-mash", count = 4, spoiled = 0.1 } } }),
    mock.crafter("assembling-machine", "assembling-machine-2", "yumako-processing", 3, 0,
      { input = { { name = "yumako", count = 10, spoiled = 0.2 } } }),
    mock.crafter("assembling-machine", "assembling-machine-2", "nutrients-from-yumako-mash", 6, 0,
      { input = { { name = "yumako-mash", count = 8, spoiled = 0.3 } }, output = { { name = "nutrients", count = 6, spoiled = 0.35 }, { name = "iron-plate", count = 5 } } }),
  }
  mock.carrier("transport-belt", 1, 2, { { name = "yumako", count = 12 }, { name = "yumako-mash", count = 6 }, { name = "iron-plate", count = 3 } })
  mock.carrier("inserter", 2, 2, { { name = "yumako-mash", count = 2 } })
  mock.carrier("container", 8, 2, { { name = "nutrients", count = 30 } })
  mock.carrier("container", 300, 2, { { name = "nutrients", count = 1000 } }) -- outside the area
  capture(p, machines)
  local f = draft_of(p).factory
  t.eq(f.result.status, "EXACT")
  -- mash is made and used here: made of yumako read at 80% in a craft of 1.33 s it starts at
  -- 79.3%, and it was read at 70% where it is used: 9.3 points of its 180 s
  t.near(f.holds["item/yumako-mash"], 16.7, 1e-9)
  -- yumako comes in: 32 lie here (machines and belt), 1.5 a second go through
  t.near(f.holds["item/yumako"], 21.3, 1e-9)
  -- nutrients go out: 36 here, 2.25 a second (more than the 12 s they had waited where they are made)
  t.near(f.holds["item/nutrients"], 16, 1e-9)
  t.eq(f.holds["item/iron-plate"], nil)
  t.near(f.read.used["item/yumako"], 0.2, 1e-9)
  t.near(f.read.stock["item/yumako-mash"], 20, 1e-9)
  -- the yumako was read at 80% where it is used; the plan has it nearly fresh: a button
  -- takes the difference as time before the block
  local items = mock.named(scr(p), "stoich_items_table")
  t.eq(items["fresh:item/yumako"].stoich_fresh.caption, "99.4%")
  local gap = mock.find(scr(p), "editor_hold_gap", { item = "item/yumako" })
  t.truthy(gap, "less fresh here than planned")
  t.eq(mock.find(scr(p), "editor_hold_gap", { item = "item/nutrients" }), nil, "nothing read where nutrients are used")
  mock.click(p, gap)
  t.near(f.holds["item/yumako"], 720, 0.05)
  items = mock.named(scr(p), "stoich_items_table")
  t.eq(items["fresh:item/yumako"].stoich_fresh.caption, "80%")
  t.eq(mock.find(scr(p), "editor_hold_gap", { item = "item/yumako" }), nil, "explained")
  -- and the mash is where it was read
  t.eq(items["fresh:item/yumako-mash"].stoich_fresh.caption, "70%")
  t.eq(mock.find(scr(p), "editor_hold_gap", { item = "item/yumako-mash" }), nil)
  mock.click(p, mock.named(scr(p), "stoich_save"))
  -- Rescan reads again
  local saved
  for _, id in ipairs(model_of().factory_ids("nauvis")) do saved = model_of().get(id) end
  t.near(saved.holds["item/yumako"], 720, 0.05)
  click(p, "fac_edit", { id = saved.id })
  click(p, "editor_rescan")
  t.near(draft_of(p).factory.holds["item/yumako"], 21.3, 1e-9)
  -- what was read stays with the factory, not in its string
  local exchange = require("scripts.exchange")
  local back = exchange.deserialize_factory(exchange.serialize_factory(saved))
  t.eq(back.read, nil)
  t.near(back.holds["item/yumako-mash"], 16.7, 1e-9)
  -- a capture of machines with nothing that spoils reads nothing
  local q = boot()
  capture(q, oil_build())
  t.eq(draft_of(q).factory.holds, nil) t.eq(draft_of(q).factory.read, nil)
end)

t.test("gui: suggested fixes list the imports first", function()
  local p = boot()
  -- a byproduct to void (coal: the search lists it first, by name) and an input nothing makes (cable)
  custom_factory("plates", { ["item/iron-plate"] = 1, ["item/coal"] = 1 })
  custom_factory("science", { ["item/iron-plate"] = -1, ["item/copper-cable"] = -1, ["item/automation-science-pack"] = 1 })
  add_sink(p, "automation-science-pack", 60)
  local r = storage.plans.nauvis.result
  t.eq(#r.fixes, 2)
  t.eq(r.fixes[1].item, "item/coal", "the search's order: the void first")
  go(p, "plan")
  local first = mock.find(win(p), "problem_boundary")
  t.eq(first.tags.kind, "import", "the import first")
  t.eq(first.tags.item, "item/copper-cable")
end)

t.test("gui: a split that forces an import is named with Remove split; the fixes are without it", function()
  local p = boot()
  -- science makes coal on the side; a second coal maker needs wood nothing makes
  local science = custom_factory("science", { ["item/automation-science-pack"] = 1, ["item/coal"] = 1 })
  local burner = custom_factory("wood to coal", { ["item/wood"] = -1, ["item/coal"] = 1 })
  storage.plans.nauvis.splits = { { item = "item/coal", shares = { [science.id] = 50, [burner.id] = 50 } } }
  add_sink(p, "automation-science-pack", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  t.eq(table.concat(r.splits_in_way or {}, ","), "item/coal")
  t.eq(#r.fixes, 1)
  t.eq(r.fixes[1].item, "item/coal", "without the split: void the coal, no wood")
  go(p, "plan")
  t.truthy(mock.text(win(p)):find("<stoich.split-in-way>", 1, true))
  click(p, "problem_remove_split", { item = "item/coal" })
  t.eq(#storage.plans.nauvis.splits, 0)
  t.eq(storage.log[#storage.log].action[1], "stoich.log-split-removed")
  t.eq(storage.plans.nauvis.result.splits_in_way, nil)
end)

t.test("gui: a factory's tooltip lists every rate; the +N label lists the items without a chip", function()
  local p = boot()
  local fp_util_rich = require("scripts.util").rich
  local keys = {}
  for name in pairs(prototypes.item) do keys[#keys + 1] = "item/" .. name end
  for name in pairs(prototypes.fluid) do keys[#keys + 1] = "fluid/" .. name end
  table.sort(keys)
  local n = math.min(#keys, 20)
  t.truthy(n > 16, "more than the old cut of 16: " .. n)
  local net = {}
  for i = 1, n do net[keys[i]] = i end
  custom_factory("many", net)
  open(p)
  go(p, "plan")
  local more
  local function flat(v)
    if type(v) ~= "table" then return tostring(v) end
    local out = {}
    for i = 1, #v do out[#out + 1] = flat(v[i]) end
    return table.concat(out)
  end
  local name_label
  local function find_name(e)
    if e.type == "label" and e.caption == "many" then name_label = e end
    for _, c in ipairs(e.children) do find_name(c) end
  end
  find_name(win(p))
  t.truthy(name_label, "the factory's name")
  local text = flat(name_label.tooltip)
  for i = 1, n do
    local rich = fp_util_rich(keys[i]):gsub("[%-%[%]]", "%%%0")
    local _, count = text:gsub(rich, "")
    t.truthy(count >= 1, "listed: " .. keys[i])
  end
  -- in the order of the row's icons (by size), not by name
  local chips = {}
  local function find_chips(e)
    if e.tags and e.tags.fp == "plan_item" then chips[#chips + 1] = e.tags.item end
    for _, c in ipairs(e.children) do find_chips(c) end
  end
  find_chips(name_label.parent.parent)
  t.truthy(#chips > 1, "chips")
  local listed = {}
  for kind, name in text:gmatch("%[([a-z]+)=([%w%-]+)%]") do listed[#listed + 1] = kind .. "/" .. name end
  for i, key in ipairs(chips) do t.eq(listed[i], key, "tooltip line " .. i) end
  -- the "+N" label: the items without a chip, with their rates
  local function walk(e)
    if e.type == "label" and type(e.caption) == "string" and e.caption:match("^%+%d+$") then more = e end
    for _, c in ipairs(e.children) do walk(c) end
  end
  walk(win(p))
  t.truthy(more, "a +N label")
  local hidden = tonumber(more.caption:sub(2))
  local tip = flat(more.tooltip)
  local _, lines = tip:gsub("%[[a-z]+=", "")
  t.eq(lines, hidden, "each hidden item in its tooltip")
end)

t.test("gui: Copy from a machine tells a beacon with a module in slot 2 only from an empty one", function()
  boot()
  local recipe_dialog = require("scripts.gui.recipe")
  local e = mock.crafter("assembling-machine", "assembling-machine-2", "copper-cable", 300, 300, {
    beacons = { { name = "beacon", modules = { [2] = { "speed-module" } } }, { name = "beacon" }, { name = "beacon" } } })
  local m = recipe_dialog.read_machine(e)
  t.eq(m.mixed, true, "two kinds of beacon")
  t.eq(m.beacon_count, 2, "the empty ones are the most")
  t.eq(next(m.beacon_modules), nil)
end)

t.test("gui: a plan the solver gives up on says so, even from Find a fix", function()
  local p = boot()
  local lp = require("scripts.lp")
  local minimize = lp.minimize_stages
  lp.minimize_stages = function(_, _, _, _) return nil, 0, "pivots" end -- out of pivots, every time
  custom_factory("mine", { ["item/iron-ore"] = 2, ["custom/stone"] = 1 })
  custom_factory("plates", { ["item/iron-ore"] = -1, ["item/iron-plate"] = 1 })
  add_sink(p, "iron-plate", 60)
  local r = storage.plans.nauvis.result
  t.eq(r.status, "CONFLICT")
  t.eq(r.too_complicated, true)
  t.eq(r.complicated, nil, "no Find a fix: it would give up too")
  go(p, "plan")
  t.truthy(mock.text(win(p)):find("<stoich.too-complicated>", 1, true), "said, not an empty list")
  t.eq(mock.find(win(p), "problem_find_fix"), nil)
  t.eq(require("scripts.plan").find_fix("nauvis").too_complicated, true)
  lp.minimize_stages = minimize
end)

t.test("gui: every handler is reached by some scenario", function()
  local missing = {}
  for _, file in ipairs({ "common", "window", "dialogs", "splits", "problems", "rows", "editor", "editor_items", "line_dialog", "actions", "plan", "items", "recipe", "notices" }) do
    local h = assert(io.open(TEST_ROOT .. "/scripts/gui/" .. file .. ".lua"))
    local src = h:read("*a")
    h:close()
    for name in src:gmatch("\nhandlers%.([%w_]+) =") do
      if not mock.hits[name] then missing[#missing + 1] = name end
    end
    for name in src:gmatch("common%.handlers%.([%w_]+) =") do
      if not mock.hits[name] then missing[#missing + 1] = name end
    end
  end
  table.sort(missing)
  t.eq(table.concat(missing, ", "), "", "handlers never fired")
end)
