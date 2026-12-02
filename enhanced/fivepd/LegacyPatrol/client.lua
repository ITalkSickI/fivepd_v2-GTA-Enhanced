local resource = GetCurrentResourceName()
local ok, layout = pcall(json.decode, LoadResourceFile(resource, 'LegacyPatrol/layout.json') or '{}')
if not ok or type(layout) ~= 'table' then layout = {} end

local stationBlips, appliedRoles, appliedLooks, presentation = {}, {}, {}, {}
local roleErrors = {}
local showStations, firstSpawn = layout.stationBlips == true, true
local ignoredAmbientAi = false
local jail, park, cruise, keepEngine, lastKnown, lostBlip, licence

local function help(text)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function onServer(event, callback)
    RegisterNetEvent(event, function(...)
        if source ~= 65535 then return end
        callback(...)
    end)
end

local function loadedVehicle(net)
    if not net or net <= 0 or not NetworkDoesEntityExistWithNetworkId(net) then return 0 end
    local vehicle = NetToVeh(net)
    return vehicle ~= 0 and DoesEntityExist(vehicle) and vehicle or 0
end

local function displayedEntity(view)
    if not view or not NetworkDoesEntityExistWithNetworkId(view.Id) then return 0 end
    local entity = NetworkGetEntityFromNetworkId(view.Id)
    if entity == 0 or not DoesEntityExist(entity) or (GetEntityModel(entity) & 0xffffffff) ~= (view.Model & 0xffffffff) then return 0 end
    return entity
end

onServer('fivepd:legacy:presentation', function(payload)
    local valid, list = pcall(json.decode, payload)
    if not valid or type(list) ~= 'table' then return end
    local nextPresentation = {}
    for _, view in ipairs(list) do
        if type(view.Id) == 'number' and type(view.Model) == 'number' and view.Id > 0 then nextPresentation[view.Id] = view end
    end
    presentation = nextPresentation
end)

local function namedBlip(point, sprite, colour, name)
    local blip = AddBlipForCoord(point.x, point.y, point.z)
    SetBlipSprite(blip, sprite)
    SetBlipColour(blip, colour)
    SetBlipScale(blip, 0.8)
    SetBlipAsShortRange(blip, sprite == 60)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(name)
    EndTextCommandSetBlipName(blip)
    return blip
end

local function updateStations()
    for _, blip in ipairs(stationBlips) do RemoveBlip(blip) end
    stationBlips = {}
    if not showStations then return end
    for _, station in ipairs(type(layout.stations) == 'table' and layout.stations or {}) do
        if type(station) == 'table' and type(station.x) == 'number' and type(station.y) == 'number' and type(station.z) == 'number' then
            stationBlips[#stationBlips + 1] = namedBlip(station, 60, 38, station.name or 'FivePD station')
        end
        if #stationBlips >= 64 then break end
    end
end

AddEventHandler('playerSpawned', function()
    if not firstSpawn then return end
    firstSpawn = false
    local p = layout.spawnOnJoin
    if type(p) == 'table' and type(p.x) == 'number' and type(p.y) == 'number' and type(p.z) == 'number' then
        local ped = PlayerPedId()
        if DoesEntityExist(ped) and not IsPedInAnyVehicle(ped, false) then
            SetEntityCoords(ped, p.x, p.y, p.z, false, false, false, false)
            if type(p.heading) == 'number' then SetEntityHeading(ped, p.heading) end
        end
    end
end)

RegisterCommand('fivepd_legacy_station_blips', function()
    showStations = not showStations
    updateStations()
end, false)

onServer('fivepd:legacy:waypoint', function(x, y, z, isJail)
    SetNewWaypoint(x, y)
    if isJail then jail = vector3(x, y, z) end
end)

onServer('fivepd:legacy:clearJail', function() jail = nil end)

onServer('fivepd:legacy:licence', function(name, birth, status, expires)
    local function safe(text) return tostring(text):gsub('[%c~]', ' '):sub(1, 64) end
    licence = { name = safe(name), birth = safe(birth), status = safe(status), expiry = safe(expires), untilTime = GetGameTimer() + 8500 }
end)

local function cardText(value, x, y, scale)
    SetTextFont(0)
    SetTextScale(0.0, scale)
    SetTextColour(245, 248, 255, 255)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(value)
    EndTextCommandDisplayText(x, y)
end

onServer('fivepd:legacy:refill', function()
    local ped = PlayerPedId()
    if not IsEntityDead(ped) then SetEntityHealth(ped, GetEntityMaxHealth(ped)) end
end)

onServer('fivepd:legacy:keepEngine', function()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then return end
    if keepEngine == vehicle then keepEngine = nil; help('FivePD: Keep engine running off'); return end
    keepEngine = vehicle
    help('FivePD: Engine will stay on when you exit')
end)

onServer('fivepd:legacy:repair', function(net)
    local vehicle = loadedVehicle(net)
    if vehicle ~= 0 and NetworkHasControlOfEntity(vehicle) then
        SetVehicleFixed(vehicle)
        SetVehicleDeformationFixed(vehicle)
    end
end)

onServer('fivepd:legacy:beginPark', function(networkId)
    if park then return end
    local vehicle = loadedVehicle(networkId)
    if vehicle == 0 then return end
    local position = GetEntityCoords(vehicle)
    park = { id = networkId, origin = position, point = position, heading = GetEntityHeading(vehicle), expires = GetGameTimer() + 20000 }
end)

local function activeDriver()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped or not IsVehicleOnAllWheels(vehicle) then return 0 end
    return vehicle
end

local function onDuty()
    local duty = LocalPlayer.state['FivePD:DutyStatus']
    return duty == 1 or duty == 'OnDuty'
end

RegisterCommand('fivepd_legacy_cruise', function()
    if cruise then cruise = nil; help('FivePD: Cruise control off'); return end
    local vehicle = activeDriver()
    local speed = vehicle ~= 0 and GetEntitySpeed(vehicle) or 0
    if not onDuty() or speed < 3 or speed > 65 then return end
    cruise = { vehicle = vehicle, speed = speed }
    help('FivePD: Cruise control on')
end, false)
RegisterKeyMapping('fivepd_legacy_cruise', 'FivePD: Toggle cruise control', 'keyboard', 'K')

local function changeSpeed(delta)
    if cruise then
        cruise.speed = math.max(3, math.min(65, cruise.speed + delta))
        help(('FivePD: Cruise %.0f km/h'):format(cruise.speed * 3.6))
    end
end
RegisterCommand('fivepd_legacy_cruise_up', function() changeSpeed(1.39) end, false)
RegisterCommand('fivepd_legacy_cruise_down', function() changeSpeed(-1.39) end, false)
RegisterKeyMapping('fivepd_legacy_cruise_up', 'FivePD: Increase cruise speed', 'keyboard', 'ADD')
RegisterKeyMapping('fivepd_legacy_cruise_down', 'FivePD: Reduce cruise speed', 'keyboard', 'SUBTRACT')

local function applyRole(ped, role, id)
    if role == 'slowdriver' or role == 'response' or role == 'aircrew' or role == 'depart' then
        local vehicle = loadedVehicle(id)
        if vehicle == 0 or displayedEntity(presentation[id]) ~= vehicle or not NetworkHasControlOfEntity(vehicle) then return false end
        if GetPedInVehicleSeat(vehicle, -1) ~= ped then
            if not IsVehicleSeatFree(vehicle, -1) then return false end
            SetPedIntoVehicle(ped, vehicle, -1)
        end
        if role == 'slowdriver' or role == 'depart' then
            if IsThisModelAHeli(GetEntityModel(vehicle)) then
                local p = GetEntityCoords(vehicle) + GetEntityForwardVector(vehicle) * 150.0
                TaskHeliMission(ped, vehicle, 0, 0, p.x, p.y, p.z + 24, 4, 25.0, 15.0, -1.0, 30, 12, 0.0, 0)
            else
                TaskVehicleDriveWander(ped, vehicle, role == 'slowdriver' and 7.5 or 16.0, 786603)
            end
        else
            local vehicleView = presentation[id]
            local destination = vehicleView and vehicleView.Destination
            if type(destination) ~= 'table' or displayedEntity(vehicleView) ~= vehicle then return false end
            local x, y, z = destination[1], destination[2], destination[3]
            if not x or not y or not z then return false end
            if role == 'aircrew' then
                TaskHeliMission(ped, vehicle, 0, 0, x, y, z + 15, 4, 25.0, 12.0, -1.0, 30, 12, 0.0, 0)
            else
                SetVehicleOnGroundProperly(vehicle)
                TaskVehicleDriveToCoordLongrange(ped, vehicle, x, y, z, 17.0, 786603, 10.0)
            end
        end
    elseif role == 'armed' or role == 'flee' then
        if not NetworkDoesEntityExistWithNetworkId(id) then return false end
        local officer = NetToPed(id)
        if officer == 0 or not IsPedAPlayer(officer) or #(GetEntityCoords(officer) - GetEntityCoords(ped)) > 75 then return false end
        if role == 'armed' then
            GiveWeaponToPed(ped, GetHashKey('WEAPON_PISTOL'), 40, false, true)
            TaskCombatPed(ped, officer, 0, 16)
        else
            TaskSmartFleePed(ped, officer, 85.0, 45000, false, false)
        end
    elseif role == 'cower' then
        TaskCower(ped, 60000)
    elseif role == 'unconscious' then
        -- Use the same downed-NPC state that the FivePD medical services check.
        SetEntityHealth(ped, 0)
    elseif role == 'argue' then
        TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_HANG_OUT_STREET', 0, true)
        if type(PlayPedAmbientSpeechNative) == 'function' then PlayPedAmbientSpeechNative(ped, 'GENERIC_INSULT_HIGH', 'SPEECH_PARAMS_FORCE') end
    elseif role == 'witness' or role == 'loiter' then
        TaskStandStill(ped, 45000)
    else
        return false
    end
    SetPedKeepTask(ped, true)
    return true
end

local function applyActors()
    local found = {}
    for _, view in pairs(presentation) do
        local ped = type(view.Role) == 'string' and displayedEntity(view) or 0
        if ped ~= 0 and IsEntityAPed(ped) and not IsPedAPlayer(ped) and NetworkHasControlOfEntity(ped) then
            local state = Entity(ped).state
            if not state['FivePD:Ped:Stopped'] and not state['FivePD:Ped:Detained'] then
                local tag = view.Id .. ':' .. view.Role .. ':' .. view.Reference
                if appliedRoles[ped] == tag then found[ped] = tag
                elseif not IsEntityDead(ped) then
                    local applied, result = pcall(applyRole, ped, view.Role, view.Reference)
                    if applied and result then found[ped] = tag
                    elseif not applied and not roleErrors[view.Role] then
                        roleErrors[view.Role] = true
                        print(('FivePD: legacy role %s failed: %s'):format(view.Role, tostring(result)))
                    end
                end
            end
        end
    end
    appliedRoles = found
end

local function applyGarageCosmetics()
    local seen = {}
    for _, view in pairs(presentation) do
        local livery, extras, locked = view.Livery, view.Extras, view.Locked
        local hasLivery, hasLock = type(livery) == 'number', type(locked) == 'boolean'
        local vehicle = (hasLivery or hasLock) and displayedEntity(view) or 0
        if vehicle ~= 0 and IsEntityAVehicle(vehicle) and NetworkHasControlOfEntity(vehicle) then
                local token = ('%s:%s:%s:%s'):format(view.Id, tostring(livery), type(extras) == 'table' and table.concat(extras, ',') or '', tostring(locked))
                seen[vehicle] = token
                if token ~= appliedLooks[vehicle] then
                    if hasLivery and livery >= 0 and livery < GetVehicleLiveryCount(vehicle) then SetVehicleLivery(vehicle, livery) end
                    if type(extras) == 'table' then
                        local enabled = {}
                        for _, extra in ipairs(extras) do enabled[extra] = true end
                        for extra = 0, 20 do
                            if DoesExtraExist(vehicle, extra) then SetVehicleExtra(vehicle, extra, enabled[extra] and 0 or 1) end
                        end
                    end
                    if hasLock then SetVehicleDoorsLocked(vehicle, locked and 2 or 1) end
                end
        end
    end
    appliedLooks = seen
end

local function spikeCheck()
    local vehicle = activeDriver()
    if vehicle == 0 or GetEntitySpeed(vehicle) < 3 or not NetworkHasControlOfEntity(vehicle) or
        not IsThisModelACar(GetEntityModel(vehicle)) then return end
    local position = GetEntityCoords(vehicle)
    for _, view in pairs(presentation) do
        local object = view.Spike == true and displayedEntity(view) or 0
        if object ~= 0 and GetEntityType(object) == 3 and #(GetEntityCoords(object) - position) < 4 then
            local center = GetEntityCoords(object)
            for wheel, bone in pairs({[0]='wheel_lf', [1]='wheel_rf', [4]='wheel_lr', [5]='wheel_rr'}) do
                local index = GetEntityBoneIndexByName(vehicle, bone)
                if index ~= -1 and #(GetWorldPositionOfEntityBone(vehicle, index) - center) < 2.0 and
                    not IsVehicleTyreBurst(vehicle, wheel, false) then
                    SetVehicleTyreBurst(vehicle, wheel, false, 1000.0)
                end
            end
        end
    end
end

local function clearTracking()
    lastKnown = nil
    if lostBlip then RemoveBlip(lostBlip); lostBlip = nil end
end

onServer('fivepd:incident:onAssigned', function(payload)
    clearTracking()
    if type(payload) == 'string' then local parsed, result = pcall(json.decode, payload); payload = parsed and result or nil end
    if type(payload) == 'table' and type(payload.TrafficStopInvolvedVehicle) == 'number' and payload.TrafficStopInvolvedVehicle > 0 then
        lastKnown = { vehicle = payload.TrafficStopInvolvedVehicle }
    end
end)
onServer('fivepd:incident:onUnassigned', clearTracking)
onServer('fivepd:incident:onCompleted', clearTracking)

CreateThread(function()
    updateStations()
    while true do
        if layout.ignoreAmbientAi == true and not ignoredAmbientAi and NetworkIsPlayerActive(PlayerId()) then
            SetEveryoneIgnorePlayer(PlayerId(), true)
            ignoredAmbientAi = true
        end
        applyActors()
        applyGarageCosmetics()
        if lastKnown then
            local v = loadedVehicle(lastKnown.vehicle)
            if v ~= 0 then
                lastKnown.position = GetEntityCoords(v)
                if lostBlip then RemoveBlip(lostBlip); lostBlip = nil end
            elseif lastKnown.position and not lostBlip then
                lostBlip = namedBlip(lastKnown.position, 225, 47, 'FivePD - Last known vehicle location')
            end
        end
        Wait(650)
    end
end)

CreateThread(function()
    while true do spikeCheck(); Wait(150) end
end)

CreateThread(function()
    while true do
        if cruise then
            local vehicle = activeDriver()
            if not onDuty() or vehicle ~= cruise.vehicle or IsControlPressed(0, 72) or IsControlPressed(0, 76) or
                GetEntitySpeed(vehicle) < cruise.speed - 7 then
                cruise = nil
            elseif not IsControlPressed(0, 71) and NetworkHasControlOfEntity(vehicle) then
                SetVehicleForwardSpeed(vehicle, cruise.speed)
            end
        end
        if keepEngine and activeDriver() ~= keepEngine then
            if DoesEntityExist(keepEngine) and IsVehicleSeatFree(keepEngine, -1) and NetworkHasControlOfEntity(keepEngine) then
                SetVehicleEngineOn(keepEngine, true, true, false)
            end
            keepEngine = nil
        end

        if jail then
            local distance = #(GetEntityCoords(PlayerPedId()) - jail)
            if distance < 45 then
                DrawMarker(1, jail.x, jail.y, jail.z - 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 2.0, 0.75, 38, 125, 255, 145,
                    false, false, 2, false, nil, nil, false)
                if distance < 12 then help('FivePD: U - Hand over detainee') end
            end
        end
        if park then
            if GetGameTimer() >= park.expires or loadedVehicle(park.id) == 0 or IsControlJustPressed(0, 177) then
                park = nil
            else
                local offset = vector3(0, 0, 0)
                if IsControlJustPressed(0, 172) then offset = vector3(0, 0.9, 0) end
                if IsControlJustPressed(0, 173) then offset = vector3(0, -0.9, 0) end
                if IsControlJustPressed(0, 174) then offset = vector3(-0.9, 0, 0) end
                if IsControlJustPressed(0, 175) then offset = vector3(0.9, 0, 0) end
                if IsControlJustPressed(0, 44) then park.heading = (park.heading + 15.0) % 360.0 end
                if #(park.point + offset - park.origin) <= 19.0 then park.point = park.point + offset end
                local p = park.point
                DrawMarker(1, p.x, p.y, p.z - 0.82, 0.0, 0.0, 0.0, 0.0, 0.0, park.heading, 1.45, 2.6, 0.35,
                    55, 180, 255, 170, false, false, 2, false, nil, nil, false)
                help('FivePD: Arrows move, Q rotates, E confirms, Backspace cancels')
                if IsControlJustPressed(0, 38) then
                    TriggerServerEvent('fivepd:legacy:commitPark', p.x, p.y, p.z, park.heading)
                    park = nil
                end
            end
        end
        if licence then
            if GetGameTimer() >= licence.untilTime then licence = nil
            elseif not IsNuiFocused() then
                DrawRect(0.818, 0.235, 0.235, 0.158, 16, 29, 49, 224)
                cardText('FIVEPD  /  DRIVING LICENCE', 0.713, 0.168, 0.34)
                cardText(licence.name, 0.713, 0.197, 0.39)
                cardText('DOB: ' .. licence.birth, 0.713, 0.236, 0.32)
                cardText('Valid through: ' .. licence.expiry .. '   ' .. licence.status, 0.713, 0.266, 0.30)
            end
        end
        Wait((park or jail or cruise or keepEngine or licence) and 0 or 250)
    end
end)

AddEventHandler('onResourceStop', function(stopped)
    if stopped ~= resource then return end
    for _, blip in ipairs(stationBlips) do RemoveBlip(blip) end
    if ignoredAmbientAi then SetEveryoneIgnorePlayer(PlayerId(), false) end
    clearTracking()
end)
