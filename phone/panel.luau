-- Phone control panel. The widget publishes phone state via noctalia.state
-- ("phone"); this panel shows battery + action buttons. Actions run HERE (the
-- panel is a single instance) rather than via the widget, which runs once per
-- monitor and would fire each action multiple times (e.g. two zenity dialogs).

local phone = nil

-- Discover the device in-shell so actions don't depend on cached ids.
local ID = "id=$(kdeconnect-cli -a --id-name-only 2>/dev/null | head -1 | cut -d' ' -f1); [ -z \"$id\" ] && exit 0"

local function ring()
    noctalia.runAsync(ID .. "; kdeconnect-cli --ring -d \"$id\"")
end

local function openFiles()
    local sub = (phone and phone.storageSubpath) or "storage/emulated/0"
    noctalia.runAsync(table.concat({
        ID,
        "kdeconnect-cli --mount -d \"$id\"",
        "mp=$(kdeconnect-cli --get-mount-point -d \"$id\" 2>/dev/null)",
        "store=\"$mp/" .. sub .. "\"",
        "for i in $(seq 1 30); do ls \"$store\" >/dev/null 2>&1 && break; sleep 0.5; done",
        "for fm in nautilus dolphin thunar nemo pcmanfm caja; do "
            .. "command -v \"$fm\" >/dev/null 2>&1 && exec setsid -f \"$fm\" \"$store\"; done",
        "exec setsid -f xdg-open \"$store\"",
    }, "; "))
end

local function sendFile()
    noctalia.runAsync(table.concat({
        ID,
        "sel=$(zenity --file-selection --multiple --separator='\\n' --title='Send to phone' 2>/dev/null) || exit 0",
        "printf '%s\\n' \"$sel\" | while IFS= read -r f; do "
            .. "[ -n \"$f\" ] && kdeconnect-cli --share \"$f\" -d \"$id\"; done",
    }, "; "))
end

local function render()
    if not phone or not phone.connected then
        panel.render(ui.column({ gap = 8, padding = 8 }, {
            ui.label({ text = "Phone", fontWeight = "semibold" }),
            ui.separator({}),
            ui.label({ text = "Not connected", color = "tertiary" }),
        }))
        return
    end

    local kids = {
        ui.row({ gap = 8, align = "center" }, {
            ui.glyph({ name = "device-mobile", size = 20 }),
            ui.label({ text = phone.name or "Phone", fontWeight = "semibold", flexGrow = 1, maxLines = 1 }),
        }),
    }

    if type(phone.charge) == "number" then
        kids[#kids + 1] = ui.row({ gap = 8, align = "center" }, {
            ui.progress({ progress = math.clamp(phone.charge / 100, 0, 1), flexGrow = 1 }),
            ui.label({ text = phone.charge .. "%" .. (phone.charging and " +" or "") }),
        })
    end

    kids[#kids + 1] = ui.separator({})
    kids[#kids + 1] = ui.button({ text = "Ring phone", glyph = "bell", onClick = ring })
    kids[#kids + 1] = ui.button({ text = "Open files", glyph = "folder", onClick = openFiles })
    kids[#kids + 1] = ui.button({ text = "Send file", glyph = "upload", onClick = sendFile })

    panel.render(ui.column({ gap = 6, padding = 8 }, kids))
end

noctalia.state.watch("phone", function(v)
    phone = v
    render()
end)

function onOpen()
    phone = noctalia.state.get("phone")
    render()
end

render()
