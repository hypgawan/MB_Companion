------------------------------------------------------------------------
-- MB_Companion - Inventory tab (view)
--   left : the bot's bags (one combined grid, or one block per bag)
--   right: bank / guild bank / trade window, picked with the icon tabs under it
--   header: bag bar, then the bot's free slots and money; the item actions sit under the bags
-- Drag & drop: inventory -> inventory moves, inventory -> bank deposits,
-- bank -> inventory withdraws (Shift: choose the amount).
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Grid = ns.Grid
local Inv = ns.Inventory

local V = {}
ns.InventoryView = V
V.internal = {}   -- locals shared between the files of this module

local COLS = 8
local PITCH = Grid.PITCH
local GRID_X = 6                    -- left margin of the grid inside its scroll child
local BANK_MIN_SLOTS = 40
local PANE_BOTTOM = 50                -- height of the band under the two panes (toolbar, tabs, status line)
local ACTION_SIZE = 28                -- item action buttons under the bags
local TAB_SIZE = 34                   -- icon tabs under the right pane
local GOLD, GREY = { 1, 0.82, 0, 1 }, { 0.45, 0.45, 0.45, 1 }
-- Icons of the three tabs (bank / guild bank / trade). Not checked in the real client yet:
-- if one is missing, change its path here.
local TAB_ICONS = {
  bank  = "Interface\\Icons\\INV_Box_02",
  gbank = "Interface\\Icons\\INV_Shirt_GuildTabard_01",
  trade = "Interface\\Icons\\INV_Misc_Gift_01",
}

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

  view.separate = CreateFrame("CheckButton", "MB_CompanionInvSeparate", view, "UICheckButtonTemplate")
  ns.Size(view.separate, 24, 24)
  view.separate:SetPoint("LEFT", view.botLabel, "RIGHT", 4, 0)
  _G["MB_CompanionInvSeparateText"]:SetText(L.INV_SEPARATE)
  _G["MB_CompanionInvSeparateText"]:SetFontObject(GameFontHighlightSmall)
  view.separate:SetScript("OnClick", function(self)
    ns.db.inv.separate = self:GetChecked() and true or false
    view:Update()
  end)

  view.refresh = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.refresh, 90, 22)
  view.refresh:SetPoint("TOPRIGHT", view, "TOPRIGHT", -4, -6)
  view.refresh:SetText(L.REFRESH)
  view.refresh:SetScript("OnClick", function() Inv.Refresh() end)

  ---------------------------------------------------------------- header, row 2: bag bar, free slots, money
  view.bagButtons = {}
  for i = 1, 6 do
    local b = Grid.CreateSlot(view, 30)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 6 + (i - 1) * 33, -34)
    b.dropInfo = { panel = "bagbar", button = b }       -- drop a bag here to equip / replace it
    ns.Sound.Hook(b, "select")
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

  -- free slots and money of the bot, right of the bag bar
  view.free = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.free:SetPoint("LEFT", view.bagButtons[6], "RIGHT", 16, 0)
  view.free:SetWidth(130)
  view.free:SetJustifyH("LEFT")
  view.money = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.money:SetPoint("LEFT", view.free, "RIGHT", 8, 0)
  view.money:SetJustifyH("LEFT")

  ---------------------------------------------------------------- status line
  view.status = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.status:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 6, 2)
  view.status:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -6, 2)
  view.status:SetJustifyH("LEFT")
  view.status:SetHeight(14)

  ---------------------------------------------------------------- left pane: inventory
  local left = CreateFrame("Frame", nil, view)
  left:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -70)
  left:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, PANE_BOTTOM)
  left:SetWidth(366)
  backdrop(left)
  left.dropInfo = view.invDrop
  view.left = left

  -- toolbar under the bot's bags: the same actions as MultiBot's own inventory buttons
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
    local b = Grid.CreateSlot(view, ACTION_SIZE)
    b:SetPoint("TOPLEFT", left, "BOTTOMLEFT", 8 + (n - 1) * (ACTION_SIZE + 4), -4)
    b.icon:SetTexture(a.icon)
    b.icon:Show()
    b.action = a
    b:SetScript("OnClick", function() ns.Sound.Play("click"); a.run() end)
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

  view.invScroll, view.invChild = makeScroll("MB_CompanionInvScroll", left, -6, 6)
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
  right:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, PANE_BOTTOM)
  backdrop(right)
  right.dropInfo = view.bankDrop
  view.right = right

  view.bankTitle = right:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  view.bankTitle:SetPoint("TOPLEFT", right, "TOPLEFT", 10, -8)
  view.bankSub = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.bankSub:SetPoint("TOPLEFT", right, "TOPLEFT", 10, -24)

  view.bankScroll, view.bankChild = makeScroll("MB_CompanionBankScroll", right, -42, 36)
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

  ---------------------------------------------------------------- icon tabs under the right pane
  -- bank / guild bank / trade. Children of this view: only visible on the inventory page.
  local TABS = {
    { field = "bankBtn", icon = TAB_ICONS.bank, tip = L.INV_TAB_BANK_TIP,
      active = function() return Inv.bankMode == "bank" end,
      run = function() if Inv.bankMode == "bank" then Inv.CloseBank() else Inv.LoadBank("bank") end end },
    { field = "gbankBtn", icon = TAB_ICONS.gbank, tip = L.INV_TAB_GBANK_TIP,
      active = function() return Inv.bankMode == "gbank" end,
      run = function() if Inv.bankMode == "gbank" then Inv.CloseBank() else Inv.LoadBank("gbank") end end },
    { field = "tradeBtn", icon = TAB_ICONS.trade, tip = L.INV_TAB_TRADE_TIP,
      active = function() return Inv.tradeMode and true or false end,
      can = function() return Bridge.CanTrade() end, unavailable = L.INV_TRADE_UNAVAILABLE,
      run = function() if Inv.tradeMode then Inv.CloseRight() else Inv.OpenTrade() end end },
  }
  view.tabs = {}
  for i, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, view)
    ns.Size(b, TAB_SIZE, TAB_SIZE)
    b:SetPoint("TOPRIGHT", right, "BOTTOMRIGHT", -8 - (#TABS - i) * (TAB_SIZE + 4), 2)
    backdrop(b, 0.9)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 5, -5)
    b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -5, 5)
    b.icon:SetTexture(t.icon)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(1, 1, 1, 0.15)
    b.tab = t
    b:SetScript("OnClick", function()
      local wasActive = t.active()
      t.run()
      ns.Sound.Play(wasActive and "paneClose" or "paneOpen")
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(t.tip, 1, 1, 1)
      if t.active() then GameTooltip:AddLine(L.INV_TAB_CLOSE_TIP, 0.3, 0.8, 1) end
      if t.can and not t.can() then GameTooltip:AddLine(t.unavailable, 1, 0.3, 0.3, true) end
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    view[t.field] = b
    view.tabs[i] = b
  end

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
    for i = 1, Inv.TRADE_SLOTS do
      local b = pool:Get(i)
      local enchantOnly = i == Inv.TRADE_SLOTS             -- set apart, and only shown when used
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", self.bankChild, "TOPLEFT", GRID_X + (enchantOnly and i or i - 1) * PITCH, 0)
      local e = info.items[i]
      Grid.SetSlot(b, e and { kind = "trade", tradeSlot = i, itemId = e.itemId, count = e.count,
                              draggable = true,
                              tooltipExtra = (enchantOnly and L.TIP_TRADE_ENCHANT .. " " or "") .. L.TIP_TRADE_REMOVE } or nil)
      ns.SetShown(b, e ~= nil or not enchantOnly)
    end
    pool:HideFrom(Inv.TRADE_SLOTS + 1)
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

  function view:RenderTabs()
    for _, b in ipairs(self.tabs) do
      local t = b.tab
      local active = t.active()
      if active then b:LockHighlight() else b:UnlockHighlight() end
      b:SetBackdropBorderColor(unpack(active and GOLD or GREY))
      b:SetAlpha((not t.can or t.can()) and 1 or 0.4)
    end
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

    self:RenderTabs()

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

-- shared with the other files of this module
V.internal.backdrop = backdrop
