-- Checks that RestedSync records the talent spec: the tree with the most points on
-- talent-tree clients (both GetTalentTabInfo return layouts), the chosen
-- specialization on modern clients, and the last known spec when talent data is
-- not loaded yet.
--
--   lua5.1 tests/addon/talents.lua

local now = 1798000000
UNKNOWNOBJECT = "Unknown"
MAX_PLAYER_LEVEL = 60
function time() return now end
function UnitName() return "Kro", "Vek" end
function GetRealmName() return "" end
function UnitLevel() return 20 end
function UnitXP() return 100 end
function UnitXPMax() return 9000 end
function GetXPExhaustion() return 1500 end
function IsResting() return true end
function UnitClass() return "Warrior", "WARRIOR", 1 end
function UnitRace() return "Orc", "Orc", 2 end
function UnitSex() return 2 end
function UnitFactionGroup() return "Horde", "Horde" end
function GetBuildInfo() return "1.60.1", "71139", "Nov 1 2026", 16001 end
function GetMaxPlayerLevel() return 60 end
C_Timer = { After = function() end }

local registered = {}
local handler
function CreateFrame()
  return {
    SetScript = function(_, _, fn) handler = fn end,
    RegisterEvent = function(_, event)
      if event == "PLAYER_SPECIALIZATION_CHANGED" then error("unknown event " .. event) end
      registered[event] = true
    end,
    UnregisterEvent = function() end,
  }
end
local function fire(event, ...) handler(nil, event, ...) end
local function check(cond, msg) if not cond then error(msg, 2) end end

local function loadAddon()
  local chunk = assert(loadfile("addon/RestedSync/RestedSync.lua"))
  chunk("RestedSync")
  fire("ADDON_LOADED", "RestedSync")
end
local function entry() return RestedSyncDB["Kro-Vek"] end

-- Classic Era layout: name, icon, pointsSpent, background
local tabs
function GetNumTalentTabs() return tabs and #tabs or 0 end
function GetTalentTabInfo(i) local t = tabs[i]; return t[1], "icon", t[2], "bg" end

RestedSyncDB = {}
loadAddon()
check(registered.CHARACTER_POINTS_CHANGED, "talent event not registered")
tabs = { { "Arms", 5 }, { "Fury", 11 }, { "Protection", 0 } }
fire("PLAYER_ENTERING_WORLD", true, false)
check(entry().spec == "Fury", "spec is " .. tostring(entry().spec) .. ", expected Fury")
check(entry().talents == "5/11/0", "talents are " .. tostring(entry().talents))
print("ok   tree with the most points (Classic Era layout)")

-- A respec shows up on the next talent event.
tabs = { { "Arms", 2 }, { "Fury", 0 }, { "Protection", 14 } }
fire("CHARACTER_POINTS_CHANGED")
check(entry().spec == "Protection", "respec not recorded: " .. tostring(entry().spec))
print("ok   respec is recorded")

-- Talent data not loaded yet: keep the last known spec.
tabs = { { "Arms", 0 }, { "Fury", 0 }, { "Protection", 0 } }
now = now + 3600
loadAddon()
fire("PLAYER_ENTERING_WORLD", true, false)
check(entry().spec == "Protection" and entry().talents == "2/0/14", "last known spec was lost")
fire("PLAYER_XP_UPDATE", "player")
check(entry().spec == "Protection", "last known spec lost on refresh")
print("ok   last known spec kept while talents are not loaded")

-- Wrath/Cata layout: id, name, description, icon, pointsSpent, ...
function GetTalentTabInfo(i) local t = tabs[i]; return 100 + i, t[1], "desc", "icon", t[2], "bg" end
tabs = { { "Arms", 31 }, { "Fury", 20 }, { "Protection", 0 } }
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == "Arms" and entry().talents == "31/20/0", "Wrath layout: " .. tostring(entry().spec))
print("ok   tree with the most points (Wrath/Cata layout)")

-- Modern clients: the chosen specialization wins.
function GetSpecialization() return 2 end
function GetSpecializationInfo(i) return 72, ({ "Arms", "Fury", "Protection" })[i] end
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == "Fury", "specialization not used: " .. tostring(entry().spec))
print("ok   chosen specialization on modern clients")

print("all talent checks passed")
