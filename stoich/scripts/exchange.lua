-- Export / import of factories and plans as strings. The table conversions are
-- pure; encode() and decode() use helpers.* in game.

local fp_util = require("scripts.util")
local model = require("scripts.model")
local plan = require("scripts.plan")
local conditions = require("scripts.conditions")
local draft = require("scripts.draft")

local exchange = {}

-- 1: before quality. 2: item keys with a tier ("item/gear|rare"), lines with their inputs
-- (recipe and machine quality, variants, config). 3: spoiling (a void's row says whether its
-- item is burnt; before, a void took all of it: read so), what holds an item and for how
-- long. Written as 3; all are read.
exchange.FORMAT = 3

-- Maps keyed by numeric ids don't survive JSON (keys become strings), so they
-- travel as arrays of pairs.
local function pairs_of(map)
  local out = {}
  for _, k in ipairs(fp_util.sorted_keys(map or {}, function(a, b)
    if type(a) ~= type(b) then return type(a) == "number" end
    return a < b
  end)) do
    out[#out + 1] = { k, map[k] }
  end
  return out
end

local function key_list(set)
  return fp_util.sorted_keys(set or {})
end

local function serialize_line(line)
  return {
    id = line.id, kind = line.kind, recipe = line.recipe, machine = line.machine, resource = line.resource,
    label = line.label, count = line.count, flow = line.flow, fluid_keys = key_list(line.fluid_keys),
    overridden = line.overridden or false, idle = line.idle, key = line.key,
    speed_pct = line.speed_pct, prod_pct = line.prod_pct, manual = line.manual, assigned_from = line.assigned_from,
    recipe_quality = line.recipe_quality, machine_quality = line.machine_quality,
    variants = line.variants, config = line.config, plants = line.plants,
  }
end

function exchange.serialize_factory(f)
  local lines = {}
  for _, line in ipairs(f.lines) do lines[#lines + 1] = serialize_line(line) end
  local splits = {}
  for _, s in ipairs(f.splits or {}) do splits[#splits + 1] = { item = s.item, shares = pairs_of(s.shares) } end
  local sink_items
  if model.LIST_KINDS[f.kind] then
    sink_items = {}
    for i, row in ipairs(f.sink_items or {}) do sink_items[i] = model.clean_sink_row(row) end
  end
  return {
    id = f.id, name = f.name, icon = f.icon, kind = f.kind, copies = f.copies,
    lines = lines, anchors = pairs_of(f.anchors), splits = splits, external = key_list(f.external),
    sink_items = sink_items, scale = f.kind == "sink" and f.scale or nil, next_line_id = f.next_line_id, removed_keys = key_list(f.removed_keys),
    -- seconds the factory holds each item that spoils
    holds = f.holds and next(f.holds) and f.holds or nil,
  }
end

-- Reading a string: everything is checked and rebuilt, nothing is taken as it comes,
-- so a hand-edited or foreign string can't leave data the GUI would trip over later.

local LINE_KINDS = { recipe = true, mining = true, pump = true, custom = true, plant = true, spoil = true }

local function str(v, max)
  if type(v) ~= "string" then return nil end
  return v:sub(1, max or 200)
end

-- (a number beyond what a plan can hold is no number: 1e300 overflows at the first product)
local function num(v)
  local n = tonumber(v)
  if n == nil or not fp_util.sane_number(n) then return nil end
  return n
end

-- An item key: "item/…" (with its tier: "item/…|rare"), "fluid/…" or "custom/…".
local function item_key(v)
  if type(v) ~= "string" then return nil end
  local t, n = v:match("^(%a+)/(.+)$")
  -- "item/x|normal" is "item/x"
  if (t == "item" or t == "fluid" or t == "custom") and #n <= 200 then return fp_util.key(fp_util.parse_key(v)) end
  return nil
end
exchange.item_key = item_key

local function key_set(list)
  local out = {}
  for _, k in ipairs(type(list) == "table" and list or {}) do
    local key = item_key(k)
    if key then out[key] = true end
  end
  return out
end

local function flow_of(v)
  local out = {}
  for k, x in pairs(type(v) == "table" and v or {}) do
    local key, n = item_key(k), num(x)
    if key and n and n ~= 0 then out[key] = n end
  end
  return out
end

-- { [id] = number } from pairs, keeping only the given ids.
local function id_numbers(list, ids)
  local out = {}
  for _, pair in ipairs(type(list) == "table" and list or {}) do
    local id = type(pair) == "table" and num(pair[1])
    local v = type(pair) == "table" and num(pair[2])
    if id and v and ids[id] then out[id] = v end
  end
  return out
end

-- What a captured line is worked out from: one entry per set of machine values.
local function variants_of(v, kind)
  if type(v) ~= "table" then return nil end
  local out = {}
  for _, x in ipairs(v) do
    if type(x) == "table" then
      local n, prod = num(x.n), num(x.productivity)
      if n and n > 0 and prod then
        local base = type(x.base) == "table" and flow_of(x.base) or nil
        local speed = num(x.speed)
        -- a crafter needs its speed, a drill its base flow
        if (kind == "recipe" and speed) or (kind == "mining" and base) then
          -- (what a machine with a burner takes and leaves a second)
          local fuel = type(x.fuel) == "table" and flow_of(x.fuel) or nil
          out[#out + 1] = { n = n, speed = speed, productivity = prod, quality_chance = math.max(0, math.min(1, num(x.quality_chance) or 0)), base = base,
            fuel = fuel and next(fuel) and fuel or nil }
        end
      end
    end
    if #out >= 100 then break end
  end
  return #out > 0 and out or nil
end

local function tier(v)
  local q = str(v, 100)
  if q == fp_util.NORMAL then return nil end
  return q
end

local function module_list(v)
  local out = {}
  for _, m in ipairs(type(v) == "table" and v or {}) do
    local slot = type(m) == "table" and num(m.slot)
    if slot and slot >= 1 and slot <= 64 and slot == math.floor(slot) and str(m.name) then
      out[#out + 1] = { slot = slot, name = str(m.name), quality = tier(m.quality) }
    end
  end
  return out
end

-- The configuration of a recipe line added by hand.
local function config_of(c)
  if type(c) ~= "table" or not str(c.machine) then return nil end
  local count = num(c.beacon_count)
  return {
    machine = str(c.machine), machine_quality = tier(c.machine_quality), recipe_quality = tier(c.recipe_quality),
    modules = module_list(c.modules), beacon = str(c.beacon), beacon_quality = tier(c.beacon_quality),
    beacon_count = count and math.max(0, math.min(1000, math.floor(count))) or nil, beacon_modules = module_list(c.beacon_modules),
    speed = num(c.speed), prod = num(c.prod), fuel = str(c.fuel),
  }
end

local function deserialize_line(l, id)
  return {
    id = id, kind = LINE_KINDS[l.kind] and l.kind or "custom",
    recipe = str(l.recipe), machine = str(l.machine), resource = str(l.resource), label = str(l.label),
    count = math.max(0, num(l.count) or 0), flow = flow_of(l.flow), fluid_keys = key_set(l.fluid_keys),
    overridden = l.overridden == true, idle = l.idle == true or nil, key = str(l.key),
    speed_pct = num(l.speed_pct), prod_pct = num(l.prod_pct), manual = l.manual == true or nil,
    assigned_from = str(l.assigned_from),
    recipe_quality = tier(l.recipe_quality), machine_quality = tier(l.machine_quality),
    variants = variants_of(l.variants, l.kind), config = config_of(l.config), plants = num(l.plants),
  }
end

--- @param format number? the string's format (default: the current one)
function exchange.deserialize_factory(s, format)
  if type(s) ~= "table" then error("factory is not a table") end
  format = format or exchange.FORMAT
  local f = model.new_factory(model.LIST_KINDS[s.kind] and s.kind or "factory")
  f.name = str(s.name) or "Imported"
  local icon = s.icon
  if type(icon) == "table" and model.ICON_TABLES[icon.type or "item"] and str(icon.name) then
    f.icon = { type = icon.type or "item", name = str(icon.name) }
  end
  f.copies = math.max(0, num(s.copies) or 1)
  if model.LIST_KINDS[f.kind] then
    -- a sink, void or import is its items: lines, anchors and splits of older strings are ignored
    f.sink_items = {}
    local sink = f.kind == "sink"
    for _, row in ipairs(type(s.sink_items) == "table" and s.sink_items or {}) do
      local key = type(row) == "table" and item_key(row.key)
      if key then
        local fluid = row.fluid == true and key:sub(1, 7) == "custom/" or nil
        -- a void or import has no rates of its own
        -- a void or import row can stand for tiers of its item (a quality condition)
        local quality = not sink and conditions.parse_condition(row.quality) and str(row.quality) or nil
        if quality then key = fp_util.base_key(key) end
        -- a void's item that spoils is burnt or left to spoil (before format 3: all of it went)
        local burnt = f.kind == "void" and (format < 3 or row.burnt == true) or nil
        -- a sink's row: typed as packs, not research; seconds on the way. An import's: percent it arrives at
        local lab = nil
        if sink and row.lab == false then lab = false end
        local transit = sink and num(row.transit)
        local fresh = f.kind == "import" and num(row.fresh)
        f.sink_items[#f.sink_items + 1] = { key = key, rate = sink and math.abs(num(row.rate) or 0) or nil, fluid = fluid, quality = quality, burnt = burnt,
          lab = lab, transit = transit and transit > 0 and transit or nil, fresh = fresh and math.max(0, math.min(100, fresh)) or nil }
      end
    end
    local scale = sink and num(s.scale)
    if scale and scale < 1 then f.scale = math.max(0, scale) end
    return f
  end
  -- line ids must be unique positive integers: others get a new id after the highest
  local ids, pending, max_id = {}, {}, 0
  for _, l in ipairs(type(s.lines) == "table" and s.lines or {}) do
    if type(l) ~= "table" then error("line is not a table") end
    local id = num(l.id)
    if id and id >= 1 and id == math.floor(id) and not ids[id] then
      ids[id] = true
      if id > max_id then max_id = id end
      f.lines[#f.lines + 1] = deserialize_line(l, id)
    else
      pending[#pending + 1] = l
    end
  end
  for _, l in ipairs(pending) do
    max_id = max_id + 1
    ids[max_id] = true
    f.lines[#f.lines + 1] = deserialize_line(l, max_id)
  end
  f.next_line_id = math.max(math.floor(num(s.next_line_id) or 0), max_id + 1)
  f.anchors = id_numbers(s.anchors, ids)
  for _, sp in ipairs(type(s.splits) == "table" and s.splits or {}) do
    local item = type(sp) == "table" and item_key(sp.item)
    if item then f.splits[#f.splits + 1] = { item = item, shares = id_numbers(sp.shares, ids) } end
  end
  f.external = key_set(s.external)
  local removed = {}
  for _, k in ipairs(type(s.removed_keys) == "table" and s.removed_keys or {}) do
    if str(k) then removed[k] = true end
  end
  if next(removed) then f.removed_keys = removed end
  local holds = {}
  for k, v in pairs(type(s.holds) == "table" and s.holds or {}) do
    local key, seconds = item_key(k), num(v)
    if key and seconds and seconds > 0 then holds[key] = seconds end
  end
  if next(holds) then f.holds = holds end
  return f
end

--- Envelope for factories with their plan's splits between them (kept on import when
--- at least two of their factories come along).
--- @param key string the plan they come from
function exchange.pack(factories, key)
  local out = { fp = exchange.FORMAT, kind = "plan", factories = {}, splits = {} }
  for _, f in ipairs(factories) do out.factories[#out.factories + 1] = exchange.serialize_factory(f) end
  for _, s in ipairs(model.plan(key).splits) do
    out.splits[#out.splits + 1] = { item = s.item, shares = pairs_of(s.shares), match_usage = s.match_usage or nil }
  end
  -- the plan's Quality switch (older versions ignore it)
  if model.plan(key).quality then out.quality = true end
  return out
end

--- Unpack an envelope into new factory tables (ids not assigned yet).
--- Malformed data never raises: it returns nil and an error key.
--- @return table? { factories = { {old_id, factory} }, splits } or nil, error
function exchange.unpack(data)
  if type(data) ~= "table" or tonumber(data.fp) == nil or type(data.factories) ~= "table" then
    return nil, "not-a-planner-string"
  end
  if tonumber(data.fp) > exchange.FORMAT then return nil, "newer-format" end
  local ok, result = pcall(exchange.unpack_unchecked, data)
  if not ok then return nil, "not-a-planner-string" end
  return result
end

--- A plan unit's id in a split: a factory's (a number), or a void's or import's unit
--- ("<id>:<item key>", one per item).
local function unit_id(v)
  if type(v) == "string" then
    local id, key = v:match("^(%d+):(.+)$")
    key = item_key(key)
    if id and key and num(id) then return plan.unit_id(num(id), key) end
    return nil
  end
  return num(v)
end

function exchange.unpack_unchecked(data)
  local out = { factories = {}, splits = {}, quality = data.quality == true or nil }
  for _, s in ipairs(data.factories) do
    out.factories[#out.factories + 1] = { old_id = num(type(s) == "table" and s.id), factory = exchange.deserialize_factory(s, tonumber(data.fp)) }
  end
  for _, sp in ipairs(type(data.splits) == "table" and data.splits or {}) do
    local item = type(sp) == "table" and item_key(sp.item)
    if item then
      local shares = {}
      for _, pair in ipairs(type(sp.shares) == "table" and sp.shares or {}) do
        local id = type(pair) == "table" and unit_id(pair[1])
        local v = type(pair) == "table" and num(pair[2])
        if id and v then shares[id] = v end
      end
      out.splits[#out.splits + 1] = { item = item, shares = shares, match_usage = sp.match_usage == true or nil }
    end
  end
  return out
end

--- Add unpacked factories to a plan with new ids. Plan splits are remapped.
--- All or nothing: every factory is checked and balanced before the first one is saved.
--- @param key string the plan (surface name) they go to
--- @return table[] new factories
function exchange.add_to_plan(unpacked, player_index, key)
  local p = model.plan(key)
  for _, entry in ipairs(unpacked.factories) do
    entry.factory.id = nil
    model.validate_factory(entry.factory)
    plan.balance_factory(entry.factory)
  end
  local remap, added = {}, {}
  for _, entry in ipairs(unpacked.factories) do
    local _, saved = model.save_factory(entry.factory, {}, player_index, true, key)
    if entry.old_id then remap[entry.old_id] = saved.id end
    added[#added + 1] = saved
  end
  for _, sp in ipairs(unpacked.splits or {}) do
    local shares, n = {}, 0
    for old, pct in pairs(sp.shares) do
      -- a factory's id, or the unit of a void or import ("<id>:<item key>")
      local id, item = plan.unit_owner(old)
      local new = id and remap[id]
      if new then
        shares[item and plan.unit_id(new, item) or new] = pct
        n = n + 1
      end
    end
    -- (a split on an item the plan has a split on joins it)
    if n >= 2 then model.add_plan_split(p, { item = sp.item, shares = shares, match_usage = sp.match_usage }) end
  end
  if unpacked.quality then p.quality = true end
  -- a void or import that came along joins the plan's own (one of each per plan), and its
  -- shares in the splits with it
  draft.merge_boundaries(key, player_index)
  return added
end

-- Strings (runtime) ---------------------------------------------------------------------

function exchange.encode(data)
  return helpers.encode_string(helpers.table_to_json(data))
end

function exchange.decode(text)
  if type(text) ~= "string" then return nil end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return nil end
  local json = helpers.decode_string(text)
  if not json then return nil end
  return helpers.json_to_table(json)
end

return exchange
