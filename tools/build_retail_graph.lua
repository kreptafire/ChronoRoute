-- Offline Quest Graph compiler for WoW Retail (reads all BtWQuests* addon databases).
-- Usage: lua.exe tools/build_retail_graph.lua

local RETAIL_ADDONS = "d:\\Games\\World of Warcraft\\_retail_\\Interface\\AddOns"
local OUT_PATH = "Data/Graph_Retail.lua"

-- Auto-vivifying namespace proxy so BtWQuests zone scripts resolve all Constant.* lookups cleanly
local function makeAutoTable()
    return setmetatable({}, {
        __index = function(t, k)
            local child = makeAutoTable()
            rawset(t, k, child)
            return child
        end,
        __call = function()
            return ""
        end,
    })
end

local capturedQuests = {}
local capturedNPCs = {}
local capturedObjects = {}
local prereqEdges = {} -- [questID] = { preQuestID -> true }

local function AddPrereq(qID, preID)
    if type(qID) ~= "number" or type(preID) ~= "number" or qID <= 0 or preID <= 0 or qID == preID then
        return
    end
    local bucket = prereqEdges[qID]
    if not bucket then
        bucket = {}
        prereqEdges[qID] = bucket
    end
    bucket[preID] = true
end

local function MergeLocs(dst, src)
    if type(src) ~= "table" then return end
    for uiMapID, pts in pairs(src) do
        if type(uiMapID) == "number" and type(pts) == "table" then
            for _, pt in ipairs(pts) do
                if type(pt) == "table" and type(pt.x) == "number" and type(pt.y) == "number" then
                    local nx = pt.x <= 1.0 and math.floor(pt.x * 10000 + 0.5) / 100 or math.floor(pt.x * 100 + 0.5) / 100
                    local ny = pt.y <= 1.0 and math.floor(pt.y * 10000 + 0.5) / 100 or math.floor(pt.y * 100 + 0.5) / 100
                    dst[#dst + 1] = { m = uiMapID, x = nx, y = ny }
                    break
                end
            end
        end
    end
end

_G.GetLocale = function() return "enUS" end
_G.format = string.format
_G.GetAchievementCriteriaInfoByID = function() return "", nil, false end
_G.GetBuildInfo = function() return "12.1.5", "1", "Jan 1", 120105 end
_G.IsAddOnLoaded = function() return true end
_G.C_AddOns = { IsAddOnLoaded = function() return true end }
_G.UnitFactionGroup = function() return "Alliance" end
_G.UnitLevel = function() return 80 end
_G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end }
_G.C_Map = { GetMapInfo = function(id) return { name = "Map " .. tostring(id) } end }
_G.CreateFromMixins = function(...)
    local out = {}
    for i = 1, select("#", ...) do
        local m = select(i, ...)
        if type(m) == "table" then
            for k, v in pairs(m) do out[k] = v end
        end
    end
    return out
end
_G.BtWQuests_GetMapName = function(id) return "Map " .. tostring(id) end
_G.BtWQuests_GetAreaName = function(id) return "Area " .. tostring(id) end
_G.BtWQuests_GetAchievementName = function(id) return "Achievement " .. tostring(id) end
_G.LOCALIZED_CLASS_NAMES_MALE = setmetatable({}, { __index = function(_, k) return tostring(k) end })
_G.BtWQuests_GetAchievementNameDelayed = function(id) return "Achievement " .. tostring(id) end
_G.BtWQuests_GetAchievementCriteriaNameDelayed = function(id) return "Criteria " .. tostring(id) end
_G.BtWQuests_GetFactionName = function(id) return "Faction " .. tostring(id) end
_G.BtWQuests_GetCurrencyName = function(id) return "Currency " .. tostring(id) end
_G.BtWQuests_GetItemNameDelayed = function(id) return "Item " .. tostring(id) end
_G.BtWQuests_GetSpellName = function(id) return "Spell " .. tostring(id) end
_G.BtWQuests_GetQuestName = function(id) return "Quest " .. tostring(id) end
_G.BtWQuests_GetRaceName = function(id) return "Race " .. tostring(id) end
_G.BtWQuests_GetClassName = function(id) return "Class " .. tostring(id) end
_G.C_Spell = { GetSpellInfo = function(id) return { name = "Spell " .. tostring(id) } end }
_G.C_Item = { GetItemNameByID = function(id) return "Item " .. tostring(id) end }
_G.C_Map = setmetatable({ GetMapInfo = function(id) return { name = "Map " .. tostring(id) } end }, {
    __index = function() return function() return {} end end,
})
_G.C_QuestLine = setmetatable({}, { __index = function() return function() return {} end end })
_G.BtWQuestsCharacters = setmetatable({}, { __index = function() return function() return {} end end })

local BtWQuests = setmetatable({
    Constant = makeAutoTable(),
    L = setmetatable({}, { __index = function(_, k) return k end }),
    Database = setmetatable({}, {
        __index = function()
            return function() end
        end,
    }),
    Locations = makeAutoTable(),
    Characters = makeAutoTable(),
    GetMapName = function(_, id) return "Map " .. tostring(id) end,
}, {
    __index = function()
        return function() return "" end
    end,
})
BtWQuests.Constant.Expansions = {
    Classic = 1, TheBurningCrusade = 2, WrathOfTheLichKing = 3, Cataclysm = 4,
    MistsOfPandaria = 5, WarlordsOfDraenor = 6, Legion = 7, BattleForAzeroth = 8,
    Shadowlands = 9, Dragonflight = 10, TheWarWithin = 11, Midnight = 12,
}
BtWQuests.Constant.Faction = { Alliance = 1, Horde = 2 }
BtWQuests.Constant.Restrictions = {
    Alliance = { type = "faction", id = 1 },
    Horde = { type = "faction", id = 2 },
}

local DB = BtWQuests.Database
_G.BtWQuests = BtWQuests
_G.BtWQuestsDatabase = DB
_G.BtWQuestsL = BtWQuests.L

function DB:AddExpansion(...) end
function DB:AddCategory(...) end
function DB:AddMap(...) end
function DB:AddMapItems(...) end
function DB:AddContinent(...) end
function DB:AddChainsTable(...) end
function DB:AddQuestsTable(tbl)
    if type(tbl) ~= "table" then return end
    for id, row in pairs(tbl) do
        if type(id) == "number" and type(row) == "table" then
            local existing = capturedQuests[id] or { qid = id }
            if type(row.name) == "string" and row.name ~= "" then existing.name = row.name end
            if type(row.source) == "table" then existing.source = row.source end
            if type(row.rewards) == "table" then
                for _, rw in ipairs(row.rewards) do
                    if type(rw) == "table" then
                        if rw.type == "experience" then
                            if type(rw.amounts) == "table" and #rw.amounts > 0 then
                                existing.xp = math.max(existing.xp or 0, rw.amounts[1] or 0)
                            elseif type(rw.amount) == "number" then
                                existing.xp = math.max(existing.xp or 0, rw.amount)
                            end
                            if type(rw.minLevel) == "number" then existing.minLevel = rw.minLevel end
                            if type(rw.maxLevel) == "number" then existing.maxLevel = rw.maxLevel end
                        elseif rw.type == "reputation" and type(rw.id) == "number" and (rw.amount or 0) > 0 then
                            existing.repReward = existing.repReward or {}
                            existing.repReward[#existing.repReward + 1] = { rw.id, rw.amount }
                        end
                    end
                end
            end
            capturedQuests[id] = existing
        end
    end
end

function DB:AddNPCsTable(tbl)
    if type(tbl) ~= "table" then return end
    for id, row in pairs(tbl) do
        if type(id) == "number" and type(row) == "table" and type(row.locations) == "table" then
            local locs = {}
            MergeLocs(locs, row.locations)
            if #locs > 0 then
                capturedNPCs[id] = locs
            end
        end
    end
end

function DB:AddObjectsTable(tbl)
    if type(tbl) ~= "table" then return end
    for id, row in pairs(tbl) do
        if type(id) == "number" and type(row) == "table" and type(row.locations) == "table" then
            local locs = {}
            MergeLocs(locs, row.locations)
            if #locs > 0 then
                capturedObjects[id] = locs
            end
        end
    end
end

local function ExtractRestrictionFaction(restr, out)
    if type(restr) ~= "table" then return end
    if restr.type == "faction" then
        if restr.id == 1 then out.Alliance = true end
        if restr.id == 2 then out.Horde = true end
        return
    end
    for _, v in ipairs(restr) do
        ExtractRestrictionFaction(v, out)
    end
end

function DB:AddChain(chainId, chain)
    if type(chain) ~= "table" or type(chain.items) ~= "table" then return end
    local chainMinLevel
    if type(chain.range) == "table" and type(chain.range[1]) == "number" then
        chainMinLevel = chain.range[1]
    end
    if type(chain.prerequisites) == "table" and chain.prerequisites.type == "level" and type(chain.prerequisites.level) == "number" then
        chainMinLevel = chainMinLevel or chain.prerequisites.level
    end
    local factions = {}
    ExtractRestrictionFaction(chain.restrictions, factions)
    local onlyAlliance = factions.Alliance and not factions.Horde
    local onlyHorde = factions.Horde and not factions.Alliance

    local itemQuestByIdx = {}
    for idx, item in ipairs(chain.items) do
        if type(item) == "table" and item.type == "quest" and type(item.id) == "number" and item.id > 0 then
            itemQuestByIdx[idx] = item.id
            local rec = capturedQuests[item.id] or { qid = item.id }
            if not rec.minLevel and chainMinLevel then rec.minLevel = chainMinLevel end
            if onlyAlliance and not rec.faction then rec.faction = "Alliance" end
            if onlyHorde and not rec.faction then rec.faction = "Horde" end
            if type(item.x) == "number" then rec.chainOrder = true end
            capturedQuests[item.id] = rec
        end
    end

    for idx, item in ipairs(chain.items) do
        local fromQ = itemQuestByIdx[idx]
        if fromQ and type(item.connections) == "table" then
            for _, offset in ipairs(item.connections) do
                local toQ = type(offset) == "number" and itemQuestByIdx[idx + offset]
                if toQ then
                    AddPrereq(toQ, fromQ)
                end
            end
        end
    end
end

-- Discover all BtWQuests* TOC files and execute their non-localization Lua files
local tocPipe = assert(io.popen('dir /s /b "' .. RETAIL_ADDONS .. '\\BtWQuests*.toc"'))
local tocPaths = {}
for line in tocPipe:lines() do
    tocPaths[#tocPaths + 1] = line
end
tocPipe:close()
table.sort(tocPaths)

local loadedFiles = 0
local loadedErrors = 0
local sampleErrs = {}
for _, tocPath in ipairs(tocPaths) do
    local baseDir = tocPath:match("^(.*)[\\/][^\\/]+$")
    local f = io.open(tocPath, "r")
    if f then
        for line in f:lines() do
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" and trimmed:match("%.lua$") then
                if not trimmed:match("Localization%.") and not trimmed:match("Index%.")
                    and not trimmed:match("Quests%.%a%a%a%a%.lua")
                    and not trimmed:match("NPCs%.%a%a%a%a%.lua")
                    and not trimmed:match("Objects%.%a%a%a%a%.lua")
                    and not trimmed:match("^BtWQuests")
                    and not trimmed:match("^Pin")
                    and not trimmed:match("^UI")
                    and not trimmed:match("^Waypoints")
                    and not trimmed:match("^LibStub")
                then
                    local fullPath = baseDir .. "\\" .. trimmed:gsub("/", "\\")
                    local fn = loadfile(fullPath)
                    if fn then
                        local ok, err = pcall(fn, "BtWQuests", BtWQuests)
                        loadedFiles = loadedFiles + 1
                        if not ok then
                            loadedErrors = loadedErrors + 1
                            if #sampleErrs < 8 then
                                sampleErrs[#sampleErrs + 1] = trimmed .. ": " .. tostring(err)
                            end
                        end
                    end
                end
            end
        end
        f:close()
    end
end
for _, e in ipairs(sampleErrs) do print("  SKIP:", e) end

-- Build children adjacency for chainDepth & downstreamXP, and index byZone
local children = {}
local byZone = {}
local repUnlockers = {}
local edgeCount = 0
local coordCount = 0

for qid, rec in pairs(capturedQuests) do
    local pres = {}
    if prereqEdges[qid] then
        for preId in pairs(prereqEdges[qid]) do
            pres[#pres + 1] = preId
            children[preId] = children[preId] or {}
            children[preId][qid] = true
            edgeCount = edgeCount + 1
        end
        table.sort(pres)
    end
    rec.prereqAll = pres

    local locs = {}
    if type(rec.source) == "table" and type(rec.source.id) == "number" then
        local srcTable = rec.source.type == "object" and capturedObjects or capturedNPCs
        for _, pt in ipairs(srcTable[rec.source.id] or {}) do
            locs[#locs + 1] = { m = pt.m, x = pt.x, y = pt.y, id = rec.source.id }
            byZone[pt.m] = byZone[pt.m] or {}
            byZone[pt.m][qid] = true
        end
    end
    rec.starters = locs
    if #locs > 0 then
        coordCount = coordCount + 1
        rec.zoneMapID = locs[1].m
    end
    for _, repPair in ipairs(rec.repReward or {}) do
        repUnlockers[repPair[1]] = repUnlockers[repPair[1]] or {}
        repUnlockers[repPair[1]][qid] = true
    end
end

local depthMemo, dxpMemo = {}, {}
local function computeChain(qid, stack)
    if depthMemo[qid] then return depthMemo[qid], dxpMemo[qid] end
    if stack[qid] then return 0, 0 end
    stack[qid] = true
    local maxD, totalDXP = 0, 0
    for cid in pairs(children[qid] or {}) do
        local cRec = capturedQuests[cid]
        local d, sdxp = computeChain(cid, stack)
        if d + 1 > maxD then maxD = d + 1 end
        if cRec then
            totalDXP = totalDXP + (cRec.xp or 0) + 0.6 * sdxp
        end
    end
    stack[qid] = nil
    depthMemo[qid] = maxD
    dxpMemo[qid] = math.floor(totalDXP + 0.5)
    return maxD, dxpMemo[qid]
end
for qid in pairs(capturedQuests) do computeChain(qid, {}) end

local function luaStr(s)
    return string.format("%q", tostring(s or "")):gsub("\\\n", "\\n"):gsub("\r", "")
end

local sortedIds = {}
for qid in pairs(capturedQuests) do sortedIds[#sortedIds + 1] = qid end
table.sort(sortedIds)

local out = assert(io.open(OUT_PATH, "w"))
out:write("-- AUTO-GENERATED OFFLINE BY tools/build_retail_graph.lua. DO NOT EDIT BY HAND.\n")
out:write("local _, CR = ...\n")
out:write("CR = CR or _G.ChronoRoute\n")
out:write("CR.PrebuiltGraphs = CR.PrebuiltGraphs or {}\n")
out:write("local Q, Z, R = {}, {}, {}\n")

local CHUNK_SIZE = 250
for startIdx = 1, #sortedIds, CHUNK_SIZE do
    out:write("do\n")
    local endIdx = math.min(#sortedIds, startIdx + CHUNK_SIZE - 1)
    for i = startIdx, endIdx do
        local q = capturedQuests[sortedIds[i]]
        local fields = {
            "n=" .. luaStr(q.name or ("Quest " .. q.qid)),
            "ml=" .. tostring(q.minLevel or 1),
            "ql=" .. tostring(q.minLevel or 1),
        }
        if q.maxLevel then fields[#fields + 1] = "xl=" .. tostring(q.maxLevel) end
        if q.zoneMapID then fields[#fields + 1] = "z=" .. tostring(q.zoneMapID) end
        if q.faction == "Alliance" then fields[#fields + 1] = 'fc="Alliance"' end
        if q.faction == "Horde" then fields[#fields + 1] = 'fc="Horde"' end
        if (q.xp or 0) > 0 then fields[#fields + 1] = "xp=" .. tostring(q.xp) end
        if q.prereqAll and #q.prereqAll > 0 then
            fields[#fields + 1] = "pa={" .. table.concat(q.prereqAll, ",") .. "}"
        end
        if q.repReward and #q.repReward > 0 then
            local parts = {}
            for _, p in ipairs(q.repReward) do parts[#parts + 1] = "{" .. p[1] .. "," .. p[2] .. "}" end
            fields[#fields + 1] = "rr={" .. table.concat(parts, ",") .. "}"
        end
        local cd, dx = depthMemo[q.qid] or 0, dxpMemo[q.qid] or 0
        if cd > 0 then fields[#fields + 1] = "cd=" .. tostring(cd) end
        if dx > 0 then fields[#fields + 1] = "dx=" .. tostring(dx) end
        if q.starters and #q.starters > 0 then
            local locParts = {}
            for k = 1, math.min(#q.starters, 3) do
                local l = q.starters[k]
                locParts[#locParts + 1] = string.format("{m=%d,x=%.2f,y=%.2f,id=%d}", l.m, l.x, l.y, l.id)
            end
            fields[#fields + 1] = "st={" .. table.concat(locParts, ",") .. "}"
        end
        out:write(string.format("Q[%d]={%s}\n", q.qid, table.concat(fields, ",")))
    end
    out:write("end\n")
end

local zoneKeys = {}
for z in pairs(byZone) do zoneKeys[#zoneKeys + 1] = z end
table.sort(zoneKeys)
for startIdx = 1, #zoneKeys, 50 do
    out:write("do\n")
    for i = startIdx, math.min(#zoneKeys, startIdx + 49) do
        local z = zoneKeys[i]
        local qlist = {}
        for qid in pairs(byZone[z]) do qlist[#qlist + 1] = qid end
        table.sort(qlist)
        out:write(string.format("Z[%d]={%s}\n", z, table.concat(qlist, ",")))
    end
    out:write("end\n")
end

out:write("do\n")
local repKeys = {}
for fid in pairs(repUnlockers) do repKeys[#repKeys + 1] = fid end
table.sort(repKeys)
for _, fid in ipairs(repKeys) do
    local qlist = {}
    for qid in pairs(repUnlockers[fid]) do qlist[#qlist + 1] = qid end
    table.sort(qlist)
    out:write(string.format("R[%d]={%s}\n", fid, table.concat(qlist, ",")))
end
out:write("end\n")

out:write("CR.PrebuiltGraphs.retail = {\n")
out:write(string.format('    meta = { flavor = "retail", questCount = %d, prereqEdges = %d, zones = %d },\n',
    #sortedIds, edgeCount, #zoneKeys))
out:write("    quests = Q,\n")
out:write("    byZone = Z,\n")
out:write("    repUnlockers = R,\n")
out:write("}\n")
out:close()

print(string.format("Built %s from %d BtWQuests files (%d skipped/pcall errs): %d quests (%d with coords), %d prereq edges, %d zones.",
    OUT_PATH, loadedFiles, loadedErrors, #sortedIds, coordCount, edgeCount, #zoneKeys))
