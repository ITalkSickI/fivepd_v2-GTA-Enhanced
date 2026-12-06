local pd = FivePDClient
local upperBody = 16 | 32
local loop = 1
local tablet = { 'amb@code_human_in_bus_passenger_idles@female@tablet@base', 'base', -1, true }
local tabletModel = joaat('prop_cs_tablet')
local cuffIdle = { 'mp_arresting', 'idle', -1 }
local cuffReaction = { 'mp_arrest_paired', 'crook_p2_back_left', 1500 }
local gestures = 'gestures@m@standing@casual'
local emotes = {
    radio = { 'random@arrests', 'generic_radio_chatter', 1800, true },
    cuff = { 'mp_arrest_paired', 'cop_p2_back_left', 1500 },
    uncuff = { 'mp_arresting', 'a_uncuff', 1700 },
    search = { 'anim@gangops@facility@servers@bodysearch@', 'player_search', 2300 },
    inspect = { 'amb@code_human_police_investigate@idle_a', 'idle_a', 1800 },
    checkId = { 'amb@world_human_clipboard@male@base', 'base', 1800 },
    pickup = { 'pickup_object', 'pickup_low', 950 },
    putDown = { 'pickup_object', 'putdown_low', 950 },
    signalStop = { gestures, 'gesture_hand_down', 1000 },
    point = { gestures, 'gesture_point', 950 },
    talk = { gestures, 'gesture_what_soft', 1100 },
    nod = { gestures, 'gesture_nod_yes_soft', 950 },
    follow = { gestures, 'gesture_come_here_soft', 1050 },
    handover = { 'mp_common', 'givetake1_a', 1250 },
    showId = { 'mp_common', 'givetake1_b', 1250 },
    keyFob = { 'anim@mp_player_intmenu@key_fob@', 'fob_click', 1000 }
}
local interactions = {
    id = 'checkId', question = 'talk', search = 'search', breath = 'inspect', drug = 'inspect',
    exit = 'point', follow = 'follow', seat = 'point'
}
local actions = {
    requestCall = 'radio', acceptCall = 'radio', finishCall = 'radio', receive = 'radio',
    callPlayerBackup = 'radio', acceptBackup = 'radio', cancelBackup = 'radio',
    callAiBackup = 'radio', cancelAiBackup = 'radio',
    callService = 'radio', cancelService = 'radio', reposition = 'point',
    inspectParking = 'checkId', citeParking = 'checkId', towParking = 'radio',
    placeObject = 'putDown', clearObjects = 'pickup', removeObject = 'pickup', zone = 'radio',
    loadout = 'handover', jail = 'handover', spawn = 'keyFob', refill = 'checkId'
}

local officer, tabletEntity
local cuffedPeds = {}

local function enabled(value)
    return value == true or value == 1
end

local function canAnimate(ped)
    return enabled(DoesEntityExist(ped)) and not enabled(IsEntityDead(ped)) and not enabled(IsPedRagdoll(ped))
        and not enabled(IsPedSwimming(ped)) and not enabled(IsPedClimbing(ped)) and not enabled(IsPedFalling(ped))
end

local function play(ped, anim)
    if not enabled(HasAnimDictLoaded(anim[1])) then
        RequestAnimDict(anim[1])
        return false
    end
    local flags = anim[3] < 0 and (upperBody | loop) or upperBody
    TaskPlayAnim(ped, anim[1], anim[2], 4.0, -4.0, anim[3], flags, 0.0, false, false, false)
    return true
end

local function stop(ped, anim)
    if enabled(DoesEntityExist(ped)) and enabled(IsEntityPlayingAnim(ped, anim[1], anim[2], 3)) then
        StopAnimTask(ped, anim[1], anim[2], 4.0)
    end
end

function pd.stopOfficerEmote()
    if not officer then return end
    if officer.started and enabled(DoesEntityExist(officer.ped)) then
        StopAnimTask(officer.ped, officer.anim[1], officer.anim[2], 4.0)
    end
    if tabletEntity and enabled(DoesEntityExist(tabletEntity)) then DeleteEntity(tabletEntity) end
    if officer.anim == tablet then SetModelAsNoLongerNeeded(tabletModel) end
    officer, tabletEntity = nil, nil
end

function pd.tabletEmote(active)
    if not active and (not officer or officer.anim ~= tablet) then return end
    pd.stopOfficerEmote()
    if active then officer = { ped = PlayerPedId(), anim = tablet, loadUntil = GetGameTimer() + 3000 } end
end

function pd.emote(name)
    local anim = emotes[name]
    if not anim or (officer and officer.anim == tablet) then return end
    pd.stopOfficerEmote()
    officer = { ped = PlayerPedId(), anim = anim, loadUntil = GetGameTimer() + 1800 }
end

function pd.actionEmote(action, body, data)
    if not pd.state.duty then return end
    local emote = actions[action]
    if action == 'interact' then
        if body.action == 'cuff' then emote = data.cuffed and 'cuff' or 'uncuff'
        else emote = interactions[body.action] end
    elseif action == 'spike' then
        emote = data.placed and 'putDown' or 'pickup'
    elseif action == 'stop' and not body.traffic then
        emote = 'signalStop'
    end
    pd.emote(emote)
end

local function attachTablet(ped)
    if not enabled(HasModelLoaded(tabletModel)) then
        RequestModel(tabletModel)
        return
    end
    local pos = GetEntityCoords(ped)
    local object = CreateObjectNoOffset(tabletModel, pos.x, pos.y, pos.z, true, true, false)
    if object == 0 then object = CreateObjectNoOffset(tabletModel, pos.x, pos.y, pos.z, false, false, false) end
    if object ~= 0 then
        if enabled(NetworkGetEntityIsNetworked(object)) then SetNetworkIdCanMigrate(NetworkGetNetworkIdFromEntity(object), false) end
        AttachEntityToEntity(object, ped, GetPedBoneIndex(ped, 60309), 0.03, -0.02, 0.0,
            10.0, 155.0, 0.0, false, false, false, true, 2, true)
        tabletEntity = object
    end
    SetModelAsNoLongerNeeded(tabletModel)
end

local function updateOfficer(now)
    local ped, anim = officer.ped, officer.anim
    local vehicle = GetVehiclePedIsIn(ped, false)
    if ped ~= PlayerPedId() or not canAnimate(ped) or enabled(IsPlayerFreeAiming(PlayerId()))
        or (vehicle ~= 0 and (not anim[4] or GetEntitySpeed(vehicle) > 0.8))
        or GetVehiclePedIsEntering(ped) ~= 0 then
        pd.stopOfficerEmote()
        return
    end
    if not officer.started then
        if play(ped, anim) then
            officer.started = now
            if anim == tablet then RequestModel(tabletModel) end
        elseif now >= officer.loadUntil then
            pd.stopOfficerEmote()
        end
    elseif anim == tablet then
        if not tabletEntity and now - officer.started <= 2500 then
            attachTablet(ped)
        end
        if now - officer.started >= 400 and not enabled(IsEntityPlayingAnim(ped, anim[1], anim[2], 3)) then
            pd.stopOfficerEmote()
        end
    elseif now - officer.started >= anim[3] then
        pd.stopOfficerEmote()
    end
end

function pd.npcEmote(ped, name)
    local anim = emotes[name]
    if not anim then return end
    CreateThread(function()
        local deadline = GetGameTimer() + 1200
        repeat
            if not canAnimate(ped) or not enabled(NetworkHasControlOfEntity(ped)) or Entity(ped).state['fivepd:cuffed'] then return end
            if play(ped, anim) then return end
            Wait(100)
        until GetGameTimer() >= deadline
    end)
end

AddStateBagChangeHandler('fivepd:cuffed', nil, function(bag, _, value)
    local entry = cuffedPeds[bag]
    if value == true then
        if not entry or not entry.active then
            cuffedPeds[bag] = { active = true, changed = GetGameTimer() }
            RequestAnimDict(cuffReaction[1])
        end
    elseif entry then
        entry.active, entry.changed = false, GetGameTimer()
    end
end)

local function clearCuffs(ped)
    stop(ped, cuffIdle)
    stop(ped, cuffReaction)
    SetEnableHandcuffs(ped, false)
end

local function updateCuffs(bag, entry, now)
    local ped = GetEntityFromStateBagName(bag)
    if ped == 0 or not enabled(DoesEntityExist(ped)) then
        entry.missing = entry.missing or now
        return now - entry.missing < 12000
    end
    entry.missing = nil
    if GetEntityType(ped) ~= 1 or enabled(IsPedAPlayer(ped)) then return false end
    if not enabled(NetworkHasControlOfEntity(ped)) then
        entry.applied = nil
        return entry.active or now - entry.changed < 3000
    end
    if not entry.active then
        clearCuffs(ped)
        return false
    end
    if not entry.applied then
        SetEnableHandcuffs(ped, true)
        entry.applied = true
    end
    if not canAnimate(ped) or GetVehiclePedIsIn(ped, false) ~= 0 or GetVehiclePedIsEntering(ped) ~= 0 then
        stop(ped, cuffIdle)
        stop(ped, cuffReaction)
        return true
    end
    if not entry.reactionUntil and now - entry.changed < 1200 then
        if play(ped, cuffReaction) then entry.reactionUntil = now + cuffReaction[3] end
    elseif now >= (entry.reactionUntil or 0) and not enabled(IsEntityPlayingAnim(ped, cuffIdle[1], cuffIdle[2], 3)) then
        play(ped, cuffIdle)
    end
    return true
end

CreateThread(function()
    while true do
        Wait((officer or next(cuffedPeds)) and 150 or 400)
        local now = GetGameTimer()
        if officer then updateOfficer(now) end
        for bag, entry in pairs(cuffedPeds) do
            if not updateCuffs(bag, entry, now) then cuffedPeds[bag] = nil end
        end
    end
end)

function pd.cleanupEmotes()
    pd.stopOfficerEmote()
    for bag in pairs(cuffedPeds) do
        local ped = GetEntityFromStateBagName(bag)
        if ped ~= 0 and enabled(DoesEntityExist(ped)) and GetEntityType(ped) == 1 and not enabled(IsPedAPlayer(ped))
            and enabled(NetworkHasControlOfEntity(ped)) then clearCuffs(ped) end
    end
end
