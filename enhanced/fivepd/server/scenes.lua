local pd = FivePD
local config = pd.config
local scenes = {}
pd.scenes = scenes

local tracked = {}
local garages = {}
local retired = {}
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
    { key = 'ParkingViolation', name = 'Parking violation', code = 1,
      description = 'Locate and document the parked vehicle.',
      points = { {226.51, -818.14, 30.12}, {-1183.21, -1503.34, 4.38} },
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
        Entity(entity).state:set('fivepd:vehicleSetup', { livery = settings.livery, extras = settings.extras }, true)
    end
    return entity
end

local function makePed(model, position, heading, bucket, group, setup)
    local entity = scenes.track(CreatePed(4, joaat(model), position.x, position.y, position.z,
        heading, true, true), group, bucket)
    if entity then Entity(entity).state:set('fivepd:pedSetup', setup, true) end
    return entity
end

function scenes.offer(session, playerPed)
    local disabled, candidates = {}, {}
    for _, name in ipairs(config.disabled) do
        if type(name) == 'string' then disabled[name:lower():gsub('[^%w]', '')] = true end
    end
    local position = GetEntityCoords(playerPed)
    local area = pd.departmentArea(session.license)
    for _, definition in ipairs(callouts) do
        if not disabled[definition.key:lower()] and not disabled[definition.name:lower():gsub('[^%w]', '')] then
            for _, point in ipairs(definition.points) do
                local coords = vector3(table.unpack(point))
                local distance = #(position - coords)
                if distance > 90 and distance < 4500
                    and (not area or area.radius == 0 or #(coords - pd.position(area)) <= area.radius) then
                    candidates[#candidates + 1] = { definition = definition, point = point }
                end
            end
        end
    end
    if #candidates == 0 then return end
    local entry = candidates[math.random(#candidates)]
    local definition, point = entry.definition, entry.point
    serial = serial + 1
    session.call = {
        definition = definition, group = {}, bucket = GetPlayerRoutingBucket(session.source),
        expires = os.time() + (tonumber(config.callouts.expirationTime) or 30),
        public = {
            identifier = ('lua-%d-%d'):format(os.time(), serial), name = definition.name,
            description = definition.description, responseCode = definition.code,
            x = point[1], y = point[2], z = point[3],
            location = ('%.0f, %.0f'):format(point[1], point[2]), status = 'Pending'
        }
    }
    pd.send(session.source, 'call', session.call.public)
    return true
end

function scenes.finish(session)
    if not session.call then return end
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
        vehicle = scenes.vehicle(definition.vehicle, 'automobile', location, 34.0, bucket, group)
    end
    for _, row in ipairs(definition.peds or {}) do
        makePed(row[1], location + vector3(row[2], row[3], 0), 180.0, bucket, group, {
            role = row[4], officer = NetworkGetNetworkIdFromEntity(playerPed),
            vehicle = vehicle and NetworkGetNetworkIdFromEntity(vehicle) or nil
        })
    end
    if not next(group) then
        pd.send(session.source, 'notice', 'Die Einsatzszene konnte nicht erzeugt werden.')
        scenes.finish(session)
    end
end

function scenes.cancelService(session)
    if not session.service then return end
    scenes.retireFleet(session.service.group)
    session.service = nil
end

function scenes.service(session, id, playerPed, target, road)
    local service = services[id]
    if not service then return nil, 'Unbekannter Hilfsdienst.' end
    if session.service then return nil, 'Ein Hilfsdienst ist bereits unterwegs.' end
    local models = config.vehicles[service[2]]
    if type(models) ~= 'table' or #models == 0 then return nil, 'Für diesen Dienst ist kein Fahrzeug konfiguriert.' end
    if service[4] ~= 'scene' and not target then return nil, 'Wähle zuerst ein passendes Ziel in deiner Nähe.' end
    local group = {}
    local destination = GetEntityCoords(target or playerPed)
    local origin = GetEntityCoords(playerPed)
    local air = service[5] == 'heli'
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
    local bucket = GetPlayerRoutingBucket(session.source)
    local car = scenes.vehicle(models[1], service[5], spawn, heading, bucket, group)
    local driver = car and makePed(service[3], spawn + vector3(2, 0, 0), heading, bucket, group, {
        role = air and 'fly' or 'respond', vehicle = NetworkGetNetworkIdFromEntity(car),
        x = destination.x, y = destination.y, z = destination.z
    })
    if not driver then
        scenes.clear(group)
        return nil, 'Die Einheit konnte nicht bereitgestellt werden.'
    end
    session.service = {
        id = id, kind = service[4], label = service[1], target = target, group = group, car = car,
        bucket = bucket, destination = destination, deadline = os.time() + 120
    }
    return true
end

function scenes.tickService(session)
    local response = session.service
    if not response then return end
    if response.deadline <= os.time() or not DoesEntityExist(response.car) then
        local target = response.target
        if response.pickup and target and DoesEntityExist(target) and DoesEntityExist(response.car)
            and not IsPedAPlayer(target) and GetVehiclePedIsIn(target, false) == response.car then DeleteEntity(target) end
        scenes.cancelService(session)
        pd.send(session.source, 'notice', 'Der Hilfsdienst wurde beendet.')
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
