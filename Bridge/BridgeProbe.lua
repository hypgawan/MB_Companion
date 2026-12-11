------------------------------------------------------------------------
-- MB_Companion - Bridge: bot / human detection (BOT_TARGET_RESOLVE)
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower
local Comm = Bridge.internal.Comm

------------------------------------------------------------------------
-- Bot / human detection (BOT_TARGET_RESOLVE).
--   status OK                  -> controllable bot of ours
--   ERR + reason NOT_ALLOWED   -> human player (or a bot we cannot control)
--   anything else              -> unknown, retried later
------------------------------------------------------------------------
Bridge.botCache = {}   -- lower(name) -> true (bot) | false (not ours / human)

local resolveList, resolveBusy = {}, false
local resolveJobs = {}          -- key -> job (queued or running), for de-duplication
local resolveUnavailableUntil = 0

local function resolveNext()
  if resolveBusy then return end
  local job = table.remove(resolveList, 1)
  if not job then return end
  resolveBusy = true
  local done = false

  local function finish(isBot)
    if done then return end
    done = true
    resolveBusy = false
    resolveJobs[job.key] = nil
    if isBot ~= nil then Bridge.botCache[job.key] = isBot end
    for _, cb in ipairs(job.callbacks) do
      local ok, err = pcall(cb, isBot)
      if not ok then geterrorhandler()(err) end
    end
    resolveNext()
  end

  local c = Comm()
  if not c or type(c.ResolveBotTarget) ~= "function" or GetTime() < resolveUnavailableUntil then
    return finish(nil)
  end

  local token = c.ResolveBotTarget(job.name, function(result)
    if type(result) ~= "table" then return finish(nil) end
    if result.status == "OK" then
      finish(true)
    elseif result.reason == "NOT_ALLOWED" then
      finish(false)
    else
      finish(nil)
    end
  end)

  if not token then
    -- not connected / not capable (yet): do not hammer the bridge
    resolveUnavailableUntil = GetTime() + 5
    return finish(nil)
  end

  -- safety net in case no callback ever comes back
  ns.After(6, function() finish(nil) end)
end

-- cb(true | false | nil)
function Bridge.ResolveBot(name, cb)
  local key = lower(name)
  local cached = Bridge.botCache[key]
  if cached ~= nil then
    ns.After(0, function() cb(cached) end)
    return
  end
  local existing = resolveJobs[key]
  if existing then
    existing.callbacks[#existing.callbacks + 1] = cb
    return
  end
  local job = { key = key, name = name, callbacks = { cb } }
  resolveJobs[key] = job
  resolveList[#resolveList + 1] = job
  resolveNext()
end
