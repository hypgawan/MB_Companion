------------------------------------------------------------------------
-- MB_Companion - Roster: group members, bot / human detection, state polling, stats and skills requests
------------------------------------------------------------------------
local ns = MB_Companion
local Bridge = ns.Bridge
local lower = ns.lower

local Roster = {}
ns.Roster = Roster
Roster.internal = {}   -- locals shared between the files of this module

Roster.all = {}
Roster.members = {}
Roster.total = 1
Roster.pending = 0
Roster.unverified = false

------------------------------------------------------------------------
-- Data
------------------------------------------------------------------------
local function collect()
  local list = {}
  local total = 1
  local nRaid = GetNumRaidMembers()
  if nRaid and nRaid > 0 then
    total = nRaid
    for i = 1, nRaid do
      local name, rank, subgroup, level, class, fileName, _, online, isDead = GetRaidRosterInfo(i)
      local unit = "raid" .. i
      if name and not UnitIsUnit(unit, "player") then
        list[#list + 1] = {
          name = name, unit = unit, level = level or 0, class = class,
          classFile = fileName, online = online and true or false,
          dead = isDead and true or false, subgroup = subgroup or 1,
        }
      end
    end
  else
    local nParty = GetNumPartyMembers() or 0
    total = nParty + 1
    for i = 1, nParty do
      local unit = "party" .. i
      local name = UnitName(unit)
      if name then
        local class, classFile = UnitClass(unit)
        list[#list + 1] = {
          name = name, unit = unit, level = UnitLevel(unit) or 0, class = class,
          classFile = classFile, online = UnitIsConnected(unit) and true or false,
          dead = UnitIsDeadOrGhost(unit) and true or false, subgroup = 1,
        }
      end
    end
  end
  return list, total
end

function Roster.Rebuild()
  Roster.all, Roster.total = collect()
  local visible, pending, unverified = {}, 0, false
  for _, m in ipairs(Roster.all) do
    local v = Bridge.botCache[lower(m.name)]
    if v == true then
      visible[#visible + 1] = m
    elseif v == nil then
      pending = pending + 1
      if ns.db.showUnverified then
        m.unverified = true
        visible[#visible + 1] = m
        unverified = true
      end
    end
    -- v == false: human player (or not controllable) -> hidden
  end
  Roster.members, Roster.pending, Roster.unverified = visible, pending, unverified
end

local rebuildQueued = false
function Roster.QueueRebuild()
  if rebuildQueued then return end
  rebuildQueued = true
  ns.After(0.15, function()
    rebuildQueued = false
    Roster.Rebuild()
    if ns.OnRosterChanged then ns.OnRosterChanged() end
  end)
end

-- Full refresh: rebuild + (re)try to verify members whose nature is unknown.
function Roster.Refresh()
  Roster.Rebuild()
  for _, m in ipairs(Roster.all) do
    if Bridge.botCache[lower(m.name)] == nil then
      Bridge.ResolveBot(m.name, function() Roster.QueueRebuild() end)
    end
  end
  if ns.OnRosterChanged then ns.OnRosterChanged() end
end

-- Cheap poll used while the window is open: update online / dead / level of
-- the EXISTING member records instead of rebuilding them. Returns
-- (changed, stale): stale = a unit token no longer points at the same player
-- (roster shifted) and a full rebuild is needed.
function Roster.RefreshStates()
  local changed, stale = false, false
  for _, m in ipairs(Roster.all) do
    if UnitName(m.unit) ~= m.name then
      stale = true
    else
      local online = UnitIsConnected(m.unit) and true or false
      local dead = UnitIsDeadOrGhost(m.unit) and true or false
      local level = UnitLevel(m.unit) or m.level
      if online ~= m.online or dead ~= m.dead or level ~= m.level then
        m.online, m.dead, m.level = online, dead, level
        changed = true
      end
    end
  end
  return changed, stale
end

function Roster.Find(name)
  for _, m in ipairs(Roster.members) do
    if lower(m.name) == lower(name) then return m end
  end
  return nil
end

function Roster.GetLayout()
  local mode = ns.db and ns.db.layout or "auto"
  if mode == "party" or mode == "raid" then return mode end
  return (Roster.total <= 5) and "party" or "raid"
end

-- Money / bag occupancy of every bot of the group: one request, throttled.
local lastStatsRequest = -100
function Roster.EnsureStats(force)
  if Roster.GetLayout() ~= "party" then return end
  local now = GetTime()
  if not force and now - lastStatsRequest < 15 then return end
  lastStatsRequest = now
  Bridge.RequestStats()
end

-- Ask the skill list of visible bots (detailed layout only, to stay light).
function Roster.EnsureSkills()
  if Roster.GetLayout() ~= "party" then return end
  Roster.EnsureStats()
  for i, m in ipairs(Roster.members) do
    if i > 5 then break end
    if m.online and not Bridge.GetCachedProfessions(m.name) then
      Bridge.RequestSkills(m.name, function()
        if ns.OnRosterChanged then ns.OnRosterChanged() end
      end)
    end
  end
end
