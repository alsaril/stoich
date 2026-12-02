-- The factory editor's items panel: what comes in, what goes out, what is made and used up
-- inside, each item with its External toggle (and its qualities under it).

local common = require("scripts.gui.common")
local plan = require("scripts.plan")
local conditions = require("scripts.conditions")
local model = require("scripts.model")
local freshness = require("scripts.freshness")
local spoilage = require("scripts.spoilage")
local fp_util = require("scripts.util")

local L = common.L

local editor_items = {}

-- Items of the factory in three groups: what comes in, what goes out, and what
-- is made and used up inside. Each item can be marked external.
local ITEM_GROUPS = {
  { key = "inputs", caption = "items-inputs", tooltip = "items-inputs-tooltip" },
  { key = "outputs", caption = "items-outputs", tooltip = "items-outputs-tooltip" },
  { key = "inside", caption = "items-inside", tooltip = "items-inside-tooltip" },
  { key = "unused", caption = "items-not-used", tooltip = "items-not-used-tooltip", optional = true },
}

--- How fresh an item is where the draft's factory uses it or sends it out: what it has lost
--- (with what it takes in as fresh as the plan makes it), and why. nil: not worked out.
local function fresh_of(d, key)
  local entry = d.factory.result.fresh and d.factory.result.fresh[key]
  if not entry then return nil end
  local saved = model.plan(d.plan).result
  local plan_fresh = saved and saved.fresh
  local why = {}
  for _, term in ipairs(entry.why) do why[#why + 1] = term end
  -- what arrives less than fresh
  for _, input in ipairs(fp_util.sorted_keys(entry.outside)) do
    local at = plan_fresh and plan_fresh[input]
    if at and entry.outside[input] * at.lost > 1e-9 then why[#why + 1] = { kind = "input", item = input, points = entry.outside[input] * at.lost } end
  end
  table.sort(why, function(a, b) return a.points > b.points end)
  return freshness.lost_in(entry, plan_fresh), why
end

--- The seconds that would explain what a capture read: an item less fresh where the
--- factory's machines use it than the plan has it there (by a point or more). nil: none.
function editor_items.gap(d, key)
  local read = d.factory.read and d.factory.read.used[key]
  local lost = fresh_of(d, key)
  local seconds = spoilage.seconds(key)
  if not (read and lost and seconds) or read - lost < 0.01 then return nil end
  return (read - lost) * seconds
end

local function set_fresh(cell, d, key, enabled)
  local lost, why = fresh_of(d, key)
  local label = cell.stoich_fresh
  label.caption = lost and common.fresh_percent(lost) or "?"
  label.style.font_color = lost and common.fresh_color(lost) or common.GREY
  local tooltip = lost and common.fresh_tooltip(L("fresh-tooltip"), why) or L("fresh-unknown")
  -- what the capture read at the machines, next to what is planned
  local read = d.factory.read
  if read and (read.used[key] or read.made[key]) then
    tooltip = { "", tooltip, "\n\n", L("fresh-read", common.time_ago(read.tick)) }
    if read.made[key] then tooltip[#tooltip + 1] = { "", "\n", L("fresh-read-made", common.fresh_percent(read.made[key])) } end
    if read.used[key] then tooltip[#tooltip + 1] = { "", "\n", L("fresh-read-used", common.fresh_percent(read.used[key])) } end
  end
  label.tooltip = tooltip
  local gap = editor_items.gap(d, key)
  if cell.stoich_gap then cell.stoich_gap.destroy() end
  if gap then
    cell.add({ type = "sprite-button", name = "stoich_gap", style = "mini_button", sprite = "utility/add", enabled = enabled,
      tooltip = L("fresh-gap-tooltip", common.fresh_percent(read.used[key]), common.fresh_percent(lost), fp_util.format_count(gap, 0)),
      tags = { fp = "editor_hold_gap", item = key } })
  end
end

--- The freshness cells again, in place (a field being typed in keeps its focus).
function editor_items.refresh(box, d, ctx)
  local t = box.stoich_items_table
  if not t then return end
  for _, child in ipairs(t.children) do
    local name = child.name or ""
    if name:sub(1, 6) == "fresh:" then set_fresh(child, d, name:sub(7), ctx.can_edit) end
  end
end

--- Fill the items panel of a draft.
function editor_items.render(box, player, d, ctx)
  box.clear()
  local f = d.factory
  local r = f.result
  -- what spoils: two more columns (seconds held, how fresh)
  local spoils, any_spoils = {}, false
  for _, entry in ipairs(r.flow) do
    if spoilage.seconds(entry.item) then spoils[entry.item], any_spoils = true, true end
  end
  local extra = any_spoils and 2 or 0
  local fluid_keys = plan.fluid_keys(f)
  local groups = { inputs = {}, outputs = {}, inside = {}, unused = {} }
  for _, entry in ipairs(r.flow) do
    local net = r.net[entry.item]
    local g
    if net then
      g = net > 0 and "outputs" or "inputs"
    elseif entry.total <= 1e-9 then
      g = "unused" -- nothing makes or uses it at this split (e.g. a recipe at 0%)
    else
      g = "inside"
    end
    table.insert(groups[g], entry.item)
  end
  -- one table, so the columns (and the External checkboxes) line up across the groups:
  -- icon, item, rate, belt, fill, external; a heading row per group
  local t = box.add({ type = "table", name = "stoich_items_table", column_count = 6 + extra })
  t.style.horizontal_spacing = 6
  t.style.vertical_spacing = 2
  t.add({ type = "empty-widget" })
  t.add({ type = "label", caption = L("col-item"), style = "bold_label" })
  local rate_head = t.add({ type = "label", caption = { "", L("row-rate"), " (", common.unit_suffix(ctx), ")" }, style = "bold_label" })
  rate_head.style.width = 80
  rate_head.style.horizontal_align = "right"
  rate_head.style.single_line = true
  t.add({ type = "label", caption = L("col-belt"), style = "bold_label", tooltip = L("col-belt-tooltip") }).style.width = common.BELT_WIDTH
  local fill_head = t.add({ type = "label", caption = L("col-fill"), style = "bold_label", tooltip = L("col-fill-tooltip") })
  fill_head.style.width = common.FILL_WIDTH
  fill_head.style.horizontal_align = "right"
  local ext_head = t.add({ type = "label", caption = L("col-external"), style = "bold_label", tooltip = L("col-external-tooltip") })
  ext_head.style.single_line = true
  ext_head.style.minimal_width = 60 -- single-line labels would otherwise shrink to "Exte…"
  if any_spoils then
    local held = t.add({ type = "label", caption = L("col-held"), style = "bold_label", tooltip = L("col-held-tooltip") })
    held.style.single_line = true
    held.style.minimal_width = 60
    local fresh = t.add({ type = "label", caption = L("col-fresh"), style = "bold_label", tooltip = L("col-fresh-tooltip") })
    fresh.style.single_line = true
    fresh.style.minimal_width = 50
  end
  local function fresh_cells(key)
    if not any_spoils then return end
    if not (key and spoils[key]) then
      t.add({ type = "empty-widget" })
      t.add({ type = "empty-widget" })
      return
    end
    common.number_field(t, f.holds and f.holds[key] or nil, { fp = "editor_hold", item = key },
      { width = 60, enabled = ctx.can_edit, tooltip = L("col-held-tooltip") })
    local cell = t.add({ type = "flow", name = "fresh:" .. key, direction = "horizontal" })
    cell.style.vertical_align = "center"
    local label = cell.add({ type = "label", name = "stoich_fresh" })
    label.style.minimal_width = 50
    label.style.horizontal_align = "right"
    set_fresh(cell, d, key, ctx.can_edit)
  end
  local quality = plan.has_quality(d.plan) or conditions.factory_has_quality(f)
  d.items_open = d.items_open or {}
  -- an item of several tiers: one row (their total), opening to a row per tier
  local function base_row(keys)
    local base = fp_util.base_key(keys[1])
    local icon = common.item_icon(t, { type = "sprite-button", style = "transparent_slot", tooltip = common.keys_name(keys) }, keys)
    icon.style.size = 28
    local cell = t.add({ type = "flow", direction = "horizontal" })
    cell.style.vertical_align = "center"
    local open = d.items_open[base]
    cell.add({ type = "sprite-button", style = "mini_button", sprite = open and "utility/collapse" or "utility/expand",
      tooltip = L("quality-tiers", #keys), tags = { fp = "editor_items_toggle", item = base } })
    local name = cell.add({ type = "label", caption = common.keys_name(keys) })
    name.style.maximal_width = 200
    local total, any_net, all_external = 0, false, true
    for _, key in ipairs(keys) do
      if r.net[key] then
        total = total + math.abs(r.net[key])
        any_net = true
      end
      if not f.external[key] then all_external = false end
    end
    if any_net then
      common.rate_cells(t, ctx, total, keys[1], fluid_keys, nil, 80)
    else
      local dash = t.add({ type = "label", caption = "—", tooltip = L("balanced-inside") })
      dash.style.width = 80
      dash.style.horizontal_align = "right"
      t.add({ type = "empty-widget" })
      t.add({ type = "empty-widget" })
    end
    local ext = t.add({ type = "checkbox", state = all_external, enabled = ctx.can_edit,
      tooltip = { "", L("col-external-tooltip"), "\n", L("external-all-tiers") }, tags = { fp = "editor_external", item = keys[1], keys = keys } })
    ext.style.left_margin = 16
    fresh_cells(nil)
    return open
  end
  local function item_row(key, indent)
    if quality then
      local icon = common.item_icon(t, { type = "sprite-button", style = "transparent_slot", tooltip = fp_util.localised(key) }, { key })
      icon.style.size = 28
    else
      t.add({ type = "sprite", sprite = common.key_sprite(key), tooltip = fp_util.localised(key) })
    end
    local name = t.add({ type = "label", caption = fp_util.localised(key) })
    name.style.maximal_width = 200
    if indent then name.style.left_padding = 24 end
    local net = r.net[key]
    if net then
      -- the group says which way it goes: no minus sign on inputs
      common.rate_cells(t, ctx, math.abs(net), key, fluid_keys, nil, 80)
    else
      local dash = t.add({ type = "label", caption = "—", tooltip = L("balanced-inside") })
      dash.style.width = 80
      dash.style.horizontal_align = "right"
      t.add({ type = "empty-widget" })
      t.add({ type = "empty-widget" })
    end
    local suggested = r.suggested_external[key]
    local ext = t.add({
      type = "checkbox", state = f.external[key] and true or false, enabled = ctx.can_edit,
      tooltip = suggested and { "", L("col-external-tooltip"), "\n", L("suggested-tooltip") } or L("col-external-tooltip"),
      tags = { fp = "editor_external", item = key },
    })
    ext.style.left_margin = 16
    fresh_cells(key)
  end
  for _, group in ipairs(ITEM_GROUPS) do
    if not (group.optional and #groups[group.key] == 0) then
      t.add({ type = "empty-widget" })
      local count = #groups[group.key]
      local by_base = quality and common.by_base(groups[group.key]) or nil
      if by_base then count = #by_base end
      local head = t.add({ type = "label", caption = { "", L(group.caption), " (" .. count .. ")" }, style = "caption_label",
        tooltip = L(group.tooltip) })
      head.style.top_margin = 6
      for _ = 1, 4 + extra do t.add({ type = "empty-widget" }) end
      local list = groups[group.key]
      if by_base then
        -- tiers of an item together; a single tier as its own row
        list = {}
        for _, g in ipairs(by_base) do
          if #g.keys == 1 then
            list[#list + 1] = g.keys[1]
          else
            list[#list + 1] = g
          end
        end
      end
      for _, item in ipairs(list) do
        if type(item) == "table" then
          -- several tiers: their row, then a row per tier when it is open
          if base_row(item.keys) then
            for _, k in ipairs(item.keys) do item_row(k, true) end
          end
        else
          item_row(item)
        end
      end
    end
  end
end

return editor_items
