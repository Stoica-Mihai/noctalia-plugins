-- Bluetooth manager panel. Pure UI: the widget entry gathers devices and
-- publishes them via noctalia.state ("bt"); this panel renders a power toggle
-- and one row per known device. Click a row to connect/disconnect; connected
-- devices are highlighted. Commands go back to the widget via state ("btcmd").

local bt = nil
local pending = nil -- { mac, action } shown until the next device-list update
local openMenu = nil -- mac whose inline ⋮ menu is expanded
local render -- forward declaration (assigned below)

-- Closure per row so the click carries that device's mac + action.
local function cmd(action, mac)
    return function()
        pending = { mac = mac, action = action }
        openMenu = nil
        noctalia.state.set("btcmd", { action = action, mac = mac, seq = os.clock() })
        render() -- immediate "connecting…" feedback
    end
end

-- Named global for the power toggle (onChange passes the new state).
function btTogglePower(v)
    noctalia.state.set("btcmd", { action = "power", value = (v == true or v == "true"), seq = os.clock() })
end

-- Left-click ⋮ toggles an inline menu row (openContextMenu is right-click-only,
-- so the "menu" is rendered in the panel itself).
local function toggleMenu(mac)
    return function()
        openMenu = (openMenu == mac) and nil or mac
        render()
    end
end

local function removeDevice(mac)
    return function()
        openMenu = nil
        noctalia.state.set("btcmd", { action = "remove", mac = mac, seq = os.clock() })
        render()
    end
end

render = function()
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
            local sub
            if pending and pending.mac == d.mac then
                sub = (pending.action == "connect") and "connecting…" or "disconnecting…"
            else
                sub = d.connected and "connected" or "disconnected"
                if d.battery then
                    sub = sub .. "  •  " .. d.battery .. "%"
                end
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
                ui.button({ glyph = "dots-vertical", variant = "ghost", controlSize = "small", onClick = toggleMenu(d.mac) }),
            })
            if openMenu == d.mac then
                kids[#kids + 1] = ui.row({ key = d.mac .. "-menu", gap = 6, paddingH = 6, paddingV = 2 }, {
                    ui.button({
                        text = "Remove device",
                        glyph = "trash",
                        variant = "ghost",
                        flexGrow = 1,
                        contentAlign = "start",
                        onClick = removeDevice(d.mac),
                    }),
                })
            end
        end
    end

    panel.render(ui.column({ gap = 4, padding = 8 }, kids))
end

noctalia.state.watch("bt", function(v)
    bt = v
    pending = nil -- a fresh device list means the command resolved
    render()
end)

function onOpen()
    bt = noctalia.state.get("bt")
    pending = nil
    openMenu = nil
    render()
end

render()
