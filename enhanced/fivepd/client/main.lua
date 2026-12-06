local resource = GetCurrentResourceName()
local state, pending = {}, {}
local number, pendingCount = 0, 0
local visible, panelButtons, ready
local panelRevision = 0
local panelTrail, panelNavigation = {}, nil
FivePDClient = { state = state }
local pd = FivePDClient

local function complete(token, result)
    local callback = pending[token]
    if not callback then return end
    pending[token] = nil
    pendingCount = pendingCount - 1
    callback(result)
end

function pd.request(operation, body, callback)
    callback = callback or function(result)
        if not result.ok then pd.notice(result.message) end
    end
    if pendingCount >= 8 then
        callback({ ok = false, message = 'FivePD verarbeitet noch frühere Anfragen.' })
        return
    end
    local ok, payload = pcall(json.encode, body or {})
    if not ok or #payload > 32768 then
        callback({ ok = false, message = 'Die Anfrage ist zu groß oder ungültig.' })
        return
    end
    repeat number = number % 2147483647 + 1 until not pending[number]
    local token = number
    pending[token] = callback
    pendingCount = pendingCount + 1
    TriggerServerEvent('fivepd:lua:request', token, operation, payload)
    SetTimeout(7000, function()
        complete(token, { ok = false, message = 'FivePD antwortet nicht. Prüfe den Server und versuche es erneut.' })
    end)
end

RegisterNetEvent('fivepd:lua:reply', function(token, result)
    if source ~= 65535 or type(result) ~= 'table' then return end
    complete(token, result)
end)

function pd.notice(message)
    if type(message) ~= 'string' then return end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(message)
    EndTextCommandThefeedPostTicker(false, false)
end

function pd.run(action, body, onSuccess)
    pd.request(action, body, function(reply)
        if reply.ok then
            if onSuccess then onSuccess(reply.data) end
            if pd.actionEmote then pd.actionEmote(action, body, reply.data) end
        else
            pd.notice(reply.message)
        end
    end)
end

function pd.refresh(callback)
    pd.run('bootstrap', {}, function(data)
        for key, value in pairs(data) do state[key] = value end
        if pd.configured then pd.configured() end
        if callback then callback() end
    end)
end

function pd.close()
    if not visible then return end
    visible, panelButtons = nil, nil
    panelTrail, panelNavigation = {}, nil
    pd.tabletEmote(false)
    SendNUIMessage({ event = 'close' })
    SetNuiFocus(false, false)
end

local function canOpen()
    return ready and not IsPauseMenuActive() and not IsEntityDead(PlayerPedId()) and (visible or not IsNuiFocused())
end

local function panelLocation(title, key)
    local transition = panelNavigation
    panelNavigation = nil
    local current = panelTrail[#panelTrail]
    if not transition then
        panelTrail = {}
    elseif transition.back then
        panelTrail[#panelTrail] = nil
    elseif current and current.key ~= key then
        current.selected = transition
    end

    current = panelTrail[#panelTrail]
    local selected
    if current and current.key == key then
        current.title = title
        if transition.back then selected = current.selected else selected = transition end
    else
        if transition and transition.back then panelTrail = {} end
        panelTrail[#panelTrail + 1] = { key = key, title = title }
    end
    local ancestors = {}
    for i = 1, #panelTrail - 1 do ancestors[i] = panelTrail[i].title end
    return ancestors, selected
end

function pd.panel(title, buttons, hint, key)
    if not canOpen() or visible == 'mdt' then return end
    local ancestors, selected = panelLocation(title, key or title)
    visible, panelButtons = 'panel', buttons
    panelRevision = panelRevision + 1
    local labels, focus = {}, nil
    for i, button in ipairs(buttons) do
        labels[i] = { label = button[1], disabled = not button[2], section = button.section, back = button[1] == 'Zurück' }
        if button[2] and selected then
            local match = selected.id and button.id == selected.id
                or not selected.id and button[1] == selected.label and button.section == selected.section
            if match then focus = i end
        end
    end
    SendNUIMessage({ event = 'panel', title = title, buttons = labels, hint = hint, revision = panelRevision,
        ancestors = ancestors, focus = focus })
    SetNuiFocus(true, true)
end

function pd.mdt()
    if visible == 'mdt' then pd.close(); return end
    if not canOpen() then return end
    visible, panelButtons = 'mdt', nil
    panelTrail, panelNavigation = {}, nil
    SetNuiFocus(true, true)
    SendNUIMessage({ event = 'open' })
    pd.tabletEmote(true)
end

function pd.command(name, description, key, handler)
    RegisterCommand(name, function() handler() end, false)
    if key then RegisterKeyMapping(name, description, 'keyboard', key) end
end

pd.command('fivepd_classic_mdt', 'FivePD: Classic MDT', 'B', pd.mdt)
pd.command('fivepd_classic_mdt_alt', 'FivePD: Classic MDT (Alternative)', 'F3', pd.mdt)

RegisterNUICallback('fivepdReady', function(_, reply)
    ready = true
    reply({ ok = true })
end)

RegisterNUICallback('fivepdClose', function(_, reply)
    pd.close()
    reply({ ok = true })
end)

RegisterNUICallback('fivepdSelect', function(data, reply)
    local index = type(data) == 'table' and data.revision == panelRevision and tonumber(data.index)
    local button = visible == 'panel' and index and panelButtons[index]
    reply({ ok = true })
    if not button or not button[2] then return end
    panelNavigation = { id = button.id, label = button[1], section = button.section, back = button[1] == 'Zurück' }
    local ok, err = pcall(button[2])
    panelNavigation = nil
    if not ok then error(err, 0) end
end)

local mdtActions = {}
for _, action in ipairs({
    'open', 'login', 'getRank', 'changeDisplayName', 'changeCallsign', 'register',
    'onJoinDepartment', 'leaveDepartment', 'onCreateDepartment', 'onDeleteDepartment',
    'saveDepartmentData', 'onApplicationToDepartment', 'acceptApplication', 'kickPlayerFromDepartment',
    'setPlayerRank', 'createNewRank', 'deleteRank', 'uploadReport', 'uploadArrestReport',
    'uploadCitation', 'deleteReport', 'deleteCitation', 'searchPed', 'searchVehicle',
    'callService', 'cancelService', 'callPlayerBackup', 'acceptBackup'
}) do
    mdtActions[action] = true
end

RegisterNUICallback('fivepdMdt', function(data, reply)
    if visible ~= 'mdt' or type(data) ~= 'table' or not mdtActions[data.action] or type(data.body) ~= 'table' then
        reply({ ok = false, message = 'Dieses MDT-Menü ist geschlossen oder die Aktion ist nicht verfügbar.' })
        return
    end
    local body = data.body
    if data.action == 'callService' and pd.serviceBody then body = pd.serviceBody(body.service) end
    pd.request(data.action, body, function(result)
        if data.action == 'searchVehicle' and result.ok and result.data and result.data.Model and pd.labelVehicle then
            pd.labelVehicle(result.data)
        end
        reply(result)
    end)
end)

RegisterNetEvent('fivepd:lua:state', function(event, value)
    if source ~= 65535 then return end
    if event == 'notice' then
        pd.notice(value)
    elseif pd.event then
        pd.event(event, value)
    end
    if visible == 'mdt' and (event == 'call' or event == 'backup' or event == 'removeBackup') then
        SendNUIMessage({ event = event, value = value })
    end
end)

AddEventHandler('onClientResourceStop', function(stopped)
    if stopped ~= resource then return end
    pd.close()
    pd.cleanupEmotes()
    if pd.cleanup then pd.cleanup() end
end)

CreateThread(function()
    while true do
        Wait(visible and 200 or 500)
        if visible and IsEntityDead(PlayerPedId()) then pd.close() end
    end
end)
