local shown = false
local resource = GetCurrentResourceName()
local pending = {}
local sequence = 0
local activeCount = 0

local function complete(token, response)
    local reply = pending[token]
    if not reply then return end
    pending[token] = nil
    activeCount = activeCount - 1
    reply(response)
end

local function closeClassic()
    if not shown then return end
    shown = false
    SendNUIMessage({ Event = 'fivepd:classic:close' })
    SetNuiFocus(false, false)
    for token in pairs(pending) do
        complete(token, { Status = false, Message = 'Das Classic-MDT wurde geschlossen.' })
    end
end

RegisterCommand('fivepd_classic_mdt', function()
    if shown then closeClassic(); return end
    if IsNuiFocused() or IsPauseMenuActive() or IsEntityDead(PlayerPedId()) then return end
    shown = true
    SendNUIMessage({ Event = 'fivepd:classic:open', Resource = resource })
    SetNuiFocus(true, true)
end, false)
RegisterKeyMapping('fivepd_classic_mdt', 'FivePD: Open classic MDT', 'keyboard', 'F3')

RegisterNUICallback('fivepd:classic:close', function(_, reply)
    closeClassic()
    reply({ Status = true })
end)

local function relay(operation, body, reply)
    if not shown or type(body) ~= 'table' or activeCount >= 4 then
        reply({ Status = false, Message = 'Das Classic-MDT ist geschlossen oder beschäftigt.' })
        return
    end
    local ok, payload = pcall(json.encode, body)
    if not ok or not payload or #payload > 32768 then
        reply({ Status = false, Message = 'Die Anfrage ist zu groß oder ungültig.' })
        return
    end
    sequence = sequence % 2147483647 + 1
    local token = sequence
    pending[token] = reply
    activeCount = activeCount + 1
    TriggerServerEvent('fivepd:classic:request', token, operation, payload)
    SetTimeout(12000, function()
        complete(token, { Status = false, Message = 'Der Classic-MDT-Dienst antwortet nicht.' })
    end)
end

RegisterNUICallback('fivepd:classic:record', function(body, reply) relay('record', body, reply) end)
RegisterNUICallback('fivepd:classic:service', function(body, reply) relay('service', body, reply) end)

RegisterNetEvent('fivepd:classic:response', function(token, payload)
    if source ~= 65535 or not pending[token] or type(payload) ~= 'string' then return end
    local ok, value = pcall(json.decode, payload)
    complete(token, ok and type(value) == 'table' and value or { Status = false, Message = 'Ungültige Serverantwort.' })
end)

AddEventHandler('onResourceStop', function(stopped)
    if stopped == resource then closeClassic() end
end)
