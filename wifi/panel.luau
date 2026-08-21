-- WiFi network panel. Pure UI: the widget entry scans and publishes networks
-- via noctalia.state ("wifi"); this panel renders a radio toggle + one row per
-- network. Click to connect (saved/open connect directly; a secured unsaved
-- network reveals a password field). Commands go back via state ("wificmd").

local wifi = nil
local pending = nil -- { ssid, action } shown until the next scan update
local pwFor = nil -- ssid awaiting a password entry
local render -- forward declaration

local glyphForSignal = require("./lib.luau").glyphForSignal

local function sendConnect(ssid, password)
    pending = { ssid = ssid, action = "connect" }
    noctalia.state.set("wificmd", { action = "connect", ssid = ssid, password = password, seq = os.clock() })
end

-- Row click: disconnect if active; connect if saved/open; else prompt password.
local function onRow(n)
    return function()
        if n.active then
            pending = { ssid = n.ssid, action = "disconnect" }
            noctalia.state.set("wificmd", { action = "disconnect", ssid = n.ssid, seq = os.clock() })
        elseif n.saved or not n.secured then
            sendConnect(n.ssid, nil)
        else
            pwFor = n.ssid
        end
        render()
    end
end

-- Password field submit (named global; onSubmit passes the typed value).
function wifiSubmitPw(v)
    if pwFor then
        sendConnect(pwFor, v)
        pwFor = nil
        render()
    end
end

-- Per-network ⋮ menu (saved networks only): Forget. Needs the button's pointer
-- context. onActivate calls wifiMenuActivate(id, ssid).
local function menuFor(n)
    return function()
        panel.openContextMenu({
            onActivate = "wifiMenuActivate",
            context = n.ssid,
            items = {
                { kind = "header", label = n.ssid },
                { kind = "item", id = "forget", label = "Forget network" },
            },
        })
    end
end

function wifiMenuActivate(id, ssid)
    if id == "forget" then
        noctalia.state.set("wificmd", { action = "forget", ssid = ssid, seq = os.clock() })
    end
end

function wifiToggleRadio(v)
    noctalia.state.set("wificmd", { action = "radio", value = (v == true or v == "true"), seq = os.clock() })
end

local function subFor(n)
    if pending and pending.ssid == n.ssid then
        return pending.action == "connect" and "connecting…" or "disconnecting…"
    end
    if n.active then
        return "connected  •  " .. n.signal .. "%"
    end
    local state = n.saved and "saved" or (n.secured and "secured" or "open")
    return state .. "  •  " .. n.signal .. "%"
end

render = function()
    local enabled = wifi and wifi.enabled
    local kids = {
        ui.row({ gap = 8, align = "center" }, {
            ui.label({ text = "WiFi", fontWeight = "semibold", flexGrow = 1 }),
            ui.toggle({ checked = enabled == true, onChange = "wifiToggleRadio" }),
        }),
        ui.separator({}),
    }

    if not enabled then
        kids[#kids + 1] = ui.label({ text = "WiFi off", color = "tertiary" })
    elseif not wifi.networks or #wifi.networks == 0 then
        kids[#kids + 1] = ui.label({ text = "No networks found", color = "tertiary" })
    else
        for _, n in ipairs(wifi.networks) do
            local rowKids = {
                ui.glyph({ name = glyphForSignal(n.signal), size = 18 }),
                ui.column({ gap = 0, flexGrow = 1 }, {
                    ui.label({ text = n.ssid, maxLines = 1 }),
                    ui.label({ text = subFor(n), fontSize = 11, color = "tertiary" }),
                }),
            }
            if n.secured then
                rowKids[#rowKids + 1] = ui.glyph({ name = "lock", size = 12, color = "tertiary" })
            end
            if n.saved then
                -- Right-click: only onRightClick carries the pointer context that
                -- openContextMenu requires (onClick does not).
                rowKids[#rowKids + 1] = ui.button({
                    glyph = "dots-vertical",
                    variant = "ghost",
                    controlSize = "small",
                    onRightClick = menuFor(n),
                })
            end
            kids[#kids + 1] = ui.row({
                key = n.ssid,
                gap = 8,
                align = "center",
                paddingH = 6,
                paddingV = 4,
                radius = 6,
                fill = n.active and "surface_variant" or "surface/0",
                onClick = onRow(n),
            }, rowKids)

            if pwFor == n.ssid then
                kids[#kids + 1] = ui.input({
                    key = n.ssid .. "-pw",
                    placeholder = "Password, then Enter",
                    password = true,
                    focus = true,
                    submitOnEnter = true,
                    onSubmit = "wifiSubmitPw",
                })
            end
        end
    end

    panel.render(ui.column({ gap = 4, padding = 8 }, kids))
end

noctalia.state.watch("wifi", function(v)
    wifi = v
    pending = nil -- a fresh scan means the command resolved
    render()
end)

function onOpen()
    wifi = noctalia.state.get("wifi")
    pending = nil
    pwFor = nil
    render()
end

render()
