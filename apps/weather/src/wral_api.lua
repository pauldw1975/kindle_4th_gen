local json = require("dkjson")
local app = os.getenv("KINDLE_WEATHER_APP") or "/probe"
local https = ... or (loadfile(app .. "/kindle-https.lua") or assert(loadfile("/probe/kindle-https.lua")))()
local ca_file = app .. "/wral-cacert.pem"
local ca = io.open(ca_file, "r")
if ca then ca:close() else ca_file = "/probe/wral-cacert.pem" end

local function request(path)
    local response, status = https.get("api.wral.com", path, "Kindle-WRAL-Weather/1.0", ca_file)
    if not response then return nil, status end
    local document = json.decode(response)
    if type(document) ~= "table" then return nil, "invalid JSON" end
    return document
end

return { request = request }
