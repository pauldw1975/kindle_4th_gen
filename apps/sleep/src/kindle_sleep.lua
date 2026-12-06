local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local ffi = require("ffi")
require("ffi/posix_h")

local app = ... or "/probe"
local Power = dofile("/probe/sleep-power.lua")
local Sleep = {home_icon = app .. "/home-sleep.svg"}
local splash_image = app .. "/splash.png"
-- Wake starts on the solid TARDIS and holds on the empty street before returning.
local wake_opacities = {50, 75, 25, 0}
local sleep_opacities = {0, 50, 25, 75, 100}
local frame_interval = time.ms(1000)

local function scene_file(opacity)
    return string.format("%s/sleep-scene-%d.png", app, opacity)
end

local function valid_frame(path)
    local file = io.open(path, "rb")
    if not file then return false end
    local header = file:read(24)
    file:close()
    return header == "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\2\88\0\0\3\32"
end

local has_scene = true
for _, frame in ipairs(sleep_opacities) do
    if not valid_frame(scene_file(frame)) then has_scene = false; break end
end
if app ~= "/probe" then
    assert(has_scene and valid_frame(splash_image), "Sleep package contains an invalid 600 × 800 frame")
end

local function splash_view(has_scene)
    local view = ImageViewer:new{
        file = has_scene and scene_file(sleep_opacities[1]) or splash_image,
        fullscreen = true,
        modal = true,
        stop_events_propagation = true,
        with_title_bar = false,
        buttons_visible = false,
        image_padding = 0,
    }
    function view:onTap()
        return true
    end
    view.key_events = { Home = {{"Home"}} }
    view.onHome = view.onTap
    if not has_scene then
        function view:paintTo(bb, x, y)
            ImageViewer.paintTo(self, bb, x, y)
            if self.splash_opacity < 100 then
                bb:lightenRect(x, y, self.width, self.height, 1 - self.splash_opacity / 100)
            end
        end
    end
    return view
end

local function wait_until(deadline)
    local remaining = time.to_us(deadline - time.monotonic())
    while remaining > 0 do
        ffi.C.usleep(remaining)
        remaining = time.to_us(deadline - time.monotonic())
    end
end

local function paint_frame(view, opacity, first, has_scene)
    if has_scene and not first then
        view.file = scene_file(opacity)
        view:update()
    else
        view.splash_opacity = opacity
    end
    local mode = "full"
    if opacity < 100 then
        -- Keep intermediate grayscale frames from triggering a page-refresh flash.
        UIManager:avoidFlashOnNextRepaint()
        mode = "partial"
    end
    if first then
        UIManager:show(view, mode)
    else
        UIManager:setDirty(view, mode)
    end
    UIManager:forceRePaint()
    UIManager:waitForVSync()
end

local function animate(view, frames, waking)
    local start = time.monotonic()
    for frame, opacity in ipairs(frames) do
        wait_until(start + (waking and frame or frame - 1) * frame_interval)
        paint_frame(view, opacity, not waking and frame == 1, has_scene)
    end
    if waking then wait_until(start + (#frames + 1) * frame_interval) end
end

function Sleep.suspend(on_wake)
    if not Power.available() then
        UIManager:show(InfoMessage:new{ text = "Sleep is unavailable on this boot." })
        return true
    end

    UIManager:flushSettings()
    local view = splash_view(has_scene)
    if not pcall(animate, view, sleep_opacities, false) then
        if UIManager:isWidgetShown(view) then UIManager:close(view, "full") end
        UIManager:show(InfoMessage:new{ text = "The Sleep artwork could not be displayed." })
        return true
    end

    local ok, message = Power.suspend()
    if ok and not pcall(animate, view, wake_opacities, true) then
        message = "The wake animation could not be displayed."
    end
    Power.resume()
    UIManager:close(view, "full")
    if ok and on_wake then on_wake() end
    UIManager:setDirty("all", "full")
    if message then UIManager:show(InfoMessage:new{ text = message }) end
    return true
end

return Sleep
