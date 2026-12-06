local Device = require("device")

if Device.model == "KindleTouch" then
    local screen = Device.screen
    -- Use the full grayscale waveform for UI rectangles. Keep the existing
    -- partial waveform for normal page turns.
    screen.waveform_ui = screen.waveform_full
    screen.waveform_flashui = screen.waveform_full
end
