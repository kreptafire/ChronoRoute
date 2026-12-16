-- Client flavor and TOC version detection across Forever, Era, Progression, and Retail.
local _, CR = ...
CR = CR or _G.ChronoRoute

local Flavor = {}
CR.Compat.Flavor = Flavor

function Flavor:GetTOCVersion()
    if _G.GetBuildInfo then
        local _, _, _, toc = _G.GetBuildInfo()
        if type(toc) == "number" then return toc end
    end
    return 0
end

function Flavor:GetProfile()
    local toc = self:GetTOCVersion()
    if toc == 16001 then
        return "forever"
    elseif toc > 0 and toc < 20000 then
        return "vanilla"
    elseif toc >= 20000 and toc < 100000 then
        return "classic"
    elseif toc >= 100000 then
        return "retail"
    end
    if _G.WOW_PROJECT_ID ~= nil then
        if _G.WOW_PROJECT_ID == _G.WOW_PROJECT_MAINLINE then return "retail" end
        if _G.WOW_PROJECT_ID == _G.WOW_PROJECT_CLASSIC then return "vanilla" end
        return "classic"
    end
    return "retail"
end

function Flavor:IsForever()
    return self:GetProfile() == "forever"
end

function Flavor:IsRetail()
    return self:GetProfile() == "retail"
end

function Flavor:IsClassic()
    local profile = self:GetProfile()
    return profile == "forever" or profile == "vanilla" or profile == "classic"
end
