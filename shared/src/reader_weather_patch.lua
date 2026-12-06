local Device = require("device")
local FileManager = require("apps/filemanager/filemanager")
local ImageViewer = require("ui/widget/imageviewer")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local function load_app(app, filename)
    local chunk = loadfile(app .. "/" .. filename)
    return chunk and chunk(app)
end

local function select_app(filename, variable, title, report_path, entry_point)
    local update = os.getenv(variable)
    local selected, message
    if update then
        local ok, app = pcall(load_app, update, filename)
        if ok and type(app) == "table" and type(app[entry_point or "new"]) == "function" then
            selected, message = app, title .. ": verified update selected from the USB library."
        else
            print(title .. " update could not load: " .. tostring(app))
        end
    end
    if not selected then
        selected = load_app("/probe", filename)
        if selected then message = title .. ": using the bundled app." end
    end
    local report = message and io.open(report_path, "w")
    if report then
        report:write(message, "\n")
        report:close()
    end
    return selected
end

local startup_home
if os.getenv("KINDLE_WEATHER_SOURCE") == "wral" then
    local Weather = dofile((os.getenv("KINDLE_WEATHER_APP") or "/probe") .. "/wral-weather-ui.lua")
    local HomeMenu = dofile("/probe/home-menu.lua")
    local WiFi = select_app("wifi-app.lua", "KINDLE_WIFI_APP", "Wi-Fi", "/probe/wifi-app-status")
        or dofile("/probe/wifi-menu.lua")
    local Sleep = select_app("sleep-ui.lua", "KINDLE_SLEEP_APP", "Sleep", "/probe/sleep-app-status", "suspend")
    local load_zone = loadfile("/probe/clock-zone.lua")
    if load_zone then
        local Zone = load_zone()
        local function track_system_zone()
            Zone.apply()
            UIManager:scheduleIn(15, track_system_zone)
        end
        track_system_zone()
    end
    local Clock = select_app("clock-ui.lua", "KINDLE_CLOCK_APP", "Clock", "/probe/clock-app-status")
    local SystemStatus = select_app("system-status.lua", "KINDLE_SYSTEM_STATUS_APP", "System Status",
        "/probe/system-status-app-status")
    local show_home = HomeMenu.bind(Weather, WiFi, Sleep, Clock, SystemStatus)
    ReaderUI.onHome = show_home
    FileManager.onHome = show_home
    startup_home = show_home

    -- The physical key must work while a dialog or keyboard has focus.
    local handle_input = UIManager.handleInputEvent
    function UIManager:handleInputEvent(event)
        if type(event) == "table" and event.handler == "onKeyPress"
                and not Device.screen_saver_mode and (FileManager.instance or ReaderUI.instance)
                and event.args[1]:match({"Home"}) then
            return show_home()
        end
        return handle_input(self, event)
    end
else
    function ReaderUI:onHome()
        local weather = ImageViewer:new{
            file = "/probe/weather.png",
            fullscreen = true,
            with_title_bar = false,
            buttons_visible = false,
            image_padding = 0,
        }
        weather.key_events = {Home = {{"Home"}}}
        function weather:onHome()
            UIManager:close(self, "full")
            return true
        end
        UIManager:show(weather, "full")
        return true
    end
end

local original_show_files = FileManager.showFiles
function FileManager:showFiles(...)
    local view = original_show_files(self, ...)
    local ready = assert(io.open("/probe/reader-ready", "w"))
    if os.getenv("KINDLE_BOOK_DIR") then
        ready:write("KOReader opened the internal book library.\n")
    else
        ready:write("KOReader opened the sample book library.\n")
    end
    ready:close()
    if startup_home then
        UIManager:nextTick(startup_home)
        startup_home = nil
    end
    return view
end
