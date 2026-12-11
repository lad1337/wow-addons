-- AMT Core: runs before the engine files (engine\, copied from Advanced Market Tool).
-- If Advanced Market Tool itself is turned on, AMT Core stands down: AMT does the
-- scanning and sharing, and we only keep what it published in place (Headless.lua).
local _, MR = ...

local function amtWillLoad()
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if loaded and loaded("AdvancedMarketTool") then return true end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if info then
        local ok, name, _, _, loadable = pcall(info, "AdvancedMarketTool")
        if ok and name and loadable then return true end
    end
    return false
end

MR.standDown = amtWillLoad()

-- engine\Core.lua sets these globals at load; put AMT's back if we stand down.
MR.amtGlobals = {
    api = _G.AdvancedMarketTool,
    slash = SlashCmdList and SlashCmdList.ADVANCEDMARKETTOOL,
    click = _G.AdvancedMarketTool_OnCompartmentClick,
    enter = _G.AdvancedMarketTool_OnCompartmentEnter,
    leave = _G.AdvancedMarketTool_OnCompartmentLeave,
}
