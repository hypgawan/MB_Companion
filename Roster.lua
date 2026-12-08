------------------------------------------------------------------------
-- MBCrafter - Roster
--   * data: group members, human players filtered out through the bridge
--   * view: two layouts
--       party  (<= 5 players): detailed cards (hp/power, professions)
--       raid   (> 5 players) : compact list
------------------------------------------------------------------------
local ns = MBCrafter
local L = ns.L
local Bridge = ns.Bridge
local lower = ns.lower

local Roster = {}
ns.Roster = Roster

Roster.all = {}
Roster.members = {}
Roster.total = 1
Roster.pending = 0
Roster.unverified = false

------------------------------------------------------------------------
-- Data
------------------------------------------------------------------------
local function collect()
  local list = {}
  local total = 1
  local nRaid = GetNumRaidMembers()
  if nRaid and nRaid > 0 then
    total = nRaid
    for i = 1, nRaid do
      local name, rank, subgroup, level, class, fileName, _, online, isDead = GetRaidRosterInfo(i)
      local unit = "raid" .. i
      if name and not UnitIsUnit(unit, "player") then
        list[#list + 1] = {
          name = name, unit = unit, level = level or 0, class = class,
          classFile = fileName, online = online and true or false,
          dead = isDead and true or false, subgroup = subgroup or 1,
        }
      end
    end
  else
    local nParty = GetNumPartyMembers() or 0
    total = nParty + 1
    for i = 1, nParty do
      local unit = "party" .. i
      local name = UnitName(unit)
      if name then
        local class, classFile = UnitClass(unit)
        list[#list + 1] = {
          name = name, unit = unit, level = UnitLevel(unit) or 0, class = class,
          classFile = classFile, online = UnitIsConnected(unit) and true or false,
          dead = UnitIsDeadOrGhost(unit) and true or false, subgroup = 1,
        }
      end
    end
  end
  return list, total
end

function Roster.Rebuild()
  Roster.all, Roster.total = collect()
  local visible, pending, unverified = {}, 0, false
  for _, m in ipairs(Roster.all) do
    local v = Bridge.botCache[lower(m.name)]
    if v == true then
      visible[#visible + 1] = m
    elseif v == nil then
      pending = pending + 1
      if ns.db.showUnverified then
        m.unverified = true
        visible[#visible + 1] = m
        unverified = true
      end
    end
    -- v == false: human player (or not controllable) -> hidden
  end
  Roster.members, Roster.pending, Roster.unverified = visible, pending, unverified
end

local rebuildQueued = false
function Roster.QueueRebuild()
  if rebuildQueued then return end
  rebuildQueued = true
  ns.After(0.15, function()
    rebuildQueued = false
    Roster.Rebuild()
    if ns.OnRosterChanged then ns.OnRosterChanged() end
  end)
end

-- Full refresh: rebuild + (re)try to verify members whose nature is unknown.
function Roster.Refresh()
  Roster.Rebuild()
  for _, m in ipairs(Roster.all) do
    if Bridge.botCache[lower(m.name)] == nil then
      Bridge.ResolveBot(m.name, function() Roster.QueueRebuild() end)
    end
  end
  if ns.OnRosterChanged then ns.OnRosterChanged() end
end

-- Cheap poll used while the window is open: update online / dead / level of
-- the EXISTING member records instead of rebuilding them. Returns
-- (changed, stale): stale = a unit token no longer points at the same player
-- (roster shifted) and a full rebuild is needed.
function Roster.RefreshStates()
  local changed, stale = false, false
  for _, m in ipairs(Roster.all) do
    if UnitName(m.unit) ~= m.name then
      stale = true
    else
      local online = UnitIsConnected(m.unit) and true or false
      local dead = UnitIsDeadOrGhost(m.unit) and true or false
      local level = UnitLevel(m.unit) or m.level
      if online ~= m.online or dead ~= m.dead or level ~= m.level then
        m.online, m.dead, m.level = online, dead, level
        changed = true
      end
    end
  end
  return changed, stale
end

function Roster.Find(name)
  for _, m in ipairs(Roster.members) do
    if lower(m.name) == lower(name) then return m end
  end
  return nil
end

function Roster.GetLayout()
  local mode = ns.db and ns.db.layout or "auto"
  if mode == "party" or mode == "raid" then return mode end
  return (Roster.total <= 5) and "party" or "raid"
end

-- Money / bag occupancy of every bot of the group: one request, throttled.
local lastStatsRequest = -100
function Roster.EnsureStats(force)
  if Roster.GetLayout() ~= "party" then return end
  local now = GetTime()
  if not force and now - lastStatsRequest < 15 then return end
  lastStatsRequest = now
  Bridge.RequestStats()
end

-- Ask the skill list of visible bots (detailed layout only, to stay light).
function Roster.EnsureSkills()
  if Roster.GetLayout() ~= "party" then return end
  Roster.EnsureStats()
  for i, m in ipairs(Roster.members) do
    if i > 5 then break end
    if m.online and not Bridge.GetCachedProfessions(m.name) then
      Bridge.RequestSkills(m.name, function()
        if ns.OnRosterChanged then ns.OnRosterChanged() end
      end)
    end
  end
end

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

  local scroll = CreateFrame("ScrollFrame", "MBCrafterRosterScroll", view, "FauxScrollFrameTemplate")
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
