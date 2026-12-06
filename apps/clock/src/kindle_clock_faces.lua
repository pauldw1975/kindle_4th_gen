local Blitbuffer = require("ffi/blitbuffer")
local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local bold, serif = "NotoSans-Bold.ttf", "NotoSerif-Bold.ttf"

local Faces = {
    names = { "Digital", "Split-flap", "Stacked", "Seven-segment", "Analog", "Railway", "Minimal", "Reverse", "Calendar" },
}

local function label(draw, value, size, x, y, width, face, color)
    draw.text(value, size, x, y, width, face or bold, color, true)
end

local function date_label(draw, time, y, size)
    label(draw, time.date_label, size or 31, 300, y, 520, serif)
end

function Faces.Digital(draw, time)
    label(draw, time.display, 158, 300, 335, 536)
    label(draw, time.period, 24, 300, 440, 150)
    draw.rect(272, 491, 56, 2)
    date_label(draw, time, 543, 34)
end

Faces["Split-flap"] = function(draw, time)
    local digits = time.hours .. time.minutes
    local x = (600 - (#time.hours * 120 + 288)) / 2
    for index = 1, #digits do
        local digit = digits:sub(index, index)
        draw.rect(x, 268, 112, 180)
        label(draw, digit, 130, x + 56, 353, 108, bold, white)
        draw.rect(x, 356, 112, 2, Blitbuffer.COLOR_DARK_GRAY)
        draw.rect(x, 350, 4, 14, white)
        draw.rect(x + 108, 350, 4, 14, white)
        if index == #time.hours then
            draw.circle(x + 140, 338, 6)
            draw.circle(x + 140, 373, 6)
            x = x + 168
        else
            x = x + 120
        end
    end
    label(draw, time.period, 24, 300, 489, 150)
    date_label(draw, time, 572)
end

function Faces.Stacked(draw, time)
    label(draw, time.hours, 184, 206, 229, 300)
    draw.rect(91, 346, 230, 2)
    label(draw, time.minutes, 184, 206, 437, 300)
    draw.rect(368, 214, 2, 230)
    label(draw, time.period, 36, 438, 327, 110)
    date_label(draw, time, 581)
end

local segments = {
    a = {12,0, 86,0, 95,9, 86,18, 12,18, 3,9},
    b = {98,13, 107,22, 107,78, 98,87, 89,78, 89,22},
    c = {98,93, 107,102, 107,158, 98,167, 89,158, 89,102},
    d = {12,162, 86,162, 95,171, 86,180, 12,180, 3,171},
    e = {9,93, 18,102, 18,158, 9,167, 0,158, 0,102},
    f = {9,13, 18,22, 18,78, 9,87, 0,78, 0,22},
    g = {21,81, 86,81, 95,90, 86,99, 21,99, 12,90},
}
local digit_segments = {
    [0] = "abcdef", "bc", "abdeg", "abcdg", "bcfg", "acdfg", "acdefg", "abc", "abcdefg", "abcdfg",
}
local diamond = {9,0, 18,9, 9,18, 0,9}

local function digit_width(digit)
    return digit == "1" and 18 or 107
end

Faces["Seven-segment"] = function(draw, time)
    local digits = time.hours .. time.minutes
    local width = (#digits - 2) * 22 + 68
    for digit in digits:gmatch(".") do width = width + digit_width(digit) end
    local x = (600 - width) / 2
    for index = 1, #digits do
        local digit = digits:sub(index, index)
        local pattern = digit_segments[tonumber(digit)]
        for segment in pattern:gmatch(".") do
            draw.polygon(x - (107 - digit_width(digit)), 260, segments[segment])
        end
        x = x + digit_width(digit)
        if index == #time.hours then
            draw.polygon(x + 25, 313, diamond)
            draw.polygon(x + 25, 367, diamond)
            x = x + 68
        else
            x = x + 22
        end
    end
    label(draw, time.period, 24, 300, 488, 150)
    date_label(draw, time, 572)
end

local function direction(tick)
    local angle = tick * math.pi / 30
    return math.sin(angle), -math.cos(angle)
end

local function radial(draw, tick, first, last, width, y)
    local dx, dy = direction(tick)
    local half = width / 2
    local ox, oy = half * dy, -half * dx
    draw.polygon(300, y, {
        first * dx + ox, first * dy + oy, last * dx + ox, last * dy + oy,
        last * dx - ox, last * dy - oy, first * dx - ox, first * dy - oy,
    })
    if width > 2 then
        draw.circle(300 + first * dx, y + first * dy, half)
        draw.circle(300 + last * dx, y + last * dy, half)
    end
end

local function hand(draw, color, tick, length, width, tail)
    local dx, dy = direction(tick)
    local ox, oy = width * dy / 2, -width * dx / 2
    draw.polygon(300, 352, {
        -tail * dx + ox, -tail * dy + oy,
        length * dx + ox / 3, length * dy + oy / 3,
        (length + 9) * dx, (length + 9) * dy,
        length * dx - ox / 3, length * dy - oy / 3,
        -tail * dx - ox, -tail * dy - oy,
    }, color)
end

local function cardinal_numbers(draw, y, radius, size, color)
    for hour = 3, 12, 3 do
        local dx, dy = direction(hour * 5)
        label(draw, tostring(hour), size, 300 + dx * radius, y + dy * radius, 80, bold, color)
    end
end

function Faces.Analog(draw, time)
    draw.circle(300, 355, 218, 3)
    for tick = 0, 59 do
        local major = tick % 5 == 0
        radial(draw, tick, major and 190 or 198, 203, major and 4 or 2, 355)
    end
    cardinal_numbers(draw, 355, 163, 31, black)
    radial(draw, time.hour_tick, -10, 104, 14, 355)
    radial(draw, time.minute, -14, 151, 8, 355)
    draw.circle(300, 355, 10)
    date_label(draw, time, 617)
end

function Faces.Railway(draw, time)
    draw.circle(300, 352, 221, 3)
    draw.circle(300, 352, 202, 1.5)
    for tick = 0, 59 do
        local major = tick % 5 == 0
        radial(draw, tick, major and 186 or 204, 214, major and 4 or 2, 352)
    end
    for hour = 1, 12 do
        local dx, dy = direction(hour * 5)
        label(draw, tostring(hour), 35, 300 + dx * 158, 350 + dy * 158, 72, serif)
    end
    hand(draw, black, time.hour_tick, 98, 15, 17)
    hand(draw, black, time.minute, 134, 12, 19)
    draw.circle(300, 352, 9)
    date_label(draw, time, 614)
end

function Faces.Minimal(draw, time)
    for hour = 0, 11 do
        local major = hour % 3 == 0
        radial(draw, hour * 5, major and 178 or 192, 214, major and 7 or 3, 352)
    end
    radial(draw, time.hour_tick, 0, 113, 15, 352)
    radial(draw, time.minute, -21, 165, 7, 352)
    draw.circle(300, 352, 10)
    draw.circle(300, 352, 4, nil, white)
    date_label(draw, time, 614)
end

function Faces.Reverse(draw, time)
    draw.circle(300, 352, 220)
    for tick = 0, 59 do
        local dx, dy = direction(tick)
        local radius = tick % 15 == 0 and 5.5 or tick % 5 == 0 and 3.5 or 1.5
        draw.circle(300 + 197 * dx, 352 + 197 * dy, radius, nil, white)
    end
    cardinal_numbers(draw, 352, 157, 46, white)
    hand(draw, white, time.hour_tick, 93, 19, 16)
    hand(draw, white, time.minute, 138, 13, 20)
    draw.circle(300, 352, 11, nil, white)
    draw.circle(300, 352, 4)
    date_label(draw, time, 614)
end

function Faces.Calendar(draw, time)
    draw.rect(40, 173, 520, 244)
    label(draw, time.display, 135, 300, 277, 494, bold, white)
    label(draw, time.period, 23, 300, 375, 150, bold, white)
    draw.rect(229, 469, 2, 139)
    label(draw, tostring(time.day), 108, 133, 533, 180, serif)
    draw.text(os.date("%A", time.now), 34, 257, 503, 303, bold)
    draw.text(os.date("%B %Y", time.now), 28, 257, 561, 303)
end

return Faces
