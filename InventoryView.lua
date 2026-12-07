------------------------------------------------------------------------
-- MBCrafter - Inventory tab
--   left : the bot's bags (one combined grid, or one block per bag)
--   right: bank / guild bank of the bot (items grouped per type by the server)
-- Drag & drop: inventory -> inventory moves, inventory -> bank deposits,
-- bank -> inventory withdraws (Shift: choose the amount).
------------------------------------------------------------------------
local ns = MBCrafter
local L = ns.L
local Bridge = ns.Bridge
local Grid = ns.Grid
local Inv = ns.Inventory
local lower = ns.lower

local V = {}
ns.InventoryView = V

local COLS = 8
local PITCH = Grid.PITCH
local GRID_X = 6                    -- left margin of the grid inside its scroll child
local BANK_MIN_SLOTS = 40

local function backdrop(frame, a)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  frame:SetBackdropColor(0.03, 0.03, 0.05, a or 0.7)
  frame:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
end

local function makeScroll(name, pane, top, bottom)
  local scroll = CreateFrame("ScrollFrame", name, pane, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", pane, "TOPLEFT", 4, top)
  scroll:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -28, bottom)
  local child = CreateFrame("Frame", nil, scroll)
  ns.Size(child, 326, 1)
  scroll:SetScrollChild(child)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta)
    local bar = _G[name .. "ScrollBar"]
    if bar then bar:SetValue(bar:GetValue() - delta * PITCH * 2) end
  end)
  return scroll, child
end

------------------------------------------------------------------------
-- "How many?" popup for Shift-withdraws
------------------------------------------------------------------------
local prompt
local function ensurePrompt()
  if prompt then return prompt end
  prompt = CreateFrame("Frame", "MBCrafterAmountPrompt", UIParent)
  ns.Size(prompt, 290, 140)
  prompt:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  prompt:SetFrameStrata("FULLSCREEN_DIALOG")
  prompt:EnableMouse(true)
  backdrop(prompt, 0.97)
  prompt:Hide()
  tinsert(UISpecialFrames, "MBCrafterAmountPrompt")

  prompt.title = prompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  prompt.title:SetPoint("TOP", prompt, "TOP", 0, -14)
  prompt.title:SetText(L.WITHDRAW_PROMPT)
  prompt.item = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  prompt.item:SetPoint("TOP", prompt.title, "BOTTOM", 0, -6)

  prompt.edit = CreateFrame("EditBox", "MBCrafterAmountBox", prompt, "InputBoxTemplate")
  ns.Size(prompt.edit, 70, 20)
  prompt.edit:SetPoint("TOP", prompt.item, "BOTTOM", 0, -10)
  prompt.edit:SetAutoFocus(false)
  prompt.edit:SetNumeric(true)
  prompt.edit:SetMaxLetters(6)
  prompt.edit:SetJustifyH("CENTER")

  prompt.note = prompt:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  prompt.note:SetPoint("TOP", prompt.edit, "BOTTOM", 0, -4)
  prompt.note:SetText(L.WITHDRAW_ROUNDING)

  local function accept()
    local n = tonumber(prompt.edit:GetText()) or 0
    local max = prompt.maxCount or n
    if n > max then n = max end
    local cb = prompt.callback
    prompt:Hide()
    if cb and n > 0 then cb(n) end
  end
  prompt.ok = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
  ns.Size(prompt.ok, 90, 22)
  prompt.ok:SetPoint("BOTTOMLEFT", prompt, "BOTTOMLEFT", 40, 14)
  prompt.ok:SetText(OKAY or "OK")
  prompt.ok:SetScript("OnClick", accept)
  prompt.cancel = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
  ns.Size(prompt.cancel, 90, 22)
  prompt.cancel:SetPoint("BOTTOMRIGHT", prompt, "BOTTOMRIGHT", -40, 14)
  prompt.cancel:SetText(CANCEL or "Cancel")
  prompt.cancel:SetScript("OnClick", function() prompt:Hide() end)
  prompt.edit:SetScript("OnEnterPressed", accept)
  prompt.edit:SetScript("OnEscapePressed", function() prompt:Hide() end)
  prompt.accept = accept
  return prompt
end

-- spec = { title =, itemId =, max =, callback = function(n) }
function V.ShowPrompt(spec)
  local p = ensurePrompt()
  local name = (ns.ItemInfo(spec.itemId)) or ("item:" .. spec.itemId)
  p.title:SetText(spec.title or L.WITHDRAW_PROMPT)
  p.item:SetText(string.format("%s |cff999999x%d|r", name, spec.max or 1))
  p.maxCount = spec.max or 1
  p.callback = spec.callback
  p.edit:SetText(tostring(spec.max or 1))
  p:Show()
  p.edit:SetFocus()
  p.edit:HighlightText()
end
Inv.Prompt = V.ShowPrompt

------------------------------------------------------------------------
-- Confirmation popup (destroy an item, restart a trade)
-- spec = { title, text, itemId, count, yesText, onYes }
------------------------------------------------------------------------
local confirm
local function ensureConfirm()
  if confirm then return confirm end
  confirm = CreateFrame("Frame", "MBCrafterConfirm", UIParent)
  ns.Size(confirm, 340, 170)
  confirm:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  confirm:SetFrameStrata("FULLSCREEN_DIALOG")
  confirm:EnableMouse(true)
  backdrop(confirm, 0.97)
  confirm:Hide()
  tinsert(UISpecialFrames, "MBCrafterConfirm")

  confirm.title = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  confirm.title:SetPoint("TOP", confirm, "TOP", 0, -14)
  confirm.icon = confirm:CreateTexture(nil, "ARTWORK")
  ns.Size(confirm.icon, 32, 32)
  confirm.icon:SetPoint("TOPLEFT", confirm, "TOPLEFT", 20, -44)
  confirm.item = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  confirm.item:SetPoint("LEFT", confirm.icon, "RIGHT", 10, 0)
  confirm.item:SetPoint("RIGHT", confirm, "RIGHT", -16, 0)
  confirm.item:SetJustifyH("LEFT")
  confirm.text = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  confirm.text:SetPoint("TOPLEFT", confirm, "TOPLEFT", 20, -86)
  confirm.text:SetPoint("RIGHT", confirm, "RIGHT", -20, 0)
  confirm.text:SetJustifyH("LEFT")
  confirm.text:SetJustifyV("TOP")
  confirm.text:SetHeight(36)

  confirm.yes = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
  ns.Size(confirm.yes, 120, 22)
  confirm.yes:SetPoint("BOTTOMLEFT", confirm, "BOTTOMLEFT", 36, 14)
  confirm.yes:SetScript("OnClick", function()
    local cb = confirm.onYes
    confirm:Hide()
    if cb then cb() end
  end)
  confirm.no = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
  ns.Size(confirm.no, 120, 22)
  confirm.no:SetPoint("BOTTOMRIGHT", confirm, "BOTTOMRIGHT", -36, 14)
  confirm.no:SetText(CANCEL or "Cancel")
  confirm.no:SetScript("OnClick", function() confirm:Hide() end)
  return confirm
end

function V.ShowConfirm(spec)
  local c = ensureConfirm()
  local name, icon = ns.ItemInfo(spec.itemId)
  c.title:SetText(spec.title or "")
  c.icon:SetTexture(icon)
  c.item:SetText(string.format("%s |cff999999x%d|r", name or "?", spec.count or 1))
  c.text:SetText(spec.text or "")
  c.yes:SetText(spec.yesText or (OKAY or "OK"))
  c.onYes = spec.onYes
  c:Show()
end
Inv.Confirm = V.ShowConfirm

------------------------------------------------------------------------
-- View
------------------------------------------------------------------------
function V.CreateView(parent)
  local view = CreateFrame("Frame", nil, parent)
  view:SetAllPoints()
  Inv.view = view

  view.invDrop = { panel = "inv" }
  view.bankDrop = { panel = "none" }

  ---------------------------------------------------------------- header, row 1
  view.botLabel = view:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  view.botLabel:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -10)
  view.botLabel:SetWidth(150)
  view.botLabel:SetJustifyH("LEFT")

  view.separate = CreateFrame("CheckButton", "MBCrafterInvSeparate", view, "UICheckButtonTemplate")
  ns.Size(view.separate, 24, 24)
  view.separate:SetPoint("LEFT", view.botLabel, "RIGHT", 4, 0)
  _G["MBCrafterInvSeparateText"]:SetText(L.INV_SEPARATE)
  _G["MBCrafterInvSeparateText"]:SetFontObject(GameFontHighlightSmall)
  view.separate:SetScript("OnClick", function(self)
    ns.db.inv.separate = self:GetChecked() and true or false
    view:Update()
  end)

  view.refresh = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.refresh, 90, 22)
  view.refresh:SetPoint("TOPRIGHT", view, "TOPRIGHT", -4, -6)
  view.refresh:SetText(L.REFRESH)
  view.refresh:SetScript("OnClick", function() Inv.Refresh() end)

  ---------------------------------------------------------------- header, row 2: bag bar + bank buttons
  view.bagButtons = {}
  for i = 1, 6 do
    local b = Grid.CreateSlot(view, 30)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 6 + (i - 1) * 33, -34)
    b.dropInfo = { panel = "bagbar", button = b }       -- drop a bag here to equip / replace it
    b:SetScript("OnClick", function(self)
      if self.container then
        Inv.ToggleContainer(self.container)
        view:Update()
      end
    end)
    b:SetScript("OnEnter", function(self)
      local c = self.container
      if not c then return end
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(Inv.ContainerTitle(c), 1, 1, 1)
      GameTooltip:AddLine(string.format(L.INV_SLOTS, c.slotCount or 0), 0.8, 0.8, 0.8)
      GameTooltip:AddLine(L.INV_TOGGLE_TIP, 0.3, 0.8, 1)
      if c.kind == "BAG" then GameTooltip:AddLine(L.INV_BAG_DRAG_TIP, 0.6, 0.8, 1, true) end
      GameTooltip:Show()
    end)
    b:Hide()
    view.bagButtons[i] = b
  end

  -- toolbar: the same actions as MultiBot's own inventory buttons
  local ACTIONS = {
    { key = "use", icon = "Interface\\Icons\\INV_Potion_51", title = L.INV_ACT_USE, tip = L.INV_ACT_USE_TIP,
      needsItem = true, can = function() return Bridge.CanUse() end, run = function() Inv.UseItem() end },
    { key = "destroy", icon = "Interface\\Buttons\\UI-GroupLoot-Pass-Up", title = L.INV_ACT_DESTROY, tip = L.INV_ACT_DESTROY_TIP,
      needsItem = true, can = function() return Bridge.CanDestroy() end, run = function() Inv.RequestDestroy() end },
    { key = "open", icon = "Interface\\Icons\\INV_Box_01", title = L.INV_ACT_OPEN, tip = L.INV_ACT_OPEN_TIP,
      can = function() return Bridge.CanOpenItems() end, run = function() Inv.OpenItems() end },
    { key = "sell", icon = "Interface\\Icons\\INV_Misc_Coin_01", title = L.INV_ACT_SELL, tip = L.INV_ACT_SELL_TIP,
      can = function() return Bridge.CanBulkSell() end, run = function() Inv.SellAll() end },
  }
  view.actionButtons = {}
  for n, a in ipairs(ACTIONS) do
    local b = Grid.CreateSlot(view, 28)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 212 + (n - 1) * 32, -35)
    b.icon:SetTexture(a.icon)
    b.icon:Show()
    b.action = a
    b:SetScript("OnClick", function() a.run() end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(a.title, 1, 1, 1)
      GameTooltip:AddLine(a.tip, 0.8, 0.8, 0.8, true)
      if a.needsItem and not Inv.selected then GameTooltip:AddLine(L.INV_SELECT_FIRST, 1, 0.6, 0.3, true) end
      if not a.can() then GameTooltip:AddLine(L.INV_ACT_UNSUPPORTED, 1, 0.3, 0.3, true) end
      GameTooltip:Show()
    end)
    view.actionButtons[n] = b
  end

  view.free = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.money = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.money:SetJustifyH("RIGHT")

  view.bankBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.bankBtn, 96, 24)
  view.bankBtn:SetPoint("TOPLEFT", view, "TOPLEFT", 378, -34)
  view.bankBtn:SetText(L.INV_BANK)
  view.bankBtn:SetScript("OnClick", function()
    if Inv.bankMode == "bank" then Inv.CloseBank() else Inv.LoadBank("bank") end
  end)
  view.gbankBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.gbankBtn, 136, 24)
  view.gbankBtn:SetPoint("LEFT", view.bankBtn, "RIGHT", 4, 0)
  view.gbankBtn:SetText(L.INV_GBANK)
  view.gbankBtn:SetScript("OnClick", function()
    if Inv.bankMode == "gbank" then Inv.CloseBank() else Inv.LoadBank("gbank") end
  end)
  view.tradeBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.tradeBtn, 96, 24)
  view.tradeBtn:SetPoint("LEFT", view.gbankBtn, "RIGHT", 4, 0)
  view.tradeBtn:SetText(L.INV_TRADE)
  view.tradeBtn:SetScript("OnClick", function()
    if Inv.tradeMode then Inv.CloseRight() else Inv.OpenTrade() end
  end)

  ---------------------------------------------------------------- status line
  view.status = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.status:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 6, 4)
  view.status:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -6, 4)
  view.status:SetJustifyH("LEFT")
  view.status:SetHeight(14)

  ---------------------------------------------------------------- left pane: inventory
  local left = CreateFrame("Frame", nil, view)
  left:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -70)
  left:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 42)
  left:SetWidth(366)
  backdrop(left)
  left.dropInfo = view.invDrop
  view.left = left

  view.free:SetPoint("TOPLEFT", left, "BOTTOMLEFT", 8, -5)
  view.money:SetPoint("TOPRIGHT", left, "BOTTOMRIGHT", -8, -5)

  view.invScroll, view.invChild = makeScroll("MBCrafterInvScroll", left, -6, 6)
  view.invScroll.dropInfo = view.invDrop
  view.invChild.dropInfo = view.invDrop
  view.invMsg = left:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.invMsg:SetPoint("CENTER", left, "CENTER", -10, 0)
  view.invMsg:SetWidth(300)

  view.invPool = Grid.CreatePool(view.invChild, function(b)
    b.dropInfo = { panel = "inv", button = b }
  end)
  view.titles = {}

  ---------------------------------------------------------------- right pane: bank
  local right = CreateFrame("Frame", nil, view)
  right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
  right:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 42)
  backdrop(right)
  right.dropInfo = view.bankDrop
  view.right = right

  view.bankTitle = right:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  view.bankTitle:SetPoint("TOPLEFT", right, "TOPLEFT", 10, -8)
  view.bankSub = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.bankSub:SetPoint("TOPLEFT", right, "TOPLEFT", 10, -24)

  view.bankScroll, view.bankChild = makeScroll("MBCrafterBankScroll", right, -42, 36)
  view.bankScroll.dropInfo = view.bankDrop
  view.bankChild.dropInfo = view.bankDrop
  view.bankMsg = right:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.bankMsg:SetPoint("CENTER", right, "CENTER", -10, 0)
  view.bankMsg:SetWidth(300)
  view.bankHint = right:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  view.bankHint:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 10, 6)
  view.bankHint:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -10, 6)
  view.bankHint:SetJustifyH("LEFT")
  view.bankHint:SetJustifyV("BOTTOM")
  view.bankHint:SetHeight(26)
  view.bankHint:SetText(L.BANK_HINT)

  -- shown while no trade is open with the bot (retry after moving closer)
  view.tradeStart = CreateFrame("Button", nil, right, "UIPanelButtonTemplate")
  ns.Size(view.tradeStart, 150, 24)
  view.tradeStart:SetPoint("TOP", view.bankMsg, "BOTTOM", 0, -12)
  view.tradeStart:SetText(L.TRADE_START)
  view.tradeStart:SetScript("OnClick", function() Inv.StartTrade() end)
  view.tradeStart:Hide()

  view.bankPool = Grid.CreatePool(view.bankChild, function(b)
    b.dropInfo = view.bankDrop
  end)

  ---------------------------------------------------------------- rendering
  function view:RenderBagBar()
    local snap = Inv.snapshot
    for i = 1, 6 do
      local b = self.bagButtons[i]
      local c = snap and snap.containers[i]
      if c then
        b.container = c
        b.data = (c.kind == "BAG") and Inv.BagSlot(c) or nil     -- equipped bag = a movable slot
        local icon
        if c.kind == "BACKPACK" then icon = "Interface\\Buttons\\Button-Backpack-Up"
        elseif c.kind == "KEYRING" then icon = "Interface\\ContainerFrame\\KeyRing-Bag-Icon"
        elseif c.itemId and c.itemId > 0 then icon = select(2, ns.ItemInfo(c.itemId))
        else icon = "Interface\\PaperDoll\\UI-PaperDoll-Slot-Bag" end
        b.icon:SetTexture(icon)
        b.icon:Show()
        local alpha = 1
        if Inv.IsHidden(c) then alpha = 0.35 elseif (c.slotCount or 0) == 0 then alpha = 0.5 end
        b:SetAlpha(alpha)
        b:Show()
      else
        b.container = nil
        b.data = nil
        b:Hide()
      end
    end
  end

  function view:RenderInventory()
    local snap = Inv.snapshot
    local pool = self.invPool
    if not snap then
      pool:HideFrom(1)
      for _, t in ipairs(self.titles) do t:Hide() end
      self.invChild:SetHeight(1)
      local msg
      if Inv.loading then msg = L.LOADING
      elseif Inv.error then
        msg = (Inv.error == "SEND_FAILED" or Inv.error == "NO_BRIDGE") and L.INV_UNAVAILABLE or ns.ReasonText(Inv.error)
      elseif not Bridge.InventoryAvailable() then msg = L.INV_UNAVAILABLE end
      self.invMsg:SetText(msg or "")
      return
    end
    self.invMsg:SetText("")

    local used, titleIdx, y = 0, 0, 0
    for _, block in ipairs(Inv.BuildBlocks()) do
      if block.title then
        titleIdx = titleIdx + 1
        local fs = self.titles[titleIdx]
        if not fs then
          fs = self.invChild:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
          self.titles[titleIdx] = fs
        end
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", self.invChild, "TOPLEFT", GRID_X, -y)
        fs:SetText(block.title)
        fs:Show()
        y = y + 16
      end
      for i, d in ipairs(block.slots) do
        used = used + 1
        local b = pool:Get(used)
        local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", self.invChild, "TOPLEFT", GRID_X + col * PITCH, -(y + row * PITCH))
        Grid.SetSlot(b, d)
        b:Show()
      end
      y = y + math.ceil(#block.slots / COLS) * PITCH + 8
    end
    pool:HideFrom(used + 1)
    for i = titleIdx + 1, #self.titles do self.titles[i]:Hide() end
    self.invChild:SetHeight(math.max(y, 1))
  end

  function view:RenderTrade()
    self.bankDrop.panel = "trade"
    local pool = self.bankPool
    local info = Inv.TradeInfo()
    local title = L.INV_TRADE
    if info.open and info.partner then title = title .. "  |cff999999" .. info.partner .. "|r" end
    self.bankTitle:SetText(title)
    self.bankSub:SetText("")
    self.bankHint:SetText(L.TRADE_HINT)
    self.bankHint:Show()

    ns.SetShown(self.tradeStart, Bridge.CanTrade() and not info.open)
    local msg
    if not Bridge.CanTrade() then msg = L.INV_TRADE_UNAVAILABLE
    elseif not info.open then msg = L.TRADE_PLACEHOLDER
    elseif not info.matches then msg = string.format(L.TRADE_WRONG_PARTNER, info.partner or "?", Inv.bot or "?") end
    if msg then
      pool:HideFrom(1)
      self.bankChild:SetHeight(1)
      self.bankMsg:SetText(msg)
      self.bankMsg:SetTextColor(info.open and 1 or 0.5, info.open and 0.6 or 0.5, info.open and 0.3 or 0.5)
      return
    end
    self.bankMsg:SetText("")
    for i = 1, 6 do
      local b = pool:Get(i)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", self.bankChild, "TOPLEFT", GRID_X + (i - 1) * PITCH, 0)
      local e = info.items[i]
      Grid.SetSlot(b, e and { kind = "trade", tradeSlot = i, itemId = e.itemId, count = e.count,
                              draggable = true, tooltipExtra = L.TIP_TRADE_REMOVE } or nil)
      b:Show()
    end
    pool:HideFrom(7)
    self.bankChild:SetHeight(PITCH)
  end

  function view:RenderBank()
    self.tradeStart:Hide()
    if Inv.tradeMode then return self:RenderTrade() end
    self.bankHint:SetText(L.BANK_HINT)
    local mode, bank = Inv.bankMode, Inv.bank
    self.bankDrop.panel = mode or "none"
    local pool = self.bankPool

    if not mode or not bank then
      self.bankTitle:SetText("")
      self.bankSub:SetText("")
      self.bankMsg:SetText(L.BANK_PLACEHOLDER)
      self.bankMsg:SetTextColor(0.5, 0.5, 0.5)
      pool:HideFrom(1)
      self.bankChild:SetHeight(1)
      self.bankHint:Hide()
      return
    end

    local title = (mode == "gbank") and L.INV_GBANK or L.INV_BANK
    local count = #bank.entries
    if not bank.loading and not bank.error then
      title = title .. "  |cff999999" .. string.format(L.BANK_ITEMS, count) .. "|r"
    end
    self.bankTitle:SetText(title)

    local sub = ""
    if mode == "gbank" then
      if bank.near == true then sub = "|cff40ff40" .. L.GBANK_NEAR .. "|r"
      elseif bank.near == false then sub = "|cffffaa33" .. L.GBANK_NOT_NEAR .. "|r" end
      if bank.rights and bank.rights.canWithdraw == false then
        sub = sub .. (sub ~= "" and "  " or "") .. "|cffff6060" .. L.GBANK_NO_WITHDRAW .. "|r"
      end
    end
    self.bankSub:SetText(sub)

    self.bankHint:Show()
    if bank.error then
      self.bankMsg:SetText(ns.ReasonText(bank.error))
      self.bankMsg:SetTextColor(1, 0.4, 0.4)
      pool:HideFrom(1)
      self.bankChild:SetHeight(1)
      return
    end
    if bank.loading and count == 0 then
      self.bankMsg:SetText(L.LOADING)
      self.bankMsg:SetTextColor(0.5, 0.5, 0.5)
      pool:HideFrom(1)
      self.bankChild:SetHeight(1)
      return
    end
    self.bankMsg:SetText(count == 0 and L.BANK_EMPTY or "")
    self.bankMsg:SetTextColor(0.5, 0.5, 0.5)

    -- draggable even without withdraw rights: the drop then explains why it is refused
    local draggable = not bank.loading
    local total = math.max(BANK_MIN_SLOTS, math.ceil(count / COLS) * COLS)
    for i = 1, total do
      local b = pool:Get(i)
      local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", self.bankChild, "TOPLEFT", GRID_X + col * PITCH, -(row * PITCH))
      local e = bank.entries[i]
      if e then
        Grid.SetSlot(b, { kind = mode, itemId = e.itemId, count = e.count, draggable = draggable,
                          tooltipExtra = L.TIP_WITHDRAW })
      else
        Grid.SetSlot(b, nil)
      end
      b:Show()
    end
    pool:HideFrom(total + 1)
    self.bankChild:SetHeight(math.ceil(total / COLS) * PITCH)
  end

  function view:UpdateDragHighlight()
    local d = Grid.drag
    local gold = { 1, 0.82, 0, 1 }
    local grey = { 0.45, 0.45, 0.45, 1 }
    local invTarget = d and d.data.kind ~= "inv"
    local bankTarget = d and d.data.kind == "inv" and Inv.RightMode() ~= nil
    self.left:SetBackdropBorderColor(unpack(invTarget and gold or grey))
    self.right:SetBackdropBorderColor(unpack(bankTarget and gold or grey))
  end

  function view:Update()
    if not self:IsVisible() then return end
    self.botLabel:SetText(Inv.bot or "-")
    self.separate:SetChecked(ns.db.inv.separate)

    self:RenderBagBar()
    self:RenderInventory()
    self:RenderBank()

    local used, total = Inv.Counts()
    self.free:SetText(Inv.snapshot and string.format(L.INV_FREE, total - used, total) or "")
    local st = Inv.Stats()
    self.money:SetText(st and ns.FormatMoney(st.gold, st.silver, st.copper) or "")
    for _, b in ipairs(self.actionButtons) do
      local a = b.action
      b:SetAlpha((a.can() and (not a.needsItem or Inv.selected)) and 1 or 0.4)
    end

    if Inv.bankMode == "bank" then self.bankBtn:LockHighlight() else self.bankBtn:UnlockHighlight() end
    if Inv.bankMode == "gbank" then self.gbankBtn:LockHighlight() else self.gbankBtn:UnlockHighlight() end
    if Inv.tradeMode then self.tradeBtn:LockHighlight() else self.tradeBtn:UnlockHighlight() end

    local status = Inv.status
    if status == "" and Inv.snapshot and not Bridge.CanMove() then status = L.INV_READ_ONLY end
    self.status:SetText(status)

    if ns.ConsumeMissingItems() then
      ns.After(1.0, function() if self:IsVisible() then self:Update() end end)
    end
  end

  -- the real trade window is the source of truth for the bot's side
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "TRADE_SHOW", "TRADE_CLOSED", "TRADE_UPDATE", "TRADE_TARGET_ITEM_CHANGED",
                       "TRADE_REQUEST_CANCEL", "TRADE_ACCEPT_UPDATE" }) do
    ev:RegisterEvent(e)
  end
  ev:SetScript("OnEvent", function(_, event)
    -- small delay: the trade frame fills in its partner name after the event
    ns.After(0.15, function()
      Inv.OnTradeEvent(event)     -- opening completes a request, closing refreshes the bags
      if Inv.tradeMode and view:IsVisible() then view:Update() end
    end)
  end)

  local acc = 0
  view:SetScript("OnUpdate", function(self, elapsed)
    acc = acc + elapsed
    if acc >= 0.1 then acc = 0; self:UpdateDragHighlight() end
  end)
  view:SetScript("OnShow", function(self) self:Update() end)
  view:SetScript("OnHide", function(self)
    Grid.CancelDrag()
    self:UpdateDragHighlight()
  end)
  return view
end
