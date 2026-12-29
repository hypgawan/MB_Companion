------------------------------------------------------------------------
-- MB_Companion - Bridge: exact inventory snapshot and trade offer, spoken directly
--
-- MultiBot's own RequestInventoryExact and RunInventoryItemTrade only work for the bot shown in
-- MultiBot's OPEN inventory window (they refuse anything else since December 2026). So these two
-- requests are sent from here, through MultiBot.Comm.Send, with tokens of our own, and their
-- answers are read from CHAT_MSG_ADDON. MultiBot ignores answers whose token it does not know,
-- and we ignore its answers, so both windows can be open at the same time.
--
--   GET INVENTORY_V2~bot~token
--     INV_EXACT_BEGIN ~bot~token
--     INV_BAG         ~bot~token~kind~bag~slotStart~slotCount~itemId            (always 6)
--     INV_ITEM_LOC    ~bot~token~bag~slot~itemId~count~soulbound~guid~class~quality~isKey
--     INV_TOTALS      ~bot~token~copper~bagRecords~itemRecords
--     INV_EXACT_ERROR ~bot~token~reason
--     INV_EXACT_END   ~bot~token
--   RUN ITEM_TRADE~bot~token~bag~slot~itemId~count~guid
--     INVENTORY_ITEM_TRADE ~bot~token~status~reason~bag~slot~itemId~count~tradeSlot
--   ERR ~opcode~request~token~reason                                            (refused request)
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower
local Comm = Bridge.internal.Comm
local enqueue = Bridge.internal.enqueue
local finishActive = Bridge.internal.finishActive
local newQueue = Bridge.internal.newQueue

local TRADE_TIMEOUT = 5

local function state() return MultiBot and MultiBot.bridge or {} end

local tokenSeq = 0
local function newToken()
  tokenSeq = tokenSeq + 1
  return math.floor(GetTime() * 1000) .. "-mbc-" .. tokenSeq
end

------------------------------------------------------------------------
-- Exact snapshot. Same shape as the snapshots of MultiBot, so that both are interchangeable:
-- { botName, bags = {...}, items = {...}, itemsByPosition = { ["bag:slot"] = item },
--   summary = { gold, silver, copper, bagUsed, bagTotal } }
------------------------------------------------------------------------
local receiving = nil      -- the snapshot being received (one at a time: the queue is serial)

local exactQueue = newQueue(8, function(job)
  local c = Comm()
  if not c or not state().connected or not state().inventoryV2Capable then return false end
  receiving = { token = newToken(), botName = job.params.bot, bags = {}, items = {}, itemsByPosition = {} }
  return c.Send("GET", "INVENTORY_V2~" .. job.params.bot .. "~" .. receiving.token)
end)

function Bridge.InventoryAvailable()
  return state().connected == true and state().inventoryV2Capable == true
end

-- cb(snapshot | nil, err)
function Bridge.RequestInventory(bot, cb)
  Bridge.EnsureInstalled()
  local st = state()
  if st.connected and st.capabilitiesResolved and not st.inventoryV2Capable then
    ns.After(0, function() cb(nil, "VERSION") end)       -- MultiBot or the bridge is too old
    return
  end
  enqueue(exactQueue, "inv:" .. lower(bot), { bot = bot }, cb)
end

local function endSnapshot(err)
  local snap = receiving
  receiving = nil
  if err then return finishActive(exactQueue, nil, err) end
  Bridge.NoteSummary(snap.botName, snap.summary)
  finishActive(exactQueue, snap)
end

-- The numbers of a list of fields, or nil when one of them is not a number.
local function numbers(f, first, last)
  local n = {}
  for i = first, last do
    n[#n + 1] = tonumber(f[i])
    if #n ~= i - first + 1 then return nil end
  end
  return unpack(n)
end

local function summarize(snap, money)
  local total, used = 0, 0
  for _, b in ipairs(snap.bags) do
    if b.kind ~= "KEYRING" then
      total = total + b.slotCount
      for i = 0, b.slotCount - 1 do
        if snap.itemsByPosition[b.bag .. ":" .. (b.slotStart + i)] then used = used + 1 end
      end
    end
  end
  return { gold = math.floor(money / 10000), silver = math.floor(money / 100) % 100, copper = money % 100,
           bagUsed = used, bagTotal = total }
end

local handlers = {}

local function forSnapshot(fn)
  return function(f)
    if receiving and f[2] == receiving.token then fn(receiving, f) end
  end
end

handlers.INV_BAG = forSnapshot(function(snap, f)
  local bag, slotStart, slotCount, itemId = numbers(f, 4, 7)
  if not itemId then return endSnapshot("INCOMPLETE") end
  snap.bags[#snap.bags + 1] = { kind = f[3], bag = bag, slotStart = slotStart, slotCount = slotCount, itemId = itemId }
end)

handlers.INV_ITEM_LOC = forSnapshot(function(snap, f)
  local bag, slot, itemId, count = numbers(f, 3, 6)
  local classID, quality = numbers(f, 9, 10)
  if not itemId or not quality then return endSnapshot("INCOMPLETE") end
  local item = {
    bag = bag, slot = slot, itemId = itemId, count = count, soulbound = f[7] == "1",
    guidCounter = f[8],                    -- 64 bits: stays TEXT, a Lua number would round it
    classID = classID, quality = quality, isKey = f[11] == "1",
  }
  snap.items[#snap.items + 1] = item
  snap.itemsByPosition[bag .. ":" .. slot] = item
end)

handlers.INV_TOTALS = forSnapshot(function(snap, f)
  local money, bags, items = numbers(f, 3, 5)
  if not items or bags ~= #snap.bags or items ~= #snap.items then return endSnapshot("INCOMPLETE") end
  snap.summary = summarize(snap, money)
end)

handlers.INV_EXACT_ERROR = forSnapshot(function(_, f) endSnapshot(f[3] or "FAILED") end)

handlers.INV_EXACT_END = forSnapshot(function(snap)
  endSnapshot(not snap.summary and "INCOMPLETE" or nil)      -- no totals: a packet was lost
end)

------------------------------------------------------------------------
-- Add an exact stack to the OPEN trade window with the bot
------------------------------------------------------------------------
local trades = {}          -- token -> { bot, item, timer }

function Bridge.CanTrade()
  return Bridge.InventoryAvailable() and state().inventoryItemTradeCapable == true
end

local function endTrade(token, status, reason, tradeSlot)
  local t = trades[token]
  if not t then return end
  trades[token] = nil
  ns.Cancel(t.timer)
  Bridge.internal.tradeResult(t.bot, status, reason, t.item.bag, t.item.slot, t.item.itemId, t.item.count, tradeSlot)
end

-- item = an item of a snapshot: its guidCounter tells the server exactly which stack is meant
function Bridge.Trade(bot, item)
  Bridge.EnsureInstalled()
  if not Bridge.CanTrade() or not item.guidCounter then return false end
  local token = newToken()
  local payload = table.concat({ "ITEM_TRADE", bot, token, item.bag, item.slot, item.itemId, item.count,
                                 item.guidCounter }, "~")
  if not Comm().Send("RUN", payload) then return false end
  trades[token] = { bot = bot, item = item,
                    timer = ns.After(TRADE_TIMEOUT, function() endTrade(token, "ERR", "TIMEOUT") end) }
  return true
end

handlers.INVENTORY_ITEM_TRADE = function(f)
  endTrade(f[2], f[3], f[4], tonumber(f[9]))
end

-- the bridge refused a request before running it
handlers.ERR = function(f)
  if receiving and f[3] == receiving.token then endSnapshot(f[4] or "FAILED")
  else endTrade(f[3], "ERR", f[4] or "FAILED") end
end

------------------------------------------------------------------------
-- Listener
------------------------------------------------------------------------
local function split(text)
  local f = {}
  for v in string.gmatch(text .. "~", "([^~]*)~") do f[#f + 1] = v end
  return f
end

local listener = CreateFrame("Frame")
listener:RegisterEvent("CHAT_MSG_ADDON")
listener:SetScript("OnEvent", function(_, _, prefix, message, _, sender)
  local c = Comm()
  if not c or prefix ~= c.prefix then return end
  local opcode, payload = string.match(message or "", "^([^~]*)~(.*)$")
  local handler = handlers[opcode or ""]
  if handler and c.IsExpectedBridgeSender(sender) then handler(split(payload)) end
end)
