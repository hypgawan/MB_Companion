------------------------------------------------------------------------
-- MB_Companion - Bridge: inventory, item moves, banks, guild bank, stats, item actions, trade
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower
local Comm = Bridge.internal.Comm
local enqueue = Bridge.internal.enqueue
local newQueue = Bridge.internal.newQueue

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

-- ---- equip / unequip (the requests behind MultiBot's own equip and unequip buttons)
-- ITEM_EQUIP auto-equips: the SERVER picks the destination slot among the valid ones, and it
-- refuses bags and ammo (UNSUPPORTED_ITEM). ITEM_UNEQUIP takes a server slot 0..18.
function Bridge.CanEquip()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemEquipCapable) == "function" and c.IsInventoryItemEquipCapable() and true or false
end

function Bridge.CanUnequip()
  local c = Comm()
  return c ~= nil and type(c.IsInventoryItemUnequipCapable) == "function" and c.IsInventoryItemUnequipCapable() and true or false
end

function Bridge.Equip(bot, src)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemEquip) ~= "function" then return false end
  return c.RunInventoryItemEquip(bot, src.bag, src.slot, src.itemId, src.count) and true or false
end

function Bridge.Unequip(bot, serverSlot, itemId)
  Bridge.EnsureInstalled()
  local c = Comm()
  if not c or type(c.RunInventoryItemUnequip) ~= "function" then return false end
  return c.RunInventoryItemUnequip(bot, serverSlot, itemId) and true or false
end

-- A playerbots chat command (e.g. "e <item link>", the only way to equip AMMO: the bridge has
-- no request for it). Sent the way MultiBot sends its own whispers: MultiBot.ActionToTarget.
function Bridge.WhisperCommand(bot, text)
  if not bot or bot == "" or not text or text == "" then return false end
  if MultiBot and type(MultiBot.ActionToTarget) == "function" then
    return MultiBot.ActionToTarget(text, bot) ~= false
  end
  if type(SendChatMessage) == "function" then
    SendChatMessage(text, "WHISPER", nil, bot)
    return true
  end
  return false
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

-- shared with the other files of this module
Bridge.internal.PROBE_ITEM = PROBE_ITEM
Bridge.internal.bankQueue = bankQueue
Bridge.internal.exactQueue = exactQueue
Bridge.internal.gbankQueue = gbankQueue
Bridge.internal.isAnswerToUs = isAnswerToUs
Bridge.internal.movePending = movePending
Bridge.internal.multiBotWantsStats = multiBotWantsStats
Bridge.internal.probes = probes
Bridge.internal.resolveProbe = resolveProbe
