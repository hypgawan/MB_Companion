------------------------------------------------------------------------
-- MB_Companion - Craft engine: multi-craft in sequence + purchase of the missing reagents.
-- (Rationale: the bridge only crafts ONE item per request and answers "OK" when the cast
-- STARTS; see the comment above Craft.StartCraft.)
------------------------------------------------------------------------
local ns = MB_Companion
local L = ns.L
local Bridge = ns.Bridge
local Craft = ns.Craft
local lower = ns.lower
local MAX_QTY = Craft.internal.MAX_QTY
local materialsCraftable = Craft.internal.materialsCraftable
local notify = Craft.internal.notify
local setStatus = Craft.internal.setStatus

local MARGIN = 1.0            -- seconds added after each cast

local RETRY = {               -- transient errors worth retrying
  TRY_AGAIN = true, NOT_READY = true, CHANNELING = true,
  NOT_STANDING = true, MOVING = true, RATE_LIMIT = true,
}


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
  if why == "DONE" then ns.Sound.Play("done", true)
  elseif why ~= "STOPPED" then ns.Sound.Play("error", true) end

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
  if Craft.jobs[key] then return end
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
  setStatus(bot, "")      -- clear the previous result; the progress bar shows the progress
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
-- Buy missing reagents (same request as MultiBot's "Buy" button, scaled to the quantity)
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

  -- Exactly what MultiBot's "Buy" button does for a recipe: one BUY_ITEM
  -- request per missing reagent, all sent at once, no waiting, nothing locked.
  -- (The only difference: the missing amount is computed for the chosen
  -- quantity instead of a single craft.)
  local sent, total = 0, 0
  for _, n in ipairs(Craft.MissingFor(r, qty)) do
    local left = n.count
    while left > 0 do                      -- server limit: 1000 per request
      local chunk = math.min(left, 1000)
      total = total + 1
      if Bridge.RequestBuy(bot, n.itemId, chunk) then sent = sent + 1 end
      left = left - chunk
    end
  end

  if total == 0 then setStatus(bot, L.BUY_NOTHING) return end
  setStatus(bot, sent > 0 and L.BUY_REQUESTED or L.BUY_REQUEST_FAILED)
  ns.Sound.Play(sent > 0 and "coin" or "error")
  if sent == 0 then return end

  -- refresh the reagent counts once the bot had time to buy
  local key, skillId = lower(bot), Craft.skillId
  ns.After(1.5, function()
    if lower(Craft.bot or "") ~= key or Craft.skillId ~= skillId then return end
    Craft.LoadRecipes(bot, skillId, function()
      if Craft.statusByBot[key] == L.BUY_REQUESTED then setStatus(bot, "") end
    end)
  end)
end

-- shared with the other files of this module
Craft.internal.MARGIN = MARGIN
Craft.internal.stepDelay = stepDelay
