-- Minimal stand-ins for the game globals used by model/plan/draft/scanner.
-- reset() gives every test a fresh world.

local fake = {}

local function proto_table(names)
  local t = {}
  for _, n in ipairs(names) do t[n] = { name = n, localised_name = { "item-name." .. n } } end
  return t
end

--- Quality tiers as the game has them: normal only (base game), or Space Age's five.
function fake.qualities(with_tiers)
  local list = { { "normal", 0, "uncommon" } }
  if with_tiers then
    list = { { "normal", 0, "uncommon" }, { "uncommon", 1, "rare" }, { "rare", 2, "epic" }, { "epic", 3, "legendary" }, { "legendary", 5 } }
  else
    list[1][3] = nil
  end
  local t = {}
  for _, q in ipairs(list) do
    t[q[1]] = { name = q[1], level = q[2], localised_name = { "quality-name." .. q[1] }, hidden = q[1] == "normal",
      next_probability = q[3] and 1 or 0, chain_probability = q[3] and 0.1 or 0, valid = true }
  end
  for _, q in ipairs(list) do
    if q[3] then t[q[1]].next = t[q[3]] end
  end
  return t
end

function fake.reset(opts)
  opts = opts or {}
  storage = {}
  local players = {}
  game = {
    tick = 0,
    players = players,
    get_player = function(i) return players[i] end,
    print = function() end,
  }
  settings = { global = { ["stoich-edit-permission"] = { value = opts.edit or "everyone" } } }
  prototypes = {
    item = proto_table({ "iron-plate", "copper-plate", "iron-gear-wheel", "electronic-circuit", "copper-cable", "coal", "plastic-bar", "iron-ore", "automation-science-pack" }),
    fluid = proto_table({ "water", "steam", "crude-oil", "heavy-oil", "light-oil", "petroleum-gas", "sulfuric-acid" }),
    recipe = proto_table({ "iron-gear-wheel", "electronic-circuit", "copper-cable", "advanced-oil-processing", "coal-liquefaction" }),
    entity = proto_table({ "assembling-machine-2", "oil-refinery", "electric-mining-drill", "iron-ore", "stone-furnace" }),
    virtual_signal = proto_table({ "signal-A" }),
    quality = fake.qualities(opts.quality),
  }
  prototypes.get_entity_filtered = function(filters)
    local out = {}
    for name, p in pairs(prototypes.entity) do
      for _, f in ipairs(filters) do
        if f.filter == "type" and p.type == f.type then out[name] = p end
      end
    end
    return out
  end
  -- the crafters (a drill or a resource has no crafting categories)
  for _, name in ipairs({ "assembling-machine-2", "oil-refinery", "stone-furnace" }) do
    prototypes.entity[name].crafting_categories = { crafting = true }
  end
  local model = require("scripts.model")
  model.init()
  return fake
end

--- Make an item spoil as the game's do: in `seconds` at normal quality (longer at a higher
--- tier), into `result` (an item name; nil: into something that isn't an item).
function fake.spoils(name, seconds, result)
  local item = prototypes.item[name] or { name = name, localised_name = { "item-name." .. name } }
  prototypes.item[name] = item
  if result and not prototypes.item[result] then prototypes.item[result] = { name = result, localised_name = { "item-name." .. result } } end
  item.get_spoil_ticks = function(q)
    local level = q and prototypes.quality[q] and prototypes.quality[q].level or 0
    return seconds * 60 * (1 + 0.3 * level)
  end
  item.spoil_result = result and prototypes.item[result] or nil
  item.spoil_to_trigger_result = not result and {} or nil
  return item
end

--- A lab that takes these packs.
function fake.lab(packs)
  prototypes.entity.lab = { name = "lab", type = "lab", lab_inputs = packs }
end

function fake.add_player(index, admin)
  game.players[index] = { index = index, name = "player" .. index, admin = admin or false, valid = true }
  return game.players[index]
end

return fake
