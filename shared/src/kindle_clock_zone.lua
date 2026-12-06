local ffi = require("ffi")

ffi.cdef[[
    long readlink(const char *path, char *buffer, size_t size);
    int symlink(const char *target, const char *linkpath);
    int setenv(const char *name, const char *value, int overwrite);
    void tzset(void);
]]

local Zone = { default = "America/New_York" }
local directory = "/usr/share/zoneinfo/"
local state = (os.getenv("KO_HOME") or "/probe/reader-data") .. "/"
local selected = state .. "clock-localtime"
local automatic = state .. "clock-auto-zone"
local applied

function Zone.read(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local value = file:read("*l")
    file:close()
    return value
end

local function link_target(path)
    local buffer = ffi.new("char[256]")
    local size = ffi.C.readlink(path, buffer, 256)
    if size > 0 and size < 256 then return ffi.string(buffer, size) end
end

local function replace_link(path, target)
    local next_path = path .. ".next"
    if link_target(path) == target then return true end
    os.remove(next_path)
    if ffi.C.symlink(target, next_path) == 0 and os.rename(next_path, path) then return true end
    os.remove(next_path)
end

local function valid(zone)
    if type(zone) ~= "string" or #zone > 100 or not zone:match("^[%w_+/-]+$") then return false end
    local file = io.open(directory .. zone, "rb")
    if not file then return false end
    local magic = file:read(4)
    file:close()
    return magic == "TZif"
end

local function zone_name(target)
    local name = target and target:sub(#directory + 1)
    if name and target:sub(1, #directory) == directory and valid(name) then return name end
end

function Zone.current()
    local manual = zone_name(link_target(selected))
    return manual or zone_name(link_target(automatic)) or Zone.default, manual == nil
end

function Zone.apply()
    local zone, is_auto = Zone.current()
    if zone ~= applied and ffi.C.setenv("TZ", ":" .. directory .. zone, 1) == 0 then
        ffi.C.tzset()
        applied = zone
    end
    return zone, is_auto
end

function Zone.select(zone)
    return (zone == nil or valid(zone))
        and replace_link(selected, zone and directory .. zone or automatic)
end

function Zone.last_sync()
    return tonumber(Zone.read("/probe/clock-last-sync"))
end

function Zone.request_detection()
    local request = io.open("/probe/clock-detect-now", "w")
    if not request then return end
    request:close()
    local pid_file = os.getenv("KINDLE_NETWORK_HOOK") and "/probe/network-clock.pid" or "/probe/wral-worker.pid"
    local pid = tonumber(Zone.read(pid_file))
    if pid and pid > 1 and pid % 1 == 0 then
        require("ffi/posix_h")
        ffi.C.kill(pid, 10) -- Linux SIGUSR1
    end
end

function Zone.initialize()
    if not zone_name(link_target(automatic)) then
        assert(replace_link(automatic, directory .. Zone.default), "Could not initialize automatic time zone")
    end
    if not zone_name(link_target(selected)) then
        assert(Zone.select(), "Could not initialize local time zone")
    end
end

function Zone.detect()
    local _, is_auto = Zone.current()
    if not is_auto then return true end

    local https = loadfile("/probe/kindle-https.lua")
    local response, status
    if https then
        local ca = io.open("/probe/network-cacert.pem", "r")
        if ca then ca:close() end
        response, status = https().get("ipinfo.io", "/json", "Kindle-Clock/1.0",
            ca and "/probe/network-cacert.pem" or "/probe/wral-cacert.pem")
    else
        response, status = dofile("/probe/wral-api.lua").get("ipinfo.io", "/json")
    end
    local result = response and require("dkjson").decode(response)
    local zone = type(result) == "table" and result.timezone
    if not valid(zone) then return nil, "Time zone lookup unavailable (" .. tostring(status) .. ")" end
    -- Only the automatic target changes. A manual selection stays in effect.
    if not replace_link(automatic, directory .. zone) then return nil, "Could not save detected time zone" end
    return true
end

function Zone.search(query)
    local term = query:lower():gsub("_", " "):match("^%s*(.-)%s*$")
    if #term < 2 then return {} end
    local file = io.open("/probe/clock-zones", "r")
    if not file then return {} end
    local matches = {}
    for name in file:lines() do
        local normalized = name:lower():gsub("_", " ")
        if normalized == term then
            file:close()
            return { name }
        end
        if #matches < 15 and normalized:find(term, 1, true) then matches[#matches + 1] = name end
    end
    file:close()
    return matches
end

return Zone
