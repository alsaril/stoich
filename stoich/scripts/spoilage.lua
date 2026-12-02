-- What the game's prototypes say of items that spoil: how long they keep, what they turn
-- into. Reads prototypes.item (the offline tests' items carry the same fields); item keys in
-- and out, the tier with them.

local fp_util = require("scripts.util")

local spoilage = {}

local function item_of(key)
  if type(key) ~= "string" then return nil end
  local t, name, q = fp_util.parse_key(key)
  if t ~= "item" then return nil end
  return prototypes.item[name], q
end

--- Seconds an item keeps at its tier (a higher tier keeps longer); nil: it doesn't spoil.
function spoilage.seconds(key)
  local item, q = item_of(key)
  if not (item and item.get_spoil_ticks) then return nil end
  -- (a tier this game lacks never reaches the API)
  local ticks = item.get_spoil_ticks(q ~= fp_util.NORMAL and prototypes.quality[q] and q or nil)
  if not ticks or ticks <= 0 then return nil end
  return ticks / 60
end

--- What an item turns into when it spoils, at the same tier; nil: nothing (it doesn't
--- spoil, or what it spoils to isn't an item).
function spoilage.result(key)
  if not spoilage.seconds(key) then return nil end
  local item, q = item_of(key)
  local result = item.spoil_result
  if not result then return nil end
  return fp_util.key("item", result.name, q)
end

--- Does an item spoil into something that isn't an item (an egg hatches)?
function spoilage.triggers(key)
  if not spoilage.seconds(key) then return false end
  local item = item_of(key)
  return item.spoil_to_trigger_result ~= nil
end

--- Is an item a science pack that labs use up by its freshness (half as fresh, twice the
--- packs for the same research)?
function spoilage.lab_pack(key)
  if not spoilage.seconds(key) then return false end
  local item = item_of(key)
  if item.lab_ignores_spoil_percent then return false end
  for _, lab in pairs(prototypes.get_entity_filtered({ { filter = "type", type = "lab" } })) do
    for _, name in pairs(lab.lab_inputs or {}) do
      if name == item.name then return true end
    end
  end
  return false
end

--- The items that spoil into this one, at its tier. Sorted keys.
function spoilage.sources(key)
  local t, name, q = fp_util.parse_key(key)
  local out = {}
  if t ~= "item" then return out end
  for other, item in pairs(prototypes.item) do
    local result = item.spoil_result
    if result and result.name == name and spoilage.seconds(fp_util.key("item", other, q)) then out[#out + 1] = fp_util.key("item", other, q) end
  end
  table.sort(out, fp_util.key_less)
  return out
end

return spoilage
