------------------------------------------------------------------------
-- MB_Companion - Inventory: item actions (use, destroy, bulk sell, open), click and drag & drop handling
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Grid = ns.Grid
local Inv = ns.Inventory
local lower = ns.lower
local notify = Inv.internal.notify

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
    elseif src.kind == "inv" and target.panel == "equip" then
      ns.Equipment.EquipFromInventory(src, target.slotId)       -- on a slot, or anywhere on the window
    end

  elseif src.kind == "equip" then
    if target.panel == "inv" then ns.Equipment.Unequip(src.slotId) end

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
      elseif ns.Equipment and ns.Equipment.WantsEquip(d.itemId) then
        ns.Equipment.EquipFromInventory(d)   -- classic: right-click on gear / ammo equips it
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

  elseif d.kind == "equip" then
    if button == "RightButton" then ns.Equipment.Unequip(d.slotId) end

  elseif d.kind == "bank" or d.kind == "gbank" then
    if button == "RightButton" then
      Inv.DoWithdraw(d, d.kind, shift and 0 or 1)
    elseif button == "LeftButton" and shift and (d.count or 1) > 1 then
      Inv.PromptWithdraw(d, d.kind, nil)
    end
  end
end
Grid.onClick = Inv.HandleClick
