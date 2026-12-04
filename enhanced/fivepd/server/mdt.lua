local pd = FivePD
local options = pd.config.mdt
local actions = {}
local target, permission, canManageMember
pd.mdt = actions

local function success(data)
    return { ok = true, data = data }
end
local function failure(message)
    return { ok = false, message = message }
end

local function getDepartment(id)
    return pd.data().departments[tostring(id)]
end

local function rankOf(department, id)
    return department and department.ranks[tostring(id)]
end

local function rankView(rank)
    if not rank then return {} end
    return {
        ID = rank.id, id = rank.id, Name = rank.name, name = rank.name, RankNumber = rank.number,
        CanKick = rank.kick, CanPromote = rank.promote, CanAccept = rank.accept,
        CanChangeCallsign = rank.callsign
    }
end

local function member(profile, online, admin)
    local rank = rankOf(getDepartment(profile.department), profile.rank)
    local key = 'officer:' .. profile.id
    return {
        id = profile.id, ID = profile.id, accountID = profile.id, license = key, License = key,
        username = profile.name, displayName = profile.name, name = profile.name,
        callsign = profile.callsign, rank = rank and rank.name or '', rankID = profile.rank or 0,
        online = online, status = online and 'online' or 'offline', isAdmin = admin, admin = admin
    }
end

local function departmentView(department)
    local roster, applications, ranks = {}, {}, {}
    for _, profile in pairs(pd.data().profiles) do
        if profile.department == department.id then
            roster[#roster + 1] = member(profile, pd.isOnline(profile.id), false)
        elseif profile.application == department.id then
            local applicant = member(profile, pd.isOnline(profile.id), false)
            applicant.status = 'pending'
            applications[#applications + 1] = applicant
            roster[#roster + 1] = applicant
        end
    end
    for _, rank in pairs(department.ranks) do ranks[#ranks + 1] = rankView(rank) end
    table.sort(ranks, function(a, b) return a.RankNumber < b.RankNumber end)
    return {
        ID = department.id, id = department.id, Name = department.name, name = department.name,
        Shortname = department.shortname, shortname = department.shortname,
        Ranks = ranks, ranks = ranks, members = roster, applications = applications,
        MaxMembers = department.maxMembers, maxMembers = department.maxMembers,
        requiresApplication = department.requiresApplication, RequiresApplication = department.requiresApplication,
        hiring = department.hiring ~= false, Hiring = department.hiring ~= false,
        CallsignFormat = department.callsignFormat or 'LLL-NNN',
        DepartmentArea = department.area or { x = 0, y = 0, z = 0, radius = 0 },
        Icon = department.icon or '', Background = department.background or '', Wallpaper = department.wallpaper or ''
    }
end

function actions.open(session, _, profile)
    local user = member(profile, true, pd.admin(session.source))
    user.rank, user.loggedIn = rankView(rankOf(getDepartment(profile.department), profile.rank)), true
    local department, departments, reports, citations = nil, {}, {}, {}
    for _, entry in pairs(pd.data().departments) do
        local view = departmentView(entry)
        if entry.id == profile.department then
            department = view
        else
            view.members, view.applications = {}, {}
        end
        departments[#departments + 1] = view
    end
    for _, record in ipairs(profile.records) do
        local list = record.citationID and citations or reports
        list[#list + 1] = record
    end
    return success({
        config = options, departments = departments, players = department and department.members or { member(profile, true, false) },
        login = {
            user = user, reports = reports, citations = citations, department = department,
            settings = { radioVolume = profile.radioVolume, emergencyVolume = profile.emergencyVolume },
            enableSignature = options.isSignatureEnabled == true
        },
        call = session.call and session.call.public,
        backups = pd.backups(session)
    })
end
actions.login = actions.open
function actions.getRank(_, _, profile)
    return success({ rank = rankView(rankOf(getDepartment(profile.department), profile.rank)) })
end

local function write(fn)
    local result, message = pd.commit(fn)
    return result and success(result) or failure(message)
end

function actions.changeDisplayName(_, body, profile)
    local name = pd.text(body.displayName, options.maxOfficerNameLength or 75)
    if name == '' then return failure('Gib einen Anzeigenamen ein.') end
    return write(function() profile.name = name; return {} end)
end
actions.register = actions.changeDisplayName

function actions.changeCallsign(session, body, profile)
    local callsign = pd.text(body.callsign, options.maxCallsignLength or 15):upper()
    if #callsign < (options.minCallsignLength or 1) or not callsign:match('^[A-Z0-9-]+$') then
        return failure('Das Rufzeichen enthält ungültige Zeichen.')
    end
    local other = profile
    if body.license then
        other = target(body.license)
        if not other then return failure('Dieses Profil wurde nicht gefunden.') end
    end
    if other ~= profile and (not profile.department or other.department ~= profile.department
        or not permission(session, profile, 'callsign') or not canManageMember(session, profile, other)) then
        return failure('Dieses Rufzeichen kann nur von einem berechtigten Mitglied geändert werden.')
    end
    return write(function() other.callsign = callsign; return {} end)
end

local function numberField(value, fallback, low, high)
    local number = tonumber(value)
    return number and number >= low and number <= high and number or fallback
end

local function departmentFields(body, previous, officer)
    previous = previous or {}
    local name = pd.text(body.name or body.fullname or previous.name, 75)
    local shortname = pd.text(body.shortname or previous.shortname, 10):upper()
    if name == '' or not shortname:match('^[A-Z0-9]+$') then return end
    local coordinates = type(body.area) == 'table' and body.area
        or type(body.departmentArea) == 'table' and body.departmentArea or {}
    local origin = previous.area or (officer and officer ~= 0 and DoesEntityExist(officer) and GetEntityCoords(officer))
        or { x = 0, y = 0, z = 0 }
    local format = pd.text(body.callsignFormat or previous.callsignFormat or 'LLL-NNN', 15):upper()
    if not format:match('^[NL*%-]+$') then return end
    local function image(field)
        local value = pd.text(body[field] or previous[field] or '', 500)
        return value:match('^https://[%w%.%-]+[:/%?]') and value or ''
    end
    local requiresApplication = previous.requiresApplication == true
    if body.requiresApplication ~= nil or body.requireApplication ~= nil then
        requiresApplication = body.requiresApplication == true or body.requireApplication == true
    end
    local hiring = previous.hiring ~= false
    if body.hiring ~= nil then hiring = body.hiring == true end
    return {
        name = name, shortname = shortname, maxMembers = pd.int(body.maxMembers or body.capacity, 1, 999) or previous.maxMembers or 100,
        requiresApplication = requiresApplication, hiring = hiring, callsignFormat = format,
        icon = image('icon'), background = image('background'), wallpaper = image('wallpaper'),
        area = {
            x = numberField(coordinates.x, origin.x, -10000, 10000),
            y = numberField(coordinates.y, origin.y, -10000, 10000),
            z = numberField(coordinates.z, origin.z, -200, 2000),
            radius = numberField(coordinates.radius, previous.area and previous.area.radius or 0, 0, 10000)
        }
    }
end

function actions.onCreateDepartment(session, body, _, officer)
    if not pd.admin(session.source) then return failure('Dafür ist fivepd.admin erforderlich.') end
    local entry = departmentFields(body, nil, officer)
    if not entry then return failure('Abteilungsname und Kürzel fehlen.') end
    return write(function()
        entry.id, entry.ranks = pd.newId(), {}
        pd.data().departments[tostring(entry.id)] = entry
        return {}
    end)
end

function actions.saveDepartmentData(session, body, profile)
    if not pd.admin(session.source) then return failure('Dafür ist fivepd.admin erforderlich.') end
    local department = getDepartment(body.departmentID or profile.department)
    local entry = department and departmentFields(body, department)
    if not department or not entry then return failure('Ungültige Abteilungsdaten.') end
    return write(function()
        for key, value in pairs(entry) do department[key] = value end
        return {}
    end)
end

function actions.onDeleteDepartment(session, body)
    if not pd.admin(session.source) then return failure('Dafür ist fivepd.admin erforderlich.') end
    local department = getDepartment(body.departmentID)
    if not department then return failure('Abteilung wurde nicht gefunden.') end
    return write(function()
        for _, profile in pairs(pd.data().profiles) do
            if profile.department == department.id then profile.department, profile.rank = nil, nil end
            if profile.application == department.id then profile.application = nil end
        end
        pd.data().departments[tostring(department.id)] = nil
        return {}
    end)
end

local function freeSeat(department)
    local count = 0
    for _, profile in pairs(pd.data().profiles) do
        if profile.department == department.id then count = count + 1 end
    end
    return count < department.maxMembers
end

local function firstRank(department)
    local lowest
    for _, rank in pairs(department.ranks) do
        if not lowest or rank.number < lowest.number then lowest = rank end
    end
    return lowest and lowest.id
end

function actions.onJoinDepartment(session, body, profile)
    local department = getDepartment(body.departmentID)
    if not department or profile.department or department.hiring == false or not freeSeat(department) then
        return failure('Der Abteilungsbeitritt ist nicht möglich.')
    end
    if department.requiresApplication and not pd.admin(session.source) then
        return failure('Diese Abteilung erfordert eine Bewerbung.')
    end
    return write(function()
        profile.department, profile.rank, profile.application = department.id, firstRank(department), nil
        return {}
    end)
end

function actions.onApplicationToDepartment(_, body, profile)
    local department = getDepartment(body.departmentID)
    if not department or profile.department or department.hiring == false or not department.requiresApplication then
        return failure('Ungültige Abteilungsbewerbung.')
    end
    return write(function() profile.application = department.id; return {} end)
end

function actions.leaveDepartment(_, _, profile)
    return write(function() profile.department, profile.rank, profile.application = nil, nil, nil; return {} end)
end

target = function(license)
    local id = type(license) == 'string' and tonumber(license:match('^officer:(%d+)$'))
    if not id then return end
    for _, profile in pairs(pd.data().profiles) do
        if profile.id == id then return profile end
    end
end

permission = function(session, profile, action)
    if pd.admin(session.source) then return true end
    local rank = rankOf(getDepartment(profile.department), profile.rank)
    return rank and rank[action]
end

canManageMember = function(session, profile, other)
    if pd.admin(session.source) then return true end
    if other.id == profile.id then return false end
    local department = getDepartment(profile.department)
    local ownRank, otherRank = rankOf(department, profile.rank), rankOf(department, other.rank)
    return ownRank and (not otherRank or ownRank.number > otherRank.number)
end

function pd.departmentArea(license)
    local profile = pd.data().profiles[license]
    local department = profile and getDepartment(profile.department)
    return department and department.area
end

function actions.acceptApplication(session, body, profile)
    local other, department = target(body.license), getDepartment(profile.department)
    if not permission(session, profile, 'accept') or not department or not other
        or other.application ~= department.id or other.department or not freeSeat(department) then
        return failure('Diese Bewerbung kann nicht angenommen werden.')
    end
    return write(function()
        other.application, other.department, other.rank = nil, department.id, firstRank(department)
        return {}
    end)
end

function actions.kickPlayerFromDepartment(session, body, profile)
    local other = target(body.license)
    if not other or not profile.department or other.department ~= profile.department
        or not permission(session, profile, 'kick') or not canManageMember(session, profile, other) then
        return failure('Dieses Mitglied kann nicht entfernt werden.')
    end
    return write(function() other.department, other.rank = nil, nil; return {} end)
end

function actions.setPlayerRank(session, body, profile)
    local department, other = getDepartment(profile.department), target(body.license)
    local rank = rankOf(department, body.rankID)
    if not department or not other or not rank or other.department ~= department.id
        or not permission(session, profile, 'promote') or not canManageMember(session, profile, other) then
        return failure('Der Rang kann nicht zugewiesen werden.')
    end
    local actor = rankOf(department, profile.rank)
    if not pd.admin(session.source) and (not actor or rank.number >= actor.number) then
        return failure('Der neue Rang muss unter deinem eigenen Rang liegen.')
    end
    return write(function() other.rank = rank.id; return {} end)
end

function actions.createNewRank(session, body, profile)
    local department = getDepartment(body.departmentID or profile.department)
    local name = pd.text(body.name or body.rankName, 75)
    if not pd.admin(session.source) or not department or name == '' then return failure('Ungültiger Rang oder fehlende Rechte.') end
    return write(function()
        local id = pd.newId()
        department.ranks[tostring(id)] = {
            id = id, name = name, number = pd.int(body.rankNumber, 0, 1000) or 0,
            kick = body.canKick == true, promote = body.canPromote == true,
            accept = body.canAccept == true, callsign = body.canChangeCallsign == true
        }
        return {}
    end)
end

function actions.deleteRank(session, body, profile)
    local department = getDepartment(body.departmentID or profile.department)
    local rank = rankOf(department, body.rankID)
    if not pd.admin(session.source) or not rank then return failure('Ungültiger Rang oder fehlende Rechte.') end
    return write(function()
        department.ranks[tostring(rank.id)] = nil
        for _, other in pairs(pd.data().profiles) do
            if other.department == department.id and other.rank == rank.id then other.rank = firstRank(department) end
        end
        return {}
    end)
end

local function cleanRecord(value, depth, field)
    if type(value) == 'string' then
        if field == 'signature' then
            return options.isSignatureEnabled and pd.text(value, 24576) or ''
        end
        return pd.text(value, 4096)
    end
    if type(value) == 'boolean' or type(value) == 'number' then return value end
    if type(value) ~= 'table' or depth == 0 then return end
    local cleaned = {}
    for key, entry in pairs(value) do
        local usable = type(key) == 'string' and #key <= 50 and key:match('^[%a][%w_]*$')
        if usable or type(key) == 'number' and key >= 1 and key <= 128 and key % 1 == 0 then
            cleaned[key] = cleanRecord(entry, depth - 1, key)
        end
    end
    return cleaned
end

local function addRecord(profile, body, kind)
    local record = cleanRecord(body, 5)
    local citation = kind == 'ped' or kind == 'vehicle'
    local count = 0
    for _, row in ipairs(profile.records) do
        if (row.citationID ~= nil) == citation then count = count + 1 end
    end
    if count >= (citation and (options.maxCitationCount or 100) or (options.maxReportCount or 100)) then
        return failure('Die maximale Aktenzahl ist erreicht.')
    end
    if citation then
        local fine = tonumber(record.fine or record.amount or 0)
        if not fine or fine ~= fine or fine < 0 or fine > (options.maxFine or 1000000) then return failure('Ungültiger Betrag.') end
        record.fine = fine
        if type(record.violations) == 'table' and #record.violations > (options.maxViolationCount or 32) then
            return failure('Zu viele Verstöße.')
        end
    else
        local field = kind == 'arrest' and 'factsOfArrest' or 'report'
        if type(record[field]) == 'string' and utf8.len(record[field]) > (options.maxReportLength or 1000) then
            return failure('Der Bericht ist zu lang.')
        end
        if type(record.charges) == 'table' and #record.charges > (options.maxChargeCount or 15) then
            return failure('Zu viele Anklagepunkte.')
        end
    end
    return write(function()
        local key = citation and 'citationID' or 'caseID'
        local id = ('L%010d'):format(pd.newId())
        record.citationID, record.caseID = nil, nil
        record[key], record.type, record.isCompleted = id, kind, not citation
        profile.records[#profile.records + 1] = record
        return { [key] = id }
    end)
end

function actions.uploadReport(_, body, profile) return addRecord(profile, body, 'default') end
function actions.uploadArrestReport(_, body, profile) return addRecord(profile, body, 'arrest') end
function actions.uploadCitation(_, body, profile)
    return addRecord(profile, body, body.ticketType == 'vehicle' and 'vehicle' or 'ped')
end

local function deleteRecord(profile, field, id)
    if type(id) ~= 'string' or not id:match('^L%d+$') then return failure('Ungültige Aktennummer.') end
    for index, record in ipairs(profile.records) do
        if record[field] == id then
            return write(function() table.remove(profile.records, index); return {} end)
        end
    end
    return failure('Akte wurde nicht gefunden.')
end
function actions.deleteReport(_, body, profile) return deleteRecord(profile, 'caseID', body.caseID) end
function actions.deleteCitation(_, body, profile) return deleteRecord(profile, 'citationID', body.citationID) end

function pd.catalogAllowed(profile, entry)
    if entry.isAvailableForEveryone then return true end
    if entry.useRanks then
        local rank = rankOf(getDepartment(profile.department), profile.rank)
        return rank and pd.contains(entry.availableForRanks, rank.name)
    end
    return profile.department and pd.contains(entry.availableForDepartments, profile.department)
end
