require("setupkoenv")

local ffi = require("ffi")
local app = os.getenv("KINDLE_WEATHER_APP") or "/probe"
local locations = dofile(app .. "/wral-location.lua")
local api = dofile(app .. "/wral-api.lua")
local forecast_hours = 48

ffi.cdef[[
    int setenv(const char *name, const char *value, int overwrite);
    void tzset(void);
]]

-- The Kindle root filesystem does not include an IANA timezone database.
-- These rules cover US locations. Unknown zones are displayed as UTC.
local eastern = "EST5EDT,M3.2.0,M11.1.0"
local central = "CST6CDT,M3.2.0,M11.1.0"
local timezone_rules = {
    ["America/New_York"] = eastern,
    ["America/Detroit"] = eastern,
    ["America/Indiana/Indianapolis"] = eastern,
    ["America/Indiana/Marengo"] = eastern,
    ["America/Indiana/Petersburg"] = eastern,
    ["America/Indiana/Vevay"] = eastern,
    ["America/Indiana/Vincennes"] = eastern,
    ["America/Indiana/Winamac"] = eastern,
    ["America/Kentucky/Louisville"] = eastern,
    ["America/Kentucky/Monticello"] = eastern,
    ["America/Chicago"] = central,
    ["America/Indiana/Knox"] = central,
    ["America/Indiana/Tell_City"] = central,
    ["America/Menominee"] = central,
    ["America/North_Dakota/Beulah"] = central,
    ["America/North_Dakota/Center"] = central,
    ["America/North_Dakota/New_Salem"] = central,
    ["America/Denver"] = "MST7MDT,M3.2.0,M11.1.0",
    ["America/Boise"] = "MST7MDT,M3.2.0,M11.1.0",
    ["America/Phoenix"] = "MST7",
    ["America/Los_Angeles"] = "PST8PDT,M3.2.0,M11.1.0",
    ["America/Anchorage"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Juneau"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Metlakatla"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Nome"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Sitka"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Yakutat"] = "AKST9AKDT,M3.2.0,M11.1.0",
    ["America/Adak"] = "HST10HDT,M3.2.0,M11.1.0",
    ["Pacific/Honolulu"] = "HST10",
    ["America/Puerto_Rico"] = "AST4",
}

local function weather_data(path, location)
    local query = string.format("?lat=%.6f&lon=%.6f", location.lat, location.lon)
    local document, status = api.request("/wxdata/v2/" .. path .. "/point" .. query)
    assert(document and type(document.data) == "table", path .. " request failed: " .. tostring(status))
    return document.data
end

local function set_timezone(rule)
    assert(ffi.C.setenv("TZ", rule, 1) == 0, "Could not set forecast timezone")
    ffi.C.tzset()
end

local function next_hours(location, now)
    local forecast = weather_data("forecast/hourly", location)
    assert(type(forecast.periods) == "table", "WRAL hourly forecast is missing")
    local start = os.date("!%Y-%m-%dT%H:%M:%SZ", now)
    local stop = os.date("!%Y-%m-%dT%H:%M:%SZ", now + forecast_hours * 3600)
    local hours = {}

    -- The feed timestamps are UTC. Convert to epochs before selecting the display zone.
    set_timezone("UTC0")
    for _, hour in ipairs(forecast.periods) do
        if type(hour) == "table" and type(hour.time) == "string" and type(hour.temperature) == "number"
            and hour.time > start and hour.time <= stop then
            local year, month, day, h, min, sec =
                hour.time:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
            if year then
                local epoch = os.time{
                    year = tonumber(year), month = tonumber(month), day = tonumber(day),
                    hour = tonumber(h), min = tonumber(min), sec = tonumber(sec),
                }
                local precip = hour.precipitation
                local condition = hour.condition
                local wind = hour.wind
                local wind_speed = type(wind) == "table" and wind.speed
                hours[#hours + 1] = {
                    time = epoch,
                    temperature = hour.temperature,
                    rain = type(precip) == "table" and precip.chance_pct or nil,
                    wind_mph = type(wind_speed) == "number" and wind_speed >= 0 and wind_speed < math.huge
                        and wind_speed or nil,
                    conditions = type(condition) == "table" and condition.label or nil,
                }
                if #hours == forecast_hours then break end
            end
        end
    end

    set_timezone(timezone_rules[forecast.timezone] or "UTC0")
    for _, hour in ipairs(hours) do
        hour.label = (os.date("%a %I:%M %p", hour.time):gsub(" 0", " "))
    end
    return hours
end

local function save_forecast()
    local location = locations.load()
    local observation = weather_data("conditions", location).observation
    local forecast = weather_data("forecast/daily", location).periods
    assert(type(observation) == "table" and type(observation.temperature) == "number"
        and type(observation.condition) == "table" and type(observation.condition.label) == "string"
        and type(observation.recorded_at) == "string", "WRAL observation fields are missing")
    assert(type(forecast) == "table" and #forecast > 0, "WRAL daily forecast is missing")

    local now = os.time()
    local result = {
        location = location,
        temperature = observation.temperature,
        conditions = observation.condition.label,
        condition_code = type(observation.condition.code) == "string" and observation.condition.code or nil,
        observed = observation.recorded_at,
        fetched = os.date("%b %d, %I:%M:%S %p ET", now),
        days = {},
    }
    for _, day in ipairs(forecast) do
        if type(day) == "table" and type(day.date) == "string" and day.date:match("^%d%d%d%d%-%d%d%-%d%d$")
            and type(day.high) == "number" and type(day.low) == "number" then
            local precip = type(day.day) == "table" and day.day.precipitation
            result.days[#result.days + 1] = {
                date = day.date, high = day.high, low = day.low,
                rain = type(precip) == "table" and precip.chance_pct or nil,
            }
            if #result.days == 7 then break end
        end
    end
    assert(#result.days > 0, "No usable WRAL forecast days")

    local hourly_ok, hours = pcall(next_hours, location, now)
    if not hourly_ok then io.stderr:write(tostring(hours), "\n") end
    result.hours = hourly_ok and hours or {}
    assert(locations.write("/probe/wral.json", result))
    print(string.format("Direct WRAL HTTPS checks passed. Observation %s. %d forecast days and %d hours saved.",
        result.observed, #result.days, #result.hours))
end

local ok, err = pcall(save_forecast)
if not ok then io.stderr:write(tostring(err), "\n"); os.exit(1) end
