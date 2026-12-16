------------------------------------------------------------------------
-- MB_Companion - Craft view, body: collapsible recipe list (left) and recipe detail pane (right)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Craft = ns.Craft
local LEFT_W = Craft.internal.LEFT_W
local LIST_ROWS = Craft.internal.LIST_ROWS
local MAX_QTY = Craft.internal.MAX_QTY
local MAX_REAGENT_ROWS = Craft.internal.MAX_REAGENT_ROWS
local ROW_H = Craft.internal.ROW_H
local backdrop = Craft.internal.backdrop
local showRecipeTooltip = Craft.internal.showRecipeTooltip

function Craft.BuildBodyView(view)
  ---------------------------------------------------------------- left: list
  local listBox = CreateFrame("Frame", nil, view)
  listBox:SetPoint("TOPLEFT", view, "TOPLEFT", 4, -144)
  listBox:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 4, 4)
  listBox:SetWidth(LEFT_W)
  backdrop(listBox, 0.55)
  view.listBox = listBox

  local scroll = CreateFrame("ScrollFrame", "MB_CompanionRecipeScroll", listBox, "FauxScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -26, 4)
  scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, function() view:RenderList() end)
  end)
  view.scroll = scroll

  view.listEmpty = listBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.listEmpty:SetPoint("CENTER", listBox, "CENTER", -10, 0)

  view.rows = {}
  for i = 1, LIST_ROWS do
    local row = CreateFrame("Button", nil, listBox)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 6, -4 - (i - 1) * ROW_H)
    row:SetPoint("RIGHT", listBox, "RIGHT", -28, 0)
    local sel = row:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints()
    sel:SetTexture(0.2, 0.5, 1.0, 0.30)
    sel:Hide()
    row.sel = sel
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(1, 1, 1, 0.08)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    ns.Size(row.icon, 16, 16)
    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.count:SetJustifyH("RIGHT")
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.text:SetJustifyH("LEFT")
    ns.Sound.Hook(row, "select")
    row:SetScript("OnClick", function(self)
      local e = self.entry
      if not e then return end
      if e.header then
        Craft.collapsed[e.key] = (not e.collapsed) or nil
        Craft.BuildDisplay()
        view:RenderList()
      elseif e.recipe then
        Craft.selected = e.recipe
        Craft.qty = 1
        view:Update()
      end
    end)
    row:SetScript("OnEnter", function(self)
      local e = self.entry
      if e and e.recipe then showRecipeTooltip(self, e.recipe) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:Hide()
    view.rows[i] = row
  end

  ---------------------------------------------------------------- right: detail
  local pane = CreateFrame("Frame", nil, view)
  pane:SetPoint("TOPLEFT", view, "TOPLEFT", LEFT_W + 12, -62)
  pane:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -4, 4)
  backdrop(pane, 0.55)
  view.pane = pane

  view.hint = pane:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.hint:SetPoint("CENTER", pane, "CENTER", 0, 0)
  view.hint:SetText(L.SELECT_RECIPE)

  local d = CreateFrame("Frame", nil, pane)
  d:SetAllPoints()
  view.detail = d

  d.icon = d:CreateTexture(nil, "ARTWORK")
  ns.Size(d.icon, 44, 44)
  d.icon:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -10)
  d.iconBtn = CreateFrame("Button", nil, d)
  d.iconBtn:SetAllPoints(d.icon)
  d.iconBtn:SetScript("OnEnter", function(self)
    if Craft.selected then showRecipeTooltip(self, Craft.selected) end
  end)
  d.iconBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  d.name = d:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 8, -2)
  d.name:SetPoint("RIGHT", d, "RIGHT", -8, 0)
  d.name:SetJustifyH("LEFT")

  d.diff = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  d.diff:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -4)
  d.diff:SetJustifyH("LEFT")

  d.cat = d:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  d.cat:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -62)
  d.cat:SetJustifyH("LEFT")

  d.cast = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.cast:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -76)
  d.cast:SetJustifyH("LEFT")

  d.est = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.est:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -90)
  d.est:SetJustifyH("LEFT")

  d.reagentsTitle = d:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  d.reagentsTitle:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -108)
  d.reagentsTitle:SetText(L.REAGENTS)

  d.craftable = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.craftable:SetPoint("TOPRIGHT", d, "TOPRIGHT", -10, -110)
  d.craftable:SetJustifyH("RIGHT")

  d.reagents = {}
  for i = 1, MAX_REAGENT_ROWS do
    local rr = CreateFrame("Button", nil, d)
    rr:SetHeight(17)
    rr:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -125 - (i - 1) * 18)
    rr:SetPoint("RIGHT", d, "RIGHT", -10, 0)
    rr.icon = rr:CreateTexture(nil, "ARTWORK")
    ns.Size(rr.icon, 16, 16)
    rr.icon:SetPoint("LEFT", rr, "LEFT", 0, 0)
    rr.have = rr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rr.have:SetPoint("RIGHT", rr, "RIGHT", 0, 0)
    rr.have:SetWidth(70)
    rr.have:SetJustifyH("RIGHT")
    rr.text = rr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    rr.text:SetPoint("LEFT", rr.icon, "RIGHT", 6, 0)
    rr.text:SetPoint("RIGHT", rr.have, "LEFT", -4, 0)
    rr.text:SetJustifyH("LEFT")
    rr:SetScript("OnEnter", function(self)
      if not self.itemId then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetHyperlink("item:" .. self.itemId)
      GameTooltip:Show()
    end)
    rr:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rr:Hide()
    d.reagents[i] = rr
  end

  -- quantity row
  d.qtyLabel = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  d.qtyLabel:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 74)
  d.qtyLabel:SetText(L.QTY)

  d.minus = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.minus, 24, 22)
  d.minus:SetPoint("LEFT", d.qtyLabel, "RIGHT", 10, 0)
  d.minus:SetText("-")
  d.qtyBox = CreateFrame("EditBox", "MB_CompanionQtyBox", d, "InputBoxTemplate")
  ns.Size(d.qtyBox, 46, 20)
  d.qtyBox:SetPoint("LEFT", d.minus, "RIGHT", 8, 0)
  d.qtyBox:SetAutoFocus(false)
  d.qtyBox:SetNumeric(true)
  d.qtyBox:SetMaxLetters(3)
  d.qtyBox:SetJustifyH("CENTER")
  d.plus = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.plus, 24, 22)
  d.plus:SetPoint("LEFT", d.qtyBox, "RIGHT", 4, 0)
  d.plus:SetText("+")
  d.max = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.max, 50, 22)
  d.max:SetPoint("LEFT", d.plus, "RIGHT", 6, 0)
  d.max:SetText(L.MAX)

  local function setQty(n)
    n = math.max(1, math.min(tonumber(n) or 1, MAX_QTY))
    Craft.qty = n
    view:Update()
  end
  d.minus:SetScript("OnClick", function() setQty(Craft.qty - 1) end)
  d.plus:SetScript("OnClick", function() setQty(Craft.qty + 1) end)
  d.max:SetScript("OnClick", function()
    local r = Craft.selected
    if r then setQty(math.max(1, r.craftable or 1)) end
  end)
  d.qtyBox:SetScript("OnEnterPressed", function(self)
    setQty(tonumber(self:GetText()) or 1)
    self:ClearFocus()
  end)
  d.qtyBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  d.qtyBox:SetScript("OnEditFocusLost", function(self)
    local n = tonumber(self:GetText()) or 1
    if n ~= Craft.qty then setQty(n) end
  end)

  -- action buttons
  d.craftBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.craftBtn, 104, 24)
  d.craftBtn:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 38)
  d.craftBtn:SetScript("OnClick", function()
    if Craft.selected then Craft.StartCraft(Craft.selected, Craft.qty) end
  end)

  d.allBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.allBtn, 104, 24)
  d.allBtn:SetPoint("LEFT", d.craftBtn, "RIGHT", 6, 0)
  d.allBtn:SetText(L.CRAFT_ALL)
  d.allBtn:SetScript("OnClick", function()
    local r = Craft.selected
    if r then Craft.StartCraft(r, r.craftable or 1) end
  end)

  d.stopBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.stopBtn, 70, 24)
  d.stopBtn:SetPoint("LEFT", d.allBtn, "RIGHT", 6, 0)
  d.stopBtn:SetText(L.STOP)
  d.stopBtn:SetScript("OnClick", function() Craft.StopCraft() end)

  d.buyBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.buyBtn, 150, 24)
  d.buyBtn:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 8)
  d.buyBtn:SetText(L.BUY_MISSING)
  d.buyBtn:SetScript("OnClick", function()
    if Craft.selected then Craft.BuyMissing(Craft.selected, Craft.qty) end
  end)
  d.buyBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(L.BUY_MISSING, 1, 1, 1)
    GameTooltip:AddLine(L.BUY_TIP, 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  d.buyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Activity zone (above the controls): progress bar only while crafting, then
  -- the result / purchase message. Nothing is drawn when idle.
  d.progress = CreateFrame("StatusBar", nil, d)
  d.progress:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  d.progress:SetStatusBarColor(0.9, 0.7, 0.1)
  d.progress:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 132)
  d.progress:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -10, 132)
  d.progress:SetHeight(14)
  d.progress:SetMinMaxValues(0, 1)
  d.progress:SetValue(0)
  d.progress:Hide()
  local pbg = d.progress:CreateTexture(nil, "BACKGROUND")
  pbg:SetAllPoints()
  pbg:SetTexture(0, 0, 0, 0.6)
  d.progressText = d.progress:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.progressText:SetPoint("CENTER")

  d.status = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.status:SetPoint("TOPLEFT", d.progress, "BOTTOMLEFT", 0, -3)
  d.status:SetPoint("RIGHT", d, "RIGHT", -10, 0)
  d.status:SetJustifyH("LEFT")
  d.status:SetJustifyV("TOP")
  d.status:SetHeight(34)

end
