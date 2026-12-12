------------------------------------------------------------------------
-- MB_Companion - Inventory (data + operations)
--   * exact snapshot of the bot's bags (bag bar + every slot)
--   * move / merge / swap between slots (drag & drop)
-- Banks live in InventoryBank, the trade window in InventoryTrade, item actions and
-- click / drop handling in InventoryActions. The view lives in InventoryView.lua.
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local lower = ns.lower

local Inv = {}
ns.Inventory = Inv
Inv.internal = {}   -- locals shared between the files of this module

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


-- money / bag occupancy of the bot
function Inv.Stats() return Bridge.GetStats(Inv.bot) end
Bridge.observers.stats = function(stats)
  if lower(stats.name) == lower(Inv.bot or "") then notify() end
  if ns.OnStatsChanged then ns.OnStatsChanged(stats) end
end

-- shared with the other files of this module
Inv.internal.notify = notify
Inv.internal.posKey = posKey
