------------------------------------------------------------------------
-- MB_Companion - Craft: state, recipe data (decorate / enrich), filters, grouping, loading
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local lower = ns.lower

local Craft = {}
ns.Craft = Craft
Craft.internal = {}   -- locals shared between the files of this module


local MAX_QTY = 999

Craft.bot = nil
Craft.skillId = nil
Craft.recipes = {}
Craft.filtered = {}
Craft.selected = nil
Craft.loading = false
Craft.qty = 1
Craft.filters = { text = "", craftable = false, sub = "", slot = "",
                  diff = { orange = true, yellow = true, green = true, gray = true },
                  q = { [1] = true, [2] = true, [3] = true, [4] = true } }
Craft.collapsed = {}      -- skillId..":"..group -> true
Craft.display = {}        -- flattened rows (headers + recipes) shown in the list
Craft.filterListsDirty = true
Craft.jobs = {}           -- lower(bot) -> running craft job
Craft.statusByBot = {}    -- lower(bot) -> last status line

local function notify()
  if Craft.view and Craft.view:IsVisible() then Craft.view:Update() end
end

local function setStatus(bot, text)
  Craft.statusByBot[lower(bot)] = text
  notify()
end

local function diffInfo(d)
  return ns.DIFF[d] or ns.DIFF.gray
end

------------------------------------------------------------------------
-- Recipe data
------------------------------------------------------------------------
local function materialsCraftable(r)
  local min
  for _, m in ipairs(r.materials) do
    if m.required > 0 then
      local c = math.floor(m.available / m.required)
      if not min or c < min then min = c end
    end
  end
  return min or 0
end

local function decorate(raw, skillId)
  local list = {}
  for _, r in ipairs(raw or {}) do
    local name, icon, cast = ns.SpellInfo(r.spellId)
    local d = {
      spellId = r.spellId, itemId = r.itemId, skillId = r.skillId or skillId,
      difficulty = (r.difficulty and r.difficulty ~= "") and r.difficulty or "gray",
      craftable = r.craftable or 0, materials = {},
      spellName = name, display = name, lname = lower(name), spellIcon = icon, castTime = cast,
      resolved = false,
    }
    for _, m in ipairs(r.materials or {}) do
      d.materials[#d.materials + 1] = { itemId = m.itemId, required = m.required, available = m.available }
    end
    list[#list + 1] = d
  end
  return list
end

-- Fill name / real item icon / rarity / subclass / slot from the item that
-- the recipe creates. Needs the item in the client cache (see StartEnrich).
-- Returns true when the recipe became resolved during this call.
local function enrich(r)
  if r.resolved then return false end

  if (r.itemId or 0) <= 0 then
    -- enchantments etc.: no created item. The spell icon is the right one;
    -- the part before " - " ("Enchant Bracer - Assault") is the category.
    r.resolved = true
    local p = string.find(r.spellName, " - ", 1, true)
    if p and p > 1 then r.subclass = string.sub(r.spellName, 1, p - 1) end
    r.group = r.subclass or L.OTHER
    return true
  end

  local name, _, quality, _, _, itemType, itemSubType, _, equipLoc, tex = GetItemInfo(r.itemId)
  if not name then return false end

  r.resolved = true
  r.display = name
  r.lname = lower(name)
  r.itemIcon = tex
  r.quality = quality
  if itemSubType and itemSubType ~= "" then r.subclass = itemSubType else r.subclass = itemType end
  if equipLoc and equipLoc ~= "" then r.slot = _G[equipLoc] end
  r.group = r.slot or r.subclass or L.OTHER
  return true
end

local function qBucket(q)
  if not q then return nil end
  if q <= 1 then return 1 end
  if q >= 4 then return 4 end
  return q
end

local function groupRank(g)
  if g == L.GROUP_LOADING then return 2 end
  if g == L.OTHER then return 1 end
  return 0
end

local function byDifficultyThenName(a, b)
  local oa, ob = diffInfo(a.difficulty).order, diffInfo(b.difficulty).order
  if oa ~= ob then return oa < ob end
  if a.display ~= b.display then return a.display < b.display end
  return a.spellId < b.spellId
end

-- Flatten the filtered recipes into collapsible groups (like the original
-- WotLK trade skill window).
function Craft.BuildDisplay()
  local groups, order = {}, {}
  for _, r in ipairs(Craft.filtered) do
    local g = r.group or L.GROUP_LOADING
    if not groups[g] then groups[g] = {}; order[#order + 1] = g end
    table.insert(groups[g], r)
  end
  table.sort(order, function(a, b)
    local ra, rb = groupRank(a), groupRank(b)
    if ra ~= rb then return ra < rb end
    return lower(a) < lower(b)
  end)

  local searching = Craft.filters.text ~= ""
  local out = {}
  for _, g in ipairs(order) do
    local list = groups[g]
    table.sort(list, byDifficultyThenName)
    local key = tostring(Craft.skillId) .. ":" .. g
    local collapsed = (not searching) and Craft.collapsed[key] or false
    out[#out + 1] = { header = g, key = key, count = #list, collapsed = collapsed }
    if not collapsed then
      for _, r in ipairs(list) do out[#out + 1] = { recipe = r } end
    end
  end
  Craft.display = out
end

function Craft.ApplyFilters()
  local f = Craft.filters
  local text = lower(f.text)
  local out = {}
  for _, r in ipairs(Craft.recipes) do
    local ok = f.diff[r.difficulty] ~= false
    if ok and f.craftable and (r.craftable or 0) <= 0 then ok = false end
    if ok and text ~= "" and not string.find(r.lname, text, 1, true) then ok = false end
    if ok and f.sub ~= "" and r.subclass ~= f.sub then ok = false end
    if ok and f.slot ~= "" and r.slot ~= f.slot then ok = false end
    if ok then
      local b = qBucket(r.quality)
      if b and f.q[b] == false then ok = false end
    end
    if ok then out[#out + 1] = r end
  end
  Craft.filtered = out
  Craft.BuildDisplay()
end

function Craft.SetAllCollapsed(collapsed)
  local seen = {}
  for _, r in ipairs(Craft.filtered) do
    local g = r.group or L.GROUP_LOADING
    seen[tostring(Craft.skillId) .. ":" .. g] = true
  end
  for key in pairs(seen) do Craft.collapsed[key] = collapsed or nil end
  Craft.BuildDisplay()
end

-- distinct sub-categories and slots of the current profession
function Craft.GetFilterValues()
  local subs, slots, seenSub, seenSlot = {}, {}, {}, {}
  for _, r in ipairs(Craft.recipes) do
    if r.subclass and not seenSub[r.subclass] then seenSub[r.subclass] = true; subs[#subs + 1] = r.subclass end
    if r.slot and not seenSlot[r.slot] then seenSlot[r.slot] = true; slots[#slots + 1] = r.slot end
  end
  table.sort(subs, function(a, b) return lower(a) < lower(b) end)
  table.sort(slots, function(a, b) return lower(a) < lower(b) end)
  return subs, slots
end

local function reselect(spellId)
  Craft.selected = nil
  if spellId then
    for _, r in ipairs(Craft.recipes) do
      if r.spellId == spellId then Craft.selected = r break end
    end
  end
end

-- Item data comes from the client item cache, which is filled
-- asynchronously by the server: poll + prime a few items per tick.
function Craft.StartEnrich()
  Craft.enrichToken = (Craft.enrichToken or 0) + 1
  local token, ticks = Craft.enrichToken, 0
  local function tick()
    if token ~= Craft.enrichToken then return end
    ticks = ticks + 1
    local pending, changed, primed = 0, false, 0
    for _, r in ipairs(Craft.recipes) do
      if not r.resolved then
        if enrich(r) then
          changed = true
        else
          pending = pending + 1
          if primed < 30 and (r.primedAt or -99) <= ticks - 4 then
            r.primedAt = ticks
            primed = primed + 1
            ns.PrimeItem(r.itemId)
          end
        end
      end
    end
    if changed then
      Craft.filterListsDirty = true
      Craft.ApplyFilters()
      notify()
    end
    if pending > 0 and ticks < 30 then ns.After(0.6, tick) end
  end
  tick()
end

function Craft.ResetCategoryFilters()
  Craft.filters.sub = ""
  Craft.filters.slot = ""
  Craft.filterListsDirty = true
end

------------------------------------------------------------------------
-- Loading
------------------------------------------------------------------------
function Craft.LoadRecipes(bot, skillId, cb)
  Craft.loading = true
  Bridge.RequestRecipes(bot, skillId, function(recipes, err)
    if lower(Craft.bot or "") == lower(bot) and Craft.skillId == skillId then
      Craft.loading = false
      if recipes then
        local keep = Craft.selected and Craft.selected.spellId
        Craft.recipes = decorate(recipes, skillId)
        Craft.filterListsDirty = true
        Craft.StartEnrich()
        Craft.ApplyFilters()
        reselect(keep)
        Craft.loadError = nil
      else
        Craft.loadError = err
      end
      notify()
    end
    if cb then cb(recipes, err) end
  end)
end

-- skillId optional: keep the current one when still valid
function Craft.Open(bot, skillId)
  local botChanged = lower(Craft.bot or "") ~= lower(bot)
  Craft.bot = bot
  if botChanged then
    Craft.recipes, Craft.filtered, Craft.display, Craft.selected = {}, {}, {}, nil
    Craft.skillId = nil
    Craft.qty = 1
    Craft.ResetCategoryFilters()
  end

  local function chooseAndLoad(profs)
    if lower(Craft.bot or "") ~= lower(bot) then return end
    if not profs or #profs == 0 then notify() return end
    local wanted = skillId or Craft.skillId
    local found
    for _, p in ipairs(profs) do if p.skillId == wanted then found = p break end end
    if not found then
      for _, p in ipairs(profs) do if p.category == "profession" then found = p break end end
    end
    found = found or profs[1]
    Craft.SelectProfession(found.skillId)
  end

  local cached = Bridge.GetCachedProfessions(bot)
  if cached then chooseAndLoad(cached) end
  -- always refresh levels; it is a cheap request
  Bridge.RequestSkills(bot, function(profs)
    if profs then
      if not cached then chooseAndLoad(profs) else notify() end
    end
  end)
  notify()
end

function Craft.SelectProfession(skillId)
  if not Craft.bot then return end
  if Craft.skillId ~= skillId then
    Craft.recipes, Craft.filtered, Craft.display, Craft.selected = {}, {}, {}, nil
    Craft.qty = 1
    Craft.ResetCategoryFilters()
  end
  Craft.skillId = skillId
  local cachedRecipes = Bridge.GetCachedRecipes(Craft.bot, skillId)
  if cachedRecipes and #Craft.recipes == 0 then
    Craft.recipes = decorate(cachedRecipes, skillId)
    Craft.StartEnrich()
    Craft.ApplyFilters()
  end
  Craft.LoadRecipes(Craft.bot, skillId)
  notify()
end

function Craft.Refresh()
  if Craft.bot and Craft.skillId then
    Craft.LoadRecipes(Craft.bot, Craft.skillId)
    Bridge.RequestSkills(Craft.bot, function() notify() end)
  end
end

-- shared with the other files of this module
Craft.internal.MAX_QTY = MAX_QTY
Craft.internal.diffInfo = diffInfo
Craft.internal.materialsCraftable = materialsCraftable
Craft.internal.notify = notify
Craft.internal.setStatus = setStatus
