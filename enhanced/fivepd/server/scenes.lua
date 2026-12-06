local pd = FivePD
local config = pd.config
local scenes = {}
pd.scenes = scenes
local coronerSessions, coronerOrder = {}, 0

local tracked = {}
local garages = {}
local retired = {}
local bodyClaims = {}
local parkingPlaces = {}
local serial = 0

local callouts = {
    { key = 'ActiveShooters', name = 'Active shooters', code = 3,
      description = 'Two armed suspects have been reported. Secure the scene.',
      points = { {723.24, -148.43, 50.49}, {-2613.40, 1871.93, 167.32} },
      peds = { {'g_m_y_lost_01', 0, 0, 'hostile'}, {'g_m_y_lost_02', 3, 2, 'hostile'}, {'a_m_y_business_01', 5, -2, 'cower'} } },
    { key = 'Mugging', name = 'Mugging', code = 2,
      description = 'A victim is being threatened. The suspect may run.',
      points = { {308.80, -203.65, 54.09}, {-1258.12, -775.44, 17.73} },
      peds = { {'a_f_y_tourist_01', 0, 0, 'cower'}, {'g_m_y_ballaorig_01', 2, 0, 'flee'} } },
    { key = 'SlowVehicle', name = 'Slow vehicle', code = 1,
      description = 'Check a vehicle obstructing the road by travelling unusually slowly.',
      points = { {1724.98, 4704.23, 43.1}, {861.91, -1354.45, 26.1} },
      vehicle = 'asea', peds = { {'a_m_m_business_01', 2, 0, 'drive'} } },
    { key = 'UnconsciousPerson', name = 'Unconscious person', code = 2,
      description = 'Check on an unresponsive person and request medical help.',
      points = { {301.14, -1439.73, 29.97}, {1755.16, 3298.93, 41.15} },
      peds = { {'a_m_y_hipster_01', 0, 0, 'unconscious'}, {'a_f_y_genhot_01', 2, 1, 'witness'} } },
    { key = 'ParkingViolation', name = 'Falschparker', code = 1,
      description = 'Am Einsatzort das Kennzeichen prüfen und einen Strafzettel ausstellen.',
      points = { {226.51, -818.14, 30.12, 340.0}, {-1183.21, -1503.34, 4.38, 125.0} },
      vehicle = 'primo' },
    { key = 'DomesticDispute', name = 'Domestic dispute', code = 2,
      description = 'Neighbours report a heated argument. De-escalate the situation.',
      points = { {85.87, -1958.50, 21.12}, {1975.80, 3819.96, 33.44} },
      peds = { {'a_m_y_genstreet_01', 0, 0, 'argue'}, {'a_f_y_hipster_02', 1.7, 0, 'argue'} } },
    { key = 'Trespassing', name = 'Trespassing', code = 2,
      description = 'Locate and question the person who entered a restricted area.',
      points = { {-935, 196, 67}, {-936, 202, 67} },
      peds = { {'a_m_m_skater_01', 0, 0, 'witness'} } }
}

local services = {
    [0] = { 'Ambulance', 'ambulance', 's_m_m_paramedic_01', 'ped' },
    [1] = { 'Tow truck', 'towtruck', 's_m_y_xmech_01', 'vehicle' },
    [2] = { 'Prisoner transport', 'prisontransport', 's_m_y_cop_01', 'custody' },
    [3] = { 'Fire department', 'firedept', 's_m_y_fireman_01', 'scene' },
    [4] = { 'Coroner', 'coroner', 's_m_m_doctor_01', 'dead' },
    [5] = { 'Air ambulance', 'airAmbulance', 's_m_m_pilot_02', 'ped', 'heli' },
    [6] = { 'Animal control', 'animalControl', 's_m_y_ranger_01', 'animal' },
    [7] = { 'Mechanic', 'mechanic', 's_m_y_xmech_01', 'vehicle' },
    [8] = { 'Taxi', 'taxi', 's_m_m_gentransport', 'ped' }
}

function scenes.track(entity, group, bucket)
    if entity == 0 or not DoesEntityExist(entity) then return end
    SetEntityRoutingBucket(entity, bucket)
    SetEntityOrphanMode(entity, 2)
    tracked[entity] = group
    group[entity] = true
    return entity
end

function scenes.clear(group)
    for entity in pairs(group) do
        group[entity] = nil
        if tracked[entity] == group then
            tracked[entity] = nil
            if DoesEntityExist(entity) then DeleteEntity(entity) end
        end
    end
end

AddEventHandler('entityRemoved', function(entity)
    bodyClaims[entity] = nil
    local group = tracked[entity]
    if group then
        group[entity] = nil
        tracked[entity] = nil
    end
    if pd.clearEntity then pd.clearEntity(entity) end
end)

function scenes.vehicle(model, kind, position, heading, bucket, group, settings)
    if type(model) ~= 'string' or model == '' then return end
    local entity = scenes.track(CreateVehicleServerSetter(joaat(model), kind or 'automobile',
        position.x, position.y, position.z, heading), group, bucket)
    if entity and settings then
        Entity(entity).state:set('fivepd:vehicleSetup', {
            livery = settings.livery, extras = settings.extras, parked = settings.parked
        }, true)
    end
    return entity
end

local function makePed(model, position, heading, bucket, group, setup)
    local entity = scenes.track(CreatePed(4, joaat(model), position.x, position.y, position.z,
        heading, true, true), group, bucket)
    if entity then Entity(entity).state:set('fivepd:pedSetup', setup, true) end
    return entity
end

function scenes.offer(session, playerPed, parkingOnly)
    parkingOnly = parkingOnly == true
    if session.call or (parkingOnly and config.callouts.enableAmbientEvents == false) then return end
    local disabled, candidates = {}, {}
    for _, name in ipairs(config.disabled) do
        if type(name) == 'string' then disabled[name:lower():gsub('[^%w]', '')] = true end
    end
    local position = GetEntityCoords(playerPed)
    local area = pd.departmentArea(session.license)
    local bucket = GetPlayerRoutingBucket(session.source)
    for _, definition in ipairs(callouts) do
        local parking = definition.key == 'ParkingViolation'
        if parking == parkingOnly
            and not disabled[definition.key:lower()] and not disabled[definition.name:lower():gsub('[^%w]', '')] then
            for _, point in ipairs(definition.points) do
                local coords = vector3(table.unpack(point, 1, 3))
                local distance = #(position - coords)
                local parkingPlace = parking and ('%d:%.2f:%.2f'):format(bucket, point[1], point[2]) or nil
                local inRange = (parking and distance >= 30 and distance <= 75)
                    or (not parking and distance > 90 and distance < 4500)
                if inRange and not parkingPlaces[parkingPlace]
                    and (not area or area.radius == 0 or #(coords - pd.position(area)) <= area.radius) then
                    candidates[#candidates + 1] = { definition = definition, point = point, parkingPlace = parkingPlace }
                end
            end
        end
    end
    if #candidates == 0 then return end
    local entry = candidates[math.random(#candidates)]
    local definition, point = entry.definition, entry.point
    serial = serial + 1
    session.call = {
        definition = definition, group = {}, bucket = bucket,
        vehicleHeading = point[4], parkingPlace = entry.parkingPlace,
        expires = os.time() + (tonumber(config.callouts.expirationTime) or 30),
        public = {
            identifier = ('lua-%d-%d'):format(os.time(), serial), name = definition.name,
            description = definition.description, responseCode = definition.code,
            x = point[1], y = point[2], z = point[3],
            location = ('%.0f, %.0f'):format(point[1], point[2]), status = parkingOnly and 'Active' or 'Pending',
            parking = parkingOnly and {} or nil
        }
    }
    if entry.parkingPlace then
        parkingPlaces[entry.parkingPlace] = true
        scenes.stage(session, playerPed)
        return session.call ~= nil
    end
    pd.send(session.source, 'call', session.call.public)
    return true
end

function scenes.finish(session)
    if not session.call then return end
    local place = session.call.parkingPlace
    if place then
        parkingPlaces[place] = nil
        session.nextParkingCheck = os.time() + 60
    end
    scenes.retireFleet(session.call.group)
    session.call = nil
    pd.send(session.source, 'call', false)
end

function scenes.stage(session, playerPed)
    local call = session.call
    if not call or call.public.status ~= 'Active' or call.staged then return end
    local location = pd.position(call.public)
    if #(location - GetEntityCoords(playerPed)) > 75 then return end
    local definition, group, bucket = call.definition, call.group, call.bucket
    local vehicle
    call.staged = true
    if definition.vehicle then
        local parking = call.public.parking
        vehicle = scenes.vehicle(definition.vehicle, 'automobile', location, call.vehicleHeading or 34.0, bucket, group,
            parking and { parked = true } or nil)
        if vehicle and parking then
            call.parkingVehicle = vehicle
            parking.vehicle = NetworkGetNetworkIdFromEntity(vehicle)
            pd.send(session.source, 'call', call.public)
        end
    end
    for _, row in ipairs(definition.peds or {}) do
        local ped = makePed(row[1], location + vector3(row[2], row[3], 0), 180.0, bucket, group, {
            role = row[4], officer = NetworkGetNetworkIdFromEntity(playerPed),
            vehicle = vehicle and NetworkGetNetworkIdFromEntity(vehicle) or nil
        })
        if ped and row[4] == 'hostile' then
            call.hostiles = call.hostiles or {}
            call.hostiles[ped] = true
        end
    end
    if not next(group) then
        pd.send(session.source, 'notice', 'Die Einsatzszene konnte nicht erzeugt werden.')
        scenes.finish(session)
    end
end

function scenes.cancelService(session)
    local response = session.service
    if not response then return end
    session.service = nil
    if coronerSessions[response.driver] == session then coronerSessions[response.driver] = nil end
    if response.claim and bodyClaims[response.claim] == response then bodyClaims[response.claim] = nil end
    scenes.retireFleet(response.group)
end

function scenes.bodyAvailable(ped, response)
    return not bodyClaims[ped] or bodyClaims[ped] == response
end

local function responseSpawn(origin, road, air)
    local spawn = origin + vector3(0, -70, air and 42 or 0)
    local heading = 0.0
    if not air and type(road) == 'table' and type(road.x) == 'number' and type(road.y) == 'number'
        and type(road.z) == 'number' and type(road.heading) == 'number' and math.abs(road.heading) <= 3600 then
        local position = pd.position(road)
        local distance = #(position - origin)
        if distance >= 22 and distance <= 115 and math.abs(position.z - origin.z) <= 18 then
            spawn, heading = position, road.heading % 360
        end
    end
    return spawn, heading
end

local function sendResponder(ped, role, data)
    data.role = role
    Entity(ped).state:set('fivepd:pedResponse', data, true)
end

local function sendDriver(ped, vehicle, destination, roadArrival)
    sendResponder(ped, 'driveToScene', {
        vehicle = NetworkGetNetworkIdFromEntity(vehicle),
        x = destination.x, y = destination.y, z = destination.z, roadArrival = roadArrival
    })
end

function scenes.service(session, id, playerPed, target, road)
    local service = services[id]
    if not service then return nil, 'Unbekannter Hilfsdienst.' end
    if session.service then return nil, 'Ein Hilfsdienst ist bereits unterwegs.' end
    local models = config.vehicles[service[2]]
    if type(models) ~= 'table' or #models == 0 then return nil, 'Für diesen Dienst ist kein Fahrzeug konfiguriert.' end
    if service[4] ~= 'scene' and not target then return nil, 'Wähle zuerst ein passendes Ziel in deiner Nähe.' end
    if id == 4 and not scenes.bodyAvailable(target) then return nil, 'Die Leiche wird bereits abgeholt.' end
    local group = {}
    local destination = GetEntityCoords(target or playerPed)
    local air = service[5] == 'heli'
    local spawn, heading = responseSpawn(GetEntityCoords(playerPed), road, air)
    local bucket = session.bucket
    local car = scenes.vehicle(models[1], service[5], spawn, heading, bucket, group)
    local driver = car and makePed(service[3], spawn + vector3(2, 0, 0), heading, bucket, group, {
        role = air and 'fly' or 'respond', vehicle = NetworkGetNetworkIdFromEntity(car),
        x = destination.x, y = destination.y, z = destination.z, roadArrival = id == 4
    })
    if not driver then
        scenes.clear(group)
        return nil, 'Die Einheit konnte nicht bereitgestellt werden.'
    end
    session.service = {
        id = id, kind = service[4], label = service[1], target = target, group = group, car = car, driver = driver,
        bucket = bucket, destination = destination, deadline = os.time() + 120
    }
    if id == 4 then
        local response = session.service
        response.claim, response.collected, response.phase, response.handled = target, 0, 'drive', {}
        response.nextOrder = os.time() + 10
        coronerSessions[driver] = session
        bodyClaims[target] = response
    end
    return true
end

local function setCoronerTarget(response, target)
    if response.claim and bodyClaims[response.claim] == response then bodyClaims[response.claim] = nil end
    if not target and response.phase ~= 'return' then response.deadline = math.max(response.deadline, os.time() + 70) end
    if not response.bodyOrder or response.target ~= target then
        coronerOrder = coronerOrder + 1
        response.bodyOrder, response.localArrivalAt = coronerOrder, nil
    end
    response.target, response.claim, response.inspectAt = target, target, nil
    response.phase = target and 'collect' or 'return'
    response.nextOrder = os.time() + (target and 12 or 8)
    if target then
        bodyClaims[target] = response
        sendResponder(response.driver, 'approachBody', { target = NetworkGetNetworkIdFromEntity(target), order = response.bodyOrder })
    else
        sendResponder(response.driver, 'board', { vehicle = NetworkGetNetworkIdFromEntity(response.car) })
    end
end

RegisterNetEvent('fivepd:lua:coronerReached', function(driverNet, bodyNet, order)
    local owner = tonumber(source)
    if not owner or owner < 1 or not pd.int(driverNet, 1, 65535) or not pd.int(bodyNet, 1, 65535) then return end
    local driver = NetworkGetEntityFromNetworkId(tonumber(driverNet))
    local session = coronerSessions[driver]
    local response = session and session.service
    local body = NetworkGetEntityFromNetworkId(tonumber(bodyNet))
    if not response or response.phase ~= 'collect' or response.target ~= body or response.bodyOrder ~= order
        or not DoesEntityExist(driver) or GetEntityHealth(driver) <= 0
        or NetworkGetEntityOwner(driver) ~= owner or GetEntityRoutingBucket(driver) ~= session.bucket
        or GetVehiclePedIsIn(driver, false) ~= 0 or not pd.isCoronerBody(session, body, response)
        or #(GetEntityCoords(driver) - GetEntityCoords(body)) > 18 then return end
    response.localArrivalAt = os.time()
end)

local function tickCoroner(session, response, now)
    local phase, target, driver, car = response.phase, response.target, response.driver, response.car
    if phase == 'depart' then return end
    if phase == 'return' then
        if GetVehiclePedIsIn(driver, false) == car then
            response.phase = 'depart'
            response.deadline = now + 15
            sendResponder(driver, 'depart', { vehicle = NetworkGetNetworkIdFromEntity(car) })
        elseif now >= response.nextOrder then
            setCoronerTarget(response, nil)
        end
        return
    end
    if phase == 'drive' then
        local position = GetEntityCoords(car)
        local distance = #(position - response.destination)
        if not response.progressPosition or #(position - response.progressPosition) >= 2.5 then
            response.progressPosition, response.progressAt = position, now
        end
        local canWalk = distance <= 85 and now - response.progressAt >= 8
        if distance > 30 and not canWalk then
            if now >= response.nextOrder then
                response.nextOrder = now + 10
                sendDriver(driver, car, response.destination, true)
            end
            return
        end
        response.deadline = now + 75
        setCoronerTarget(response, pd.coronerBody(session, response.destination, 21, target, response))
        return
    end
    if not pd.isCoronerBody(session, target, response) then
        setCoronerTarget(response, pd.coronerBody(session, response.destination, 21, nil, response))
        return
    end
    local close = #(GetEntityCoords(driver) - GetEntityCoords(target)) <= 2.8
        or response.localArrivalAt and now - response.localArrivalAt <= 5
    if GetVehiclePedIsIn(driver, false) ~= 0 or not close then
        if response.inspectAt or (now >= response.nextOrder and GetEntitySpeed(driver) < 0.4) then
            setCoronerTarget(response, target)
        end
        return
    end
    if not response.inspectAt then
        response.inspectAt = now + 2
        if response.collected == 0 then pd.send(session.source, 'notice', 'Der Gerichtsmediziner ist bei der Leiche.') end
        sendResponder(driver, 'inspectBody', { target = NetworkGetNetworkIdFromEntity(target) })
        return
    end
    if now < response.inspectAt then return end
    if pd.collectCoronerBody(session, target, response) then
        response.handled[target] = true
        response.collected = response.collected + 1
        pd.send(session.source, 'notice', 'Der Gerichtsmediziner hat eine Leiche abgeholt.')
    end
    local nextBody
    if response.collected < 5 then nextBody = pd.coronerBody(session, response.destination, 21, nil, response) end
    setCoronerTarget(response, nextBody)
end

function scenes.tickService(session)
    local response = session.service
    if not response then return end
    local now = os.time()
    if response.deadline <= now or not DoesEntityExist(response.car) or not DoesEntityExist(response.driver) then
        local target = response.target
        if response.pickup and target and DoesEntityExist(target) and DoesEntityExist(response.car)
            and not IsPedAPlayer(target) and GetVehiclePedIsIn(target, false) == response.car then DeleteEntity(target) end
        scenes.cancelService(session)
        pd.send(session.source, 'notice', response.id == 4 and response.collected == 0
            and 'Der Gerichtsmediziner konnte keine Leiche abholen.' or 'Der Hilfsdienst wurde beendet.')
        return
    end
    if response.id == 4 then
        tickCoroner(session, response, now)
        return
    end
    local target = response.target
    if response.arrived then return end
    local air = response.id == 5
    local destination = response.destination + vector3(0, 0, air and 18 or 0)
    if #(GetEntityCoords(response.car) - destination) > (air and 32 or 20) then return end
    response.arrived = true
    response.deadline = os.time() + 20
    if response.id == 3 then
        pd.send(session.source, 'extinguish', { x = destination.x, y = destination.y, z = destination.z })
    elseif target and DoesEntityExist(target) and GetEntityRoutingBucket(target) == response.bucket then
        pd.completeService(session, response, target)
    end
    pd.send(session.source, 'notice', response.label .. ' ist am Einsatzort.')
end

function scenes.cancelAiBackup(session)
    if not session.aiBackup then return end
    local response = session.aiBackup
    session.aiBackup = nil
    scenes.retireFleet(response.group)
end

function scenes.callAiBackup(session, officer, road)
    if session.aiBackup then return nil, 'Du hast bereits eine KI-Streife angefordert.' end
    local patrol = config.vehicles.police and config.vehicles.police[1]
    if not patrol then return nil, 'Für die KI-Streife fehlt ein konfigurierter Streifenwagen.' end
    local position = GetEntityCoords(officer)
    local spawn, heading = responseSpawn(position, road, false)
    local group = {}
    local car = scenes.vehicle(patrol.vehicle, 'automobile', spawn, heading, session.bucket, group)
    local driver = car and makePed('s_m_y_cop_01', spawn + vector3(1, 0, 0), heading, session.bucket, group, {
        role = 'prepareBackup', vehicle = NetworkGetNetworkIdFromEntity(car), seat = -1
    })
    local partner = driver and makePed('s_m_y_cop_01', spawn + vector3(2, 0, 0), heading, session.bucket, group, {
        role = 'prepareBackup', vehicle = NetworkGetNetworkIdFromEntity(car), seat = 0
    })
    if not partner then
        scenes.clear(group)
        return nil, 'Die KI-Streife konnte nicht bereitgestellt werden.'
    end
    session.aiBackup = {
        car = car, driver = driver, partner = partner, group = group,
        phase = 'board', deadline = os.time() + 110
    }
    return true
end

function scenes.tickAiBackup(session, officer)
    local response = session.aiBackup
    if not response then return end
    local now = os.time()
    if now >= response.deadline or not DoesEntityExist(response.car)
        or not DoesEntityExist(response.driver) or not DoesEntityExist(response.partner) then
        scenes.cancelAiBackup(session)
        pd.send(session.source, 'notice', 'Der Einsatz der KI-Streife wurde beendet.')
        return
    end
    local position = GetEntityCoords(officer)
    if response.phase == 'board' then
        if GetVehiclePedIsIn(response.driver, false) ~= response.car
            or GetVehiclePedIsIn(response.partner, false) ~= response.car then return end
        response.phase, response.nextOrder = 'drive', now + 7
        sendDriver(response.driver, response.car, position)
        return
    end
    if response.phase == 'drive' then
        if #(GetEntityCoords(response.car) - position) > 28 then
            if now >= response.nextOrder then
                response.nextOrder = now + 7
                sendDriver(response.driver, response.car, position)
            end
            return
        end
        response.phase, response.deadline = 'assist', now + 300
        pd.send(session.source, 'notice', 'Die KI-Streife ist eingetroffen.')
    end
    local hostile, distance = false, 40
    for candidate in pairs(session.call and session.call.hostiles or {}) do
        if DoesEntityExist(candidate) and GetEntityHealth(candidate) > 0 then
            local range = #(GetEntityCoords(candidate) - position)
            if range < distance then hostile, distance = candidate, range end
        end
    end
    if response.hostile == hostile and response.officer == officer then return end
    response.hostile, response.officer = hostile, officer
    for index, ped in ipairs({ response.driver, response.partner }) do
        if hostile then
            sendResponder(ped, 'assistCall', { target = NetworkGetNetworkIdFromEntity(hostile) })
        else
            sendResponder(ped, 'escortOfficer', {
                target = NetworkGetNetworkIdFromEntity(officer), offset = index == 1 and -2.0 or 2.0
            })
        end
    end
end

local function hasPlayer(vehicle)
    for _, player in ipairs(GetPlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and GetVehiclePedIsIn(ped, false) == vehicle then return true end
    end
    return false
end
scenes.hasPlayer = hasPlayer

function scenes.retireFleet(group)
    for entity in pairs(group) do
        if DoesEntityExist(entity) and GetEntityType(entity) == 2 and hasPlayer(entity) then
            group[entity], retired[entity], tracked[entity] = nil, true, retired
        end
    end
    scenes.clear(group)
end

function scenes.tickGarages()
    for entity in pairs(retired) do
        if not DoesEntityExist(entity) or not hasPlayer(entity) then
            retired[entity], tracked[entity] = nil, nil
            if DoesEntityExist(entity) then DeleteEntity(entity) end
        end
    end
    local nearby = {}
    for _, player in ipairs(GetPlayers()) do
        local ped = GetPlayerPed(player)
        if ped ~= 0 and DoesEntityExist(ped) then
            nearby[#nearby + 1] = { bucket = GetPlayerRoutingBucket(player), position = GetEntityCoords(ped) }
        end
    end
    for i, garage in ipairs(config.garage) do
        if garage.isEnabled then
            for j, slot in ipairs(garage.vehicles or {}) do
                if slot.isEnabled and slot.location and slot.vehicle then
                    local position = pd.position(slot.location)
                    for _, player in ipairs(nearby) do
                        if #(position - player.position) < 70 then
                            local key = ('%d:%d:%d'):format(i, j, player.bucket)
                            local previous = garages[key]
                            local blocked = previous and DoesEntityExist(previous.entity)
                                and #(GetEntityCoords(previous.entity) - position) < 7
                            if not blocked then
                                for _, car in ipairs(GetAllVehicles()) do
                                    if GetEntityRoutingBucket(car) == player.bucket and #(GetEntityCoords(car) - position) < 4 then
                                        blocked = true
                                        break
                                    end
                                end
                            end
                            if not blocked then
                                if previous then scenes.retireFleet(previous.group) end
                                local group = {}
                                local entity = scenes.vehicle(slot.vehicle.model, slot.vehicle.type, position,
                                    slot.location.heading or 0, player.bucket, group, slot.vehicle)
                                if entity then garages[key] = { entity = entity, group = group } end
                            end
                        end
                    end
                end
            end
        end
    end
end

AddEventHandler('onResourceStop', function(stopped)
    if stopped ~= pd.resource then return end
    for entity, group in pairs(tracked) do
        tracked[entity] = nil
        group[entity] = nil
        if DoesEntityExist(entity) and (GetEntityType(entity) ~= 2 or not hasPlayer(entity)) then
            DeleteEntity(entity)
        end
    end
end)
