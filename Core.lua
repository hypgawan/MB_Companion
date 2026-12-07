------------------------------------------------------------------------
-- MBCrafter - Core
-- Namespace, localisation, timers, saved variables, helpers.
-- NOTE: WoW 3.3.5a does not pass a private namespace table to addons,
-- so everything lives in the global table MBCrafter.
------------------------------------------------------------------------
MBCrafter = MBCrafter or {}
local ns = MBCrafter
ns.version = "0.1.0"

------------------------------------------------------------------------
-- Localisation (enUS base, frFR override)
------------------------------------------------------------------------
local L = {}
ns.L = L
setmetatable(L, { __index = function(_, k) return k end })

local en = {
  TITLE = "MBCrafter - Bot crafting",
  TAB_GROUP = "Group",
  TAB_CRAFT = "Crafting",
  TAB_CRAFT_DISABLED = "Select a bot first.",
  BUTTON_TIP = "MBCrafter",
  BUTTON_TIP_1 = "Left click: open / close",
  BUTTON_TIP_2 = "Drag: move this button",
  BUTTON_TIP_3 = "Right click: lock / unlock",
  NO_BRIDGE = "MultiBot (Chatless) with mod-multibot-bridge is required.",
  NO_BOTS = "No bot in your group.",
  CHECKING = "Checking group members...",
  UNVERIFIED = "Bridge unavailable: human players cannot be filtered out.",
  LAYOUT_AUTO = "Layout: auto",
  LAYOUT_PARTY = "Layout: detailed",
  LAYOUT_RAID = "Layout: compact",
  LEVEL = "Lvl %d",
  OFFLINE = "Offline",
  DEAD = "Dead",
  NO_PROF = "No profession data yet...",
  SELECTED_BOT = "Bot: %s",
  PROFESSIONS = "Professions",
  LOADING = "Loading...",
  NO_RECIPES = "No recipe for this profession.",
  SEARCH = "Search...",
  ONLY_CRAFTABLE = "Craftable only",
  REFRESH = "Refresh",
  SKILL = "Skill",
  REAGENTS = "Reagents",
  CAST_TIME = "Cast time: %s",
  CAST_INSTANT = "instant",
  EST_DURATION = "Estimated duration: %s",
  QTY = "Quantity",
  CRAFT = "Create",
  CRAFT_N = "Create %d",
  CRAFT_ALL = "Create all",
  MAX = "Max",
  STOP = "Stop",
  BUY_MISSING = "Buy missing",
  BUY_TIP = "Ask the bot to buy the missing reagents (for the chosen quantity) from a nearby vendor.",
  CRAFTING_PROGRESS = "Crafting %d/%d...",
  CRAFT_DONE = "Done: %d/%d crafted.",
  CRAFT_STOPPED = "Stopped: %d/%d crafted.",
  CRAFT_FAILED = "Stopped (%s): %d/%d crafted.",
  CRAFT_WAIT_STOP = "Stopping after the current cast...",
  NEED_TARGET = "This recipe needs an item target; use MultiBot for it.",
  BUY_PENDING = "Buying...",
  BUY_OK = "Bought %d x %s",
  BUY_FAIL = "%s: %s",
  BUY_NOTHING = "Nothing to buy.",
  CRAFTABLE = "Craftable: %d",
  DIFF_orange = "Optimal: skill-up guaranteed",
  DIFF_yellow = "Medium: skill-up likely",
  DIFF_green = "Easy: skill-up unlikely",
  DIFF_gray = "Trivial: no skill-up",
  SELECT_RECIPE = "Select a recipe.",
  ALL = "All",
  OTHER = "Other",
  GROUP_LOADING = "...",
  SUBCLASS = "Subcategory",
  SLOT = "Slot",
  EXPAND_ALL = "Expand all",
  COLLAPSE_ALL = "Collapse all",
  RARITY_TIP = "Show / hide this rarity",
  RESOLVED_HUMAN = "Not a controllable bot",
  CMD_HELP = "/mbc [toggle|button|reset|layout auto|party|raid|unverified on|off]",
  MOVING = "The bot must stop moving.",
  -- reasons
  R_NO_BOT = "Bot not found.",
  R_NO_AI = "Bot AI unavailable.",
  R_BAD_REQUEST = "Invalid request.",
  R_UNKNOWN_RECIPE = "Recipe not known by this bot.",
  R_SKILL_MISMATCH = "Recipe does not match this profession.",
  R_BAD_RECIPE = "Invalid recipe.",
  R_ITEM_MISMATCH = "Recipe result mismatch.",
  R_NO_MATERIALS = "Missing materials.",
  R_REQUIRES_SPELL_FOCUS = "Crafting station not found nearby (forge, anvil, fire...).",
  R_REQUIRES_AREA = "Cannot craft here.",
  R_MISSING_TOOLS = "Required tool missing.",
  R_MOVING = "The bot must stop moving.",
  R_NOT_STANDING = "The bot had to stand up.",
  R_NOT_READY = "Recipe not ready.",
  R_OUT_OF_RANGE = "Out of range.",
  R_TRY_AGAIN = "Try again.",
  R_IN_FLIGHT = "Cannot craft while flying.",
  R_LOST_CONTROL = "The bot cannot act right now.",
  R_CHANNELING = "The bot is channeling a spell.",
  R_RATE_LIMIT = "Too many requests.",
  R_REPLAY = "Duplicate request.",
  R_TIMEOUT = "Server did not answer.",
  R_SEND_FAILED = "Could not reach the bridge.",
  R_BUSY = "Already running.",
  R_NO_BRIDGE = "Bridge unavailable.",
  R_FORBIDDEN = "You cannot control this bot.",
  R_VENDOR_NOT_FOUND = "No vendor nearby.",
  R_VENDOR_DOES_NOT_SELL_ITEM = "The nearby vendor does not sell it.",
  R_NOT_ENOUGH_MONEY = "Not enough money.",
  R_BUY_FAILED = "Purchase failed.",
  R_VENDOR_REQUIRES_SPECIAL_CURRENCY = "Needs a special currency.",
  R_ITEM_NOT_FOUND = "Unknown item.",
  R_UNKNOWN = "Unknown error.",
}
for k, v in pairs(en) do L[k] = v end

if GetLocale() == "frFR" then
  local fr = {
    TITLE = "MBCrafter - Artisanat des bots",
    TAB_GROUP = "Groupe",
    TAB_CRAFT = "Artisanat",
    TAB_CRAFT_DISABLED = "Sélectionnez d'abord un bot.",
    BUTTON_TIP_1 = "Clic gauche : ouvrir / fermer",
    BUTTON_TIP_2 = "Glisser : déplacer ce bouton",
    BUTTON_TIP_3 = "Clic droit : verrouiller / deverrouiller",
    NO_BRIDGE = "MultiBot (Chatless) avec mod-multibot-bridge est requis.",
    NO_BOTS = "Aucun bot dans votre groupe.",
    CHECKING = "Vérification des membres du groupe...",
    UNVERIFIED = "Bridge indisponible : impossible d'exclure les joueurs humains.",
    LAYOUT_AUTO = "Mise en forme : auto",
    LAYOUT_PARTY = "Mise en forme : détaillée",
    LAYOUT_RAID = "Mise en forme : compacte",
    LEVEL = "Niv. %d",
    OFFLINE = "Hors ligne",
    DEAD = "Mort",
    NO_PROF = "Pas encore de données de métiers...",
    SELECTED_BOT = "Bot : %s",
    PROFESSIONS = "Métiers",
    LOADING = "Chargement...",
    NO_RECIPES = "Aucune recette pour ce métier.",
    SEARCH = "Rechercher...",
    REFRESH = "Actualiser",
    SKILL = "Compétence",
    REAGENTS = "Composants",
    CAST_TIME = "Temps d'incantation : %s",
    CAST_INSTANT = "instantané",
    EST_DURATION = "Durée estimée : %s",
    QTY = "Quantité",
    CRAFT = "Créer",
    CRAFT_N = "Créer %d",
    CRAFT_ALL = "Tout créer",
    MAX = "Max",
    STOP = "Arrêter",
    BUY_MISSING = "Achetér manquants",
    BUY_TIP = "Demande au bot d'acheter les composants manquants (pour la quantité choisie) au PNJ à proximité.",
    CRAFTING_PROGRESS = "Fabrication %d/%d...",
    CRAFT_DONE = "Terminé : %d/%d fabriqués.",
    CRAFT_STOPPED = "Arrêté : %d/%d fabriqués.",
    CRAFT_FAILED = "Arrêté (%s) : %d/%d fabriqués.",
    CRAFT_WAIT_STOP = "Arrêt après l'incantation en cours...",
    NEED_TARGET = "Cette recette demande un objet cible ; utilisez MultiBot pour celle-ci.",
    BUY_PENDING = "Achat en cours...",
    BUY_OK = "Acheté %d x %s",
    BUY_NOTHING = "Rien à acheter.",
    CRAFTABLE = "Fabricable : %d",
    DIFF_orange = "Optimal : gain de compétence garanti",
    DIFF_yellow = "Moyen : gain de compétence probable",
    DIFF_green = "Facile : gain de compétence peu probable",
    DIFF_gray = "Trivial : aucun gain de compétence",
    SELECT_RECIPE = "Sélectionnez une recette.",
    ALL = "Toutes",
    OTHER = "Autre",
    SUBCLASS = "Sous-catégorie",
    SLOT = "Emplacement",
    EXPAND_ALL = "Tout développer",
    COLLAPSE_ALL = "Tout réduire",
    RARITY_TIP = "Afficher / masquer cette rareté",
    ONLY_CRAFTABLE = "Fabricables",
    RESOLVED_HUMAN = "Pas un bot contrôlable",
    MOVING = "Le bot doit s'arreter de bouger.",
    R_NO_BOT = "Bot introuvable.",
    R_NO_AI = "IA du bot indisponible.",
    R_BAD_REQUEST = "Requête invalide.",
    R_UNKNOWN_RECIPE = "Recette inconnue de ce bot.",
    R_SKILL_MISMATCH = "La recette ne correspond pas a ce métier.",
    R_BAD_RECIPE = "Recette invalide.",
    R_ITEM_MISMATCH = "Résultat de recette incohérent.",
    R_NO_MATERIALS = "Composants manquants.",
    R_REQUIRES_SPELL_FOCUS = "Station d'artisanat introuvable (forge, enclume, feu...).",
    R_REQUIRES_AREA = "Impossible de fabriquer ici.",
    R_MISSING_TOOLS = "Outil requis manquant.",
    R_MOVING = "Le bot doit s'arreter de bouger.",
    R_NOT_STANDING = "Le bot a dû se relever.",
    R_NOT_READY = "Recette pas prête.",
    R_OUT_OF_RANGE = "Hors de portée.",
    R_TRY_AGAIN = "Réessayez.",
    R_IN_FLIGHT = "Impossible de fabriquer en vol.",
    R_LOST_CONTROL = "Le bot ne peut pas agir maintenant.",
    R_CHANNELING = "Le bot canalise déjà un sort.",
    R_RATE_LIMIT = "Trop de requetes.",
    R_REPLAY = "Requête en double.",
    R_TIMEOUT = "Le serveur n'a pas répondu.",
    R_SEND_FAILED = "Bridge injoignable.",
    R_BUSY = "Déjà en cours.",
    R_NO_BRIDGE = "Bridge indisponible.",
    R_FORBIDDEN = "Vous ne contrôlez pas ce bot.",
    R_VENDOR_NOT_FOUND = "Aucun marchand à proximité.",
    R_VENDOR_DOES_NOT_SELL_ITEM = "Le marchand proche ne le vend pas.",
    R_NOT_ENOUGH_MONEY = "Pas assez d'argent.",
    R_BUY_FAILED = "Achat impossible.",
    R_VENDOR_REQUIRES_SPECIAL_CURRENCY = "Nécessite une monnaie spéciale.",
    R_ITEM_NOT_FOUND = "Objet inconnu.",
    R_UNKNOWN = "Erreur inconnue.",
  }
  for k, v in pairs(fr) do L[k] = v end
end

function ns.ReasonText(reason)
  reason = tostring(reason or "")
  local key = "R_" .. reason
  local text = rawget(L, key)
  if text then return text end
  if reason == "" then return L.R_UNKNOWN end
  return L.R_UNKNOWN .. " (" .. reason .. ")"
end

------------------------------------------------------------------------
-- Small utilities
------------------------------------------------------------------------
function ns.lower(s) return string.lower(tostring(s or "")) end

function ns.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffMBCrafter|r: " .. tostring(msg))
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
local defaults = {
  button = { point = "CENTER", x = 0, y = -180, shown = true, locked = false },
  window = { point = "CENTER", x = 0, y = 20 },
  layout = "auto",        -- auto | party | raid
  showUnverified = true,  -- show members that could not be verified as bots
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

function ns.InitDB()
  MBCrafterDB = MBCrafterDB or {}
  merge(MBCrafterDB, defaults)
  ns.db = MBCrafterDB
end

function ns.ResetDB()
  MBCrafterDB = {}
  merge(MBCrafterDB, defaults)
  ns.db = MBCrafterDB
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
    scanTip = CreateFrame("GameTooltip", "MBCrafterScanTip", nil, "GameTooltipTemplate")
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
