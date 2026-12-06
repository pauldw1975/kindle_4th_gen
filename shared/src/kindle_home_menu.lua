local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local TrapWidget = require("ui/widget/trapwidget")
local UIManager = require("ui/uimanager")

local HomeMenu = {}
local HomeGrid = InputContainer:extend{
    covers_fullscreen = true,
    modal = true,
    stop_events_propagation = true,
}

local function text_widget(text, size, width, bold)
    return TextWidget:new{
        text = text,
        face = Font:getFace("tfont", size),
        max_width = width,
        bold = bold,
        fgcolor = Blitbuffer.COLOR_BLACK,
    }
end

function HomeGrid:init()
    self.dimen = Screen:getSize()
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self:build_page(1)
end

function HomeGrid:add_button(rect, title, callback, icon, file)
    local label = text_widget(title, (icon or file) and 30 or 25, rect.w - 12, true)
    local image
    if icon or file then
        image = IconWidget:new{
            icon = icon, file = file, width = self.icon_size, height = self.icon_size,
        }
    end
    self.buttons[#self.buttons + 1] = { rect = rect, label = label, image = image, callback = callback }
    self[#self + 1] = label
    if image then self[#self + 1] = image end
end

function HomeGrid:build_page(page)
    self:clear()
    self.page = page
    self.buttons = {}

    local w, h = self.dimen.w, self.dimen.h
    local rows = #self.apps > 4 and 3 or 2
    local per_page = rows * 2
    local pages = math.ceil(#self.apps / per_page)
    local margin, gap = Screen:scaleBySize(32), Screen:scaleBySize(20)
    local width = w - 2 * margin
    local footer = rows == 3 and Screen:scaleBySize(70) or 0
    self.margin, self.width = margin, width
    self.icon_size = Screen:scaleBySize(rows == 2 and 60 or 46)
    self.title = text_widget("Home", 45, width, true)
    self[#self + 1] = self.title
    self.rule_y = margin + self.title:getSize().h + math.floor(gap / 2)

    local top = self.rule_y + gap
    local tile_w = math.floor((width - gap) / 2)
    local tile_h = math.floor((h - top - margin - footer - (rows - 1) * gap) / rows)
    local first = (page - 1) * per_page + 1
    for index = first, math.min(#self.apps, first + per_page - 1) do
        local app = self.apps[index]
        local slot = index - first
        local rect = Geom:new{
            x = margin + slot % 2 * (tile_w + gap),
            y = top + math.floor(slot / 2) * (tile_h + gap),
            w = tile_w, h = tile_h,
        }
        self:add_button(rect, app.title, app.launch, app.icon, app.file)
    end

    self.page_label = nil
    if pages > 1 then
        local button_w = math.floor(width / 3)
        local button_h = footer - gap
        local y = h - margin - button_h
        local previous = Geom:new{ x = margin, y = y, w = button_w, h = button_h }
        local next_page = Geom:new{ x = w - margin - button_w, y = y, w = button_w, h = button_h }
        if page > 1 then
            self:add_button(previous, "Previous", function() self:show_page(page - 1) end)
        end
        if page < pages then
            self:add_button(next_page, "Next", function() self:show_page(page + 1) end)
        end
        self.page_label = text_widget(string.format("%d / %d", page, pages), 24, width - 2 * button_w)
        self.page_label_y = y + math.floor((button_h - self.page_label:getSize().h) / 2)
        self[#self + 1] = self.page_label
    end
end

function HomeGrid:show_page(page)
    if page ~= self.page then
        self:build_page(page)
        UIManager:setDirty(self, "full")
    end
    return true
end

function HomeGrid:onScreenResize(dimen)
    self.dimen = dimen
    self.ges_events.Tap[1].range = dimen
    self:build_page(self.page)
    UIManager:setDirty(self, "full")
end

function HomeGrid:onTap(_, gesture)
    for _, button in ipairs(self.buttons) do
        if button.rect:contains(gesture.pos) then
            button.callback()
            return true
        end
    end
    return true
end

function HomeGrid:paintTo(bb, x, y)
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, white)
    self.title:paintTo(bb, x + self.margin, y + self.margin)
    bb:paintRect(x + self.margin, y + self.rule_y, self.width, 3, black)

    for _, button in ipairs(self.buttons) do
        local rect = button.rect
        local bx, by = x + rect.x, y + rect.y
        local label = button.label
        local label_size = label:getSize()
        local image = button.image
        local image_space = image and (self.icon_size + Screen:scaleBySize(14)) or 0
        local content_y = by + math.floor((rect.h - label_size.h - image_space) / 2)
        bb:paintBorder(bx, by, rect.w, rect.h, 2, black, 5)
        if image then
            image:paintTo(bb, bx + math.floor((rect.w - self.icon_size) / 2), content_y)
        end
        label:paintTo(bb, bx + math.floor((rect.w - label_size.w) / 2), content_y + image_space)
    end
    if self.page_label then
        self.page_label:paintTo(bb, x + math.floor((self.dimen.w - self.page_label:getSize().w) / 2),
            y + self.page_label_y)
    end
end

function HomeGrid:onCloseWidget()
    self:clear()
end

local function dismiss_overlays(view)
    local overlays = {}
    for widget in UIManager:topdown_widgets_iter() do
        if widget == view then break end
        overlays[#overlays + 1] = widget
    end
    for _, widget in ipairs(overlays) do
        if UIManager:isWidgetShown(widget) then
            if getmetatable(widget) == TrapWidget then
                widget:onAnyKeyPressed()
            else
                UIManager:close(widget)
            end
        end
    end
end

function HomeMenu.bind(Weather, WiFi, Sleep, Clock, SystemStatus)
    local home, weather, clock, status, wifi
    local wifi_status = SystemStatus and (dofile("/probe/wifi-control.lua").status or WiFi.status)
    local opened_app = false
    local show_home
    local weather_icon = (os.getenv("KINDLE_WEATHER_APP") or "/probe") .. "/home-weather.svg"
    local icon_file = io.open(weather_icon, "r")
    if icon_file then icon_file:close() else weather_icon = "/probe/home-weather.svg" end

    local function close_home()
        UIManager:close(home, "full")
        home = nil
    end

    local function close_weather_and_clock()
        if weather and UIManager:isWidgetShown(weather) then UIManager:close(weather, "full") end
        if clock then UIManager:close(clock, "full") end
        weather, clock = nil, nil
    end

    local apps = {
        { title = "KOReader", icon = "book.opened", launch = function()
            close_home()
            close_weather_and_clock()
            opened_app = true
        end },
        { title = "Weather", file = weather_icon, launch = function()
            close_home()
            if clock then UIManager:close(clock, "full") end
            clock = nil
            if not weather or not UIManager:isWidgetShown(weather) then
                weather = Weather:new{ onHome = show_home, home_hint = "Press Home for Apps" }
                UIManager:show(weather, "full")
            end
            opened_app = true
        end },
    }
    local wifi_app = { title = "Wi-Fi", icon = "wifi", launch = function()
        if not WiFi.new then
            WiFi.show()
            return
        end
        close_home()
        close_weather_and_clock()
        wifi = WiFi:new{}
        UIManager:show(wifi, "full")
        opened_app = true
    end }
    if Clock then
        apps[#apps + 1] = { title = "Clock", file = Clock.home_icon or "/probe/home-clock.svg", launch = function()
            close_home()
            if weather and UIManager:isWidgetShown(weather) then UIManager:close(weather, "full") end
            weather = nil
            if not clock then
                clock = Clock:new{}
                UIManager:show(clock, "full")
            end
            opened_app = true
        end }
    elseif not SystemStatus then
        apps[#apps + 1] = wifi_app
    end
    if Sleep then
        apps[#apps + 1] = { title = "Sleep", file = Sleep.home_icon or "/probe/home-sleep.svg", launch = function()
            if WiFi.isConnecting and WiFi.isConnecting() then
                UIManager:show(InfoMessage:new{ text = "Wi-Fi is connecting. Try Sleep again in a moment." })
                return
            end
            UIManager:nextTick(function()
                Sleep.suspend(opened_app and close_home or nil)
            end)
        end }
    end
    if SystemStatus then
        apps[#apps + 1] = { title = "System Status", file = SystemStatus.home_icon or "/probe/home-system-status.svg", launch = function()
            close_home()
            close_weather_and_clock()
            status = SystemStatus:new{ wifi_status = wifi_status }
            UIManager:show(status, "full")
            opened_app = true
        end }
    end
    if Clock or SystemStatus then
        apps[#apps + 1] = wifi_app
    end

    show_home = function()
        if home and UIManager:isWidgetShown(home) then
            dismiss_overlays(home)
            return home:show_page(1)
        end
        if status then
            UIManager:close(status, "full")
            status = nil
        end
        if wifi then
            dismiss_overlays(wifi)
            UIManager:close(wifi, "full")
            wifi = nil
        end
        if weather and UIManager:isWidgetShown(weather) then dismiss_overlays(weather) end
        if clock then dismiss_overlays(clock) end
        home = HomeGrid:new{ apps = apps }
        UIManager:show(home, "full")
        return true
    end
    return show_home
end

return HomeMenu
