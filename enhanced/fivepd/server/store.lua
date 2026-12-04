local pd = FivePD
local files = { 'fivepd-lua-data-a.json', 'fivepd-lua-data-b.json' }
local activeSlot
local foundFile = false
local data

local function valid(value)
    return type(value) == 'table' and value.version == 1
        and type(value.revision) == 'number' and type(value.nextId) == 'number'
        and type(value.profiles) == 'table' and type(value.departments) == 'table'
end

for slot, path in ipairs(files) do
    local raw = LoadResourceFile(pd.resource, path)
    if raw then
        foundFile = true
        local ok, value = pcall(json.decode, raw)
        if ok and valid(value) and (not data or data.revision < value.revision) then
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
function pd.commit(mutate)
    local previous = json.encode(data)
    local ok, result = pcall(mutate)
    if ok then
        local slot = activeSlot == 1 and 2 or 1
        data.revision = data.revision + 1
        local encoded, payload = pcall(json.encode, data)
        if encoded and SaveResourceFile(pd.resource, files[slot], payload, #payload) then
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
