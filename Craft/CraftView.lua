------------------------------------------------------------------------
-- MB_Companion - Craft view: shared widget helpers and the view constructor (it only assembles
-- the pieces built by CraftViewHeader / CraftViewList / CraftViewRender)
------------------------------------------------------------------------
local ns = MB_Companion
local Craft = ns.Craft

local ROW_H, LIST_ROWS = 18, 17
local MAX_REAGENT_ROWS = 7

------------------------------------------------------------------------
-- View
------------------------------------------------------------------------
local function setShown(obj, shown) ns.SetShown(obj, shown) end

local function backdrop(frame, a)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  frame:SetBackdropColor(0.03, 0.03, 0.05, a or 0.8)
  frame:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
end

local function colorSquare(parent, r, g, b)
  local btn = CreateFrame("Button", nil, parent)
  ns.Size(btn, 18, 18)
  btn.tex = btn:CreateTexture(nil, "ARTWORK")
  btn.tex:SetAllPoints()
  btn.tex:SetTexture(r, g, b, 1)
  btn.border = CreateFrame("Frame", nil, btn)
  btn.border:SetAllPoints()
  btn.border:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10 })
  btn.border:SetBackdropBorderColor(1, 1, 1, 0.9)
  return btn
end

local function showRecipeTooltip(owner, r, anchor)
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
  if r.itemId and r.itemId > 0 then
    GameTooltip:SetHyperlink("item:" .. r.itemId)
  else
    GameTooltip:SetHyperlink("spell:" .. r.spellId)
  end
  GameTooltip:Show()
end

local LEFT_W = 340

function Craft.CreateView(parent)
  local view = CreateFrame("Frame", nil, parent)
  view:SetAllPoints()
  Craft.view = view

  Craft.BuildHeaderView(view)    -- bot label, profession buttons, skill bar, filters  (CraftViewHeader.lua)
  Craft.BuildBodyView(view)      -- recipe list and recipe detail pane                  (CraftViewList.lua)
  Craft.BuildRenderView(view)    -- view:Update / RenderHeader / RenderList / ...      (CraftViewRender.lua)

  view:SetScript("OnShow", function(self) self:Update() end)
  return view
end

-- shared with the other files of this module
Craft.internal.LEFT_W = LEFT_W
Craft.internal.LIST_ROWS = LIST_ROWS
Craft.internal.MAX_REAGENT_ROWS = MAX_REAGENT_ROWS
Craft.internal.ROW_H = ROW_H
Craft.internal.backdrop = backdrop
Craft.internal.colorSquare = colorSquare
Craft.internal.setShown = setShown
Craft.internal.showRecipeTooltip = showRecipeTooltip
