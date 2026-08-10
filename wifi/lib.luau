-- Shared helpers for the WiFi widget + panel (required via ./lib.luau).
local M = {}

-- Signal-strength glyph, matching the shell's network_glyphs.cpp bands.
function M.glyphForSignal(signal)
    signal = signal or 0
    if signal >= 80 then
        return "wifi"
    elseif signal >= 60 then
        return "wifi-3"
    elseif signal >= 35 then
        return "wifi-2"
    elseif signal >= 15 then
        return "wifi-1"
    end
    return "wifi-0"
end

return M
