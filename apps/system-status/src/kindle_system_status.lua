local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local app = ... or "/probe"
local Zone = dofile("/probe/clock-zone.lua")
local Storage = dofile(app .. "/storage-breakdown.lua")
local Status = InputContainer:extend{
    covers_fullscreen = true,
    modal = true,
    stop_events_propagation = true,
    home_icon = app .. "/home-system-status.svg",
}

local battery_path = "/sys/devices/system/yoshi_battery/yoshi_battery0/"
local battery_sample, battery_drop
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local dark, gray, light = Blitbuffer.COLOR_GRAY_4, Blitbuffer.COLOR_GRAY_7, Blitbuffer.COLOR_GRAY_D
local regular, bold = "NotoSans-Regular.ttf", "NotoSans-Bold.ttf"
local category_top, category_height = 250, 70
local item_top, item_height, items_per_page = 135, 90, 6
local footer_top, footer_bottom = 730, 782

local function read_number(path)
    local value = Zone.read(path)
    return value and tonumber(value:match("^%s*([+-]?%d+)"))
end

local function battery_status()
    local level = read_number(battery_path .. "battery_capacity")
    if level and (level < 0 or level > 100) then level = nil end

    local charger = "/sys/devices/platform/fsl-usb2-udc/"
    local connected = read_number(charger .. "connected")
    if connected == nil then
        charger = "/sys/devices/platform/arc_udc/"
        connected = read_number(charger .. "connected")
    end
    local charging = read_number(charger .. "charging")
    if connected == 0 then return level, "Unplugged", false end
    if charging == 1 then return level, "Charging", true end
    if connected == 1 then
        if level == 100 then return level, "Full", true end
        if charging == 0 then return level, "Plugged in", true end
    end

    local current = read_number(battery_path .. "battery_current")
    if current and current > 0 then return level, "Charging", true end
    if connected == 1 then return level, "Plugged in", true end
    if current and current < 0 then return level, "Discharging", false end
    return level, "Power state unavailable"
end

local function memory_status()
    local file = io.open("/proc/meminfo", "r")
    if not file then return end
    local memory = {}
    for line in file:lines() do
        local key, value = line:match("^(%w+):%s+(%d+)")
        if key then memory[key] = tonumber(value) end
    end
    file:close()

    local total = memory.MemTotal
    if not total or total == 0 then return end
    local available = memory.MemAvailable
    if not available and memory.MemFree then
        -- The 2.6.31 kernel predates MemAvailable. Include reclaimable cache in the estimate.
        available = memory.MemFree + (memory.Buffers or 0) + (memory.Cached or 0)
            + (memory.SReclaimable or 0) - (memory.Shmem or 0)
    end
    if not available then return end
    available = math.max(0, math.min(total, available))
    return total - available, total, available
end

local function format_size(kib)
    if kib >= 1048576 then return string.format("%.2f GiB", kib / 1048576) end
    if kib >= 1024 then return string.format("%.1f MiB", kib / 1024) end
    return string.format("%g KiB", kib)
end

local function duration(seconds)
    if not seconds then return "Unavailable" end
    local minutes = math.floor(seconds / 60)
    if minutes == 0 then return "< 1 min" end
    local hours = math.floor(minutes / 60)
    local days = math.floor(hours / 24)
    if days > 0 then return string.format("%dd %dh", days, hours % 24) end
    if hours > 0 then return string.format("%dh %dm", hours, minutes % 60) end
    return string.format("%d min", minutes)
end

local function discharge(level, plugged_in, now)
    if level == nil or plugged_in then
        battery_sample, battery_drop = nil, nil
        return plugged_in and "On external power" or "Unavailable"
    end
    if not battery_sample or now < battery_sample.time or level > battery_sample.level then
        battery_sample, battery_drop = { level = level, time = now }, nil
    elseif level < battery_sample.level then
        battery_drop = string.format("%d%% → %d%% over %s", battery_sample.level, level,
            duration(now - battery_sample.time))
        battery_sample = { level = level, time = now }
    end
    return battery_drop or (now > battery_sample.time and "No drop recorded" or "Waiting for another reading")
end

function Status:init()
    self:onScreenResize(Screen:getSize())
    self.tick = function()
        if UIManager:getTopmostVisibleWidget() == self then
            self:read_status()
            UIManager:setDirty(self, "ui")
        end
        UIManager:scheduleIn(60 - os.time() % 60, self.tick)
    end
end

function Status:onScreenResize(dimen)
    self.dimen = dimen
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = dimen } } }
    self.scale = math.min(dimen.w / 600, dimen.h / 800)
    self.font_scale = self.scale * 100 / Screen:scaleBySize(100)
    self.left = math.floor((dimen.w - 600 * self.scale) / 2)
    self.top = math.floor((dimen.h - 800 * self.scale) / 2)
end

function Status:read_status()
    Zone.apply()
    self.now = os.time()
    local level, power, plugged_in = battery_status()
    local ram_used, ram_total, ram_available = memory_status()
    local disk_used, disk_total, disk_available = Storage.summary()
    local uptime = Zone.read("/proc/uptime")
    self.level, self.power = level, power
    self.ram = ram_total and ram_used / ram_total or nil
    self.ram_usage = ram_total and string.format("%.0f of %.0f MiB used", ram_used / 1024, ram_total / 1024)
    self.ram_free = ram_available and string.format("%.0f MiB available", ram_available / 1024)
    self.storage = disk_total and disk_used / disk_total or nil
    self.disk_usage = disk_total and string.format("%.2f of %.2f GiB used", disk_used / 1048576, disk_total / 1048576)
    self.disk_free = disk_available and string.format("%.2f GiB free", disk_available / 1048576)
    self.wifi = self.wifi_status and self.wifi_status() or "Unavailable"
    self.uptime = duration(uptime and tonumber(uptime:match("^%S+")))
    self.drain = discharge(level, plugged_in, self.now)
end

function Status:onShow()
    self:read_status()
    UIManager:scheduleIn(60 - self.now % 60, self.tick)
end

function Status:onCloseWidget()
    UIManager:unschedule(self.tick)
    self:cancel_storage_scan()
end

function Status:cancel_storage_scan()
    if self.scan_step then
        UIManager:unschedule(self.scan_step)
        self.scan_step = nil
    end
end

function Status:open_storage()
    self.storage_open, self.breakdown, self.scan_failed = true, nil, nil
    local thread = coroutine.create(function() return Storage.breakdown(nil, coroutine.yield) end)
    self.scan_step = function()
        local ok, result = coroutine.resume(thread)
        if ok and coroutine.status(thread) ~= "dead" then
            UIManager:scheduleIn(0.02, self.scan_step)
        else
            self.breakdown = ok and result or nil
            self.scan_failed = not self.breakdown
            self.scan_step = nil
            UIManager:setDirty(self, "ui")
        end
    end
    UIManager:scheduleIn(0.1, self.scan_step)
    UIManager:setDirty(self, "full")
end

function Status:onTap(_, gesture)
    local x = (gesture.pos.x - self.left) / self.scale
    local y = (gesture.pos.y - self.top) / self.scale
    if x < 40 or x >= 560 then return true end
    if not self.storage_open then
        if y >= 458 and y < 572 then self:open_storage() end
        return true
    end

    if y >= footer_top and y < footer_bottom then
        if x < 180 then
            if self.category then
                self.category, self.page = nil, nil
            else
                self:cancel_storage_scan()
                self.storage_open = nil
                self:read_status()
            end
        elseif self.category then
            local pages = math.max(1, math.ceil(#self.category.entries / items_per_page))
            if x >= 245 and x < 390 then self.page = math.max(1, self.page - 1) end
            if x >= 415 then self.page = math.min(pages, self.page + 1) end
        end
        UIManager:setDirty(self, "full")
    elseif self.breakdown and not self.category and y >= category_top then
        local row = self.breakdown.categories[1 + math.floor((y - category_top) / category_height)]
        if row and row.entries then
            self.category, self.page = row, 1
            UIManager:setDirty(self, "full")
        end
    end
    return true
end

local function paint_storage(self, text, rect)
    local function button(label, x, width)
        rect(x, footer_top, width, 2, black)
        rect(x, footer_bottom - 2, width, 2, black)
        rect(x, footer_top, 2, footer_bottom - footer_top, black)
        rect(x + width - 2, footer_top, 2, footer_bottom - footer_top, black)
        text(label, 22, x + width / 2, 756, width - 16, bold, black, "center")
    end

    local title = self.category and self.category.name or "Internal storage"
    text(title, 38, 40, 63, 520, bold)
    rect(40, 103, 520, 3, black)
    button("Back", 40, 140)

    local breakdown = self.breakdown
    if not breakdown then
        local message = self.scan_failed and "Storage details unavailable." or "Calculating storage…"
        text(message, 25, 40, 175, 520, regular, dark)
        return
    end

    if self.category then
        local entries = self.category.entries
        if #entries == 0 then text("No files in this category.", 25, 40, 175, 520, regular, dark) end
        local first = (self.page - 1) * items_per_page + 1
        for index = first, math.min(first + items_per_page - 1, #entries) do
            local entry, y = entries[index], item_top + (index - first) * item_height
            text(entry.name, 23, 40, y + 16, 385, bold)
            text(format_size(entry.size), 21, 560, y + 16, 125, bold, black, "right")
            if entry.filename then text(entry.filename:gsub("%c", " "), 17, 40, y + 48, 520, regular, dark) end
            rect(40, y + item_height - 12, 520, 1, gray)
        end
        local pages = math.ceil(#entries / items_per_page)
        if pages > 1 then
            text(string.format("%d / %d", self.page, pages), 20, 405, 710, 215, regular, dark, "center")
            if self.page > 1 then button("Previous", 245, 145) end
            if self.page < pages then button("Next", 415, 145) end
        end
        return
    end

    rect(40, 132, 520, 12, light)
    local filled = 520 * math.min(1, breakdown.used / breakdown.total)
    if filled > 0 then rect(40, 132, math.max(1, filled), 12, black) end
    for index, label in ipairs({"Used", "Free", "Total"}) do
        local x = 125 + (index - 1) * 175
        text(label, 20, x, 172, 160, regular, dark, "center")
        text(format_size(breakdown[label:lower()]), 27, x, 209, 160, bold, black, "center")
    end

    for index, row in ipairs(breakdown.categories) do
        local y = category_top + (index - 1) * category_height
        text(row.name .. (row.entries and "  ›" or ""), 24, 40, y + 30, 365, bold)
        text(format_size(row.size), 23, 560, y + 30, 155, regular, black, "right")
        rect(40, y + category_height - 3, 520, 1, gray)
    end
    if breakdown.changed then text("Storage changed during the scan.", 18, 40, 652, 520, regular, dark) end
end

function Status:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, white)
    x, y = x + self.left, y + self.top

    local function px(value) return math.floor(value * self.scale + 0.5) end
    local function rect(rx, ry, w, h, color)
        bb:paintRect(x + px(rx), y + px(ry), px(w), math.max(1, px(h)), color or black)
    end
    local function text(value, size, tx, ty, width, face, color, align)
        local widget = TextWidget:new{
            text = value,
            face = Font:getFace(face or regular, math.max(1, math.floor(size * self.font_scale + 0.5))),
            max_width = px(width), fgcolor = color or black, padding = 0,
        }
        local dimen = widget:getSize()
        local left = x + px(tx)
        if align == "right" then left = left - dimen.w end
        if align == "center" then left = left - math.floor(dimen.w / 2) end
        widget:paintTo(bb, left, y + px(ty) - math.floor(dimen.h / 2))
        widget:free()
    end
    if self.storage_open then
        paint_storage(self, text, rect)
        return
    end
    if not self.now then self:read_status() end
    local function meter(title, fraction, detail, free, row)
        text(title, 25, 40, row, 400, bold)
        if fraction then
            text(string.format("%.0f%%", fraction * 100), 25, 560, row, 115, bold, black, "right")
            rect(40, row + 25, 520, 7, light)
            if fraction > 0 then rect(40, row + 25, math.max(1, 520 * math.min(fraction, 1)), 7) end
        else
            text("—", 25, 560, row, 115, bold, black, "right")
            rect(40, row + 25, 520, 7, light)
        end
        text(detail or "Unavailable", 20, 40, row + 52, 315, regular, dark)
        if free then text(free, 20, 560, row + 52, 195, regular, dark, "right") end
    end
    local function detail(label, value, row)
        text(label, 21, 40, row, 175, bold)
        text(value, 21, 560, row, 335, regular, black, "right")
    end

    text("System Status", 37, 40, 55, 520, bold)
    rect(40, 92, 520, 3)
    local date = os.date("*t", self.now)
    text(os.date("%I:%M %p", self.now):gsub("^0", ""), 82, 300, 157, 520,
        "NotoSerif-Bold.ttf", black, "center")
    text(os.date("%A, %B ", self.now) .. date.day, 24, 300, 221, 520, regular, dark, "center")
    rect(40, 256, 520, 1, gray)

    meter("Battery", self.level and self.level / 100, self.power, nil, 289)
    meter("RAM", self.ram, self.ram_usage, self.ram_free, 389)
    meter("Internal storage  ›", self.storage, self.disk_usage, self.disk_free, 489)

    rect(40, 570, 520, 1, gray)
    detail("Wi-Fi", self.wifi, 600)
    detail("Uptime", self.uptime, 644)
    detail("Battery drain", self.drain, 688)
    rect(40, 725, 520, 1, gray)
    text("Kindle Touch · D01200", 18, 40, 749, 255, regular, dark)
    text("Base firmware 5.3.7.3", 18, 560, 749, 255, regular, dark, "right")
end

return Status
