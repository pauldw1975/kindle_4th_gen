local lfs = require("libs/libkoreader-lfs")

local Storage = {}
local library = "/mnt/us"
local app_names = {
    koreader = "KOReader", weather = "Weather", clock = "Clock",
    systemstatus = "System Status", wifi = "Wi-Fi", sleep = "Sleep",
}

function Storage.summary()
    local output = io.popen("/probe/bin/busybox df -kP /mnt/us 2>/dev/null")
    if not output then return end
    local total, used, free
    for line in output:lines() do
        total, used, free = line:match("^%S+%s+(%d+)%s+(%d+)%s+(%d+)%s+%d+%%%s+/mnt/us%s*$")
        if total then break end
    end
    output:close()
    if total and tonumber(total) > 0 then return tonumber(used), tonumber(total), tonumber(free) end
end

local function visit_directory(path, visit)
    local ok, next_name, directory = pcall(lfs.dir, path)
    if not ok or type(next_name) ~= "function" then return end
    for name in next_name, directory do
        if name ~= "." and name ~= ".." then visit(name, path .. "/" .. name) end
    end
end

local function by_size(a, b)
    if a.size == b.size then return a.name < b.name end
    return a.size > b.size
end

function Storage.breakdown(root, pause)
    root = root or library
    local used, total, free = Storage.summary()
    if not total then return end
    local device = lfs.attributes(root, "dev")
    if not device then return end

    local files_seen = 0
    local function size_of(path)
        files_seen = files_seen + 1
        if pause and files_seen % 48 == 0 then pause() end
        local info = lfs.symlinkattributes(path)
        if not info or info.dev ~= device or (info.mode ~= "file" and info.mode ~= "directory") then return 0 end
        -- Linux reports allocated blocks in units of 512 bytes.
        local size = info.blocks and info.blocks / 2 or math.ceil(info.size / 1024)
        if info.mode == "directory" then
            visit_directory(path, function(_, child) size = size + size_of(child) end)
        end
        return size
    end

    local books = {name = "Books & documents", size = size_of(root .. "/documents")}
    local apps = {name = "Apps", size = 0, entries = {}}
    local firmware = {name = "Firmware installer", size = 0}
    local backups = {name = "Backups & recovery", size = 0, entries = {}}
    local function add(category, label, path, filename)
        local size = size_of(path)
        category.size = category.size + size
        category.entries[#category.entries + 1] = {name = label, size = size, filename = filename}
    end

    visit_directory(root .. "/KindleCustom", function(name, path)
        local key = name:lower()
        if app_names[key] then
            add(apps, app_names[key], path)
        elseif key == "system.ext3" then
            firmware.size = size_of(path)
        elseif key == "recovery" then
            visit_directory(path, function(item, child)
                local label = item:lower() == "main.bin" and "Original recovery image" or "Recovery file"
                add(backups, label, child, name .. "/" .. item)
            end)
        elseif key:match("^system.*%.ext3$") and not key:find("-staging-", 1, true) then
            add(backups, "Archived firmware image", path, name)
        else
            local app = key:match("^(%a+)%-before%-")
            if app_names[app] then add(backups, app_names[app] .. " backup", path, name) end
        end
    end)

    local latest_used, latest_total, latest_free = Storage.summary()
    if latest_total then used, total, free = latest_used, latest_total, latest_free end
    local assigned = books.size + apps.size + firmware.size + backups.size
    local categories = {books, apps, firmware, backups, {name = "Other", size = math.max(0, used - assigned)}}
    table.sort(categories, by_size)
    table.sort(apps.entries, by_size)
    table.sort(backups.entries, function(a, b)
        if a.name == b.name and a.size == b.size then return a.filename < b.filename end
        return by_size(a, b)
    end)
    return {used = used, total = total, free = free, categories = categories, changed = assigned > used}
end

return Storage
