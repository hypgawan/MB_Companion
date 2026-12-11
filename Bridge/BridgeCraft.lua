------------------------------------------------------------------------
-- MB_Companion - Bridge: skills, recipes, craft and reagent purchase
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower
local Comm = Bridge.internal.Comm
local enqueue = Bridge.internal.enqueue
local newQueue = Bridge.internal.newQueue

------------------------------------------------------------------------
-- Skills (profession list + skill level) of a bot
------------------------------------------------------------------------
Bridge.skillsCache = {}   -- lower(bot) -> { time=, professions={...} }

local skillsQueue = newQueue(4, function(job)
  local c = Comm()
  return c and c.RequestBotSkills(job.params.bot)
end)

local function extractProfessions(items)
  local list = {}
  for _, s in ipairs(items or {}) do
    if s.category == "profession" or s.category == "secondary" then
      list[#list + 1] = {
        skillId = s.skillId, name = s.name, key = s.key,
        value = s.value or 0, max = s.max or 0, category = s.category,
      }
    end
  end
  table.sort(list, function(a, b)
    if a.category ~= b.category then return a.category == "profession" end
    return (a.name or "") < (b.name or "")
  end)
  return list
end

function Bridge.GetCachedProfessions(bot)
  local e = Bridge.skillsCache[lower(bot)]
  return e and e.professions or nil, e and e.time or nil
end

-- cb(professions | nil, err)
function Bridge.RequestSkills(bot, cb)
  Bridge.EnsureInstalled()
  enqueue(skillsQueue, "skills:" .. lower(bot), { bot = bot }, function(data, err)
    if data then
      local profs = extractProfessions(data)
      Bridge.skillsCache[lower(bot)] = { time = GetTime(), professions = profs }
      cb(profs)
    else
      cb(nil, err)
    end
  end)
end

------------------------------------------------------------------------
-- Recipes of one profession
------------------------------------------------------------------------
Bridge.recipeCache = {}   -- lower(bot)..":"..skillId -> { time=, recipes= }

local recipesQueue = newQueue(6, function(job)
  local c = Comm()
  return c and c.RequestProfessionRecipes(job.params.bot, job.params.skillId)
end)

function Bridge.GetCachedRecipes(bot, skillId)
  local e = Bridge.recipeCache[lower(bot) .. ":" .. tostring(skillId)]
  return e and e.recipes or nil
end

-- cb(recipes | nil, err)
function Bridge.RequestRecipes(bot, skillId, cb)
  Bridge.EnsureInstalled()
  local key = "recipes:" .. lower(bot) .. ":" .. tostring(skillId)
  enqueue(recipesQueue, key, { bot = bot, skillId = skillId }, function(data, err)
    if data then
      Bridge.recipeCache[lower(bot) .. ":" .. tostring(skillId)] = { time = GetTime(), recipes = data }
      cb(data)
    else
      cb(nil, err)
    end
  end)
end

------------------------------------------------------------------------
-- Craft one item (one cast). Result is delivered through the wrapped
-- OnBridgeProfessionRecipeCraftResult callback.
------------------------------------------------------------------------
local craftPending = {}   -- lower(bot)..":"..spellId -> cb(result, reason)

-- cb(result "OK"|"ERR", reason). Always called asynchronously.
function Bridge.Craft(bot, skillId, spellId, itemId, cb)
  Bridge.EnsureInstalled()
  local c = Comm()
  local function fail(reason)
    ns.After(0, function() cb("ERR", reason) end)
    return false
  end
  if not c or type(c.RunProfessionRecipeCraft) ~= "function" then return fail("NO_BRIDGE") end

  local key = lower(bot) .. ":" .. tostring(spellId)
  if craftPending[key] then return fail("BUSY") end
  craftPending[key] = cb

  local token = c.RunProfessionRecipeCraft(bot, skillId, spellId, itemId or 0)
  if not token then
    craftPending[key] = nil
    return fail("SEND_FAILED")
  end

  -- Safety net: MultiBot.Comm already times out after ~5 s, but never let a
  -- lost answer block this bot/recipe forever.
  ns.After(9, function()
    if craftPending[key] == cb then
      craftPending[key] = nil
      local ok, err = pcall(cb, "ERR", "TIMEOUT")
      if not ok then geterrorhandler()(err) end
    end
  end)
  return true
end

------------------------------------------------------------------------
-- Buy a reagent from a nearby vendor ("acheter" feature of MultiBot:
-- inventory action BUY_ITEM, executed server side by the bridge).
-- cb(result, reason, boughtCount)
------------------------------------------------------------------------
-- Same call as the "Buy" button of MultiBot's own recipe window
-- (UI/MultiBotCharacterInfoFrame.lua): one BUY_ITEM request, fire and forget.
-- No callback and no waiting on purpose: MultiBot's global handler
-- (MultiBot.OnBridgeInventoryItemActionResult) already reports the outcome in
-- the chat ("Purchase failed: no vendor nearby", ...), exactly as it does for
-- MultiBot's own button. Returns true when the request was sent.
function Bridge.RequestBuy(bot, itemId, count)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemAction) ~= "function" then return false end
  return c.RunInventoryItemAction(bot, "BUY_ITEM", itemId, count) and true or false
end

-- shared with the other files of this module
Bridge.internal.craftPending = craftPending
Bridge.internal.recipesQueue = recipesQueue
Bridge.internal.skillsQueue = skillsQueue
