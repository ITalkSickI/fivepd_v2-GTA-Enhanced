local pd = FivePD
local files = { 'fivepd-lua-data-a.json', 'fivepd-lua-data-b.json' }
local activeSlot
local foundFile = false
local data

local function integerAtLeast(value, minimum)
    return type(value) == 'number' and math.tointeger(value) ~= nil and value >= minimum
        and value < math.maxinteger
end

local function valid(value)
    if type(value) ~= 'table' or value.version ~= 1
        or not integerAtLeast(value.revision, 0) or not integerAtLeast(value.nextId, 1)
        or type(value.profiles) ~= 'table' or type(value.departments) ~= 'table' then return false end
    for _, profile in pairs(value.profiles) do
        if type(profile) ~= 'table' or not integerAtLeast(profile.id, 1)
            or type(profile.name) ~= 'string' or type(profile.callsign) ~= 'string'
            or type(profile.records) ~= 'table' then return false end
        for _, record in pairs(profile.records) do
            if type(record) ~= 'table' then return false end
        end
    end
    for _, department in pairs(value.departments) do
        if type(department) ~= 'table' or not integerAtLeast(department.id, 1)
            or type(department.name) ~= 'string' or type(department.shortname) ~= 'string'
            or not integerAtLeast(department.maxMembers, 1) or type(department.ranks) ~= 'table' then return false end
        for _, rank in pairs(department.ranks) do
            if type(rank) ~= 'table' or not integerAtLeast(rank.id, 1)
                or not integerAtLeast(rank.number, 0) or type(rank.name) ~= 'string' then return false end
        end
    end
    return true
end

for slot, path in ipairs(files) do
    local raw = LoadResourceFile(pd.resource, path)
    if raw then
        foundFile = true
        local ok, value = pcall(json.decode, raw)
        if not ok or not valid(value) then
            print(('[FivePD] Ungültige Datendatei übersprungen: %s'):format(path))
        elseif not data or data.revision < value.revision then
            data, activeSlot = value, slot
        end
    end
end

assert(data or not foundFile, '[FivePD] Keine lesbare Datendatei gefunden. Stelle eine Sicherung wieder her.')
data = data or { version = 1, revision = 0, nextId = 1, profiles = {}, departments = {} }

function pd.data()
    return data
end

function pd.newId()
    local id = data.nextId
    data.nextId = id + 1
    return id
end

-- Mutations run synchronously. Alternate files so a partial write leaves the last commit readable.
local function save(slot)
    local payload = json.encode(data)
    local result = SaveResourceFile(pd.resource, files[slot], payload, #payload)
    return result == true or result == 1
end

function pd.commit(mutate)
    local previous = json.encode(data)
    local ok, result = pcall(mutate)
    if ok then
        local slot = activeSlot == 1 and 2 or 1
        data.revision = data.revision + 1
        local saved, success = pcall(save, slot)
        if saved and success then
            activeSlot = slot
            return result
        end
        print('[FivePD] Datendatei konnte nicht geschrieben werden.')
    else
        print(('[FivePD] Datenänderung abgebrochen: %s'):format(result))
    end
    data = json.decode(previous)
    return nil, 'Die Änderung konnte nicht gespeichert werden.'
end

function pd.profile(license, gameName)
    local existing = data.profiles[license]
    if existing then return existing end
    return pd.commit(function()
        local profile = {
            id = pd.newId(), name = pd.text(gameName, 75), callsign = '',
            records = {}, radioVolume = 1, emergencyVolume = 1
        }
        data.profiles[license] = profile
        return profile
    end)
end
