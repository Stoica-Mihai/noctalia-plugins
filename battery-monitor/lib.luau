-- Shared helpers for the battery-monitor widget + panel (required via ./lib.luau).
local M = {}

-- Battery-level glyph; charging shows the charging variant.
function M.batteryGlyph(percent, charging)
    if charging then
        return "battery-charging"
    end
    return "battery-" .. math.clamp(math.floor(percent / 25 + 0.5), 0, 4)
end

return M
