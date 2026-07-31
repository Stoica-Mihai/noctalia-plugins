-- Battery Monitor: aggregates every peripheral battery into one bar widget.
--   * upower devices (game controllers, BT headsets/keyboards, anything with a battery)
--   * Keychron mouse via raw HID (battery.py) — the one thing upower can't see
-- Shows the lowest battery by default; scroll to cycle devices. Low-battery
-- notifications are per-device and persist across restarts (pluginDataDir).

local STATE_FILE = noctalia.pluginDataDir() .. "/notified.json"

local function batteryGlyph(percent, charging)
    if charging then
        return "battery-charging"
    end
    local level = math.floor(percent / 25 + 0.5)
    return "battery-" .. math.clamp(level, 0, 4)
end

-- One shell call gathers all upower batteries + the mouse HID reading.
local function gatherCommand()
    local script = noctalia.pluginDir() .. "/battery.py"
    -- Peripherals are named <type>_dev_<MAC> (mouse_dev, keyboard_dev, …), not
    -- just battery_*, so filter by exclusion; parse drops any entry without a
    -- percentage (line_power, etc.).
    return "for d in $(upower -e | grep -vE 'DisplayDevice|line_power'); do echo \"DEV $d\"; upower -i \"$d\"; done; "
        .. "echo MOUSE; python3 " .. script .. " 2>/dev/null; true"
end

local function parse(stdout)
    local devices = {}
    local cur = nil
    local inMouse = false
    for line in (stdout .. "\n"):gmatch("(.-)\n") do
        if line:sub(1, 4) == "DEV " then
            cur = { id = line:sub(5), name = "Battery", percent = nil, charging = false }
            table.insert(devices, cur)
            inMouse = false
        elseif line == "MOUSE" then
            cur = nil
            inMouse = true
        elseif inMouse then
            local data = noctalia.json.decode(line)
            if data and data.percent then
                table.insert(devices, {
                    id = "keychron-hid", name = data.name or "Keychron",
                    percent = data.percent, charging = data.charging == true,
                })
            end
        elseif cur then
            local model = line:match("^%s*model:%s*(.+)$")
            local pct = line:match("^%s*percentage:%s*(%d+)")
            local state = line:match("^%s*state:%s*(%S+)")
            if model then cur.name = model end
            if pct then cur.percent = tonumber(pct) end
            if state then cur.charging = (state == "charging" or state == "fully-charged") end
        end
    end
    -- Drop upower entries that never reported a percentage.
    local out = {}
    for _, d in ipairs(devices) do
        if d.percent then table.insert(out, d) end
    end
    table.sort(out, function(a, b) return a.percent < b.percent end)
    return out
end

-- ── persisted per-device low-notify state ──
local notified = {}
do
    local body = noctalia.readFile(STATE_FILE)
    if body then
        local ok = noctalia.json.decode(body)
        if type(ok) == "table" then notified = ok end
    end
end

local function saveNotified()
    noctalia.writeFile(STATE_FILE, noctalia.json.encode(notified))
end

local function checkLow(devices)
    if not noctalia.getConfig("notify_low") then return end
    local threshold = noctalia.getConfig("low_threshold") or 20
    local changed = false
    for _, d in ipairs(devices) do
        if d.charging or d.percent > threshold then
            if notified[d.id] then notified[d.id] = nil; changed = true end
        elseif not notified[d.id] then
            noctalia.notifyError("Battery low", d.name .. " at " .. d.percent .. "%")
            notified[d.id] = true
            changed = true
        end
    end
    if changed then saveNotified() end
end

-- ── display ──
local lastDevices = {}
-- Which device the bar shows: an explicit device id, or nil = auto (lowest %).
local selectedId = nil

-- Device shown in the bar: the explicit pick if still present, else the lowest.
local function resolveChosen()
    if #lastDevices == 0 then
        return nil
    end
    if selectedId then
        for _, d in ipairs(lastDevices) do
            if d.id == selectedId then
                return d
            end
        end
    end
    return lastDevices[1] -- sorted ascending, so [1] is the lowest
end

-- Share device list + the resolved chosen id with the panel (separate runtime).
local function publish()
    noctalia.state.set("devices", lastDevices)
    local c = resolveChosen()
    noctalia.state.set("chosenId", c and c.id or "")
end

local function render()
    if #lastDevices == 0 then
        barWidget.setVisible(false)
        return
    end
    barWidget.setVisible(true)
    local d = resolveChosen()

    barWidget.setGlyph(batteryGlyph(d.percent, d.charging))
    barWidget.setText(noctalia.getConfig("show_percent") and (d.percent .. "%") or "")

    local rows = {}
    for _, dev in ipairs(lastDevices) do
        local marker = (dev.id == d.id) and "▸ " or "  "
        local val = dev.percent .. "%" .. (dev.charging and " +" or "")
        table.insert(rows, { key = marker .. dev.name, value = val })
    end
    barWidget.setTooltip(rows)
end

-- Panel sends the picked device id here.
noctalia.state.watch("select", function(s)
    if s and s.id then
        selectedId = s.id
        render()
        publish()
    end
end)

-- At shell launch upower/services may not be ready yet, so the first poll can
-- come back empty. Poll fast until the first device appears (or a short warm-up
-- window elapses), then settle to the configured interval — otherwise the widget
-- stays blank until the next slow tick.
local function realInterval()
    return (noctalia.getConfig("poll_seconds") or 60) * 1000
end
local settled = false
local warmDeadline = os.time() + 30

local function poll()
    noctalia.runAsync(gatherCommand(), function(r)
        lastDevices = parse(r.stdout or "")
        checkLow(lastDevices)
        render()
        publish()
        if not settled and (#lastDevices > 0 or os.time() >= warmDeadline) then
            settled = true
            noctalia.setUpdateInterval(realInterval())
        end
    end)
end

-- Event-driven: upower emits "device added/removed/changed" lines on connect,
-- disconnect, and battery changes → refresh immediately instead of waiting for
-- the poll tick. The periodic poll below stays as a fallback and to pick up the
-- Keychron mouse, which upower can't see.
noctalia.runStream("upower --monitor", function(line)
    if line:find("device ") then
        poll()
    end
end)

-- Fast warm-up interval until the first data lands (see poll()).
noctalia.setUpdateInterval(3000)

function update()
    poll()
end

function onConfigChanged()
    if settled then
        noctalia.setUpdateInterval(realInterval())
    end
    poll()
end

-- Left click opens the device panel (full list, no scrolling).
function onClick()
    noctalia.togglePanel("mcs/battery-monitor:devices")
end

-- Scroll over the widget to cycle which device is shown.
function onScroll(_axis, steps)
    if #lastDevices == 0 then return end
    local chosen = resolveChosen()
    local cur = 1
    for i, d in ipairs(lastDevices) do
        if d.id == chosen.id then
            cur = i
            break
        end
    end
    local dir = steps > 0 and 1 or -1
    local nextIdx = ((cur - 1 + dir) % #lastDevices) + 1
    selectedId = lastDevices[nextIdx].id
    render()
    publish()
end

poll()
