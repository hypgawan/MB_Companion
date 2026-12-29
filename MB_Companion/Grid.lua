------------------------------------------------------------------------
-- MB_Companion - Grid
-- WoW-style item slots (same bevelled frame, quality glow and stack count as
-- the real bags) + a small drag & drop controller.
--
-- The bot's items are not client items, so there is no real "cursor item".
-- Like MultiBot's own inventory window we draw a ghost icon that follows the
-- cursor, and look at the frame under the mouse when the button is released.
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L

local Grid = {}
ns.Grid = Grid

local SLOT, GAP = 37, 2
Grid.SLOT, Grid.GAP, Grid.PITCH = SLOT, GAP, SLOT + GAP

------------------------------------------------------------------------
-- Drag ghost
------------------------------------------------------------------------
local ghost
local function ensureGhost()
  if ghost then return ghost end
  ghost = CreateFrame("Frame", nil, UIParent)
  ns.Size(ghost, SLOT, SLOT)
  ghost:SetFrameStrata("TOOLTIP")
  ghost:EnableMouse(false)          -- must never steal the drop target
  ghost.icon = ghost:CreateTexture(nil, "OVERLAY")
  ghost.icon:SetAllPoints()
  ghost.icon:SetAlpha(0.85)
  ghost:SetScript("OnUpdate", function(self)
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    self:ClearAllPoints()
    self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
  end)
  ghost:Hide()
  return ghost
end

------------------------------------------------------------------------
-- Drop target lookup: walk up from the frame under the mouse until a frame
-- carries a `dropInfo` table ({ panel = "inv" | "bank" | "gbank", button = }).
------------------------------------------------------------------------
function Grid.FindDropTarget(frame)
  local guard = 0
  while frame and guard < 16 do
    guard = guard + 1
    if frame.dropInfo then return frame.dropInfo end
    if not frame.GetParent then break end
    frame = frame:GetParent()
  end
  return nil
end

Grid.drag = nil          -- { data =, button = } while a drag is running
Grid.onDrop = nil        -- function(sourceData, targetInfo)
Grid.onClick = nil       -- function(slotData, mouseButton, slotButton)

function Grid.BeginDrag(btn)
  local d = btn.data
  if Grid.drag or not d or not d.itemId or not d.draggable then return false end
  Grid.drag = { data = d, button = btn }
  btn:SetAlpha(0.4)
  GameTooltip:Hide()
  local g = ensureGhost()
  g.icon:SetTexture(btn.icon:GetTexture())
  g:Show()
  ns.Sound.Play("pickup")
  return true
end

function Grid.CancelDrag()
  local drag = Grid.drag
  Grid.drag = nil
  if drag and drag.button then drag.button:SetAlpha(1) end
  if ghost then ghost:Hide() end
end

function Grid.EndDrag(btn)
  local drag = Grid.drag
  if not drag or drag.button ~= btn then return end
  Grid.CancelDrag()
  local target = Grid.FindDropTarget(GetMouseFocus())
  if not target then ns.Sound.Play("cancel") end
  if target and Grid.onDrop then
    local ok, err = pcall(Grid.onDrop, drag.data, target)
    if not ok then geterrorhandler()(err) end
  end
  -- the drop sound, unless the handler just refused the drop (it played the error sound)
  if target and ns.Sound.errorAt ~= GetTime() then ns.Sound.Play("drop") end
end

------------------------------------------------------------------------
-- Slot button
------------------------------------------------------------------------
local function formatCount(n)
  n = tonumber(n) or 0
  if n >= 100000 then return string.format("%dk", math.floor(n / 1000)) end
  if n >= 10000 then return string.format("%.1fk", n / 1000) end
  return tostring(n)
end

local function showTooltip(btn)
  local d = btn.data
  if not d or not d.itemId then return end
  GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
  GameTooltip:SetHyperlink("item:" .. d.itemId)
  if d.tooltipExtra then GameTooltip:AddLine(d.tooltipExtra, 0.6, 0.8, 1, true) end
  GameTooltip:Show()
end

function Grid.CreateSlot(parent, size)
  size = size or SLOT
  local k = size / SLOT
  local b = CreateFrame("Button", nil, parent)
  ns.Size(b, size, size)

  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetTexture(0, 0, 0, 0.45)

  b.icon = b:CreateTexture(nil, "BORDER")
  b.icon:SetAllPoints()

  -- the bevelled slot frame of the stock item buttons (64x64 over a 37x37 button)
  b:SetNormalTexture("Interface\\Buttons\\UI-Quickslot2")
  local nt = b:GetNormalTexture()
  if nt then
    nt:ClearAllPoints()
    nt:SetPoint("CENTER", b, "CENTER", 0, -1)
    ns.Size(nt, 64 * k, 64 * k)
  end
  b:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
  local ht = b:GetHighlightTexture()
  if ht then ht:SetBlendMode("ADD") end

  b.border = b:CreateTexture(nil, "OVERLAY")
  b.border:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  b.border:SetBlendMode("ADD")
  b.border:SetPoint("CENTER", b, "CENTER", 0, 1)
  ns.Size(b.border, size * 1.7, size * 1.7)
  b.border:SetAlpha(0.8)
  b.border:Hide()

  b.selTex = b:CreateTexture(nil, "OVERLAY")          -- gold frame of the selected item
  b.selTex:SetTexture("Interface\\Buttons\\CheckButtonHilight")
  b.selTex:SetBlendMode("ADD")
  b.selTex:SetAllPoints()
  b.selTex:Hide()

  b.dim = b:CreateTexture(nil, "OVERLAY")
  b.dim:SetAllPoints()
  b.dim:SetTexture(0, 0, 0, 0.6)
  b.dim:Hide()

  b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  b.count:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 2)
  b.count:SetJustifyH("RIGHT")

  b:RegisterForDrag("LeftButton")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(self, mouseButton)
    if Grid.onClick and self.data then
      local ok, err = pcall(Grid.onClick, self.data, mouseButton, self)
      if not ok then geterrorhandler()(err) end
    end
  end)
  b:SetScript("OnEnter", showTooltip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  b:SetScript("OnDragStart", function(self) Grid.BeginDrag(self) end)
  b:SetScript("OnDragStop", function(self) Grid.EndDrag(self) end)
  return b
end

-- d = { itemId =, count =, quality = (optional), draggable =, locked =, tooltipExtra = } or nil (empty slot)
function Grid.SetSlot(b, d)
  b.data = d
  if d and d.itemId then
    local _, icon, quality = ns.ItemInfo(d.itemId)
    quality = d.quality or quality        -- known before the client has cached the item
    b.icon:SetTexture(icon)
    b.icon:Show()
    if (d.count or 1) > 1 then b.count:SetText(formatCount(d.count)) else b.count:SetText("") end
    local qc = quality and quality >= 2 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if qc then
      b.border:SetVertexColor(qc.r, qc.g, qc.b)
      b.border:Show()
    else
      b.border:Hide()
    end
  else
    b.icon:Hide()
    b.count:SetText("")
    b.border:Hide()
  end
  ns.SetShown(b.dim, d ~= nil and d.locked == true)
  ns.SetShown(b.selTex, d ~= nil and d.selected == true)
  b:SetAlpha((Grid.drag and Grid.drag.button == b) and 0.4 or 1)
end

------------------------------------------------------------------------
-- Lazy pool of slot buttons
------------------------------------------------------------------------
function Grid.CreatePool(parent, onCreate)
  local pool = { parent = parent, list = {} }
  function pool:Get(i)
    local b = self.list[i]
    if not b then
      b = Grid.CreateSlot(self.parent)
      if onCreate then onCreate(b) end
      self.list[i] = b
    end
    return b
  end
  function pool:HideFrom(n)
    for i = n, #self.list do
      local b = self.list[i]
      b.data = nil
      b:Hide()
    end
  end
  return pool
end
