------------------------------------------------------------------------
-- MBCrafter - Crafting view and craft engine
--
-- Craft engine (multi-craft):
--   The bridge only exposes "craft ONE item" (CRAFT_RECIPE). It answers
--   "OK" as soon as the bot STARTS the cast, not when it ends. To craft N
--   items we therefore:
--     1. send one craft,
--     2. wait for the real cast time (read client side with GetSpellInfo)
--        plus a small safety margin,
--     3. send the next one (retrying on transient errors such as the bot
--        still moving / casting),
--     4. at the end, ask the server for the authoritative recipe list and
--        derive how many items were REALLY crafted from the reagents that
--        were consumed (an interrupted cast does not consume anything).
------------------------------------------------------------------------
local ns = MBCrafter
local L = ns.L
local Bridge = ns.Bridge
local lower = ns.lower

local Craft = {}
ns.Craft = Craft

local ROW_H, LIST_ROWS = 18, 17
local MAX_REAGENT_ROWS = 7
local MARGIN = 1.0            -- seconds added after each cast
local MAX_QTY = 999
local RETRY = {               -- transient errors worth retrying
  TRY_AGAIN = true, NOT_READY = true, CHANNELING = true,
  NOT_STANDING = true, MOVING = true, RATE_LIMIT = true,
}

Craft.bot = nil
Craft.skillId = nil
Craft.recipes = {}
Craft.filtered = {}
Craft.selected = nil
Craft.loading = false
Craft.qty = 1
Craft.filters = { text = "", craftable = false, sub = "", slot = "",
                  diff = { orange = true, yellow = true, green = true, gray = true },
                  q = { [1] = true, [2] = true, [3] = true, [4] = true } }
Craft.collapsed = {}      -- skillId..":"..group -> true
Craft.display = {}        -- flattened rows (headers + recipes) shown in the list
Craft.filterListsDirty = true
Craft.jobs = {}           -- lower(bot) -> running craft job
Craft.buying = {}         -- lower(bot) -> true while purchases are running
Craft.statusByBot = {}    -- lower(bot) -> last status line

local function notify()
  if Craft.view and Craft.view:IsVisible() then Craft.view:Update() end
end

local function setStatus(bot, text)
  Craft.statusByBot[lower(bot)] = text
  notify()
end

local function diffInfo(d)
  return ns.DIFF[d] or ns.DIFF.gray
end

------------------------------------------------------------------------
-- Recipe data
------------------------------------------------------------------------
local function materialsCraftable(r)
  local min
  for _, m in ipairs(r.materials) do
    if m.required > 0 then
      local c = math.floor(m.available / m.required)
      if not min or c < min then min = c end
    end
  end
  return min or 0
end

local function decorate(raw, skillId)
  local list = {}
  for _, r in ipairs(raw or {}) do
    local name, icon, cast = ns.SpellInfo(r.spellId)
    local d = {
      spellId = r.spellId, itemId = r.itemId, skillId = r.skillId or skillId,
      difficulty = (r.difficulty and r.difficulty ~= "") and r.difficulty or "gray",
      craftable = r.craftable or 0, materials = {},
      spellName = name, display = name, spellIcon = icon, castTime = cast,
      resolved = false,
    }
    for _, m in ipairs(r.materials or {}) do
      d.materials[#d.materials + 1] = { itemId = m.itemId, required = m.required, available = m.available }
    end
    list[#list + 1] = d
  end
  return list
end

-- Fill name / real item icon / rarity / subclass / slot from the item that
-- the recipe creates. Needs the item in the client cache (see StartEnrich).
-- Returns true when the recipe became resolved during this call.
local function enrich(r)
  if r.resolved then return false end

  if (r.itemId or 0) <= 0 then
    -- enchantments etc.: no created item. The spell icon is the right one;
    -- the part before " - " ("Enchant Bracer - Assault") is the category.
    r.resolved = true
    local p = string.find(r.spellName, " - ", 1, true)
    if p and p > 1 then r.subclass = string.sub(r.spellName, 1, p - 1) end
    r.group = r.subclass or L.OTHER
    return true
  end

  local name, _, quality, _, _, itemType, itemSubType, _, equipLoc, tex = GetItemInfo(r.itemId)
  if not name then return false end

  r.resolved = true
  r.display = name
  r.itemIcon = tex
  r.quality = quality
  if itemSubType and itemSubType ~= "" then r.subclass = itemSubType else r.subclass = itemType end
  if equipLoc and equipLoc ~= "" then r.slot = _G[equipLoc] end
  r.group = r.slot or r.subclass or L.OTHER
  return true
end

local function qBucket(q)
  if not q then return nil end
  if q <= 1 then return 1 end
  if q >= 4 then return 4 end
  return q
end

local function groupRank(g)
  if g == L.GROUP_LOADING then return 2 end
  if g == L.OTHER then return 1 end
  return 0
end

local function byDifficultyThenName(a, b)
  local oa, ob = diffInfo(a.difficulty).order, diffInfo(b.difficulty).order
  if oa ~= ob then return oa < ob end
  if a.display ~= b.display then return a.display < b.display end
  return a.spellId < b.spellId
end

-- Flatten the filtered recipes into collapsible groups (like the original
-- WotLK trade skill window).
function Craft.BuildDisplay()
  local groups, order = {}, {}
  for _, r in ipairs(Craft.filtered) do
    local g = r.group or L.GROUP_LOADING
    if not groups[g] then groups[g] = {}; order[#order + 1] = g end
    table.insert(groups[g], r)
  end
  table.sort(order, function(a, b)
    local ra, rb = groupRank(a), groupRank(b)
    if ra ~= rb then return ra < rb end
    return lower(a) < lower(b)
  end)

  local searching = Craft.filters.text ~= ""
  local out = {}
  for _, g in ipairs(order) do
    local list = groups[g]
    table.sort(list, byDifficultyThenName)
    local key = tostring(Craft.skillId) .. ":" .. g
    local collapsed = (not searching) and Craft.collapsed[key] or false
    out[#out + 1] = { header = g, key = key, count = #list, collapsed = collapsed }
    if not collapsed then
      for _, r in ipairs(list) do out[#out + 1] = { recipe = r } end
    end
  end
  Craft.display = out
end

function Craft.ApplyFilters()
  local f = Craft.filters
  local text = lower(f.text)
  local out = {}
  for _, r in ipairs(Craft.recipes) do
    local ok = f.diff[r.difficulty] ~= false
    if ok and f.craftable and (r.craftable or 0) <= 0 then ok = false end
    if ok and text ~= "" and not string.find(lower(r.display), text, 1, true) then ok = false end
    if ok and f.sub ~= "" and r.subclass ~= f.sub then ok = false end
    if ok and f.slot ~= "" and r.slot ~= f.slot then ok = false end
    if ok then
      local b = qBucket(r.quality)
      if b and f.q[b] == false then ok = false end
    end
    if ok then out[#out + 1] = r end
  end
  Craft.filtered = out
  Craft.BuildDisplay()
end

function Craft.SetAllCollapsed(collapsed)
  local seen = {}
  for _, r in ipairs(Craft.filtered) do
    local g = r.group or L.GROUP_LOADING
    seen[tostring(Craft.skillId) .. ":" .. g] = true
  end
  for key in pairs(seen) do Craft.collapsed[key] = collapsed or nil end
  Craft.BuildDisplay()
end

-- distinct sub-categories and slots of the current profession
function Craft.GetFilterValues()
  local subs, slots, seenSub, seenSlot = {}, {}, {}, {}
  for _, r in ipairs(Craft.recipes) do
    if r.subclass and not seenSub[r.subclass] then seenSub[r.subclass] = true; subs[#subs + 1] = r.subclass end
    if r.slot and not seenSlot[r.slot] then seenSlot[r.slot] = true; slots[#slots + 1] = r.slot end
  end
  table.sort(subs, function(a, b) return lower(a) < lower(b) end)
  table.sort(slots, function(a, b) return lower(a) < lower(b) end)
  return subs, slots
end

local function reselect(spellId)
  Craft.selected = nil
  if spellId then
    for _, r in ipairs(Craft.recipes) do
      if r.spellId == spellId then Craft.selected = r break end
    end
  end
end

-- Item data comes from the client item cache, which is filled
-- asynchronously by the server: poll + prime a few items per tick.
function Craft.StartEnrich()
  Craft.enrichToken = (Craft.enrichToken or 0) + 1
  local token, ticks = Craft.enrichToken, 0
  local function tick()
    if token ~= Craft.enrichToken then return end
    ticks = ticks + 1
    local pending, changed, primed = 0, false, 0
    for _, r in ipairs(Craft.recipes) do
      if not r.resolved then
        if enrich(r) then
          changed = true
        else
          pending = pending + 1
          if primed < 30 and (r.primedAt or -99) <= ticks - 4 then
            r.primedAt = ticks
            primed = primed + 1
            ns.PrimeItem(r.itemId)
          end
        end
      end
    end
    if changed then
      Craft.filterListsDirty = true
      Craft.ApplyFilters()
      notify()
    end
    if pending > 0 and ticks < 30 then ns.After(0.6, tick) end
  end
  tick()
end

function Craft.ResetCategoryFilters()
  Craft.filters.sub = ""
  Craft.filters.slot = ""
  Craft.filterListsDirty = true
end

------------------------------------------------------------------------
-- Loading
------------------------------------------------------------------------
function Craft.LoadRecipes(bot, skillId, cb)
  Craft.loading = true
  Bridge.RequestRecipes(bot, skillId, function(recipes, err)
    if lower(Craft.bot or "") == lower(bot) and Craft.skillId == skillId then
      Craft.loading = false
      if recipes then
        local keep = Craft.selected and Craft.selected.spellId
        Craft.recipes = decorate(recipes, skillId)
        Craft.filterListsDirty = true
        Craft.StartEnrich()
        Craft.ApplyFilters()
        reselect(keep)
        Craft.loadError = nil
      else
        Craft.loadError = err
      end
      notify()
    end
    if cb then cb(recipes, err) end
  end)
end

-- skillId optional: keep the current one when still valid
function Craft.Open(bot, skillId)
  local botChanged = lower(Craft.bot or "") ~= lower(bot)
  Craft.bot = bot
  if botChanged then
    Craft.recipes, Craft.filtered, Craft.display, Craft.selected = {}, {}, {}, nil
    Craft.skillId = nil
    Craft.qty = 1
    Craft.ResetCategoryFilters()
  end

  local function chooseAndLoad(profs)
    if lower(Craft.bot or "") ~= lower(bot) then return end
    if not profs or #profs == 0 then notify() return end
    local wanted = skillId or Craft.skillId
    local found
    for _, p in ipairs(profs) do if p.skillId == wanted then found = p break end end
    if not found then
      for _, p in ipairs(profs) do if p.category == "profession" then found = p break end end
    end
    found = found or profs[1]
    Craft.SelectProfession(found.skillId)
  end

  local cached = Bridge.GetCachedProfessions(bot)
  if cached then chooseAndLoad(cached) end
  -- always refresh levels; it is a cheap request
  Bridge.RequestSkills(bot, function(profs)
    if profs then
      if not cached then chooseAndLoad(profs) else notify() end
    end
  end)
  notify()
end

function Craft.SelectProfession(skillId)
  if not Craft.bot then return end
  if Craft.skillId ~= skillId then
    Craft.recipes, Craft.filtered, Craft.display, Craft.selected = {}, {}, {}, nil
    Craft.qty = 1
    Craft.ResetCategoryFilters()
  end
  Craft.skillId = skillId
  local cachedRecipes = Bridge.GetCachedRecipes(Craft.bot, skillId)
  if cachedRecipes and #Craft.recipes == 0 then
    Craft.recipes = decorate(cachedRecipes, skillId)
    Craft.StartEnrich()
    Craft.ApplyFilters()
  end
  Craft.LoadRecipes(Craft.bot, skillId)
  notify()
end

function Craft.Refresh()
  if Craft.bot and Craft.skillId then
    Craft.LoadRecipes(Craft.bot, Craft.skillId)
    Bridge.RequestSkills(Craft.bot, function() notify() end)
  end
end

------------------------------------------------------------------------
-- Craft engine
------------------------------------------------------------------------
local function castSeconds(r) return (r.castTime or 0) end
local function stepDelay(r) return castSeconds(r) + MARGIN end

local function consumeLocal(r)
  for _, m in ipairs(r.materials) do
    m.available = math.max(0, m.available - m.required)
  end
  r.craftable = math.max(0, math.min((r.craftable or 0) - 1, materialsCraftable(r)))
end

local finishJob

local function step(job)
  if Craft.jobs[job.key] ~= job then return end
  if job.stopped then return finishJob(job, "STOPPED") end
  if job.done >= job.total then return finishJob(job, "DONE") end
  if (job.recipe.craftable or 0) <= 0 then return finishJob(job, "NO_MATERIALS") end

  Bridge.Craft(job.bot, job.skillId, job.recipe.spellId, job.recipe.itemId, function(result, reason)
    if Craft.jobs[job.key] ~= job then return end
    if result == "OK" then
      job.done = job.done + 1
      job.retries = 0
      job.lastOkAt = GetTime()
      consumeLocal(job.recipe)
      notify()
      job.timer = ns.After(stepDelay(job.recipe), function() step(job) end)
      return
    end
    if reason == "TARGET_REQUIRED" then return finishJob(job, "TARGET_REQUIRED") end
    if RETRY[reason] and job.retries < 4 and not job.stopped then
      job.retries = job.retries + 1
      job.timer = ns.After(reason == "RATE_LIMIT" and 2.2 or 1.5, function() step(job) end)
      return
    end
    finishJob(job, reason or "UNKNOWN")
  end)
end

finishJob = function(job, why)
  if Craft.jobs[job.key] ~= job then return end
  Craft.jobs[job.key] = nil
  ns.Cancel(job.timer)

  local function message(done)
    if why == "DONE" then return string.format(L.CRAFT_DONE, done, job.total)
    elseif why == "STOPPED" then return string.format(L.CRAFT_STOPPED, done, job.total)
    elseif why == "TARGET_REQUIRED" then return L.NEED_TARGET
    else return string.format(L.CRAFT_FAILED, ns.ReasonText(why), done, job.total) end
  end
  setStatus(job.bot, message(job.done))

  -- Wait until the last cast is over, then verify against the server.
  local wait = 0.8
  if job.lastOkAt then
    wait = math.max(0.8, job.lastOkAt + stepDelay(job.recipe) - GetTime())
  end
  ns.After(wait, function()
    local sameView = lower(Craft.bot or "") == job.key and Craft.skillId == job.skillId
    local function verify(recipes)
      if not recipes or not job.firstMat then return end
      for _, r in ipairs(recipes) do
        if r.spellId == job.spellId then
          for _, m in ipairs(r.materials or {}) do
            if m.itemId == job.firstMat.itemId and job.firstMat.required > 0 then
              local consumed = job.firstMat.available - m.available
              local real = math.max(0, math.floor(consumed / job.firstMat.required + 0.0001))
              if real > job.total then real = job.total end
              setStatus(job.bot, message(real))
              return
            end
          end
        end
      end
    end
    if sameView then
      Craft.LoadRecipes(job.bot, job.skillId, verify)
    else
      Bridge.RequestRecipes(job.bot, job.skillId, verify)
    end
    Bridge.RequestSkills(job.bot, function() notify() end)  -- skill level may have increased
  end)
  notify()
end

function Craft.StartCraft(r, qty)
  local bot = Craft.bot
  if not bot or not r then return end
  local key = lower(bot)
  if Craft.jobs[key] or Craft.buying[key] then return end
  if not r.spellId or r.spellId <= 0 then return end

  local possible = r.craftable or 0
  if possible <= 0 then return end
  qty = math.max(1, math.min(qty or 1, MAX_QTY))
  if qty > possible then qty = possible end

  local first = r.materials[1]
  local job = {
    bot = bot, key = key, skillId = Craft.skillId, spellId = r.spellId,
    recipe = r, total = qty, done = 0, retries = 0, stopped = false,
    firstMat = first and { itemId = first.itemId, required = first.required, available = first.available } or nil,
  }
  Craft.jobs[key] = job
  setStatus(bot, string.format(L.CRAFTING_PROGRESS, 0, qty))
  step(job)
end

function Craft.StopCraft()
  local bot = Craft.bot
  if not bot then return end
  local job = Craft.jobs[lower(bot)]
  if not job or job.stopped then return end
  job.stopped = true
  ns.Cancel(job.timer)
  setStatus(bot, L.CRAFT_WAIT_STOP)
  -- let the current cast end before reporting
  local wait = 0.2
  if job.lastOkAt then wait = math.max(0.2, job.lastOkAt + stepDelay(job.recipe) - GetTime()) end
  job.timer = ns.After(wait, function() step(job) end)
end

------------------------------------------------------------------------
-- Buy missing reagents ("acheter" of MultiBot, scaled to the quantity)
------------------------------------------------------------------------
function Craft.MissingFor(r, qty)
  local needs = {}
  for _, m in ipairs(r.materials) do
    local miss = m.required * qty - m.available
    if miss > 0 then needs[#needs + 1] = { itemId = m.itemId, count = miss } end
  end
  return needs
end

function Craft.BuyMissing(r, qty)
  local bot = Craft.bot
  if not bot or not r then return end
  local key = lower(bot)
  if Craft.jobs[key] or Craft.buying[key] then return end

  -- split any need > 1000 (server limit per request)
  local queue = {}
  for _, n in ipairs(Craft.MissingFor(r, qty)) do
    local left = n.count
    while left > 0 do
      local c = math.min(left, 1000)
      queue[#queue + 1] = { itemId = n.itemId, count = c }
      left = left - c
    end
  end
  if #queue == 0 then setStatus(bot, L.BUY_NOTHING) return end

  Craft.buying[key] = true
  setStatus(bot, L.BUY_PENDING)
  local lines, i = {}, 0
  local skillId = Craft.skillId

  local function done()
    Craft.buying[key] = nil
    setStatus(bot, table.concat(lines, "\n"))
    ns.After(0.8, function()
      if lower(Craft.bot or "") == key and Craft.skillId == skillId then
        Craft.LoadRecipes(bot, skillId)
      end
    end)
  end

  local function nextBuy()
    i = i + 1
    local n = queue[i]
    if not n then return done() end
    local itemName = (ns.ItemInfo(n.itemId))
    Bridge.Buy(bot, n.itemId, n.count, function(result, reason, moved)
      if moved > 0 then
        local line = "|cff40ff40" .. string.format(L.BUY_OK, moved, itemName) .. "|r"
        if moved < n.count and reason and reason ~= "" then
          line = line .. " |cffffaa33(" .. ns.ReasonText(reason) .. ")|r"
        end
        lines[#lines + 1] = line
      else
        lines[#lines + 1] = "|cffff6060" .. itemName .. ": " .. ns.ReasonText(reason) .. "|r"
      end
      ns.After(0.3, nextBuy)
    end)
  end
  nextBuy()
end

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
  view.search = CreateFrame("EditBox", "MBCrafterSearchBox", view, "InputBoxTemplate")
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

  view.onlyCraftable = CreateFrame("CheckButton", "MBCrafterOnlyCraftable", view, "UICheckButtonTemplate")
  ns.Size(view.onlyCraftable, 22, 22)
  view.onlyCraftable:SetPoint("LEFT", view.search, "RIGHT", 4, 0)
  _G["MBCrafterOnlyCraftableText"]:SetText(L.ONLY_CRAFTABLE)
  _G["MBCrafterOnlyCraftableText"]:SetFontObject(GameFontHighlightSmall)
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
  local function allItems(list)
    local items = { { text = L.ALL, value = "" } }
    for _, v in ipairs(list) do items[#items + 1] = { text = v, value = v } end
    return items
  end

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

  ---------------------------------------------------------------- left: list
  local listBox = CreateFrame("Frame", nil, view)
  listBox:SetPoint("TOPLEFT", view, "TOPLEFT", 4, -144)
  listBox:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 4, 4)
  listBox:SetWidth(LEFT_W)
  backdrop(listBox, 0.55)
  view.listBox = listBox

  local scroll = CreateFrame("ScrollFrame", "MBCrafterRecipeScroll", listBox, "FauxScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
  scroll:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -26, 4)
  scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, function() view:RenderList() end)
  end)
  view.scroll = scroll

  view.listEmpty = listBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.listEmpty:SetPoint("CENTER", listBox, "CENTER", -10, 0)

  view.rows = {}
  for i = 1, LIST_ROWS do
    local row = CreateFrame("Button", nil, listBox)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 6, -4 - (i - 1) * ROW_H)
    row:SetPoint("RIGHT", listBox, "RIGHT", -28, 0)
    local sel = row:CreateTexture(nil, "BACKGROUND")
    sel:SetAllPoints()
    sel:SetTexture(0.2, 0.5, 1.0, 0.30)
    sel:Hide()
    row.sel = sel
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(1, 1, 1, 0.08)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    ns.Size(row.icon, 16, 16)
    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.count:SetJustifyH("RIGHT")
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.text:SetJustifyH("LEFT")
    row:SetScript("OnClick", function(self)
      local e = self.entry
      if not e then return end
      if e.header then
        Craft.collapsed[e.key] = (not e.collapsed) or nil
        Craft.BuildDisplay()
        view:RenderList()
      elseif e.recipe then
        Craft.selected = e.recipe
        Craft.qty = 1
        view:Update()
      end
    end)
    row:SetScript("OnEnter", function(self)
      local e = self.entry
      if e and e.recipe then showRecipeTooltip(self, e.recipe) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:Hide()
    view.rows[i] = row
  end

  ---------------------------------------------------------------- right: detail
  local pane = CreateFrame("Frame", nil, view)
  pane:SetPoint("TOPLEFT", view, "TOPLEFT", LEFT_W + 12, -62)
  pane:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -4, 4)
  backdrop(pane, 0.55)
  view.pane = pane

  view.hint = pane:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  view.hint:SetPoint("CENTER", pane, "CENTER", 0, 0)
  view.hint:SetText(L.SELECT_RECIPE)

  local d = CreateFrame("Frame", nil, pane)
  d:SetAllPoints()
  view.detail = d

  d.icon = d:CreateTexture(nil, "ARTWORK")
  ns.Size(d.icon, 44, 44)
  d.icon:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -10)
  d.iconBtn = CreateFrame("Button", nil, d)
  d.iconBtn:SetAllPoints(d.icon)
  d.iconBtn:SetScript("OnEnter", function(self)
    if Craft.selected then showRecipeTooltip(self, Craft.selected) end
  end)
  d.iconBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  d.name = d:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 8, -2)
  d.name:SetPoint("RIGHT", d, "RIGHT", -8, 0)
  d.name:SetJustifyH("LEFT")

  d.diff = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  d.diff:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -4)
  d.diff:SetJustifyH("LEFT")

  d.cat = d:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  d.cat:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -62)
  d.cat:SetJustifyH("LEFT")

  d.cast = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.cast:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -76)
  d.cast:SetJustifyH("LEFT")

  d.est = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.est:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -90)
  d.est:SetJustifyH("LEFT")

  d.reagentsTitle = d:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  d.reagentsTitle:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -108)
  d.reagentsTitle:SetText(L.REAGENTS)

  d.craftable = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.craftable:SetPoint("TOPRIGHT", d, "TOPRIGHT", -10, -110)
  d.craftable:SetJustifyH("RIGHT")

  d.reagents = {}
  for i = 1, MAX_REAGENT_ROWS do
    local rr = CreateFrame("Button", nil, d)
    rr:SetHeight(17)
    rr:SetPoint("TOPLEFT", d, "TOPLEFT", 10, -125 - (i - 1) * 18)
    rr:SetPoint("RIGHT", d, "RIGHT", -10, 0)
    rr.icon = rr:CreateTexture(nil, "ARTWORK")
    ns.Size(rr.icon, 16, 16)
    rr.icon:SetPoint("LEFT", rr, "LEFT", 0, 0)
    rr.have = rr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rr.have:SetPoint("RIGHT", rr, "RIGHT", 0, 0)
    rr.have:SetWidth(70)
    rr.have:SetJustifyH("RIGHT")
    rr.text = rr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    rr.text:SetPoint("LEFT", rr.icon, "RIGHT", 6, 0)
    rr.text:SetPoint("RIGHT", rr.have, "LEFT", -4, 0)
    rr.text:SetJustifyH("LEFT")
    rr:SetScript("OnEnter", function(self)
      if not self.itemId then return end
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetHyperlink("item:" .. self.itemId)
      GameTooltip:Show()
    end)
    rr:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rr:Hide()
    d.reagents[i] = rr
  end

  -- quantity row
  d.qtyLabel = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  d.qtyLabel:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 118)
  d.qtyLabel:SetText(L.QTY)

  d.minus = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.minus, 24, 22)
  d.minus:SetPoint("LEFT", d.qtyLabel, "RIGHT", 10, 0)
  d.minus:SetText("-")
  d.qtyBox = CreateFrame("EditBox", "MBCrafterQtyBox", d, "InputBoxTemplate")
  ns.Size(d.qtyBox, 46, 20)
  d.qtyBox:SetPoint("LEFT", d.minus, "RIGHT", 8, 0)
  d.qtyBox:SetAutoFocus(false)
  d.qtyBox:SetNumeric(true)
  d.qtyBox:SetMaxLetters(3)
  d.qtyBox:SetJustifyH("CENTER")
  d.plus = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.plus, 24, 22)
  d.plus:SetPoint("LEFT", d.qtyBox, "RIGHT", 4, 0)
  d.plus:SetText("+")
  d.max = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.max, 50, 22)
  d.max:SetPoint("LEFT", d.plus, "RIGHT", 6, 0)
  d.max:SetText(L.MAX)

  local function setQty(n)
    n = math.max(1, math.min(tonumber(n) or 1, MAX_QTY))
    Craft.qty = n
    view:Update()
  end
  d.minus:SetScript("OnClick", function() setQty(Craft.qty - 1) end)
  d.plus:SetScript("OnClick", function() setQty(Craft.qty + 1) end)
  d.max:SetScript("OnClick", function()
    local r = Craft.selected
    if r then setQty(math.max(1, r.craftable or 1)) end
  end)
  d.qtyBox:SetScript("OnEnterPressed", function(self)
    setQty(tonumber(self:GetText()) or 1)
    self:ClearFocus()
  end)
  d.qtyBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  d.qtyBox:SetScript("OnEditFocusLost", function(self)
    local n = tonumber(self:GetText()) or 1
    if n ~= Craft.qty then setQty(n) end
  end)

  -- action buttons
  d.craftBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.craftBtn, 104, 24)
  d.craftBtn:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 88)
  d.craftBtn:SetScript("OnClick", function()
    if Craft.selected then Craft.StartCraft(Craft.selected, Craft.qty) end
  end)

  d.allBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.allBtn, 104, 24)
  d.allBtn:SetPoint("LEFT", d.craftBtn, "RIGHT", 6, 0)
  d.allBtn:SetText(L.CRAFT_ALL)
  d.allBtn:SetScript("OnClick", function()
    local r = Craft.selected
    if r then Craft.StartCraft(r, r.craftable or 1) end
  end)

  d.stopBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.stopBtn, 70, 24)
  d.stopBtn:SetPoint("LEFT", d.allBtn, "RIGHT", 6, 0)
  d.stopBtn:SetText(L.STOP)
  d.stopBtn:SetScript("OnClick", function() Craft.StopCraft() end)

  d.buyBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  ns.Size(d.buyBtn, 150, 24)
  d.buyBtn:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 60)
  d.buyBtn:SetText(L.BUY_MISSING)
  d.buyBtn:SetScript("OnClick", function()
    if Craft.selected then Craft.BuyMissing(Craft.selected, Craft.qty) end
  end)
  d.buyBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(L.BUY_MISSING, 1, 1, 1)
    GameTooltip:AddLine(L.BUY_TIP, 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  d.buyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  d.progress = CreateFrame("StatusBar", nil, d)
  d.progress:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  d.progress:SetStatusBarColor(0.9, 0.7, 0.1)
  d.progress:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 10, 40)
  d.progress:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -10, 40)
  d.progress:SetHeight(14)
  d.progress:SetMinMaxValues(0, 1)
  d.progress:SetValue(0)
  local pbg = d.progress:CreateTexture(nil, "BACKGROUND")
  pbg:SetAllPoints()
  pbg:SetTexture(0, 0, 0, 0.6)
  d.progressText = d.progress:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.progressText:SetPoint("CENTER")

  d.status = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.status:SetPoint("TOPLEFT", d.progress, "BOTTOMLEFT", 0, -3)
  d.status:SetPoint("RIGHT", d, "RIGHT", -10, 0)
  d.status:SetJustifyH("LEFT")
  d.status:SetJustifyV("TOP")
  d.status:SetHeight(34)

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
    dd.diff:SetText(L["DIFF_" .. r.difficulty] or "")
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

    local busy = job ~= nil or Craft.buying[key]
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
      dd.progress:SetMinMaxValues(0, math.max(1, job.total))
      dd.progress:SetValue(job.done)
      dd.progressText:SetText(string.format(L.CRAFTING_PROGRESS, job.done, job.total))
    else
      dd.progress:SetMinMaxValues(0, 1)
      dd.progress:SetValue(0)
      dd.progressText:SetText("")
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

  view:SetScript("OnShow", function(self) self:Update() end)
  return view
end
