local pd = FivePDClient
local state = pd.state
local stationBlips, zones, backups = {}, {}, {}
local strips = {}
local restrained = {}
local controlledPeds = {}
local trafficStops = {}
local callBlip, target, patrolVehicle, cruise, engine, cuffs, stoppedVehicle
local stopRequest
local parkingBlip, markedParkingVehicle
local selectedCar, selectedBlip, positioning, alpr, lastAlpr
local showStations
local previousWantedLimit

local function updateWantedProtection()
    if not state.duty then
        if previousWantedLimit ~= nil and GetMaxWantedLevel() == 0 then
            SetMaxWantedLevel(previousWantedLimit)
        end
        previousWantedLimit = nil
        return
    end
    local limit = GetMaxWantedLevel()
    if previousWantedLimit == nil then previousWantedLimit = limit end
    if limit ~= 0 then SetMaxWantedLevel(0) end
    local player = PlayerId()
    if GetPlayerWantedLevel(player) > 0 then ClearPlayerWantedLevel(player) end
end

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

local function nearestPed(radius, allowDead, onlyDead, onlyAnimals, onFoot)
    local player = PlayerPedId()
    local coords = GetEntityCoords(player)
    local nearest, best = 0, math.huge
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= player and not IsPedAPlayer(ped) and NetworkGetEntityIsNetworked(ped)
            and (allowDead or not IsEntityDead(ped)) and (not onlyDead or IsEntityDead(ped))
            and (not onlyAnimals or not IsPedHuman(ped))
            and (not onFoot or (GetVehiclePedIsIn(ped, false) == 0 and not Entity(ped).state['fivepd:pedControl'])) then
            local position = GetEntityCoords(ped)
            local distance = #(coords - position)
            if distance < radius then
                local score = distance
                if onFoot then
                    local offset = GetOffsetFromEntityGivenWorldCoords(player, position.x, position.y, position.z)
                    if offset.y < 0.25 then score = score + radius end
                end
                if score < best then nearest, best = ped, score end
            end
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
    if stopRequest or not state.duty or IsNuiFocused() or IsPauseMenuActive() or IsEntityDead(PlayerPedId()) then return end
    local own = GetVehiclePedIsIn(PlayerPedId(), false)
    if traffic and own == 0 or not traffic and own ~= 0 then return end
    if target then
        pd.notice('Beende die aktuelle Kontrolle im NPC-Menü.')
        return
    end
    local ped, vehicle
    if traffic then
        vehicle = car or nearbyVehicle(32, true)
        if vehicle ~= 0 then ped = vehicleDriver(vehicle) end
    else
        ped = nearestPed(7, false, false, false, true)
    end
    local id = ped and net(ped)
    if not id then
        pd.notice(traffic and 'Kein NPC-Fahrzeug für eine Verkehrskontrolle in Reichweite.'
            or 'Kein Passant zu Fuß in Reichweite.')
        return
    end
    local request = { traffic = traffic, net = id, vehicle = vehicle and net(vehicle), female = not IsPedMale(ped) }
    stopRequest = request
    pd.request('stop', request, function(reply)
        if stopRequest ~= request then return end
        stopRequest = nil
        if not reply.ok then pd.notice(reply.message); return end
        local data = reply.data
        target = data.net
        stoppedVehicle = data.vehicle
        pd.notice(traffic and (data.name .. ' wurde zum Anhalten aufgefordert.') or (data.name .. ' wurde angehalten. NPC-Menü: X.'))
        pd.actionEmote('stop', request, data)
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
    if duration >= 1000 then
        stop(false)
        return
    end
    local shift = IsControlPressed(0, 21)
    if (shift == true or shift == 1) and GetVehiclePedIsIn(PlayerPedId(), false) == 0 then
        pd.run('spike', {}, function(data) pd.notice(data.message) end)
    elseif target and cuffs and duration < 500 then
        local entity = netEntity(target)
        if entity ~= 0 and #(GetEntityCoords(entity) - GetEntityCoords(PlayerPedId())) < 5
            and GetVehiclePedIsIn(entity, false) == 0 and nearbyVehicle(8, false) ~= 0 then seatNpc() end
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
    local driver = vehicleDriver(car)
    pd.run('plate', { net = net(car), female = driver ~= 0 and not IsPedMale(driver) }, function(row)
        if not quiet or row.Flag ~= '–' or row.Insurance ~= 0 or row.Registration ~= 0 then
            pd.notice(labelVehicle(row, car))
        end
        if not quiet then
            pd.emote(GetVehiclePedIsIn(PlayerPedId(), false) == 0 and 'checkId' or 'radio')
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

local npcMenu, nearestJail
local arrestApproach

local function stopArrestApproach(approach)
    if approach.walking and DoesEntityExist(approach.officer)
        and GetScriptTaskStatus(approach.officer, joaat('SCRIPT_TASK_FOLLOW_NAV_MESH_TO_COORD')) < 2 then
        ClearPedTasks(approach.officer)
    end
    approach.walking = false
end

local function approachForCuffs(approach)
    local officer, ped = approach.officer, approach.ped
    local first = GetEntityCoords(officer)
    local offset = GetOffsetFromEntityGivenWorldCoords(ped, first.x, first.y, first.z)
    local side = offset.x < 0 and -1.05 or 1.05
    local goAround = offset.y > -0.25
    local deadline = GetGameTimer() + 7800
    local destination

    while state.duty and target == approach.net and netEntity(approach.net) == ped and officer == PlayerPedId()
        and not IsEntityDead(officer) and not IsEntityDead(ped) and not IsPedRagdoll(officer)
        and not IsNuiFocused() and not IsPauseMenuActive() and GetVehiclePedIsIn(officer, false) == 0
        and GetVehiclePedIsIn(ped, false) == 0 and GetGameTimer() < deadline do
        local position = GetEntityCoords(officer)
        local behind = GetOffsetFromEntityInWorldCoords(ped, 0.0, -0.95, 0.0)
        local relative = GetOffsetFromEntityGivenWorldCoords(ped, position.x, position.y, position.z)
        if #(behind - position) < 0.5 and relative.y < -0.5 then
            stopArrestApproach(approach)
            SetEntityHeading(officer, GetEntityHeading(ped))
            return true
        end
        if #(GetEntityCoords(ped) - position) > 8 or math.abs(GetControlNormal(0, 30)) > 0.2
            or math.abs(GetControlNormal(0, 31)) > 0.2 then break end
        local edge = GetOffsetFromEntityInWorldCoords(ped, side, -0.45, 0.0)
        if relative.y < -0.55 or #(edge - position) < 0.5 then goAround = false end
        local goal = goAround and edge or behind
        if not destination or #(destination - goal) > 0.35 then
            destination = goal
            TaskFollowNavMeshToCoord(officer, goal.x, goal.y, goal.z, 1.15, 7800, 0.25, 32, GetEntityHeading(ped))
            approach.walking = true
        end
        Wait(75)
    end
    stopArrestApproach(approach)
    return false
end

local function changeCuffs()
    if arrestApproach then return end
    local ped, officer = netEntity(target), PlayerPedId()
    if ped == 0 or IsEntityDead(ped) then pd.notice('Der NPC ist nicht erreichbar.'); return end
    if GetVehiclePedIsIn(officer, false) ~= 0 or GetVehiclePedIsIn(ped, false) ~= 0 then
        pd.notice('Für Handschellen müssen beide zu Fuß sein.')
        return
    end
    local cuffed = not cuffs
    local approach = { officer = officer, ped = ped, net = target }
    arrestApproach = approach
    local function submit()
        pd.request('interact', { action = 'cuff', net = approach.net, cuffed = cuffed }, function(reply)
            arrestApproach = nil
            if not reply.ok then pd.notice(reply.message); return end
            if target == approach.net then
                cuffs = reply.data.cuffed
                if not reply.data.unchanged then pd.emote(cuffs and 'cuff' or 'uncuff') end
                pd.notice(reply.data.message)
            end
        end)
    end
    if not cuffed then submit(); return end
    pd.request('interact', { action = 'hold', net = approach.net }, function(reply)
        if not reply.ok then arrestApproach = nil; pd.notice(reply.message); return end
        CreateThread(function()
            if approachForCuffs(approach) then
                submit()
            else
                arrestApproach = nil
                if state.duty and target == approach.net then pd.notice('Die Position hinter dem NPC ist nicht erreichbar.') end
            end
        end)
    end)
end

local function questionMenu()
    local buttons = {}
    for category, group in ipairs(state.questions or {}) do
        for id, question in ipairs(group.questions) do
            buttons[#buttons + 1] = { question.question, apply('interact', { action = 'question', category = category, id = id }),
                section = group.title }
        end
    end
    buttons[#buttons + 1] = { 'Zurück', npcMenu }
    pd.panel('Fragen', buttons)
end

local function screeningMenu()
    pd.panel('Alkohol- und Drogentests', {
        { 'Alkoholtest', apply('interact', { action = 'breath' }) },
        { 'Drogentest', apply('interact', { action = 'drug' }) },
        { 'Zurück', npcMenu }
    })
end

npcMenu = function()
    if not target then pd.notice('Halte zuerst einen NPC an.'); return end
    local ped = netEntity(target)
    local inVehicle = ped ~= 0 and GetVehiclePedIsIn(ped, false) ~= 0
    local onFoot = ped ~= 0 and not inVehicle
    local hint = ped == 0 and 'NPC außerhalb der Sichtweite.'
        or (cuffs and 'Gefesselt' or 'In Kontrolle') .. (inVehicle and ' · im Fahrzeug' or ' · zu Fuß')
    pd.panel('NPC-Kontrolle', {
        { 'Ausweis prüfen', ped ~= 0 and closeAnd(askId), section = 'Überprüfen' },
        { 'Befragen', ped ~= 0 and questionMenu, section = 'Überprüfen' },
        { 'Durchsuchen', ped ~= 0 and apply('interact', { action = 'search' }), section = 'Überprüfen' },
        { 'Alkohol- und Drogentests', ped ~= 0 and screeningMenu, section = 'Überprüfen' },
        { cuffs and 'Handschellen lösen' or 'Handschellen anlegen', onFoot and closeAnd(changeCuffs), section = 'Maßnahmen' },
        { 'Aussteigen lassen', inVehicle and apply('interact', { action = 'exit' }), section = 'Maßnahmen' },
        { 'Folgen lassen', onFoot and apply('interact', { action = 'follow' }), section = 'Maßnahmen' },
        { 'Hier warten lassen', onFoot and apply('interact', { action = 'hold' }), section = 'Maßnahmen' },
        { 'Halteposition ändern', inVehicle and stoppedVehicle and closeAnd(adjustStop), section = 'Maßnahmen' },
        { 'In ein Fahrzeug setzen', onFoot and cuffs and closeAnd(seatNpc), section = 'Gewahrsam' },
        { 'Route zur Übergabestelle', cuffs and closeAnd(nearestJail), section = 'Gewahrsam' },
        { 'Kontrolle beenden', apply('release') }
    }, hint)
end
pd.command('fivepd_npc', 'FivePD: NPC-Kontrolle', 'X', npcMenu)

local function waypoint(point)
    SetNewWaypoint(point.x, point.y)
end

nearestJail = function()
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
    if parkingBlip then RemoveBlip(parkingBlip); parkingBlip = nil end
    markedParkingVehicle = nil
end

local function markParkingVehicle()
    local call = state.call
    local parking = call and call.status == 'Active' and call.parking
    local vehicle = parking and not parking.towed and netEntity(parking.vehicle) or 0
    if vehicle == markedParkingVehicle then return end
    if parkingBlip then RemoveBlip(parkingBlip); parkingBlip = nil end
    markedParkingVehicle = vehicle
    if vehicle ~= 0 and IsEntityAVehicle(vehicle) then
        parkingBlip = AddBlipForEntity(vehicle)
        SetBlipSprite(parkingBlip, 225)
        SetBlipColour(parkingBlip, 5)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentString('Falschparker')
        EndTextCommandSetBlipName(parkingBlip)
    end
end

local function updateCall(value)
    local previous = state.call
    state.call = value or nil
    callBlipClear()
    if not value then return end
    if value.status == 'Pending' then
        if not previous or previous.identifier ~= value.identifier then pd.notice(('Dispatch: %s · Y annehmen · Z öffnen'):format(value.name)) end
    elseif value.parking then
        if value.parking.vehicle and (not previous or not previous.parking or not previous.parking.vehicle) then
            pd.notice('Falschparker in der Nähe. Öffne G und wähle „Falschparker bearbeiten“.')
        end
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
    if action == 'release' then
        restrained[ped] = nil
        SetEnableHandcuffs(ped, false)
        SetPedKeepTask(ped, false)
        SetBlockingOfNonTemporaryEvents(ped, false)
        ClearPedTasks(ped)
        if vehicle ~= 0 and vehicleDriver(vehicle) == ped then
            if netEntity(extra) == vehicle and hasControl(vehicle) then releaseTrafficVehicle(vehicle) end
            TaskVehicleDriveWander(ped, vehicle, 15.0, 786603)
        end
    elseif action == 'medical' then
        if IsEntityDead(ped) then ResurrectPed(ped) end
        ClearPedTasks(ped)
        SetEntityHealth(ped, GetEntityMaxHealth(ped))
    elseif action == 'emote' then
        pd.npcEmote(ped, extra)
    end
end

AddStateBagChangeHandler('fivepd:pedControl', nil, function(bag, _, value)
    local entry = controlledPeds[bag]
    if type(value) == 'table' and type(value.revision) == 'number' then
        if entry and entry.command and entry.command.revision == value.revision then return end
        local holding = value.mode == 'hold' and entry and entry.command and entry.command.mode == 'hold' and entry.holding
        controlledPeds[bag] = {
            command = value, changedAt = GetGameTimer(), kept = entry and entry.kept,
            holding = holding, nextHold = holding and entry.nextHold, settleUntil = holding and entry.settleUntil
        }
    elseif entry then
        entry.command, entry.changedAt = nil, GetGameTimer()
    end
end)

local function releaseControlledPed(ped, entry)
    if DoesEntityExist(ped) and hasControl(ped) then taskPed(ped, 'release') end
    if entry.kept and DoesEntityExist(entry.kept) then SetEntityAsNoLongerNeeded(entry.kept) end
end

local function holdPed(ped, entry, now)
    if not entry.holding or now >= entry.nextHold or (now >= entry.settleUntil and GetEntitySpeed(ped) > 0.45) then
        if not entry.holding then ClearPedTasks(ped) end
        TaskStandStill(ped, 7500)
        SetPedKeepTask(ped, true)
        entry.holding, entry.nextHold, entry.settleUntil = true, now + 5000, now + 750
    end
end

local function seatControlledPed(ped, car, officer)
    if car == 0 or GetEntityType(car) ~= 2 or #(GetEntityCoords(car) - GetEntityCoords(ped)) > 12 then return false end
    local driver = vehicleDriver(car)
    if driver ~= 0 and IsPedAPlayer(driver) and driver ~= officer then return false end
    for seat = GetVehicleModelNumberOfSeats(GetEntityModel(car)) - 2, 0, -1 do
        local empty = IsVehicleSeatFree(car, seat, false)
        if empty == true or empty == 1 then
            TaskEnterVehicle(ped, car, 8000, seat, 1.0, 1, 0)
            SetPedKeepTask(ped, true)
            return true
        end
    end
    return false
end

local function updateControlledPed(bag, entry, now)
    local ped = GetEntityFromStateBagName(bag)
    if ped == 0 or not DoesEntityExist(ped) then
        entry.missingSince = entry.missingSince or now
        if now - entry.missingSince < 12000 then return true end
        if entry.kept and DoesEntityExist(entry.kept) then SetEntityAsNoLongerNeeded(entry.kept) end
        return false
    end
    entry.missingSince = nil
    if GetEntityType(ped) ~= 1 or IsPedAPlayer(ped) then return false end
    local cmd = entry.command
    if not hasControl(ped) then
        entry.applied, entry.holding, entry.started = nil, nil, nil
        return cmd ~= nil or now - entry.changedAt < 3000
    end
    if not cmd then releaseControlledPed(ped, entry); return false end
    if IsEntityDead(ped) then return true end
    if not entry.applied then
        SetBlockingOfNonTemporaryEvents(ped, true)
        SetEnableHandcuffs(ped, cmd.cuffed == true)
        entry.applied = true
    end

    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle ~= 0 then
        if cmd.mode == 'exit' and not entry.started then
            TaskLeaveVehicle(ped, vehicle, 0)
            entry.started = now
        end
        if cmd.mode == 'seat' then entry.seated = true end
        entry.holding = nil
        return true
    end
    if not entry.kept and not entry.retentionChecked then
        entry.kept = keepTrafficEntity(ped)
        entry.retentionChecked = true
    end
    if cmd.mode == 'follow' then
        local leader = netEntity(cmd.officer)
        if leader ~= 0 and IsPedAPlayer(leader) then
            if not entry.started or now - entry.started >= 2000
                and GetScriptTaskStatus(ped, joaat('SCRIPT_TASK_FOLLOW_TO_OFFSET_OF_ENTITY')) == 7 then
                TaskFollowToOffsetOfEntity(ped, leader, 0.0, -1.5, 0.0, 1.1, -1, 1.0, true)
                SetPedKeepTask(ped, true)
                entry.started, entry.holding = now, nil
            end
            return true
        end
        entry.started = nil
    elseif cmd.mode == 'seat' and not entry.seated and now - entry.changedAt < 8500 then
        if not entry.started and seatControlledPed(ped, netEntity(cmd.extra), netEntity(cmd.officer)) then entry.started = now end
        if entry.started then return true end
    end
    holdPed(ped, entry, now)
    return true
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
        Wait((next(trafficStops) or next(controlledPeds)) and 150 or 450)
        local now = GetGameTimer()
        for bag, entry in pairs(trafficStops) do
            if not maintainTrafficStop(bag, entry, now) then trafficStops[bag] = nil end
        end
        for bag, entry in pairs(controlledPeds) do
            if not updateControlledPed(bag, entry, now) then controlledPeds[bag] = nil end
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
        elseif value.action == 'seat' then
            -- A transport takes over only after the previous officer's custody has cleared.
            local car = waitEntity(value.extra, 2, 2000)
            local bag = 'entity:' .. value.net
            local deadline = GetGameTimer() + 1800
            while controlledPeds[bag] and GetGameTimer() < deadline do Wait(100) end
            if not controlledPeds[bag] and netEntity(value.net) == entity and hasControl(entity)
                and not IsPedAPlayer(entity) and not IsEntityDead(entity) and GetVehiclePedIsIn(entity, false) == 0 then
                seatControlledPed(entity, car)
            end
        elseif value.action == 'release' and Entity(entity).state['fivepd:pedControl'] then
            -- A delayed release must not interrupt a newer control order.
            return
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
                    and hasControl(entity) then
                    local state = Entity(entity).state
                    local setup = state[key]
                    if setup == nil then return end
                    if applySetup(entity, setup) then
                        if hasControl(entity) then state:set(key, nil, true) end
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
    if data.parked == true then
        SetVehicleOnGroundProperly(vehicle)
        SetVehicleDoorsLocked(vehicle, 2)
    end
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

local function responseDestination(data)
    if data.roadArrival then
        local found, position = GetClosestVehicleNode(data.x, data.y, data.z, 1, 3.0, 0)
        if (found == true or found == 1) and position
            and #(position - vector3(data.x, data.y, data.z)) < 45 then
            return position.x, position.y, position.z
        end
    end
    return data.x, data.y, data.z
end

ownedBag('fivepd:pedSetup', 1, function(ped, data)
    if type(data) ~= 'table' or IsPedAPlayer(ped) or IsEntityDead(ped) then return true end
    local role = data.role
    SetBlockingOfNonTemporaryEvents(ped, true)
    if role == 'prepareBackup' then
        local vehicle = netEntity(data.vehicle)
        if vehicle == 0 or not HasCollisionLoadedAroundEntity(vehicle)
            or #(GetEntityCoords(vehicle) - GetEntityCoords(ped)) > 15 then return false end
        local seat = data.seat
        if seat ~= -1 and seat ~= 0 then return true end
        local free = IsVehicleSeatFree(vehicle, seat, false)
        if free == true or free == 1 then SetPedIntoVehicle(ped, vehicle, seat) end
        return GetPedInVehicleSeat(vehicle, seat) == ped
    elseif role == 'drive' or role == 'respond' or role == 'fly' then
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
                local x, y, z = responseDestination(data)
                TaskVehicleDriveToCoordLongrange(ped, vehicle, x, y, z, 18.0, 786603, 9.0)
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

local responderExits = {}
local bodyApproaches = {}

local function confirmBodyApproach(ped, body, order)
    if type(order) ~= 'number' or bodyApproaches[ped] == order then return end
    local pedNet, bodyNet = net(ped), net(body)
    if not pedNet or not bodyNet then return end
    bodyApproaches[ped] = order
    CreateThread(function()
        local deadline, nearSince, nextReport = GetGameTimer() + 65000, nil, 0
        repeat
            if bodyApproaches[ped] ~= order or netEntity(pedNet) ~= ped or netEntity(bodyNet) ~= body
                or not hasControl(ped) or IsEntityDead(ped) or not IsEntityDead(body) then break end
            local now = GetGameTimer()
            if GetVehiclePedIsIn(ped, false) == 0 and #(GetEntityCoords(ped) - GetEntityCoords(body)) <= 2.5 then
                nearSince = nearSince or now
                if now - nearSince >= 350 and now >= nextReport then
                    TriggerServerEvent('fivepd:lua:coronerReached', pedNet, bodyNet, order)
                    nextReport = now + 1200
                end
            else
                nearSince = nil
            end
            Wait(200)
        until GetGameTimer() >= deadline
        if bodyApproaches[ped] == order then bodyApproaches[ped] = nil end
    end)
end

local function responderOnFoot(ped)
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 then return true end
    if not responderExits[ped] then
        local order = GetGameTimer()
        responderExits[ped] = order
        SetTimeout(1500, function()
            if responderExits[ped] == order then responderExits[ped] = nil end
        end)
        if vehicleDriver(vehicle) == ped and hasControl(vehicle) then
            SetVehicleSiren(vehicle, false)
            BringVehicleToHalt(vehicle, 4.0, 1, false)
        end
        if GetEntitySpeed(vehicle) < 1.5 then TaskLeaveVehicle(ped, vehicle, 0) end
    end
    return false
end

ownedBag('fivepd:pedResponse', 1, function(ped, data)
    if type(data) ~= 'table' or IsPedAPlayer(ped) or IsEntityDead(ped) then return true end
    local role = data.role
    if role == 'driveToScene' or role == 'board' or role == 'depart' then
        local vehicle = netEntity(data.vehicle)
        if vehicle == 0 or not IsEntityAVehicle(vehicle) or not HasCollisionLoadedAroundEntity(vehicle) then return false end
        if role == 'board' then
            if GetVehiclePedIsIn(ped, false) ~= vehicle and GetVehiclePedIsEntering(ped) ~= vehicle then
                local door = GetOffsetFromEntityInWorldCoords(vehicle, -1.5, 0.0, 0.0)
                if #(GetEntityCoords(ped) - door) > 8 then
                    TaskFollowNavMeshToCoord(ped, door.x, door.y, door.z, 1.8, 20000, 2.0, 0, 0.0)
                else
                    TaskEnterVehicle(ped, vehicle, 15000, -1, 1.5, 1, 0)
                end
            end
        elseif vehicleDriver(vehicle) ~= ped then
            return false
        elseif role == 'depart' then
            TaskVehicleDriveWander(ped, vehicle, 14.0, 786603)
        elseif type(data.x) == 'number' and type(data.y) == 'number' and type(data.z) == 'number' then
            if hasControl(vehicle) then SetVehicleSiren(vehicle, true) end
            local x, y, z = responseDestination(data)
            TaskVehicleDriveToCoordLongrange(ped, vehicle, x, y, z, 19.0, 786603, 13.0)
        end
        return true
    end

    local person = netEntity(data.target)
    if person == 0 or not IsEntityAPed(person) or not responderOnFoot(ped) then return false end
    if role == 'escortOfficer' and IsPedAPlayer(person) then
        TaskFollowToOffsetOfEntity(ped, person, tonumber(data.offset) or 2.0, -3.0, 0.0, 2.0, -1, 1.8, true)
    elseif role == 'assistCall' and not IsPedAPlayer(person) and not IsEntityDead(person) then
        GiveWeaponToPed(ped, joaat('WEAPON_PISTOL'), 90, false, true)
        TaskCombatPed(ped, person, 0, 16)
    elseif role == 'approachBody' and not IsPedAPlayer(person) and IsEntityDead(person) then
        local position = GetEntityCoords(person)
        local clearPath = #(GetEntityCoords(ped) - position) < 25 and HasEntityClearLosToEntity(ped, person, 17)
        if clearPath == true or clearPath == 1 then
            TaskGoStraightToCoord(ped, position.x, position.y, position.z, 1.35, 12000, GetEntityHeading(ped), 1.2)
        else
            local found, path = GetSafeCoordForPed(position.x, position.y, position.z, false, 8)
            if (found == true or found == 1) and path and #(path - position) <= 1.8 then position = path end
            TaskFollowNavMeshToCoord(ped, position.x, position.y, position.z, 1.6, 30000, 1.2, 4, 0.0)
        end
        SetPedKeepTask(ped, true)
        confirmBodyApproach(ped, person, data.order)
    elseif role == 'inspectBody' and not IsPedAPlayer(person) and IsEntityDead(person) then
        local dict = 'amb@medic@standing@tendtodead@base'
        if not HasAnimDictLoaded(dict) then
            RequestAnimDict(dict)
            return false
        end
        TaskPlayAnim(ped, dict, 'base', 4.0, -4.0, 2250, 0, 0.0, false, false, false)
    end
    return true
end)

function pd.event(event, value)
    if event == 'call' then updateCall(value)
    elseif event == 'target' then target, cuffs, stoppedVehicle, positioning, stopRequest = value or nil, false, nil, false, nil
    elseif event == 'trafficStopped' and value == stoppedVehicle then pd.notice('Fahrzeug steht. NPC-Menü: X.')
    elseif event == 'zones' then updateZones(value)
    elseif event == 'entityTask' and type(value) == 'table' then entityTask(value)
    elseif event == 'route' then waypoint(value)
    elseif event == 'extinguish' then StopFireInRange(value.x, value.y, value.z, 15.0)
    elseif event == 'backup' then backups[value.backupID] = value; pd.notice(('Verstärkung Code %d · %s · Z'):format(value.code, value.caller))
    elseif event == 'removeBackup' then backups[value] = nil
    elseif event == 'duty' then
        state.duty, state.receive = value, value
        updateWantedProtection()
        if not value then
            pd.stopOfficerEmote()
            stopRequest = nil
            target, engine, cuffs, stoppedVehicle, alpr, positioning = nil, false, false, nil, false, false
            clearSelected()
            stopCruise()
            updateCall(false)
            backups = {}
        end
    end
end

function pd.configured()
    updateWantedProtection()
    if showStations == nil then showStations = state.stationBlips; updateStations() end
    updateZones(state.zones)
end

function pd.cleanup()
    if arrestApproach then stopArrestApproach(arrestApproach) end
    state.duty = false
    updateWantedProtection()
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
    for bag, entry in pairs(controlledPeds) do
        local ped = GetEntityFromStateBagName(bag)
        releaseControlledPed(ped, entry)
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

local function responseRoad()
    local player = PlayerPedId()
    for _, offset in ipairs({ {0.0, -65.0}, {62.0, 0.0}, {-62.0, 0.0}, {0.0, 65.0} }) do
        local point = GetOffsetFromEntityInWorldCoords(player, offset[1], offset[2], 0.0)
        local found, position, heading = GetClosestVehicleNodeWithHeading(point.x, point.y, point.z, 1, 3.0, 0)
        if found == true or found == 1 then return { x = position.x, y = position.y, z = position.z, heading = heading } end
    end
end

local function parkingMenu(back)
    local call = state.call
    local parking = call and call.status == 'Active' and call.parking
    if not parking then pd.notice('Es gibt keinen aktiven Falschparker-Einsatz.'); return end
    local body = { callId = call.identifier, net = parking.vehicle }
    local hint = 'Gehe zum markierten Fahrzeug und prüfe das Kennzeichen.'
    if parking.towed then hint = 'Das Fahrzeug wurde abgeschleppt.'
    elseif parking.citationID then hint = 'Strafzettel ' .. parking.citationID .. ' ist im MDT gespeichert.'
    elseif parking.plate then hint = 'Kennzeichen ' .. parking.plate .. ' wurde geprüft.' end
    pd.panel('Falschparker', {
        { 'Kennzeichen prüfen', parking.vehicle and not parking.towed and apply('inspectParking', body), section = 'Fahrzeug' },
        { 'Strafzettel ausstellen', parking.plate and not parking.citationID and apply('citeParking', body), section = 'Maßnahmen' },
        { 'Abschleppdienst rufen', parking.citationID and not parking.towed and closeAnd(function()
            pd.run('towParking', { callId = call.identifier, net = parking.vehicle, road = responseRoad() }, function(data)
                pd.notice(data.message)
            end)
        end), section = 'Maßnahmen' },
        { 'Einsatz abschließen', parking.citationID and apply('finishCall', { callId = call.identifier }) },
        { 'Einsatz abbrechen', apply('finishCall', { callId = call.identifier, abandon = true }) },
        { 'Zurück', back }
    }, hint)
end

local function backupMenu(back)
    local buttons = {}
    buttons[#buttons + 1] = { 'KI-Verstärkung rufen', closeAnd(function()
        pd.run('callAiBackup', { road = responseRoad() }, function(data)
            pd.emote('radio')
            pd.notice(data.message)
        end)
    end), section = 'KI-Streifen' }
    buttons[#buttons + 1] = { 'KI-Verstärkung abbestellen', apply('cancelAiBackup'), section = 'KI-Streifen' }
    for _, code in ipairs({ 1, 2, 3, 99 }) do
        buttons[#buttons + 1] = { 'Code ' .. code, apply('callPlayerBackup', { code = code }), section = 'Verstärkung durch Spieler' }
    end
    buttons[#buttons + 1] = { 'Eigenen Hilferuf beenden', apply('cancelBackup'), section = 'Verstärkung durch Spieler' }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Verstärkung', buttons)
end

local dispatch
dispatch = function(back)
    local buttons = {}
    local call = state.call
    if not state.duty then
        buttons[1] = { 'In den Dienst gehen', apply('duty') }
    else
        if call and call.status == 'Pending' then
            buttons[#buttons + 1] = { 'Einsatz annehmen', closeAnd(acceptCall), section = 'Einsätze' }
            buttons[#buttons + 1] = { 'Einsatz ablehnen', apply('finishCall'), section = 'Einsätze' }
        elseif call then
            buttons[#buttons + 1] = { 'Einsatzort markieren', closeAnd(function() waypoint(call) end), section = 'Einsätze' }
            if call.parking then
                buttons[#buttons + 1] = { 'Falschparker bearbeiten', function()
                    parkingMenu(function() dispatch(back) end)
                end, section = 'Einsätze' }
            else
                buttons[#buttons + 1] = { 'Einsatz abschließen', apply('finishCall'), section = 'Einsätze' }
            end
        else
            buttons[#buttons + 1] = { 'Einsatz anfragen', apply('requestCall'), section = 'Einsätze' }
        end
        buttons[#buttons + 1] = { state.receive and 'Automatische Einsätze ausschalten' or 'Automatische Einsätze einschalten',
            closeAnd(function() pd.run('receive', {}, function(data) state.receive = data.receive end) end), section = 'Einsätze' }
        buttons[#buttons + 1] = { 'Verstärkung anfordern', function()
            backupMenu(function() dispatch(back) end)
        end, section = 'Verstärkung' }
        for id, entry in pairs(backups) do
            buttons[#buttons + 1] = { ('Code %d · %s'):format(entry.code, entry.caller), apply('acceptBackup', { backupID = id }),
                section = 'Eingehende Hilferufe' }
        end
    end
    if back then buttons[#buttons + 1] = { 'Zurück', back } end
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
            pd.panel('Radius der Geschwindigkeitszone', radii, ('Tempolimit %d km/h'):format(speed))
        end }
    end
    buttons[#buttons + 1] = { 'Eigene Zone entfernen', apply('zone', { remove = true }) }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Geschwindigkeitszone', buttons)
end

local serviceGroups = {
    { title = 'Medizin', { 0, 'Rettungswagen' }, { 5, 'Luftrettung' }, { 4, 'Gerichtsmediziner / Leichentransport' } },
    { title = 'Fahrzeuge', { 1, 'Abschleppdienst' }, { 7, 'Mechaniker' } },
    { title = 'Personentransport', { 2, 'Gefangenentransport' }, { 8, 'Taxi' } },
    { title = 'Einsatzstelle', { 3, 'Feuerwehr' }, { 6, 'Tierkontrolle' } }
}

function pd.serviceBody(service)
    local id = tonumber(service)
    local body = { service = id }
    if id == 1 or id == 7 then body.vehicle = net(nearbyVehicle(24, false)) end
    if id == 0 or id == 4 or id == 5 or id == 6 or id == 8 then
        body.net = net(nearestPed(15, id ~= 8, id == 4, id == 6))
    end
    if id and id ~= 5 then body.road = responseRoad() end
    return body
end

local function serviceMenu(back)
    local buttons = {}
    for _, group in ipairs(serviceGroups) do
        for _, service in ipairs(group) do
            buttons[#buttons + 1] = { service[2], closeAnd(function()
                pd.run('callService', pd.serviceBody(service[1]), function(data) pd.notice(data.message) end)
            end), section = group.title }
        end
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
    end, id = 'station-markers' }
    buttons[#buttons + 1] = { 'Zurück', back }
    pd.panel('Stationen', buttons)
end

local patrol, sceneMenu

local function equipmentMenu()
    local buttons, flags = {}, state.flags or {}
    if flags.spawnVehicle then
        buttons[#buttons + 1] = { 'Streifenfahrzeug auswählen', function() fleetMenu(equipmentMenu) end, section = 'Fahrzeug' }
    end
    if flags.keepEngineRunning then
        buttons[#buttons + 1] = { engine and 'Motor im Stand ausschalten' or 'Motor im Stand anlassen',
            closeAnd(function() engine = not engine end), section = 'Fahrzeug' }
    end
    if flags.getLoadout then
        buttons[#buttons + 1] = { 'Ausrüstung auswählen', function() loadoutMenu(equipmentMenu) end, section = 'Ausrüstung' }
    end
    if flags.refillHealth then
        buttons[#buttons + 1] = { 'Gesundheit und Schutz auffüllen', closeAnd(function()
            pd.run('refill', {}, function()
                local ped = PlayerPedId()
                if not IsEntityDead(ped) then SetEntityHealth(ped, GetEntityMaxHealth(ped)); SetPedArmour(ped, 100) end
            end)
        end), section = 'Ausrüstung' }
    end
    buttons[#buttons + 1] = { 'Zurück', patrol }
    pd.panel('Fahrzeug und Ausrüstung', buttons)
end

patrol = function()
    local buttons, flags = {}, state.flags or {}
    if flags.dutyToggle or state.duty then
        buttons[#buttons + 1] = { state.duty and 'Dienst beenden' or 'In den Dienst gehen', apply('duty'), section = 'Dienst' }
    end
    buttons[#buttons + 1] = { 'Classic-MDT', pd.mdt, section = 'Dienst' }
    buttons[#buttons + 1] = { 'Stationen', function() stationMenu(patrol) end, section = 'Dienst' }
    buttons[#buttons + 1] = { 'Dispatch', function() dispatch(patrol) end, section = 'Streife' }
    if state.duty then
        buttons[#buttons + 1] = { 'Einsatzstelle', function() sceneMenu(patrol) end, section = 'Streife' }
        if flags.spawnVehicle or flags.getLoadout or flags.refillHealth or flags.keepEngineRunning then
            buttons[#buttons + 1] = { 'Fahrzeug und Ausrüstung', equipmentMenu, section = 'Streife' }
        end
    end
    pd.panel('FivePD Streife', buttons, state.duty and 'Im Dienst' or 'Außer Dienst')
end
pd.command('fivepd_patrol', 'FivePD: Streifenmenü', 'F11', function() pd.refresh(patrol) end)
pd.command('fivepd_patrol_alt', 'FivePD: Streifenmenü (Alternative)', 'F6', function() pd.refresh(patrol) end)

sceneMenu = function(back)
    local flags = state.flags or {}
    local function backToScene() sceneMenu(back) end
    local buttons = {
        { 'Kennzeichen prüfen', closeAnd(plate), section = 'Kontrolle' },
        { 'Hilfsdienste', function() serviceMenu(backToScene) end, section = 'Absicherung und Hilfe' },
        { 'Absperrungen', flags.objectPlacement and function() objectMenu(backToScene) end, section = 'Absicherung und Hilfe' },
        { 'Nagelband platzieren / aufnehmen', flags.objectPlacement and apply('spike'), section = 'Absicherung und Hilfe' },
        { 'Geschwindigkeitszone', flags.speedzonePlacement and function() zoneMenu(backToScene) end, section = 'Absicherung und Hilfe' }
    }
    if state.call and state.call.parking and state.call.status == 'Active' then
        table.insert(buttons, 2, { 'Falschparker bearbeiten', function() parkingMenu(backToScene) end, section = 'Kontrolle' })
    end
    if back then buttons[#buttons + 1] = { 'Zurück', back } end
    pd.panel('Einsatzstelle', buttons)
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
        if (state.call and state.call.parking) or parkingBlip then markParkingVehicle() end
        if state.duty then updateWantedProtection() end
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
