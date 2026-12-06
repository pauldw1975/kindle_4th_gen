local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local VirtualKeyboard = require("ui/widget/virtualkeyboard")
local logger = require("logger")
local layout = dofile("/probe/display-capture-layout.lua")

local captured = {}
local on_show = VirtualKeyboard.onShow

local function capture(name)
    local filename = "/probe/display-capture.png"
    Screen.bb:writePNG(filename)
    local source = assert(io.open(filename, "rb"))
    local data = source:read("*a")
    source:close()
    os.remove(filename)
    assert(data and #data <= layout.capacity and data:sub(1, 8) == "\137PNG\r\n\26\n",
        "The framebuffer capture does not fit its USB slot")

    local volume = assert(io.open("/probe/signal.fat", "r+b"))
    assert(volume:seek("set", layout[name]))
    assert(volume:write(data, string.rep("\0", layout.capacity - #data)))
    assert(volume:close())
end

local function redraw()
    UIManager:setDirty("all", "full")
    UIManager:forceRePaint()
    UIManager:waitForVSync()
end

function VirtualKeyboard:onShow()
    local shown = on_show(self)
    local input = self.inputbox
    local title = input and input.parent and input.parent.title
    local prefix = title == "ZIP code or city" and "WX"
        or (title == "Enter a word or phrase to look up" and "KO")
    if not prefix or captured[prefix] then return shown end

    UIManager:scheduleIn(0.8, function()
        if not self:isVisible() or input.text ~= "" then return end
        local native = Blitbuffer:getUseCBB()
        local ok, reason = pcall(function()
            redraw()
            Blitbuffer:enableCBB(false)
            capture(prefix .. "NATIVE")
            redraw()
            capture(prefix .. "LUA")
        end)
        Blitbuffer:enableCBB(native)
        if ok then
            captured[prefix] = true
        else
            logger.warn("Display capture failed:", reason)
        end
    end)
    return shown
end
