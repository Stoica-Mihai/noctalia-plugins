-- WiFi indicator + network manager panel. Bar shows the active network's signal
-- glyph/SSID; click opens a panel to scan, connect, disconnect, toggle radio.

-- Three sections: radio state, saved wifi connection names, scan results.
local QUERY = [==[
nmcli radio wifi
echo ===SAVED===
nmcli -t -f NAME,TYPE connection show 2>/dev/null | grep '802-11-wireless' | cut -d: -f1
echo ===NETS===
nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list 2>/dev/null
]==]
local MONITOR = "nmcli monitor"

local function glyphForSignal(signal)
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

local function parse(stdout)
    local enabled = stdout:match("^%s*(%S+)") == "enabled"
    local savedBlock = stdout:match("===SAVED===\n(.-)===NETS===") or ""
    local netsBlock = stdout:match("===NETS===\n(.*)$") or ""

    local saved = {}
    for name in savedBlock:gmatch("[^\n]+") do
        saved[name] = true
    end

    local byssid, order = {}, {}
    for line in netsBlock:gmatch("[^\n]+") do
        local inuse, ssid, signal, sec = line:match("^([^:]*):(.-):(%d+):(.*)$")
        if ssid and ssid ~= "" then
            signal = tonumber(signal)
            local active = inuse:find("%*") ~= nil
            local e = byssid[ssid]
            if not e then
                byssid[ssid] = {
                    ssid = ssid,
                    signal = signal,
                    secured = sec ~= "",
                    active = active,
                    saved = saved[ssid] == true,
                }
                order[#order + 1] = ssid
            else
                if signal > e.signal then
                    e.signal = signal
                end
                e.active = e.active or active
            end
        end
    end

    local networks = {}
    for _, ssid in ipairs(order) do
        networks[#networks + 1] = byssid[ssid]
    end
    table.sort(networks, function(a, b)
        return a.signal > b.signal
    end)

    local activeSsid, activeSignal
    for _, n in ipairs(networks) do
        if n.active then
            activeSsid, activeSignal = n.ssid, n.signal
        end
    end
    return enabled, networks, activeSsid, activeSignal
end

-- false = no baseline yet (never notify on startup state).
local lastSsid = false

local function notifyChange(ssid)
    if lastSsid ~= false and lastSsid ~= ssid and noctalia.getConfig("notify_events") then
        if ssid then
            noctalia.notify("WiFi", "Connected to " .. ssid)
        elseif lastSsid then
            noctalia.notify("WiFi", "Disconnected from " .. lastSsid)
        end
    end
    lastSsid = ssid
end

local function render(enabled, networks, activeSsid, activeSignal)
    -- Share full scan with the manager panel (separate runtime).
    noctalia.state.set("wifi", { enabled = enabled, networks = networks, activeSsid = activeSsid })

    if not enabled and noctalia.getConfig("hide_when_off") then
        barWidget.setVisible(false)
        return
    end
    barWidget.setVisible(true)

    if not enabled then
        barWidget.setGlyph("wifi-off")
        barWidget.setText("")
        barWidget.setTooltip("WiFi off")
        return
    end
    if not activeSsid then
        barWidget.setGlyph("wifi-question")
        barWidget.setText("")
        barWidget.setTooltip("Not connected")
        return
    end

    barWidget.setGlyph(glyphForSignal(activeSignal))
    local parts = {}
    if noctalia.getConfig("show_ssid") then
        table.insert(parts, activeSsid)
    end
    if noctalia.getConfig("show_signal") then
        table.insert(parts, activeSignal .. "%")
    end
    barWidget.setText(table.concat(parts, " "))
    barWidget.setTooltip({ { key = activeSsid, value = activeSignal .. "%" } })
end

-- NetworkManager may not be ready at shell launch; poll fast until the first
-- successful query, then settle to the normal interval.
local settled = false
local warmDeadline = os.time() + 30

local function refresh()
    noctalia.runAsync(QUERY, function(r)
        if r.exitCode ~= 0 then
            barWidget.setVisible(false)
        else
            local enabled, networks, activeSsid, activeSignal = parse(r.stdout)
            notifyChange(activeSsid)
            render(enabled, networks, activeSsid, activeSignal)
        end
        if not settled and (r.exitCode == 0 or os.time() >= warmDeadline) then
            settled = true
            noctalia.setUpdateInterval(30000)
        end
    end)
end

-- Shell-quote so a crafted SSID/password can't inject into the command.
local function shq(s)
    return "'" .. tostring(s):gsub("'", [['\'']]) .. "'"
end

-- Panel sends connect/disconnect/radio commands here.
noctalia.state.watch("wificmd", function(c)
    if not c or not c.action then
        return
    end
    -- Run once even though the widget runs per-monitor.
    if noctalia.state.get("wificmd_handled") == c.seq then
        return
    end
    noctalia.state.set("wificmd_handled", c.seq)

    local cmd
    if c.action == "radio" then
        cmd = "nmcli radio wifi " .. (c.value and "on" or "off")
    elseif c.action == "disconnect" and c.ssid then
        cmd = "nmcli con down id " .. shq(c.ssid)
    elseif c.action == "connect" and c.ssid then
        cmd = "nmcli dev wifi connect " .. shq(c.ssid)
        if c.password and c.password ~= "" then
            cmd = cmd .. " password " .. shq(c.password)
        end
    end
    if cmd then
        noctalia.runAsync(cmd, function()
            refresh()
        end, 20000)
    end
end)

noctalia.runStream(MONITOR, function(_line)
    refresh()
end)

-- Fast warm-up until the first successful query; then fallback/refresh interval.
noctalia.setUpdateInterval(3000)

function update()
    refresh()
end

function onConfigChanged()
    refresh()
end

function onClick()
    noctalia.togglePanel("mcs/wifi:networks")
end

function onRightClick()
    noctalia.runAsync("nmcli radio wifi | grep -q enabled && nmcli radio wifi off || nmcli radio wifi on")
end

refresh()
