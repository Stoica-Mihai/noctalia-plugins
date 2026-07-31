-- Device list panel for the battery monitor. Pure UI: the widget entry gathers
-- devices and publishes them via noctalia.state ("devices" + "chosenId"); this
-- panel renders one row per device, highlights the one shown in the bar, and
-- lets you click a row to make it the shown/tooltip device.

local devices = nil
local chosenId = nil

local function batteryGlyph(percent, charging)
    if charging then
        return "battery-charging"
    end
    return "battery-" .. math.clamp(math.floor(percent / 25 + 0.5), 0, 4)
end

-- Closure per row so the click carries that row's device id back to the widget.
local function pick(id)
    return function()
        noctalia.state.set("select", { id = id, seq = os.clock() })
    end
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
            local selected = (d.id == chosenId)
            kids[#kids + 1] = ui.row({
                key = d.id,
                gap = 8,
                align = "center",
                paddingH = 6,
                paddingV = 4,
                radius = 6,
                -- Explicit transparent fill when unselected: the reconciler never
                -- clears a flex fill on a nil prop, so a nil here would leave a
                -- stale highlight. "surface/0" (alpha 0) forces it to clear.
                fill = selected and "surface_variant" or "surface/0",
                onClick = pick(d.id),
            }, {
                ui.glyph({ name = batteryGlyph(d.percent, d.charging), size = 18 }),
                ui.label({ text = d.name, flexGrow = 1, maxLines = 1 }),
                ui.progress({ progress = math.clamp(d.percent / 100, 0, 1), width = 60 }),
                ui.label({ text = d.percent .. "%" .. (d.charging and " +" or "") }),
            })
        end
    end
    panel.render(ui.column({ gap = 4, padding = 8 }, kids))
end

noctalia.state.watch("devices", function(d)
    devices = d
    render()
end)

noctalia.state.watch("chosenId", function(c)
    chosenId = c
    render()
end)

function onOpen()
    devices = noctalia.state.get("devices")
    chosenId = noctalia.state.get("chosenId")
    render()
end

render()
