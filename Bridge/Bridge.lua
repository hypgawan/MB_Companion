------------------------------------------------------------------------
-- MB_Companion - Bridge adapter (core)
-- Talks to MultiBot Chatless through its PUBLIC runtime API only (MultiBot is never
-- modified). This file holds the module table, the serial request queues and the
-- availability check. The rest of the adapter lives in BridgeCraft / BridgeInventory /
-- BridgeProbe; the wrappers on MultiBot's response callbacks in BridgeInstall.
------------------------------------------------------------------------
local ns = MB_Companion

local Bridge = {}
ns.Bridge = Bridge
Bridge.internal = {}   -- locals shared between the files of this module

local function Comm()
  return MultiBot and MultiBot.Comm or nil
end

function Bridge.IsAvailable()
  local c = Comm()
  return c ~= nil
     and type(c.RequestBotSkills) == "function"
     and type(c.RequestProfessionRecipes) == "function"
     and type(c.RunProfessionRecipeCraft) == "function"
end

------------------------------------------------------------------------
-- Generic "one request at a time" queue (MultiBot.Comm keeps a single
-- active request slot per kind of request).
------------------------------------------------------------------------
local function runCallbacks(job, a, b)
  for _, cb in ipairs(job.callbacks) do
    local ok, err = pcall(cb, a, b)
    if not ok then geterrorhandler()(err) end
  end
end

local function newQueue(timeout, sender)
  return { list = {}, active = nil, timeout = timeout, sender = sender }
end

local pump

local function finishActive(q, data, err)
  local job = q.active
  if not job then return end
  q.active = nil
  ns.Cancel(job.timer)
  runCallbacks(job, data, err)
  pump(q)
end

pump = function(q)
  if q.active then return end
  local job = table.remove(q.list, 1)
  if not job then return end
  q.active = job
  local ok = false
  local success, res = pcall(q.sender, job)
  if success then ok = res and true or false end
  if not ok then
    q.active = nil
    runCallbacks(job, nil, "SEND_FAILED")
    return pump(q)
  end
  job.timer = ns.After(q.timeout, function()
    if q.active == job then
      q.active = nil
      runCallbacks(job, nil, "TIMEOUT")
      pump(q)
    end
  end)
end

local function enqueue(q, key, params, cb)
  if q.active and q.active.key == key then
    q.active.callbacks[#q.active.callbacks + 1] = cb
    return
  end
  for _, job in ipairs(q.list) do
    if job.key == key then
      job.callbacks[#job.callbacks + 1] = cb
      return
    end
  end
  local job = { key = key, params = params, callbacks = { cb } }
  q.list[#q.list + 1] = job
  pump(q)
end

-- shared with the other files of this module
Bridge.internal.Comm = Comm
Bridge.internal.enqueue = enqueue
Bridge.internal.finishActive = finishActive
Bridge.internal.newQueue = newQueue
