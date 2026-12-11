------------------------------------------------------------------------
-- MB_Companion - Core
-- Namespace, localisation, timers, saved variables, helpers.
-- NOTE: WoW 3.3.5a does not pass a private namespace table to addons,
-- so everything lives in the global table MB_Companion.
------------------------------------------------------------------------
MB_Companion = MB_Companion or {}
local ns = MB_Companion
ns.version = "0.8.1"

------------------------------------------------------------------------
-- Localisation: strings live in Locales/*.lua (AceLocale-3.0).
-- L.KEY returns the text for the client language, falling back to enUS.
------------------------------------------------------------------------
local L = LibStub("AceLocale-3.0"):GetLocale("MB_Companion")
ns.L = L

-- Optional lookup for keys built at runtime ("R_"..reason, "DIFF_"..colour):
-- never raises, even for values the addon does not know about.
function ns.T(key, fallback)
  return rawget(L, key) or fallback
end

function ns.ReasonText(reason)
  reason = tostring(reason or "")
  local key = "R_" .. reason
  local text = ns.T(key)
  if text then return text end
  if reason == "" then return L.R_UNKNOWN end
  return L.R_UNKNOWN .. " (" .. reason .. ")"
end

------------------------------------------------------------------------
-- Small utilities
------------------------------------------------------------------------
function ns.lower(s) return string.lower(tostring(s or "")) end

function ns.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffMB Companion|r: " .. tostring(msg))
end

function ns.FormatDuration(sec)
  sec = math.max(0, math.floor((sec or 0) + 0.5))
  if sec < 60 then return sec .. "s" end
  return string.format("%dm%02ds", math.floor(sec / 60), sec % 60)
end

-- Skill-up colours returned by the bridge: orange / yellow / green / gray
ns.DIFF = {
  orange = { r = 1.00, g = 0.50, b = 0.25, order = 1 },
  yellow = { r = 1.00, g = 1.00, b = 0.00, order = 2 },
  green  = { r = 0.25, g = 0.75, b = 0.25, order = 3 },
  gray   = { r = 0.50, g = 0.50, b = 0.50, order = 4 },
}
ns.DIFF_ORDER = { "orange", "yellow", "green", "gray" }

function ns.ColorHex(c)
  return string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

------------------------------------------------------------------------
-- Timers (3.3.5a has no C_Timer)
------------------------------------------------------------------------
local timers = {}
local timerFrame = CreateFrame("Frame")
timerFrame:Hide()
timerFrame:SetScript("OnUpdate", function(self)
  local now = GetTime()
  for i = #timers, 1, -1 do
    local t = timers[i]
    if t then
      if t.cancelled then
        table.remove(timers, i)
      elseif now >= t.at then
        table.remove(timers, i)
        local ok, err = pcall(t.fn)
        if not ok then geterrorhandler()(err) end
      end
    end
  end
  if #timers == 0 then self:Hide() end
end)

function ns.After(delay, fn)
  local t = { at = GetTime() + (delay or 0), fn = fn }
  timers[#timers + 1] = t
  timerFrame:Show()
  return t
end

function ns.Cancel(t)
  if t then t.cancelled = true end
end

------------------------------------------------------------------------
-- Saved variables
------------------------------------------------------------------------
local DB_VERSION = 1
local defaults = {
  dbVersion = DB_VERSION,
  button = { point = "CENTER", x = 0, y = -180, shown = true, locked = false },
  window = { point = "CENTER", x = 0, y = 20 },
  inv = { separate = false, hidden = { ["KEYRING:255"] = true } },  -- inventory tab
  layout = "auto",        -- auto | party | raid
  showUnverified = true,  -- show members that could not be verified as bots
  sounds = true,          -- interface sound effects (Sound.lua)
}

local function merge(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} end
      merge(dst[k], v)
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
end

local function deepcopy(v)
  if type(v) ~= "table" then return v end
  local c = {}
  for k, x in pairs(v) do c[k] = deepcopy(x) end
  return c
end

function ns.InitDB()
  MB_CompanionDB = MB_CompanionDB or {}
  -- The addon used to be called MBCrafter (saved variable MBCrafterDB): take those settings over
  -- once, only when there are no settings under the new name yet. The old table is left alone.
  if next(MB_CompanionDB) == nil and type(MBCrafterDB) == "table" and next(MBCrafterDB) ~= nil then
    MB_CompanionDB = deepcopy(MBCrafterDB)
  end
  merge(MB_CompanionDB, defaults)
  -- future saved-variable migrations go here, keyed on db.dbVersion
  MB_CompanionDB.dbVersion = DB_VERSION
  ns.db = MB_CompanionDB
end

function ns.ResetDB()
  MB_CompanionDB = {}
  merge(MB_CompanionDB, defaults)
  ns.db = MB_CompanionDB
end

------------------------------------------------------------------------
-- Item / spell info helpers with cache priming
------------------------------------------------------------------------
local scanTip
local missingItems = false

-- Ask the server for an item that is not in the client cache yet.
function ns.PrimeItem(itemId)
  itemId = tonumber(itemId) or 0
  if itemId <= 0 then return end
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "MB_CompanionScanTip", nil, "GameTooltipTemplate")
  end
  scanTip:SetOwner(UIParent, "ANCHOR_NONE")
  scanTip:SetHyperlink("item:" .. itemId)
end

function ns.ItemInfo(itemId)
  itemId = tonumber(itemId) or 0
  if itemId <= 0 then return nil end
  local name, _, quality, _, _, _, _, _, _, icon = GetItemInfo(itemId)
  if not name then
    ns.PrimeItem(itemId)
    missingItems = true
    return "item:" .. itemId, "Interface\\Icons\\INV_Misc_QuestionMark", 1, false
  end
  return name, icon, quality or 1, true
end

function ns.ConsumeMissingItems()
  local m = missingItems
  missingItems = false
  return m
end

function ns.SpellInfo(spellId)
  spellId = tonumber(spellId) or 0
  if spellId <= 0 then return "?", "Interface\\Icons\\INV_Misc_QuestionMark", 0 end
  local name, _, icon, _, _, _, castTime = GetSpellInfo(spellId)
  return name or ("spell:" .. spellId),
         icon or "Interface\\Icons\\INV_Misc_QuestionMark",
         (castTime or 0) / 1000
end

------------------------------------------------------------------------
-- Profession icons (WotLK skill line ids)
------------------------------------------------------------------------
local PROF_ICONS = {
  [171] = "Interface\\Icons\\Trade_Alchemy",
  [164] = "Interface\\Icons\\Trade_BlackSmithing",
  [333] = "Interface\\Icons\\Trade_Engraving",
  [202] = "Interface\\Icons\\Trade_Engineering",
  [182] = "Interface\\Icons\\Trade_Herbalism",
  [773] = "Interface\\Icons\\INV_Inscription_Tradeskill01",
  [755] = "Interface\\Icons\\INV_Misc_Gem_01",
  [165] = "Interface\\Icons\\Trade_LeatherWorking",
  [186] = "Interface\\Icons\\Trade_Mining",
  [393] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
  [197] = "Interface\\Icons\\Trade_Tailoring",
  [185] = "Interface\\Icons\\INV_Misc_Food_15",
  [129] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
  [356] = "Interface\\Icons\\Trade_Fishing",
}

function ns.ProfIcon(skillId)
  return PROF_ICONS[tonumber(skillId) or 0] or "Interface\\Icons\\INV_Misc_QuestionMark"
end

------------------------------------------------------------------------
-- 3.3.5a-safe widget helpers (SetSize / SetShown / SetEnabled are not
-- reliably available on every widget type in this client version)
------------------------------------------------------------------------
function ns.Size(obj, w, h)
  obj:SetWidth(w)
  obj:SetHeight(h)
end

function ns.SetShown(obj, shown)
  if shown then obj:Show() else obj:Hide() end
end

function ns.SetEnabled(btn, enabled)
  if enabled then btn:Enable() else btn:Disable() end
end

------------------------------------------------------------------------
-- Money, WoW style: "12 [gold] 34 [silver] 56 [copper]" (zero parts hidden
-- like the stock money frame)
------------------------------------------------------------------------
function ns.FormatMoney(gold, silver, copper)
  gold, silver, copper = tonumber(gold) or 0, tonumber(silver) or 0, tonumber(copper) or 0
  local parts = {}
  if gold > 0 then parts[#parts + 1] = gold .. "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t" end
  if gold > 0 or silver > 0 then parts[#parts + 1] = silver .. "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t" end
  parts[#parts + 1] = copper .. "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"
  return table.concat(parts, " ")
end
