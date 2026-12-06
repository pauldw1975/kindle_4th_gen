local ButtonDialog = require("ui/widget/buttondialog")
local Font = require("ui/font")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local util = require("util")

local Wifi = dofile("/probe/wifi-control.lua")
local MenuInput = dofile("/probe/menu-input.lua")
local WiFiMenu = {}
local connecting = false

local ConnectProgress = InfoMessage:extend{}

function ConnectProgress:onCloseWidget()
    -- Home can dismiss the progress view while the network change finishes.
    self.dismiss_callback = nil
    InfoMessage.onCloseWidget(self)
end

function WiFiMenu.isConnecting()
    return connecting
end

local function display_name(ssid)
    return util.fixUtf8(ssid, "�"):gsub("%c", " ")
end

function WiFiMenu.status()
    local connected, ssid = Wifi.connection()
    if connected then return ssid and ("Connected · " .. display_name(ssid)) or "Connected" end
    local states = { starting = "Starting", connecting = "Connecting", reconnecting = "Reconnecting" }
    return states[Wifi.state()] or "Disconnected"
end

local function open_dialog(title, make_buttons)
    local dialog
    local function close()
        UIManager:close(dialog)
        return true
    end
    dialog = ButtonDialog:new{
        title = title, modal = true, buttons = make_buttons(close),
    }
    dialog.key_events.CloseMenu = {{"Home"}}
    dialog.onCloseMenu = close
    UIManager:show(dialog, "ui")
end

local function connect(network, password)
    connecting = true
    Trapper:wrap(function()
        local pending = ConnectProgress:new{
            text = "Connecting to " .. display_name(network.ssid) .. "…",
            dismissable = false,
            stop_events_propagation = true,
        }
        UIManager:show(pending)
        local _, connected, reason = Trapper:dismissableRunInSubprocess(function()
            return Wifi.connect(network.ssid, password)
        end, pending)
        connecting = false
        if not UIManager:isWidgetShown(pending) then return end
        UIManager:close(pending)
        local message = connected and "Connected to " .. display_name(network.ssid) .. "."
            or reason or "The Wi-Fi connection could not be completed."
        UIManager:show(InfoMessage:new{ text = message })
    end)
end

local function ask_password(network)
    local dialog
    local function submit()
        local password = dialog:getInputText()
        if not Wifi.valid_password(password) then
            UIManager:show(InfoMessage:new{ text = "Enter an 8–63 character WPA2 password or a 64-digit network key." })
            return
        end
        UIManager:close(dialog)
        connect(network, password)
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
            {text = "Cancel", font_size = 26, callback = function() UIManager:close(dialog) end},
            {text = "Connect", font_size = 26, is_enter_default = true, callback = submit},
        }},
    }
    UIManager:show(dialog, "full")
    dialog:onShowKeyboard()
end

local function scan()
    Trapper:wrap(function()
        local completed, networks, reason = Trapper:dismissableRunInSubprocess(Wifi.scan, "Scanning for Wi-Fi…")
        if not completed then return end
        if not networks or #networks == 0 then
            UIManager:show(InfoMessage:new{ text = reason or "No open or WPA2 networks were found on 2.4 GHz." })
            return
        end
        open_dialog("Choose a Wi-Fi network", function(close)
            local buttons = {}
            for _, network in ipairs(networks) do
                buttons[#buttons + 1] = {{
                    text = display_name(network.ssid) .. (network.open and " (Open)" or ""),
                    font_size = 24,
                    callback = function()
                        close()
                        if network.open then
                            connect(network)
                        else
                            ask_password(network)
                        end
                    end,
                }}
            end
            buttons[#buttons + 1] = {{text = "Cancel", callback = close}}
            return buttons
        end)
    end)
end

function WiFiMenu.show()
    local state = Wifi.state()
    local titles = {
        online = "Wi-Fi connected",
        starting = "Wi-Fi starting",
        connecting = "Wi-Fi connecting",
        reconnecting = "Wi-Fi reconnecting",
    }
    local title = titles[state] or "Wi-Fi disconnected"
    open_dialog(title, function(close)
        local buttons = {}
        if not connecting then
            buttons[#buttons + 1] = {{text = "Scan for networks", font_size = 26, callback = function()
                close()
                scan()
            end}}
        end
        buttons[#buttons + 1] = {{text = "Close", font_size = 26, callback = close}}
        return buttons
    end)
end

return WiFiMenu
