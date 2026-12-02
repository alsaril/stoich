-- Items and recipes for the checks: spoil times long enough that waiting doesn't blur a
-- reading, or short where the waiting is what is measured.
local SECOND, HOUR = 60, 216000

local function item(name, spoil_ticks, result)
  return {
    type = "item", name = name, icon = "__base__/graphics/icons/iron-plate.png", stack_size = 50,
    spoil_ticks = spoil_ticks, spoil_result = result or "spoilage", subgroup = "raw-material", order = "z[" .. name .. "]",
  }
end

local function recipe(name, seconds, ingredients, results)
  return { type = "recipe", name = name, enabled = true, energy_required = seconds, categories = { "crafting" },
    ingredients = ingredients, results = results, allow_productivity = false }
end

local function ing(name, n) return { type = "item", name = name, amount = n } end

data:extend({
  item("sm-a", 10 * HOUR), item("sm-b", 10 * HOUR), item("sm-long", 10 * HOUR),
  item("sm-short", 1000 * SECOND),
  item("sm-c", 120 * SECOND), item("sm-d", 120 * SECOND),
  item("sm-x", 1200 * SECOND), item("sm-y", 10 * HOUR),
  item("sm-quick", 10 * SECOND),
  -- several spoilable ingredients: by count or by kind?
  recipe("sm-mix", 0.5, { ing("sm-a", 9), ing("sm-b", 1) }, { ing("sm-long", 1) }),
  -- one spoilable ingredient among others that don't spoil
  recipe("sm-mix-plate", 0.5, { ing("iron-plate", 5), ing("sm-b", 1) }, { ing("sm-long", 1) }),
  -- a product with another spoil time: does the fraction carry over?
  recipe("sm-carry", 0.5, { ing("sm-a", 1) }, { ing("sm-short", 1) }),
  -- a long craft of short-lived items: does the craft's own time age anything?
  recipe("sm-slow", 30, { ing("sm-c", 1) }, { ing("sm-d", 1) }),
  -- ... at whose rate: the ingredient's (120 s) or the product's (10 h; 120 s)?
  recipe("sm-slow-to-long", 30, { ing("sm-c", 1) }, { ing("sm-long", 1) }),
  recipe("sm-slow-from-long", 30, { ing("sm-a", 1) }, { ing("sm-d", 1) }),
  -- the product flags
  recipe("sm-reset", 0.5, { ing("sm-b", 1) }, { { type = "item", name = "sm-long", amount = 1, reset_freshness_on_craft = true } }),
  recipe("sm-slow-reset", 30, { ing("sm-a", 1) }, { { type = "item", name = "sm-d", amount = 1, reset_freshness_on_craft = true } }),
  recipe("sm-slow-fresh", 30, { ing("sm-b", 1) }, { { type = "item", name = "sm-d", amount = 1, always_fresh = true } }),
  recipe("sm-slow-half", 30, { ing("iron-plate", 1) }, { { type = "item", name = "sm-d", amount = 1, percent_spoiled = 0.5 } }),
  recipe("sm-half", 0.5, { ing("iron-plate", 1) }, { { type = "item", name = "sm-long", amount = 1, percent_spoiled = 0.5 } }),
  recipe("sm-half-of-spoiled", 0.5, { ing("sm-b", 1) }, { { type = "item", name = "sm-long", amount = 1, percent_spoiled = 0.5 } }),
  -- the flow check: made fresh, carried, used
  recipe("sm-make-x", 0.5, { ing("iron-plate", 1) }, { ing("sm-x", 1) }),
  recipe("sm-use-x", 2, { ing("sm-x", 1) }, { ing("sm-y", 1) }),
})

-- a science pack that spoils, a lab that takes only it, a technology of it alone
local lab = table.deepcopy(data.raw.lab.lab)
lab.name = "sm-lab"
lab.inputs = { "sm-pack" }
lab.minable = nil
data:extend({
  { type = "tool", name = "sm-pack", icon = "__base__/graphics/icons/automation-science-pack.png", stack_size = 2000,
    durability = 1, spoil_ticks = 10 * HOUR, spoil_result = "spoilage", subgroup = "science-pack", order = "z[sm-pack]" },
  lab,
  { type = "technology", name = "sm-tech", icon = "__base__/graphics/technology/automation-science-pack.png", icon_size = 256,
    unit = { count = 100000, ingredients = { { "sm-pack", 1 } }, time = 0.5 }, effects = {} },
})
