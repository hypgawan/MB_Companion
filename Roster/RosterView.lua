------------------------------------------------------------------------
-- MB_Companion - Roster view: pure selection page (cards for a party, compact rows for a raid)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Roster = ns.Roster
local lower = ns.lower

------------------------------------------------------------------------
-- View: pure selection page (no health / mana, only who the bot is)
------------------------------------------------------------------------
-- 3 text lines (name 16 + level/class 12 + money/bags 12) plus margins: 62 px cards
local CARD_H, CARD_COUNT = 66, 6
local ROW_H,  ROW_COUNT  = 24, 15

local function classColor(classFile)
  local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
  if c then return c.r, c.g, c.b end
  return 0.8, 0.8, 0.8
end

local function setClassIcon(tex, classFile)
  tex:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
  local coords = classFile and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]
  if coords then
    tex:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
  else
    tex:SetTexCoord(0, 1, 0, 1)
  end
end

local function selectedHighlight(row)
  local sel = row:CreateTexture(nil, "BACKGROUND")
  sel:SetAllPoints()
  sel:SetTexture(0.2, 0.5, 1.0, 0.25)
  sel:Hide()
  row.sel = sel
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetTexture(1, 1, 1, 0.08)
end

local function stateText(m)
  if not m.online then return "|cff888888" .. L.OFFLINE .. "|r" end
  if m.dead then return "|cffff4040" .. L.DEAD .. "|r" end
  return ""
end

function Roster.CreateView(parent)
  local view = CreateFrame("Frame", nil, parent)
  view:SetAllPoints()

  view.layoutBtn = CreateFrame("Button", nil, view, "UIPanelButtonTemplate")
  ns.Size(view.layoutBtn, 170, 22)
  view.layoutBtn:SetPoint("TOPRIGHT", view, "TOPRIGHT", -4, -2)
  view.layoutBtn:SetScript("OnClick", function()
    local order = { auto = "party", party = "raid", raid = "auto" }
    ns.db.layout = order[ns.db.layout] or "auto"
    view:Update()
    Roster.EnsureSkills()
  end)

  view.status = view:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  view.status:SetPoint("TOPLEFT", view, "TOPLEFT", 6, -8)
  view.status:SetPoint("RIGHT", view.layoutBtn, "LEFT", -6, 0)
  view.status:SetJustifyH("LEFT")

  view.empty = view:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  view.empty:SetPoint("CENTER", view, "CENTER", 0, 0)
  view.empty:Hide()

  local scroll = CreateFrame("ScrollFrame", "MB_CompanionRosterScroll", view, "FauxScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", view, "TOPLEFT", 0, -30)
  scroll:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -26, 2)
  view.scroll = scroll

  local list = CreateFrame("Frame", nil, view)
  list:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
  list:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 0, 0)
  view.list = list

  ---------------------------------------------------------------- cards (party layout)
  view.cards = {}
  for i = 1, CARD_COUNT do
    local card = CreateFrame("Button", nil, list)
    card:SetHeight(CARD_H - 4)
    card:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -((i - 1) * CARD_H))
    card:SetPoint("RIGHT", list, "RIGHT", -2, 0)
    card:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      tile = true, tileSize = 16, edgeSize = 12,
      insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    card:SetBackdropColor(0.05, 0.05, 0.08, 0.85)
    card:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)
    selectedHighlight(card)

    card.icon = card:CreateTexture(nil, "ARTWORK")
    ns.Size(card.icon, 38, 38)
    card.icon:SetPoint("LEFT", card, "LEFT", 8, 0)

    card.name = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    card.name:SetPoint("TOPLEFT", card, "TOPLEFT", 56, -8)
    card.name:SetJustifyH("LEFT")

    card.sub = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -3)
    card.sub:SetJustifyH("LEFT")

    -- money + bag occupancy (detailed layout only)
    card.money = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.money:SetPoint("TOPLEFT", card.sub, "BOTTOMLEFT", 0, -2)
    card.money:SetJustifyH("LEFT")

    card.profs = {}
    for p = 1, 2 do
      local chip = CreateFrame("Button", nil, card)
      ns.Size(chip, 170, 20)
      chip:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -6 - (p - 1) * 22)
      chip.icon = chip:CreateTexture(nil, "ARTWORK")
      ns.Size(chip.icon, 18, 18)
      chip.icon:SetPoint("LEFT", chip, "LEFT", 0, 0)
      chip.text = chip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      chip.text:SetPoint("LEFT", chip.icon, "RIGHT", 4, 0)
      chip.text:SetPoint("RIGHT", chip, "RIGHT", 0, 0)
      chip.text:SetJustifyH("LEFT")
      local hl = chip:CreateTexture(nil, "HIGHLIGHT")
      hl:SetAllPoints()
      hl:SetTexture(1, 1, 1, 0.12)
      ns.Sound.Hook(chip, "select")
      chip:SetScript("OnClick", function(self)
        if self.skill and card.member then
          ns.OpenCraft(card.member.name, self.skill.skillId)
        end
      end)
      chip:SetScript("OnEnter", function(self)
        if not self.skill then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(self.skill.name or "?", 1, 1, 1)
        GameTooltip:AddLine(string.format("%d / %d", self.skill.value or 0, self.skill.max or 0), 0.8, 0.8, 0.8)
        GameTooltip:AddLine(L.TAB_CRAFT .. " >", 0.3, 0.8, 1)
        GameTooltip:Show()
      end)
      chip:SetScript("OnLeave", function() GameTooltip:Hide() end)
      chip:Hide()
      card.profs[p] = chip
    end

    ns.Sound.Hook(card, "select")
    card:SetScript("OnClick", function(self)
      if self.member then ns.SelectBot(self.member.name) end
    end)
    card:SetScript("OnDoubleClick", function(self)
      if self.member then ns.OpenCraft(self.member.name) end
    end)
    card:Hide()
    view.cards[i] = card
  end

  ---------------------------------------------------------------- rows (raid layout)
  view.rows = {}
  for i = 1, ROW_COUNT do
    local row = CreateFrame("Button", nil, list)
    row:SetHeight(ROW_H - 2)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -((i - 1) * ROW_H))
    row:SetPoint("RIGHT", list, "RIGHT", -2, 0)
    selectedHighlight(row)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    ns.Size(row.icon, 18, 18)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetWidth(150)
    row.name:SetJustifyH("LEFT")

    row.level = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.level:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
    row.level:SetWidth(60)
    row.level:SetJustifyH("LEFT")

    row.state = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.state:SetPoint("LEFT", row.level, "RIGHT", 6, 0)
    row.state:SetJustifyH("LEFT")

    row.group = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.group:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.group:SetJustifyH("RIGHT")

    ns.Sound.Hook(row, "select")
    row:SetScript("OnClick", function(self)
      if self.member then ns.SelectBot(self.member.name) end
    end)
    row:SetScript("OnDoubleClick", function(self)
      if self.member then ns.OpenCraft(self.member.name) end
    end)
    row:Hide()
    view.rows[i] = row
  end

  scroll:SetScript("OnVerticalScroll", function(self, offset)
    local h = (view.layout == "party") and CARD_H or ROW_H
    FauxScrollFrame_OnVerticalScroll(self, offset, h, function() view:Render() end)
  end)

  function view:Render()
    local layout = Roster.GetLayout()
    self.layout = layout
    local members = Roster.members
    local n = #members
    local rowH = (layout == "party") and CARD_H or ROW_H
    local visible = (layout == "party") and CARD_COUNT or ROW_COUNT
    FauxScrollFrame_Update(self.scroll, n, visible, rowH)
    local offset = FauxScrollFrame_GetOffset(self.scroll)
    local selected = ns.selectedBot and lower(ns.selectedBot) or nil

    for i = 1, CARD_COUNT do self.cards[i]:Hide() end
    for i = 1, ROW_COUNT do self.rows[i]:Hide() end

    if layout == "party" then
      for i = 1, CARD_COUNT do
        local m = members[offset + i]
        local card = self.cards[i]
        if m then
          card.member = m
          setClassIcon(card.icon, m.classFile)
          card.icon:SetDesaturated(not m.online)
          local r, g, b = classColor(m.classFile)
          card.name:SetText(m.name)
          card.name:SetTextColor(r, g, b)
          card.sub:SetText(string.format(L.LEVEL, m.level or 0) .. "  " .. (m.class or "") .. "  " .. stateText(m))

          local st = m.online and Bridge.GetStats(m.name) or nil
          if st then
            local used, total = st.bagUsed or 0, st.bagTotal or 0
            local color = (total > 0 and used / total >= 0.9) and "|cffff6060" or "|cffaaaaaa"
            card.money:SetText(ns.FormatMoney(st.gold, st.silver, st.copper) .. "   "
              .. color .. string.format(L.ROSTER_BAGS, used, total) .. "|r")
          else
            card.money:SetText("")
          end

          local profs = Bridge.GetCachedProfessions(m.name)
          local shown = 0
          if profs then
            for _, s in ipairs(profs) do
              if s.category == "profession" and shown < 2 then
                shown = shown + 1
                local chip = card.profs[shown]
                chip.skill = s
                chip.icon:SetTexture(ns.ProfIcon(s.skillId))
                chip.text:SetText(string.format("%s |cffffd100%d/%d|r", s.name or "?", s.value, s.max))
                chip:Show()
              end
            end
          end
          for p = shown + 1, 2 do
            card.profs[p].skill = nil
            card.profs[p]:Hide()
          end

          local isSel = selected and lower(m.name) == selected
          ns.SetShown(card.sel, isSel)
          if isSel then card:SetBackdropBorderColor(0.3, 0.7, 1, 1)
          else card:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9) end
          card:Show()
        else
          card.member = nil
        end
      end
    else
      for i = 1, ROW_COUNT do
        local m = members[offset + i]
        local row = self.rows[i]
        if m then
          row.member = m
          setClassIcon(row.icon, m.classFile)
          row.icon:SetDesaturated(not m.online)
          local r, g, b = classColor(m.classFile)
          row.name:SetText(m.name)
          row.name:SetTextColor(r, g, b)
          row.level:SetText(string.format(L.LEVEL, m.level or 0))
          row.state:SetText(stateText(m))
          row.group:SetText(Roster.total > 5 and ("G" .. (m.subgroup or 1)) or "")
          local isSel = selected and lower(m.name) == selected
          ns.SetShown(row.sel, isSel)
          row:Show()
        else
          row.member = nil
        end
      end
    end
  end

  function view:Update()
    Roster.Rebuild()
    local mode = ns.db.layout
    if mode == "party" then self.layoutBtn:SetText(L.LAYOUT_PARTY)
    elseif mode == "raid" then self.layoutBtn:SetText(L.LAYOUT_RAID)
    else self.layoutBtn:SetText(L.LAYOUT_AUTO) end

    if not Bridge.IsAvailable() then
      self.status:SetText("|cffff5555" .. L.NO_BRIDGE .. "|r")
    elseif Roster.pending > 0 and not ns.db.showUnverified then
      self.status:SetText("|cffaaaaaa" .. L.CHECKING .. "|r")
    elseif Roster.unverified then
      self.status:SetText("|cffffaa33" .. L.UNVERIFIED .. "|r")
    else
      self.status:SetText("")
    end

    if #Roster.members == 0 then
      self.empty:SetText(Roster.pending > 0 and L.CHECKING or L.NO_BOTS)
      self.empty:Show()
    else
      self.empty:Hide()
    end
    self:Render()
  end

  -- cheap refresh for online / dead status
  function view:Live()
    if not self:IsVisible() then return end
    local changed, stale = Roster.RefreshStates()
    if stale then Roster.QueueRebuild() elseif changed then self:Render() end
  end

  return view
end
