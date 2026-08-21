-- Bluetooth glyph + always-visible connected-device count.
-- Event-driven: bluetoothctl monitor stream triggers refreshes; slow fallback
-- poll only as a safety net if the stream dies.

-- Adapter power + one line per known device: DEV|mac|connected|battery|name.
-- Level-bracket long string: the sed's [[:space:]] contains ]] which would
-- otherwise close a plain [[ ]] string early.
local QUERY = [==[
bluetoothctl show | grep -m1 'Powered:'
echo ===
for mac in $(bluetoothctl devices 2>/dev/null | awk '{print $2}'); do
  info=$(bluetoothctl info "$mac" 2>/dev/null)
  name=$(printf '%s\n' "$info" | sed -n 's/^[[:space:]]*Name: //p' | head -1)
  conn=0; printf '%s\n' "$info" | grep -q 'Connected: yes' && conn=1
  batt=$(printf '%s\n' "$info" | sed -n 's/.*Battery Percentage:.*(\([0-9]\{1,3\}\)).*/\1/p' | head -1)
  printf 'DEV|%s|%s|%s|%s\n' "$mac" "$conn" "$batt" "$name"
done
]==]
-- tail -f keeps stdin open; bluetoothctl -m quits on stdin EOF.
local MONITOR = "tail -f /dev/null | bluetoothctl -m"

local function parse(stdout)
    local powered = stdout:find("Powered:%s*yes") ~= nil
    local devices = {}
    for line in stdout:gmatch("[^\n]+") do
        local mac, conn, batt, name = line:match("^DEV|([^|]*)|([^|]*)|([^|]*)|(.*)$")
        if mac then
            table.insert(devices, {
                mac = mac,
                connected = conn == "1",
                battery = tonumber(batt),
                name = (name ~= "" and name) or mac,
            })
        end
    end
    return powered, devices
end

local function connectedNames(devices)
    local names = {}
    for _, d in ipairs(devices) do
        if d.connected then
            names[#names + 1] = d.name
        end
    end
    return names
end

local function render(powered, devices)
    local names = connectedNames(devices)
    local count = #names

    -- Share full device list with the manager panel (separate runtime).
    noctalia.state.set("bt", { powered = powered, devices = devices })

    if not powered and noctalia.getConfig("hide_when_off") then
        barWidget.setVisible(false)
        return
    end
    barWidget.setVisible(true)

    if not powered then
        barWidget.setGlyph("bluetooth-off")
        barWidget.setText("")
        barWidget.setTooltip("Bluetooth off")
        return
    end

    if count > 0 then
        barWidget.setGlyph("bluetooth-connected")
        barWidget.setText(tostring(count))
        local rows = {}
        for _, name in ipairs(names) do
            table.insert(rows, { key = name, value = "connected" })
        end
        barWidget.setTooltip(rows)
    else
        barWidget.setGlyph("bluetooth")
        barWidget.setText(noctalia.getConfig("show_zero") and "0" or "")
        barWidget.setTooltip("No devices connected")
    end
end

-- nil until the first successful query so startup state never notifies.
local known = nil

local function notifyDiff(names)
    local current = {}
    for _, name in ipairs(names) do
        current[name] = true
    end
    if known ~= nil and noctalia.getConfig("notify_events") then
        for name in pairs(current) do
            if not known[name] then
                noctalia.notify("Bluetooth", name .. " connected")
            end
        end
        for name in pairs(known) do
            if not current[name] then
                noctalia.notify("Bluetooth", name .. " disconnected")
            end
        end
    end
    known = current
end

-- bluez may not be ready at shell launch; poll fast until the first successful
-- query, then settle to the normal interval.
local settled = false
local warmDeadline = os.time() + 30

local function refresh()
    noctalia.runAsync(QUERY, function(r)
        if r.exitCode ~= 0 then
            barWidget.setVisible(false)
        else
            local powered, devices = parse(r.stdout)
            notifyDiff(connectedNames(devices))
            render(powered, devices)
        end
        if not settled and (r.exitCode == 0 or os.time() >= warmDeadline) then
            settled = true
            noctalia.setUpdateInterval(60000)
        end
    end)
end

-- Monitor lines carry ANSI codes; substring match survives them. NEW/DEL fire
-- for non-device objects too — the extra refreshes are one cheap query each.
noctalia.runStream(MONITOR, function(line)
    if line:find("Connected:") or line:find("Powered:") or line:find("NEW") or line:find("DEL") then
        refresh()
    end
end)

-- Fast warm-up until the first successful query (see refresh()).
noctalia.setUpdateInterval(3000)

function update()
    refresh()
end

function onConfigChanged()
    refresh()
end

-- Panel sends connect/disconnect/power commands here.
noctalia.state.watch("btcmd", function(c)
    if not c or not c.action then
        return
    end
    -- The widget runs once per monitor; only one runtime should execute each
    -- command. Claim it by seq so the others skip (avoids br-connection-busy).
    if noctalia.state.get("btcmd_handled") == c.seq then
        return
    end
    noctalia.state.set("btcmd_handled", c.seq)

    -- argv tables (no shell): a crafted device name can't inject.
    local argv
    if c.action == "power" then
        argv = { "bluetoothctl", "power", c.value and "on" or "off" }
    elseif c.action == "connect" and c.mac then
        argv = { "bluetoothctl", "connect", c.mac }
    elseif c.action == "disconnect" and c.mac then
        argv = { "bluetoothctl", "disconnect", c.mac }
    elseif c.action == "remove" and c.mac then
        argv = { "bluetoothctl", "remove", c.mac }
    end
    if argv then
        -- connect can take ~8s for a device that is off; 5s default would kill it.
        noctalia.runAsync(argv, function()
            refresh()
        end, 15000)
    end
end)

function onClick()
    noctalia.togglePanel("mcs/bluetooth-count:manager")
end

function onRightClick()
    noctalia.runAsync("bluetoothctl show | grep -qm1 'Powered: yes' && bluetoothctl power off || bluetoothctl power on")
end

refresh()
