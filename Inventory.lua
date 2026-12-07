------------------------------------------------------------------------
-- MBCrafter - Inventory (data + operations)
--   * exact snapshot of the bot's bags (bag bar + every slot)
--   * move / merge / swap between slots (drag & drop)
--   * bank and guild bank listings, deposit and withdraw
-- The view lives in InventoryView.lua.
------------------------------------------------------------------------
local ns = MBCrafter
local L = ns.L
local Bridge = ns.Bridge
local Grid = ns.Grid
local lower = ns.lower

local Inv = {}
ns.Inventory = Inv

Inv.bot = nil
Inv.snapshot = nil        -- normalized snapshot (see normalize)
Inv.loading = false
Inv.error = nil
Inv.bankMode = nil        -- nil | "bank" | "gbank"
Inv.bank = nil            -- { mode, entries, loading, error, rights, near }
Inv.pendingMove = nil
Inv.locked = {}           -- "bag:slot" -> true until the next snapshot
Inv.status = ""
Inv.tradeMode = false     -- right pane shows the trade window instead of a bank
Inv.tradeWait = nil       -- a trade we asked for and are waiting for
Inv.tradePartner = nil    -- who the last open trade was with (to refresh when it ends)
Inv.tradeRebuild = nil    -- "remove an item from the trade" in progress
Inv.selected = nil        -- selected inventory item { bag, slot, itemId, count }
Inv.placement = nil       -- "withdraw into a chosen slot" in progress
Inv.bagSwapUnsupported = false

local function notify()
  if Inv.view and Inv.view:IsVisible() then Inv.view:Update() end
end

local function posKey(bag, slot) return tostring(bag) .. ":" .. tostring(slot) end
Inv.PosKey = posKey

function Inv.SetStatus(text, seconds)
  Inv.status = text or ""
  Inv.statusToken = (Inv.statusToken or 0) + 1
  local token = Inv.statusToken
  if Inv.status ~= "" then
    ns.After(seconds or 8, function()
      if token == Inv.statusToken then Inv.status = ""; notify() end
    end)
  end
  notify()
end

------------------------------------------------------------------------
-- Snapshot
------------------------------------------------------------------------
local function normalize(bot, raw)
  local snap = { bot = bot, raw = raw, containers = {} }

  snap.byPos = raw.itemsByPosition
  if not snap.byPos then
    snap.byPos = {}
    for _, item in ipairs(raw.items or {}) do snap.byPos[posKey(item.bag, item.slot)] = item end
  end

  local backpack, keyring, bags = nil, nil, {}
  for _, e in ipairs(raw.bags or {}) do
    local c = { kind = e.kind, bag = e.bag, slotStart = e.slotStart, slotCount = e.slotCount, itemId = e.itemId }
    c.key = tostring(e.kind) .. ":" .. tostring(e.bag)
    if e.kind == "BACKPACK" then backpack = c
    elseif e.kind == "KEYRING" then keyring = c
    else bags[#bags + 1] = c end
  end
  table.sort(bags, function(a, b) return a.bag < b.bag end)
  if backpack then snap.containers[#snap.containers + 1] = backpack end
  for _, c in ipairs(bags) do snap.containers[#snap.containers + 1] = c end
  if keyring then snap.containers[#snap.containers + 1] = keyring end
  for i, c in ipairs(snap.containers) do c.index = i end
  return snap
end

function Inv.ApplySnapshot(bot, raw)
  Inv.snapshot = normalize(bot, raw)
  Inv.locked = {}
  Inv.error = nil
  local sel = Inv.selected
  if sel then
    local it = Inv.snapshot.byPos[posKey(sel.bag, sel.slot)]
    if not it or it.itemId ~= sel.itemId then Inv.selected = nil else sel.count = it.count end
  end
  Inv.TryPlacement()
end

function Inv.ItemAt(bag, slot)
  return Inv.snapshot and Inv.snapshot.byPos[posKey(bag, slot)] or nil
end

function Inv.ContainerTitle(c)
  if c.kind == "BACKPACK" then return L.INV_BACKPACK end
  if c.kind == "KEYRING" then return L.INV_KEYRING end
  local name = (c.itemId and c.itemId > 0) and (ns.ItemInfo(c.itemId)) or nil
  return name or string.format(L.INV_BAG_N, (c.bag or 19) - 18)
end

-- true / false when the client knows the item, nil when it is not cached yet
function Inv.IsBagItem(itemId)
  local _, _, _, _, _, _, _, _, equipLoc = GetItemInfo(itemId)
  if equipLoc == nil then return nil end
  return equipLoc == "INVTYPE_BAG" or equipLoc == "INVTYPE_QUIVER"
end

function Inv.CountOf(itemId)
  local total = 0
  if Inv.snapshot then
    for _, it in pairs(Inv.snapshot.byPos) do
      if it.itemId == itemId then total = total + (it.count or 0) end
    end
  end
  return total
end

function Inv.ContainerUsed(c)
  local used = 0
  if Inv.snapshot then
    for s = 0, (c.slotCount or 0) - 1 do
      if Inv.snapshot.byPos[posKey(c.bag, c.slotStart + s)] then used = used + 1 end
    end
  end
  return used
end

-- Descriptor of an equipped bag as a movable "slot" (position (255, 19..22)).
function Inv.BagSlot(c)
  local has = c.kind == "BAG" and c.itemId and c.itemId > 0
  return {
    kind = "bag", bag = 255, slot = c.bag, container = c,
    itemId = has and c.itemId or nil, count = has and 1 or nil,
    draggable = has and Inv.CanDragInventory() or false,
  }
end

function Inv.IsHidden(c) return ns.db.inv.hidden[c.key] == true end
function Inv.ToggleContainer(c)
  ns.db.inv.hidden[c.key] = not Inv.IsHidden(c)
end

function Inv.CanDragInventory()
  return Bridge.CanMove() and not Inv.pendingMove
end

-- Slots to draw: one combined block (Bagnon style) or one block per bag.
function Inv.BuildBlocks()
  local snap = Inv.snapshot
  if not snap then return {} end
  local canDrag = Inv.CanDragInventory()
  local mode = Inv.RightMode()
  local tip = (mode == "bank" or mode == "gbank") and L.TIP_DEPOSIT or (mode == "trade" and L.TIP_TRADE or L.TIP_INV)

  local function slotsOf(c)
    local slots = {}
    for i = 0, c.slotCount - 1 do
      local slot = c.slotStart + i
      local item = snap.byPos[posKey(c.bag, slot)]
      slots[#slots + 1] = {
        kind = "inv", bot = snap.bot, bag = c.bag, slot = slot, container = c,
        itemId = item and item.itemId or nil, count = item and item.count or nil,
        draggable = item ~= nil and canDrag, locked = Inv.locked[posKey(c.bag, slot)] == true,
        tooltipExtra = item and tip or nil,
        selected = item ~= nil and Inv.selected ~= nil and Inv.selected.bag == c.bag and Inv.selected.slot == slot,
      }
    end
    return slots
  end

  local blocks = {}
  if not ns.db.inv.separate then
    local all = {}
    for _, c in ipairs(snap.containers) do
      if not Inv.IsHidden(c) and c.slotCount > 0 then
        for _, d in ipairs(slotsOf(c)) do all[#all + 1] = d end
      end
    end
    blocks[1] = { slots = all }
  else
    for _, c in ipairs(snap.containers) do
      if not Inv.IsHidden(c) and c.slotCount > 0 then
        blocks[#blocks + 1] = { container = c, title = Inv.ContainerTitle(c), slots = slotsOf(c) }
      end
    end
  end
  return blocks
end

-- used / total over the containers that are shown
function Inv.Counts()
  local snap = Inv.snapshot
  if not snap then return 0, 0 end
  local used, total = 0, 0
  for _, c in ipairs(snap.containers) do
    if not Inv.IsHidden(c) then
      total = total + c.slotCount
      for i = 0, c.slotCount - 1 do
        if snap.byPos[posKey(c.bag, c.slotStart + i)] then used = used + 1 end
      end
    end
  end
  return used, total
end

------------------------------------------------------------------------
-- Loading
------------------------------------------------------------------------
function Inv.Refresh()
  local bot = Inv.bot
  if not bot then return end
  Inv.loading = true
  Inv.error = nil
  notify()
  Bridge.RequestStats(bot)        -- money + bag occupancy (answer is observed)
  Bridge.RequestInventory(bot, function(raw, err)
    if lower(Inv.bot or "") ~= lower(bot) then return end
    Inv.loading = false
    if raw then
      if not Inv.snapshot or Inv.snapshot.raw ~= raw then Inv.ApplySnapshot(bot, raw) end
    else
      Inv.error = err or "TIMEOUT"
    end
    notify()
  end)
  if Inv.bankMode then Inv.LoadBank(Inv.bankMode, false) end
end

function Inv.RefreshSoon(delay)
  Inv.refreshToken = (Inv.refreshToken or 0) + 1
  local token = Inv.refreshToken
  ns.After(delay or 0.3, function()
    if token == Inv.refreshToken then Inv.Refresh() end
  end)
end

function Inv.Open(bot)
  if not bot then return end
  local changed = lower(Inv.bot or "") ~= lower(bot)
  Inv.bot = bot
  if changed then
    Inv.snapshot, Inv.error = nil, nil
    Inv.bankMode, Inv.bank = nil, nil
    Inv.tradeMode, Inv.placement, Inv.bagSwapUnsupported, Inv.tradeWait = false, nil, false, nil
    Inv.pendingMove, Inv.locked = nil, {}
    Inv.status = ""
  end
  Inv.Refresh()
end

-- Any exact snapshot of our bot (also those MultiBot asked for) refreshes us.
Bridge.observers.snapshot = function(botName, raw)
  if lower(botName) ~= lower(Inv.bot or "") then return end
  if not Inv.snapshot or Inv.snapshot.raw ~= raw then
    Inv.ApplySnapshot(botName, raw)
    Inv.loading = false
    notify()
  end
end

------------------------------------------------------------------------
-- Banks
------------------------------------------------------------------------
-- "|cff...|Hitem:2589:...|h[Linen Cloth]|h|rx12" -> { itemId, count }
function Inv.ParseBankLine(line)
  line = tostring(line or "")
  local itemId = tonumber(string.match(line, "item:(%d+)") or "0") or 0
  if itemId <= 0 then return nil end
  local count = tonumber(string.match(line, "|rx(%d+)") or string.match(line, "x(%d+)%s*$") or "1") or 1
  if count < 1 then count = 1 end
  return { itemId = itemId, count = count }
end

function Inv.CloseBank()
  Inv.bankMode, Inv.bank = nil, nil
  notify()
end

function Inv.LoadBank(mode, probe)
  local bot = Inv.bot
  if not bot then return end
  local prev = (Inv.bank and Inv.bank.mode == mode) and Inv.bank or nil
  local bank = {
    mode = mode, loading = true, error = nil,
    entries = prev and prev.entries or {}, rights = prev and prev.rights or nil,
    near = prev and prev.near,
  }
  Inv.bank, Inv.bankMode = bank, mode
  Inv.tradeMode = false
  notify()

  local request = (mode == "gbank") and Bridge.RequestGuildBank or Bridge.RequestBank
  request(bot, function(data, err)
    if Inv.bank ~= bank then return end
    bank.loading = false
    if not data then
      bank.error = err or "TIMEOUT"
      bank.entries = {}
    else
      local reason = data.error
      bank.error = (reason and reason ~= "") and reason or nil
      local entries = {}
      for _, line in ipairs(data.lines or {}) do
        local e = Inv.ParseBankLine(line)
        if e then entries[#entries + 1] = e end
      end
      table.sort(entries, function(a, b) return a.itemId < b.itemId end)
      bank.entries = bank.error and {} or entries
      bank.rights = data.rights
    end
    notify()
  end)

  if mode == "gbank" and probe ~= false then
    Bridge.ProbeGuildBank(bot, function(reason)
      if Inv.bank ~= bank then return end
      if reason == "GUILD_BANK_NOT_FOUND" then
        bank.near = false
      elseif reason == "ITEM_NOT_FOUND" or reason == "NO_GUILD_BANK_RIGHTS" or reason == "OK" then
        bank.near = true
      else
        bank.near = nil          -- unknown (timeout, rate limit...): do not block anything
      end
      notify()
    end)
  end
end

-- Can items be taken out of the open bank?
function Inv.BankReadyForWithdraw()
  local b = Inv.bank
  if not b or b.loading or b.error then return false end
  if b.mode == "gbank" then
    if b.near == false then return false end
    if b.rights and b.rights.canWithdraw == false then return false end
  end
  return true
end

function Inv.BankReadyForDeposit()
  local b = Inv.bank
  if not b or b.loading or b.error then return false end
  if b.mode == "gbank" and b.near == false then return false end
  return true
end

------------------------------------------------------------------------
-- Operations
------------------------------------------------------------------------
function Inv.RightMode()
  if Inv.tradeMode then return "trade" end
  return Inv.bankMode
end

-- exact (itemId, count) currently at a slot descriptor
local function stateOf(d)
  if d.kind == "bag" then
    local id = (d.container and d.container.itemId) or 0
    return id, (id > 0) and 1 or 0
  end
  local it = Inv.ItemAt(d.bag, d.slot)
  return it and it.itemId or 0, it and it.count or 0
end

local function involvesBag(a, b) return a.kind == "bag" or b.kind == "bag" end

function Inv.MoveItem(src, dst)
  if Inv.pendingMove or not Inv.snapshot then return end
  if not Bridge.CanMove() then Inv.SetStatus(L.INV_READ_ONLY) return end
  if src.bag == dst.bag and src.slot == dst.slot then return end
  local bagOp = involvesBag(src, dst)

  -- validate against what we last saw (the server re-validates too)
  local srcId, srcCount = stateOf(src)
  if srcId == 0 or srcId ~= src.itemId or srcCount ~= (src.count or srcCount) then
    Inv.SetStatus(ns.ReasonText("SOURCE_STALE"))
    Inv.Refresh()
    return
  end
  local dstId, dstCount = stateOf(dst)

  if bagOp then
    -- friendly checks first (the server enforces the real rules)
    if src.kind == "inv" and Inv.IsBagItem(srcId) == false then Inv.SetStatus(L.INV_NOT_A_BAG) return end
    if dst.kind == "inv" and dstId > 0 and Inv.IsBagItem(dstId) == false then Inv.SetStatus(L.INV_NOT_A_BAG) return end
    if src.kind == "bag" and dstId == 0 and Inv.ContainerUsed(src.container) > 0 then
      Inv.SetStatus(L.INV_BAG_NOT_EMPTY)
      return
    end
  end

  local srcExact = { bag = src.bag, slot = src.slot, itemId = srcId, count = srcCount }
  local dstExact = { bag = dst.bag, slot = dst.slot, itemId = dstId, count = dstCount }

  local pending = { src = srcExact, dst = dstExact }
  Inv.pendingMove = pending
  if src.kind ~= "bag" then Inv.locked[posKey(src.bag, src.slot)] = true end
  Inv.SetStatus(L.INV_MOVING, 15)

  local bot = Inv.bot
  Bridge.Move(bot, srcExact, dstExact, function(status, reason)
    if Inv.pendingMove == pending then Inv.pendingMove = nil end
    if lower(Inv.bot or "") ~= lower(bot) then return end
    if status == "OK" then
      Inv.SetStatus(bagOp and L.INV_BAG_SWAPPED or L.INV_MOVED, 3)
      Inv.RefreshSoon(0.3)
    else
      local text
      if bagOp and reason == "BAD_POSITION" then
        Inv.bagSwapUnsupported = true
        text = L.INV_BAGSWAP_UNSUPPORTED
      elseif bagOp and (reason == "POSTCONDITION_FAILED" or reason == "FAILED") then
        text = L.INV_BAGSWAP_REFUSED
      else
        text = ns.ReasonText(reason)
      end
      Inv.SetStatus(text, 12)
      Inv.RefreshSoon(0.1)
    end
  end)
end

------------------------------------------------------------------------
-- Deposit
------------------------------------------------------------------------
local function depositReady(mode)
  if not Inv.bank or Inv.bank.mode ~= mode then return false end
  if not Inv.BankReadyForDeposit() then
    local b = Inv.bank
    if b.error then Inv.SetStatus(ns.ReasonText(b.error))
    elseif b.near == false then Inv.SetStatus(ns.ReasonText("GUILD_BANK_NOT_FOUND")) end
    return false
  end
  return true
end

local function depositAction(mode) return (mode == "gbank") and "GBANK_DEPOSIT" or "BANK_DEPOSIT" end

-- one exact stack
function Inv.Deposit(src, panel)
  if not depositReady(panel) then return end
  local cur = Inv.ItemAt(src.bag, src.slot)
  if not cur or cur.itemId ~= src.itemId or cur.count ~= src.count then
    Inv.SetStatus(ns.ReasonText("SOURCE_STALE"))
    Inv.Refresh()
    return
  end
  if Bridge.Deposit(Inv.bot, depositAction(panel), { bag = cur.bag, slot = cur.slot, itemId = cur.itemId, count = cur.count }) then
    Inv.locked[posKey(src.bag, src.slot)] = true
    Inv.SetStatus(L.INV_DEPOSIT_REQUESTED)
    Inv.RefreshSoon(2)          -- the result observer refreshes earlier
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

-- by item id: whole stacks until `count` items are in (0 = every stack)
function Inv.DepositItem(itemId, count, panel)
  if not depositReady(panel) then return end
  if Bridge.DepositItem(Inv.bot, depositAction(panel), itemId, count or 0) then
    Inv.SetStatus(L.INV_DEPOSIT_REQUESTED)
    Inv.RefreshSoon(2)
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

------------------------------------------------------------------------
-- Withdraw
------------------------------------------------------------------------
-- returns true when the request was sent
function Inv.DoWithdraw(entry, mode, count)
  if not Inv.BankReadyForWithdraw() then
    local b = Inv.bank
    if b and b.error then Inv.SetStatus(ns.ReasonText(b.error))
    elseif b and b.mode == "gbank" and b.near == false then Inv.SetStatus(ns.ReasonText("GUILD_BANK_NOT_FOUND"))
    elseif b and b.rights and b.rights.canWithdraw == false then Inv.SetStatus(L.GBANK_NO_WITHDRAW) end
    return false
  end
  local action = (mode == "gbank") and "GBANK_WITHDRAW" or "BANK_WITHDRAW"
  if Bridge.Withdraw(Inv.bot, action, entry.itemId, count or 0) then
    Inv.SetStatus(L.INV_WITHDRAW_REQUESTED)
    Inv.RefreshSoon(2)
    return true
  end
  Inv.SetStatus(L.INV_REQUEST_FAILED)
  return false
end

-- Withdraw into a CHOSEN slot. The server stores a withdrawn stack wherever it
-- wants, so this is withdraw + move: remember what the bags looked like, wait
-- for the result and the next snapshot, find the stack that appeared, then move
-- it to the slot that was chosen.
function Inv.WithdrawToSlot(entry, mode, target, count)
  if not Inv.snapshot then return end
  local before = {}
  for k, it in pairs(Inv.snapshot.byPos) do
    if it.itemId == entry.itemId then before[k] = it.count end
  end
  Inv.placement = {
    bot = Inv.bot, itemId = entry.itemId, resultSeen = false,
    target = { kind = "inv", bag = target.bag, slot = target.slot },
    before = before, startedAt = GetTime(),
  }
  if not Inv.DoWithdraw(entry, mode, count or 1) then
    Inv.placement = nil
    return
  end
  -- never leave a placement hanging if no result ever comes back
  local placement = Inv.placement
  ns.After(15, function() if Inv.placement == placement then Inv.placement = nil end end)
end

function Inv.TryPlacement()
  local p = Inv.placement
  if not p or not p.resultSeen or not Inv.snapshot then return end
  if lower(p.bot) ~= lower(Inv.bot or "") then Inv.placement = nil return end
  Inv.placement = nil

  local landings, merged = {}, false
  for k, it in pairs(Inv.snapshot.byPos) do
    if it.itemId == p.itemId then
      local old = p.before[k]
      if not old then landings[#landings + 1] = it
      elseif (it.count or 0) > old then merged = true end
    end
  end
  table.sort(landings, function(a, b)
    local ba, bb = (a.bag == 255) and 0 or a.bag, (b.bag == 255) and 0 or b.bag
    if ba ~= bb then return ba < bb end
    return a.slot < b.slot
  end)

  if #landings == 0 then
    if merged then Inv.SetStatus(L.INV_PLACE_MERGED, 10) end
    return
  end
  local it = landings[1]
  if it.bag == p.target.bag and it.slot == p.target.slot then return end   -- already where we wanted
  Inv.MoveItem(
    { kind = "inv", bag = it.bag, slot = it.slot, itemId = it.itemId, count = it.count },
    p.target)
end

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

-- { open, partner, matches, items = { [1..6] = {itemId, count} } }
function Inv.TradeInfo()
  local info = { open = false, matches = false, items = {} }
  if not (TradeFrame and TradeFrame:IsShown()) then return info end
  info.open = true
  local fs = TradeFrameRecipientNameText
  info.partner = (fs and fs:GetText()) or UnitName("NPC")
  info.matches = (info.partner ~= nil and Inv.bot ~= nil and lower(info.partner) == lower(Inv.bot))
  for i = 1, 6 do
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
  if Bridge.Trade(Inv.bot, { bag = cur.bag, slot = cur.slot, itemId = cur.itemId, count = cur.count }) then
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
    Inv.SetStatus(string.format(L.INV_TRADE_ADDED, name))
  else
    Inv.SetStatus(ns.ReasonText((reason and reason ~= "") and reason or "FAILED"), 12)
  end
  notify()
end

------------------------------------------------------------------------
-- Item actions: select, use, destroy, bulk sell, open containers
-- (the very requests MultiBot's own inventory buttons send; no chat message)
------------------------------------------------------------------------
function Inv.Select(d)
  if not d or not d.itemId then return end
  if Inv.selected and Inv.selected.bag == d.bag and Inv.selected.slot == d.slot then
    Inv.selected = nil
  else
    Inv.selected = { bag = d.bag, slot = d.slot, itemId = d.itemId, count = d.count }
  end
  notify()
end

-- the exact, currently valid stack for a descriptor (nil + status when stale)
local function freshStack(d)
  local cur = Inv.ItemAt(d.bag, d.slot)
  if not cur or cur.itemId ~= d.itemId then
    Inv.SetStatus(ns.ReasonText("SOURCE_STALE"))
    Inv.Refresh()
    return nil
  end
  return { bag = cur.bag, slot = cur.slot, itemId = cur.itemId, count = cur.count }
end

function Inv.UseItem(d)
  d = d or Inv.selected
  if not d or not d.itemId then Inv.SetStatus(L.INV_SELECT_FIRST) return end
  if not Bridge.CanUse() then Inv.SetStatus(L.INV_USE_UNAVAILABLE) return end
  local stack = freshStack(d)
  if not stack then return end
  if Bridge.Use(Inv.bot, stack) then
    Inv.SetStatus(L.INV_USE_REQUESTED)
    Inv.RefreshSoon(2)               -- the result observer refreshes earlier
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

-- destroying is permanent: always asks first (Inv.Confirm is installed by the view)
function Inv.RequestDestroy(d)
  d = d or Inv.selected
  if not d or not d.itemId then Inv.SetStatus(L.INV_SELECT_FIRST) return end
  if not Bridge.CanDestroy() then Inv.SetStatus(L.INV_DESTROY_UNAVAILABLE) return end
  if not Inv.Confirm then return end
  local stack = freshStack(d)
  if not stack then return end
  local bot = Inv.bot
  Inv.Confirm({
    title = L.CONFIRM_DESTROY_TITLE, text = L.CONFIRM_DESTROY_TEXT,
    itemId = stack.itemId, count = stack.count, yesText = L.CONFIRM_DESTROY_YES,
    onYes = function()
      if lower(Inv.bot or "") ~= lower(bot) then return end
      local again = freshStack(stack)            -- re-check: it may have moved while the popup was open
      if not again then return end
      if Bridge.Destroy(bot, again) then
        Inv.SetStatus(L.INV_DESTROY_REQUESTED)
        Inv.RefreshSoon(2)
      else
        Inv.SetStatus(L.INV_REQUEST_FAILED)
      end
    end,
  })
end

function Inv.SellAll()
  if not Bridge.CanBulkSell() then Inv.SetStatus(L.INV_SELL_UNAVAILABLE) return end
  if Bridge.BulkAction(Inv.bot, "SELL_VENDOR") then
    Inv.SetStatus(L.INV_SELL_REQUESTED)
    Inv.RefreshSoon(2)
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

function Inv.OpenItems()
  if not Bridge.CanOpenItems() then Inv.SetStatus(L.INV_OPEN_UNAVAILABLE) return end
  if Bridge.BulkAction(Inv.bot, "OPEN_ITEMS") then
    Inv.SetStatus(L.INV_OPEN_REQUESTED)
    Inv.RefreshSoon(2)
  else
    Inv.SetStatus(L.INV_REQUEST_FAILED)
  end
end

-- results of use / destroy / sell / equip / unequip, whoever started them
Bridge.observers.itemResult = function(kind, botName, status, reason, bag, slot, itemId)
  if lower(botName) ~= lower(Inv.bot or "") then return end
  local name = itemId and (ns.ItemInfo(itemId)) or "?"
  local text
  if status == "OK" then
    if kind == "Use" then text = string.format(L.INV_USED, name)
    elseif kind == "Destroy" then text = string.format(L.INV_DESTROYED, name)
    elseif kind == "Sell" then text = string.format(L.INV_SOLD_ONE, name) end
  else
    text = name .. ": " .. ns.ReasonText((reason and reason ~= "") and reason or "FAILED")
  end
  if text then Inv.SetStatus(text) end
  Inv.RefreshSoon(0.3)           -- ANY interaction with an item refreshes the bags
end

-- money / bag occupancy of the bot
function Inv.Stats() return Bridge.GetStats(Inv.bot) end
Bridge.observers.stats = function(stats)
  if lower(stats.name) == lower(Inv.bot or "") then notify() end
  if ns.OnStatsChanged then ns.OnStatsChanged(stats) end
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
    for i = 1, 6 do if GetTradePlayerItemLink(i) then return true end end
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
  for n = 1, 6 do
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
  if Bridge.Trade(job.bot, { bag = it.bag, slot = it.slot, itemId = it.itemId, count = it.count }) then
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

------------------------------------------------------------------------
-- Amount prompts (WoW's "split stack" gesture: Shift + click)
-- Inv.Prompt is installed by the view: Inv.Prompt{ title, itemId, max, callback }
------------------------------------------------------------------------
function Inv.PromptDeposit(src, panel)
  if not Inv.Prompt or not depositReady(panel) then return end
  local total = Inv.CountOf(src.itemId)
  Inv.Prompt({
    title = L.DEPOSIT_PROMPT, itemId = src.itemId, max = math.max(total, src.count or 1),
    callback = function(n) Inv.DepositItem(src.itemId, n, panel) end,
  })
end

function Inv.PromptWithdraw(entry, mode, slotTarget)
  if not Inv.Prompt then return end
  Inv.Prompt({
    title = L.WITHDRAW_PROMPT, itemId = entry.itemId, max = entry.count or 1,
    callback = function(n)
      if slotTarget then Inv.WithdrawToSlot(entry, mode, slotTarget, n)
      else Inv.DoWithdraw(entry, mode, n) end
    end,
  })
end

------------------------------------------------------------------------
-- Drag & drop and classic shortcuts
------------------------------------------------------------------------
function Inv.HandleDrop(src, target)
  local shift = IsShiftKeyDown() and true or false
  local dst = target.button and target.button.data

  if src.kind == "inv" or src.kind == "bag" then
    if target.panel == "inv" then
      if dst and dst.kind == "inv" then Inv.MoveItem(src, dst) end
    elseif target.panel == "bagbar" then
      if dst and dst.kind == "bag" then Inv.MoveItem(src, dst) end
    elseif src.kind == "inv" and (target.panel == "bank" or target.panel == "gbank") then
      if shift and (src.count or 1) > 1 then Inv.PromptDeposit(src, target.panel)
      else Inv.Deposit(src, target.panel) end
    elseif src.kind == "inv" and target.panel == "trade" then
      Inv.AddToTrade(src)
    end

  elseif src.kind == "trade" then
    if target.panel == "inv" then Inv.RemoveFromTrade(src.tradeSlot) end

  elseif src.kind == "bank" or src.kind == "gbank" then
    if target.panel == "inv" then
      local slotTarget = (dst and dst.kind == "inv") and dst or nil
      if shift and (src.count or 1) > 1 then
        Inv.PromptWithdraw(src, src.kind, slotTarget)
      elseif slotTarget then
        Inv.WithdrawToSlot(src, src.kind, slotTarget, 1)     -- one stack, into THAT slot
      else
        Inv.DoWithdraw(src, src.kind, 0)                     -- pane background: every stack
      end
    end
  end
end
Grid.onDrop = Inv.HandleDrop

--[[ Shortcuts
  Shift + left click ........ link in the chat box if one is open, otherwise an amount prompt
  Right click (inventory) ... deposit the stack / add it to the open trade
  Shift + right click (inv) . deposit every stack of that item
  Right click (bank entry) .. withdraw ONE stack
  Shift + right click (bank)  withdraw every stack
  Drag onto a slot .......... withdraw one stack straight into that slot
]]
function Inv.HandleClick(d, button)
  if not d or not d.itemId then return end
  local shift = IsShiftKeyDown() and true or false

  if shift and button == "LeftButton" then
    local edit = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
    if edit and ChatEdit_InsertLink then
      local link = select(2, GetItemInfo(d.itemId))
      if link then ChatEdit_InsertLink(link) return end
    end
  end

  local mode = Inv.RightMode()
  if d.kind == "inv" then
    if button == "RightButton" then
      if mode == "trade" then Inv.AddToTrade(d)
      elseif mode == "bank" or mode == "gbank" then
        if shift then Inv.DepositItem(d.itemId, 0, mode) else Inv.Deposit(d, mode) end
      else
        Inv.UseItem(d)                       -- classic: right-click uses the item
      end
    elseif button == "LeftButton" then
      if shift then
        if (d.count or 1) > 1 and (mode == "bank" or mode == "gbank") then Inv.PromptDeposit(d, mode) end
      else
        Inv.Select(d)                        -- left-click selects (toolbar: use / destroy)
      end
    end

  elseif d.kind == "trade" then
    if button == "RightButton" then Inv.RemoveFromTrade(d.tradeSlot) end

  elseif d.kind == "bank" or d.kind == "gbank" then
    if button == "RightButton" then
      Inv.DoWithdraw(d, d.kind, shift and 0 or 1)
    elseif button == "LeftButton" and shift and (d.count or 1) > 1 then
      Inv.PromptWithdraw(d, d.kind, nil)
    end
  end
end
Grid.onClick = Inv.HandleClick

-- Results of deposit / withdraw actions (ours or MultiBot's) for our bot.
Bridge.observers.action = function(botName, action, itemId, result, reason, moved, command)
  if lower(botName) ~= lower(Inv.bot or "") then return end
  local deposit = (action == "BANK_DEPOSIT" or action == "GBANK_DEPOSIT")
  local withdraw = (action == "BANK_WITHDRAW" or action == "GBANK_WITHDRAW")
  local sell = (action == "SELL_VENDOR" or action == "SELL_GREY")
  local open = (action == "OPEN_ITEMS")

  if sell or open then
    moved = tonumber(moved) or 0
    local text
    if sell then
      if result == "OK" then
        text = (moved > 0) and string.format(L.INV_SOLD, moved) or L.INV_SOLD_NONE
      end
    elseif result == "OK" then
      text = L.INV_OPENED
    end
    if not text then text = ns.ReasonText((reason and reason ~= "") and reason or "FAILED") end
    Inv.SetStatus(text)
    Inv.RefreshSoon(0.3)
    return
  end
  if not (deposit or withdraw) then return end

  moved = tonumber(moved) or 0
  local p = Inv.placement
  if withdraw and p and p.itemId == itemId then
    if moved > 0 then p.resultSeen = true else Inv.placement = nil end
  end

  local name = (ns.ItemInfo(itemId)) or ("item:" .. tostring(itemId))
  local text
  if moved > 0 then
    text = string.format(deposit and L.INV_DEPOSIT_DONE or L.INV_WITHDRAW_DONE, moved, name)
    if reason and reason ~= "" then text = text .. " (" .. ns.ReasonText(reason) .. ")" end
  else
    text = name .. ": " .. ns.ReasonText((reason and reason ~= "") and reason or "FAILED")
  end
  Inv.SetStatus(text)
  Inv.RefreshSoon(0.3)
end
