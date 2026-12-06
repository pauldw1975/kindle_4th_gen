local json = require("dkjson")

local Location = {
    default = { name = "Dunn", state = "NC", zip = "28334", lat = 35.26938, lon = -78.57037 },
    worker_pid = "/probe/wral-worker.pid",
}
local path = (os.getenv("KO_HOME") or "/probe/reader-data") .. "/wral-location.json"
local app = os.getenv("KINDLE_WEATHER_APP") or "/probe"

function Location.read(pathname)
    local file = io.open(pathname, "r")
    if not file then return end
    local data = file:read("*a")
    file:close()
    return data
end

function Location.write(pathname, data)
    local temporary = pathname .. ".next"
    local file, err = io.open(temporary, "w")
    if not file then return nil, err end
    local wrote, write_error = file:write(json.encode(data))
    local closed, close_error = file:close()
    if wrote and closed then
        local moved, move_error = os.rename(temporary, pathname)
        if moved then return true end
        err = move_error
    else
        err = write_error or close_error
    end
    os.remove(temporary)
    return nil, err
end

function Location.valid(place)
    return type(place) == "table" and type(place.name) == "string" and #place.name > 0
        and (place.state == nil or (type(place.state) == "string" and place.state:match("^[A-Z][A-Z]$")))
        and (place.zip == nil or (type(place.zip) == "string" and place.zip:match("^%d%d%d%d%d$")))
        and type(place.lat) == "number" and math.abs(place.lat) <= 90
        and type(place.lon) == "number" and math.abs(place.lon) <= 180
end

function Location.load()
    local raw = Location.read(path)
    local place = raw and json.decode(raw)
    return Location.valid(place) and place or Location.default, raw
end

function Location.save(place)
    if not Location.valid(place) then return nil, "Invalid location" end
    return Location.write(path, place)
end

function Location.same_point(first, second)
    return type(first) == "table" and first.lat == second.lat and first.lon == second.lon
end

function Location.label(place)
    return place.state and place.name .. ", " .. place.state or place.name
end

function Location.zip_lookup(zip)
    local api = dofile(app .. "/wral-api.lua")
    local document, status = api.request("/geo/v1/zips/" .. zip .. "/cities")
    if status == 404 then return {}, nil end
    if not document then return nil, "ZIP lookup is unavailable. Check Wi-Fi and try again." end
    local centroid = document.centroid or {}
    local city = document.cities and document.cities[1] or {}
    local place = {
        name = city.cityName or "ZIP " .. zip,
        state = city.stateCode,
        zip = zip,
        lat = tonumber(centroid.lat),
        lon = tonumber(centroid.lon),
    }
    if not Location.valid(place) then return {}, nil end
    return { place }
end

function Location.city_lookup(query)
    local Utf8Proc = require("ffi/utf8proc")
    local name, state = query:match("^(.-)%s*,%s*(%a%a)$")
    name = Utf8Proc.lowercase(name or query):gsub("[%.']", ""):gsub("%s+", " ")
    state = state and state:upper()
    local file = io.open(app .. "/wral-cities.tsv", "r") or io.open("/probe/wral-cities.tsv", "r")
    if not file then return nil, "The city list is unavailable." end

    local exact, partial, seen = {}, {}, {}
    for line in file:lines() do
        local key, code, city, lat, lon = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
        if key and (not state or code == state) then
            local matches = key == name and exact
                or (#partial < 12 and #name >= 3 and key:sub(1, #name) == name and partial)
            if matches then
                local id = code .. "\t" .. city .. "\t" .. lat .. "\t" .. lon
                if seen[id] ~= matches then
                    matches[#matches + 1] = { name = city, state = code, lat = tonumber(lat), lon = tonumber(lon) }
                    seen[id] = matches
                end
            end
        end
    end
    file:close()
    return #exact > 0 and exact or partial
end

return Location
