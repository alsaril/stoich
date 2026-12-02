-- Editable rows of (item picker or custom text, rate, fluid flag), used by the
-- sink editor and the custom / override line dialog. A row is only
-- { key, <field>, fluid }: the picker shows an item/fluid key, the text field a
-- custom one. Rates are typed in the player's display unit and stored per second.

local common = require("scripts.gui.common")
local fp_util = require("scripts.util")

local L = common.L
local handlers = common.handlers

local rows = {}

--- targets[mode] = { rows(player) -> array, field = "rate"|"amount"|nil (no rate column),
---   changed(player, structural), allow_negative?, conditions(player) -> bool: a row can stand
---   for several tiers of its item (a comparator next to the picker),
---   spoils(player, row) -> result key?, hatches?: a void's row of an item that spoils (a
---   Burnt checkbox: nothing is left of it), or that hatches when it does (a warning),
---   columns(player) -> { { head, tooltip, applies(row) -> bool, cell(t, row, i, enabled): adds
---   one element } }: more columns, each shown when it applies to some row }
--- The picker itself carries an item's quality, as the game's signal pickers do.
rows.targets = {}

--- The signal picker also offers recipes and buildings: turn those into the
--- item or fluid they stand for (a recipe's main product, a building's item).
function rows.normalize_signal(signal)
  if not (signal and signal.name) then return signal end
  local t = signal.type or "item"
  if t == "recipe" then
    local r = prototypes.recipe[signal.name]
    local p = r and (r.main_product or (r.products and r.products[1]))
    if p and (p.type == "item" or p.type == "fluid") then return { type = p.type, name = p.name } end
  elseif t == "entity" then
    local e = prototypes.entity[signal.name]
    local place = e and e.items_to_place_this and e.items_to_place_this[1]
    if place then return { type = "item", name = place.name } end
  end
  return signal
end

local function is_custom(key)
  return key ~= nil and key:sub(1, 7) == "custom/"
end

--- What the picker and the text field show for a row's key (a condition's tier on the picker).
local function display(row)
  if not row.key then return nil, "" end
  local key = row.key
  local _, tier = common.split_condition(row.quality)
  if tier then key = fp_util.with_quality(key, tier) end
  local signal = fp_util.signal_from_key(key)
  if signal then return signal, "" end
  return nil, select(2, fp_util.parse_key(row.key))
end

local OP_WORDS = { [">="] = "quality-at-least", [">"] = "quality-above", ["<="] = "quality-at-most", ["<"] = "quality-below" }

--- A row's name: the item, and the qualities a condition stands for ("Iron gear wheel
--- (epic or better)", "Iron plate (any quality)").
function rows.caption(row)
  if not row.quality then return fp_util.localised(row.key) end
  local op, tier = common.split_condition(row.quality)
  local name = fp_util.localised(fp_util.base_key(row.key))
  if row.quality == "any" or not OP_WORDS[op] then return { "", name, " (", L("quality-any-quality"), ")" } end
  return { "", name, " (", L(OP_WORDS[op], fp_util.quality_name(tier)), ")" }
end

--- @param opts table? { stretch = true }: the rows fill the parent's width (the custom
---   name field takes the spare room)
function rows.build(parent, player, mode, ctx, enabled, opts)
  local stretch = opts and opts.stretch
  local target = rows.targets[mode]
  local list = target.rows(player)
  -- The fluid flag only means something for custom names; real items and fluids know what they are.
  -- A picked item shows its name; the custom-name field is there only for rows without one.
  local any_custom, any_free = false, false
  for _, row in ipairs(list) do
    if is_custom(row.key) then any_custom = true end
    if not row.key or is_custom(row.key) then any_free = true end
  end
  local box = parent.add({ type = "flow", name = "stoich_rows_" .. mode, direction = "vertical" })
  local rated = target.field ~= nil
  local conditions = target.conditions and target.conditions(player) or false
  -- what each row's item spoils into, if anything
  local spoils, hatches, any_spoils = {}, {}, false
  for i, row in ipairs(list) do
    if target.spoils and row.key then spoils[i], hatches[i] = target.spoils(player, row) end
    if spoils[i] or hatches[i] then any_spoils = true end
  end
  local extra = {}
  for _, col in ipairs(target.columns and target.columns(player) or {}) do
    for _, row in ipairs(list) do
      if row.key and col.applies(row) then
        extra[#extra + 1] = col
        break
      end
    end
  end
  local columns = 3 + (rated and 1 or 0) + (any_custom and 1 or 0) + (conditions and 1 or 0) + (any_spoils and 1 or 0) + #extra
  local t = box.add({ type = "table", name = "stoich_rows_table", column_count = columns })
  t.style.horizontal_spacing = 8
  if stretch then
    box.style.horizontally_stretchable = true
    t.style.horizontally_stretchable = true
  end
  t.add({ type = "label", caption = L("row-item"), style = "bold_label" })
  if any_free then
    t.add({ type = "label", caption = L("row-custom"), style = "bold_label", tooltip = L("row-custom-tooltip") })
  else
    t.add({ type = "empty-widget" })
  end
  if conditions then t.add({ type = "label", caption = L("row-quality"), style = "bold_label", tooltip = L("row-quality-tooltip-condition") }) end
  if rated then t.add({ type = "label", caption = { "", L("row-rate"), " (", common.unit_suffix(ctx), ")" }, style = "bold_label" }) end
  if any_custom then t.add({ type = "label", caption = L("row-fluid"), style = "bold_label", tooltip = L("row-fluid-tooltip") }) end
  if any_spoils then t.add({ type = "label", caption = L("row-burnt"), style = "bold_label", tooltip = L("row-burnt-head-tooltip") }) end
  for _, col in ipairs(extra) do
    local head = t.add({ type = "label", caption = L(col.head), style = "bold_label", tooltip = L(col.tooltip) })
    head.style.single_line = true
    head.style.minimal_width = 60
  end
  t.add({ type = "empty-widget" })
  for i, row in ipairs(list) do
    local key = row.key
    local signal, custom = display(row)
    t.add({ type = "choose-elem-button", elem_type = "signal", signal = signal, enabled = enabled,
      tooltip = key and fp_util.localised(key) or L("row-item-tooltip"), tags = { fp = "row_signal", mode = mode, i = i } })
    local text
    if key and not is_custom(key) then
      text = t.add({ type = "label", caption = rows.caption(row) })
    else
      text = t.add({ type = "textfield", text = custom, enabled = enabled, tooltip = L("row-custom-tooltip"),
        tags = { fp = "row_text", mode = mode, i = i } })
    end
    if stretch then
      text.style.minimal_width = 140
      text.style.maximal_width = 1000 -- the textfield style caps the width otherwise
      text.style.horizontally_stretchable = true
    else
      text.style.width = 140
    end
    if conditions then
      if key and fp_util.parse_key(key) == "item" then
        common.comparator_dropdown(t, (common.split_condition(row.quality)), { fp = "row_quality", mode = mode, i = i }, enabled)
      else
        t.add({ type = "empty-widget" })
      end
    end
    if rated then
      local v = row[target.field]
      common.number_field(t, v and common.from_per_second(ctx, v) or nil, { fp = "row_rate", mode = mode, i = i },
        { width = 80, enabled = enabled, negative = target.allow_negative })
    end
    if any_custom then
      if is_custom(key) then
        t.add({ type = "checkbox", state = row.fluid and true or false, enabled = enabled, tooltip = L("row-fluid-tooltip"),
          tags = { fp = "row_fluid", mode = mode, i = i } })
      else
        t.add({ type = "empty-widget" })
      end
    end
    if any_spoils then
      if spoils[i] then
        -- left to spoil unless burnt: what it turns into shows next to the box
        local cell = t.add({ type = "flow", direction = "horizontal" })
        cell.style.vertical_align = "center"
        cell.add({ type = "checkbox", state = row.burnt == true, enabled = enabled,
          tooltip = L("row-burnt-tooltip", fp_util.rich(spoils[i]), fp_util.localised(spoils[i])), tags = { fp = "row_burnt", mode = mode, i = i } })
        if not row.burnt then
          cell.add({ type = "label", caption = { "", "→ ", fp_util.rich(spoils[i]) }, tooltip = L("row-spoils-tooltip", fp_util.localised(spoils[i])) })
        end
      elseif hatches[i] then
        local warn = t.add({ type = "sprite", sprite = "utility/warning_icon", tooltip = L("row-hatches-tooltip") })
        warn.style.size = 16
        warn.style.stretch_image_to_widget_size = true
      else
        t.add({ type = "empty-widget" })
      end
    end
    for _, col in ipairs(extra) do
      if key and col.applies(row) then col.cell(t, row, i, enabled) else t.add({ type = "empty-widget" }) end
    end
    t.add({ type = "sprite-button", style = "tool_button", sprite = "utility/trash", enabled = enabled,
      tags = { fp = "row_delete", mode = mode, i = i } })
  end
  box.add({ type = "button", caption = L("add-row"), enabled = enabled, tags = { fp = "row_add", mode = mode } })
  return box
end

local function row_of(player, element)
  local target = rows.targets[element.tags.mode]
  local list = target.rows(player)
  return list[element.tags.i], target, list
end

local function set_key(row, key)
  row.key = key
  if not is_custom(key) then row.fluid = nil end
end

handlers.row_signal = { elem = function(player, element, event)
  local row, target = row_of(player, element)
  if not row then return end
  local signal = rows.normalize_signal(element.elem_value)
  -- a condition keeps its comparator; the picker gives the tier
  local op = common.split_condition(row.quality)
  row.quality = nil
  -- an emptied picker keeps a custom name (the text field shows it)
  if signal then
    set_key(row, fp_util.key_from_signal(signal))
    if op ~= "=" and fp_util.parse_key(row.key) == "item" then
      row.quality = op == "any" and "any" or (op .. fp_util.quality_of(row.key))
      row.key = fp_util.base_key(row.key)
    end
  elseif not is_custom(row.key) then set_key(row, nil) end
  target.changed(player, true)
end }

local function typed_text(player, element, confirmed)
  local row, target = row_of(player, element)
  if not row then return end
  -- a custom name replaces the picked item; clearing it leaves the row empty
  if element.text ~= "" then set_key(row, fp_util.key("custom", element.text))
  elseif is_custom(row.key) then set_key(row, nil) end
  -- rebuild only on Enter (rebuilding while typing would steal the focus); the fluid column appears then
  target.changed(player, confirmed)
end

handlers.row_text = {
  text = function(player, element) typed_text(player, element, false) end,
  confirmed = function(player, element) typed_text(player, element, true) end,
}

local function typed_rate(player, element)
  local row, target = row_of(player, element)
  if not row then return end
  local v = fp_util.parse_number(element.text)
  if not v then return end
  row[target.field] = common.to_per_second(common.ctx(player), v)
  target.changed(player, false)
end

handlers.row_rate = { text = typed_rate, confirmed = typed_rate }

-- A void's or import's comparator: "=" is the picked tier's own key, "any" every tier,
-- the others the base key with the condition (the tier stays the picker's).
handlers.row_quality = { selection = function(player, element)
  local row, target = row_of(player, element)
  if not (row and row.key) then return end
  local _, tier = common.split_condition(row.quality)
  tier = tier or fp_util.quality_of(row.key)
  local op = common.COMPARATORS[element.selected_index] or "="
  if op == "=" then
    row.key, row.quality = fp_util.with_quality(row.key, tier), nil
  elseif op == "any" then
    -- the picker keeps showing the tier it had (an "any" row ignores it)
    row.key, row.quality = fp_util.base_key(row.key), "any"
  else
    row.key, row.quality = fp_util.base_key(row.key), op .. tier
  end
  target.changed(player, true)
end }

handlers.row_fluid = function(player, element)
  local row, target = row_of(player, element)
  if not row then return end
  row.fluid = element.state or nil
  target.changed(player, false)
end

-- A void's item that spoils: burnt (nothing left), or left to spoil (its result shows).
handlers.row_burnt = function(player, element)
  local row, target = row_of(player, element)
  if not row then return end
  row.burnt = element.state or nil
  target.changed(player, true)
end

-- A checkbox of a row: the field is what its tags say for on and off (nothing when they
-- say nothing).
handlers.row_flag = function(player, element)
  local row, target = row_of(player, element)
  if not row then return end
  if element.state then row[element.tags.field] = element.tags.on else row[element.tags.field] = element.tags.off end
  target.changed(player, true)
end

-- A number of a row (seconds, a percentage): nothing when emptied.
local function typed_value(player, element, confirmed)
  local row, target = row_of(player, element)
  if not row then return end
  local v = element.text == "" and 0 or fp_util.parse_number(element.text)
  if not v then return end
  if element.tags.max then v = math.min(v, element.tags.max) end
  row[element.tags.field] = v > 0 and v or nil
  if element.tags.empty_at and v >= element.tags.empty_at then row[element.tags.field] = nil end
  -- (what a row says of its value is built again on Enter: typing keeps the focus)
  target.changed(player, confirmed)
end

handlers.row_value = {
  text = function(player, element) typed_value(player, element, false) end,
  confirmed = function(player, element) typed_value(player, element, true) end,
}

handlers.row_delete = function(player, element)
  local _, target, list = row_of(player, element)
  table.remove(list, element.tags.i)
  target.changed(player, true)
end

handlers.row_add = function(player, element)
  local target = rows.targets[element.tags.mode]
  local list = target.rows(player)
  list[#list + 1] = {}
  target.changed(player, true)
end

return rows
