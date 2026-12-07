------------------------------------------------------------------------
-- MBCrafter - Bridge adapter
--
-- Talks to MultiBot Chatless through its PUBLIC runtime API only
-- (MultiBot.Comm.*). MultiBot itself is never modified.
--
-- Responses of the bridge are delivered through global callbacks
-- (MultiBot.OnBridgeBotSkills / OnBridgeProfessionRecipes /
-- OnBridgeProfessionRecipeCraftResult). We wrap those callbacks:
--   * if the response belongs to a request WE sent -> we consume it and
--     MultiBot's own windows are not touched;
--   * otherwise it is forwarded untouched to the original handler.
------------------------------------------------------------------------
local ns = MBCrafter
local L = ns.L
local lower = ns.lower

local Bridge = {}
ns.Bridge = Bridge

local function Comm()
  return MultiBot and MultiBot.Comm or nil
end

function Bridge.IsAvailable()
  local c = Comm()
  return c ~= nil
     and type(c.RequestBotSkills) == "function"
     and type(c.RequestProfessionRecipes) == "function"
     and type(c.RunProfessionRecipeCraft) == "function"
end

------------------------------------------------------------------------
-- Generic "one request at a time" queue (MultiBot.Comm keeps a single
-- active request slot per kind of request).
------------------------------------------------------------------------
local function runCallbacks(job, a, b)
  for _, cb in ipairs(job.callbacks) do
    local ok, err = pcall(cb, a, b)
    if not ok then geterrorhandler()(err) end
  end
end

local function newQueue(timeout, sender)
  return { list = {}, active = nil, timeout = timeout, sender = sender }
end

local pump

local function finishActive(q, data, err)
  local job = q.active
  if not job then return end
  q.active = nil
  ns.Cancel(job.timer)
  runCallbacks(job, data, err)
  pump(q)
end

pump = function(q)
  if q.active then return end
  local job = table.remove(q.list, 1)
  if not job then return end
  q.active = job
  local ok = false
  local success, res = pcall(q.sender, job)
  if success then ok = res and true or false end
  if not ok then
    q.active = nil
    runCallbacks(job, nil, "SEND_FAILED")
    return pump(q)
  end
  job.timer = ns.After(q.timeout, function()
    if q.active == job then
      q.active = nil
      runCallbacks(job, nil, "TIMEOUT")
      pump(q)
    end
  end)
end

local function enqueue(q, key, params, cb)
  if q.active and q.active.key == key then
    q.active.callbacks[#q.active.callbacks + 1] = cb
    return
  end
  for _, job in ipairs(q.list) do
    if job.key == key then
      job.callbacks[#job.callbacks + 1] = cb
      return
    end
  end
  local job = { key = key, params = params, callbacks = { cb } }
  q.list[#q.list + 1] = job
  pump(q)
end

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
function Bridge.Buy(bot, itemId, count, cb)
  Bridge.EnsureInstalled()
  local c = Comm()
  local function fail(reason)
    ns.After(0, function() cb("ERR", reason, 0) end)
    return false
  end
  if not c or type(c.RunInventoryItemAction) ~= "function" then return fail("NO_BRIDGE") end

  local token = c.RunInventoryItemAction(bot, "BUY_ITEM", itemId, count,
    function(_, _, _, result, reason, moved)
      moved = tonumber(moved) or 0
      if moved > 0 then
        -- partial purchases still report the reason (e.g. NOT_ENOUGH_MONEY)
        cb("OK", reason, moved)
      else
        cb("ERR", (reason and reason ~= "") and reason or "BUY_FAILED", 0)
      end
    end,
    { silentFeedback = true })

  if not token then return fail("SEND_FAILED") end
  return true
end

------------------------------------------------------------------------
-- Bot / human detection (BOT_TARGET_RESOLVE).
--   status OK                  -> controllable bot of ours
--   ERR + reason NOT_ALLOWED   -> human player (or a bot we cannot control)
--   anything else              -> unknown, retried later
------------------------------------------------------------------------
Bridge.botCache = {}   -- lower(name) -> true (bot) | false (not ours / human)

local resolveList, resolveBusy = {}, false
local resolveJobs = {}          -- key -> job (queued or running), for de-duplication
local resolveUnavailableUntil = 0

local function resolveNext()
  if resolveBusy then return end
  local job = table.remove(resolveList, 1)
  if not job then return end
  resolveBusy = true
  local done = false

  local function finish(isBot)
    if done then return end
    done = true
    resolveBusy = false
    resolveJobs[job.key] = nil
    if isBot ~= nil then Bridge.botCache[job.key] = isBot end
    for _, cb in ipairs(job.callbacks) do
      local ok, err = pcall(cb, isBot)
      if not ok then geterrorhandler()(err) end
    end
    resolveNext()
  end

  local c = Comm()
  if not c or type(c.ResolveBotTarget) ~= "function" or GetTime() < resolveUnavailableUntil then
    return finish(nil)
  end

  local token = c.ResolveBotTarget(job.name, function(result)
    if type(result) ~= "table" then return finish(nil) end
    if result.status == "OK" then
      finish(true)
    elseif result.reason == "NOT_ALLOWED" then
      finish(false)
    else
      finish(nil)
    end
  end)

  if not token then
    -- not connected / not capable (yet): do not hammer the bridge
    resolveUnavailableUntil = GetTime() + 5
    return finish(nil)
  end

  -- safety net in case no callback ever comes back
  ns.After(6, function() finish(nil) end)
end

-- cb(true | false | nil)
function Bridge.ResolveBot(name, cb)
  local key = lower(name)
  local cached = Bridge.botCache[key]
  if cached ~= nil then
    ns.After(0, function() cb(cached) end)
    return
  end
  local existing = resolveJobs[key]
  if existing then
    existing.callbacks[#existing.callbacks + 1] = cb
    return
  end
  local job = { key = key, name = name, callbacks = { cb } }
  resolveJobs[key] = job
  resolveList[#resolveList + 1] = job
  resolveNext()
end

------------------------------------------------------------------------
-- Wrappers on MultiBot's response callbacks
------------------------------------------------------------------------
local wrappers = {}   -- name -> wrapper function currently installed

local function install(name, build)
  if not MultiBot then return end
  local current = MultiBot[name]
  if current ~= nil and current == wrappers[name] then return end  -- already ours
  local original = current
  local wrapper = build(original)
  wrappers[name] = wrapper
  MultiBot[name] = wrapper
end

function Bridge.EnsureInstalled()
  if not MultiBot then return false end

  install("OnBridgeBotSkills", function(orig)
    return function(botName, skills, ...)
      local q = skillsQueue
      if q.active and q.active.params.bot and lower(q.active.params.bot) == lower(botName) then
        finishActive(q, skills or {})
        return
      end
      if orig then return orig(botName, skills, ...) end
    end
  end)

  install("OnBridgeProfessionRecipes", function(orig)
    return function(botName, skillId, recipes, ...)
      local q = recipesQueue
      local a = q.active
      if a and lower(a.params.bot) == lower(botName)
         and tonumber(a.params.skillId) == tonumber(skillId) then
        finishActive(q, recipes or {})
        return
      end
      if orig then return orig(botName, skillId, recipes, ...) end
    end
  end)

  install("OnBridgeProfessionRecipeCraftResult", function(orig)
    return function(botName, skillId, spellId, itemId, result, reason, ...)
      local key = lower(botName) .. ":" .. tostring(spellId)
      local cb = craftPending[key]
      if cb then
        craftPending[key] = nil
        local ok, err = pcall(cb, result, reason)
        if not ok then geterrorhandler()(err) end
        return
      end
      if orig then return orig(botName, skillId, spellId, itemId, result, reason, ...) end
    end
  end)

  return true
end
