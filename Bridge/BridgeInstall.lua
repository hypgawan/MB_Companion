------------------------------------------------------------------------
-- MB_Companion - Bridge: wrappers on MultiBot's global OnBridge* response callbacks
-- (consume what is ours, observe the rest, forward everything else untouched)
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower
local PROBE_ITEM = Bridge.internal.PROBE_ITEM
local bankQueue = Bridge.internal.bankQueue
local craftPending = Bridge.internal.craftPending
local exactQueue = Bridge.internal.exactQueue
local finishActive = Bridge.internal.finishActive
local gbankQueue = Bridge.internal.gbankQueue
local isAnswerToUs = Bridge.internal.isAnswerToUs
local movePending = Bridge.internal.movePending
local multiBotWantsStats = Bridge.internal.multiBotWantsStats
local probes = Bridge.internal.probes
local recipesQueue = Bridge.internal.recipesQueue
local resolveProbe = Bridge.internal.resolveProbe
local skillsQueue = Bridge.internal.skillsQueue

------------------------------------------------------------------------
-- Wrappers on MultiBot's response callbacks
------------------------------------------------------------------------
local wrappers = {}   -- name -> wrapper function currently installed

-- Sounds of server results. Only while our window is open (they also arrive for actions started
-- from MultiBot's own windows).
local function resultSound(kind, status, moved)
  local S = ns.Sound
  if not S then return end
  if status == "ERR" then
    S.Play("error", true)
  elseif status == "OK" then
    if kind == "Sell" or (kind == "SELL" and (tonumber(moved) or 0) > 0) then S.Play("coin", true)
    elseif kind == "Equip" then S.Play("equip", true)
    elseif kind == "Unequip" or kind == "MOVE" or kind == "DEPOSIT" then S.Play("drop", true) end
  end
end

local function install(name, build)
  if not MultiBot then return end
  local current = MultiBot[name]
  if current ~= nil and current == wrappers[name] then return end  -- already ours
  local original = current
  local wrapper = build(original)
  wrappers[name] = wrapper
  MultiBot[name] = wrapper
end

function Bridge.EnsureInstalled()
  if not MultiBot then return false end

  install("OnBridgeBotSkills", function(orig)
    return function(botName, skills, ...)
      local q = skillsQueue
      if q.active and q.active.params.bot and lower(q.active.params.bot) == lower(botName) then
        finishActive(q, skills or {})
        return
      end
      if orig then return orig(botName, skills, ...) end
    end
  end)

  install("OnBridgeProfessionRecipes", function(orig)
    return function(botName, skillId, recipes, ...)
      local q = recipesQueue
      local a = q.active
      if a and lower(a.params.bot) == lower(botName)
         and tonumber(a.params.skillId) == tonumber(skillId) then
        finishActive(q, recipes or {})
        return
      end
      if orig then return orig(botName, skillId, recipes, ...) end
    end
  end)

  -- ---- inventory: snapshots and item-action results are OBSERVED (always
  -- forwarded to MultiBot), move results are matched by token, bank listings
  -- of OUR requests are consumed (MultiBot would pop up its own bank window).
  install("OnBridgeInventoryExactSnapshot", function(orig)
    return function(botName, snapshot, ...)
      local q = exactQueue
      if q.active and q.active.params.bot and lower(q.active.params.bot) == lower(botName) then
        finishActive(q, snapshot)
      end
      local o = Bridge.observers.snapshot
      if o then
        local ok, err = pcall(o, botName, snapshot)
        if not ok then geterrorhandler()(err) end
      end
      if orig then return orig(botName, snapshot, ...) end
    end
  end)

  install("OnBridgeInventoryItemMoveResult", function(orig)
    return function(botName, status, reason, srcBag, srcSlot, dstBag, dstSlot, command, ...)
      local token = type(command) == "table" and command.token or nil
      local once = token and movePending[token]
      if once then
        once(status, reason)
        if status == "ERR" then resultSound("MOVE", status) end     -- our own move failed
      end
      if orig then return orig(botName, status, reason, srcBag, srcSlot, dstBag, dstSlot, command, ...) end
    end
  end)

  install("OnBridgeInventoryItemActionResult", function(orig)
    return function(botName, action, itemId, result, reason, moved, command, ...)
      local key = lower(botName)
      if action == "GBANK_WITHDRAW" and tonumber(itemId) == PROBE_ITEM and probes[key] then
        resolveProbe(key, (reason and reason ~= "") and reason or "OK")
      else
        local o = Bridge.observers.action
        if o then
          local ok, err = pcall(o, botName, action, itemId, result, reason, moved, command)
          if not ok then geterrorhandler()(err) end
        end
        local sellAction = (action == "SELL_VENDOR" or action == "SELL_GREY")
        local moveAction = (action == "BANK_DEPOSIT" or action == "GBANK_DEPOSIT"
                            or action == "BANK_WITHDRAW" or action == "GBANK_WITHDRAW")
        resultSound(sellAction and "SELL" or (moveAction and "DEPOSIT" or "OTHER"), result, moved)
      end
      if orig then return orig(botName, action, itemId, result, reason, moved, command, ...) end
    end
  end)

  -- every STATS packet: store it, tell the observers, then let MultiBot have it
  install("ApplyBridgeStats", function(orig)
    return function(stats, ...)
      local ours = false
      if type(stats) == "table" and type(stats.name) == "string" and stats.name ~= "" then
        Bridge.stats[lower(stats.name)] = stats
        ours = isAnswerToUs(stats.name)
        local o = Bridge.observers.stats
        if o then
          local ok, err = pcall(o, stats)
          if not ok then geterrorhandler()(err) end
        end
      end
      -- an answer to our request, and the player does not use MultiBot's stats
      -- frame: do not let MultiBot open it
      if ours and not multiBotWantsStats() then return true end
      if orig then return orig(stats, ...) end
    end
  end)

  -- results of single-item actions (use / destroy / sell / equip / unequip),
  -- whoever started them: observed, always forwarded to MultiBot
  for _, fname in ipairs({ "OnBridgeInventoryItemUseResult", "OnBridgeInventoryItemDestroyResult",
                           "OnBridgeInventoryItemSellResult", "OnBridgeInventoryItemEquipResult",
                           "OnBridgeInventoryItemUnequipResult" }) do
    local kind = string.match(fname, "OnBridgeInventoryItem(%a+)Result")
    install(fname, function(orig)
      return function(botName, status, reason, srcBag, srcSlot, srcItemId, ...)
        local o = Bridge.observers.itemResult
        if o then
          local ok, err = pcall(o, kind, botName, status, reason, srcBag, srcSlot, srcItemId)
          if not ok then geterrorhandler()(err) end
        end
        resultSound(kind, status)
        if orig then return orig(botName, status, reason, srcBag, srcSlot, srcItemId, ...) end
      end
    end)
  end

  install("OnBridgeInventoryItemTradeResult", function(orig)
    return function(botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot, command, ...)
      local o = Bridge.observers.trade
      if o then
        local ok, err = pcall(o, botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot)
        if not ok then geterrorhandler()(err) end
      end
      resultSound("DEPOSIT", status)
      if orig then return orig(botName, status, reason, srcBag, srcSlot, srcItemId, srcCount, tradeSlot, command, ...) end
    end
  end)

  install("OnBridgeBankItems", function(orig)
    return function(botName, lines, errorReason, token, ...)
      local q = bankQueue
      local a = q.active
      if a and ((token ~= nil and a.sendResult == token) or (token == nil and lower(a.params.bot) == lower(botName))) then
        finishActive(q, { lines = lines or {}, error = errorReason })
        return
      end
      if orig then return orig(botName, lines, errorReason, token, ...) end
    end
  end)

  install("OnBridgeGuildBankItems", function(orig)
    return function(botName, lines, errorReason, token, rights, ...)
      local q = gbankQueue
      local a = q.active
      if a and ((token ~= nil and a.sendResult == token) or (token == nil and lower(a.params.bot) == lower(botName))) then
        finishActive(q, { lines = lines or {}, error = errorReason, rights = rights })
        return
      end
      if orig then return orig(botName, lines, errorReason, token, rights, ...) end
    end
  end)

  install("OnBridgeProfessionRecipeCraftResult", function(orig)
    return function(botName, skillId, spellId, itemId, result, reason, ...)
      local key = lower(botName) .. ":" .. tostring(spellId)
      local cb = craftPending[key]
      if cb then
        craftPending[key] = nil
        local ok, err = pcall(cb, result, reason)
        if not ok then geterrorhandler()(err) end
        return
      end
      if orig then return orig(botName, skillId, spellId, itemId, result, reason, ...) end
    end
  end)

  return true
end
