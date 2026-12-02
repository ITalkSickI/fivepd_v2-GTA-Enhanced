/* Run with: node Compat/Test-LegacyPatrolClient.cjs <directory containing fengari/node_modules> */
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');

const requireFixture = createRequire(path.join(path.resolve(process.argv[2] || __dirname), 'fixture.cjs'));
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = requireFixture('fengari');
const VM = lauxlib.luaL_newstate();
lualib.luaL_openlibs(VM);

function run(chunk, name) {
  const data = to_luastring(chunk);
  let result = lauxlib.luaL_loadbuffer(VM, data, data.length, to_luastring(name));
  if (result === lua.LUA_OK) result = lua.lua_pcall(VM, 0, 0, 0);
  if (result !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(VM, -1)));
}

run(`
  events, ticks, commands, mappings = {}, {}, {}, {}
  waypoints, bursts = 0, 0
  source = 0
  local vector = {}
  function vector3(x,y,z) return setmetatable({x=x,y=y,z=z}, vector) end
  function vector.__sub(a,b) return vector3(a.x-b.x,a.y-b.y,a.z-b.z) end
  function vector.__len(a) return math.sqrt(a.x*a.x + a.y*a.y + a.z*a.z) end

  function GetCurrentResourceName() return 'fivepd' end
  function LoadResourceFile() return 'layout' end
  json = { decode = function(value)
    if value == 'layout' then return { stationBlips = false } end
    if value == 'spike' then return {{ Id=11, Model=123, Spike=true }} end
    if value == 'wrong-model' then return {{ Id=11, Model=456, Spike=true }} end
    return {}
  end }
  function GetEntityCoords() return vector3(0,0,0) end
  function CreateThread(fn) table.insert(ticks, fn) end
  function RegisterNetEvent(name, fn) events[name] = fn end
  function AddEventHandler() end
  function RegisterCommand(name, fn) commands[name] = fn end
  function RegisterKeyMapping(name, title, source, key) mappings[name] = key end
  function SetNewWaypoint() waypoints = waypoints + 1 end
  function Wait(delay) coroutine.yield(delay) end
  function PlayerPedId() return 101 end
  function GetVehiclePedIsIn() return 300 end
  function GetPedInVehicleSeat() return 101 end
  function IsVehicleOnAllWheels() return true end
  function GetEntitySpeed() return 25 end
  function NetworkHasControlOfEntity() return true end
  function IsThisModelACar() return true end
  function NetworkDoesEntityExistWithNetworkId(id) return id == 11 end
  function NetworkGetEntityFromNetworkId() return 301 end
  function DoesEntityExist() return true end
  function GetEntityModel(entity) return entity == 301 and 123 or 321 end
  function GetEntityType() return 3 end
  function GetEntityBoneIndexByName() return 1 end
  function GetWorldPositionOfEntityBone() return vector3(0,0,0) end
  function IsVehicleTyreBurst() return false end
  function SetVehicleTyreBurst() bursts = bursts + 1 end
`, 'headless Cfx stubs');

run(readFileSync(path.resolve(__dirname, '../LegacyPatrol/client.lua'), 'utf8'), '@LegacyPatrol/client.lua');
run(`
  assert(mappings.fivepd_legacy_cruise == 'K', 'missing cruise mapping')
  assert(events['fivepd:legacy:licence'] and events['fivepd:legacy:beginPark'], 'missing client handlers')
  local checkpoint = coroutine.create(ticks[2]);
  function spikeFrame()
    local ok, err = coroutine.resume(checkpoint)
    assert(ok, tostring(err))
  end

  source = 0
  events['fivepd:legacy:waypoint'](1,2,3,true)
  events['fivepd:legacy:presentation']('spike')
  spikeFrame()
  assert(waypoints == 0 and bursts == 0, 'local events must not authorize patrol effects')
  source = 65535
  events['fivepd:legacy:waypoint'](1,2,3,true)
  events['fivepd:legacy:presentation']('wrong-model')
  spikeFrame()
  assert(waypoints == 1 and bursts == 0, 'event source and model must match')
  events['fivepd:legacy:presentation']('spike')
  spikeFrame()
  assert(bursts == 4, 'tracked spike must affect the test vehicle wheels')
  events['fivepd:legacy:presentation']('cleared')
  spikeFrame()
  assert(bursts == 4, 'removed spike must not affect wheels')
`, 'legacy patrol client tests');
console.log('Lua checks passed: script loaded, bindings registered, local spoofing ignored, stale model rejected, spike removal respected.');

run(`
  nui, sent, timeouts = {}, {}, {}
  focused = true
  function IsNuiFocused() return focused end
  function IsPauseMenuActive() return false end
  function IsEntityDead() return false end
  function SetNuiFocus(show) focused = show end
  function SendNUIMessage(message) lastMessage = message end
  function RegisterNUICallback(name, callback) nui[name] = callback end
  function TriggerServerEvent(name, token, operation, payload) table.insert(sent, {name, token, operation, payload}) end
  function SetTimeout(_, callback) table.insert(timeouts, callback) end
  json.encode = function(body) return body.payload or '{}' end
  local decode = json.decode
  function json.decode(value) if value == 'success' then return { Status = true } end return decode(value) end
`, 'Classic MDT Cfx stubs');
run(readFileSync(path.resolve(__dirname, '../ClassicMdt/client.lua'), 'utf8'), '@ClassicMdt/client.lua');
run(`
  local logging = nui['fivepd:classic:record']
  local service = nui['fivepd:classic:service']
  local reply = events['fivepd:classic:response']
  local answers = {}
  local function receive(data) table.insert(answers, data.Status) end
  assert(mappings.fivepd_classic_mdt == 'F3')
  commands.fivepd_classic_mdt()
  assert(lastMessage == nil, 'the classic key grabbed focus from another NUI')
  logging({ Action = 'list' }, receive)
  assert(answers[1] == false and #sent == 0)
  focused = false
  commands.fivepd_classic_mdt()
  assert(focused and lastMessage.Event == 'fivepd:classic:open')
  logging({ Action = 'list' }, receive)
  assert(#sent == 1 and sent[1][1] == 'fivepd:classic:request' and sent[1][3] == 'record')
  source = 0
  reply(sent[1][2], 'success')
  assert(#answers == 1, 'a fake reply ended the database request')
  source = 65535
  reply(sent[1][2], 'success')
  timeouts[1]()
  assert(#answers == 2 and answers[2] == true, 'actual response must complete the request once')
  service({ Service = 0 }, receive)
  timeouts[2]()
  assert(#answers == 3 and answers[3] == false, 'a timed-out callback was not released')
  reply(sent[2][2], 'success')
  assert(#answers == 3, 'a late reply was accepted')
  logging({ payload = string.rep('x', 40000) }, receive)
  assert(#sent == 2 and answers[4] == false, 'an oversize payload was sent')
  service({ Service = 0 }, receive)
  nui['fivepd:classic:close']({}, receive)
  assert(not focused and lastMessage.Event == 'fivepd:classic:close' and answers[5] == false and answers[6] == true)
`, 'Classic MDT client tests');
console.log('Lua checks passed: two MDTs do not steal focus, closed and oversized requests fail, only server replies are accepted, and pending callbacks are released.');
