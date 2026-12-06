local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Font = require("ui/font")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local app = ... or "/probe"
local Zone = dofile("/probe/clock-zone.lua")
local Faces = dofile(app .. "/clock-faces.lua")
local MenuInput = dofile("/probe/menu-input.lua")
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local buttons = { { x = 40, text = "Layout", action = "choose_layout" },
    { x = 310, text = "Time zone", action = "choose_zone" } }

local Clock = InputContainer:extend{
    covers_fullscreen = true,
    modal = true,
    stop_events_propagation = true,
    home_icon = app .. "/home-clock.svg",
}

function Clock:init()
    local saved = G_reader_settings:readSetting("kindle_clock_layout")
    self.layout = type(Faces[saved]) == "function" and saved or "Digital"
    self.dimen = Screen:getSize()
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self:fit_screen()
    self.tick = function()
        local now = os.time()
        if UIManager:getTopmostVisibleWidget() == self then
            local zone = Zone.apply()
            local synced = Zone.last_sync()
            local minute = math.floor(now / 60)
            if minute ~= self.minute or zone ~= self.zone or synced ~= self.synced then
                self.minute, self.zone, self.synced = minute, zone, synced
                UIManager:setDirty(self, "ui")
            end
        end
        UIManager:scheduleIn(math.min(5, 60 - now % 60), self.tick)
    end
end

function Clock:fit_screen()
    self.scale = math.min(self.dimen.w / 600, self.dimen.h / 800)
    self.font_scale = self.scale * 100 / Screen:scaleBySize(100)
    self.left = math.floor((self.dimen.w - 600 * self.scale) / 2)
    self.top = math.floor((self.dimen.h - 800 * self.scale) / 2)
end

function Clock:onScreenResize(dimen)
    self.dimen = dimen
    self.ges_events.Tap[1].range = dimen
    self:fit_screen()
    UIManager:setDirty(self, "full")
end

function Clock:onShow()
    self.tick()
end

function Clock:onCloseWidget()
    UIManager:unschedule(self.tick)
end

function Clock:onTap(_, gesture)
    local x, y = (gesture.pos.x - self.left) / self.scale, (gesture.pos.y - self.top) / self.scale
    for _, button in ipairs(buttons) do
        if y >= 730 and y < 782 and x >= button.x and x < button.x + 250 then
            self[button.action](self)
            break
        end
    end
    return true
end

local function choose(title, options)
    local dialog
    local rows = {}
    for _, option in ipairs(options) do
        local label, action = option[1], option[2]
        rows[#rows + 1] = {{ text = label, callback = function()
            UIManager:close(dialog)
            action()
        end }}
    end
    rows[#rows + 1] = {{ text = "Cancel", callback = function() UIManager:close(dialog) end }}
    dialog = ButtonDialog:new{ title = title, buttons = rows, modal = true }
    UIManager:show(dialog)
end

function Clock:choose_layout()
    local options = {}
    for _, layout in ipairs(Faces.names) do
        options[#options + 1] = { layout, function()
            self.layout = layout
            G_reader_settings:saveSetting("kindle_clock_layout", layout)
            UIManager:flushSettings()
            UIManager:setDirty(self, "full")
        end }
    end
    choose("Clock layout", options)
end

function Clock:set_zone(zone)
    if not Zone.select(zone) then
        UIManager:show(InfoMessage:new{ text = "The time zone could not be saved." })
        return
    end
    Zone.apply()
    UIManager:setDirty(self, "ui")
    if not zone then Zone.request_detection() end
end

function Clock:search_zones()
    local dialog
    local function search()
        local matches = Zone.search(dialog:getInputText())
        if #matches == 0 then
            UIManager:show(InfoMessage:new{ text = "No match. Try a city such as London or Kolkata." })
            return
        end
        UIManager:close(dialog)
        local options = {}
        for _, zone in ipairs(matches) do
            options[#options + 1] = { zone:gsub("_", " "), function() self:set_zone(zone) end }
        end
        choose("Choose a time zone", options)
    end
    dialog = InputDialog:new{
        title = "Find a time zone by city or region",
        input_hint = "London or America/New York",
        inputtext_class = MenuInput,
        modal = true,
        fullscreen = true,
        stop_events_propagation = true,
        buttons = {{
            {text = "Cancel", callback = function() UIManager:close(dialog) end},
            {text = "Search", is_enter_default = true, callback = search},
        }},
    }
    UIManager:show(dialog, "full")
    dialog:onShowKeyboard()
end

function Clock:choose_zone()
    local zone, automatic = Zone.current()
    choose("Time zone · " .. (automatic and "Automatic" or "Manual") .. "\n" .. zone:gsub("_", " "), {
        { "Detect automatically", function() self:set_zone(nil) end },
        { "Eastern", function() self:set_zone("America/New_York") end },
        { "Central", function() self:set_zone("America/Chicago") end },
        { "Mountain", function() self:set_zone("America/Denver") end },
        { "Pacific", function() self:set_zone("America/Los_Angeles") end },
        { "Find another time zone", function() self:search_zones() end },
    })
end

function Clock:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, white)
    x, y = x + self.left, y + self.top
    local function px(value) return math.floor(value * self.scale + 0.5) end
    local function rect(rx, ry, w, h, color)
        bb:paintRect(x + px(rx), y + px(ry), px(w), math.max(1, px(h)), color or black)
    end
    local function circle(cx, cy, radius, stroke, color)
        bb:paintCircle(x + px(cx), y + px(cy), math.max(1, px(radius)), color or black,
            stroke and math.max(1, px(stroke)))
    end
    local function text(value, size, tx, ty, width, face, color, centered)
        local widget = TextWidget:new{
            text = value, face = Font:getFace(face or "NotoSans-Regular.ttf", math.max(1, math.floor(size * self.font_scale + 0.5))),
            max_width = px(width), fgcolor = color or black, padding = 0,
        }
        local dimen = widget:getSize()
        widget:paintTo(bb, x + px(tx) - (centered and math.floor(dimen.w / 2) or 0), y + px(ty) - math.floor(dimen.h / 2))
        widget:free()
    end
    local function polygon(ox, oy, coordinates, color)
        -- Every polygon is convex so its intersection with a scan line is one span.
        local points = {}
        local low, high = math.huge, -math.huge
        for i = 1, #coordinates, 2 do
            local py = (oy + coordinates[i + 1]) * self.scale
            points[#points + 1] = { x = (ox + coordinates[i]) * self.scale, y = py }
            low, high = math.min(low, py), math.max(high, py)
        end
        for row = math.floor(low), math.ceil(high) - 1 do
            local sy = row + 0.5
            local left, right = math.huge, -math.huge
            local previous = points[#points]
            for _, point in ipairs(points) do
                if (previous.y > sy) ~= (point.y > sy) then
                    local sx = previous.x + (sy - previous.y) * (point.x - previous.x) / (point.y - previous.y)
                    left, right = math.min(left, sx), math.max(right, sx)
                end
                previous = point
            end
            if right > left then
                local first = math.ceil(left - 0.5)
                bb:paintRect(x + first, y + row, math.ceil(right - 0.5) - first, 1, color or black)
            end
        end
    end

    local zone = Zone.apply()
    local now = os.time()
    local date = os.date("*t", now)
    local hour = date.hour % 12
    local hours = tostring(hour == 0 and 12 or hour)
    local minutes = string.format("%02d", date.min)
    local bold = "NotoSans-Bold.ttf"

    text("Clock", 44, 40, 63, 520, bold)
    rect(40, 103, 520, 3)
    Faces[self.layout]({ text = text, rect = rect, circle = circle, polygon = polygon }, {
        now = now,
        day = date.day,
        date_label = os.date("%A, %B ", now) .. date.day,
        display = hours .. ":" .. minutes,
        hours = hours,
        minutes = minutes,
        period = os.date("%p", now),
        hour_tick = hour * 5 + date.min / 12,
        minute = date.min,
    })

    local synced = Zone.last_sync()
    local sync_label = synced and os.date("Last sync %b %d, %I:%M %p", synced):gsub(", 0", ", ")
        or "Waiting for network time"
    rect(40, 653, 520, 1)
    text(os.date("%Z", now) .. " · " .. zone:gsub("_", " "), 23, 300, 675, 520, nil, black, true)
    text(sync_label, 17, 300, 705, 520, nil, black, true)
    for _, button in ipairs(buttons) do
        bb:paintBorder(x + px(button.x), y + px(730), px(250), px(52), math.max(1, px(2)), black, px(5))
        text(button.text, 23, button.x + 125, 754, 227, bold, black, true)
    end
end

return Clock
