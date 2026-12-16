------------------------------------------------------------------------
-- MB_Companion - Craft view, rendering: header / list / detail refresh and view:Update
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Craft = ns.Craft
local lower = ns.lower
local LIST_ROWS = Craft.internal.LIST_ROWS
local MARGIN = Craft.internal.MARGIN
local MAX_QTY = Craft.internal.MAX_QTY
local MAX_REAGENT_ROWS = Craft.internal.MAX_REAGENT_ROWS
local ROW_H = Craft.internal.ROW_H
local diffInfo = Craft.internal.diffInfo
local setShown = Craft.internal.setShown
local stepDelay = Craft.internal.stepDelay

local function allItems(list)
  local items = { { text = L.ALL, value = "" } }
  for _, v in ipairs(list) do items[#items + 1] = { text = v, value = v } end
  return items
end

function Craft.BuildRenderView(view)
  ---------------------------------------------------------------- render
  function view:RenderHeader()
    self.botLabel:SetText(string.format(L.SELECTED_BOT, Craft.bot or "-"))
    local profs = Craft.bot and Bridge.GetCachedProfessions(Craft.bot) or nil
    local current
    for i = 1, 8 do
      local b = self.profButtons[i]
      local s = profs and profs[i]
      if s then
        b.skill = s
        b.icon:SetTexture(ns.ProfIcon(s.skillId))
        if s.skillId == Craft.skillId then
          b:SetBackdropBorderColor(1, 0.82, 0, 1)
          current = s
        else
          b:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
        end
        b:Show()
      else
        b.skill = nil
        b:Hide()
      end
    end
    if current then
      self.skillBar:SetMinMaxValues(0, math.max(1, current.max))
      self.skillBar:SetValue(current.value)
      self.skillText:SetText(string.format("%s  %d / %d", current.name or "?", current.value, current.max))
    else
      self.skillBar:SetMinMaxValues(0, 1)
      self.skillBar:SetValue(0)
      self.skillText:SetText(profs and "" or L.LOADING)
    end
  end

  -- dropdown contents depend on the recipes of the current profession
  function view:SyncFilters()
    Craft.filterListsDirty = false
    local subs, slots = Craft.GetFilterValues()
    local function has(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end
    local changed = false
    if Craft.filters.sub ~= "" and not has(subs, Craft.filters.sub) then Craft.filters.sub = ""; changed = true end
    if Craft.filters.slot ~= "" and not has(slots, Craft.filters.slot) then Craft.filters.slot = ""; changed = true end
    self.ddSub:SetItems(allItems(subs))
    self.ddSub:SetValue(Craft.filters.sub)
    self.ddSlot:SetItems(allItems(slots))
    self.ddSlot:SetValue(Craft.filters.slot)
    if changed then Craft.ApplyFilters() end
  end

  function view:RenderList()
    local display = Craft.display
    local n = #display
    FauxScrollFrame_Update(self.scroll, n, LIST_ROWS, ROW_H)
    local offset = FauxScrollFrame_GetOffset(self.scroll)
    for i = 1, LIST_ROWS do
      local row = self.rows[i]
      local e = display[offset + i]
      row.entry = e
      if e then
        row.icon:ClearAllPoints()
        row.text:ClearAllPoints()
        row.count:ClearAllPoints()
        row.count:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        if e.header then
          row.icon:SetPoint("LEFT", row, "LEFT", 1, 0)
          ns.Size(row.icon, 14, 14)
          row.icon:SetTexture(e.collapsed and "Interface\\Buttons\\UI-PlusButton-Up"
                                          or "Interface\\Buttons\\UI-MinusButton-Up")
          row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
          row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
          row.text:SetText(e.header)
          row.text:SetTextColor(1, 0.82, 0)
          row.count:SetText("|cff888888(" .. e.count .. ")|r")
          ns.SetShown(row.sel, false)
        else
          local r = e.recipe
          local c = diffInfo(r.difficulty)
          row.icon:SetPoint("LEFT", row, "LEFT", 14, 0)
          ns.Size(row.icon, 16, 16)
          row.icon:SetTexture(r.itemIcon or r.spellIcon)
          row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
          row.text:SetPoint("RIGHT", row.count, "LEFT", -2, 0)
          row.text:SetText(r.display)
          row.text:SetTextColor(c.r, c.g, c.b)
          if (r.craftable or 0) > 0 then
            row.count:SetText("[" .. r.craftable .. "]")
          else
            row.count:SetText("")
          end
          ns.SetShown(row.sel, Craft.selected == r)
        end
        row:Show()
      else
        row:Hide()
      end
    end
    if Craft.loading and #Craft.recipes == 0 then
      self.listEmpty:SetText(L.LOADING)
    elseif #Craft.recipes == 0 then
      self.listEmpty:SetText(Craft.loadError and ns.ReasonText(Craft.loadError) or L.NO_RECIPES)
    else
      self.listEmpty:SetText("")
    end
  end

  function view:RenderDetail()
    local r = Craft.selected
    local bot = Craft.bot
    local key = bot and lower(bot) or ""
    local job = Craft.jobs[key]
    if not r then
      self.hint:Show()
      self.detail:Hide()
      return
    end
    self.hint:Hide()
    local dd = self.detail
    dd:Show()

    local c = diffInfo(r.difficulty)
    dd.icon:SetTexture(r.itemIcon or r.spellIcon)
    dd.name:SetText(r.display)
    local qc = r.quality and ITEM_QUALITY_COLORS[r.quality]
    if qc then dd.name:SetTextColor(qc.r, qc.g, qc.b) else dd.name:SetTextColor(1, 0.82, 0) end
    dd.diff:SetText(ns.T("DIFF_" .. r.difficulty, ""))
    dd.diff:SetTextColor(c.r, c.g, c.b)
    local cat = r.subclass or ""
    if r.slot and r.slot ~= r.subclass then cat = cat .. (cat ~= "" and " - " or "") .. r.slot end
    dd.cat:SetText(cat)

    local qty = math.max(1, math.min(Craft.qty or 1, MAX_QTY))
    Craft.qty = qty
    if not dd.qtyBox:HasFocus() then dd.qtyBox:SetText(tostring(qty)) end

    local castText = (r.castTime or 0) > 0 and string.format("%.1fs", r.castTime) or L.CAST_INSTANT
    dd.cast:SetText(string.format(L.CAST_TIME, castText))
    local total = math.max(0, qty * stepDelay(r) - MARGIN)
    dd.est:SetText(string.format(L.EST_DURATION, ns.FormatDuration(total)))

    local shown = 0
    local anyMissing = false
    for i, m in ipairs(r.materials) do
      if i > MAX_REAGENT_ROWS then break end
      shown = i
      local rr = dd.reagents[i]
      rr.itemId = m.itemId
      local name, icon, quality = ns.ItemInfo(m.itemId)
      rr.icon:SetTexture(icon)
      local rc = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] or { r = 1, g = 1, b = 1 }
      rr.text:SetText(name)
      rr.text:SetTextColor(rc.r, rc.g, rc.b)
      local need = m.required * qty
      local ok = m.available >= need
      if not ok then anyMissing = true end
      rr.have:SetText(string.format("%s%d / %d|r", ok and "|cff40ff40" or "|cffff5050", m.available, need))
      rr:Show()
    end
    for i = shown + 1, MAX_REAGENT_ROWS do dd.reagents[i]:Hide() end

    local craftable = r.craftable or 0
    dd.craftable:SetText(string.format(L.CRAFTABLE, craftable))

    local busy = job ~= nil
    local canCraft = craftable > 0 and not busy and (r.spellId or 0) > 0
    dd.craftBtn:SetText(string.format(L.CRAFT_N, math.min(qty, math.max(craftable, 1))))
    ns.SetEnabled(dd.craftBtn, canCraft)
    ns.SetEnabled(dd.allBtn, canCraft)
    ns.SetEnabled(dd.buyBtn, anyMissing and not busy)
    ns.SetEnabled(dd.minus, not busy)
    ns.SetEnabled(dd.plus, not busy)
    ns.SetEnabled(dd.max, not busy and craftable > 0)
    setShown(dd.stopBtn, job ~= nil)
    if job then ns.SetEnabled(dd.stopBtn, not job.stopped) end

    if job then
      dd.progress:Show()
      dd.progress:SetMinMaxValues(0, math.max(1, job.total))
      dd.progress:SetValue(job.done)
      dd.progressText:SetText(string.format(L.CRAFTING_PROGRESS, job.done, job.total))
    else
      dd.progress:Hide()
    end
    dd.status:SetText(Craft.statusByBot[key] or "")
  end

  function view:Update()
    if not self:IsVisible() then return end
    self:RenderHeader()
    if Craft.filterListsDirty then self:SyncFilters() end
    for _, b in ipairs(self.diffBtns) do
      b:SetAlpha(Craft.filters.diff[b.key] ~= false and 1 or 0.3)
    end
    for q, b in ipairs(self.qBtns) do
      b:SetAlpha(Craft.filters.q[q] ~= false and 1 or 0.3)
    end
    self.onlyCraftable:SetChecked(Craft.filters.craftable)
    self:RenderList()
    self:RenderDetail()
    if ns.ConsumeMissingItems() then
      ns.After(1.0, function() if self:IsVisible() then self:Update() end end)
    end
  end
end
