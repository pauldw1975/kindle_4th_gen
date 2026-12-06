local ffi = require("ffi")
require("ffi/posix_h")
ffi.cdef[[void sync(void);]]

local Power = {}
local power_state = "/sys/power/state"

local function read(path)
    local file = io.open(path, "r")
    if not file then return end
    local contents = file:read("*a")
    file:close()
    return contents
end

local function write(path, contents)
    local file, err = io.open(path, "w")
    if not file then return nil, err end
    local ok, write_error = file:write(contents)
    local closed, close_error = file:close()
    if not ok or not closed then return nil, write_error or close_error end
    return true
end

function Power.available()
    local options = read(power_state) or ""
    return (" " .. options:gsub("%s+", " ") .. " "):find(" mem ", 1, true) ~= nil
end

-- Only the RAM preview uses an alarm to recover from a failed Power-button wake.
local function arm_test_alarm()
    for _, rtc in ipairs({"rtc0", "rtc1"}) do
        local path = "/sys/class/rtc/" .. rtc .. "/wakealarm"
        local active = read(path)
        if active and active:match("^%s*$") and write(path, "+75\n") then return path end
    end
end

function Power.suspend()
    os.execute("/probe/bin/busybox sh /probe/wifi-reader-init suspend >/probe/wifi-suspend.log 2>&1")
    ffi.C.sync()

    local test = read("/probe/sleep-test")
    local alarm = test and arm_test_alarm()
    local before = test and os.time()
    local ok, err = write(power_state, "mem\n")
    if alarm then write(alarm, "0\n") end
    if not ok then return nil, "The Kindle could not enter sleep.\n" .. tostring(err) end
    if test then
        local detail = alarm and "RTC fallback armed for 75 seconds." or "RTC fallback unavailable."
        return true, string.format("Sleep returned after %.0f seconds.\n%s", os.difftime(os.time(), before), detail)
    end
    return true
end

function Power.resume()
    os.execute("/probe/bin/busybox sh /probe/wifi-reader-init resume >/probe/wifi-resume.log 2>&1 &")
end

return Power
