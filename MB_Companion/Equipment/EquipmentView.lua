------------------------------------------------------------------------
-- MB_Companion - Equipment window
-- Opened by the small side tab (only visible on the inventory page), docked on the LEFT of the
-- MB_Companion window and parented to the inventory page: it closes with it (any other main tab).
-- Layout of the original 3.3.5a character window, plus the ammo slot right of the ranged slot.
--   drop an item from the bags on a slot (or anywhere on the window) -> equip
--   right-click a slot, or drag it into the bags                      -> unequip
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Grid = ns.Grid
local Inv = ns.Inventory
local Eq = ns.Equipment
local lower = ns.lower
local backdrop = ns.InventoryView.internal.backdrop

local WIN_W, WIN_H = 300, 470
local SLOT = 37
local PITCH = 41            -- vertical distance between two slots of a column
local TOP = 46              -- first row
local SIDE = 14

local function slotPoint(s)
  if s.col == "left" then
    return SIDE, -(TOP + (s.row - 1) * PITCH)
  elseif s.col == "right" then
    return WIN_W - SIDE - SLOT, -(TOP + (s.row - 1) * PITCH)
  end
  -- bottom row: main hand, off hand, ranged, ammo (right of the ranged slot), centred
  local gap = 6
  local total = 4 * SLOT + 3 * gap
  return math.floor((WIN_W - total) / 2) + (s.row - 1) * (SLOT + gap), -(TOP + 8 * PITCH + 6)
end

local function slotTooltip(self)
  local d = self.data
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if d and d.itemId then
    -- Same call as Blizzard's inspect window: the client knows the item as the bot wears it
    -- (random suffix stats, enchant, gems). A bare item id would lose them. Out of range, or when
    -- the data did not come from the inspection: fall back to the link / the id.
    local shown = false
    local unit = d.fromInspect and d.slotId ~= 0 and Eq.UnitFor(Inv.bot) or nil
    if unit and Eq.Get(Inv.bot).reachable then
      shown = GameTooltip:SetInventoryItem(unit, d.slotId) and true or false
    end
    if not shown then GameTooltip:SetHyperlink(d.hyperlink or ("item:" .. d.itemId)) end
    if d.slotId ~= 0 then GameTooltip:AddLine(L.EQ_CLICK_UNEQUIP, 0.6, 0.8, 1, true) end
  else
    GameTooltip:AddLine(Eq.SlotLabel(self.slotDef), 1, 1, 1)
  end
  if self.slotDef.id == 0 then GameTooltip:AddLine(L.EQ_AMMO_UNREADABLE, 0.7, 0.7, 0.7, true) end
  GameTooltip:Show()
end

function Eq.EnsureView()
  if Eq.view then return Eq.view end
  local main = ns.UI.frame
  local win = CreateFrame("Frame", nil, main.inventoryView)      -- child of the inventory page
  ns.Size(win, WIN_W, WIN_H)
  win:SetPoint("TOPRIGHT", main, "TOPLEFT", 2, 0)
  win:SetFrameStrata(main:GetFrameStrata())
  win:SetClampedToScreen(true)
  backdrop(win, 0.95)
  win.dropInfo = { panel = "equip" }                              -- drop anywhere on the window = equip

  win.title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  win.title:SetPoint("TOP", win, "TOP", 0, -14)

  win.close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -2, -2)
  win.close:SetScript("OnClick", function() Eq.Close() end)

  -- the bot's 3D model (the unit is a party / raid member, as in MultiBot's own windows)
  win.model = CreateFrame("DressUpModel", nil, win)
  win.model:SetPoint("TOPLEFT", win, "TOPLEFT", SIDE + SLOT + 6, -TOP)
  ns.Size(win.model, WIN_W - 2 * (SIDE + SLOT + 6), 8 * PITCH - 4)

  win.note = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.note:SetPoint("BOTTOM", win, "BOTTOM", 0, 14)
  ns.Size(win.note, WIN_W - 24, 30)
  win.note:SetJustifyH("CENTER")

  win.slots = {}
  for _, s in ipairs(Eq.SLOTS) do
    local b = Grid.CreateSlot(win, SLOT)
    local x, y = slotPoint(s)
    b:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
    b.slotDef = s
    b.ghost = b:CreateTexture(nil, "ARTWORK")                       -- the empty-slot picture
    b.ghost:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
    b.ghost:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
    b.ghost:SetTexture(Eq.EmptyTexture(s))
    b.ghost:SetAlpha(0.7)
    b.dropInfo = { panel = "equip", slotId = s.id, button = b }
    b:SetScript("OnEnter", slotTooltip)
    win.slots[s.id] = b
  end

  function win:Render()
    local bot = Inv.bot
    self.bot = lower(bot or "")
    local st = Eq.Get(bot)
    self.title:SetText(bot and string.format(L.EQ_TITLE, bot) or "")
    for _, s in ipairs(Eq.SLOTS) do
      local b = self.slots[s.id]
      local it = st.items[s.id]
      local d = it and it.itemId and {
        kind = "equip", slotId = s.id, itemId = it.itemId, count = 1,
        draggable = (s.id ~= 0), hyperlink = it.hyperlink, fromInspect = it.fromInspect,
      } or nil
      Grid.SetSlot(b, d)
      ns.SetShown(b.ghost, d == nil)
    end
    local unit = Eq.UnitFor(bot)
    if st.reachable and unit then
      self.model:Show()
      self.model:SetUnit(unit)
      self.note:SetText("")
    else
      self.model:Hide()
      self.note:SetText(st.read and L.EQ_OUT_OF_RANGE or L.EQ_NEVER_READ)
    end
  end

  -- while an item from the bags is dragged, light up the slots it can go to
  function win:UpdateDragHighlight()
    local drag = Grid.drag
    local id = drag and drag.data and drag.data.kind == "inv" and drag.data.itemId or nil
    if id == self.dragId then return end
    self.dragId = id
    local kind, slots = nil, nil
    if id then kind, slots = Eq.Classify(id) end
    for _, s in ipairs(Eq.SLOTS) do
      local ok = false
      if slots and (kind == "gear" or kind == "ammo") then
        for _, x in ipairs(slots) do if x == s.id then ok = true end end
      end
      ns.SetShown(self.slots[s.id].selTex, ok)
    end
  end

  win:SetScript("OnUpdate", function(self, elapsed)
    self.acc = (self.acc or 0) + elapsed
    if self.acc < 0.25 then return end
    local dt = self.acc
    self.acc = 0
    if lower(Inv.bot or "") ~= (self.bot or "") then      -- another bot was selected meanwhile
      Eq.Refresh()
      self:Render()
    end
    self.age = (self.age or 0) + dt                       -- changes made elsewhere (trades, bot upgrades)
    if self.age >= 8 then self.age = 0; Eq.Refresh() end
    self:UpdateDragHighlight()
  end)

  Eq.view = win
  return win
end
