------------------------------------------------------------------------
-- MB_Companion - Inventory: trade window (start, mirror, add item, remove item by rebuilding the trade)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Inv = ns.Inventory
local lower = ns.lower
local notify = Inv.internal.notify

------------------------------------------------------------------------
-- Trade window (the bot's side is read from the real client trade frame)
------------------------------------------------------------------------
-- Ask the bot for a trade, exactly like MultiBot does: the WoW client API
-- InitiateTrade(name) (there is no server command for it). MultiBot's chat
-- filter is armed first so the inventory the bot whispers when a trade opens
-- does not flood the chat. `pending` = stack to add once the window is open.
function Inv.StartTrade(pending, onOpen)
  local bot = Inv.bot
  if not bot then return false end

  local info = Inv.TradeInfo()
  if info.open then
    if info.matches then return true end                          -- already open with this bot
    -- never close somebody else's trade on the player's behalf
    Inv.SetStatus(string.format(L.TRADE_WRONG_PARTNER, info.partner or "?", bot), 10)
    return false
  end
  if type(InitiateTrade) ~= "function" then Inv.SetStatus(L.TRADE_CANNOT_INITIATE) return false end

  if MultiBot and type(MultiBot.SuppressNextTradeInventoryDump) == "function" then
    pcall(MultiBot.SuppressNextTradeInventoryDump, bot)
  end
  local wait = { bot = bot, pending = pending, onOpen = onOpen }
  Inv.tradeWait = wait
  InitiateTrade(bot)
  Inv.SetStatus(string.format(L.TRADE_REQUESTED, bot), 6)

  -- out of range / refused: say so instead of waiting forever
  ns.After(5, function()
    if Inv.tradeWait ~= wait then return end
    Inv.tradeWait = nil
    local now = Inv.TradeInfo()
    if not (now.open and now.matches) then
      if Inv.tradeRebuild then Inv.tradeRebuild = nil; Inv.SetStatus(L.TRADE_REBUILD_FAILED, 15)
      else Inv.SetStatus(L.TRADE_NOT_OPENED, 12) end
    end
    notify()
  end)
  return true
end

-- called when the client shows a trade window
function Inv.OnTradeOpened()
  local wait = Inv.tradeWait
  if not wait then return end
  local info = Inv.TradeInfo()
  if not (info.open and info.matches) then return end
  Inv.tradeWait = nil
  if Inv.status ~= "" then Inv.SetStatus("") end
  -- give the server a moment to finish opening its side of the trade
  if wait.pending then
    ns.After(0.4, function()
      if lower(Inv.bot or "") == lower(wait.bot) then Inv.AddToTrade(wait.pending) end
    end)
  end
  if wait.onOpen then ns.After(0.4, wait.onOpen) end
end

function Inv.OpenTrade()
  Inv.tradeMode = true
  Inv.bankMode, Inv.bank = nil, nil
  notify()
  if Bridge.CanTrade() then Inv.StartTrade() end   -- the bot trades with us, no manual step
end

function Inv.CloseRight()
  Inv.tradeMode = false
  Inv.bankMode, Inv.bank = nil, nil
  notify()
end

-- Slot 7 is the "will not be traded" slot: the bridge puts soulbound gear there, to be enchanted.
Inv.TRADE_SLOTS = 7

-- { open, partner, matches, items = { [1..7] = {itemId, count} } }
function Inv.TradeInfo()
  local info = { open = false, matches = false, items = {} }
  if not (TradeFrame and TradeFrame:IsShown()) then return info end
  info.open = true
  local fs = TradeFrameRecipientNameText
  info.partner = (fs and fs:GetText()) or UnitName("NPC")
  info.matches = (info.partner ~= nil and Inv.bot ~= nil and lower(info.partner) == lower(Inv.bot))
  for i = 1, Inv.TRADE_SLOTS do
    local link = GetTradeTargetItemLink and GetTradeTargetItemLink(i)
    if link then
      local id = tonumber(string.match(link, "item:(%d+)") or "0") or 0
      if id > 0 then
        local _, _, count = GetTradeTargetItemInfo(i)
        info.items[i] = { itemId = id, count = tonumber(count) or 1 }
      end
    end
  end
  return info
end

function Inv.AddToTrade(src)
  if src.kind ~= "inv" then return end
  if not Bridge.CanTrade() then Inv.SetStatus(L.INV_TRADE_UNAVAILABLE) return end
  local info = Inv.TradeInfo()
  if not info.open then
    Inv.StartTrade(src)      -- open it for the player, then add this stack
    return
  end
  if not info.matches then Inv.SetStatus(ns.ReasonText("WRONG_TRADER")) return end
  local cur = Inv.ItemAt(src.bag, src.slot)
  if not cur or cur.itemId ~= src.itemId or cur.count ~= src.count then
    Inv.SetStatus(ns.ReasonText("SOURCE_STALE"))
    Inv.Refresh()
    return
  end
  if Bridge.Trade(Inv.bot, cur) then
    Inv.SetStatus(L.INV_TRADE_REQUESTED)
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

Bridge.observers.trade = function(botName, status, reason, bag, slot, itemId, count, tradeSlot)
  if lower(botName) ~= lower(Inv.bot or "") then return end
  local job = Inv.tradeRebuild
  if job and job.phase == "adding" and job.waiting then      -- part of "remove an item": stay quiet
    job.waiting = false
    ns.Cancel(job.timer)
    if status ~= "OK" then job.lost = (job.lost or 0) + 1 end
    ns.After(0.2, function() Inv.RebuildAddNext(job) end)
    return
  end
  if status == "OK" then
    local name = (ns.ItemInfo(itemId)) or ("item:" .. tostring(itemId))
    -- server slots start at 0
    Inv.SetStatus(string.format(tradeSlot == Inv.TRADE_SLOTS - 1 and L.INV_TRADE_ADDED_ENCHANT or L.INV_TRADE_ADDED, name), 10)
  else
    Inv.SetStatus(ns.ReasonText((reason and reason ~= "") and reason or "FAILED"), 12)
  end
  notify()
end


------------------------------------------------------------------------
-- End of a trade -> refresh; removing an item from the trade
------------------------------------------------------------------------
function Inv.OnTradeEvent(event)
  local info = Inv.TradeInfo()
  if info.open and info.partner then Inv.tradePartner = info.partner end

  if event == "TRADE_SHOW" then
    Inv.OnTradeOpened()
  elseif event == "TRADE_CLOSED" or event == "TRADE_REQUEST_CANCEL" then
    Inv.tradeWait = nil
    local partner = Inv.tradePartner
    Inv.tradePartner = nil
    if event == "TRADE_CLOSED" then
      if Inv.tradeRebuild and Inv.tradeRebuild.phase == "cancel" then
        Inv.RebuildAfterCancel()
      elseif Inv.bot and (partner == nil or lower(partner) == lower(Inv.bot)) then
        -- completed or cancelled: either way the bags / money may have changed
        Inv.SetStatus(L.INV_TRADE_ENDED, 5)
        Inv.RefreshSoon(1.0)
      end
    end
  end
end

local function playerOffersSomething()
  if GetPlayerTradeMoney and (GetPlayerTradeMoney() or 0) > 0 then return true end
  if GetTradePlayerItemLink then
    for i = 1, Inv.TRADE_SLOTS do if GetTradePlayerItemLink(i) then return true end end
  end
  return false
end

-- The bridge can only ADD items to the trade; the client cannot touch the bot's
-- side. So removing one = cancel the trade, reopen it, add the others again.
-- (the player's own offer is reset by the cancel: confirmed first when needed)
function Inv.RemoveFromTrade(tradeSlot, confirmed)
  if Inv.tradeRebuild then return end
  local info = Inv.TradeInfo()
  if not info.open then Inv.SetStatus(ns.ReasonText("NO_TRADE")) return end
  if not info.matches then Inv.SetStatus(ns.ReasonText("WRONG_TRADER")) return end
  local removed = info.items[tradeSlot]
  if not removed then return end
  if not Bridge.CanTrade() then Inv.SetStatus(L.INV_TRADE_UNAVAILABLE) return end

  if not confirmed and playerOffersSomething() and Inv.Confirm then
    Inv.Confirm({
      title = L.TRADE_REMOVE_TITLE, text = L.TRADE_REMOVE_WARN,
      itemId = removed.itemId, count = removed.count, yesText = L.TRADE_REMOVE_YES,
      onYes = function() Inv.RemoveFromTrade(tradeSlot, true) end,
    })
    return
  end

  local keep = {}
  for n = 1, Inv.TRADE_SLOTS do
    if n ~= tradeSlot and info.items[n] then
      keep[#keep + 1] = { itemId = info.items[n].itemId, count = info.items[n].count }
    end
  end
  local job = { phase = "cancel", bot = Inv.bot, keep = keep, removed = removed }
  Inv.tradeRebuild = job
  Inv.SetStatus(L.TRADE_REBUILDING, 20)
  ns.After(25, function()               -- never stay stuck
    if Inv.tradeRebuild == job then
      Inv.tradeRebuild = nil
      Inv.SetStatus(L.TRADE_REBUILD_FAILED, 15)
    end
  end)
  CancelTrade()
end

function Inv.RebuildAfterCancel()
  local job = Inv.tradeRebuild
  if not job then return end
  job.phase = "refresh"
  Bridge.RequestInventory(job.bot, function(raw, err)
    if Inv.tradeRebuild ~= job then return end
    if raw then
      if not Inv.snapshot or Inv.snapshot.raw ~= raw then Inv.ApplySnapshot(job.bot, raw) end
    elseif not Inv.snapshot then
      Inv.tradeRebuild = nil
      Inv.SetStatus(L.TRADE_REBUILD_FAILED, 15)
      return
    end
    -- where are the remaining stacks? (items stay in the bags during a trade)
    local used, plan = {}, {}
    for _, k in ipairs(job.keep) do
      local found
      for key, it in pairs(Inv.snapshot.byPos) do
        if not used[key] and it.itemId == k.itemId and it.count == k.count then
          found = it
          used[key] = true
          break
        end
      end
      if found then plan[#plan + 1] = found else job.lost = (job.lost or 0) + 1 end
    end
    job.plan = plan
    job.phase = "open"
    ns.After(0.5, function()
      if Inv.tradeRebuild ~= job then return end
      Inv.StartTrade(nil, function() Inv.RebuildAddNext(job) end)
    end)
  end)
end

function Inv.RebuildAddNext(job)
  if Inv.tradeRebuild ~= job then return end
  job.phase = "adding"
  local it = table.remove(job.plan, 1)
  if not it then
    Inv.tradeRebuild = nil
    local text = L.TRADE_REBUILD_DONE
    if job.lost and job.lost > 0 then text = text .. " " .. string.format(L.TRADE_REBUILD_LOST, job.lost) end
    Inv.SetStatus(text, 10)
    Inv.RefreshSoon(0.5)
    return
  end
  job.waiting = true
  if Bridge.Trade(job.bot, it) then
    -- the result observer moves on; this is only a net
    job.timer = ns.After(6, function()
      if Inv.tradeRebuild == job and job.waiting then
        job.waiting = false
        job.lost = (job.lost or 0) + 1
        Inv.RebuildAddNext(job)
      end
    end)
  else
    job.waiting = false
    job.lost = (job.lost or 0) + 1
    Inv.RebuildAddNext(job)
  end
end
