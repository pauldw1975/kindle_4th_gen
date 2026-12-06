local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local InputText = require("ui/widget/inputtext")
local VirtualKeyboard = require("ui/widget/virtualkeyboard")

local MenuInput = InputText:extend{
    bordersize = Device.screen:scaleBySize(3),
}

function MenuInput:initKeyboard()
    self.key_events = {}
    self.keyboard = VirtualKeyboard:new{
        inputbox = self,
        key_font_size = 32,
        key_font_face = "tfont",
        bold_key_labels = true,
        hide_alternate_labels = true,
        key_separator_color = Blitbuffer.COLOR_BLACK,
    }
end

return MenuInput
