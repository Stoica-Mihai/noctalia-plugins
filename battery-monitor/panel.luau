-- Device list panel for the battery monitor. Pure UI: the widget entry gathers
-- devices and publishes them via noctalia.state ("devices"); this panel just
-- renders one row per device — no scrolling to cycle.

local devices = nil

local function batteryGlyph(percent, charging)
    if charging then
        return "battery-charging"
    end
    return "battery-" .. math.clamp(math.floor(percent / 25 + 0.5), 0, 4)
end

local function render()
    local kids = {
        ui.label({ text = "Battery Monitor", fontWeight = "semibold" }),
        ui.separator({}),
    }
    if not devices or #devices == 0 then
        kids[#kids + 1] = ui.label({ text = "No devices reporting battery", color = "tertiary" })
    else
        for _, d in ipairs(devices) do
            kids[#kids + 1] = ui.row({ key = d.id, gap = 8, align = "center" }, {
                ui.glyph({ name = batteryGlyph(d.percent, d.charging), size = 18 }),
                ui.label({ text = d.name, flexGrow = 1, maxLines = 1 }),
                ui.progress({ progress = math.clamp(d.percent / 100, 0, 1), width = 60 }),
                ui.label({ text = d.percent .. "%" .. (d.charging and " +" or "") }),
            })
        end
    end
    panel.render(ui.column({ gap = 8, padding = 8 }, kids))
end

noctalia.state.watch("devices", function(d)
    devices = d
    render()
end)

function onOpen()
    devices = noctalia.state.get("devices")
    render()
end

render()
