------------------------------------------------------------------------
-- MB_Companion - Equipment (data + operations)
--   * what the bot wears is READ by the client's inspection (MultiBot.RequestUnitInspection, then
--     GetInventoryItemLink): the bot must be in the group and within inspect range.
--     The bridge cannot list equipped items (its exact snapshot only holds the bags).
--   * equip / unequip go through the bridge (ITEM_EQUIP / ITEM_UNEQUIP). ITEM_EQUIP auto-equips:
--     the SERVER chooses the destination slot among the valid ones (ring 1 or 2, trinket, weapon).
--   * ammo is not supported by ITEM_EQUIP: it is sent as the playerbots chat command
--     "e <item link>" (a whisper), exactly like the old MultiBot chat route.
-- The window is in EquipmentView.lua.
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Inv = ns.Inventory
local Roster = ns.Roster
local lower = ns.lower

local Eq = {}
ns.Equipment = Eq

-- a refused action: say why in the status line, and make the error sound
local function refuse(text)
  Inv.SetStatus(text)
  ns.Sound.Play("error")
end
Eq.open = false
Eq.state = {}          -- [lower(bot)] = { items = { [clientSlot] = { itemId =, link = } }, reachable =, read =, ammo = }

-- Client slot ids (GetInventorySlotInfo). Server slot = client slot - 1; ammo is client slot 0 and
-- has no server equipment slot. col/row place the slot on the paper doll like the original window.
Eq.SLOTS = {
  { id = 1,  api = "HeadSlot",          text = "HEADSLOT",          art = "Head",          col = "left",   row = 1 },
  { id = 2,  api = "NeckSlot",          text = "NECKSLOT",          art = "Neck",          col = "left",   row = 2 },
  { id = 3,  api = "ShoulderSlot",      text = "SHOULDERSLOT",      art = "Shoulder",      col = "left",   row = 3 },
  { id = 15, api = "BackSlot",          text = "BACKSLOT",          art = "Chest",         col = "left",   row = 4 },
  { id = 5,  api = "ChestSlot",         text = "CHESTSLOT",         art = "Chest",         col = "left",   row = 5 },
  { id = 4,  api = "ShirtSlot",         text = "SHIRTSLOT",         art = "Shirt",         col = "left",   row = 6 },
  { id = 19, api = "TabardSlot",        text = "TABARDSLOT",        art = "Tabard",        col = "left",   row = 7 },
  { id = 9,  api = "WristSlot",         text = "WRISTSLOT",         art = "Wrists",        col = "left",   row = 8 },
  { id = 10, api = "HandsSlot",         text = "HANDSSLOT",         art = "Hands",         col = "right",  row = 1 },
  { id = 6,  api = "WaistSlot",         text = "WAISTSLOT",         art = "Waist",         col = "right",  row = 2 },
  { id = 7,  api = "LegsSlot",          text = "LEGSSLOT",          art = "Legs",          col = "right",  row = 3 },
  { id = 8,  api = "FeetSlot",          text = "FEETSLOT",          art = "Feet",          col = "right",  row = 4 },
  { id = 11, api = "Finger0Slot",       text = "FINGER0SLOT",       art = "Finger",        col = "right",  row = 5 },
  { id = 12, api = "Finger1Slot",       text = "FINGER1SLOT",       art = "Finger",        col = "right",  row = 6 },
  { id = 13, api = "Trinket0Slot",      text = "TRINKET0SLOT",      art = "Trinket",       col = "right",  row = 7 },
  { id = 14, api = "Trinket1Slot",      text = "TRINKET1SLOT",      art = "Trinket",       col = "right",  row = 8 },
  { id = 16, api = "MainHandSlot",      text = "MAINHANDSLOT",      art = "MainHand",      col = "bottom", row = 1 },
  { id = 17, api = "SecondaryHandSlot", text = "SECONDARYHANDSLOT", art = "SecondaryHand", col = "bottom", row = 2 },
  { id = 18, api = "RangedSlot",        text = "RANGEDSLOT",        art = "Ranged",        col = "bottom", row = 3 },
  { id = 0,  api = "AmmoSlot",          text = "AMMOSLOT",          art = "Ammo",          col = "bottom", row = 4 },
}
Eq.SLOT_BY_ID = {}
for _, s in ipairs(Eq.SLOTS) do Eq.SLOT_BY_ID[s.id] = s end

-- item "equip location" (GetItemInfo) -> client slots it can go to
local INVTYPE_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
  INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
  INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
  INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 },
  INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
  INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 },
  INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
  INVTYPE_TABARD = { 19 },
}

-- "gear" (bridge ITEM_EQUIP), "ammo" (chat command), "bag" (bag bar), "none" (not equippable),
-- "unknown" (item not in the client cache yet: the server will decide)
function Eq.Classify(itemId)
  itemId = tonumber(itemId)
  if not itemId then return "none" end
  local name, _, _, _, _, _, _, _, loc = GetItemInfo(itemId)
  if not name then
    ns.PrimeItem(itemId)
    return "unknown"
  end
  if loc == "INVTYPE_AMMO" then return "ammo", { 0 } end
  if loc == "INVTYPE_BAG" or loc == "INVTYPE_QUIVER" then return "bag" end
  local slots = INVTYPE_SLOTS[loc]
  if slots then return "gear", slots end
  return "none"
end

-- right-click in the bags: equip when the item is gear or ammo, otherwise "use" as before
function Eq.WantsEquip(itemId)
  local kind = Eq.Classify(itemId)
  return kind == "gear" or kind == "ammo"
end

function Eq.SlotLabel(slot)
  return (_G and _G[slot.text]) or slot.text
end

function Eq.EmptyTexture(slot)
  if type(GetInventorySlotInfo) == "function" then
    local ok, _, tex = pcall(GetInventorySlotInfo, slot.api)
    if ok and tex then return tex end
  end
  return "Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. slot.art
end

function Eq.Get(bot)
  local key = lower(bot or "")
  local st = Eq.state[key]
  if not st then
    st = { items = {}, reachable = false }
    Eq.state[key] = st
  end
  return st
end

function Eq.Notify()
  if Eq.view and Eq.view:IsShown() then Eq.view:Render() end
end

------------------------------------------------------------------------
-- Reading: the client's inspection of the bot's unit (the bot is a party / raid member)
------------------------------------------------------------------------
function Eq.UnitFor(bot)
  local m = bot and Roster.Find(bot)
  if m and m.unit and UnitName(m.unit) == m.name then return m.unit end
  return nil
end

local function inspectable(unit)
  if not unit or not UnitExists(unit) or not UnitIsConnected(unit) then return false end
  if CheckInteractDistance and not CheckInteractDistance(unit, 1) then return false end   -- MultiBot's own test
  return true
end

local function itemIdOf(link)
  return link and tonumber(string.match(link, "item:(%d+)")) or nil
end

local function readUnit(st, unit)
  local items = {}
  for _, s in ipairs(Eq.SLOTS) do
    local link = GetInventoryItemLink(unit, s.id)
    local id = itemIdOf(link)
    if id then
      items[s.id] = { itemId = id, link = link, hyperlink = string.match(link, "|H(item:[^|]+)|h"), fromInspect = true }
    end
  end
  -- nothing at all right after the inspection started is more likely "not received yet" than a naked bot
  if next(items) == nil and next(st.items) ~= nil and not st.confirmedEmpty then
    st.confirmedEmpty = true
    return false
  end
  st.confirmedEmpty = nil
  -- ammo is probably not visible to the client for other players: keep what we sent ourselves
  if not items[0] and st.items[0] and st.items[0].sent then items[0] = st.items[0] end
  st.items = items
  st.read = GetTime()
  return true
end

function Eq.Refresh(bot)
  bot = bot or Inv.bot
  if not bot or bot == "" then return false end
  local st = Eq.Get(bot)
  local unit = Eq.UnitFor(bot)
  if not inspectable(unit) then
    st.reachable = false
    Eq.pending = nil
    Eq.Notify()
    return false
  end
  -- MultiBot's own request, data only: it keeps track of the last inspected unit (its talent window
  -- relies on it) and refuses, "busy", while the player inspects somebody else.
  local inspect = MultiBot.RequestUnitInspection
  if not inspect then                      -- MultiBot older than December 24, 2026
    Inv.SetStatus(ns.L.R_VERSION)
    return false
  end
  local guid, why = inspect(unit, true)
  st.reachable = (guid or why == "busy") and true or false
  if not guid then
    Eq.pending = nil
    Eq.Notify()
    return false
  end
  Eq.pendingToken = (Eq.pendingToken or 0) + 1
  local token = Eq.pendingToken
  Eq.pending = { bot = lower(bot), unit = unit, token = token }
  -- whether or not the event comes, read again a little later
  ns.After(1.5, function()
    if Eq.pending and Eq.pending.token == token then Eq.ReadPending() end
  end)
  return true
end

function Eq.ReadPending()
  local p = Eq.pending
  if not p then return end
  Eq.pending = nil
  local st = Eq.Get(p.bot)
  if UnitName(p.unit) and lower(UnitName(p.unit)) == p.bot then readUnit(st, p.unit) end
  Eq.Notify()
end

function Eq.RefreshSoon(delay)
  Eq.soonToken = (Eq.soonToken or 0) + 1
  local token = Eq.soonToken
  ns.After(delay or 0.8, function()
    if token == Eq.soonToken and Eq.open then Eq.Refresh() end
  end)
end

-- the inspection data arrived (the 3.3.5a event is INSPECT_TALENT_READY; INSPECT_READY is
-- registered too, as MultiBot does)
local events = CreateFrame("Frame")
events:RegisterEvent("INSPECT_TALENT_READY")
events:RegisterEvent("INSPECT_READY")
events:SetScript("OnEvent", function()
  if Eq.pending then ns.After(0.1, Eq.ReadPending) end
end)

-- Diagnostic (/mbc equip): what the client really receives for each worn item. Items whose stats
-- come from a random suffix ("of the Monkey", dungeon satchels...) only show them when the link
-- carries a suffix id (the 7th field of the item string); suffix=0 means the client was not told.
function Eq.Debug()
  local bot = Inv.bot
  if not bot then ns.Print("equipment debug: no bot selected") return end
  local unit = Eq.UnitFor(bot)
  ns.Print("equipment debug: " .. bot .. ", unit=" .. tostring(unit) .. ", in range=" .. tostring(inspectable(unit)))
  if not inspectable(unit) then return end
  for _, s in ipairs(Eq.SLOTS) do
    local link = s.id ~= 0 and GetInventoryItemLink(unit, s.id) or nil
    if link then
      local str = string.match(link, "item:[%-%d:]+") or "?"
      local f = {}
      for v in string.gmatch(str, "[^:]+") do f[#f + 1] = v end
      ns.Print(string.format("  slot %d %s: item %s enchant=%s suffix=%s unique=%s  %s",
        s.id, Eq.SlotLabel(s), tostring(f[2]), tostring(f[3]), tostring(f[8]), tostring(f[9]), (string.gsub(str, "|", "||"))))
    end
  end
end

------------------------------------------------------------------------
-- Equip (drag & drop or right-click in the bags)
------------------------------------------------------------------------
local pendingEquip = {}     -- "bot:bag:slot" -> { itemId = }

local function contains(list, v)
  for _, x in ipairs(list) do if x == v then return true end end
  return false
end

function Eq.EquipFromInventory(d, slotId)
  if not d or not d.itemId or not Inv.bot then return end
  local kind, slots = Eq.Classify(d.itemId)
  if kind == "ammo" then return Eq.EquipAmmo(d) end
  if kind == "bag" then refuse(L.EQ_BAG_UNSUPPORTED) return end
  if kind == "none" then refuse(L.EQ_NOT_EQUIPPABLE) return end
  if slotId and slots and not contains(slots, slotId) then refuse(L.EQ_WRONG_SLOT) return end
  if not Bridge.CanEquip() then refuse(L.EQ_EQUIP_UNAVAILABLE) return end
  local cur = Inv.ItemAt(d.bag, d.slot)
  if not cur or cur.itemId ~= d.itemId then
    refuse(ns.ReasonText("SOURCE_STALE"))
    Inv.Refresh()
    return
  end
  local key = lower(Inv.bot) .. ":" .. cur.bag .. ":" .. cur.slot
  pendingEquip[key] = { itemId = cur.itemId }
  if Bridge.Equip(Inv.bot, { bag = cur.bag, slot = cur.slot, itemId = cur.itemId, count = cur.count }) then
    Inv.SetStatus(L.EQ_EQUIP_REQUESTED)
    Inv.RefreshSoon(2)               -- the result observer refreshes earlier
  else
    pendingEquip[key] = nil
    refuse(L.INV_REQUEST_FAILED)
  end
end

------------------------------------------------------------------------
-- Ammo: "e <item link>" whispered to the bot. The bot's answer (and the echo of our own whisper)
-- is hidden for a few seconds, only when it mentions that very item.
------------------------------------------------------------------------
local hideUntil = {}        -- [lower(bot)] = { itemId =, expires = }

local function plainName(author)
  return lower(((author or ""):gsub("%-.*$", "")))
end

local function whisperFilter(_, _, msg, author)
  local h = hideUntil[plainName(author)]
  if h and GetTime() <= h.expires and msg and string.find(msg, "item:" .. h.itemId .. "[:|]") then
    return true
  end
  return false
end

local function installWhisperFilter()
  if Eq.filterInstalled or type(ChatFrame_AddMessageEventFilter) ~= "function" then return end
  Eq.filterInstalled = true
  ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", whisperFilter)
  ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", whisperFilter)   -- "To <bot>: e [item]"
end

function Eq.EquipAmmo(d)
  local bot = Inv.bot
  if not bot or not d or not d.itemId then return end
  local link = select(2, GetItemInfo(d.itemId)) or ("|Hitem:" .. d.itemId .. ":0:0:0:0:0:0:0:0|h[item]|h")
  installWhisperFilter()
  hideUntil[lower(bot)] = { itemId = d.itemId, expires = GetTime() + 5 }
  if Bridge.WhisperCommand(bot, "e " .. link) then
    Eq.Get(bot).items[0] = { itemId = d.itemId, sent = true }
    Inv.SetStatus(L.EQ_AMMO_SENT)
    ns.Sound.Play("equip")
    Inv.RefreshSoon(1.5)
    Eq.Notify()
  else
    hideUntil[lower(bot)] = nil
    refuse(L.INV_REQUEST_FAILED)
  end
end

------------------------------------------------------------------------
-- Unequip (right-click on the slot, or drag it into the bags). The server stores the item itself.
------------------------------------------------------------------------
function Eq.Unequip(slotId)
  local bot = Inv.bot
  if not bot then return end
  local it = Eq.Get(bot).items[slotId]
  if not it or not it.itemId then return end
  if slotId == 0 then refuse(L.EQ_AMMO_NO_UNEQUIP) return end
  if not Bridge.CanUnequip() then refuse(L.EQ_UNEQUIP_UNAVAILABLE) return end
  if Bridge.Unequip(bot, slotId - 1, it.itemId) then
    Inv.SetStatus(L.EQ_UNEQUIP_REQUESTED)
    Inv.RefreshSoon(2)
  else
    refuse(L.INV_REQUEST_FAILED)
  end
end

------------------------------------------------------------------------
-- Results of ITEM_EQUIP / ITEM_UNEQUIP, whoever started them. The generic observer of the bags
-- (InventoryActions) handles use / destroy / sell; this one takes the two equipment kinds.
-- Equip:   a = source bag,   b = source slot, c = destination SERVER slot
-- Unequip: a = SERVER slot,  b = item id
------------------------------------------------------------------------
function Eq.OnItemResult(kind, bot, status, reason, a, b, c)
  local st = Eq.Get(bot)
  local mine = lower(bot or "") == lower(Inv.bot or "")
  local text
  if kind == "Equip" then
    local key = lower(bot) .. ":" .. tostring(a) .. ":" .. tostring(b)
    local req = pendingEquip[key]
    pendingEquip[key] = nil
    local name = req and (ns.ItemInfo(req.itemId)) or "?"
    if status == "OK" then
      if req and tonumber(c) then st.items[c + 1] = { itemId = req.itemId } end
      text = string.format(L.EQ_EQUIPPED, name)
    else
      text = name .. ": " .. ns.ReasonText((reason and reason ~= "") and reason or "FAILED")
    end
  else
    local it = tonumber(a) and st.items[a + 1]
    local name = (it and it.itemId and (ns.ItemInfo(it.itemId))) or (tonumber(b) and (ns.ItemInfo(b))) or "?"
    if status == "OK" then
      if tonumber(a) then st.items[a + 1] = nil end
      text = string.format(L.EQ_UNEQUIPPED, name)
    else
      text = name .. ": " .. ns.ReasonText((reason and reason ~= "") and reason or "FAILED")
    end
  end
  if mine then
    Inv.SetStatus(text)
    Inv.RefreshSoon(0.3)
    Eq.RefreshSoon(0.8)                 -- confirm with the inspection
  end
  Eq.Notify()
end

-- the bags' observer stays in charge of the other kinds
local previousObserver = Bridge.observers.itemResult
Bridge.observers.itemResult = function(kind, ...)
  if kind == "Equip" or kind == "Unequip" then return Eq.OnItemResult(kind, ...) end
  if previousObserver then return previousObserver(kind, ...) end
end

------------------------------------------------------------------------
-- Open / close (the side tab and the inventory page drive these)
------------------------------------------------------------------------
function Eq.Open()
  if not Inv.bot then return end
  Eq.open = true
  ns.Sound.Play("paneOpen")
  Eq.EnsureView()
  Eq.view:Show()
  Eq.Refresh()
  Eq.view:Render()
  if ns.UI and ns.UI.UpdateTabs then ns.UI.UpdateTabs() end
end

function Eq.Close(skipTabs)
  if not Eq.open and not (Eq.view and Eq.view:IsShown()) then return end
  Eq.open = false
  Eq.pending = nil
  if Eq.view then Eq.view:Hide() end
  if not skipTabs then ns.Sound.Play("paneClose") end      -- not when leaving the page: the tab sound is enough
  if not skipTabs and ns.UI and ns.UI.UpdateTabs then ns.UI.UpdateTabs() end
end

function Eq.Toggle()
  if Eq.open then Eq.Close() else Eq.Open() end
end
