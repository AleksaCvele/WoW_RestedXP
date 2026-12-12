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

-- What the client reported is noted, e.g. points not spent yet.
function UnitCharacterPoints() return 3, 0 end
fire("PLAYER_XP_UPDATE", "player")
check(entry().talentInfo == "tabs:3 0/0/0 traits:none free:3 specs:nil", "talentInfo is " .. tostring(entry().talentInfo))
UnitCharacterPoints = nil
print("ok   talent note records unspent points")

-- Wrath/Cata layout: id, name, description, icon, pointsSpent, ...
function GetTalentTabInfo(i) local t = tabs[i]; return 100 + i, t[1], "desc", "icon", t[2], "bg" end
tabs = { { "Arms", 31 }, { "Fury", 20 }, { "Protection", 0 } }
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == "Arms" and entry().talents == "31/20/0", "Wrath layout: " .. tostring(entry().spec))
print("ok   tree with the most points (Wrath/Cata layout)")

-- WoW Forever reports the class itself as specialization 1: ignore it and use the trees.
function GetSpecialization() return 1 end
function GetSpecializationInfo(i) return 1000 + i, "Warrior" end
tabs = { { "Arms", 0 }, { "Fury", 0 }, { "Protection", 0 } }
RestedSyncDB["Kro-Vek"].spec, RestedSyncDB["Kro-Vek"].talents = "Warrior", nil
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == nil, "class name kept as spec: " .. tostring(entry().spec))
check(entry().talentApis and entry().talentApis:find("GetTalentTabInfo"), "talentApis is " .. tostring(entry().talentApis))
check(entry().talentInfo == "tabs:3 0/0/0 traits:none spec:1=Warrior specs:nil", "talentInfo is " .. tostring(entry().talentInfo))
tabs = { { "Arms", 0 }, { "Fury", 0 }, { "Protection", 3 } }
fire("CHARACTER_POINTS_CHANGED")
check(entry().spec == "Protection" and entry().talents == "0/0/3", "tree not used next to class spec: " .. tostring(entry().spec))
print("ok   class name reported as specialization is ignored")

-- Modern clients without talent trees: the chosen specialization.
tabs = nil
function GetSpecialization() return 2 end
function GetSpecializationInfo(i) return 72, ({ "Arms", "Fury", "Protection" })[i] end
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == "Fury", "specialization not used: " .. tostring(entry().spec))
print("ok   chosen specialization on modern clients")

-- Newer clients only have C_SpecializationInfo.GetSpecializationInfo.
GetSpecialization, GetSpecializationInfo = nil, nil
C_SpecializationInfo = {
  GetSpecialization = function() return 3 end,
  GetSpecializationInfo = function(i) return 73, ({ "Arms", "Fury", "Protection" })[i] end,
}
function GetNumSpecializations() return 3 end
fire("PLAYER_TALENT_UPDATE")
check(entry().spec == "Protection" and entry().talentInfo == "tabs:0 traits:none spec:3=Protection specs:3=Arms,Fury,Protection", "C_SpecializationInfo not used: " .. tostring(entry().talentInfo))
print("ok   C_SpecializationInfo specialization")

-- WoW Forever: one C_Traits class tree; the talent window's three groups are the spec trees.
-- Its specialization API answers 1 = the class for every character.
C_SpecializationInfo = {
  GetSpecialization = function() return 1 end,
  GetSpecializationInfo = function() return 1001, "Warrior" end,
}
function GetNumSpecializations() return 1 end
local groupSpent = { 1, 0, 3 }
C_ClassTalents = { GetActiveConfigID = function() return 77 end }
C_Traits = {
  GetConfigInfo = function(id) return id == 77 and { treeIDs = { 1117 } } or nil end,
  GetGroupDisplayInfoByTreeID = function(tree)
    if tree ~= 1117 then return nil end
    return { { groupID = 501 }, { groupID = 502 }, { groupID = 503 } }
  end,
  GetGroupCurrencyInfo = function(cfg, ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = { traitNodeGroupID = id, currencyInfos = { { spent = groupSpent[i] } } } end
    return out
  end,
}
fire("TRAIT_CONFIG_UPDATED", 77)
check(entry().spec == "Protection" and entry().talents == "1/0/3", "Forever tree: " .. tostring(entry().spec) .. " " .. tostring(entry().talents))
check(entry().talentInfo == "tabs:0 traits:3/currency 1/0/3 spec:1=Warrior specs:1=Warrior", "talentInfo is " .. tostring(entry().talentInfo))
check(entry().talentApis == nil, "talentApis kept while the spec is known")
print("ok   WoW Forever: tree with the most points (tree totals)")

groupSpent = { 2, 2, 0 }
fire("TRAIT_CONFIG_UPDATED", 77)
check(entry().spec == "Arms/Fury" and entry().talents == "2/2/0", "tie: " .. tostring(entry().spec))
print("ok   WoW Forever: tied trees are both named")

-- No tree totals: add up the ranks bought per tree.
C_Traits.GetGroupCurrencyInfo = nil
C_Traits.GetTreeNodes = function() return { 11, 12, 13, 14 } end
C_Traits.GetNodeInfo = function(_, node)
  return ({
    [11] = { groupIDs = { 501 }, activeRank = 1 },
    [12] = { groupIDs = { 503 }, activeRank = 2 },
    [13] = { groupIDs = { 503 }, ranksPurchased = 3 },
    [14] = { groupIDs = { 999 }, activeRank = 5 },
  })[node]
end
fire("TRAIT_CONFIG_UPDATED", 77)
check(entry().spec == "Protection" and entry().talents == "1/0/5", "node ranks: " .. tostring(entry().talents))
print("ok   WoW Forever: tree with the most points (talent ranks)")

-- Before any point is spent there is no spec.
C_Traits.GetNodeInfo = function() return { groupIDs = { 501 }, activeRank = 0 } end
RestedSyncDB["Kro-Vek"].spec = nil
fire("TRAIT_CONFIG_UPDATED", 77)
check(entry().spec == nil, "spec without points: " .. tostring(entry().spec))
print("ok   WoW Forever: no spec before talents are spent")

print("all talent checks passed")
