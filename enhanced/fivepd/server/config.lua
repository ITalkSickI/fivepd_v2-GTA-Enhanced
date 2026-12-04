local resource = GetCurrentResourceName()

FivePD = { resource = resource }
local pd = FivePD

local function read(path)
    local raw = LoadResourceFile(resource, path)
    assert(raw, ('[FivePD] %s fehlt.'):format(path))
    local decoded = json.decode(raw)
    assert(type(decoded) == 'table', ('[FivePD] %s ist ungültig.'):format(path))
    return decoded
end

function pd.text(value, limit)
    if type(value) ~= 'string' then return '' end
    value = value:match('^%s*(.-)%s*$')
    if not utf8.len(value) then return '' end
    local boundary = utf8.offset(value, limit + 1)
    return boundary and value:sub(1, boundary - 1) or value
end

function pd.int(value, minimum, maximum)
    local number = tonumber(value)
    if not number or number % 1 ~= 0 or number < minimum or number > maximum then return end
    return number
end

local function point(value)
    if type(value) ~= 'string' then return end
    local x, y, z = value:match('^%s*([%d%.%-]+)%s*,%s*([%d%.%-]+)%s*,%s*([%d%.%-]+)%s*$')
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if x and y and z then return { x = x, y = y, z = z } end
end

function pd.position(entry)
    return vector3(entry.x, entry.y, entry.z)
end

local general = read('config.json')
local coords = read('config/coordinates.json')
local config = {
    mdt = { chargeConfig = read('config/charges.json') },
    menu = read('config/menu.json'),
    vehicles = read('config/vehicles.json'),
    loadouts = read('config/loadouts.json'),
    callouts = read('config/callouts.json'),
    disabled = read('config/disabled_callouts.json'),
    scene = read('config/scene_management.json'),
    garage = read('config/garage.json'),
    questions = read('config/questions.json'),
    items = read('config/items.json'),
    stations = {}, jails = {},
    stationBlips = general.stationBlips ~= false,
    allowlist = general.allowlist == true,
    requireDepartment = GetConvarInt('fivepd_require_department', 1) == 1
}
pd.config = config
for _, key in ipairs({
    'maxReportLength', 'maxFine', 'maxFinePoint', 'maxCallLength', 'maxOfficerNameLength',
    'maxAINameLength', 'maxNumberOfInvolvedOfficers', 'maxNumberOfSuspects',
    'maxNumberOfVictims', 'maxViolationCount', 'isSignatureEnabled', 'maxSignatureSize',
    'maxStreetNameLength', 'maxCityNameLength', 'maxZIPLength', 'maxChargeCount',
    'maxReportCount', 'maxCitationCount', 'minCallsignLength', 'maxCallsignLength'
}) do
    config.mdt[key] = general[key]
end
for name, value in pairs(coords.stations) do
    local entry = point(value)
    if entry then
        entry.name = name
        config.stations[#config.stations + 1] = entry
    end
end
table.sort(config.stations, function(a, b) return a.name < b.name end)
for _, value in ipairs(coords.jailDropoffs) do
    local entry = point(value)
    if entry then config.jails[#config.jails + 1] = entry end
end

local function lines(path)
    local values = {}
    local raw = LoadResourceFile(resource, 'config/' .. path) or ''
    for line in raw:gmatch('[^\r\n]+') do
        local value = pd.text(line:gsub('^\239\187\191', ''), 75)
        if value ~= '' then values[#values + 1] = value end
    end
    return values
end

config.names = {
    male = lines('male-first-names.txt'),
    female = lines('female-first-names.txt'),
    last = lines('last-names.txt'),
    streets = lines('street-names.txt')
}

function pd.contains(list, value)
    for _, entry in ipairs(list or {}) do
        if entry == value then return true end
    end
    return false
end

function pd.admin(src)
    return IsPlayerAceAllowed(src, 'fivepd.admin')
end

function pd.option(src, menu, name)
    local option = (config.menu[menu] or {})[name]
    return option and option.isEnabled == true and (not option.isAdminOnly or pd.admin(src))
end
