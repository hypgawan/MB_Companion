------------------------------------------------------------------------
-- MB_Companion - Craft view, top part: bot label, profession buttons, skill bar, search / filters
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Craft = ns.Craft
local LEFT_W = Craft.internal.LEFT_W
local backdrop = Craft.internal.backdrop
local colorSquare = Craft.internal.colorSquare
local setShown = Craft.internal.setShown

function Craft.BuildHeaderView(view)
  ---------------------------------------------------------------- header
  view.botLabel = view:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  view.botLabel:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -8)
  view.botLabel:SetWidth(120)
  view.botLabel:SetJustifyH("LEFT")

  view.profButtons = {}
  for i = 1, 8 do
    local b = CreateFrame("Button", nil, view)
    ns.Size(b, 32, 32)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 128 + (i - 1) * 38, -2)
    backdrop(b, 0.9)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -4)
    b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 4)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(1, 1, 1, 0.15)
    ns.Sound.Hook(b, "tab")
    b:SetScript("OnClick", function(self)
      if self.skill then Craft.SelectProfession(self.skill.skillId) end
    end)
    b:SetScript("OnEnter", function(self)
      if not self.skill then return end
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(self.skill.name or "?", 1, 1, 1)
      GameTooltip:AddLine(string.format("%d / %d", self.skill.value or 0, self.skill.max or 0), 1, 0.82, 0)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    view.profButtons[i] = b
  end

  view.skillBar = CreateFrame("StatusBar", nil, view)
  view.skillBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  view.skillBar:SetStatusBarColor(0.1, 0.6, 0.9)
  view.skillBar:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -40)
  view.skillBar:SetPoint("TOPRIGHT", view, "TOPRIGHT", -6, -40)
  view.skillBar:SetHeight(16)
  view.skillBar:SetMinMaxValues(0, 1)
  view.skillBar:SetValue(0)
  local sbg = view.skillBar:CreateTexture(nil, "BACKGROUND")
  sbg:SetAllPoints()
  sbg:SetTexture(0, 0, 0, 0.6)
  view.skillText = view.skillBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  view.skillText:SetPoint("CENTER")

  ---------------------------------------------------------------- left: filters
  -- row 1: search / craftable only / refresh
  view.search = CreateFrame("EditBox", "MB_CompanionSearchBox", view, "InputBoxTemplate")
  ns.Size(view.search, 150, 20)
  view.search:SetPoint("TOPLEFT", view, "TOPLEFT", 14, -66)
  view.search:SetAutoFocus(false)
  view.search:SetMaxLetters(40)
  view.searchHint = view.search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  view.searchHint:SetPoint("LEFT", view.search, "LEFT", 2, 0)
  view.searchHint:SetText(L.SEARCH)
  view.search:SetScript("OnTextChanged", function(self)
    local t = self:GetText() or ""
    setShown(view.searchHint, t == "" and not self:HasFocus())
    if t ~= Craft.filters.text then
      Craft.filters.text = t
      Craft.ApplyFilters()
      view:RenderList()
    end
  end)
  view.search:SetScript("OnEditFocusGained", function() view.searchHint:Hide() end)
  view.search:SetScript("OnEditFocusLost", function(self)
    setShown(view.searchHint, (self:GetText() or "") == "")
  end)
  view.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  view.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

  view.onlyCraftable = CreateFrame("CheckButton", "MB_CompanionOnlyCraftable", view, "UICheckButtonTemplate")
  ns.Size(view.onlyCraftable, 22, 22)
  view.onlyCraftable:SetPoint("LEFT", view.search, "RIGHT", 4, 0)
  _G["MB_CompanionOnlyCraftableText"]:SetText(L.ONLY_CRAFTABLE)
  _G["MB_CompanionOnlyCraftableText"]:SetFontObject(GameFontHighlightSmall)
  view.onlyCraftable:SetScript("OnClick", function(self)
    Craft.filters.craftable = self:GetChecked() and true or false
    Craft.ApplyFilters()
    view:Update()
  end)

  view.refresh = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.refresh, 74, 22)
  view.refresh:SetPoint("TOPLEFT", view, "TOPLEFT", LEFT_W - 70, -65)
  view.refresh:SetText(L.REFRESH)
  view.refresh:SetScript("OnClick", function() Craft.Refresh() end)

  -- row 2: sub-category and slot dropdowns (like the original trade skill UI)
  view.ddSub = ns.CreateDropdown(view, 164, L.SUBCLASS)
  view.ddSub:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -92)
  view.ddSub.onSelect = function(v)
    Craft.filters.sub = v
    Craft.ApplyFilters()
    view:Update()
  end
  view.ddSlot = ns.CreateDropdown(view, 164, L.SLOT)
  view.ddSlot:SetPoint("TOPLEFT", view, "TOPLEFT", 174, -92)
  view.ddSlot.onSelect = function(v)
    Craft.filters.slot = v
    Craft.ApplyFilters()
    view:Update()
  end

  -- row 3: difficulty squares, rarity squares, expand / collapse all
  view.diffBtns = {}
  for i, key in ipairs(ns.DIFF_ORDER) do
    local c = ns.DIFF[key]
    local b = colorSquare(view, c.r, c.g, c.b)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 10 + (i - 1) * 22, -120)
    b.key = key
    ns.Sound.Hook(b, "click")
    b:SetScript("OnClick", function(self)
      Craft.filters.diff[self.key] = not (Craft.filters.diff[self.key] ~= false)
      Craft.ApplyFilters()
      view:Update()
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local col = ns.DIFF[self.key]
      GameTooltip:AddLine(L["DIFF_" .. self.key], col.r, col.g, col.b)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    view.diffBtns[i] = b
  end

  view.qBtns = {}
  for q = 1, 4 do
    local c = ITEM_QUALITY_COLORS[q]
    local b = colorSquare(view, c.r, c.g, c.b)
    b:SetPoint("TOPLEFT", view, "TOPLEFT", 112 + (q - 1) * 22, -120)
    b.q = q
    ns.Sound.Hook(b, "click")
    b:SetScript("OnClick", function(self)
      Craft.filters.q[self.q] = not (Craft.filters.q[self.q] ~= false)
      Craft.ApplyFilters()
      view:Update()
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local col = ITEM_QUALITY_COLORS[self.q]
      GameTooltip:AddLine(_G["ITEM_QUALITY" .. self.q .. "_DESC"] or tostring(self.q), col.r, col.g, col.b)
      GameTooltip:AddLine(L.RARITY_TIP, 0.8, 0.8, 0.8)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    view.qBtns[q] = b
  end

  local function tipButton(btn, title)
    btn:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(title, 1, 1, 1)
      GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  view.expandAll = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.expandAll, 26, 20)
  view.expandAll:SetPoint("TOPLEFT", view, "TOPLEFT", LEFT_W - 56, -119)
  view.expandAll:SetText("+")
  view.expandAll:SetScript("OnClick", function() Craft.SetAllCollapsed(false); view:RenderList() end)
  tipButton(view.expandAll, L.EXPAND_ALL)
  view.collapseAll = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.collapseAll, 26, 20)
  view.collapseAll:SetPoint("TOPLEFT", view, "TOPLEFT", LEFT_W - 28, -119)
  view.collapseAll:SetText("-")
  view.collapseAll:SetScript("OnClick", function() Craft.SetAllCollapsed(true); view:RenderList() end)
  tipButton(view.collapseAll, L.COLLAPSE_ALL)

end
