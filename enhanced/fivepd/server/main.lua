local pd = FivePD
assert(pd.data and pd.scenes and pd.mdt, '[FivePD] Initialisierung fehlgeschlagen.')
local config, scenes = pd.config, pd.scenes
local sessions, custody, people, vehicles, knownPeople, knownVehicles = {}, {}, {}, {}, {}, {}
local personSerial = 0
local trafficRevision = 0
local actions = {}

local function success(data) return { ok = true, data = data } end
local function failure(message) return { ok = false, message = message } end

function pd.send(src, event, data)
    local session = sessions[src]
    if session and GetPlayerIdentifierByType(src, 'license') ~= session.license then return end
    TriggerClientEvent('fivepd:lua:state', src, event, data)
end

local function access(src)
    return not config.allowlist or pd.admin(src) or IsPlayerAceAllowed(src, 'fivepd.access')
end

function pd.isOnline(id)
    for _, session in pairs(sessions) do
        if session.profileId == id then return true end
    end
    return false
end

function pd.backups(session)
    local list = {}
    if session.duty then
        for _, other in pairs(sessions) do
            if other ~= session and other.bucket == session.bucket and other.backup then list[#list + 1] = other.backup end
        end
    end
    return list
end

local function nearby(session, netId, kind, range)
    local id = pd.int(netId, 1, 65535)
    local officer = GetPlayerPed(session.source)
    if not id or officer == 0 or not DoesEntityExist(officer) then return end
    local entity = NetworkGetEntityFromNetworkId(id)
    if entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= kind
        or GetEntityRoutingBucket(entity) ~= session.bucket then return end
    if kind == 1 and IsPedAPlayer(entity) then return end
    if #(GetEntityCoords(officer) - GetEntityCoords(entity)) <= range then return entity end
end

local function ambient(entity)
    local population = GetEntityPopulationType(entity)
    return population >= 1 and population <= 5
end

local function assignedEntity(session, entity)
    return session.call and session.call.group[entity]
end

local function isPatrolCar(vehicle)
    local model = GetEntityModel(vehicle)
    for _, entry in ipairs(config.vehicles.police) do
        if joaat(entry.vehicle) == model then return true end
    end
    return false
end

local function task(entity, action, extra)
    if not DoesEntityExist(entity) then return false end
    local owner = NetworkGetEntityOwner(entity)
    if not owner or owner < 1 then return false end
    pd.send(owner, 'entityTask', { net = NetworkGetNetworkIdFromEntity(entity), action = action, extra = extra })
    return true
end

local pedControlRevision = 0

local function controlPed(session, mode, extra)
    if (NetworkGetEntityOwner(session.target) or 0) < 1 then return false end
    pedControlRevision = pedControlRevision + 1
    Entity(session.target).state:set('fivepd:pedControl', {
        mode = mode, extra = extra, cuffed = session.cuffed == true, revision = pedControlRevision,
        officer = NetworkGetNetworkIdFromEntity(GetPlayerPed(session.source))
    }, true)
    return true
end

local function setTrafficPhase(stop, phase, destination)
    trafficRevision = trafficRevision + 1
    stop.phase, stop.destination, stop.stationarySince = phase, destination, nil
    stop.revision = trafficRevision
    stop.deadline = GetGameTimer() + (phase == 'reposition' and 9000 or 10000)
    Entity(stop.vehicle).state:set('fivepd:trafficStop', {
        driver = stop.driverNet, phase = phase, destination = destination, revision = stop.revision
    }, true)
end

local function clearTraffic(session)
    local stop = session.traffic
    if not stop then return end
    session.traffic = nil
    if DoesEntityExist(stop.vehicle) then Entity(stop.vehicle).state:set('fivepd:trafficStop', nil, true) end
    return stop.vehicleNet
end

local function release(session)
    local trafficVehicle = clearTraffic(session)
    if not session.target then return end
    local entity = session.target
    custody[entity], session.target, session.cuffed = nil, nil, nil
    if DoesEntityExist(entity) then
        local state = Entity(entity).state
        state:set('fivepd:pedControl', nil, true)
        state:set('fivepd:cuffed', nil, true)
        task(entity, 'release', trafficVehicle)
    end
    pd.send(session.source, 'target', false)
end

local function sendZones(bucket)
    local zones = {}
    for _, session in pairs(sessions) do
        if session.zone and session.bucket == bucket then zones[#zones + 1] = session.zone end
    end
    for _, session in pairs(sessions) do
        if session.bucket == bucket then pd.send(session.source, 'zones', zones) end
    end
end

local function clearBackup(session)
    if not session.backup then return end
    for _, other in pairs(sessions) do
        if other.bucket == session.bucket then pd.send(other.source, 'removeBackup', session.backup.backupID) end
    end
    session.backup = nil
end

local function leaveDuty(session)
    session.duty, session.receive = false, false
    release(session)
    scenes.finish(session)
    scenes.cancelService(session)
    scenes.cancelAiBackup(session)
    scenes.clear(session.objects)
    session.spike = nil
    if session.zone then
        session.zone = nil
        sendZones(session.bucket)
    end
    clearBackup(session)
    pd.send(session.source, 'duty', false)
end

local function discardSession(session)
    leaveDuty(session)
    scenes.retireFleet(session.fleet)
    sessions[session.source] = nil
end

function pd.clearEntity(entity)
    local session = custody[entity]
    if session then release(session) end
    people[entity], vehicles[entity] = nil, nil
    for _, session in pairs(sessions) do
        if session.service and session.service.target == entity then session.service.target = nil end
        if session.traffic and session.traffic.vehicle == entity then clearTraffic(session) end
        if session.spike == entity then session.spike = nil end
    end
end

local function random(list, fallback)
    return #list > 0 and list[math.random(#list)] or fallback
end

local function person(entity, bucket, female)
    if people[entity] then return people[entity] end
    local names = config.names
    local first = random(female and names.female or names.male, female and 'Jane' or 'John')
    local last = random(names.last, 'Doe')
    local birth = ('%04d-%02d-%02d'):format(math.random(1950, tonumber(os.date('%Y')) - 19), math.random(12), math.random(28))
    local age = tonumber(os.date('%Y')) - tonumber(birth:sub(1, 4))
    if os.date('%m-%d') < birth:sub(6) then age = age - 1 end
    local expiry = os.date('%Y-%m-%d', os.time() + 86400 * 250)
    local info = {
        First_name = first, Last_name = last, Birth_date = birth, Age = age, Sex = female and 'Female' or 'Male',
        Address = ('%d %s'):format(math.random(1, 400), random(names.streets, 'Alta Street')),
        Warrant = math.random(12) == 1 and 'Outstanding warrant' or '-', Arrests = {}, Violations = {},
        DriverLicense = { Status = math.random(12) == 1 and 2 or 0, ExpirationDate = expiry },
        FishingLicense = { Status = 0, ExpirationDate = expiry },
        HuntingLicense = { Status = 0, ExpirationDate = expiry },
        WeaponLicense = { Status = 0, ExpirationDate = expiry },
        Breath = math.random(8) == 1 and ('0.%02d %%'):format(math.random(8, 24)) or '0.00 %',
        Drug = math.random(12) == 1 and 'Positiv' or 'Negativ'
    }
    people[entity] = info
    personSerial = personSerial + 1
    knownPeople[(personSerial - 1) % 2048 + 1] = { bucket = bucket, info = info, serial = personSerial }
    return info
end

local function plateKey(plate)
    return pd.text(plate, 16):upper()
end

local function vehicleInfo(entity, bucket, female)
    local key = plateKey(GetVehicleNumberPlateText(entity))
    if key == '' then return end
    if vehicles[entity] and vehicles[entity].LicensePlate == key then return vehicles[entity] end
    local driver = GetPedInVehicleSeat(entity, -1)
    local info = driver ~= 0 and not IsPedAPlayer(driver) and person(driver, bucket, female)
    local row = {
        LicensePlate = key, OwnerFirstName = info and info.First_name or '–', OwnerLastName = info and info.Last_name or '–',
        Flag = math.random(15) == 1 and 'Stolen vehicle' or '–',
        Insurance = math.random(12) == 1 and 1 or 0,
        Registration = math.random(12) == 1 and 1 or 0,
        VehicleName = 'Vehicle', Model = GetEntityModel(entity)
    }
    vehicles[entity] = row
    local lookup = knownVehicles[bucket]
    if not lookup then lookup = { values = {}, order = {}, index = 0 }; knownVehicles[bucket] = lookup end
    if not lookup.values[key] then
        local position = lookup.index % 512 + 1
        local previous = lookup.order[position]
        if previous then lookup.values[previous] = nil end
        lookup.order[position], lookup.index = key, lookup.index + 1
    end
    lookup.values[key] = row
    return row
end

function actions.searchPed(session, body)
    local first, last = pd.text(body.firstname, 75):lower(), pd.text(body.lastname, 75):lower()
    local result
    for _, row in pairs(knownPeople) do
        if row.bucket == session.bucket and row.info.First_name:lower() == first and row.info.Last_name:lower() == last
            and (not result or row.serial > result.serial) then result = row end
    end
    return success(result and result.info or { invalid = true })
end

function actions.searchVehicle(session, body)
    local lookup = knownVehicles[session.bucket]
    return success(lookup and lookup.values[plateKey(body.licensePlate)] or { invalid = true })
end

local function schedule(session)
    local minimum = pd.int(config.callouts.minCallTimeout, 5, 3600) or 30
    local maximum = pd.int(config.callouts.maxCallTimeout, minimum, 3600) or math.max(minimum, 180)
    session.nextCall = os.time() + math.random(minimum, maximum)
end

function actions.bootstrap(session, _, profile)
    local vehicles = {}
    for index, entry in ipairs(config.vehicles.police) do
        if pd.catalogAllowed(profile, entry) then vehicles[#vehicles + 1] = { id = index, name = entry.name } end
    end
    local loadouts = {}
    for name, entry in pairs(config.loadouts) do
        if pd.catalogAllowed(profile, entry) then loadouts[#loadouts + 1] = name end
    end
    table.sort(loadouts)
    local flags = {}
    for menu, entries in pairs(config.menu) do
        for name in pairs(entries) do flags[name] = pd.option(session.source, menu, name) == true end
    end
    local zones = {}
    for _, other in pairs(sessions) do
        if other.bucket == session.bucket and other.zone then zones[#zones + 1] = other.zone end
    end
    return success({
        duty = session.duty, receive = session.receive, stations = config.stations, jails = config.jails,
        stationBlips = config.stationBlips, vehicles = vehicles, loadouts = loadouts, flags = flags,
        scene = config.scene, questions = config.questions, call = session.call and session.call.public, zones = zones,
        officerName = profile.name, callsign = profile.callsign,
        canGoOnDuty = not config.requireDepartment or profile.department ~= nil
    })
end

function actions.duty(session, _, profile, ped)
    if session.duty then
        leaveDuty(session)
    else
        if not pd.option(session.source, 'DutyMenu', 'dutyToggle') then return failure('Der Dienstwechsel ist deaktiviert.') end
        if config.requireDepartment and not profile.department then return failure('Tritt zuerst im MDT einer Abteilung bei.') end
        if ped == 0 or not DoesEntityExist(ped) or GetEntityHealth(ped) <= 0 then return failure('Deine Spielfigur ist noch nicht bereit.') end
        session.duty, session.receive = true, true
        schedule(session)
        pd.send(session.source, 'duty', true)
    end
    return success({ duty = session.duty, receive = session.receive })
end

function actions.receive(session)
    session.receive = not session.receive
    if not session.receive and session.call and session.call.public.status == 'Pending' then scenes.finish(session) end
    if session.receive then schedule(session) end
    return success({ receive = session.receive })
end

function actions.requestCall(session, _, _, ped)
    if session.call then return failure('Es gibt bereits einen Einsatz.') end
    if (session.manualCall or 0) > os.time() then return failure('Warte kurz, bevor du den nächsten Einsatz anfragst.') end
    session.manualCall = os.time() + 10
    return scenes.offer(session, ped) and success() or failure('In deiner Nähe ist kein Einsatz verfügbar.')
end

function actions.acceptCall(session)
    if not session.call or session.call.expires <= os.time() or session.call.public.status ~= 'Pending' then
        return failure('Dieses Einsatzangebot ist abgelaufen.')
    end
    session.call.public.status = 'Active'
    pd.send(session.source, 'call', session.call.public)
    return success()
end

function actions.finishCall(session, body)
    local call = session.call
    if not call or (body.callId and body.callId ~= call.public.identifier) then return failure('Kein Einsatz vorhanden.') end
    local parking = call.public.parking
    if parking and call.public.status == 'Active' then
        local tow = session.service and session.service.id == 1 and session.service.target == call.parkingVehicle
        if body.abandon == true then
            if tow then scenes.cancelService(session) end
        elseif not parking.citationID then
            return failure('Stelle zuerst einen Strafzettel aus oder brich den Falschparker-Einsatz ab.')
        elseif tow then
            return failure('Warte auf den Abschleppdienst oder bestelle ihn über die Hilfsdienste ab.')
        end
    end
    if session.target and assignedEntity(session, session.target) then release(session) end
    scenes.finish(session)
    schedule(session)
    return success()
end

function actions.spawn(session, body, profile, ped)
    local index = pd.int(body.id, 1, #config.vehicles.police)
    local entry = index and config.vehicles.police[index]
    if not pd.option(session.source, 'DutyMenu', 'spawnVehicle') or not entry or not pd.catalogAllowed(profile, entry) then
        return failure('Dieses Fahrzeug ist für dich gesperrt.')
    end
    if next(session.fleet) then
        for vehicle in pairs(session.fleet) do
            if DoesEntityExist(vehicle) and scenes.hasPlayer(vehicle) then
                return failure('Dein Streifenwagen ist noch besetzt.')
            end
        end
        scenes.clear(session.fleet)
    end
    local position, heading = GetEntityCoords(ped), GetEntityHeading(ped)
    local rad = math.rad(heading)
    position = position + vector3(-math.sin(rad) * 5, math.cos(rad) * 5, 0)
    for _, vehicle in ipairs(GetAllVehicles()) do
        if GetEntityRoutingBucket(vehicle) == session.bucket and #(GetEntityCoords(vehicle) - position) < 3 then
            return failure('Der Stellplatz ist belegt.')
        end
    end
    local vehicle = scenes.vehicle(entry.vehicle, entry.type, position, heading, session.bucket, session.fleet, entry)
    if not vehicle then return failure('Das Fahrzeug konnte nicht gespawnt werden.') end
    return success({ net = NetworkGetNetworkIdFromEntity(vehicle) })
end

function actions.loadout(session, body, profile)
    local entry = config.loadouts[pd.text(body.name, 75)]
    if not pd.option(session.source, 'DutyMenu', 'getLoadout') or not entry or not pd.catalogAllowed(profile, entry) then
        return failure('Diese Ausrüstung ist für dich gesperrt.')
    end
    return success({ weapons = entry.weapons })
end

function actions.teleport(session, body)
    local index = pd.int(body.id, 1, #config.stations)
    if not index or not pd.option(session.source, 'DutyMenu', 'teleport') or session.call and session.call.staged then
        return failure('Stationswechsel derzeit nicht verfügbar.')
    end
    return success(config.stations[index])
end

function actions.refill(session)
    if not pd.option(session.source, 'DutyMenu', 'refillHealth') or session.call and session.call.staged then
        return failure('Auffüllen derzeit nicht verfügbar.')
    end
    return success()
end

local function pedestrianInRange(session, netId, officer)
    if GetVehiclePedIsIn(officer, false) ~= 0 then return end
    local target = nearby(session, netId, 1, 7)
    if target then return target end
    local candidate = nearby(session, netId, 1, 96)
    if not candidate then return end

    -- OneSync can still have the previous position when the client requests a stop.
    local deadline = GetGameTimer() + 1800
    repeat
        Wait(100)
        if sessions[session.source] ~= session or not session.duty or session.target
            or GetPlayerPed(session.source) ~= officer or GetPlayerRoutingBucket(session.source) ~= session.bucket
            or GetEntityHealth(officer) <= 0 or GetVehiclePedIsIn(officer, false) ~= 0
            or NetworkGetEntityFromNetworkId(tonumber(netId)) ~= candidate then return end
        target = nearby(session, netId, 1, 7)
    until target or GetGameTimer() >= deadline
    return target
end

function actions.stop(session, body, _, officer)
    if session.target then return failure('Du betreust bereits einen NPC.') end
    local traffic = body.traffic == true
    local target
    if traffic then
        target = nearby(session, body.net, 1, 32)
    else
        target = pedestrianInRange(session, body.net, officer)
    end
    if not target or custody[target] or GetEntityHealth(target) <= 0 or not (ambient(target) or assignedEntity(session, target)) then
        return failure('Kein freier NPC in Reichweite.')
    end
    local car = GetVehiclePedIsIn(target, false)
    if traffic then
        local patrolCar = GetVehiclePedIsIn(officer, false)
        if car == 0 or patrolCar == 0 or (body.vehicle and nearby(session, body.vehicle, 2, 35) ~= car)
            or GetEntityRoutingBucket(car) ~= session.bucket or GetPedInVehicleSeat(car, -1) ~= target
            or GetPedInVehicleSeat(patrolCar, -1) ~= officer or scenes.hasPlayer(car) then
            return failure('Kein geeignetes Fahrzeug für die Kontrolle.')
        end
        if not isPatrolCar(patrolCar) then return failure('Verwende einen konfigurierten Streifenwagen.') end
    elseif car ~= 0 then
        return failure('Halte das Fahrzeug zuerst an.')
    elseif (NetworkGetEntityOwner(target) or 0) < 1 then
        return failure('Der NPC ist derzeit nicht erreichbar.')
    end
    local vehicleNet = traffic and NetworkGetNetworkIdFromEntity(car) or nil
    if traffic then
        session.traffic = { vehicle = car, vehicleNet = vehicleNet, driverNet = NetworkGetNetworkIdFromEntity(target) }
        setTrafficPhase(session.traffic, 'brake')
    end
    custody[target], session.target = session, target
    controlPed(session, 'hold')
    session.female = body.female == true
    local info = person(target, session.bucket, session.female)
    if car ~= 0 then vehicleInfo(car, session.bucket, session.female) end
    return success({ net = body.net, vehicle = vehicleNet, name = info.First_name .. ' ' .. info.Last_name })
end

function actions.release(session)
    release(session)
    return success()
end

local function currentTarget(session, ped, range)
    local target = session.target
    if target and DoesEntityExist(target) and GetEntityRoutingBucket(target) == session.bucket
        and #(GetEntityCoords(target) - GetEntityCoords(ped)) <= range then return target end
end

local function confirmTrafficStop(session)
    local stop = session.traffic
    setTrafficPhase(stop, 'hold')
    pd.send(session.source, 'trafficStopped', stop.vehicleNet)
end

RegisterNetEvent('fivepd:lua:trafficStopped', function(driverNet, vehicleNet, revision)
    local owner = tonumber(source)
    if not owner or owner < 1 or not pd.int(driverNet, 1, 65535) then return end
    local driver = NetworkGetEntityFromNetworkId(driverNet)
    local session = custody[driver]
    local stop = session and session.traffic
    if not stop or stop.phase == 'hold' or stop.vehicleNet ~= vehicleNet or stop.revision ~= revision then return end
    local vehicle = stop.vehicle
    if not DoesEntityExist(vehicle) or GetEntityRoutingBucket(vehicle) ~= session.bucket
        or NetworkGetEntityOwner(vehicle) ~= owner or GetPedInVehicleSeat(vehicle, -1) ~= driver then return end
    confirmTrafficStop(session)
end)

local function updateTraffic(session)
    local stop = session.traffic
    if not stop then return end
    local vehicle = stop.vehicle
    if not DoesEntityExist(vehicle) or GetEntityRoutingBucket(vehicle) ~= session.bucket then
        clearTraffic(session)
        return
    end
    local driver = GetPedInVehicleSeat(vehicle, -1)
    if driver ~= 0 and driver ~= session.target then
        if stop.phase == 'hold' then
            clearTraffic(session)
        else
            release(session)
            pd.send(session.source, 'notice', 'Der Fahrer ist nicht mehr am Steuer. Starte die Kontrolle erneut.')
        end
        return
    end
    if stop.phase == 'hold' then return end
    local now = GetGameTimer()
    local reached = not stop.destination or #(GetEntityCoords(vehicle) - pd.position(stop.destination)) < 5
    if reached and GetEntitySpeed(vehicle) < 0.6 then
        stop.stationarySince = stop.stationarySince or now
        if now - stop.stationarySince >= 700 then
            confirmTrafficStop(session)
            return
        end
    else
        stop.stationarySince = nil
    end
    if now < stop.deadline then return end
    if stop.phase == 'reposition' then
        setTrafficPhase(stop, 'brake')
        pd.send(session.source, 'notice', 'Die gewünschte Halteposition war nicht erreichbar. Das Fahrzeug hält an seiner aktuellen Stelle.')
    else
        release(session)
        pd.send(session.source, 'notice', 'Das Fahrzeug konnte nicht angehalten werden. Starte die Kontrolle erneut.')
    end
end

function actions.interact(session, body, _, ped)
    local target = currentTarget(session, ped, 10)
    if not target or (body.net and body.net ~= NetworkGetNetworkIdFromEntity(target)) then
        return failure('Der NPC ist außer Reichweite.')
    end
    if GetEntityHealth(target) <= 0 then return failure('Der NPC reagiert nicht.') end
    if session.traffic and session.traffic.phase ~= 'hold' then return failure('Warte, bis das Fahrzeug steht.') end
    local info = person(target, session.bucket, session.female)
    if body.action == 'id' then
        task(target, 'emote', 'showId')
        return success(info)
    end
    if body.action == 'breath' or body.action == 'drug' then
        task(target, 'emote', 'nod')
        local message = body.action == 'breath' and ('Atemalkohol: ' .. info.Breath) or ('Drogentest: ' .. info.Drug)
        return success({ message = message })
    end
    if body.action == 'question' then
        local category = config.questions[pd.int(body.category, 1, #config.questions) or 0]
        local question = category and category.questions[pd.int(body.id, 1, #category.questions) or 0]
        if not question or #question.answers == 0 then return failure('Unbekannte Frage.') end
        task(target, 'emote', 'talk')
        return success({ message = random(question.answers, '–') })
    end
    if body.action == 'search' then
        if not info.Found then
            local weights, total = {}, 0
            for _, item in ipairs(config.items) do
                if item.itemLocation ~= 1 then
                    total = total + math.max(0, tonumber(item.multiplier) or 1)
                    weights[#weights + 1] = { total = total, item = item }
                end
            end
            local roll = math.random() * total
            info.Found = 'Keine Gegenstände gefunden.'
            for _, row in ipairs(weights) do
                if roll < row.total then
                    info.Found = row.item.name .. (row.item.isIllegal and ' (illegal)' or '')
                    break
                end
            end
        end
        return success({ message = info.Found })
    end
    if body.action == 'hold' then
        return controlPed(session, 'hold') and success() or failure('Der NPC ist derzeit nicht erreichbar.')
    end
    if body.action == 'cuff' then
        if GetVehiclePedIsIn(target, false) ~= 0 then return failure('Der NPC muss zuerst aussteigen.') end
        if GetVehiclePedIsIn(ped, false) ~= 0 or not currentTarget(session, ped, 2.8) then
            return failure('Geh zum NPC, um die Handschellen zu bedienen.')
        end
        if (NetworkGetEntityOwner(target) or 0) < 1 then return failure('Der NPC ist derzeit nicht erreichbar.') end
        local cuffed = body.cuffed
        if type(cuffed) ~= 'boolean' then cuffed = not session.cuffed end
        if cuffed == (session.cuffed == true) then
            return success({ cuffed = cuffed, unchanged = true, message = cuffed and 'NPC ist bereits gefesselt.' or 'Handschellen sind bereits gelöst.' })
        end
        local state = Entity(target).state
        session.cuffed = cuffed
        controlPed(session, 'hold')
        state:set('fivepd:cuffed', cuffed or nil, true)
        return success({ cuffed = cuffed, message = cuffed and 'NPC gefesselt.' or 'Handschellen gelöst.' })
    end
    if body.action == 'exit' then
        return controlPed(session, 'exit') and success() or failure('Der NPC ist derzeit nicht erreichbar.')
    end
    if body.action == 'follow' then
        if GetVehiclePedIsIn(target, false) ~= 0 then return failure('Der NPC muss zuerst aussteigen.') end
        return controlPed(session, 'follow') and success() or failure('Der NPC ist derzeit nicht erreichbar.')
    end
    if body.action == 'seat' then
        local vehicle = nearby(session, body.vehicle, 2, 8)
        if not session.cuffed or not vehicle or #(GetEntityCoords(target) - GetEntityCoords(vehicle)) > 8 then
            return failure('Wähle einen gefesselten NPC und ein Fahrzeug in der Nähe.')
        end
        local driver = GetPedInVehicleSeat(vehicle, -1)
        if driver ~= 0 and driver ~= ped and IsPedAPlayer(driver) then return failure('Das Fahrzeug ist durch einen anderen Spieler besetzt.') end
        return controlPed(session, 'seat', body.vehicle) and success() or failure('Der NPC ist derzeit nicht erreichbar.')
    end
    return failure('Unbekannte NPC-Aktion.')
end

function actions.reposition(session, body, _, ped)
    local target = currentTarget(session, ped, 28)
    local stop = session.traffic
    local vehicle = stop and stop.vehicle
    if not target or not vehicle or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= target
        or scenes.hasPlayer(vehicle) then return failure('Kein aktiver Verkehrsstopp in der Nähe.') end
    local x, y, z, heading = tonumber(body.x), tonumber(body.y), tonumber(body.z), tonumber(body.heading)
    if not x or not y or not z or not heading or not (math.abs(heading) <= 3600) then
        return failure('Ungültige Halteposition.')
    end
    local point = vector3(x, y, z)
    if not (#(point - GetEntityCoords(vehicle)) < 22 and #(point - GetEntityCoords(ped)) < 40) then
        return failure('Die Position liegt außerhalb der Kontrolle.')
    end
    setTrafficPhase(stop, 'reposition', { x = x, y = y, z = z, heading = heading % 360 })
    return success()
end

function actions.plate(session, body)
    local entity = nearby(session, body.net, 2, 40)
    local info = entity and vehicleInfo(entity, session.bucket, body.female == true)
    return info and success(info) or failure('Kein Fahrzeug mit lesbarem Kennzeichen in Reichweite.')
end

local function parkingTarget(session, body, officer)
    local call = session.call
    if not call or not call.public.parking or call.public.status ~= 'Active' or body.callId ~= call.public.identifier then
        return nil, 'Du hast keinen passenden Falschparker-Einsatz.'
    end
    local car = call.parkingVehicle
    if not car or nearby(session, body.net, 2, 6) ~= car or GetVehiclePedIsIn(officer, false) ~= 0 then
        return nil, 'Steige aus und gehe zu dem markierten Einsatzfahrzeug.'
    end
    if GetPedInVehicleSeat(car, -1) ~= 0 or scenes.hasPlayer(car) or GetEntitySpeed(car) > 0.6 then
        return nil, 'Das Einsatzfahrzeug muss unbesetzt sein und stillstehen.'
    end
    return call, car
end

function actions.inspectParking(session, body, _, officer)
    local call, car = parkingTarget(session, body, officer)
    if not call then return failure(car) end
    local info = vehicleInfo(car, session.bucket, false)
    if not info then return failure('Das Kennzeichen ist derzeit nicht lesbar.') end
    call.public.parking.plate = info.LicensePlate
    pd.send(session.source, 'call', call.public)
    return success({ message = ('Kennzeichen %s geprüft.'):format(info.LicensePlate) })
end

function actions.citeParking(session, body, profile, officer)
    local call, car = parkingTarget(session, body, officer)
    if not call then return failure(car) end
    local parking = call.public.parking
    if parking.citationID then return failure('Für dieses Fahrzeug wurde bereits ein Strafzettel ausgestellt.') end
    local info = vehicleInfo(car, session.bucket, false)
    if not info or info.LicensePlate ~= parking.plate then return failure('Prüfe zuerst das Kennzeichen des Falschparkers.') end
    local amount = math.min(75, tonumber(config.mdt.maxFine) or 75)
    local result = pd.mdt.uploadCitation(session, {
        ticketType = 'vehicle', licensePlate = info.LicensePlate, vehicle = 'Primo',
        name = 'Unbekannt', address = '', date = os.date('%Y-%m-%d'), time = os.date('%H:%M'),
        location = call.public.location, amount = amount, violations = { 'Falschparken' },
        isPoint = false, parkingCallId = call.public.identifier
    }, profile)
    if not result.ok then return result end
    parking.citationID = result.data.citationID
    pd.send(session.source, 'call', call.public)
    return success({ message = ('Strafzettel %s im MDT gespeichert.'):format(parking.citationID) })
end

function actions.jail(session, _, _, ped)
    local target = currentTarget(session, ped, 10)
    if not target or not session.cuffed then return failure('Du musst einen gefesselten NPC mitbringen.') end
    local position = GetEntityCoords(ped)
    for _, jail in ipairs(config.jails) do
        if #(pd.position(jail) - position) < 15 then
            release(session)
            session.cuffed = false
            DeleteEntity(target)
            return success()
        end
    end
    return failure('Du bist nicht an einer Übergabestelle.')
end

function actions.placeObject(session, body, _, ped)
    local id = pd.int(body.id, 1, #config.scene.objects)
    if not id or not pd.option(session.source, 'SceneMenu', 'objectPlacement') then return failure('Objektplatzierung ist deaktiviert.') end
    local count = 0
    for _ in pairs(session.objects) do count = count + 1 end
    if count >= 12 then return failure('Entferne zuerst platzierte Objekte.') end
    local p, heading = GetEntityCoords(ped), GetEntityHeading(ped)
    local rad = math.rad(heading)
    local entity = CreateObjectNoOffset(joaat(config.scene.objects[id].model), p.x - math.sin(rad) * 3,
        p.y + math.cos(rad) * 3, p.z - 1, true, true, false)
    if not scenes.track(entity, session.objects, session.bucket) then return failure('Objekt konnte nicht platziert werden.') end
    Entity(entity).state:set('fivepd:propSetup', heading, true)
    Entity(entity).state:set('fivepd:sceneObject', true, true)
    return success()
end

function actions.clearObjects(session)
    scenes.clear(session.objects)
    session.spike = nil
    return success()
end

function actions.spike(session, _, _, ped)
    if not pd.option(session.source, 'SceneMenu', 'objectPlacement') or GetVehiclePedIsIn(ped, false) ~= 0 then
        return failure('Ein Nagelband kann hier nicht platziert werden.')
    end
    local p, heading = GetEntityCoords(ped), GetEntityHeading(ped)
    if session.spike and DoesEntityExist(session.spike) then
        if #(GetEntityCoords(session.spike) - p) > 5 then return failure('Kehre zu deinem Nagelband zurück, um es aufzunehmen.') end
        DeleteEntity(session.spike)
        session.spike = nil
        return success({ message = 'Nagelband aufgenommen.', placed = false })
    end
    local closest
    for _, vehicle in ipairs(GetAllVehicles()) do
        if GetEntityRoutingBucket(vehicle) == session.bucket and #(GetEntityCoords(vehicle) - p) < 7 and isPatrolCar(vehicle) then
            closest = vehicle
            break
        end
    end
    if not closest then return failure('Stelle dich an einen Streifenwagen.') end
    local entity = CreateObjectNoOffset(joaat('p_ld_stinger_s'), p.x, p.y, p.z - 1.0, true, true, false)
    if not scenes.track(entity, session.objects, session.bucket) then return failure('Nagelband konnte nicht platziert werden.') end
    session.spike, session.spikeUntil = entity, os.time() + 600
    Entity(entity).state:set('fivepd:propSetup', heading, true)
    Entity(entity).state:set('fivepd:sceneObject', true, true)
    Entity(entity).state:set('fivepd:spikes', true, true)
    return success({ message = 'Nagelband platziert.', placed = true })
end

function actions.removeObject(session, body)
    local object = nearby(session, body.net, 3, 10)
    if not object or not session.objects[object] then return failure('Kein eigenes FivePD-Objekt in der Nähe.') end
    DeleteEntity(object)
    return success()
end

function actions.zone(session, body, _, ped)
    if body.remove == true then
        session.zone = nil
    else
        local speed, radius = tonumber(body.speed), tonumber(body.radius)
        if not pd.option(session.source, 'SceneMenu', 'speedzonePlacement')
            or not pd.contains(config.scene.speedzone.speed, speed) or not pd.contains(config.scene.speedzone.radius, radius) then
            return failure('Ungültige oder gesperrte Geschwindigkeitszone.')
        end
        local p = GetEntityCoords(ped)
        session.zone = { x = p.x, y = p.y, z = p.z, speed = speed / 3.6, radius = radius }
    end
    sendZones(session.bucket)
    return success()
end

local function eligibleVehicle(session, vehicle)
    return not scenes.hasPlayer(vehicle) and (ambient(vehicle) or assignedEntity(session, vehicle))
end

function actions.removeVehicle(session, body)
    local vehicle = nearby(session, body.net, 2, 10)
    if not vehicle or not eligibleVehicle(session, vehicle) then return failure('Kein freies NPC-Fahrzeug in der Nähe.') end
    DeleteEntity(vehicle)
    return success()
end

function actions.removePed(session, body)
    local ped = nearby(session, body.net, 1, 8)
    if not ped or custody[ped] and custody[ped] ~= session or not (ambient(ped) or assignedEntity(session, ped)) then
        return failure('Kein freier NPC in der Nähe.')
    end
    if custody[ped] == session then release(session) end
    DeleteEntity(ped)
    return success()
end

local animalModels = {}
for _, model in ipairs({
    'a_c_boar', 'a_c_cat_01', 'a_c_chickenhawk', 'a_c_chimp', 'a_c_chop', 'a_c_cormorant',
    'a_c_cow', 'a_c_coyote', 'a_c_crow', 'a_c_deer', 'a_c_hen', 'a_c_husky', 'a_c_mtlion',
    'a_c_pig', 'a_c_pigeon', 'a_c_poodle', 'a_c_pug', 'a_c_rabbit_01', 'a_c_rat',
    'a_c_retriever', 'a_c_rhesus', 'a_c_rottweiler', 'a_c_seagull', 'a_c_shepherd', 'a_c_westy'
}) do animalModels[joaat(model)] = true end

function pd.isCoronerBody(session, ped, response)
    return ped and DoesEntityExist(ped) and GetEntityType(ped) == 1
        and GetEntityRoutingBucket(ped) == session.bucket and not IsPedAPlayer(ped)
        and not animalModels[GetEntityModel(ped)] and GetEntityHealth(ped) <= 0
        and (not custody[ped] or custody[ped] == session) and scenes.bodyAvailable(ped, response)
        and not (response and response.handled and response.handled[ped])
end

function pd.coronerBody(session, origin, range, preferred, response)
    if pd.isCoronerBody(session, preferred, response) and #(GetEntityCoords(preferred) - origin) <= range then
        return preferred
    end
    local nearest
    for _, ped in ipairs(GetAllPeds()) do
        if pd.isCoronerBody(session, ped, response) then
            local distance = #(GetEntityCoords(ped) - origin)
            if distance <= range then nearest, range = ped, distance end
        end
    end
    return nearest
end

function pd.collectCoronerBody(session, ped, response)
    if not pd.isCoronerBody(session, ped, response) then return false end
    if custody[ped] == session then release(session) end
    DeleteEntity(ped)
    return true
end

function actions.callService(session, body, _, ped)
    local id = pd.int(body.service, 0, 8)
    if not id then return failure('Ungültiger Hilfsdienst.') end
    if (session.serviceCooldown or 0) > os.time() then return failure('Warte kurz, bevor du weitere Hilfe rufst.') end
    local target
    if id == 1 or id == 7 then
        target = nearby(session, body.vehicle, 2, 24)
        if target and not eligibleVehicle(session, target) then target = nil end
    elseif id == 2 then
        target = session.cuffed and currentTarget(session, ped, 15)
    elseif id == 4 then
        target = pd.coronerBody(session, GetEntityCoords(ped), 18, nearby(session, body.net, 1, 18))
        if not target then return failure('In deiner Nähe liegt keine freie Leiche zur Abholung.') end
    elseif id ~= 3 then
        target = nearby(session, body.net, 1, 15) or currentTarget(session, ped, 15)
        if target and (custody[target] and custody[target] ~= session
            or not (ambient(target) or assignedEntity(session, target))
            or (id == 6) ~= (animalModels[GetEntityModel(target)] == true)) then target = nil end
    end
    local ok, message = scenes.service(session, id, ped, target, body.road)
    if not ok then return failure(message) end
    session.serviceCooldown = os.time() + 12
    return success({ message = 'Hilfsdienst angefordert.' })
end

function actions.cancelService(session)
    scenes.cancelService(session)
    return success({ message = 'Hilfsdienst beendet.' })
end

function actions.towParking(session, body, _, officer)
    local call, car = parkingTarget(session, body, officer)
    if not call then return failure(car) end
    if not call.public.parking.citationID then return failure('Stelle vor dem Abschleppen einen Strafzettel aus.') end
    return actions.callService(session, { service = 1, vehicle = body.net, road = body.road }, nil, officer)
end

function pd.completeService(session, response, target)
    if #(GetEntityCoords(target) - GetEntityCoords(response.car)) > 35 then return end
    if response.id == 1 and eligibleVehicle(session, target) then
        local call = session.call
        if call and call.parkingVehicle == target then
            call.public.parking.towed = true
            pd.send(session.source, 'call', call.public)
            pd.send(session.source, 'notice', 'Der Falschparker wurde abgeschleppt.')
        end
        DeleteEntity(target)
    elseif response.id == 7 and eligibleVehicle(session, target) then
        task(target, 'repair')
    elseif response.id == 0 or response.id == 5 then
        task(target, 'medical')
    elseif (response.id == 2 and custody[target] == session and session.cuffed)
        or (response.id == 8 and not custody[target] and GetEntityHealth(target) > 0) then
        if custody[target] == session then release(session) end
        response.pickup = task(target, 'seat', NetworkGetNetworkIdFromEntity(response.car))
    elseif response.id == 6 and ambient(target) then
        if custody[target] == session then release(session) end
        DeleteEntity(target)
    end
end

function actions.callAiBackup(session, body, _, ped)
    if (session.aiBackupCooldown or 0) > os.time() then return failure('Warte kurz, bevor du erneut eine KI-Streife rufst.') end
    local ok, message = scenes.callAiBackup(session, ped, body.road)
    if not ok then return failure(message) end
    session.aiBackupCooldown = os.time() + 8
    return success({ message = 'KI-Streife zur Verstärkung angefordert.' })
end

function actions.cancelAiBackup(session)
    if not session.aiBackup then return failure('Du hast keine aktive KI-Streife.') end
    scenes.cancelAiBackup(session)
    return success({ message = 'KI-Streife abbestellt.' })
end

function actions.callPlayerBackup(session, body, profile, ped)
    local code = tonumber(body.code)
    if not pd.contains({ 1, 2, 3, 99 }, code) then return failure('Ungültiger Einsatzcode.') end
    if (session.backupCooldown or 0) > os.time() then return failure('Verstärkung wurde gerade angefragt.') end
    clearBackup(session)
    session.backupCooldown = os.time() + 8
    local position = GetEntityCoords(ped)
    local entry = {
        backupID = ('%d-%d'):format(session.source, GetGameTimer()), code = code,
        caller = profile.name, shortname = profile.callsign,
        x = position.x, y = position.y, z = position.z
    }
    session.backup = entry
    for _, other in pairs(sessions) do
        if other.duty and other.bucket == session.bucket and other ~= session then pd.send(other.source, 'backup', entry) end
    end
    return success()
end

function actions.acceptBackup(session, body)
    for _, other in pairs(sessions) do
        if other.bucket == session.bucket and other.backup and other.backup.backupID == body.backupID then
            pd.send(session.source, 'route', other.backup)
            return success()
        end
    end
    return failure('Diese Anfrage ist abgelaufen.')
end

function actions.cancelBackup(session)
    clearBackup(session)
    return success()
end

local accessibleOffDuty = { bootstrap = true, duty = true, searchPed = true, searchVehicle = true }
RegisterNetEvent('fivepd:lua:request', function(token, operation, payload)
    local src = tonumber(source)
    local id = pd.int(token, 1, 2147483647)
    if not src or src < 1 or not id or type(operation) ~= 'string' or #operation > 40
        or type(payload) ~= 'string' or #payload > 32768 then return end
    local handler = actions[operation] or pd.mdt[operation]
    if not handler then
        TriggerClientEvent('fivepd:lua:reply', src, id, failure('Diese Aktion ist nicht verfügbar.'))
        return
    end
    if not access(src) then
        TriggerClientEvent('fivepd:lua:reply', src, id, failure('Dir fehlt die Freigabe fivepd.access.'))
        return
    end
    local license = GetPlayerIdentifierByType(src, 'license')
    if not license then
        TriggerClientEvent('fivepd:lua:reply', src, id, failure('Kein Rockstar-Spielerprofil verfügbar.'))
        return
    end
    local session = sessions[src]
    if session and session.license ~= license then
        discardSession(session)
        session = nil
    end
    if not session then
        session = {
            license = license, source = src, bucket = GetPlayerRoutingBucket(src), duty = false, receive = false,
            objects = {}, fleet = {}, budget = 10, lastRequest = GetGameTimer()
        }
        sessions[src] = session
    end
    local now = GetGameTimer()
    session.budget = math.min(10, session.budget + math.max(0, now - session.lastRequest) / 400)
    session.lastRequest = now
    if session.budget < 1 then return end
    session.budget = session.budget - 1
    local result
    local bucket = GetPlayerRoutingBucket(src)
    if session.bucket ~= bucket then
        leaveDuty(session)
        session.bucket = bucket
        sendZones(bucket)
    end
    local profile, err = pd.profile(license, GetPlayerName(src))
    local officer = GetPlayerPed(src)
    if profile and session.duty and config.requireDepartment and not profile.department then leaveDuty(session) end
    if not profile then
        result = failure(err)
    elseif actions[operation] and not accessibleOffDuty[operation]
        and (not session.duty or officer == 0 or not DoesEntityExist(officer) or GetEntityHealth(officer) <= 0) then
        result = failure('Gehe zuerst in den Dienst.')
    else
        session.profileId = profile.id
        local ok, decoded = pcall(json.decode, payload)
        if not ok or type(decoded) ~= 'table' then
            result = failure('Ungültige Anfrage.')
        else
            local executed, reply = pcall(handler, session, decoded, profile, officer)
            if not executed then
                print(('[FivePD] %s: %s'):format(operation, reply))
                result = failure('Die Aktion konnte nicht ausgeführt werden.')
            else
                result = reply
            end
        end
    end
    TriggerClientEvent('fivepd:lua:reply', src, id, result)
end)

AddEventHandler('playerDropped', function()
    local session = sessions[tonumber(source)]
    if session then discardSession(session) end
end)

AddEventHandler('onResourceStop', function(stopped)
    if stopped ~= pd.resource then return end
    for _, session in pairs(sessions) do release(session) end
end)

CreateThread(function()
    while true do
        Wait(1000)
        local now = os.time()
        for src, session in pairs(sessions) do
            if GetPlayerIdentifierByType(src, 'license') ~= session.license then
                discardSession(session)
            else
                local bucket, ped = GetPlayerRoutingBucket(src), GetPlayerPed(src)
                if bucket ~= session.bucket then
                    leaveDuty(session)
                    session.bucket = bucket
                    sendZones(bucket)
                elseif session.duty and not access(src) then
                    leaveDuty(session)
                elseif session.duty and ped ~= 0 and DoesEntityExist(ped) then
                    local profile = pd.data().profiles[session.license]
                    if GetEntityHealth(ped) <= 0 or config.requireDepartment and not (profile and profile.department) then
                        leaveDuty(session)
                    else
                        if session.spike and session.spikeUntil <= now then
                            if session.objects[session.spike] and DoesEntityExist(session.spike) then DeleteEntity(session.spike) end
                            session.spike = nil
                        end
                        if session.target and (not currentTarget(session, ped, 220) or GetEntityHealth(session.target) <= 0) then
                            release(session)
                        end
                        updateTraffic(session)
                        if session.call and session.call.public.status == 'Pending' and session.call.expires <= now then
                            scenes.finish(session)
                        elseif session.call then
                            scenes.stage(session, ped)
                        elseif session.receive then
                            if (session.nextParkingCheck or 0) <= now then
                                session.nextParkingCheck = now + 3
                                scenes.offer(session, ped, true)
                            end
                            if not session.call and session.nextCall <= now then
                                if math.random(100) <= (pd.int(config.callouts.probability, 0, 100) or 65) then scenes.offer(session, ped) end
                                schedule(session)
                            end
                        end
                        scenes.tickService(session)
                        scenes.tickAiBackup(session, ped)
                    end
                end
            end
        end
    end
end)

CreateThread(function()
    while true do
        Wait(4500)
        scenes.tickGarages()
    end
end)

exports('IsOnDuty', function(player)
    local src = tonumber(player)
    local session = src and sessions[src]
    return session ~= nil and session.duty and GetPlayerIdentifierByType(src, 'license') == session.license
end)

print('[FivePD] Lua-Resource geladen.')
