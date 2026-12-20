-- Shared UI frame/widget builders & caching helpers for ChronoRoute panels and alert bars.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Shared = {}
CR.UI = CR.UI or {}
CR.UI.Shared = Shared

local function RegisterSpecialFrame(name)
    if type(_G.UISpecialFrames) ~= "table" or type(name) ~= "string" then return end
    for _, existing in ipairs(_G.UISpecialFrames) do
        if existing == name then return end
    end
    table.insert(_G.UISpecialFrames, name)
end

function Shared.CreateAlertHeader(parent, name, titleText, onClose)
    local ok, header = pcall(_G.CreateFrame, "Frame", name, parent, "ObjectiveTrackerContainerHeaderTemplate")
    if not ok or not header then
        header = _G.CreateFrame("Frame", name, parent)
        local bgLine = header:CreateTexture(nil, "ARTWORK")
        bgLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 1)
        bgLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 1)
        bgLine:SetHeight(1)
        bgLine:SetColorTexture(0.78, 0.62, 0.24, 0.7)
        local text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:SetPoint("LEFT", header, "LEFT", 8, 0)
        text:SetTextColor(1, 0.82, 0)
        header.Text = text
    end
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    header:SetHeight(24)
    if header.Text then
        header.Text:SetText(titleText)
        header.Text:SetJustifyH("LEFT")
    end
    if header.MinimizeButton then
        header.MinimizeButton:Hide()
    end

    local closeBtn = nil
    if type(onClose) == "function" then
        closeBtn = _G.CreateFrame("Button", nil, header, "UIPanelCloseButton")
        closeBtn:SetSize(18, 18)
        closeBtn:SetPoint("RIGHT", header, "RIGHT", -2, 0)
        closeBtn:SetScript("OnClick", onClose)
    end
    return header, closeBtn
end

function Shared.CreateAlertBody(parent, header, name)
    local body = _G.CreateFrame("Frame", name, parent, "BackdropTemplate")
    body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    body:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    body:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    body:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    if body.SetBackdrop then
        body:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
        body:SetBackdropColor(0, 0, 0, 0.42)
    end
    if body.EnableMouse then body:EnableMouse(false) end

    local divider = body:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 4, 0)
    divider:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -4, 0)
    divider:SetHeight(1)
    divider:SetColorTexture(0.55, 0.44, 0.20, 0.45)
    body.divider = divider
    return body
end

function Shared.CreateCircularRouteButton(parent, name, levelOffset)
    local routeBtn = _G.CreateFrame("Button", name, parent)
    routeBtn:SetSize(22, 22)
    if routeBtn.EnableMouse then routeBtn:EnableMouse(true) end
    if routeBtn.RegisterForClicks then routeBtn:RegisterForClicks("LeftButtonUp") end
    if routeBtn.SetFrameLevel then routeBtn:SetFrameLevel((parent:GetFrameLevel() or 1) + (levelOffset or 2)) end
    if routeBtn.SetHighlightTexture then
        local rHl = routeBtn:SetHighlightTexture("Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga", "ADD")
        if rHl and rHl.SetVertexColor then rHl:SetVertexColor(1.00, 0.90, 0.35, 0.45) end
    end

    local rIcon = routeBtn:CreateTexture(nil, "ARTWORK")
    rIcon:SetPoint("TOPLEFT", routeBtn, "TOPLEFT", 1, -1)
    rIcon:SetPoint("BOTTOMRIGHT", routeBtn, "BOTTOMRIGHT", -1, 1)
    rIcon:SetTexture("Interface\\AddOns\\ChronoRoute\\Assets\\Icon.tga")
    if rIcon.SetVertexColor then rIcon:SetVertexColor(0.84, 0.84, 0.88, 0.72) end
    routeBtn.icon = rIcon
    return routeBtn
end

function Shared.UpdateRouteButtonColor(routeBtn, active)
    if not routeBtn then return end
    if routeBtn.SetAlpha then routeBtn:SetAlpha(1.0) end
    if routeBtn.icon and routeBtn.icon.SetVertexColor then
        if active then
            routeBtn.icon:SetVertexColor(1.00, 0.84, 0.16, 1.00)
        else
            routeBtn.icon:SetVertexColor(0.84, 0.84, 0.88, 0.72)
        end
    end
end

function Shared.CreateAlertRowButton(body, opts)
    opts = opts or {}
    local btn = _G.CreateFrame("Button", opts.name, body)
    if opts.height then btn:SetHeight(opts.height) end
    if btn.EnableMouse then btn:EnableMouse(true) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp") end
    if btn.SetFrameLevel then btn:SetFrameLevel((body:GetFrameLevel() or 1) + 5) end
    btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", btn, "LEFT", 4, 0)
    icon:SetTexture(opts.iconTexture)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    btn.icon = icon

    local rightPad = opts.textRightPad or -4
    local titleTxt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleTxt:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, 2)
    titleTxt:SetPoint("RIGHT", btn, "RIGHT", rightPad, 0)
    titleTxt:SetJustifyH("LEFT")
    titleTxt:SetTextColor(1, 0.85, 0.25)
    btn.titleTxt = titleTxt

    local infoColor = opts.infoColor or { 0.55, 0.85, 1.0 }
    local infoTxt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    infoTxt:SetPoint("TOPLEFT", titleTxt, "BOTTOMLEFT", 0, -2)
    infoTxt:SetPoint("RIGHT", btn, "RIGHT", rightPad, 0)
    infoTxt:SetJustifyH("LEFT")
    infoTxt:SetTextColor(infoColor[1], infoColor[2], infoColor[3])
    btn.infoTxt = infoTxt

    if opts.includeRouteBtn then
        local routeBtn = Shared.CreateCircularRouteButton(btn, opts.routeBtnName, 2)
        routeBtn:SetPoint("RIGHT", btn, "RIGHT", -2, 0)
        btn.routeBtn = routeBtn
    end
    return btn
end

function Shared.AnchorAlertBarBelow(bar, anchorFrame, explicitWidth, combatField, yOffset)
    if not anchorFrame then return end
    local yOff = (type(yOffset) == "number") and yOffset or -3
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        bar[combatField or "_pendingAnchor"] = anchorFrame
        bar._pendingWidth = explicitWidth
        bar._pendingYOffset = yOff
        return
    end
    local f = bar:EnsureFrame()
    if not f then return end
    local w = explicitWidth or (anchorFrame.GetWidth and anchorFrame:GetWidth()) or 0
    if bar._lastFrame == f and bar._lastAnchor == anchorFrame and bar._lastAnchorWidth == w and bar._lastAnchorY == yOff then
        return
    end
    bar._lastFrame = f
    bar._lastAnchor = anchorFrame
    bar._lastAnchorWidth = w
    bar._lastAnchorY = yOff
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, yOff)
    f:SetPoint("TOPRIGHT", anchorFrame, "BOTTOMRIGHT", 0, yOff)
    if type(w) == "number" and w > 0 then
        if f.SetWidth then f:SetWidth(w) end
        if f.header and f.header.SetWidth then
            f.header:SetWidth(w)
        end
    end
end

function Shared.HideAlertFrame(bar, f)
    if (_G.InCombatLockdown and _G.InCombatLockdown() == true) and f and f.IsProtected and f:IsProtected() then
        bar._pendingCombatRefresh = true
        return
    end
    if bar._lastFrame ~= f or bar._lastVisible ~= false then
        f:Hide()
        bar._lastFrame = f
        bar._lastVisible = false
        bar._lastRenderSig = "hidden"
        bar._lastHeight = 0
    end
end

local function DragStart(selfFrame) selfFrame:StartMoving() end
local function DragStop(selfFrame) selfFrame:StopMovingOrSizing() end

function Shared.CreateStandardWindow(frameName, titleText, width, height, opts)
    if not _G.CreateFrame or not _G.UIParent then return nil end
    opts = opts or {}
    local ok, f = pcall(_G.CreateFrame, "Frame", frameName, _G.UIParent, "BasicFrameTemplateWithInset")
    if ok and f then
        if f.SetSize then f:SetSize(width, height) end
        if f.TitleText and f.TitleText.SetText then
            f.TitleText:SetText(titleText)
        end
    else
        f = _G.CreateFrame("Frame", frameName, _G.UIParent, "BackdropTemplate")
        if not f then return nil end
        if f.SetSize then f:SetSize(width, height) end
        if f.SetBackdrop then
            f:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 16, edgeSize = 24,
                insets = { left = 6, right = 6, top = 6, bottom = 6 },
            })
            f:SetBackdropColor(0.05, 0.05, 0.07, opts.bgAlpha or 0.95)
        end
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", f, "TOPLEFT", opts.titleX or 14, opts.titleY or -10)
        title:SetText(titleText)
        f.TitleText = title
        local closeBtn = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
        f.CloseButton = closeBtn
    end
    if f.SetPoint then f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, opts.centerY or 20) end
    if f.SetFrameStrata then f:SetFrameStrata(opts.strata or "DIALOG") end
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
    if f.SetMovable then f:SetMovable(true) end
    if f.EnableMouse then f:EnableMouse(true) end
    if f.RegisterForDrag then f:RegisterForDrag("LeftButton") end
    if f.SetScript then
        f:SetScript("OnDragStart", DragStart)
        f:SetScript("OnDragStop", DragStop)
    end
    if opts.registerSpecial then
        RegisterSpecialFrame(frameName)
    end
    return f
end

function Shared.UpdatePagerButtons(pageTxt, prevBtn, nextBtn, page, totalPages)
    if pageTxt and pageTxt.SetText then
        pageTxt:SetText(string.format("%d/%d", page, totalPages))
    end
    if prevBtn then
        if page > 1 and prevBtn.Enable then prevBtn:Enable()
        elseif prevBtn.Disable then prevBtn:Disable() end
    end
    if nextBtn then
        if page < totalPages and nextBtn.Enable then nextBtn:Enable()
        elseif nextBtn.Disable then nextBtn:Disable() end
    end
end
