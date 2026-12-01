-- Checks how RestedSync names characters and finds the realm on different clients.
--
--   lua5.1 tests/addon/realm-fallback.lua
--
-- WoW Forever characters have a first and a last name: UnitName("player") returns both
-- ("Avendel", "Sunward") and GetRealmName() returns "". Other clients return only the
-- name for the player and report the realm through GetRealmName().

UNKNOWNOBJECT = "Unknown"
MAX_PLAYER_LEVEL = 60
function time() return 1798000000 end
function UnitLevel() return 12 end
function UnitXP() return 100 end
function UnitXPMax() return 5000 end
function GetXPExhaustion() return 2500 end
function IsResting() return true end
function UnitClass() return "Paladin", "PALADIN", 2 end
function UnitRace() return "Human", "Human", 1 end
function UnitSex() return 2 end
function UnitFactionGroup() return "Alliance", "Alliance" end
function GetBuildInfo() return "1.60.1", "71139", "Nov 1 2026", 16001 end
function GetMaxPlayerLevel() return 60 end
C_Timer = { After = function() end }

local handler
function CreateFrame()
  return {
    SetScript = function(_, _, fn) handler = fn end,
    RegisterEvent = function() end,
    UnregisterEvent = function() end,
  }
end

-- Loads the addon fresh, logs in and out, and returns RestedSyncDB.
local function session()
  RestedSyncDB = nil
  local chunk = assert(loadfile("addon/RestedSync/RestedSync.lua"))
  chunk("RestedSync")
  handler(nil, "ADDON_LOADED", "RestedSync")
  handler(nil, "PLAYER_ENTERING_WORLD", true, false)
  handler(nil, "PLAYER_LOGOUT")
  return RestedSyncDB
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- realm: the expected realm, or false for "no realm saved".
local function expectOne(db, key, name, realm, label)
  assert(count(db) == 1, label .. ": expected 1 character, got " .. count(db))
  local entry = db[key]
  assert(type(entry) == "table", label .. ": missing entry " .. key)
  assert(entry.name == name, label .. ": name is " .. tostring(entry.name) .. ", expected " .. name)
  if realm then
    assert(entry.realm == realm, label .. ": realm is " .. tostring(entry.realm))
  else
    assert(entry.realm == nil, label .. ": realm should be empty, is " .. tostring(entry.realm))
  end
  assert(entry.restedXP == 2500, label .. ": restedXP is " .. tostring(entry.restedXP))
  print("ok   " .. label .. " -> [" .. key .. "] " .. entry.name .. (realm and (" @ " .. realm) or ""))
end

local function reset()
  GetNormalizedRealmName = nil
  UnitFullName = nil
end

-- 1. Usual clients: GetRealmName() works, UnitName() returns only the name.
reset()
function UnitName() return "Thrallina" end
function GetRealmName() return "Pyrewood Village" end
expectOne(session(), "Thrallina-Pyrewood Village", "Thrallina", "Pyrewood Village", "name + realm")

-- 2. WoW Forever: first and last name, no realm.
reset()
function UnitName() return "Avendel", "Sunward" end
function GetRealmName() return "" end
expectOne(session(), "Avendel-Sunward", "Avendel Sunward", false, "first + last name (WoW Forever)")

-- 3. WoW Forever where UnitFullName() repeats the last name: still not a realm.
reset()
function UnitFullName() return "Avendel", "Sunward" end
expectOne(session(), "Avendel-Sunward", "Avendel Sunward", false, "last name is never the realm")

-- 4. First + last name on a client that does report a realm.
reset()
function GetRealmName() return "Faerlina" end
function UnitName() return "Lydon", "Faol" end
expectOne(session(), "Lydon-Faol", "Lydon Faol", "Faerlina", "first + last name with realm")

-- 5. Only GetNormalizedRealmName() knows the realm.
reset()
function UnitName() return "Brumdor" end
function GetRealmName() return "" end
function GetNormalizedRealmName() return "Thunderbeard" end
expectOne(session(), "Brumdor-Thunderbeard", "Brumdor", "Thunderbeard", "GetNormalizedRealmName")

-- 6. Only UnitFullName() knows the realm.
reset()
function UnitName() return "Kro" end
function UnitFullName() return "Kro", "Vek" end
expectOne(session(), "Kro-Vek", "Kro", "Vek", "UnitFullName")

-- 7. One name and no realm anywhere: save nothing rather than guess.
reset()
function UnitName() return "Nixie" end
function UnitFullName() return "Nixie", nil end
local db = session()
assert(count(db) == 0, "no realm: expected nothing saved, got " .. count(db))
print("ok   one name, no realm -> nothing saved")

print("all name/realm checks passed")
