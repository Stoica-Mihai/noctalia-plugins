-- Phone control panel. Pure UI: the widget entry publishes phone state via
-- noctalia.state ("phone"); this panel shows battery + action buttons (ring,
-- open files, send file). Buttons send commands back via state ("phonecmd").

local phone = nil

local function send(action)
    return function()
        noctalia.state.set("phonecmd", { action = action, seq = os.clock() })
    end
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
    kids[#kids + 1] = ui.button({ text = "Ring phone", glyph = "bell", onClick = send("ring") })
    kids[#kids + 1] = ui.button({ text = "Open files", glyph = "folder", onClick = send("files") })
    kids[#kids + 1] = ui.button({ text = "Send file", glyph = "upload", onClick = send("send") })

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
