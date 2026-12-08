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

------------------------------------------------------------------------
-- Inventory, banks and item moves
--
-- Same Comm functions as MultiBot's own inventory / bank windows:
--   RequestInventoryExact  -> exact snapshot (bags + every (bag, slot))
--   RunInventoryItemMove   -> move / merge / swap between two exact slots
--   RunInventoryItemDepositExact (BANK_DEPOSIT / GBANK_DEPOSIT)
--   RunInventoryItemAction (BANK_WITHDRAW / GBANK_WITHDRAW), fire and forget
--   RequestBank / RequestGuildBank -> list of "item line"s (grouped per item)
--
-- Results are OBSERVED, never awaited through a callback: MultiBot's global
-- handler runs unprotected before any callback, so a callback is not a safe
-- thing to depend on. Every request below has its own timeout and the UI never
-- stays locked.
------------------------------------------------------------------------
Bridge.observers = {}   -- stats(stats) / itemResult(kind, bot, status, reason, bag, slot, itemId) / snapshot(bot, snap) / action(bot, action, itemId, result, reason, moved, command) / trade(bot, status, reason, bag, slot, itemId, count, tradeSlot)

function Bridge.InventoryAvailable()
  local c = Comm()
  return c ~= nil and type(c.RequestInventoryExact) == "function"
end

function Bridge.CanMove()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemMoveCapable) == "function"
     and c.IsInventoryItemMoveCapable() and true or false
end

function Bridge.CanDepositExact()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemDepositExactCapable) == "function"
     and c.IsInventoryItemDepositExactCapable() and true or false
end

-- ---- exact snapshot
local exactQueue = newQueue(8, function(job)
  local c = Comm()
  local token = c and c.RequestInventoryExact(job.params.bot)
  job.sendResult = token
  return token and true or false
end)

-- cb(snapshot | nil, err)
function Bridge.RequestInventory(bot, cb)
  Bridge.EnsureInstalled()
  enqueue(exactQueue, "inv:" .. lower(bot), { bot = bot }, cb)
end

-- ---- item move (src / dst are exact slots: {bag, slot, itemId, count})
local movePending = {}   -- token -> cb(status, reason)

-- cb(status "OK"|"ERR", reason). Always called, always asynchronously.
function Bridge.Move(bot, src, dst, cb)
  Bridge.EnsureInstalled()
  local c = Comm()
  local function fail(reason)
    ns.After(0, function() cb("ERR", reason) end)
    return false
  end
  if not c or type(c.RunInventoryItemMove) ~= "function" then return fail("NO_BRIDGE") end

  local token = c.RunInventoryItemMove(bot, src.bag, src.slot, src.itemId, src.count,
    dst.bag, dst.slot, dst.itemId or 0, dst.count or 0)
  if not token then return fail("SEND_FAILED") end

  local done = false
  local function once(status, reason)
    if done then return end
    done = true
    movePending[token] = nil
    local ok, err = pcall(cb, status, reason)
    if not ok then geterrorhandler()(err) end
  end
  movePending[token] = once
  -- Comm times out after 5 s and reports TIMEOUT itself; this is only a net.
  ns.After(12, function() once("ERR", "TIMEOUT") end)
  return true
end

-- ---- deposit (exact slot -> bank / guild bank). Fire and forget.
function Bridge.Deposit(bot, action, src)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c then return false end
  if Bridge.CanDepositExact() and type(c.RunInventoryItemDepositExact) == "function" then
    return c.RunInventoryItemDepositExact(bot, action, src.bag, src.slot, src.itemId, src.count) and true or false
  end
  -- older bridge: deposit by item id (moves matching stacks until >= count)
  if type(c.RunInventoryItemAction) ~= "function" then return false end
  return c.RunInventoryItemAction(bot, action, src.itemId, src.count) and true or false
end

-- ---- deposit by item id (no exact slot): the server moves WHOLE stacks of that
-- item until at least `count` items are in (count 0 = every stack).
function Bridge.DepositItem(bot, action, itemId, count)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemAction) ~= "function" then return false end
  return c.RunInventoryItemAction(bot, action, itemId, count or 0) and true or false
end

-- ---- bot stats (money, bag occupancy): the SAME request MultiBot's unit frames
-- use. The answers (one "STATS" packet per bot) are observed through
-- MultiBot.ApplyBridgeStats, so every answer, whoever asked, reaches us.
Bridge.stats = {}   -- lower(bot) -> { gold, silver, copper, bagUsed, bagTotal, ... }

-- Every STATS packet that MultiBot receives pops up ITS stats frame
-- (MultiBot.ApplyBridgeStats always ends with statsFrame:Show()). We only want
-- the numbers, so answers to OUR requests are kept away from MultiBot, unless
-- the player really uses MultiBot's stats feature (auto mode on, or the frame
-- already visible): then everything is forwarded as before.
local STATS_WINDOW = 4                                   -- seconds an answer is expected
local statsExpect = { all = 0, byName = {} }

local function multiBotWantsStats()
  if MultiBot and MultiBot.auto and MultiBot.auto.stats then return true end
  local f = MultiBot and MultiBot.stats
  return f ~= nil and type(f.IsShown) == "function" and f:IsShown() and true or false
end

local function isAnswerToUs(name)
  local now = GetTime()
  if now < statsExpect.all then return true end
  local t = statsExpect.byName[lower(name)]
  return t ~= nil and now < t
end

function Bridge.GetStats(bot)
  return Bridge.stats[lower(bot or "")]
end

-- bot = nil / "" -> every bot of the group
function Bridge.RequestStats(bot)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RequestStats) ~= "function" then return false end
  local sent = c.RequestStats(bot or "") and true or false
  if sent then
    local untilTime = GetTime() + STATS_WINDOW
    if bot == nil or bot == "" then statsExpect.all = untilTime
    else statsExpect.byName[lower(bot)] = untilTime end
  end
  return sent
end

-- ---- single item actions (exact stack) and the bulk actions of MultiBot's buttons
function Bridge.CanUse()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemUseCapable) == "function" and c.IsInventoryItemUseCapable() and true or false
end

function Bridge.CanDestroy()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemDestroyCapable) == "function" and c.IsInventoryItemDestroyCapable() and true or false
end

local function bridgeFlag(name)
  local st = MultiBot and MultiBot.bridge
  return st ~= nil and st.connected == true and st.inventoryCapable == true and st[name] == true
end
function Bridge.CanBulkSell() return bridgeFlag("inventoryBulkSellCapable") end
function Bridge.CanOpenItems() return bridgeFlag("inventoryOpenCapable") end

function Bridge.Use(bot, src)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemUse) ~= "function" then return false end
  return c.RunInventoryItemUse(bot, src.bag, src.slot, src.itemId, src.count) and true or false
end

function Bridge.Destroy(bot, src)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemDestroy) ~= "function" then return false end
  return c.RunInventoryItemDestroy(bot, src.bag, src.slot, src.itemId, src.count) and true or false
end

-- "SELL_VENDOR" = playerbots' "s vendor", "OPEN_ITEMS" = "open items": the exact
-- call MultiBot's own buttons make (no chat message).
function Bridge.BulkAction(bot, action)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemAction) ~= "function" then return false end
  return c.RunInventoryItemAction(bot, action, 0, 0) and true or false
end

-- ---- add an exact stack to the OPEN trade window with the bot
function Bridge.CanTrade()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemTradeCapable) == "function"
     and c.IsInventoryItemTradeCapable() and true or false
end

function Bridge.Trade(bot, src)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemTrade) ~= "function" then return false end
  return c.RunInventoryItemTrade(bot, src.bag, src.slot, src.itemId, src.count) and true or false
end

-- ---- withdraw: exactly MultiBot's "Withdraw" button (count 0 = every stack)
function Bridge.Withdraw(bot, action, itemId, count)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemAction) ~= "function" then return false end
  return c.RunInventoryItemAction(bot, action, itemId, count or 0) and true or false
end

-- ---- bank / guild bank listings (grouped per item by the server)
local bankQueue = newQueue(8, function(job)
  local c = Comm()
  local token = c and c.RequestBank and c.RequestBank(job.params.bot)
  job.sendResult = token
  return token and true or false
end)
local gbankQueue = newQueue(8, function(job)
  local c = Comm()
  local token = c and c.RequestGuildBank and c.RequestGuildBank(job.params.bot)
  job.sendResult = token
  return token and true or false
end)

-- cb({lines=, error=} | nil, err)
function Bridge.RequestBank(bot, cb)
  Bridge.EnsureInstalled()
  enqueue(bankQueue, "bank:" .. lower(bot), { bot = bot }, cb)
end

-- cb({lines=, error=, rights={canWithdraw=, remaining=}} | nil, err)
function Bridge.RequestGuildBank(bot, cb)
  Bridge.EnsureInstalled()
  enqueue(gbankQueue, "gbank:" .. lower(bot), { bot = bot }, cb)
end

-- ---- is a guild bank next to the bot?
-- The guild bank LISTING is not proximity checked by the server, but every
-- guild bank ACTION is (reason GUILD_BANK_NOT_FOUND, tested BEFORE the item
-- lookup). So we ask for an item that cannot exist: no side effect, and the
-- answer tells whether a guild bank is within reach.
local PROBE_ITEM = 4294967295
local probes = {}   -- lower(bot) -> { callbacks, timer }

local function resolveProbe(key, reason)
  local p = probes[key]
  if not p then return end
  probes[key] = nil
  ns.Cancel(p.timer)
  for _, cb in ipairs(p.callbacks) do
    local ok, err = pcall(cb, reason)
    if not ok then geterrorhandler()(err) end
  end
end

-- cb(reason). GUILD_BANK_NOT_FOUND = none nearby; ITEM_NOT_FOUND / NO_GUILD_BANK_RIGHTS = nearby.
function Bridge.ProbeGuildBank(bot, cb)
  Bridge.EnsureInstalled()
  local c = Comm()
  local key = lower(bot)
  if probes[key] then table.insert(probes[key].callbacks, cb) return end
  if not c or type(c.RunInventoryItemAction) ~= "function" then
    ns.After(0, function() cb("NO_BRIDGE") end)
    return
  end
  local token = c.RunInventoryItemAction(bot, "GBANK_WITHDRAW", PROBE_ITEM, 1, nil, { silentFeedback = true })
  if not token then
    ns.After(0, function() cb("SEND_FAILED") end)
    return
  end
  probes[key] = { callbacks = { cb }, timer = ns.After(5, function() resolveProbe(key, "TIMEOUT") end) }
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

  -- ---- inventory: snapshots and item-action results are OBSERVED (always
  -- forwarded to MultiBot), move results are matched by token, bank listings
  -- of OUR requests are consumed (MultiBot would pop up its own bank window).
  install("OnBridgeInventoryExactSnapshot", function(orig)
    return function(botName, snapshot, ...)
      local q = exactQueue
      if q.active and q.active.params.bot and lower(q.active.params.bot) == lower(botName) then
        finishActive(q, snapshot)
      end
      local o = Bridge.observers.snapshot
      if o then
        local ok, err = pcall(o, botName, snapshot)
        if not ok then geterrorhandler()(err) end
      end
      if orig then return orig(botName, snapshot, ...) end
    end
  end)

  install("OnBridgeInventoryItemMoveResult", function(orig)
    return function(botName, status, reason, srcBag, srcSlot, dstBag, dstSlot, command, ...)
      local token = type(command) == "table" and command.token or nil
      local once = token and movePending[token]
      if once then once(status, reason) end
      if orig then return orig(botName, status, reason, srcBag, srcSlot, dstBag, dstSlot, command, ...) end
    end
  end)

  install("OnBridgeInventoryItemActionResult", function(orig)
    return function(botName, action, itemId, result, reason, moved, command, ...)
      local key = lower(botName)
      if action == "GBANK_WITHDRAW" and tonumber(itemId) == PROBE_ITEM and probes[key] then
        resolveProbe(key, (reason and reason ~= "") and reason or "OK")
      else
        local o = Bridge.observers.action
        if o then
          local ok, err = pcall(o, botName, action, itemId, result, reason, moved, command)
          if not ok then geterrorhandler()(err) end
        end
      end
      if orig then return orig(botName, action, itemId, result, reason, moved, command, ...) end
    end
  end)

  -- every STATS packet: store it, tell the observers, then let MultiBot have it
  install("ApplyBridgeStats", function(orig)
    return function(stats, ...)
      local ours = false
      if type(stats) == "table" and type(stats.name) == "string" and stats.name ~= "" then
        Bridge.stats[lower(stats.name)] = stats
        ours = isAnswerToUs(stats.name)
        local o = Bridge.observers.stats
        if o then
          local ok, err = pcall(o, stats)
          if not ok then geterrorhandler()(err) end
        end
      end
      -- an answer to our request, and the player does not use MultiBot's stats
      -- frame: do not let MultiBot open it
      if ours and not multiBotWantsStats() then return true end
      if orig then return orig(stats, ...) end
    end
  end)

  -- results of single-item actions (use / destroy / sell / equip / unequip),
  -- whoever started them: observed, always forwarded to MultiBot
  for _, fname in ipairs({ "OnBridgeInventoryItemUseResult", "OnBridgeInventoryItemDestroyResult",
                           "OnBridgeInventoryItemSellResult", "OnBridgeInventoryItemEquipResult",
                           "OnBridgeInventoryItemUnequipResult" }) do
    local kind = string.match(fname, "OnBridgeInventoryItem(%a+)Result")
    install(fname, function(orig)
      return function(botName, status, reason, srcBag, srcSlot, srcItemId, ...)
        local o = Bridge.observers.itemResult
        if o then
          local ok, err = pcall(o, kind, botName, status, reason, srcBag, srcSlot, srcItemId)
          if not ok then geterrorhandler()(err) end
        end
        if orig then return orig(botName, status, reason, srcBag, srcSlot, srcItemId, ...) end
      end
    end)
  end

  install("OnBridgeInventoryItemTradeResult", function(orig)
    return function(botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot, command, ...)
      local o = Bridge.observers.trade
      if o then
        local ok, err = pcall(o, botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot)
        if not ok then geterrorhandler()(err) end
      end
      if orig then return orig(botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot, command, ...) end
    end
  end)

  install("OnBridgeBankItems", function(orig)
    return function(botName, lines, errorReason, token, ...)
      local q = bankQueue
      local a = q.active
      if a and ((token ~= nil and a.sendResult == token) or (token == nil and lower(a.params.bot) == lower(botName))) then
        finishActive(q, { lines = lines or {}, error = errorReason })
        return
      end
      if orig then return orig(botName, lines, errorReason, token, ...) end
    end
  end)

  install("OnBridgeGuildBankItems", function(orig)
    return function(botName, lines, errorReason, token, rights, ...)
      local q = gbankQueue
      local a = q.active
      if a and ((token ~= nil and a.sendResult == token) or (token == nil and lower(a.params.bot) == lower(botName))) then
        finishActive(q, { lines = lines or {}, error = errorReason, rights = rights })
        return
      end
      if orig then return orig(botName, lines, errorReason, token, rights, ...) end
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
