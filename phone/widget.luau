-- Phone widget via KDE Connect: shows phone battery, click to ring.
-- Battery comes from the KDE Connect daemon over dbus; the phone needs the
-- KDE Connect app paired. Phone notifications are bridged by the daemon itself
-- into the system notification service — this widget doesn't handle those.

-- KDE Connect keeps a device flagged reachable for ~2 min after an abrupt
-- network drop (dead TCP socket not yet timed out), so its own flag is unreliable
-- for presence. Instead: take the daemon's device id + ip, then do a 1s TCP probe
-- to the KDE Connect port — a fresh connect fails fast when the phone is really
-- gone. Only emit battery JSON when the probe says the phone is actually there.
local GATHER = [[
line=$(kdeconnect-cli -a 2>/dev/null | head -1)
id=$(echo "$line" | grep -oE '[0-9a-f]{32}' | head -1)
ip=$(echo "$line" | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
if [ -n "$id" ] && [ -n "$ip" ]; then
  timeout 1 bash -c "exec 3<>/dev/tcp/$ip/1716" 2>/dev/null
  if [ $? -ne 124 ]; then
    name=$(echo "$line" | sed -n 's/^- \(.*\): [0-9a-f]\{32\}.*/\1/p')
    base="/modules/kdeconnect/devices/$id/battery"
    charge=$(busctl --user get-property org.kde.kdeconnect "$base" org.kde.kdeconnect.device.battery charge 2>/dev/null | awk '{print $2}')
    charging=$(busctl --user get-property org.kde.kdeconnect "$base" org.kde.kdeconnect.device.battery isCharging 2>/dev/null | awk '{print $2}')
    printf '{"id":"%s","name":"%s","charge":%s,"charging":%s}\n' "$id" "$name" "${charge:-null}" "${charging:-false}"
  fi
fi
]]

local lowNotified = false

local function checkLow(charge, charging)
    if not noctalia.getConfig("notify_low") then return end
    local threshold = noctalia.getConfig("low_threshold") or 15
    if charging or charge > threshold then
        lowNotified = false
    elseif not lowNotified then
        noctalia.notifyError("Phone battery low", charge .. "% remaining")
        lowNotified = true
    end
end

local function render(data)
    if not data or not data.id then
        noctalia.state.set("phone", { connected = false })
        if noctalia.getConfig("hide_when_absent") then
            barWidget.setVisible(false)
        else
            barWidget.setVisible(true)
            barWidget.setGlyph("device-mobile")
            barWidget.setText("")
            barWidget.setTooltip("Phone not connected")
        end
        return
    end

    local charge = type(data.charge) == "number" and data.charge or nil
    -- Share with the control panel (separate runtime).
    noctalia.state.set("phone", {
        connected = true,
        name = data.name,
        charge = charge,
        charging = data.charging == true,
    })

    barWidget.setVisible(true)
    barWidget.setGlyph("device-mobile")

    if not charge then
        barWidget.setText("")
        barWidget.setTooltip(data.name .. " (no battery data)")
        return
    end

    checkLow(charge, data.charging == true)
    barWidget.setText(noctalia.getConfig("show_percent") and (charge .. "%") or "")
    barWidget.setTooltip({
        { key = data.name, value = charge .. "%" .. (data.charging and " +" or "") },
    })
end

-- The KDE Connect daemon is often not ready at shell launch, so the first poll
-- can find no device. Poll fast until the phone appears (or a warm-up window
-- elapses), then settle to the normal interval.
local settled = false
local warmDeadline = os.time() + 30

local function poll()
    noctalia.runAsync(GATHER, function(r)
        local data = nil
        local line = (r.stdout or ""):match("({.-})")
        if line then data = noctalia.json.decode(line) end
        render(data)
        if not settled and ((data and data.id) or os.time() >= warmDeadline) then
            settled = true
            noctalia.setUpdateInterval(30000)
        end
    end)
end

-- Event-driven: KDE Connect emits dbus signals on battery change and
-- reachability change → refresh immediately. Poll below is the fallback.
noctalia.runStream(
    "dbus-monitor --session \"type='signal',interface='org.kde.kdeconnect.device.battery'\" "
        .. "\"type='signal',interface='org.kde.kdeconnect.device'\"",
    function(line)
        if line:find("refreshed") or line:find("eachable") then
            poll()
        end
    end
)

-- Notify on files received from the phone. The standalone daemon has no applet
-- to post these, so the widget does it. shareReceived carries the file URL.
noctalia.runStream(
    "dbus-monitor --session \"interface='org.kde.kdeconnect.device.share',member='shareReceived'\"",
    function(line)
        -- dbus-monitor emits its own NameAcquired/NameLost signals carrying bus
        -- names like ":1.1316" — ignore anything that isn't a real file path/URL.
        local url = line:match('string "(.-)"')
        if url and url:find("/") and not url:find("^:") and noctalia.getConfig("notify_received") then
            local name = noctalia.string.urlDecode(url:match("([^/]+)$") or url)
            noctalia.notify("Phone", "Received " .. name)
        end
    end
)

-- ── action commands (triggered from the control panel via state) ──

-- Discover the device in-shell (no dependency on cached id).
local ID = "id=$(kdeconnect-cli -a --id-name-only 2>/dev/null | head -1 | cut -d' ' -f1); [ -z \"$id\" ] && exit 0"

local function ringCmd()
    return ID .. "; kdeconnect-cli --ring -d \"$id\""
end

-- Mount phone storage and open it in a file manager; detached via setsid so it
-- survives past the async call.
local function filesCmd()
    local sub = noctalia.getConfig("storage_subpath") or "storage/emulated/0"
    return table.concat({
        ID,
        "kdeconnect-cli --mount -d \"$id\"",
        "mp=$(kdeconnect-cli --get-mount-point -d \"$id\" 2>/dev/null)",
        "store=\"$mp/" .. sub .. "\"",
        "for i in $(seq 1 30); do ls \"$store\" >/dev/null 2>&1 && break; sleep 0.5; done",
        "for fm in nautilus dolphin thunar nemo pcmanfm caja; do "
            .. "command -v \"$fm\" >/dev/null 2>&1 && exec setsid -f \"$fm\" \"$store\"; done",
        "exec setsid -f xdg-open \"$store\"",
    }, "; ")
end

-- Pick files with zenity and send them to the phone.
local function sendCmd()
    return table.concat({
        ID,
        "sel=$(zenity --file-selection --multiple --separator='\\n' --title='Send to phone' 2>/dev/null) || exit 0",
        "printf '%s\\n' \"$sel\" | while IFS= read -r f; do "
            .. "[ -n \"$f\" ] && kdeconnect-cli --share \"$f\" -d \"$id\"; done",
    }, "; ")
end

-- Panel sends action commands here.
noctalia.state.watch("phonecmd", function(c)
    if not c or not c.action then
        return
    end
    if noctalia.state.get("phonecmd_handled") == c.seq then
        return
    end
    noctalia.state.set("phonecmd_handled", c.seq)
    if c.action == "ring" then
        noctalia.runAsync(ringCmd())
    elseif c.action == "files" then
        noctalia.runAsync(filesCmd())
    elseif c.action == "send" then
        noctalia.runAsync(sendCmd())
    end
end)

-- Fast warm-up until the first poll finds the phone (see poll()).
noctalia.setUpdateInterval(3000)

function update()
    poll()
end

function onConfigChanged()
    poll()
end

function onClick()
    noctalia.togglePanel("mcs/phone:control")
end

poll()
