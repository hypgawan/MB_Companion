------------------------------------------------------------------------
-- MB_Companion - Inventory: bank and guild bank listings, deposit, withdraw (also into a chosen slot)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Inv = ns.Inventory
local lower = ns.lower
local notify = Inv.internal.notify
local posKey = Inv.internal.posKey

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
      if reason == "ITEM_NOT_FOUND" then
        text = L.INV_SOLD_NONE
      elseif moved > 0 then
        text = string.format(L.INV_SOLD, moved)
        if result ~= "OK" then text = text .. " " .. ns.ReasonText(reason) end    -- interrupted halfway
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
    if reason and reason ~= "" and reason ~= "OK" then text = text .. " (" .. ns.ReasonText(reason) .. ")" end
  else
    text = name .. ": " .. ns.ReasonText((reason and reason ~= "") and reason or "FAILED")
  end
  Inv.SetStatus(text)
  Inv.RefreshSoon(0.3)
end
