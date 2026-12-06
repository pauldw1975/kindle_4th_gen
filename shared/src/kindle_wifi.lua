local crypto = require("ffi/crypto")
local ffi = require("ffi")
local run = require("ffi/util").execute
local hex = require("ffi/sha2").bin_to_hex
local socket = require("socket")
require("ffi/posix_h")
ffi.cdef[[unsigned int umask(unsigned int mask);]]

local Wifi = {}
local profile_path = os.getenv("KINDLE_WIFI_PROFILE") or "/probe/wifi.conf"
local state_path = "/probe/wifi-state"
local address_path = "/probe/wifi-address"
local box = "/probe/bin/busybox"

local function read(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

local function write(path, value)
    local file = io.open(path .. ".next", "w")
    if not file then return end
    local ok = file:write(value)
    local closed = file:close()
    if ok and closed and os.rename(path .. ".next", path) then return true end
    os.remove(path .. ".next")
end

local function command(action)
    local pipe = io.popen("/usr/bin/wpa_cli -p /probe/wpa_ctrl -i wlan0 " .. action .. " 2>/dev/null")
    if not pipe then return "" end
    local output = pipe:read("*a")
    pipe:close()
    return output
end

local escapes = { n = "\n", r = "\r", t = "\t", e = "\27" }
local function decode_ssid(text)
    -- Match complete escapes so an escaped literal backslash is never decoded twice.
    return (text:gsub("\\(.)(%x?)(%x?)", function(kind, first, second)
        if kind == "x" and #first == 1 and #second == 1 then
            return string.char(tonumber(first .. second, 16))
        end
        return (escapes[kind] or kind) .. first .. second
    end))
end

function Wifi.state()
    return (read(state_path) or "starting"):match("^[%a]+")
end

local function fields(output)
    local result = {}
    for line in output:gmatch("[^\r\n]+") do
        local key, value = line:match("^([%w_]+)=(.*)$")
        if key then result[key] = value end
    end
    return result
end

function Wifi.connection()
    local status = fields(command("status"))
    if status.wpa_state ~= "COMPLETED" then return false end
    return true, status.ssid and decode_ssid(status.ssid)
end

local connection_labels = {
    starting = "Starting Wi-Fi", connecting = "Connecting", reconnecting = "Reconnecting",
    online = "Connected", offline = "Disconnected", sleeping = "Wi-Fi asleep",
    getting_ip = "Waiting for an IP address",
}

local function link()
    local status = fields(command("status"))
    local state = Wifi.state()
    local associated = status.wpa_state == "COMPLETED"
    local lease = associated and read(address_path)
    local address = lease and lease:match("^%s*(%d+%.%d+%.%d+%.%d+)%s*$")
    if associated then
        state = address and "online" or "getting_ip"
    elseif state == "online" or not connection_labels[state] then
        state = "offline"
    end
    local ssid = associated and status.ssid and decode_ssid(status.ssid)
    return {state = state, label = connection_labels[state], ssid = ssid, address = address}, status, associated
end

function Wifi.status()
    local current = link()
    local ssid = current.ssid and require("util").fixUtf8(current.ssid, "�"):gsub("%c", " ")
    return ssid and (current.label .. " · " .. ssid) or current.label
end

local function router()
    for row in (read("/proc/net/route") or ""):gmatch("[^\n]+") do
        local iface, destination, gateway, flags, mask =
            row:match("^(%S+)%s+(%x+)%s+(%x+)%s+(%x+)%s+%d+%s+%d+%s+%d+%s+(%x+)")
        if iface == "wlan0" and destination == "00000000" and mask == "00000000"
                and #gateway == 8 and gateway ~= "00000000" and tonumber(flags, 16) % 4 == 3 then
            local octets = {}
            for octet in gateway:gmatch("%x%x") do table.insert(octets, 1, tostring(tonumber(octet, 16))) end
            return table.concat(octets, ".")
        end
    end
end

local function valid_rssi(level)
    return level and level >= -120 and level < 0 and level or nil
end

function Wifi.details()
    local current, status, associated = link()
    if not associated then return current end

    local signal = fields(command("signal_poll"))
    local wireless = read("/proc/net/wireless") or ""
    local level = wireless:match("wlan0:%s+%S+%s+%S+%s+([%-]?%d+)")
    current.signal = valid_rssi(tonumber(signal.RSSI)) or valid_rssi(tonumber(level))
    local frequency = tonumber(status.freq) or tonumber(signal.FREQUENCY)
    if not frequency and status.bssid then
        local bssid = status.bssid:lower()
        for row in command("scan_results"):gmatch("[^\n]+") do
            local mac, freq = row:match("^(%S+)\t(%d+)\t")
            if mac and mac:lower() == bssid then frequency = tonumber(freq); break end
        end
    end
    if frequency and frequency >= 2400 and frequency < 2500 then current.band = "2.4 GHz" end
    if frequency and frequency >= 4900 and frequency < 5900 then current.band = "5 GHz" end
    local key = status.key_mgmt
    current.security = key == "NONE" and "Open" or (key and key:match("^WPA2%-PSK") and "WPA2-Personal" or key)
    if current.address then current.router = router() end
    return current
end

function Wifi.scan()
    if Wifi.state() == "reconnecting" then
        return nil, "Wi-Fi is reconnecting. Try again shortly."
    end
    local result = command("scan")
    if not result:match("^OK") and not result:match("^FAIL%-BUSY") then
        return nil, "The Wi-Fi radio is unavailable. Try again shortly."
    end
    socket.sleep(3)
    local list = command("scan_results")
    if not list:find("bssid / frequency", 1, true) then
        return nil, "The Wi-Fi scan did not return a network list."
    end
    local entries, seen_open, seen_wpa2 = {}, {}, {}
    for row in list:gmatch("[^\n]+") do
        local freq, level, security, encoded = row:match("^%S+\t(%d+)\t([%-]?%d+)\t([^\t]*)\t(.+)$")
        if freq and tonumber(freq) < 2500 then
            -- The factory supplicant leaves the flags field empty for open access points.
            local flags = security:gsub("%[WPS%]", ""):gsub("%[WPS%-%u+%]", "")
            local open = flags == "" or flags == "[ESS]"
            local wpa2 = security:find("WPA2-PSK", 1, true) and security:find("CCMP", 1, true)
            local ssid = decode_ssid(encoded)
            if (open or wpa2) and #ssid <= 32 then
                local seen = open and seen_open or seen_wpa2
                local strength = tonumber(level)
                local network = seen[ssid]
                if network then
                    network.strength = math.max(network.strength, strength)
                else
                    network = { ssid = ssid, strength = strength, open = open }
                    entries[#entries + 1] = network
                    seen[ssid] = network
                end
            end
        end
    end
    table.sort(entries, function(a, b)
        if a.strength ~= b.strength then return a.strength > b.strength end
        if a.ssid ~= b.ssid then return a.ssid < b.ssid end
        return not a.open and b.open
    end)
    return entries
end

function Wifi.valid_password(password)
    return type(password) == "string" and ((#password == 64 and password:match("^%x+$"))
        or (#password >= 8 and #password <= 63 and password:match("^[ -~]+$")))
end

local function make_profile(ssid, password)
    local profile = "ctrl_interface=/probe/wpa_ctrl\nap_scan=2\nnetwork={\n    ssid=" .. hex(ssid) .. "\n"
    if password == nil then
        return profile .. "    key_mgmt=NONE\n    auth_alg=OPEN\n}\n"
    end
    local psk = #password == 64 and password:lower() or hex(crypto.pbkdf2_hmac_sha1(password, ssid, 4096, 32))
    return profile .. "    psk=" .. psk
        .. "\n    proto=RSN\n    key_mgmt=WPA-PSK\n    pairwise=CCMP\n    group=CCMP\n}\n"
end

local function join(ssid, secured)
    command("disconnect")
    os.remove(address_path)
    run(box, "ifconfig", "wlan0", "0.0.0.0")
    run(box, "route", "del", "default", "dev", "wlan0")
    os.remove("/etc/resolv.conf")
    if not command("reconfigure"):match("^OK") or not command("reconnect"):match("^OK") then
        return nil, "The Wi-Fi radio could not load the network."
    end
    for _ = 1, 25 do
        local status = command("status")
        local associated = ("\n" .. status):match("\nssid=([^\n]*)")
        if status:find("wpa_state=COMPLETED", 1, true)
                and (not ssid or (associated and decode_ssid(associated) == ssid)) then
            run(box, "timeout", "-s", "KILL", "-t", "17", box, "udhcpc",
                "-i", "wlan0", "-n", "-q", "-t", "5", "-T", "3", "-s", "/probe/wifi-dhcp")
            if read(address_path) then return true end
            return nil, "Wi-Fi joined, but the network did not assign an IP address."
        end
        socket.sleep(0.6)
    end
    return nil, secured and "The Kindle could not join that network. Check the password and try again."
        or "The Kindle could not join that network. Try again shortly."
end

function Wifi.connect(ssid, password)
    local state = Wifi.state()
    if state == "starting" or state == "connecting" or state == "reconnecting" then
        return nil, "Wi-Fi is still starting or connecting. Try again shortly."
    end
    if type(ssid) ~= "string" or #ssid < 1 or #ssid > 32 then
        return nil, "The Wi-Fi network name is invalid."
    end
    if password ~= nil and not Wifi.valid_password(password) then
        return nil, "Enter a WPA2 password of 8 to 63 characters or a 64-digit network key."
    end

    local previous = read(profile_path)
    local new_profile = make_profile(ssid, password)
    local old_mask = ffi.C.umask(63) -- 077 keeps the derived key private.
    if not previous or not write(profile_path, new_profile) then
        ffi.C.umask(old_mask)
        return nil, "The network profile could not be written."
    end
    write(state_path, "connecting\n")
    local ok, joined, message = pcall(join, ssid, password ~= nil)
    if not ok then
        joined, message = nil, "The Wi-Fi connection could not be completed."
    end
    local online = joined
    if not joined and write(profile_path, previous) and state == "online" then
        online = join()
    end
    write(state_path, online and "online\n" or "offline\n")
    ffi.C.umask(old_mask)
    local pid_file = os.getenv("KINDLE_NETWORK_HOOK") and "/probe/network-clock.pid" or "/probe/wral-worker.pid"
    local pid = tonumber(read(pid_file))
    if online and pid and pid > 1 and pid % 1 == 0 then ffi.C.kill(pid, 10) end
    return joined, message
end

return Wifi
