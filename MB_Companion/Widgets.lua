------------------------------------------------------------------------
-- MB_Companion - Widgets
-- Small custom dropdown (the stock UIDropDownMenu API changed its
-- argument order between 3.3.5 and later clients, so we avoid it).
------------------------------------------------------------------------
local ns = MB_Companion

local MENU_ROW, MENU_MAX = 16, 18
local menu, catcher
local current            -- dropdown currently open

local function backdrop(f)
  f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  f:SetBackdropColor(0.03, 0.03, 0.05, 0.97)
  f:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
end

function ns.CloseMenu()
  if menu then menu:Hide() end
  if catcher then catcher:Hide() end
  current = nil
end

local function renderMenu()
  local owner = current
  if not owner then return end
  local items = owner.items
  local n = #items
  local shown = math.min(n, MENU_MAX)
  local maxOffset = math.max(0, n - shown)
  if menu.offset > maxOffset then menu.offset = maxOffset end
  if menu.offset < 0 then menu.offset = 0 end
  for i = 1, MENU_MAX do
    local row = menu.rows[i]
    local item = items[menu.offset + i]
    if i <= shown and item then
      row.item = item
      row.text:SetText(item.text)
      if item.value == owner.value then
        row.text:SetTextColor(1, 0.82, 0)
        row.check:Show()
      else
        row.text:SetTextColor(1, 1, 1)
        row.check:Hide()
      end
      row:Show()
    else
      row.item = nil
      row:Hide()
    end
  end
  menu:SetHeight(shown * MENU_ROW + 10)
end

local function ensureMenu()
  if menu then return end
  catcher = CreateFrame("Button", nil, UIParent)
  catcher:SetAllPoints(UIParent)
  catcher:SetFrameStrata("FULLSCREEN_DIALOG")
  catcher:SetScript("OnClick", function() ns.CloseMenu() end)
  catcher:Hide()

  menu = CreateFrame("Frame", nil, UIParent)
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetFrameLevel(catcher:GetFrameLevel() + 5)
  menu:SetClampedToScreen(true)
  menu:EnableMouse(true)
  menu:EnableMouseWheel(true)
  backdrop(menu)
  menu.offset = 0
  menu.rows = {}
  menu:SetScript("OnMouseWheel", function(self, delta)
    self.offset = self.offset - delta * 3
    renderMenu()
  end)
  for i = 1, MENU_MAX do
    local row = CreateFrame("Button", nil, menu)
    row:SetHeight(MENU_ROW)
    row:SetPoint("TOPLEFT", menu, "TOPLEFT", 5, -5 - (i - 1) * MENU_ROW)
    row:SetPoint("RIGHT", menu, "RIGHT", -5, 0)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(1, 1, 1, 0.15)
    row.check = row:CreateTexture(nil, "ARTWORK")
    ns.Size(row.check, 12, 12)
    row.check:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", row, "LEFT", 14, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.text:SetJustifyH("LEFT")
    ns.Sound.Hook(row, "select")
    row:SetScript("OnClick", function(self)
      local owner = current
      local item = self.item
      ns.CloseMenu()
      if owner and item then owner:SetValue(item.value, true) end
    end)
    row:Hide()
    menu.rows[i] = row
  end
  menu:Hide()
end

local function openMenu(owner)
  ensureMenu()
  if current == owner then ns.CloseMenu() return end
  current = owner
  menu.offset = 0
  -- scroll so the selected item is visible
  for i, item in ipairs(owner.items) do
    if item.value == owner.value and i > MENU_MAX then menu.offset = i - MENU_MAX end
  end
  menu:SetWidth(math.max(owner:GetWidth(), 150))
  menu:ClearAllPoints()
  menu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
  catcher:Show()
  menu:Show()
  renderMenu()
end

-- items: { {text=..., value=...}, ... }; value "" means "all".
function ns.CreateDropdown(parent, width, placeholder)
  local b = CreateFrame("Button", nil, parent)
  ns.Size(b, width, 22)
  b:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 10,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  b:SetBackdropColor(0.05, 0.05, 0.08, 0.95)
  b:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)

  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("LEFT", b, "LEFT", 8, 0)
  b.text:SetPoint("RIGHT", b, "RIGHT", -20, 0)
  b.text:SetJustifyH("LEFT")
  b.arrow = b:CreateTexture(nil, "ARTWORK")
  ns.Size(b.arrow, 16, 16)
  b.arrow:SetPoint("RIGHT", b, "RIGHT", -3, 0)
  b.arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetTexture(1, 1, 1, 0.10)

  b.items = {}
  b.value = ""
  b.placeholder = placeholder or ""
  b.onSelect = nil

  function b:Refresh()
    local label
    for _, item in ipairs(self.items) do
      if item.value == self.value then label = item.text break end
    end
    if self.value == "" or not label then
      self.text:SetText(self.placeholder)
      self.text:SetTextColor(0.7, 0.7, 0.7)
    else
      self.text:SetText(label)
      self.text:SetTextColor(1, 0.82, 0)
    end
  end
  function b:SetItems(items)
    self.items = items or {}
    local found = false
    for _, item in ipairs(self.items) do if item.value == self.value then found = true end end
    if not found then self.value = "" end
    self:Refresh()
  end
  function b:SetValue(v, fire)
    self.value = v or ""
    self:Refresh()
    if fire and self.onSelect then self.onSelect(self.value) end
  end

  b:SetScript("OnClick", function(self) openMenu(self) end)
  ns.Sound.Hook(b, "click")
  b:SetScript("OnHide", function(self) if current == self then ns.CloseMenu() end end)
  return b
end
