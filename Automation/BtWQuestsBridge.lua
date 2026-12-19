-- Hierarchical BtWQuests -> ChronoRoute integration (Zones, Campaigns/Chains, and Individual Quests).
-- Hooks BtWQuestsFrame and category/chain/quest mixins cleanly without modifying BtWQuests files.
local _, CR = ...
CR = CR or _G.ChronoRoute

CR.Automation = CR.Automation or {}
local Bridge = {
    ICON = "Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga",
    _hooked = false,
    _hookedMixins = {},
    _addonLoadedFrame = nil,
}
CR.Automation.BtWQuestsBridge = Bridge
_G.ChronoRouteBtWQuests = Bridge

local function GetDB()
    return _G.BtWQuestsDatabase
end

local function GetPlayer(explicitChar)
    if explicitChar then return explicitChar end
    local chars = _G.BtWQuestsCharacters
    if type(chars) == "table" and type(chars.GetPlayer) == "function" then
        local ok, p = pcall(chars.GetPlayer, chars)
        if ok then return p end
    end
    return nil
end

local function SafeCall(obj, method, ...)
    if type(obj) ~= "table" or type(obj[method]) ~= "function" then
        return nil
    end
    local ok, res = pcall(obj[method], obj, ...)
    if ok then return res end
    return nil
end

local function SafeGetName(obj, character, fallback)
    local name = SafeCall(obj, "GetName", character)
    if type(name) == "string" and name ~= "" then
        return name
    end
    return fallback
end

local function IsQuestDone(qID, character)
    if CR.IsQuestCompleted and CR.IsQuestCompleted(qID, CR.lastSnapshot) then
        return true
    end
    if character and type(character.IsQuestCompleted) == "function" then
        local ok, done = pcall(character.IsQuestCompleted, character, qID)
        if ok and done == true then return true end
    end
    return false
end

local function WalkNextQuests(startItem, character)
    local out = {}
    if not startItem then return out end
    local num = SafeCall(startItem, "GetNumConnections") or 0
    for i = 1, num do
        local conn = SafeCall(startItem, "GetConnection", i)
        if type(conn) == "table" then
            local target = conn
            if type(conn.GetTarget) == "function" then
                target = SafeCall(conn, "GetTarget") or conn
            end
            if type(target) == "table" and SafeCall(target, "GetType") == "quest" then
                local qID = SafeCall(target, "GetID")
                if type(qID) == "number" and qID > 0 then
                    out[#out + 1] = { item = target, questID = qID }
                end
            end
        end
    end
    return out
end

local function CollectReachableQuestIDs(startItem, startQuestID, character)
    local reachable = {}
    if type(startQuestID) == "number" and startQuestID > 0 then
        reachable[startQuestID] = true
    end
    local queue = { startItem }
    local visitedItems = { [startItem] = true }
    local head = 1
    while head <= #queue do
        local cur = queue[head]
        head = head + 1
        for _, nextEntry in ipairs(WalkNextQuests(cur, character)) do
            local qID = nextEntry.questID
            reachable[qID] = true
            if nextEntry.item and not visitedItems[nextEntry.item] then
                visitedItems[nextEntry.item] = true
                queue[#queue + 1] = nextEntry.item
            end
        end
    end
    return reachable
end

local function CollectFromChainInto(chain, character, outIDs, seenIDs, filterSet, visitedChains)
    if not chain or type(chain.GetID) ~= "function" then return end
    local chainID = SafeCall(chain, "GetID")
    if not chainID or visitedChains[chainID] then return end
    visitedChains[chainID] = true

    if type(chain.IsValidForCharacter) == "function" and SafeCall(chain, "IsValidForCharacter", character) == false then
        return
    end

    local numItems = SafeCall(chain, "GetNumItems") or 0
    for i = 1, numItems do
        local item = SafeCall(chain, "GetItem", i, character)
        if item then
            local valid = (type(item.IsValidForCharacter) ~= "function") or (SafeCall(item, "IsValidForCharacter", character) ~= false)
            local vis = (type(item.Visible) ~= "function") or (SafeCall(item, "Visible", character) ~= false)
            if valid and vis then
                local t = SafeCall(item, "GetType")
                if t == "quest" then
                    local qID = tonumber(SafeCall(item, "GetID"))
                    if qID and qID > 0 and (not filterSet or filterSet[qID]) and not seenIDs[qID] then
                        seenIDs[qID] = true
                        if not IsQuestDone(qID, character) then
                            outIDs[#outIDs + 1] = qID
                        end
                    end
                elseif t == "chain" then
                    local db = GetDB()
                    local target = SafeCall(item, "GetTarget") or (db and SafeCall(db, "GetChainByID", SafeCall(item, "GetID")))
                    if target then
                        CollectFromChainInto(target, character, outIDs, seenIDs, filterSet, visitedChains)
                    end
                end
            end
        end
    end
end

function Bridge:CollectQuestsForChain(chainID, character, opts)
    opts = opts or {}
    local db = GetDB()
    character = GetPlayer(character)
    local cid = tonumber(chainID)
    if not db or not cid then return {}, nil end
    local chain = SafeCall(db, "GetChainByID", cid)
    if not chain then return {}, nil end

    local filterSet = nil
    if opts.startQuestID then
        local startQ = tonumber(opts.startQuestID)
        local numItems = SafeCall(chain, "GetNumItems") or 0
        for i = 1, numItems do
            local item = SafeCall(chain, "GetItem", i, character)
            if item and SafeCall(item, "GetType") == "quest" and tonumber(SafeCall(item, "GetID")) == startQ then
                filterSet = CollectReachableQuestIDs(item, startQ, character)
                break
            end
        end
        if not filterSet and startQ then
            filterSet = { [startQ] = true }
        end
    end

    local outIDs, seenIDs, visitedChains = {}, {}, {}
    CollectFromChainInto(chain, character, outIDs, seenIDs, filterSet, visitedChains)
    local chainName = SafeGetName(chain, character, "Campaign " .. tostring(cid))
    return outIDs, chainName
end

function Bridge:CollectQuestsForCategory(categoryID, character)
    local db = GetDB()
    character = GetPlayer(character)
    local cid = tonumber(categoryID)
    if not db or not cid then return {}, nil, nil end
    local category = SafeCall(db, "GetCategoryByID", cid)
    if not category then return {}, nil, nil end

    local outIDs, seenIDs, visitedChains, visitedCats = {}, {}, {}, {}
    local function visitCategory(cat)
        if not cat then return end
        local id = SafeCall(cat, "GetID")
        if not id or visitedCats[id] then return end
        visitedCats[id] = true
        if character and type(character.IsCategoryIgnored) == "function" and SafeCall(character, "IsCategoryIgnored", id) then
            return
        end
        local items = SafeCall(cat, "GetItemList", character, true, false, true)
        for _, item in ipairs(items or {}) do
            local t = SafeCall(item, "GetType")
            if t == "chain" then
                local chID = SafeCall(item, "GetID")
                local ignored = character and type(character.IsChainIgnored) == "function" and SafeCall(character, "IsChainIgnored", chID)
                if not ignored then
                    local ch = SafeCall(db, "GetChainByID", chID)
                    if ch then
                        local done = (type(ch.IsCompleted) == "function") and (SafeCall(ch, "IsCompleted", character) == true)
                        if not done then
                            CollectFromChainInto(ch, character, outIDs, seenIDs, nil, visitedChains)
                        end
                    end
                end
            elseif t == "category" then
                local sub = SafeCall(db, "GetCategoryByID", SafeCall(item, "GetID"))
                if sub then visitCategory(sub) end
            elseif t == "quest" then
                local qID = tonumber(SafeCall(item, "GetID"))
                if qID and qID > 0 and not seenIDs[qID] then
                    seenIDs[qID] = true
                    if not IsQuestDone(qID, character) then
                        outIDs[#outIDs + 1] = qID
                    end
                end
            end
        end
    end
    visitCategory(category)

    local zoneMapID = category.mapID
    if type(zoneMapID) ~= "number" or zoneMapID <= 0 then
        zoneMapID = nil
    end
    local catName = SafeGetName(category, character, "Zone " .. tostring(cid))
    return outIDs, zoneMapID, catName
end

local function IsOutdoorZoneInGraph(uiMapID)
    if type(uiMapID) ~= "number" or uiMapID <= 0 then return false end
    local pbg = CR.Providers and CR.Providers.PrebuiltGraph
    if not pbg or not pbg.GetDataset then return false end
    local flavor = (CR.lastSnapshot and CR.lastSnapshot.flavor)
        or (CR.Compat and CR.Compat.Flavor and CR.Compat.Flavor:GetProfile())
        or "forever"
    local ds = pbg:GetDataset(flavor)
    local zList = ds and ds.byZone and ds.byZone[uiMapID]
    return type(zList) == "table" and #zList > 0
end

function Bridge:RouteCategory(categoryID, character, opts)
    opts = opts or {}
    local questIDs, zoneMapID, catName = self:CollectQuestsForCategory(categoryID, character)
    if not catName then return false end

    if zoneMapID and not opts.forceQuestList and IsOutdoorZoneInGraph(zoneMapID) and CR.SelectStartZone then
        if CR.Print then
            CR:Print(string.format("Routing zone: %s (via ChronoRoute)", catName))
        end
        return CR:SelectStartZone(zoneMapID, catName)
    end
    if #questIDs > 0 and CR.SelectCampaignRoute then
        return CR:SelectCampaignRoute(questIDs, catName, {
            source = "btwquests",
            kind = "category",
            id = tonumber(categoryID),
            mapID = zoneMapID,
        })
    end
    if CR.Print then
        CR:Print(string.format("All quests in %s are already completed.", catName))
    end
    return false
end

function Bridge:RouteChain(chainID, character, opts)
    opts = opts or {}
    local questIDs, chainName = self:CollectQuestsForChain(chainID, character, opts)
    if not chainName then return false end
    if #questIDs == 0 then
        if CR.Print then
            CR:Print(string.format("All quests in %s are already completed.", chainName))
        end
        return false
    end
    if CR.SelectCampaignRoute then
        return CR:SelectCampaignRoute(questIDs, chainName, {
            source = "btwquests",
            kind = "chain",
            id = tonumber(chainID),
        })
    end
    return false
end

function Bridge:RouteQuest(questID, character, opts)
    opts = opts or {}
    local qID = tonumber(questID)
    if not qID or qID <= 0 then return false end
    if opts.fromHereInChain and opts.chainID then
        return self:RouteChain(opts.chainID, character, { startQuestID = qID })
    end
    if CR.SelectManualTargetQuest then
        return CR:SelectManualTargetQuest(qID)
    end
    return false
end

function Bridge:RouteItem(item, character, opts)
    if type(item) ~= "table" then return false end
    local itemType = SafeCall(item, "GetType")
    local id = SafeCall(item, "GetID")
    if not id then return false end
    if itemType == "category" then
        return self:RouteCategory(id, character, opts)
    elseif itemType == "chain" then
        return self:RouteChain(id, character, opts)
    elseif itemType == "quest" then
        return self:RouteQuest(id, character, opts)
    end
    return false
end

local function ShowBridgeTooltip(button, kind, title, hasChainContext)
    local tt = _G.GameTooltip
    if not tt or not button or not tt.SetOwner then return end
    tt:SetOwner(button, "ANCHOR_RIGHT")
    tt:SetText("Route in ChronoRoute" .. (title and (": " .. title) or ""), 1.0, 0.84, 0.20)
    if kind == "category" then
        tt:AddLine("Left-click: Auto-route this zone in ChronoRoute (with breadcrumb-in)", 0.92, 0.92, 0.92, true)
        tt:AddLine("Shift-click: Route only remaining uncompleted quests listed here", 0.55, 0.85, 1.0, true)
    elseif kind == "quest" then
        tt:AddLine("Left-click: Auto-route this quest in ChronoRoute", 0.92, 0.92, 0.92, true)
        if hasChainContext then
            tt:AddLine("Shift-click: Route from this quest through the end of the chain", 0.55, 0.85, 1.0, true)
        end
    else
        tt:AddLine("Left-click: Auto-route this campaign/chain in ChronoRoute", 0.92, 0.92, 0.92, true)
    end
    tt:Show()
end

local function CreateIconButton(parent, size, defaultAlpha)
    if not _G.CreateFrame or not parent then return nil end
    local btn = _G.CreateFrame("Button", nil, parent)
    if not btn then return nil end
    if btn.SetSize then btn:SetSize(size, size) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
    if btn.SetFrameLevel and parent.GetFrameLevel then
        btn:SetFrameLevel((parent:GetFrameLevel() or 10) + 5)
    end
    if btn.CreateTexture then
        local tex = btn:CreateTexture(nil, "ARTWORK")
        if tex then
            if tex.SetTexture then tex:SetTexture(Bridge.ICON) end
            if tex.SetAllPoints then tex:SetAllPoints(btn) end
            if tex.SetAlpha then tex:SetAlpha(defaultAlpha or 0.85) end
            btn.texture = tex
        end
    end
    if btn.SetHighlightTexture then
        btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    end
    if btn.SetScript then
        btn:SetScript("OnEnter", function(selfBtn)
            if selfBtn.texture and selfBtn.texture.SetAlpha then selfBtn.texture:SetAlpha(1.0) end
            if selfBtn._crOnEnter then selfBtn._crOnEnter(selfBtn) end
        end)
        btn:SetScript("OnLeave", function(selfBtn)
            if selfBtn.texture and selfBtn.texture.SetAlpha then selfBtn.texture:SetAlpha(defaultAlpha or 0.85) end
            if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end
        end)
    end
    if btn.Hide then btn:Hide() end
    return btn
end

function Bridge:UpdateHeaderButton(frame)
    frame = frame or _G.BtWQuestsFrame
    if not frame or not _G.CreateFrame then return nil end

    local btn = frame.CRButton
    if not btn then
        btn = _G.CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        if not btn then return nil end
        if btn.SetSize then btn:SetSize(68, 22) end
        if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
        if btn.CreateTexture then
            local icon = btn:CreateTexture(nil, "ARTWORK")
            if icon then
                if icon.SetTexture then icon:SetTexture(Bridge.ICON) end
                if icon.SetSize then icon:SetSize(14, 14) end
                if icon.SetPoint then icon:SetPoint("LEFT", btn, "LEFT", 6, 0) end
                btn.Icon = icon
            end
        end
        if btn.CreateFontString then
            local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            if lbl then
                if lbl.SetText then lbl:SetText("Route") end
                if btn.Icon and lbl.SetPoint then
                    lbl:SetPoint("LEFT", btn.Icon, "RIGHT", 4, 0)
                elseif lbl.SetPoint then
                    lbl:SetPoint("CENTER", btn, "CENTER", 0, 0)
                end
                btn.Label = lbl
            end
        elseif btn.SetText then
            btn:SetText("Route")
        end
        if btn.SetScript then
            btn:SetScript("OnClick", function()
                local shift = type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() == true
                local chainID = SafeCall(frame, "GetChain")
                local catID = SafeCall(frame, "GetCategory")
                local char = SafeCall(frame, "GetCharacter")
                if chainID ~= nil then
                    Bridge:RouteChain(chainID, char)
                elseif catID ~= nil then
                    Bridge:RouteCategory(catID, char, { forceQuestList = shift })
                end
            end)
            btn:SetScript("OnEnter", function(selfBtn)
                local db = GetDB()
                local char = SafeCall(frame, "GetCharacter")
                local chainID = SafeCall(frame, "GetChain")
                local catID = SafeCall(frame, "GetCategory")
                if chainID ~= nil then
                    local ch = db and SafeCall(db, "GetChainByID", chainID)
                    ShowBridgeTooltip(selfBtn, "chain", SafeGetName(ch, char, "Campaign"), false)
                elseif catID ~= nil then
                    local cat = db and SafeCall(db, "GetCategoryByID", catID)
                    ShowBridgeTooltip(selfBtn, "category", SafeGetName(cat, char, "Zone"), false)
                end
            end)
            btn:SetScript("OnLeave", function()
                if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end
            end)
        end
        frame.CRButton = btn
    end

    local hasTarget = (SafeCall(frame, "GetChain") ~= nil) or (SafeCall(frame, "GetCategory") ~= nil)
    if btn.SetShown then
        btn:SetShown(hasTarget)
    elseif hasTarget and btn.Show then
        btn:Show()
    elseif not hasTarget and btn.Hide then
        btn:Hide()
    end

    if hasTarget and btn.ClearAllPoints and btn.SetPoint then
        btn:ClearAllPoints()
        if frame.APRButton and frame.APRButton.IsShown and frame.APRButton:IsShown() then
            btn:SetPoint("RIGHT", frame.APRButton, "LEFT", -4, 0)
        elseif frame.SearchBox then
            btn:SetPoint("RIGHT", frame.SearchBox, "LEFT", -6, 0)
        else
            btn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -42, -28)
        end
    end
    return btn
end

function Bridge:UpdateCategoryItemButton(btn, item, isListRow)
    if not btn or not item then return nil end
    local crBtn = btn.CRButton
    if not crBtn then
        crBtn = CreateIconButton(btn, isListRow and 20 or 18, 0.82)
        if not crBtn then return nil end
        if crBtn.SetScript then
            crBtn:SetScript("OnClick", function(selfBtn)
                local parent = selfBtn._crOwner
                if not parent or not parent.item then return end
                local shift = type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() == true
                Bridge:RouteItem(parent.item, parent.character, { forceQuestList = shift })
            end)
        end
        crBtn._crOnEnter = function(selfBtn)
            local parent = selfBtn._crOwner
            if not parent or not parent.item then return end
            local t = SafeCall(parent.item, "GetType")
            local title = SafeGetName(parent.item, parent.character)
            ShowBridgeTooltip(selfBtn, t, title, false)
        end
        btn.CRButton = crBtn
    end
    crBtn._crOwner = btn

    local itemType = SafeCall(item, "GetType")
    local status = SafeCall(item, "GetStatus", btn.character)
    local shouldShow = (itemType == "category" or itemType == "chain") and status ~= "complete"
    if crBtn.SetShown then
        crBtn:SetShown(shouldShow)
    elseif shouldShow and crBtn.Show then
        crBtn:Show()
    elseif not shouldShow and crBtn.Hide then
        crBtn:Hide()
    end

    if shouldShow and crBtn.ClearAllPoints and crBtn.SetPoint then
        crBtn:ClearAllPoints()
        if btn.APRButton and btn.APRButton.IsShown and btn.APRButton:IsShown() then
            crBtn:SetPoint("RIGHT", btn.APRButton, "LEFT", -4, 0)
        elseif isListRow and btn.Pin then
            crBtn:SetPoint("RIGHT", btn.Pin, "LEFT", -6, 0)
        elseif isListRow then
            crBtn:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
        else
            crBtn:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -8, -7)
        end
    end
    return crBtn
end

function Bridge:UpdateChainItemButton(btn)
    if not btn or not btn.item then return nil end
    local crBtn = btn.CRButton
    if not crBtn then
        crBtn = CreateIconButton(btn, 16, 0.80)
        if not crBtn then return nil end
        if crBtn.SetScript then
            crBtn:SetScript("OnClick", function(selfBtn)
                local parent = selfBtn._crOwner
                if not parent or not parent.item then return end
                local shift = type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() == true
                local t = SafeCall(parent.item, "GetType")
                if t == "quest" then
                    local cv = SafeCall(parent, "GetChainView")
                    local chainID = (cv and SafeCall(cv, "GetChain"))
                        or (_G.BtWQuestsFrame and SafeCall(_G.BtWQuestsFrame, "GetChain"))
                        or nil
                    Bridge:RouteQuest(SafeCall(parent.item, "GetID"), parent.character, {
                        fromHereInChain = shift and chainID ~= nil,
                        chainID = chainID,
                    })
                else
                    Bridge:RouteItem(parent.item, parent.character)
                end
            end)
        end
        crBtn._crOnEnter = function(selfBtn)
            local parent = selfBtn._crOwner
            if not parent or not parent.item then return end
            local t = SafeCall(parent.item, "GetType")
            local title = SafeGetName(parent.item, parent.character)
            local cv = SafeCall(parent, "GetChainView")
            local hasChain = (cv and SafeCall(cv, "GetChain") ~= nil)
                or (_G.BtWQuestsFrame and SafeCall(_G.BtWQuestsFrame, "GetChain") ~= nil)
            ShowBridgeTooltip(selfBtn, t, title, hasChain)
        end
        btn.CRButton = crBtn
    end
    crBtn._crOwner = btn

    local itemType = SafeCall(btn.item, "GetType")
    local nameVisible = (not btn.Name) or (not btn.Name.IsShown) or (btn.Name:IsShown() == true)
    local shouldShow = nameVisible and (itemType == "quest" or itemType == "chain") and btn.status ~= "complete"
    if crBtn.SetShown then
        crBtn:SetShown(shouldShow)
    elseif shouldShow and crBtn.Show then
        crBtn:Show()
    elseif not shouldShow and crBtn.Hide then
        crBtn:Hide()
    end

    if shouldShow and crBtn.ClearAllPoints and crBtn.SetPoint then
        crBtn:ClearAllPoints()
        if btn.APRButton and btn.APRButton.IsShown and btn.APRButton:IsShown() then
            crBtn:SetPoint("RIGHT", btn.APRButton, "LEFT", -3, 0)
        elseif (btn.Tick and btn.Tick.IsShown and btn.Tick:IsShown())
            or (btn.TagTexture and btn.TagTexture.IsShown and btn.TagTexture:IsShown())
        then
            crBtn:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -26, 6)
        else
            crBtn:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -8, 6)
        end
    end
    return crBtn
end

local function SafeHookMethod(tbl, methodName, fn)
    if type(tbl) ~= "table" or type(tbl[methodName]) ~= "function" then
        return false
    end
    if type(_G.hooksecurefunc) == "function" then
        _G.hooksecurefunc(tbl, methodName, fn)
    else
        local orig = tbl[methodName]
        tbl[methodName] = function(...)
            local r1, r2, r3 = orig(...)
            fn(...)
            return r1, r2, r3
        end
    end
    return true
end

function Bridge:TryHook()
    local hookedAny = false

    local frame = _G.BtWQuestsFrame
    if frame and not self._hookedFrame then
        self._hookedFrame = true
        hookedAny = true
        SafeHookMethod(frame, "DisplayExpansionList", function(f) Bridge:UpdateHeaderButton(f) end)
        SafeHookMethod(frame, "DisplayCurrentCategory", function(f) Bridge:UpdateHeaderButton(f) end)
        SafeHookMethod(frame, "DisplayCurrentChain", function(f) Bridge:UpdateHeaderButton(f) end)
        SafeHookMethod(frame, "UpdateAPRButton", function(f) Bridge:UpdateHeaderButton(f) end)
        if type(frame.HookScript) == "function" then
            pcall(frame.HookScript, frame, "OnShow", function(f) Bridge:UpdateHeaderButton(f) end)
        end
        self:UpdateHeaderButton(frame)
    end

    if type(_G.BtWQuestsCategoryItemMixin) == "table" and not self._hookedMixins.category then
        self._hookedMixins.category = true
        hookedAny = true
        SafeHookMethod(_G.BtWQuestsCategoryItemMixin, "Set", function(btn, item)
            Bridge:UpdateCategoryItemButton(btn, item, false)
        end)
    end

    if type(_G.BtWQuestsCategoryListItemMixin) == "table" and not self._hookedMixins.categoryList then
        self._hookedMixins.categoryList = true
        hookedAny = true
        SafeHookMethod(_G.BtWQuestsCategoryListItemMixin, "Set", function(btn, item)
            Bridge:UpdateCategoryItemButton(btn, item, true)
        end)
    end

    if type(_G.BtWQuestsChainItemMixin) == "table" and not self._hookedMixins.chain then
        self._hookedMixins.chain = true
        hookedAny = true
        SafeHookMethod(_G.BtWQuestsChainItemMixin, "Set", function(btn)
            Bridge:UpdateChainItemButton(btn)
        end)
        SafeHookMethod(_G.BtWQuestsChainItemMixin, "Update", function(btn)
            Bridge:UpdateChainItemButton(btn)
        end)
    end

    if self._hookedFrame and self._hookedMixins.category and self._hookedMixins.chain then
        self._hooked = true
    end
    return self._hooked or hookedAny
end

function Bridge:Init()
    if self:TryHook() and self._hooked then
        return true
    end
    if not self._addonLoadedFrame and _G.CreateFrame then
        local f = _G.CreateFrame("Frame")
        if f and f.RegisterEvent and f.SetScript then
            f:RegisterEvent("ADDON_LOADED")
            f:RegisterEvent("PLAYER_ENTERING_WORLD")
            f:SetScript("OnEvent", function(_, event, addonName)
                if event == "PLAYER_ENTERING_WORLD" or addonName == "BtWQuests" then
                    Bridge:TryHook()
                end
            end)
            self._addonLoadedFrame = f
        end
    end
    return self._hooked
end

if _G.CreateFrame then
    Bridge:Init()
end
