local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local Screen = require("device").screen
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local util = require("util")

local Wifi = dofile("/probe/wifi-control.lua")
local MenuInput = dofile("/probe/menu-input.lua")
local WiFiScreen = InputContainer:extend{
    covers_fullscreen = true,
    modal = true,
    stop_events_propagation = true,
}
local black, white, gray = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_GRAY_9
local regular, bold = "NotoSans-Regular.ttf", "NotoSans-Bold.ttf"
local list_top, row_height, rows_per_page = 165, 77, 6
local footer_top, footer_bottom = 722, 782
local operation

local function display_name(ssid)
    return util.fixUtf8(ssid, "�"):gsub("%c", " ")
end

local function strength(level)
    if not level or level >= 0 or level < -120 then return end
    if level >= -65 then return "Strong", 3 end
    if level >= -75 then return "Fair", 2 end
    return "Weak", 1
end

function WiFiScreen.isConnecting()
    return operation == "connecting" or Wifi.state() == "connecting"
end

function WiFiScreen:init()
    self.view = "connection"
    self:onScreenResize(Screen:getSize())
    self.tick = function()
        if UIManager:getTopmostVisibleWidget() == self and not operation then
            if self.view == "connection" then self:refresh_connection() end
        end
        UIManager:scheduleIn(8, self.tick)
    end
end

function WiFiScreen:onScreenResize(dimen)
    self.dimen = dimen
    self.scale = math.min(dimen.w / 600, dimen.h / 800)
    self.font_scale = self.scale * 100 / Screen:scaleBySize(100)
    self.left = math.floor((dimen.w - 600 * self.scale) / 2)
    self.top = math.floor((dimen.h - 800 * self.scale) / 2)
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = dimen } } }
    UIManager:setDirty(self, "full")
end

function WiFiScreen:refresh_connection()
    local current = Wifi.details()
    local previous = self.connection or {}
    self.connection = current
    for _, key in ipairs({"state", "ssid", "signal", "security", "band", "address", "router"}) do
        if current[key] ~= previous[key] then
            UIManager:setDirty(self, "ui")
            break
        end
    end
end

function WiFiScreen:onShow()
    self:refresh_connection()
    UIManager:scheduleIn(8, self.tick)
end

function WiFiScreen:onCloseWidget()
    self.closed = true
    self.dismiss_callback = nil
    UIManager:unschedule(self.tick)
end

function WiFiScreen:run_operation(kind, task, finish)
    if operation then return end
    operation = kind
    self.message = nil
    UIManager:setDirty(self, "full")
    Trapper:wrap(function()
        -- This screen consumes taps during a join and never calls the dismissal callback.
        -- The child can finish restoring the saved network even if Home closes the screen.
        local _, result, reason = Trapper:dismissableRunInSubprocess(task, self)
        self.dismiss_callback = nil
        operation = nil
        if self.closed then return end
        finish(result, reason)
        UIManager:setDirty(self, "full")
    end)
end

function WiFiScreen:scan()
    if operation then return end
    self.view, self.networks, self.page = "networks", {}, 1
    self:run_operation("scanning", Wifi.scan, function(networks, reason)
        self.networks = networks or {}
        self.message = reason
        self:refresh_connection()
    end)
end

function WiFiScreen:connect(network, password)
    self.view = "connection"
    self.joining_ssid = network.ssid
    self:run_operation("connecting", function() return Wifi.connect(network.ssid, password) end,
        function(joined, reason)
            self.message = not joined and (reason or "The Wi-Fi connection could not be completed.") or nil
            self:refresh_connection()
        end)
end

local function is_current(current, network)
    return current and current.state == "online" and current.ssid == network.ssid
        and (not current.security or (current.security == "Open") == network.open)
end

function WiFiScreen:select_network(network)
    if is_current(self.connection, network) then
        self.view, self.message = "connection", nil
        self:refresh_connection()
        UIManager:setDirty(self, "full")
    elseif network.open then
        self:connect(network)
    else
        local dialog
        local function submit()
            local password = dialog:getInputText()
            if not Wifi.valid_password(password) then
                UIManager:show(InfoMessage:new{ text = "Enter an 8–63 character WPA2 password or a 64-digit network key." })
                return
            end
            UIManager:close(dialog)
            self:connect(network, password)
        end
        dialog = InputDialog:new{
            title = "Wi-Fi password",
            description = display_name(network.ssid),
            modal = true,
            fullscreen = true,
            stop_events_propagation = true,
            text_type = "password",
            inputtext_class = MenuInput,
            input_face = Font:getFace("tfont", 30),
            buttons = {{
                {text = "Back", font_size = 26, callback = function() UIManager:close(dialog) end},
                {text = "Connect", font_size = 26, is_enter_default = true, callback = submit},
            }},
        }
        UIManager:show(dialog, "full")
        dialog:onShowKeyboard()
    end
end

function WiFiScreen:onTap(_, gesture)
    local x = (gesture.pos.x - self.left) / self.scale
    local y = (gesture.pos.y - self.top) / self.scale
    if operation or x < 40 or x >= 560 then return true end
    if self.view == "connection" then
        if y >= footer_top and y < footer_bottom then self:scan() end
        return true
    end
    if y >= footer_top and y < footer_bottom then
        if x < 215 then
            self.view, self.message = "connection", nil
            self:refresh_connection()
            UIManager:setDirty(self, "full")
        elseif x >= 305 then
            self:scan()
        end
    elseif y >= list_top and y < list_top + row_height * rows_per_page then
        local index = (self.page - 1) * rows_per_page + 1 + math.floor((y - list_top) / row_height)
        local network = self.networks[index]
        if network then self:select_network(network) end
    elseif y >= 650 and y < 700 then
        local pages = math.max(1, math.ceil(#self.networks / rows_per_page))
        if x < 190 then self.page = math.max(1, self.page - 1) end
        if x >= 410 then self.page = math.min(pages, self.page + 1) end
        UIManager:setDirty(self, "ui")
    end
    return true
end

function WiFiScreen:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, white)
    x, y = x + self.left, y + self.top
    local function px(number) return math.floor(number * self.scale + 0.5) end
    local function rect(rx, ry, width, height, color)
        bb:paintRect(x + px(rx), y + px(ry), px(width), math.max(1, px(height)), color or black)
    end
    local function face(size, font)
        return Font:getFace(font or regular, math.max(1, math.floor(size * self.font_scale + 0.5)))
    end
    local function text(value, size, tx, ty, width, font, align, color)
        local widget = TextWidget:new{
            text = value, face = face(size, font), max_width = px(width), padding = 0, fgcolor = color or black,
        }
        local dimen = widget:getSize()
        local left = x + px(tx)
        if align == "right" then left = left - dimen.w end
        if align == "center" then left = left - math.floor(dimen.w / 2) end
        widget:paintTo(bb, left, y + px(ty) - math.floor(dimen.h / 2))
        widget:free()
    end
    local function note(message, ny)
        local widget = TextBoxWidget:new{
            text = message, width = px(520), height = px(72), face = face(21), height_overflow_show_ellipsis = true,
        }
        widget:paintTo(bb, x + px(40), y + px(ny))
        widget:free()
    end
    local function button(label, bx, top, width, height, primary)
        if primary then
            rect(bx, top, width, height)
        else
            bb:paintBorder(x + px(bx), y + px(top), px(width), px(height), math.max(1, px(2)), black, px(4))
        end
        text(label, 24, bx + width / 2, top + height / 2, width - 15, bold, "center", primary and white or black)
    end

    text(self.view == "connection" and "Wi-Fi" or "Nearby networks", 42, 40, 63, 520, bold)
    rect(40, 105, 520, 3)
    local current = operation == "connecting" and {ssid = self.joining_ssid} or self.connection or {}
    if self.view == "connection" then
        local level = strength(current.signal)
        local signal = level and string.format("%s · %d dBm", level, current.signal)
        local ssid = current.ssid and display_name(current.ssid)
        text(operation == "connecting" and "Connecting…" or current.label or "Checking connection…", 25, 40, 153, 520, bold)
        if ssid then text(ssid, 37, 40, 207, 520, bold) end
        for index, field in ipairs({
            {"Signal", signal}, {"Security", current.security}, {"Band", current.band},
            {"IP address", current.address}, {"Router", current.router},
        }) do
            local row = 285 + (index - 1) * 67
            text(field[1], 24, 40, row, 220)
            text(field[2] or "—", 24, 560, row, 300, bold, "right")
            rect(40, row + 29, 520, 1, gray)
        end
        if self.message then note(self.message, 615) end
        if not operation then button("Scan for networks", 40, footer_top, 520, 60, true) end
        return
    end

    if operation == "scanning" then
        text("Scanning for networks…", 24, 40, 145, 520)
        return
    end
    text(string.format("2.4 GHz · %d networks found", #self.networks), 22, 40, 138, 520)
    local first = (self.page - 1) * rows_per_page + 1
    for index = first, math.min(first + rows_per_page - 1, #self.networks) do
        local network = self.networks[index]
        local row = list_top + (index - first) * row_height
        local security = network.open and "Open" or "WPA2-Personal"
        local _, bars = strength(network.strength)
        text(display_name(network.ssid), 25, 40, row + 22, 460, bold)
        text(security .. (is_current(current, network) and " · Connected" or ""), 19, 40, row + 52, 450)
        if bars then
            for bar = 1, 3 do
                local height = 7 + bar * 6
                rect(519 + (bar - 1) * 13, row + 47 - height, 8, height, bar <= bars and black or gray)
            end
        end
        rect(40, row + row_height - 2, 520, 1, gray)
    end
    if #self.networks == 0 then note(self.message or "No open or WPA2 networks were found.", 195) end
    local pages = math.ceil(#self.networks / rows_per_page)
    if pages > 1 then
        if self.page > 1 then button("Previous", 40, 650, 150, 50) end
        text(string.format("%d / %d", self.page, pages), 20, 300, 675, 140, regular, "center")
        if self.page < pages then button("Next", 410, 650, 150, 50) end
    end
    button("Back", 40, footer_top, 175, 60)
    button("Scan again", 305, footer_top, 255, 60)
end

return WiFiScreen
