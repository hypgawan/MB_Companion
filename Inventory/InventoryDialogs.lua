------------------------------------------------------------------------
-- MB_Companion - Inventory tab: amount prompt (Shift + click) and confirmation popup (destroy, restart a trade)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Inv = ns.Inventory
local V = ns.InventoryView
local backdrop = V.internal.backdrop

------------------------------------------------------------------------
-- "How many?" popup for Shift-withdraws
------------------------------------------------------------------------
local prompt
local function ensurePrompt()
  if prompt then return prompt end
  prompt = CreateFrame("Frame", "MB_CompanionAmountPrompt", UIParent)
  ns.Size(prompt, 290, 140)
  prompt:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  prompt:SetFrameStrata("FULLSCREEN_DIALOG")
  prompt:EnableMouse(true)
  backdrop(prompt, 0.97)
  prompt:Hide()
  tinsert(UISpecialFrames, "MB_CompanionAmountPrompt")

  prompt.title = prompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  prompt.title:SetPoint("TOP", prompt, "TOP", 0, -14)
  prompt.title:SetText(L.WITHDRAW_PROMPT)
  prompt.item = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  prompt.item:SetPoint("TOP", prompt.title, "BOTTOM", 0, -6)

  prompt.edit = CreateFrame("EditBox", "MB_CompanionAmountBox", prompt, "InputBoxTemplate")
  ns.Size(prompt.edit, 70, 20)
  prompt.edit:SetPoint("TOP", prompt.item, "BOTTOM", 0, -10)
  prompt.edit:SetAutoFocus(false)
  prompt.edit:SetNumeric(true)
  prompt.edit:SetMaxLetters(6)
  prompt.edit:SetJustifyH("CENTER")

  prompt.note = prompt:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  prompt.note:SetPoint("TOP", prompt.edit, "BOTTOM", 0, -4)
  prompt.note:SetText(L.WITHDRAW_ROUNDING)

  local function accept()
    local n = tonumber(prompt.edit:GetText()) or 0
    local max = prompt.maxCount or n
    if n > max then n = max end
    local cb = prompt.callback
    prompt:Hide()
    if cb and n > 0 then cb(n) end
  end
  prompt.ok = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
  ns.Size(prompt.ok, 90, 22)
  prompt.ok:SetPoint("BOTTOMLEFT", prompt, "BOTTOMLEFT", 40, 14)
  prompt.ok:SetText(OKAY or "OK")
  prompt.ok:SetScript("OnClick", accept)
  prompt.cancel = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
  ns.Size(prompt.cancel, 90, 22)
  prompt.cancel:SetPoint("BOTTOMRIGHT", prompt, "BOTTOMRIGHT", -40, 14)
  prompt.cancel:SetText(CANCEL or "Cancel")
  prompt.cancel:SetScript("OnClick", function() prompt:Hide() end)
  prompt.edit:SetScript("OnEnterPressed", accept)
  prompt.edit:SetScript("OnEscapePressed", function() prompt:Hide() end)
  prompt.accept = accept
  prompt:HookScript("OnShow", function() ns.Sound.Play("popup") end)
  return prompt
end

-- spec = { title =, itemId =, max =, callback = function(n) }
function V.ShowPrompt(spec)
  local p = ensurePrompt()
  local name = (ns.ItemInfo(spec.itemId)) or ("item:" .. spec.itemId)
  p.title:SetText(spec.title or L.WITHDRAW_PROMPT)
  p.item:SetText(string.format("%s |cff999999x%d|r", name, spec.max or 1))
  p.maxCount = spec.max or 1
  p.callback = spec.callback
  p.edit:SetText(tostring(spec.max or 1))
  p:Show()
  p.edit:SetFocus()
  p.edit:HighlightText()
end
Inv.Prompt = V.ShowPrompt

------------------------------------------------------------------------
-- Confirmation popup (destroy an item, restart a trade)
-- spec = { title, text, itemId, count, yesText, onYes }
------------------------------------------------------------------------
local confirm
local function ensureConfirm()
  if confirm then return confirm end
  confirm = CreateFrame("Frame", "MB_CompanionConfirm", UIParent)
  ns.Size(confirm, 340, 170)
  confirm:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  confirm:SetFrameStrata("FULLSCREEN_DIALOG")
  confirm:EnableMouse(true)
  backdrop(confirm, 0.97)
  confirm:Hide()
  tinsert(UISpecialFrames, "MB_CompanionConfirm")

  confirm.title = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  confirm.title:SetPoint("TOP", confirm, "TOP", 0, -14)
  confirm.icon = confirm:CreateTexture(nil, "ARTWORK")
  ns.Size(confirm.icon, 32, 32)
  confirm.icon:SetPoint("TOPLEFT", confirm, "TOPLEFT", 20, -44)
  confirm.item = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  confirm.item:SetPoint("LEFT", confirm.icon, "RIGHT", 10, 0)
  confirm.item:SetPoint("RIGHT", confirm, "RIGHT", -16, 0)
  confirm.item:SetJustifyH("LEFT")
  confirm.text = confirm:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  confirm.text:SetPoint("TOPLEFT", confirm, "TOPLEFT", 20, -86)
  confirm.text:SetPoint("RIGHT", confirm, "RIGHT", -20, 0)
  confirm.text:SetJustifyH("LEFT")
  confirm.text:SetJustifyV("TOP")
  confirm.text:SetHeight(36)

  confirm.yes = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
  ns.Size(confirm.yes, 120, 22)
  confirm.yes:SetPoint("BOTTOMLEFT", confirm, "BOTTOMLEFT", 36, 14)
  confirm.yes:SetScript("OnClick", function()
    local cb = confirm.onYes
    confirm:Hide()
    if cb then cb() end
  end)
  confirm.no = CreateFrame("Button", nil, confirm, "UIPanelButtonTemplate")
  ns.Size(confirm.no, 120, 22)
  confirm.no:SetPoint("BOTTOMRIGHT", confirm, "BOTTOMRIGHT", -36, 14)
  confirm.no:SetText(CANCEL or "Cancel")
  confirm.no:SetScript("OnClick", function() confirm:Hide() end)
  confirm:HookScript("OnShow", function() ns.Sound.Play("popup") end)
  return confirm
end

function V.ShowConfirm(spec)
  local c = ensureConfirm()
  local name, icon = ns.ItemInfo(spec.itemId)
  c.title:SetText(spec.title or "")
  c.icon:SetTexture(icon)
  c.item:SetText(string.format("%s |cff999999x%d|r", name or "?", spec.count or 1))
  c.text:SetText(spec.text or "")
  c.yes:SetText(spec.yesText or (OKAY or "OK"))
  c.onYes = spec.onYes
  c:Show()
end
Inv.Confirm = V.ShowConfirm
