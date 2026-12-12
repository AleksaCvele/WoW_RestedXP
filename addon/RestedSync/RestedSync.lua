--[[
  RestedSync
  ----------
  Silently records each character's rested XP so the desktop "WoW Rested Tracker"
  tray widget can show how much rested XP your characters have built up while offline.

  * No UI, no slash commands, no configuration, no network access.
  * Uses only standard Blizzard API functions.
  * The game client writes RestedSyncDB to
      WTF/Account/<ACCOUNT>/SavedVariables/RestedSync.lua
    whenever you log out, exit the game or /reload.
]]

local ADDON_NAME = ...
local SCHEMA_VERSION = 2

-- Seconds after the initial login during which the login snapshot may be refreshed
-- (the server sometimes delivers the rested bonus a moment after PLAYER_ENTERING_WORLD).
local LOGIN_RECHECK_DELAY = 3
-- UnitLevel() still reports the old level while PLAYER_LEVEL_UP is being handled.
local LEVEL_UP_DELAY = 1
-- Rested XP keeps growing while you stand in an inn, so refresh the snapshot regularly.
local REFRESH_INTERVAL = 60

local frame = CreateFrame("Frame")
local charKey = nil
local loginXP = nil      -- UnitXP at login, used to tell whether XP was earned before the re-check
local pendingLogin = false -- a real login whose snapshot could not be taken yet
local inWorld = false    -- false during loading screens and while logging out
local ticker = nil

local function safeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, result = pcall(fn, ...)
  if ok then return result end
  return nil
end

local function getMaxLevel()
  local level = safeCall(GetMaxLevelForPlayerExpansion)
  if type(level) == "number" and level > 0 then return level end
  level = safeCall(GetMaxPlayerLevel)
  if type(level) == "number" and level > 0 then return level end
  if type(MAX_PLAYER_LEVEL) == "number" and MAX_PLAYER_LEVEL > 0 then return MAX_PLAYER_LEVEL end
  return nil
end

local function nonEmpty(value)
  if type(value) == "string" and value ~= "" then return value end
  return nil
end

-- The realm name, from the first API that reports one, or nil. `lastName` is never
-- taken for the realm (some clients may report it where a realm would be).
local function getRealm(lastName)
  local function usable(value)
    value = nonEmpty(value)
    if value and value ~= lastName then return value end
    return nil
  end
  local realm = usable(safeCall(GetRealmName)) or usable(safeCall(GetNormalizedRealmName))
  if realm then return realm end
  if type(UnitFullName) == "function" then
    local ok, _, fullRealm = pcall(UnitFullName, "player")
    if ok then return usable(fullRealm) end
  end
  return nil
end

-- Returns the table key, the character's display name and its realm (may be nil).
--
-- WoW Forever characters have a first and a last name: UnitName("player") returns both
-- ("Avendel", "Sunward") and GetRealmName() is empty. Other clients never return a second
-- value for the player and report the realm through GetRealmName().
local function getCharKey()
  local first, last = UnitName("player")
  if not nonEmpty(first) or first == UNKNOWNOBJECT then return nil end
  last = nonEmpty(last)
  if last then
    -- "First-Last", the same form WoW uses for the character's folder under WTF.
    return first .. "-" .. last, first .. " " .. last, getRealm(last)
  end
  local realm = getRealm(nil)
  if not realm then return nil end
  return first .. "-" .. realm, first, realm
end

-- Small, flat copy of the rested-related numbers, used for the login/logout pair
-- the widget uses to auto-detect the Well Rested perk rank. Entries written while the
-- client was tearing the character down (older versions did that) are not usable.
local function restedPoint(entry)
  if type(entry) ~= "table" then return nil end
  if type(entry.level) ~= "number" or entry.level <= 0 then return nil end
  if type(entry.maxXP) ~= "number" or entry.maxXP <= 1 then return nil end
  return {
    level = entry.level,
    restedXP = entry.restedXP,
    maxXP = entry.maxXP,
    restedPct = entry.restedPct,
    isResting = entry.isResting,
    timestamp = entry.timestamp,
  }
end

-- The three talent trees of each class, in the talent window's order (left to right).
local TREE_NAMES = {
  WARRIOR = { "Arms", "Fury", "Protection" },
  PALADIN = { "Holy", "Protection", "Retribution" },
  HUNTER = { "Beast Mastery", "Marksmanship", "Survival" },
  ROGUE = { "Assassination", "Combat", "Subtlety" },
  PRIEST = { "Discipline", "Holy", "Shadow" },
  SHAMAN = { "Elemental", "Enhancement", "Restoration" },
  MAGE = { "Arcane", "Fire", "Frost" },
  WARLOCK = { "Affliction", "Demonology", "Destruction" },
  DRUID = { "Balance", "Feral", "Restoration" },
}

-- WoW Forever keeps all three trees in one C_Traits class tree; the talent window shows
-- each as a display group. Returns points spent per tree (left to right), the client's
-- own tree names where it gives them, and a note; or nil and a note.
local function getTraitTrees()
  if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits
      and C_Traits.GetConfigInfo and C_Traits.GetGroupDisplayInfoByTreeID) then
    return nil, nil, "traits:none"
  end
  local configID = safeCall(C_ClassTalents.GetActiveConfigID)
  if type(configID) ~= "number" or configID <= 0 then return nil, nil, "traits:noconfig" end
  local config = safeCall(C_Traits.GetConfigInfo, configID)
  local treeID = type(config) == "table" and type(config.treeIDs) == "table" and config.treeIDs[1]
  if not treeID then return nil, nil, "traits:notree" end
  local groups = safeCall(C_Traits.GetGroupDisplayInfoByTreeID, treeID)
  if type(groups) ~= "table" or #groups == 0 then return nil, nil, "traits:nogroups" end

  local spent, names, indexOf, ids = {}, {}, {}, {}
  for i, group in ipairs(groups) do
    spent[i] = 0
    names[i] = nonEmpty(group.name)
    ids[i] = group.groupID
    if group.groupID then indexOf[group.groupID] = i end
  end

  -- Points per tree as the talent window counts them.
  local source
  local infos = C_Traits.GetGroupCurrencyInfo and safeCall(C_Traits.GetGroupCurrencyInfo, configID, ids)
  if type(infos) == "table" then
    for _, info in ipairs(infos) do
      local i = type(info) == "table" and indexOf[info.traitNodeGroupID]
      local currency = i and type(info.currencyInfos) == "table" and info.currencyInfos[1]
      if currency and type(currency.spent) == "number" then
        spent[i] = currency.spent
        source = "currency"
      end
    end
  end
  -- Otherwise add up the ranks bought in each tree's talents.
  if not source and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo then
    local nodeIDs = safeCall(C_Traits.GetTreeNodes, treeID)
    if type(nodeIDs) == "table" then
      for _, nodeID in ipairs(nodeIDs) do
        local node = safeCall(C_Traits.GetNodeInfo, configID, nodeID)
        if type(node) == "table" and type(node.groupIDs) == "table" then
          local rank = tonumber(node.activeRank or node.ranksPurchased or node.currentRank) or 0
          for _, groupID in ipairs(node.groupIDs) do
            local i = indexOf[groupID]
            if i then
              spent[i] = spent[i] + rank
              break
            end
          end
        end
      end
      source = "nodes"
    end
  end
  return spent, names, "traits:" .. #groups .. "/" .. tostring(source)
end

-- The tree with the most points ("Protection"); trees tied for the most are joined
-- ("Holy/Protection"); nil before any point is spent.
local function topTree(spent, names)
  local best, top = {}, 0
  for i, points in ipairs(spent) do
    if points > top then
      best, top = { names[i] }, points
    elseif points == top and points > 0 then
      best[#best + 1] = names[i]
    end
  end
  if top == 0 then return nil end
  return table.concat(best, "/")
end

-- True when `name` is just the player's class ("Paladin"), which some clients (WoW
-- Forever) report as the "specialization" before any talents are chosen.
local function isClassName(name)
  if type(name) ~= "string" then return false end
  local className, classToken = UnitClass("player")
  return name == className or string.upper(name) == classToken
end

-- Talent spec: the talent tree with the most points, otherwise the chosen specialization
-- on clients without talent trees. Returns the spec name and points per tree
-- ("31/20/0"), both nil when there are no talents yet (or the client hasn't loaded them),
-- and a short note of what the client reported ("tabs:3 0/0/0 free:2 spec:1=Paladin"),
-- kept to diagnose missing specs.
local function getSpec()
  local notes = {}
  local bestName, talents

  local tabs = safeCall(GetNumTalentTabs)
  if type(tabs) == "number" and tabs > 0 then
    local points, bestPoints, total = {}, 0, 0
    for i = 1, tabs do
      -- Classic Era: name, icon, pointsSpent, ...  Wrath/Cata: id, name, description, icon, pointsSpent, ...
      local ok, r1, r2, r3, r4, r5 = pcall(GetTalentTabInfo, i)
      local tabName, spent
      if not ok then
        tabName, spent = nil, 0
      elseif type(r1) == "number" then
        tabName, spent = r2, r5
      else
        tabName, spent = r1, r3
      end
      spent = tonumber(spent) or 0
      points[#points + 1] = spent
      total = total + spent
      if spent > bestPoints and nonEmpty(tabName) then
        bestName, bestPoints = tabName, spent
      end
    end
    notes[#notes + 1] = "tabs:" .. tabs .. " " .. table.concat(points, "/")
    if total > 0 and bestName then talents = table.concat(points, "/") else bestName = nil end
  else
    notes[#notes + 1] = "tabs:" .. tostring(tabs)
  end

  -- WoW Forever: one class tree holding the three spec trees.
  if not bestName then
    local spent, clientNames, traitNote = getTraitTrees()
    if spent then
      local _, classToken = UnitClass("player")
      local known = TREE_NAMES[classToken]
      local names = {}
      for i = 1, #spent do
        names[i] = (known and #known == #spent and known[i]) or clientNames[i] or ("Tree " .. i)
      end
      traitNote = traitNote .. " " .. table.concat(spent, "/")
      bestName = topTree(spent, names)
      if bestName then talents = table.concat(spent, "/") end
    end
    notes[#notes + 1] = traitNote
  end

  local free = safeCall(UnitCharacterPoints, "player")
  if type(free) == "number" then notes[#notes + 1] = "free:" .. free end

  local specName
  local getSpecIndex = (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization) or GetSpecialization
  local specIndex = safeCall(getSpecIndex)
  if type(specIndex) == "number" and specIndex > 0 then
    local getSpecInfo = GetSpecializationInfo
      or (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo)
    if type(getSpecInfo) == "function" then
      local ok, _, name = pcall(getSpecInfo, specIndex)
      if ok then specName = nonEmpty(name) end
    end
    notes[#notes + 1] = "spec:" .. specIndex .. "=" .. tostring(specName)
    if isClassName(specName) then specName = nil end
  end

  -- Every specialization the class offers, e.g. "specs:3=Holy,Protection,Retribution".
  local numSpecs = safeCall(GetNumSpecializations)
  if type(numSpecs) == "number" and numSpecs > 0 then
    local getSpecInfo = GetSpecializationInfo
      or (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo)
    local specNames = {}
    for i = 1, math.min(numSpecs, 6) do
      local ok, _, name = false, nil, nil
      if type(getSpecInfo) == "function" then ok, _, name = pcall(getSpecInfo, i) end
      specNames[#specNames + 1] = (ok and nonEmpty(name)) or "?"
    end
    notes[#notes + 1] = "specs:" .. numSpecs .. "=" .. table.concat(specNames, ",")
  else
    notes[#notes + 1] = "specs:" .. tostring(numSpecs)
  end

  local note = table.concat(notes, " ")
  if bestName then return bestName, talents, note end
  if specName then return specName, nil, note end
  return nil, nil, note
end

-- Names of the talent-related game functions this client has, worked out once per
-- session and saved while no spec can be read, so support for new clients can be added.
-- Blizzard API functions are CamelCase globals (GetTalentInfo) or live in C_ tables
-- (C_ClassTalents.GetActiveConfigID); names with "_" are the game's own UI code.
local talentApiList
local function listTalentApis()
  if talentApiList then return talentApiList end
  local names = {}
  local function matches(name)
    return name:find("Talent") or name:find("Speciali") or name:find("Trait")
  end
  for key, value in pairs(_G) do
    if type(key) == "string" then
      if type(value) == "function" and not key:find("_") and matches(key) then
        names[#names + 1] = key
      elseif type(value) == "table" and key:sub(1, 2) == "C_" and matches(key) then
        for fnName, fn in pairs(value) do
          if type(fnName) == "string" and type(fn) == "function" then
            names[#names + 1] = key .. "." .. fnName
          end
        end
      end
    end
  end
  table.sort(names)
  talentApiList = table.concat(names, " ")
  if #talentApiList > 4000 then talentApiList = talentApiList:sub(1, 4000) end
  return talentApiList
end

-- Copies the last known spec into a new snapshot that has none (talent data can arrive
-- a moment after login), unless that spec was only the class name.
local function keepPreviousSpec(snapshot, previous)
  if snapshot.spec ~= nil or type(previous) ~= "table" then return end
  if previous.spec == nil or isClassName(previous.spec) then return end
  snapshot.spec, snapshot.talents = previous.spec, previous.talents
end

-- Returns nil when the client isn't reporting real character data. While logging out,
-- WoW Forever already answers UnitXPMax() = 0, GetXPExhaustion() = nil,
-- IsResting() = false and the level from the character list.
local function buildSnapshot()
  local key, name, realm = getCharKey()
  if not key then return nil end

  local level = UnitLevel("player") or 0
  local maxXP = UnitXPMax("player") or 0
  local maxLevel = getMaxLevel()
  local isMaxLevel = (maxLevel ~= nil and level >= maxLevel) or false
  if level <= 0 or (maxXP <= 0 and not isMaxLevel) then return nil end

  local restedXP = GetXPExhaustion() or 0
  local _, classToken = UnitClass("player")
  local _, raceToken = UnitRace("player")
  local tocVersion = select(4, GetBuildInfo())

  local spec, talents, talentInfo = getSpec()

  local restedPct = 0
  if maxXP > 0 then
    restedPct = (restedXP / maxXP) * 100
  end

  return key, {
    name = name,                                -- full name on WoW Forever ("Avendel Sunward")
    realm = realm,                              -- nil when the client doesn't report one
    class = classToken,                         -- e.g. "WARRIOR", "MAGE"
    race = raceToken,                           -- e.g. "Human", "NightElf"
    gender = UnitSex("player"),                 -- 2 = Male, 3 = Female
    faction = UnitFactionGroup("player"),       -- "Alliance" / "Horde"
    level = level,
    xp = UnitXP("player") or 0,
    restedXP = restedXP,
    maxXP = (maxXP > 0) and maxXP or 1,
    restedPct = restedPct,
    isResting = IsResting() and true or false,  -- true in an inn / capital city ("Zzz")
    spec = spec,                                -- e.g. "Fury"; nil before talents are spent
    talents = talents,                          -- points per tree, e.g. "31/20/0"
    talentInfo = talentInfo,                    -- what the client reported, for troubleshooting
    talentApis = (spec == nil) and listTalentApis() or nil, -- talent functions the client has
    isMaxLevel = isMaxLevel,
    xpDisabled = safeCall(IsXPUserDisabled) and true or false,
    timestamp = time(),                         -- Unix epoch in seconds
    toc = tocVersion,
    schema = SCHEMA_VERSION,
  }
end

-- Called once per real login (not on /reload or zoning). Stores the state saved at the
-- previous logout next to the state right after logging in, so the widget can measure
-- how fast rested XP actually accumulated while offline.
local function captureLogin()
  if type(RestedSyncDB) ~= "table" then return end
  local key, snapshot = buildSnapshot()
  if not key then
    pendingLogin = true -- try again with the next usable snapshot
    return
  end
  pendingLogin = false

  local previous = RestedSyncDB[key]
  snapshot.prevLogout = restedPoint(previous)
  keepPreviousSpec(snapshot, previous)
  snapshot.login = restedPoint(snapshot) -- nil at max level (no XP bar)
  if snapshot.login then snapshot.login.isResting = nil end
  RestedSyncDB[key] = snapshot
  charKey = key
  loginXP = snapshot.xp
end

local function saveSnapshot()
  if not inWorld or type(RestedSyncDB) ~= "table" then return end
  if pendingLogin then
    captureLogin()
    return
  end
  local key, snapshot = buildSnapshot()
  if not key then return end
  charKey = key

  -- Keep the login/logout pair recorded at the start of this session.
  local previous = RestedSyncDB[key]
  if type(previous) == "table" then
    snapshot.login = previous.login
    snapshot.prevLogout = previous.prevLogout
    keepPreviousSpec(snapshot, previous)
  end

  RestedSyncDB[key] = snapshot
end

-- At logout the character data is no longer reliable, so keep the last snapshot taken
-- in the world and only record when the character went offline.
local function markLogout()
  inWorld = false
  if type(RestedSyncDB) ~= "table" or not charKey then return end
  local entry = RestedSyncDB[charKey]
  if type(entry) == "table" then
    entry.timestamp = time()
  end
end

local function recheckLogin()
  if type(RestedSyncDB) ~= "table" or not charKey then return end
  local entry = RestedSyncDB[charKey]
  if type(entry) ~= "table" or type(entry.login) ~= "table" then return end
  -- Only refresh if no XP was earned yet (earning XP consumes rested XP).
  if (UnitXP("player") or 0) ~= loginXP then return end
  local _, snapshot = buildSnapshot()
  if not snapshot then return end
  entry.login.restedXP = snapshot.restedXP
  entry.login.maxXP = snapshot.maxXP
  entry.login.restedPct = snapshot.restedPct
  entry.login.level = snapshot.level
end

local function isRealLogin(isInitialLogin, isReloadingUi)
  if isReloadingUi then return false end
  if isInitialLogin ~= nil then return isInitialLogin and true or false end
  -- Older clients do not pass these arguments: treat it as a login unless the
  -- stored snapshot is only a few minutes old (which means this was a /reload).
  local key = getCharKey()
  local previous = key and RestedSyncDB[key]
  if type(previous) == "table" and type(previous.timestamp) == "number" then
    return (time() - previous.timestamp) > 120
  end
  return true
end

local function after(delay, fn)
  if C_Timer and C_Timer.After then C_Timer.After(delay, fn) end
end

frame:SetScript("OnEvent", function(_, event, arg1, arg2)
  if event == "ADDON_LOADED" then
    if arg1 == ADDON_NAME then
      if type(RestedSyncDB) ~= "table" then
        RestedSyncDB = {}
      end
      frame:UnregisterEvent("ADDON_LOADED")
    end
    return
  end

  if type(RestedSyncDB) ~= "table" then
    RestedSyncDB = {}
  end

  if event == "PLAYER_ENTERING_WORLD" then
    inWorld = true
    if isRealLogin(arg1, arg2) then
      captureLogin()
      after(LOGIN_RECHECK_DELAY, recheckLogin)
    else
      saveSnapshot()
    end
    if not ticker and C_Timer and C_Timer.NewTicker then
      ticker = C_Timer.NewTicker(REFRESH_INTERVAL, saveSnapshot)
    end
    return
  end

  if event == "PLAYER_LEAVING_WORLD" then
    inWorld = false -- loading screen or logout: ignore events until we're back
    return
  end

  if event == "PLAYER_LOGOUT" then
    markLogout()
    return
  end

  if event == "PLAYER_LEVEL_UP" then
    after(LEVEL_UP_DELAY, saveSnapshot)
    return
  end

  -- PLAYER_XP_UPDATE, PLAYER_UPDATE_RESTING, UPDATE_EXHAUSTION and talent changes
  saveSnapshot()
end)

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LEAVING_WORLD")
frame:RegisterEvent("PLAYER_XP_UPDATE")
frame:RegisterEvent("PLAYER_UPDATE_RESTING")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:RegisterEvent("UPDATE_EXHAUSTION")
frame:RegisterEvent("PLAYER_LOGOUT")
-- Talent events differ between game versions; unknown ones are skipped.
for _, event in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "PLAYER_SPECIALIZATION_CHANGED", "TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED" }) do
  pcall(frame.RegisterEvent, frame, event)
end
