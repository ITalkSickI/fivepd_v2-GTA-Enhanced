local pd = FivePDClient
local state = pd.state
local stationBlips, zones, backups = {}, {}, {}
local strips = {}
local restrained = {}
local trafficStops = {}
local callBlip, target, patrolVehicle, cruise, engine, cuffs, stoppedVehicle
local selectedCar, selectedBlip, positioning, alpr, lastAlpr
local showStations

local function closeAnd(action)
    return function()
        pd.close()
        action()
    end
end

local function apply(action, body, notice)
    return closeAnd(function()
        pd.run(action, body, function(reply)
            if notice or reply and reply.message then pd.notice(notice or reply.message) end
        end)
    end)
end

local function netEntity(id)
    if type(id) ~= 'number' or not NetworkDoesEntityExistWithNetworkId(id) then return 0 end
    local entity = NetworkGetEntityFromNetworkId(id)
    return DoesEntityExist(entity) and entity or 0
end

local function waitEntity(id, kind, timeout)
    local deadline = GetGameTimer() + timeout
    repeat
        local entity = netEntity(id)
        if entity ~= 0 and GetEntityType(entity) == kind then return entity end
        Wait(50)
    until GetGameTimer() >= deadline
    return 0
end

local function labelVehicle(row, vehicle)
    if not row then return '' end
    local model = vehicle and GetEntityModel(vehicle) or row.Model
    local name = model and GetLabelText(GetDisplayNameFromVehicleModel(model))
    if name and name ~= 'NULL' then row.VehicleName = name end
    return ('%s · %s · Halter: %s %s · %s'):format(row.LicensePlate, row.VehicleName,
        row.OwnerFirstName, row.OwnerLastName, row.Flag)
end
pd.labelVehicle = labelVehicle

local function nearestPed(radius, allowDead, onlyDead, onlyAnimals)
    local player = PlayerPedId()
    local coords = GetEntityCoords(player)
    local nearest = 0
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= player and not IsPedAPlayer(ped) and NetworkGetEntityIsNetworked(ped)
            and (allowDead or not IsEntityDead(ped)) and (not onlyDead or IsEntityDead(ped))
            and (not onlyAnimals or not IsPedHuman(ped)) then
            local distance = #(coords - GetEntityCoords(ped))
            if distance < radius then nearest, radius = ped, distance end
        end
    end
    return nearest
end

local function vehicleDriver(vehicle)
    local empty = IsVehicleSeatFree(vehicle, -1, false)
    if empty == true or empty == 1 then return 0 end
    return GetPedInVehicleSeat(vehicle, -1)
end

local function nearbyVehicle(radius, forward)
    local player = PlayerPedId()
    local own = GetVehiclePedIsIn(player, false)
    local origin = GetEntityCoords(own ~= 0 and own or player)
    local closest = 0
    for _, car in ipairs(GetGamePool('CVehicle')) do
        if car ~= own and NetworkGetEntityIsNetworked(car) then
            local position = GetEntityCoords(car)
            local distance = #(origin - position)
            if distance < radius then
                local offset = forward and GetOffsetFromEntityGivenWorldCoords(own, position.x, position.y, position.z)
                local driver = forward and vehicleDriver(car) or 0
                if not forward or offset.y > 2 and math.abs(offset.x) < 6 and math.abs(offset.z) < 4
                    and driver ~= 0 and not IsPedAPlayer(driver) and not IsEntityDead(driver) then
                    closest, radius = car, distance
                end
            end
        end
    end
    return closest
end

local function net(entity)
    return entity ~= 0 and NetworkGetEntityIsNetworked(entity) and NetworkGetNetworkIdFromEntity(entity) or nil
end

local function hasControl(entity)
    local owned = NetworkHasControlOfEntity(entity)
    return owned == true or owned == 1
end

local function releaseTrafficVehicle(vehicle)
    FreezeEntityPosition(vehicle, false)
    SetVehicleHandbrake(vehicle, false)
end

local function keepTrafficEntity(entity)
    local mission = IsEntityAMissionEntity(entity)
    if mission == true or mission == 1 then return end
    SetEntityAsMissionEntity(entity, false, false)
    return entity
end

local function releaseTrafficEntities(entry)
    if entry.keptDriver and DoesEntityExist(entry.keptDriver) then SetEntityAsNoLongerNeeded(entry.keptDriver) end
    if entry.keptVehicle and DoesEntityExist(entry.keptVehicle) then SetEntityAsNoLongerNeeded(entry.keptVehicle) end
    entry.keptDriver, entry.keptVehicle = nil, nil
end

local function stop(traffic, car)
    if not state.duty or IsNuiFocused() or IsPauseMenuActive() or IsEntityDead(PlayerPedId()) then return end
    local own = GetVehiclePedIsIn(PlayerPedId(), false)
    if traffic and own == 0 or not traffic and own ~= 0 then return end
    if target then
        if traffic then pd.notice('Beende die aktuelle Kontrolle im NPC-Menü.') end
        return
    end
    local ped, vehicle
    if traffic then
        vehicle = car or nearbyVehicle(32, true)
        if vehicle ~= 0 then ped = vehicleDriver(vehicle) end
    else
        ped = nearestPed(7, false)
    end
    local id = ped and net(ped)
    if not id then
        if traffic then pd.notice('Kein NPC-Fahrzeug für eine Verkehrskontrolle in Reichweite.') end
        return
    end
    pd.run('stop', { traffic = traffic, net = id, vehicle = vehicle and net(vehicle), female = not IsPedMale(ped) }, function(data)
        target = data.net
        stoppedVehicle = data.vehicle
        pd.notice(traffic and (data.name .. ' wurde zum Anhalten aufgefordert.') or (data.name .. ' wurde angehalten. NPC-Menü: X.'))
    end)
end

local function holdKey(name, description, key, released)
    local pressed
    RegisterCommand('+' .. name, function() pressed = GetGameTimer() end, false)
    RegisterCommand('-' .. name, function()
        if pressed then released(GetGameTimer() - pressed) end
        pressed = nil
    end, false)
    RegisterKeyMapping('+' .. name, description, 'keyboard', key)
end

local function clearSelected()
    if selectedBlip then RemoveBlip(selectedBlip) end
    selectedCar, selectedBlip = nil, nil
end

local function seatNpc()
    local car = GetVehiclePedIsIn(PlayerPedId(), false)
    if car == 0 then car = nearbyVehicle(8, false) end
    pd.run('interact', { action = 'seat', vehicle = net(car) })
end

holdKey('fivepd_stop_ped', 'FivePD: NPC anhalten oder einsteigen lassen', 'E', function(duration)
    if not state.duty or IsNuiFocused() or positioning then return end
    if IsControlPressed(0, 21) and GetVehiclePedIsIn(PlayerPedId(), false) == 0 then
        pd.run('spike', {}, function(data) pd.notice(data.message) end)
    elseif target and cuffs and duration < 500 then
        local entity = netEntity(target)
        if entity ~= 0 and #(GetEntityCoords(entity) - GetEntityCoords(PlayerPedId())) < 5
            and GetVehiclePedIsIn(entity, false) == 0 and nearbyVehicle(8, false) ~= 0 then seatNpc() end
    elseif duration >= 1000 then
        stop(false)
    end
end)

holdKey('fivepd_traffic_stop', 'FivePD: Verkehrskontrolle', 'LSHIFT', function(duration)
    local own = GetVehiclePedIsIn(PlayerPedId(), false)
    if not state.duty or own == 0 or IsNuiFocused() or positioning then return end
    if target then
        if duration >= 2200 then pd.run('release') end
        return
    end
    clearSelected()
    local vehicle = nearbyVehicle(32, true)
    if vehicle == 0 then
        pd.notice('Kein NPC-Fahrzeug vor dem Streifenwagen.')
        return
    end
    if IsVehicleSirenOn(own) or duration >= 550 then
        stop(true, vehicle)
    else
        selectedCar = vehicle
        selectedBlip = AddBlipForEntity(vehicle)
        SetBlipColour(selectedBlip, 5)
        pd.notice('Fahrzeug markiert. Schalte das Blaulicht ein.')
    end
end)

local function askId()
    pd.run('interact', { action = 'id' }, function(info)
        pd.notice(('%s %s · %s · %s · Führerschein: %s'):format(info.First_name, info.Last_name,
            info.Birth_date, info.Address, info.DriverLicense.Status == 0 and 'gültig' or 'ungültig'))
    end)
end
pd.command('fivepd_driver_license', 'FivePD: NPC-Ausweis prüfen', 'J', askId)

local function plate(car, quiet)
    car = car or nearbyVehicle(35, GetVehiclePedIsIn(PlayerPedId(), false) ~= 0)
    if car == 0 then pd.notice('Kein geeignetes Fahrzeug in der Nähe.'); return end
    local driver = GetPedInVehicleSeat(car, -1)
    pd.run('plate', { net = net(car), female = driver ~= 0 and not IsPedMale(driver) }, function(row)
        if not quiet or row.Flag ~= '–' or row.Insurance ~= 0 or row.Registration ~= 0 then
            pd.notice(labelVehicle(row, car))
        end
    end)
end

pd.command('fivepd_alpr', 'FivePD: ALPR', 'F9', function()
    if not state.duty then return end
    alpr = not alpr
    lastAlpr = nil
    pd.notice(alpr and 'Kennzeichenscanner an.' or 'Kennzeichenscanner aus.')
end)

local function adjustStop()
    local vehicle = netEntity(stoppedVehicle)
    if vehicle == 0 or positioning then return end
    positioning = true
    local point = GetEntityCoords(vehicle)
    local heading = GetEntityHeading(vehicle)
    CreateThread(function()
        while positioning and netEntity(stoppedVehicle) == vehicle and not IsEntityDead(PlayerPedId()) do
            Wait(0)
            for _, control in ipairs({ 172, 173, 174, 175, 44, 38, 191, 177 }) do DisableControlAction(0, control, true) end
            local rad = math.rad(heading)
            local forward = vector3(-math.sin(rad), math.cos(rad), 0)
            local right = vector3(math.cos(rad), math.sin(rad), 0)
            local offset = vector3(0, 0, 0)
            if IsDisabledControlPressed(0, 172) then offset = offset + forward * 0.045 end
            if IsDisabledControlPressed(0, 173) then offset = offset - forward * 0.045 end
            if IsDisabledControlPressed(0, 174) then offset = offset - right * 0.045 end
            if IsDisabledControlPressed(0, 175) then offset = offset + right * 0.045 end
            if #(point + offset - GetEntityCoords(vehicle)) < 18 then point = point + offset end
            if IsDisabledControlPressed(0, 44) then heading = (heading + 0.8) % 360 end
            if IsDisabledControlPressed(0, 38) then heading = (heading - 0.8) % 360 end
            DrawMarker(1, point.x, point.y, point.z - 1, 0, 0, 0, 0, 0, heading, 2.0, 4.5, 0.2, 55, 130, 235, 130, false, false, 2, false, nil, nil, false)
            if IsDisabledControlJustPressed(0, 191) then
                pd.run('reposition', { x = point.x, y = point.y, z = point.z, heading = heading })
                break
            end
            if IsDisabledControlJustPressed(0, 177) then break end
        end
        positioning = false
    end)
    pd.notice('Pfeiltasten verschieben · Q/E drehen · Enter bestätigt · Rücktaste bricht ab.')
end

local npcMenu
local function questionMenu()
    local buttons = {}
    for category, group in ipairs(state.questions or {}) do
        for id, question in ipairs(group.questions) do
            buttons[#buttons + 1] = { question.question, apply('interact', { action = 'question', category = category, id = id }) }
        end
    end
    buttons[#buttons + 1] = { 'Zurück', npcMenu }
    pd.panel('Fragen', buttons)
end

npcMenu = function()
    if not target then pd.notice('Halte zuerst einen NPC an.'); return end
    pd.panel('NPC-Kontrolle', {
        { 'Ausweis prüfen', closeAnd(askId) },
        { 'Befragen', questionMenu },
        { 'Durchsuchen', apply('interact', { action = 'search' }) },
        { 'Alkoholtest', apply('interact', { action = 'breath' }) },
        { 'Drogentest', apply('interact', { action = 'drug' }) },
        { 'Fesseln / lösen', closeAnd(function()
            pd.run('interact', { action = 'cuff' }, function(data)
                cuffs = data.cuffed
                pd.notice(data.message)
            end)
        end) },
        { 'Aussteigen lassen', apply('interact', { action = 'exit' }) },
        { 'Folgen lassen', apply('interact', { action = 'follow' }) },
        { 'In ein Fahrzeug setzen', closeAnd(seatNpc) },
        { 'Halteposition ändern', stoppedVehicle and closeAnd(adjustStop) },
        { 'Kontrolle beenden', apply('release') }
    })
end
pd.command('fivepd_npc', 'FivePD: NPC-Kontrolle', 'X', npcMenu)

local function waypoint(point)
    SetNewWaypoint(point.x, point.y)
end

local function nearestJail()
    local coords = GetEntityCoords(PlayerPedId())
    local best, range
    for _, point in ipairs(state.jails or {}) do
        local distance = #(vector3(point.x, point.y, point.z) - coords)
        if not range or distance < range then best, range = point, distance end
    end
    if target and cuffs and best then waypoint(best) else pd.notice('Du brauchst einen festgesetzten NPC.') end
end
pd.command('fivepd_jail_route', 'FivePD: Nächste Übergabestelle', 'O', nearestJail)
pd.command('fivepd_jail', 'FivePD: NPC übergeben', 'U', function()
    pd.run('jail', {}, function() pd.notice('NPC wurde übergeben.') end)
end)

local function stopCruise()
    if cruise and DoesEntityExist(cruise.vehicle) then SetEntityMaxSpeed(cruise.vehicle, cruise.original) end
    cruise = nil
end

local function toggleCruise()
    if cruise then stopCruise(); pd.notice('Tempomat aus.'); return end
    if not state.duty or not state.flags or not state.flags.toggleCruiseControl then return end
    local player = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(player, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= player then return end
    local speed = GetEntitySpeed(vehicle)
    if speed < 2.5 then return end
    local original = GetVehicleEstimatedMaxSpeed(vehicle)
    cruise = { vehicle = vehicle, speed = speed, original = original }
    SetEntityMaxSpeed(vehicle, speed)
    pd.notice(('Tempomat: %d km/h'):format(math.floor(speed * 3.6 + 0.5)))
end
pd.command('fivepd_cruise', 'FivePD: Tempomat', 'LCONTROL', toggleCruise)

local function adjustCruise(amount)
    if not cruise or not DoesEntityExist(cruise.vehicle) then return end
    cruise.speed = math.max(3, math.min(cruise.original, cruise.speed + amount / 3.6))
    SetEntityMaxSpeed(cruise.vehicle, cruise.speed)
    pd.notice(('Tempomat: %d km/h'):format(math.floor(cruise.speed * 3.6 + 0.5)))
end
pd.command('fivepd_cruise_up', 'FivePD: Tempomat schneller', 'ADD', function() adjustCruise(5) end)
pd.command('fivepd_cruise_down', 'FivePD: Tempomat langsamer', 'SUBTRACT', function() adjustCruise(-5) end)

local function callBlipClear()
    if callBlip then RemoveBlip(callBlip); callBlip = nil end
end

local function updateCall(value)
    local previous = state.call
    state.call = value or nil
    callBlipClear()
    if not value then return end
    if value.status == 'Pending' then
        if not previous or previous.identifier ~= value.identifier then pd.notice(('Dispatch: %s · Y annehmen · Z öffnen'):format(value.name)) end
    else
        callBlip = AddBlipForCoord(value.x, value.y, value.z)
        SetBlipSprite(callBlip, 161)
        SetBlipRoute(callBlip, true)
    end
end

local function updateZones(value)
    for _, handle in ipairs(zones) do RemoveRoadNodeSpeedZone(handle) end
    zones = {}
    for _, zone in ipairs(value or {}) do
        local id = AddRoadNodeSpeedZone(zone.x, zone.y, zone.z, zone.radius, zone.speed, false)
        if id and id ~= -1 then zones[#zones + 1] = id end
    end
end

local function updateStations()
    for _, handle in ipairs(stationBlips) do RemoveBlip(handle) end
    stationBlips = {}
    if not showStations then return end
    for _, station in ipairs(state.stations or {}) do
        local blip = AddBlipForCoord(station.x, station.y, station.z)
        SetBlipSprite(blip, 60)
        SetBlipColour(blip, 38)
        SetBlipAsShortRange(blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentString(station.name)
        EndTextCommandSetBlipName(blip)
        stationBlips[#stationBlips + 1] = blip
    end
end

local function taskPed(ped, action, extra)
    if IsPedAPlayer(ped) or not hasControl(ped) then return end
    local vehicle = GetVehiclePedIsIn(ped, false)
    if action == 'hold' or action == 'cuff' then
        SetEnableHandcuffs(ped, action == 'cuff')
        SetBlockingOfNonTemporaryEvents(ped, true)
        restrained[ped] = net(ped)
        if vehicle == 0 then TaskStandStill(ped, 600000) end
    elseif action == 'release' then
        restrained[ped] = nil
        SetEnableHandcuffs(ped, false)
        SetBlockingOfNonTemporaryEvents(ped, false)
        ClearPedTasks(ped)
        if vehicle ~= 0 and vehicleDriver(vehicle) == ped then
            if netEntity(extra) == vehicle and hasControl(vehicle) then releaseTrafficVehicle(vehicle) end
            TaskVehicleDriveWander(ped, vehicle, 15.0, 786603)
        end
    elseif action == 'exit' and vehicle ~= 0 then
        TaskLeaveVehicle(ped, vehicle, 0)
    elseif action == 'follow' and vehicle == 0 then
        local officer = netEntity(extra)
        if officer ~= 0 and IsPedAPlayer(officer) then
            TaskFollowToOffsetOfEntity(ped, officer, 0.0, -1.5, 0.0, 1.1, -1, 1.0, true)
        end
    elseif action == 'seat' and vehicle == 0 then
        local car = waitEntity(extra, 2, 2000)
        if car == 0 or not NetworkHasControlOfEntity(ped) or IsEntityDead(ped)
            or #(GetEntityCoords(car) - GetEntityCoords(ped)) > 22 then return end
        for seat = GetVehicleModelNumberOfSeats(GetEntityModel(car)) - 2, 0, -1 do
            if IsVehicleSeatFree(car, seat, false) then
                TaskEnterVehicle(ped, car, 8000, seat, 1.0, 1, 0)
                return
            end
        end
    elseif action == 'medical' then
        if IsEntityDead(ped) then ResurrectPed(ped) end
        ClearPedTasks(ped)
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
    end
end

AddStateBagChangeHandler('fivepd:trafficStop', nil, function(bag, _, value)
    local previous = trafficStops[bag]
    if type(value) == 'table' and type(value.driver) == 'number'
        and (value.phase == 'brake' or value.phase == 'hold' or value.phase == 'reposition') then
        if previous and previous.command and previous.command.revision == value.revision then return end
        trafficStops[bag] = {
            command = value, changedAt = GetGameTimer(), secured = previous and previous.secured,
            keptDriver = previous and previous.keptDriver, keptVehicle = previous and previous.keptVehicle
        }
    elseif previous then
        previous.command, previous.changedAt = nil, GetGameTimer()
    end
end)

local function maintainTrafficStop(bag, entry, now)
    local vehicle = GetEntityFromStateBagName(bag)
    if vehicle == 0 or not DoesEntityExist(vehicle) or GetEntityType(vehicle) ~= 2 then
        entry.lastSeen = entry.lastSeen or now
        if now - entry.lastSeen < 12000 then return true end
        releaseTrafficEntities(entry)
        return false
    end
    entry.lastSeen = nil
    local vehicleOwned = hasControl(vehicle)
    local stop = entry.command
    if not stop then
        if vehicleOwned then releaseTrafficVehicle(vehicle) end
        releaseTrafficEntities(entry)
        return not vehicleOwned and now - entry.changedAt < 3000
    end
    local driver = vehicleDriver(vehicle)
    if driver ~= 0 and (IsPedAPlayer(driver) or driver ~= netEntity(stop.driver)) then
        if vehicleOwned and entry.secured then releaseTrafficVehicle(vehicle); entry.secured = false end
        releaseTrafficEntities(entry)
        return true
    end
    if driver == 0 and stop.phase ~= 'hold' then return true end
    if vehicleOwned and not entry.vehicleOwned and not entry.keptVehicle then
        entry.keptVehicle = keepTrafficEntity(vehicle)
    end
    entry.vehicleOwned = vehicleOwned
    local driverOwned = driver ~= 0 and hasControl(driver)
    if driverOwned and not entry.driverOwned then
        if not entry.keptDriver then entry.keptDriver = keepTrafficEntity(driver) end
        SetBlockingOfNonTemporaryEvents(driver, true)
        restrained[driver] = stop.driver
    end
    entry.driverOwned = driverOwned
    local speed = GetEntitySpeed(vehicle)
    local reached = stop.phase == 'brake'
    if stop.phase == 'reposition' then
        if vehicleOwned and not entry.unbraked then releaseTrafficVehicle(vehicle); entry.secured = false end
        entry.unbraked = vehicleOwned
        local position = stop.destination
        if type(position) == 'table' and type(position.x) == 'number' and type(position.y) == 'number'
            and type(position.z) == 'number' and type(position.heading) == 'number' then
            reached = #(GetEntityCoords(vehicle) - vector3(position.x, position.y, position.z)) < 5
            if driverOwned and not entry.parked then
                ClearPedTasks(driver)
                TaskVehiclePark(driver, vehicle, position.x, position.y, position.z, position.heading, 1, 12.0, false)
            end
        end
        entry.parked = driverOwned
    elseif vehicleOwned then
        if driverOwned and now >= (entry.nextDriverBrake or 0) then
            -- Refresh the brake task while the driver is assigned to this stop.
            TaskVehicleTempAction(driver, vehicle, 27, 4000)
            entry.nextDriverBrake = now + 2200
        end
        if not driverOwned then entry.nextDriverBrake = nil end
        if speed < 0.6 then
            SetVehicleForwardSpeed(vehicle, 0.0)
            SetVehicleHandbrake(vehicle, true)
            FreezeEntityPosition(vehicle, true)
            entry.secured = true
        elseif now - entry.changedAt > 1300 and now >= (entry.nextBrake or 0) then
            BringVehicleToHalt(vehicle, 4.0, 1, false)
            entry.nextBrake = now + 800
        end
    else
        entry.nextDriverBrake = nil
    end
    if vehicleOwned and driver ~= 0 and reached and speed < 0.6 then
        entry.stationarySince = entry.stationarySince or now
        if now - entry.stationarySince >= 700 and now >= (entry.nextConfirmation or 0) then
            TriggerServerEvent('fivepd:lua:trafficStopped', stop.driver, net(vehicle), stop.revision)
            entry.nextConfirmation = now + 1200
        end
    else
        entry.stationarySince = nil
    end
    return true
end

CreateThread(function()
    while true do
        Wait(next(trafficStops) and 150 or 450)
        local now = GetGameTimer()
        for bag, entry in pairs(trafficStops) do
            if not maintainTrafficStop(bag, entry, now) then trafficStops[bag] = nil end
        end
    end
end)

local function entityTask(value)
    CreateThread(function()
        local kind = value.action == 'repair' and 2 or 1
        local entity = waitEntity(value.net, kind, 1200)
        if entity == 0 then return end
        if kind == 2 then
            if NetworkHasControlOfEntity(entity) then SetVehicleFixed(entity) end
        else
            taskPed(entity, value.action, value.extra)
        end
    end)
end

local function ownedBag(key, kind, applySetup)
    AddStateBagChangeHandler(key, nil, function(bag, _, value)
        if value == nil then return end
        CreateThread(function()
            local deadline = GetGameTimer() + 12000
            repeat
                Wait(100)
                local entity = GetEntityFromStateBagName(bag)
                if entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == kind
                    and NetworkHasControlOfEntity(entity) then
                    local state = Entity(entity).state
                    local setup = state[key]
                    if setup == nil then return end
                    if applySetup(entity, setup) then
                        if NetworkHasControlOfEntity(entity) then state:set(key, nil, true) end
                        return
                    end
                end
            until GetGameTimer() >= deadline
        end)
    end)
end

ownedBag('fivepd:vehicleSetup', 2, function(vehicle, data)
    if type(data) ~= 'table' then return true end
    if not HasCollisionLoadedAroundEntity(vehicle) then return false end
    local livery = tonumber(data.livery)
    if livery and livery >= 0 and livery < GetVehicleLiveryCount(vehicle) then SetVehicleLivery(vehicle, livery) end
    for _, extra in ipairs(type(data.extras) == 'table' and data.extras or {}) do
        if type(extra) == 'number' and DoesExtraExist(vehicle, extra) then SetVehicleExtra(vehicle, extra, false) end
    end
    return true
end)

ownedBag('fivepd:propSetup', 3, function(object, heading)
    if type(heading) ~= 'number' then return true end
    if not HasCollisionLoadedAroundEntity(object) then return false end
    SetEntityHeading(object, heading)
    PlaceObjectOnGroundProperly(object)
    FreezeEntityPosition(object, true)
    return true
end)

ownedBag('fivepd:pedSetup', 1, function(ped, data)
    if type(data) ~= 'table' or IsPedAPlayer(ped) or IsEntityDead(ped) then return true end
    local role = data.role
    SetBlockingOfNonTemporaryEvents(ped, true)
    if role == 'drive' or role == 'respond' or role == 'fly' then
        local vehicle = netEntity(data.vehicle)
        if vehicle == 0 or not IsEntityAVehicle(vehicle) or not HasCollisionLoadedAroundEntity(vehicle)
            or #(GetEntityCoords(vehicle) - GetEntityCoords(ped)) > 15 then return false end
        if GetPedInVehicleSeat(vehicle, -1) ~= ped then
            if not IsVehicleSeatFree(vehicle, -1, false) then return false end
            SetPedIntoVehicle(ped, vehicle, -1)
            if GetPedInVehicleSeat(vehicle, -1) ~= ped then return false end
        end
        if role == 'drive' then
            TaskVehicleDriveWander(ped, vehicle, 4.0, 786603)
        elseif type(data.x) == 'number' and type(data.y) == 'number' and type(data.z) == 'number' then
            if role == 'fly' then
                TaskHeliMission(ped, vehicle, 0, 0, data.x, data.y, data.z + 24, 4, 22.0, 18.0, -1.0, 35, 18, -1.0, 0)
            else
                TaskVehicleDriveToCoordLongrange(ped, vehicle, data.x, data.y, data.z, 18.0, 786603, 9.0)
            end
        end
    elseif role == 'hostile' or role == 'flee' then
        local officer = netEntity(data.officer)
        if officer == 0 or not IsPedAPlayer(officer) then return false end
        if role == 'hostile' then
            GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 90, false, true)
            TaskCombatPed(ped, officer, 0, 16)
        else
            TaskSmartFleePed(ped, officer, 150.0, 20000, false, false)
        end
    elseif role == 'cower' then
        TaskCower(ped, 120000)
    elseif role == 'unconscious' then
        SetPedToRagdoll(ped, 35000, 35000, 0, false, false, false)
    elseif role == 'argue' then
        TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_HANG_OUT_STREET', 0, true)
    else
        TaskStandStill(ped, 120000)
    end
    return true
end)

AddStateBagChangeHandler('fivepd:cuffed', nil, function(bag, _, value)
    local entity = GetEntityFromStateBagName(bag)
    if entity ~= 0 and IsEntityAPed(entity) and not IsPedAPlayer(entity) then
        SetEnableHandcuffs(entity, value == true)
    end
end)

function pd.event(event, value)
    if event == 'call' then updateCall(value)
    elseif event == 'target' then target, cuffs, stoppedVehicle, positioning = value or nil, false, nil, false
    elseif event == 'trafficStopped' and value == stoppedVehicle then pd.notice('Fahrzeug steht. NPC-Menü: X.')
    elseif event == 'zones' then updateZones(value)
    elseif event == 'entityTask' and type(value) == 'table' then entityTask(value)
    elseif event == 'route' then waypoint(value)
    elseif event == 'extinguish' then StopFireInRange(value.x, value.y, value.z, 15.0)
    elseif event == 'backup' then backups[value.backupID] = value; pd.notice(('Verstärkung Code %d · %s · Z'):format(value.code, value.caller))
    elseif event == 'removeBackup' then backups[value] = nil
    elseif event == 'duty' then
        state.duty, state.receive = value, value
        if not value then
            target, engine, cuffs, stoppedVehicle, alpr, positioning = nil, false, false, nil, false, false
            clearSelected()
            stopCruise()
            updateCall(false)
            backups = {}
        end
    end
end

function pd.configured()
    if showStations == nil then showStations = state.stationBlips; updateStations() end
    updateZones(state.zones)
end

function pd.cleanup()
    callBlipClear()
    clearSelected()
    updateZones({})
    showStations = false
    updateStations()
    stopCruise()
    for bag, entry in pairs(trafficStops) do
        local vehicle = GetEntityFromStateBagName(bag)
        if vehicle ~= 0 and DoesEntityExist(vehicle) and hasControl(vehicle) then
            releaseTrafficVehicle(vehicle)
        end
        releaseTrafficEntities(entry)
    end
    for ped, netId in pairs(restrained) do
        if netEntity(netId) == ped then taskPed(ped, 'release') end
    end
end

local function acceptCall()
    if state.call and state.call.status == 'Pending' then pd.run('acceptCall'); return end
    local nearest, distance
    local origin = GetEntityCoords(PlayerPedId())
    for id, entry in pairs(backups) do
        local range = #(vector3(entry.x, entry.y, entry.z) - origin)
        if not distance or range < distance then distance, nearest = range, id end
    end
    if nearest then pd.run('acceptBackup', { backupID = nearest }) end
end
pd.command('fivepd_accept_call', 'FivePD: Einsatz annehmen', 'Y', acceptCall)

local function backupMenu(back)
    local buttons = {}
    for _, code in ipairs({ 1, 2, 3, 99 }) do
        buttons[#buttons + 1] = { 'Code ' .. code, apply('callPlayerBackup', { code = code }) }
    end
    buttons[#buttons + 1] = { 'Eigenen Hilferuf beenden', apply('cancelBackup') }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Verstärkung', buttons)
end

local dispatch
dispatch = function()
    local buttons = {}
    local call = state.call
    if not state.duty then
        buttons[1] = { 'In den Dienst gehen', apply('duty') }
    else
        if call and call.status == 'Pending' then
            buttons[#buttons + 1] = { 'Einsatz annehmen', closeAnd(acceptCall) }
            buttons[#buttons + 1] = { 'Einsatz ablehnen', apply('finishCall') }
        elseif call then
            buttons[#buttons + 1] = { 'Einsatzort markieren', closeAnd(function() waypoint(call) end) }
            buttons[#buttons + 1] = { 'Einsatz abschließen', apply('finishCall') }
        else
            buttons[#buttons + 1] = { 'Einsatz anfragen', apply('requestCall') }
        end
        buttons[#buttons + 1] = { state.receive and 'Automatische Einsätze ausschalten' or 'Automatische Einsätze einschalten',
            closeAnd(function() pd.run('receive', {}, function(data) state.receive = data.receive end) end) }
        buttons[#buttons + 1] = { 'Verstärkung anfordern', function() backupMenu(dispatch) end }
        for id, entry in pairs(backups) do
            buttons[#buttons + 1] = { ('Code %d · %s'):format(entry.code, entry.caller), apply('acceptBackup', { backupID = id }) }
        end
    end
    pd.panel('Dispatch', buttons, call and ('%s · Code %d\n%s'):format(call.name, call.responseCode, call.description))
end
pd.command('fivepd_dispatch', 'FivePD: Dispatch', 'Z', dispatch)
pd.command('fivepd_dispatch_alt', 'FivePD: Dispatch (Alternative)', 'F4', dispatch)

local function fleetMenu(back)
    local buttons = {}
    for _, entry in ipairs(state.vehicles or {}) do
        buttons[#buttons + 1] = { entry.name, closeAnd(function()
            pd.run('spawn', { id = entry.id }, function(data)
                CreateThread(function()
                    local vehicle = waitEntity(data.net, 2, 6000)
                    if vehicle == 0 then pd.notice('Der Streifenwagen ist noch nicht verfügbar.'); return end
                    patrolVehicle = vehicle
                    local ped = PlayerPedId()
                    local deadline = GetGameTimer() + 2000
                    while DoesEntityExist(vehicle) and not HasCollisionLoadedAroundEntity(vehicle) and GetGameTimer() < deadline do Wait(50) end
                    if netEntity(data.net) == vehicle and HasCollisionLoadedAroundEntity(vehicle)
                        and IsVehicleSeatFree(vehicle, -1, false) and not IsEntityDead(ped)
                        and #(GetEntityCoords(vehicle) - GetEntityCoords(ped)) < 14 then
                        SetPedIntoVehicle(ped, vehicle, -1)
                    end
                end)
            end)
        end) }
    end
    if #buttons == 0 then buttons[1] = { 'Keine Fahrzeuge für deinen Rang.' } end
    if back then buttons[#buttons + 1] = { 'Zurück', back } end
    pd.panel('Streifenfahrzeuge', buttons)
end
pd.command('fivepd_vehicles', 'FivePD: Streifenfahrzeuge', 'F10', function() pd.refresh(fleetMenu) end)

local function loadoutMenu(back)
    local buttons = {}
    for _, name in ipairs(state.loadouts or {}) do
        buttons[#buttons + 1] = { name, closeAnd(function()
            pd.run('loadout', { name = name }, function(data)
                local ped = PlayerPedId()
                if IsEntityDead(ped) then return end
                for _, item in ipairs(data.weapons or {}) do
                    local weapon = joaat(item.weapon)
                    GiveWeaponToPed(ped, weapon, tonumber(item.ammo) or 0, false, false)
                    for _, component in ipairs(item.components or {}) do GiveWeaponComponentToPed(ped, weapon, joaat(component)) end
                end
                pd.notice(name .. ' ausgeteilt.')
            end)
        end) }
    end
    if #buttons == 0 then buttons[1] = { 'Keine Ausrüstung für deinen Rang.' } end
    if back then buttons[#buttons + 1] = { 'Zurück', back } end
    pd.panel('Ausrüstung', buttons)
end
pd.command('fivepd_loadouts', 'FivePD: Ausrüstung', nil, function() pd.refresh(loadoutMenu) end)

local function objectMenu(back)
    local buttons = {}
    for i, object in ipairs(state.scene.objects or {}) do
        buttons[#buttons + 1] = { object.name, apply('placeObject', { id = i }) }
    end
    buttons[#buttons + 1] = { 'Eigene Objekte entfernen', apply('clearObjects') }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Absperrungen', buttons)
end

local function zoneMenu(back)
    local buttons, limits = {}, state.scene.speedzone
    for _, speed in ipairs(limits.speed) do
        buttons[#buttons + 1] = { speed .. ' km/h', function()
            local radii = {}
            for _, radius in ipairs(limits.radius) do
                radii[#radii + 1] = { radius .. ' m Radius', apply('zone', { speed = speed, radius = radius }) }
            end
            radii[#radii + 1] = { 'Zurück', function() zoneMenu(back) end }
            pd.panel('Geschwindigkeitszone', radii)
        end }
    end
    buttons[#buttons + 1] = { 'Eigene Zone entfernen', apply('zone', { remove = true }) }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Geschwindigkeitszone', buttons)
end

local serviceLabels = { 'Rettungswagen', 'Abschleppdienst', 'Gefangenentransport', 'Feuerwehr',
    'Leichentransport', 'Luftrettung', 'Tierkontrolle', 'Mechaniker', 'Taxi' }

function pd.serviceBody(service)
    local id = tonumber(service)
    local body = { service = id }
    if id == 1 or id == 7 then body.vehicle = net(nearbyVehicle(24, false)) end
    if id == 0 or id == 4 or id == 5 or id == 6 or id == 8 then
        body.net = net(nearestPed(15, id ~= 8, id == 4, id == 6))
    end
    if id and id ~= 5 then
        local point = GetOffsetFromEntityInWorldCoords(PlayerPedId(), 0.0, -65.0, 0.0)
        local found, position, heading = GetClosestVehicleNodeWithHeading(point.x, point.y, point.z, 1, 3.0, 0)
        if found then body.road = { x = position.x, y = position.y, z = position.z, heading = heading } end
    end
    return body
end

local function serviceMenu(back)
    local buttons = {}
    for i, label in ipairs(serviceLabels) do
        buttons[#buttons + 1] = { label, closeAnd(function() pd.run('callService', pd.serviceBody(i - 1), function(data) pd.notice(data.message) end) end) }
    end
    buttons[#buttons + 1] = { 'Hilfsdienst beenden', apply('cancelService') }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Hilfsdienste', buttons)
end

local function stationMenu(back)
    local buttons = {}
    for i, point in ipairs(state.stations or {}) do
        buttons[#buttons + 1] = { point.name, function()
            local options = { { 'Route setzen', closeAnd(function() waypoint(point) end) } }
            if state.flags.teleport then
                options[#options + 1] = { 'Zur Station wechseln', closeAnd(function()
                    pd.run('teleport', { id = i }, function(destination)
                        SetEntityCoords(PlayerPedId(), destination.x, destination.y, destination.z, false, false, false, false)
                    end)
                end) }
            end
            options[#options + 1] = { 'Zurück', function() stationMenu(back) end }
            pd.panel(point.name, options)
        end }
    end
    buttons[#buttons + 1] = { showStations and 'Stationssymbole ausblenden' or 'Stationssymbole anzeigen', function()
        showStations = not showStations
        updateStations()
        stationMenu(back)
    end }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Stationen', buttons)
end

local patrol
patrol = function()
    local buttons, flags = {}, state.flags or {}
    if flags.dutyToggle or state.duty then buttons[#buttons + 1] = { state.duty and 'Dienst beenden' or 'In den Dienst gehen', apply('duty') } end
    buttons[#buttons + 1] = { 'Classic-MDT', pd.mdt }
    buttons[#buttons + 1] = { 'Dispatch', dispatch }
    buttons[#buttons + 1] = { 'Stationen', function() stationMenu(patrol) end }
    if state.duty then
        if flags.spawnVehicle then buttons[#buttons + 1] = { 'Streifenfahrzeug', function() fleetMenu(patrol) end } end
        if flags.getLoadout then buttons[#buttons + 1] = { 'Ausrüstung', function() loadoutMenu(patrol) end } end
        if flags.objectPlacement then buttons[#buttons + 1] = { 'Absperrungen', function() objectMenu(patrol) end } end
        if flags.speedzonePlacement then buttons[#buttons + 1] = { 'Geschwindigkeitszone', function() zoneMenu(patrol) end } end
        if flags.refillHealth then buttons[#buttons + 1] = { 'Gesundheit und Schutz auffüllen', closeAnd(function()
            pd.run('refill', {}, function()
                local ped = PlayerPedId()
                if not IsEntityDead(ped) then SetEntityHealth(ped, GetEntityMaxHealth(ped)); SetPedArmour(ped, 100) end
            end)
        end) } end
        if flags.keepEngineRunning then buttons[#buttons + 1] = { engine and 'Motor im Stand ausschalten' or 'Motor im Stand anlassen',
            closeAnd(function() engine = not engine end) } end
        buttons[#buttons + 1] = { 'Kennzeichen prüfen', closeAnd(plate) }
        buttons[#buttons + 1] = { 'Hilfsdienste', function() serviceMenu(patrol) end }
        buttons[#buttons + 1] = { 'Route zur Übergabestelle', closeAnd(nearestJail) }
    end
    pd.panel('FivePD Streife', buttons, state.duty and 'Im Dienst' or 'Außer Dienst')
end
pd.command('fivepd_patrol', 'FivePD: Streifenmenü', 'F11', function() pd.refresh(patrol) end)
pd.command('fivepd_patrol_alt', 'FivePD: Streifenmenü (Alternative)', 'F6', function() pd.refresh(patrol) end)

local function sceneMenu()
    local flags = state.flags or {}
    pd.panel('Einsatzstelle', {
        { 'Kennzeichen prüfen', closeAnd(plate) },
        { 'Hilfsdienste', function() serviceMenu(sceneMenu) end },
        { 'Absperrungen', flags.objectPlacement and function() objectMenu(sceneMenu) end },
        { 'Nagelband platzieren / aufnehmen', flags.objectPlacement and apply('spike') },
        { 'Geschwindigkeitszone', flags.speedzonePlacement and function() zoneMenu(sceneMenu) end }
    })
end
pd.command('fivepd_scene', 'FivePD: Einsatzstelle und Hilfsdienste', 'G', sceneMenu)

pd.command('fdp', 'FivePD: NPC entfernen', nil, function()
    pd.run('removePed', { net = net(nearestPed(8, true)) })
end)
pd.command('fdv', 'FivePD: Fahrzeug entfernen', nil, function()
    pd.run('removeVehicle', { net = net(nearbyVehicle(10, false)) })
end)
pd.command('fdo', 'FivePD: Eigenes Objekt entfernen', nil, function()
    local position = GetEntityCoords(PlayerPedId())
    local nearest, radius = 0, 10
    for _, object in ipairs(GetGamePool('CObject')) do
        if NetworkGetEntityIsNetworked(object) and Entity(object).state['fivepd:sceneObject'] then
            local distance = #(position - GetEntityCoords(object))
            if distance < radius then nearest, radius = object, distance end
        end
    end
    pd.run('removeObject', { net = net(nearest) })
end)

local function checkSpikes()
    local player = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(player, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= player or GetEntitySpeed(vehicle) < 2
        or not NetworkHasControlOfEntity(vehicle) or not IsThisModelACar(GetEntityModel(vehicle)) then return end
    local position = GetEntityCoords(vehicle)
    for bag, added in pairs(strips) do
        local strip = GetEntityFromStateBagName(bag)
        if strip == 0 then
            if GetGameTimer() - added > 10000 then strips[bag] = nil end
        elseif GetEntityModel(strip) == joaat('p_ld_stinger_s') and Entity(strip).state['fivepd:spikes'] == true then
            local center = GetEntityCoords(strip)
            if #(position - center) < 4 then
                for wheel, bone in pairs({ [0] = 'wheel_lf', [1] = 'wheel_rf', [4] = 'wheel_lr', [5] = 'wheel_rr' }) do
                    local index = GetEntityBoneIndexByName(vehicle, bone)
                    if index ~= -1 and #(GetWorldPositionOfEntityBone(vehicle, index) - center) < 2.0
                        and not IsVehicleTyreBurst(vehicle, wheel, false) then SetVehicleTyreBurst(vehicle, wheel, false, 1000.0) end
                end
            end
        end
    end
end

AddStateBagChangeHandler('fivepd:spikes', nil, function(bag, _, active)
    strips[bag] = active == true and GetGameTimer() or nil
end)

CreateThread(function()
    while true do
        Wait(150)
        checkSpikes()
    end
end)

CreateThread(function()
    while true do
        local delay = 400
        if target and cuffs then
            local coords = GetEntityCoords(PlayerPedId())
            for _, point in ipairs(state.jails or {}) do
                if #(coords - vector3(point.x, point.y, point.z)) < 45 then
                    delay = 0
                    DrawMarker(1, point.x, point.y, point.z - 1, 0, 0, 0, 0, 0, 0, 3.0, 3.0, 0.3,
                        40, 100, 235, 160, false, false, 2, false, nil, nil, false)
                end
            end
        end
        Wait(delay)
    end
end)

CreateThread(function()
    while not NetworkIsSessionStarted() do Wait(300) end
    pd.refresh()
    local nextAlpr = 0
    while true do
        Wait(300)
        local ped = PlayerPedId()
        local vehicle = GetVehiclePedIsIn(ped, false)
        if selectedCar then
            if not DoesEntityExist(selectedCar) or vehicle == 0
                or #(GetEntityCoords(ped) - GetEntityCoords(selectedCar)) > 32 then
                clearSelected()
            elseif IsVehicleSirenOn(vehicle) then
                local selected = selectedCar
                clearSelected()
                stop(true, selected)
            end
        end
        if alpr and vehicle ~= 0 and not IsNuiFocused() and GetGameTimer() >= nextAlpr then
            nextAlpr = GetGameTimer() + 1800
            local candidate = nearbyVehicle(35, true)
            if candidate ~= 0 and candidate ~= lastAlpr then plate(candidate, true) end
            lastAlpr = candidate
        end
        if cruise and (vehicle ~= cruise.vehicle or IsEntityDead(ped) or GetPedInVehicleSeat(vehicle, -1) ~= ped
            or IsControlPressed(0, 72)) then stopCruise() end
        if engine and patrolVehicle and vehicle == 0 and DoesEntityExist(patrolVehicle)
            and NetworkHasControlOfEntity(patrolVehicle)
            and #(GetEntityCoords(ped) - GetEntityCoords(patrolVehicle)) < 10 then
            SetVehicleEngineOn(patrolVehicle, true, true, false)
        end
    end
end)
