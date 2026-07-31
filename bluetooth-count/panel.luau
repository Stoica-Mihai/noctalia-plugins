-- Bluetooth manager panel. Pure UI: the widget entry gathers devices and
-- publishes them via noctalia.state ("bt"); this panel renders a power toggle
-- and one row per known device. Click a row to connect/disconnect; connected
-- devices are highlighted. Commands go back to the widget via state ("btcmd").

local bt = nil

-- Closure per row so the click carries that device's mac + action.
local function cmd(action, mac, value)
    return function()
        noctalia.log("btpanel click: " .. tostring(action) .. " " .. tostring(mac))
        noctalia.state.set("btcmd", { action = action, mac = mac, value = value, seq = os.clock() })
    end
end

-- Named global for the power toggle (onChange passes the new state).
function btTogglePower(v)
    noctalia.state.set("btcmd", { action = "power", value = (v == true or v == "true"), seq = os.clock() })
end

local function render()
    local powered = bt and bt.powered
    local kids = {
        ui.row({ gap = 8, align = "center" }, {
            ui.label({ text = "Bluetooth", fontWeight = "semibold", flexGrow = 1 }),
            ui.toggle({ checked = powered == true, onChange = "btTogglePower" }),
        }),
        ui.separator({}),
    }

    if not powered then
        kids[#kids + 1] = ui.label({ text = "Bluetooth off", color = "tertiary" })
    elseif not bt.devices or #bt.devices == 0 then
        kids[#kids + 1] = ui.label({ text = "No known devices", color = "tertiary" })
    else
        for _, d in ipairs(bt.devices) do
            local sub = d.connected and "connected" or "disconnected"
            if d.battery then
                sub = sub .. "  •  " .. d.battery .. "%"
            end
            kids[#kids + 1] = ui.row({
                key = d.mac,
                gap = 8,
                align = "center",
                paddingH = 6,
                paddingV = 4,
                radius = 6,
                -- Explicit transparent fill when not connected so the reconciler
                -- clears a stale highlight (nil fill is never cleared for flex).
                fill = d.connected and "surface_variant" or "surface/0",
                onClick = cmd(d.connected and "disconnect" or "connect", d.mac),
            }, {
                ui.glyph({ name = d.connected and "bluetooth-connected" or "bluetooth", size = 18 }),
                ui.column({ gap = 0, flexGrow = 1 }, {
                    ui.label({ text = d.name, maxLines = 1 }),
                    ui.label({ text = sub, fontSize = 11, color = "tertiary" }),
                }),
            })
        end
    end

    panel.render(ui.column({ gap = 4, padding = 8 }, kids))
end

noctalia.state.watch("bt", function(v)
    bt = v
    render()
end)

function onOpen()
    bt = noctalia.state.get("bt")
    render()
end

render()
