------------------------------------------------------------------------
-- MB_Companion - Main window, side tabs, movable launcher button, slash
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Roster = ns.Roster
local Craft = ns.Craft
local Inventory = ns.Inventory
local lower = ns.lower

local UI = {}
ns.UI = UI

ns.selectedBot = nil

local WIDTH, HEIGHT = 760, 520

local function panelBackdrop(frame)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
  })
  frame:SetBackdropColor(0.06, 0.06, 0.09, 0.95)
  frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
end

------------------------------------------------------------------------
-- Side tabs (right edge of the window)
------------------------------------------------------------------------
local function makeTab(parent, index, icon, label)
  local t = CreateFrame("Button", nil, parent)
  ns.Size(t, 66, 66)
  t:SetPoint("TOPLEFT", parent, "TOPRIGHT", -2, -48 - (index - 1) * 70)
  panelBackdrop(t)
  t.icon = t:CreateTexture(nil, "ARTWORK")
  ns.Size(t.icon, 32, 32)
  t.icon:SetPoint("TOP", t, "TOP", 0, -8)
  t.icon:SetTexture(icon)
  t.label = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  t.label:SetPoint("BOTTOM", t, "BOTTOM", 0, 7)
  t.label:SetText(label)
  local hl = t:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetTexture(1, 1, 1, 0.10)
  t.enabled = true
  t.active = false
  return t
end

local function paintTab(t)
  if not t.enabled then
    t.icon:SetDesaturated(true)
    t.icon:SetAlpha(0.45)
    t.label:SetTextColor(0.5, 0.5, 0.5)
    t:SetBackdropBorderColor(0.35, 0.35, 0.35, 1)
    t:SetBackdropColor(0.04, 0.04, 0.05, 0.9)
  else
    t.icon:SetDesaturated(false)
    t.icon:SetAlpha(1)
    if t.active then
      t.label:SetTextColor(1, 0.82, 0)
      t:SetBackdropBorderColor(1, 0.82, 0, 1)
      t:SetBackdropColor(0.12, 0.12, 0.18, 1)
    else
      t.label:SetTextColor(0.9, 0.9, 0.9)
      t:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
      t:SetBackdropColor(0.06, 0.06, 0.09, 0.95)
    end
  end
end

------------------------------------------------------------------------
-- Main window
------------------------------------------------------------------------
function UI.Create()
  if UI.frame then return UI.frame end

  local f = CreateFrame("Frame", "MB_CompanionFrame", UIParent)
  ns.Size(f, WIDTH, HEIGHT)
  local w = ns.db.window
  f:SetPoint(w.point or "CENTER", UIParent, w.relPoint or w.point or "CENTER", w.x or 0, w.y or 0)
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:SetClampRectInsets(0, -70, 0, 0)   -- keep the side tabs on screen too
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    ns.db.window.point, ns.db.window.relPoint = point, relPoint
    ns.db.window.x, ns.db.window.y = x, y
  end)
  panelBackdrop(f)
  f:Hide()
  tinsert(UISpecialFrames, "MB_CompanionFrame")
  f:HookScript("OnShow", function() ns.Sound.Play("open") end)
  f:HookScript("OnHide", function() ns.Sound.Play("close") end)    -- also Escape and the launcher

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.title:SetPoint("TOP", f, "TOP", 0, -14)
  f.title:SetText(L.TITLE)

  f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
  f.close:SetScript("OnClick", function() f:Hide() end)           -- the sound is ours (OnHide)

  local content = CreateFrame("Frame", nil, f)
  content:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -42)
  content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 14)
  f.content = content

  f.rosterView = Roster.CreateView(content)
  f.craftView = Craft.CreateView(content)
  f.craftView:Hide()
  f.inventoryView = ns.InventoryView.CreateView(content)
  f.inventoryView:Hide()

  -- tabs
  f.tabGroup = makeTab(f, 1, "Interface\\Icons\\INV_Misc_GroupLooking", L.TAB_GROUP)
  f.tabCraft = makeTab(f, 2, "Interface\\Icons\\Trade_Engineering", L.TAB_CRAFT)
  f.tabInv = makeTab(f, 3, "Interface\\Icons\\INV_Misc_Bag_08", L.TAB_INVENTORY)
  for _, t in ipairs({ f.tabGroup, f.tabCraft, f.tabInv }) do ns.Sound.Hook(t, "tab") end

  f.tabGroup:SetScript("OnClick", function() UI.ShowTab("group") end)
  f.tabCraft:SetScript("OnClick", function()
    if ns.selectedBot then
      UI.ShowTab("craft")
    else
      UIErrorsFrame:AddMessage(L.TAB_CRAFT_DISABLED, 1, 0.3, 0.3)
    end
  end)
  f.tabCraft:SetScript("OnEnter", function(self)
    if not self.enabled then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(L.TAB_CRAFT, 1, 1, 1)
      GameTooltip:AddLine(L.TAB_CRAFT_DISABLED, 1, 0.4, 0.4)
      GameTooltip:Show()
    end
  end)
  f.tabCraft:SetScript("OnLeave", function() GameTooltip:Hide() end)

  f.tabInv:SetScript("OnClick", function()
    if ns.selectedBot then
      UI.ShowTab("inventory")
    else
      UIErrorsFrame:AddMessage(L.TAB_CRAFT_DISABLED, 1, 0.3, 0.3)
    end
  end)
  f.tabInv:SetScript("OnEnter", function(self)
    if not self.enabled then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine(L.TAB_INVENTORY, 1, 1, 1)
      GameTooltip:AddLine(L.TAB_CRAFT_DISABLED, 1, 0.4, 0.4)
      GameTooltip:Show()
    end
  end)
  f.tabInv:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- equipment: a smaller tab hanging under the bottom-left corner, only on the inventory page
  f.tabEquip = makeTab(f, 1, "Interface\\Icons\\INV_Helmet_01", "")
  f.tabEquip:ClearAllPoints()
  f.tabEquip:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 2)      -- under the frame, bottom left
  ns.Size(f.tabEquip, 42, 42)
  ns.Size(f.tabEquip.icon, 26, 26)
  f.tabEquip.icon:ClearAllPoints()
  f.tabEquip.icon:SetPoint("CENTER", f.tabEquip, "CENTER", 0, 0)
  f.tabEquip.label:Hide()
  f.tabEquip:Hide()
  f.tabEquip:SetScript("OnClick", function() ns.Equipment.Toggle() end)
  f.tabEquip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(L.TAB_EQUIPMENT, 1, 1, 1)
    if ns.Equipment.open then GameTooltip:AddLine(L.INV_TAB_CLOSE_TIP, 0.3, 0.8, 1) end
    GameTooltip:Show()
  end)
  f.tabEquip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- live refresh of the roster (hp/power) + retry of unverified members
  local acc, accVerify = 0, 0
  f:SetScript("OnUpdate", function(self, elapsed)
    acc = acc + elapsed
    accVerify = accVerify + elapsed
    if acc >= 2 then   -- online / dead status only; see Roster.RefreshStates
      acc = 0
      if self.rosterView:IsVisible() then self.rosterView:Live() end
    end
    if accVerify >= 8 then
      accVerify = 0
      if Roster.pending > 0 then Roster.Refresh() end
      if self.rosterView:IsVisible() then Roster.EnsureStats() end   -- throttled to 15 s
    end
  end)

  f:SetScript("OnShow", function()
    Roster.Refresh()
    Roster.EnsureSkills()
    UI.UpdateTabs()
  end)

  UI.frame = f
  UI.UpdateTabs()
  UI.ShowTab("group", true)
  return f
end

function UI.UpdateTabs()
  local f = UI.frame
  if not f then return end
  f.tabCraft.enabled = ns.selectedBot ~= nil
  f.tabInv.enabled = ns.selectedBot ~= nil
  f.tabGroup.enabled = true
  f.tabGroup.active = f.rosterView:IsShown()
  f.tabCraft.active = f.craftView:IsShown()
  f.tabInv.active = f.inventoryView:IsShown()
  paintTab(f.tabGroup)
  paintTab(f.tabCraft)
  paintTab(f.tabInv)
  -- the equipment window belongs to the inventory page: leaving the page closes it
  if ns.Equipment and ns.Equipment.open and not f.inventoryView:IsShown() then ns.Equipment.Close(true) end
  f.tabEquip.enabled = true
  f.tabEquip.active = (ns.Equipment and ns.Equipment.open) and true or false
  ns.SetShown(f.tabEquip, f.inventoryView:IsShown())
  paintTab(f.tabEquip)
end

function UI.ShowTab(which, silent)
  local f = UI.frame
  if not f then return end
  if (which == "craft" or which == "inventory") and not ns.selectedBot then which = "group" end
  local stay = (which == "inventory") and f.inventoryView:IsShown()
  f.rosterView:Hide()
  f.craftView:Hide()
  if not stay then f.inventoryView:Hide() end
  if which == "craft" then
    f.craftView:Show()
    Craft.Open(ns.selectedBot, nil)
  elseif which == "inventory" then
    if not stay then f.inventoryView:Show() end
    Inventory.Open(ns.selectedBot)
  else
    f.rosterView:Show()
    f.rosterView:Update()
    if not silent then Roster.EnsureSkills() end
  end
  UI.UpdateTabs()
end

function UI.Toggle()
  local f = UI.Create()
  if f:IsShown() then f:Hide() else f:Show() end
end

function UI.Show()
  local f = UI.Create()
  f:Show()
end

------------------------------------------------------------------------
-- Public selection API (used by the roster view)
------------------------------------------------------------------------
function ns.SelectBot(name)
  ns.selectedBot = name
  UI.UpdateTabs()
  if UI.frame and UI.frame.rosterView:IsVisible() then UI.frame.rosterView:Render() end
end

function ns.OpenCraft(name, skillId)
  ns.selectedBot = name
  local f = UI.Create()
  if not f:IsShown() then f:Show() end
  f.rosterView:Hide()
  f.inventoryView:Hide()
  f.craftView:Show()
  Craft.Open(name, skillId)
  UI.UpdateTabs()
end

function ns.OpenInventory(name)
  ns.selectedBot = name
  local f = UI.Create()
  if not f:IsShown() then f:Show() end
  UI.ShowTab("inventory")
end

-- A STATS packet (money / bags) arrived for some bot.
function ns.OnStatsChanged()
  local f = UI.frame
  if f and f.rosterView:IsVisible() then f.rosterView:Render() end
end

-- Called by Roster whenever the member list changed.
function ns.OnRosterChanged()
  local f = UI.frame
  if not f then return end

  if ns.selectedBot and not Roster.Find(ns.selectedBot) then
    ns.selectedBot = nil
    if f.craftView:IsShown() or f.inventoryView:IsShown() then
      f.craftView:Hide()
      f.inventoryView:Hide()
      f.rosterView:Show()
    end
  end
  UI.UpdateTabs()
  if f.rosterView:IsVisible() then
    f.rosterView:Update()
    Roster.EnsureSkills()
  end
end

------------------------------------------------------------------------
-- Movable launcher button
------------------------------------------------------------------------
function UI.CreateButton()
  if UI.button then return UI.button end
  local db = ns.db.button
  local b = CreateFrame("Button", "MB_CompanionLauncher", UIParent)
  ns.Size(b, 40, 40)
  b:SetFrameStrata("MEDIUM")
  b:SetMovable(true)
  b:SetClampedToScreen(true)
  b:EnableMouse(true)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetPoint(db.point or "CENTER", UIParent, db.relPoint or db.point or "CENTER", db.x or 0, db.y or 0)

  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 5, -5)
  b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -5, 5)
  b.icon:SetTexture("Interface\\Icons\\Trade_Engineering")
  b:SetBackdrop({
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  b:SetBackdropBorderColor(0.9, 0.8, 0.3, 1)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetTexture(1, 1, 1, 0.2)

  b:SetScript("OnDragStart", function(self)
    if ns.db.button.locked then return end
    self.dragging = true
    self:StartMoving()
  end)
  b:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local d = ns.db.button
    d.point, d.relPoint, d.x, d.y = point, relPoint, x, y
    ns.After(0.1, function() self.dragging = false end)
  end)
  b:SetScript("OnClick", function(self, button)
    if self.dragging then return end
    if button == "RightButton" then
      ns.db.button.locked = not ns.db.button.locked
      ns.Print(ns.db.button.locked and L.BUTTON_LOCKED or L.BUTTON_UNLOCKED)
      return
    end
    UI.Toggle()
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(L.BUTTON_TIP, 1, 0.82, 0)
    GameTooltip:AddLine(L.BUTTON_TIP_1, 1, 1, 1)
    GameTooltip:AddLine(L.BUTTON_TIP_2, 1, 1, 1)
    GameTooltip:AddLine(L.BUTTON_TIP_3, 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- "sell everything sellable" for every bot of the group, right of the launcher (it follows it)
  b.sell = CreateFrame("Button", nil, b)
  ns.Size(b.sell, 40, 40)
  b.sell:SetPoint("LEFT", b, "RIGHT", 2, 0)
  b.sell.icon = b.sell:CreateTexture(nil, "ARTWORK")
  b.sell.icon:SetPoint("TOPLEFT", b.sell, "TOPLEFT", 5, -5)
  b.sell.icon:SetPoint("BOTTOMRIGHT", b.sell, "BOTTOMRIGHT", -5, 5)
  b.sell.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  b.sell:SetBackdrop({
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  b.sell:SetBackdropBorderColor(0.9, 0.8, 0.3, 1)
  local shl = b.sell:CreateTexture(nil, "HIGHLIGHT")
  shl:SetAllPoints()
  shl:SetTexture(1, 1, 1, 0.2)
  b.sell:SetScript("OnClick", function() UI.SellAllGroup() end)
  b.sell:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(L.INV_ACT_SELL, 1, 0.82, 0)
    GameTooltip:AddLine(L.SELLGROUP_TIP, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b.sell:SetScript("OnLeave", function() GameTooltip:Hide() end)

  ns.SetShown(b, ns.db.button.shown ~= false)
  UI.button = b
  return b
end

-- One "sell everything sellable" request per verified bot of the group (never a human player),
-- the very request of the inventory page's sell button, a little apart so the bridge's rate
-- limit is not hit.
local function screenMessage(text)
  if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(text, 1, 0.82, 0) end
end

function UI.SellAllGroup()
  if not ns.Bridge.CanBulkSell() then
    screenMessage(L.INV_SELL_UNAVAILABLE)
    ns.Sound.Play("error")
    return
  end
  Roster.Rebuild()
  local function run()
    Roster.Rebuild()
    local bots = {}
    for _, m in ipairs(Roster.all) do
      if ns.Bridge.botCache[ns.lower(m.name)] == true then bots[#bots + 1] = m.name end
    end
    if #bots == 0 then
      screenMessage(L.SELLGROUP_NONE)
      ns.Sound.Play("error")
      return
    end
    ns.Sound.Play("coin")
    local sent = 0
    for i, name in ipairs(bots) do
      ns.After((i - 1) * 0.4, function()
        if ns.Bridge.BulkAction(name, "SELL_VENDOR") then sent = sent + 1 end
        if i == #bots then screenMessage(string.format(L.SELLGROUP_REQUESTED, sent)) end
      end)
    end
  end
  if Roster.pending > 0 then          -- some members are not checked yet: check, then go
    screenMessage(L.SELLGROUP_CHECKING)
    Roster.Refresh()
    ns.After(2.5, run)
  else
    run()
  end
end

------------------------------------------------------------------------
-- Slash commands
------------------------------------------------------------------------
SLASH_MB_COMPANION1 = "/mbc"
SLASH_MB_COMPANION2 = "/mbcompanion"
SLASH_MB_COMPANION3 = "/mbcraft"          -- the former name of the addon
SlashCmdList["MB_COMPANION"] = function(msg)
  msg = lower(msg or "")
  local cmd, arg = string.match(msg, "^(%S*)%s*(%S*)")
  if cmd == "" or cmd == "toggle" then
    UI.Toggle()
  elseif cmd == "sound" then
    if arg == "test" then
      ns.Sound.Test()
    else
      ns.db.sounds = (arg ~= "off")
      ns.Print(ns.db.sounds and "sounds: on" or "sounds: off")
      ns.Sound.Play("click")
    end
  elseif cmd == "equip" then
    ns.Equipment.Debug()          -- diagnostic: what the client receives for the worn items
  elseif cmd == "button" then
    local b = UI.CreateButton()
    ns.db.button.shown = not b:IsShown()
    ns.SetShown(b, ns.db.button.shown)
  elseif cmd == "reset" then
    ns.ResetDB()
    if UI.button then
      UI.button:ClearAllPoints()
      UI.button:SetPoint("CENTER", UIParent, "CENTER", ns.db.button.x, ns.db.button.y)
      UI.button:Show()
    end
    if UI.frame then
      UI.frame:ClearAllPoints()
      UI.frame:SetPoint("CENTER", UIParent, "CENTER", ns.db.window.x, ns.db.window.y)
    end
  elseif cmd == "layout" then
    if arg == "auto" or arg == "party" or arg == "raid" then
      ns.db.layout = arg
      if UI.frame then UI.frame.rosterView:Update() end
    else
      ns.Print(L.CMD_HELP)
    end
  elseif cmd == "unverified" then
    ns.db.showUnverified = (arg ~= "off")
    Roster.Refresh()
  else
    ns.Print(L.CMD_HELP)
  end
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PARTY_MEMBERS_CHANGED")
ev:RegisterEvent("RAID_ROSTER_UPDATE")
ev:RegisterEvent("PARTY_CONVERT_TO_RAID")

local refreshQueued = false
local function queueRefresh()
  if refreshQueued then return end
  refreshQueued = true
  ns.After(0.4, function()
    refreshQueued = false
    Roster.Refresh()
  end)
end

ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= "MB_Companion" then return end
    ns.InitDB()
    Bridge.EnsureInstalled()
    UI.CreateButton()
  elseif event == "PLAYER_LOGIN" then
    Bridge.EnsureInstalled()
  else
    queueRefresh()
  end
end)
