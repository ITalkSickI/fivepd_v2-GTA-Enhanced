param([string]$ResourceRoot = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[void][System.Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot 'Tools/Mono.Cecil.dll'))

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Get-Method($Module, [string]$Type, [string]$Name) {
    $methods = @($Module.GetType($Type).Methods | Where-Object Name -EQ $Name)
    Assert ($methods.Count -eq 1) "Missing or ambiguous method ${Type}::$Name"
    $methods[0]
}

function Get-Calls($Method, [string]$Name) {
    $Method.Body.Instructions | Where-Object {
        $_.Operand -is [Mono.Cecil.MethodReference] -and $_.Operand.Name -eq $Name
    }
}

function Get-AllTypes($Type) {
    $Type
    foreach ($nested in $Type.NestedTypes) { Get-AllTypes $nested }
}

$clientDir = Join-Path $ResourceRoot 'Libraries/FivePD.Client'
$serverDir = Join-Path $ResourceRoot 'Libraries/FivePD.Server.Enhanced'
$client = [Mono.Cecil.ModuleDefinition]::ReadModule((Join-Path $clientDir 'FivePD.Client.net.dll'))
$server = [Mono.Cecil.ModuleDefinition]::ReadModule((Join-Path $serverDir 'FivePD.Server.net.dll'))
$bridge = [Mono.Cecil.ModuleDefinition]::ReadModule((Join-Path $serverDir 'FivePD.ResourceFiles.dll'))

try {
    $ui = 'FivePD.Client.Services.UIManagerService'
    $mounted = Get-Method $client $ui 'OnNuiMounted'
    $init = Get-Method $client $ui 'OnInit'
    Assert (@(Get-Calls $mounted 'ReplayNuiBootstrap').Count -eq 1) 'Mounted UI must replay server readiness.'
    Assert (@($init.Body.Instructions | Where-Object Operand -CEQ 'fivepd_welcome').Count -eq 1) 'Welcome command is not registered.'
    Assert ([bool](Get-ChildItem (Join-Path $ResourceRoot 'Libraries/FivePD.Nui') -Filter 'main-*.js' | Select-String -Quiet -SimpleMatch 'fivepd:ui:mounted')) 'NUI mount event is missing.'

    $location = Get-Method $server 'FivePD.Server.Services.LocationService' 'OnPlayerConnected'
    Assert ($location.Parameters.Count -eq 2 -and $location.Parameters[1].ParameterType.FullName -eq 'System.Boolean') 'Location handler does not match the join event.'
    Assert ($location.Body.Instructions[1].Operand.OpCode.Name -eq 'ret') 'Location handler must skip the initial join probe.'
    $draw = Get-Method $client 'FivePD.Client.Services.MarkerService' 'DrawMarkersAsync'
    Assert (@(Get-Calls $draw 'ShowLocationHint').Count -eq 1) 'Marker loop does not show location hints.'
    $area = Get-Method $server 'FivePD.Server.Services.DepartmentService' 'UpdateAreasUI'
    $insert = @(Get-Calls $area 'AreaDepartmentId')
    Assert ($insert.Count -eq 1 -and $insert[0].Previous.Operand.DeclaringType.Name -eq 'Area') 'New map points must inherit the department from the area.'
    Assert (@(Get-Calls $area 'InDepartmentArea').Count -eq 1) 'Existing map points must belong to the area being edited.'

    $closest = Get-Method $client 'FivePD.Client.Services.EntityService' 'GetClosestEntityToPlayer'
    Assert (@(Get-Calls $closest 'FormatNetworkId').Count -eq 1) 'NPC selection does not return the network ID as text.'
    $cfx = $client.GetType('FivePD.Client.Services.CfxService')
    $cuffCalls = @(Get-AllTypes $cfx | ForEach-Object { $_.Methods } | Where-Object HasBody |
        ForEach-Object { Get-Calls $_ 'ApplyHandcuffs' })
    Assert ($cuffCalls.Count -eq 1) 'The cuff event does not use the Enhanced handler.'

    $ped = $client.GetType('FivePD.Client.Services.PedService')
    $invoke = ($ped.NestedTypes | Where-Object Name -Like '<InvokeMethod>d__*').Methods | Where-Object Name -EQ 'MoveNext'
    Assert (@(Get-Calls $invoke 'SeatNetworkPedAsync').Count -eq 1 -and @(Get-Calls $invoke 'SetIntoVehicle').Count -eq 0) 'NPC seating still calls the unsafe wrapper.'
    $setOptions = Get-Method $server 'FivePD.Server.Services.MenuService' 'SetValueOfProperty'
    Assert (@(Get-Calls $setOptions 'set_Options').Count -eq 1) 'The menu still depends on reflection for list replacement.'
    $legacy = [Mono.Cecil.ModuleDefinition]::ReadModule((Join-Path $serverDir 'FivePD.IA.LegacyPatrol.dll'))
    try {
        Assert (@($legacy.AssemblyReferences | Where-Object Name -EQ 'Microsoft.CSharp').Count -eq 0) 'Legacy patrol contains a blocked dynamic binder.'
    }
    finally { $legacy.Dispose() }

    $traffic = Get-Method $server 'FivePD.Server.Services.InteractionService' 'OnVehicleAlerted'
    Assert (@(Get-Calls $traffic 'HandleVehicleAlert').Count -eq 1) 'Traffic alert does not use the validated handler.'
    $validated = Get-Method $bridge 'FivePD.EnhancedCompat.ResourceFiles' 'HandleVehicleAlert'
    $driver = @(Get-Calls $validated 'GetPedInVehicleSeat')
    $mark = @(Get-Calls $validated 'set_Value')
    Assert ($driver.Count -eq 1 -and $mark.Count -eq 1 -and $driver[0].Offset -lt $mark[0].Offset) 'Traffic alert sets stop state before validating the driver.'
    $wrap = Get-Method $server 'FivePD.Common.Models.FStateBagObservable`1' '.ctor'
    Assert (@(Get-Calls $wrap 'InitializeReplicatedState').Count -eq 1) 'New wrappers can overwrite replicated state.'

    $localization = 'FivePD.Server.Services.LocalizationService'
    $refreshLanguages = Get-Method $server $localization 'UpdateLocalizationForPlayers'
    $loadLanguage = Get-Method $server $localization 'GetLocalization'
    Assert (@(Get-Calls $refreshLanguages 'get_Item').Count -eq 0 -and
        @(Get-Calls $refreshLanguages 'GetLocalization').Count -eq 1 -and
        @(Get-Calls $loadLanguage 'GetLocalizationPayload').Count -eq 1) 'Startup localization can bypass the null-safe fallback.'

    $entities = 'FivePD.Server.Services.EntityService'
    $spawn = Get-Method $server $entities 'SpawnVehicleAsync'
    $clearArea = Get-Method $server $entities 'ClearArea'
    $clearCall = @(Get-Calls $spawn 'ClearArea')
    Assert ($clearCall.Count -eq 1 -and $clearCall[0].Previous.OpCode.Name -eq 'ldc.r4' -and
        $clearCall[0].Previous.Operand -eq $clearArea.Parameters[1].Constant) 'SpawnVehicleAsync must pass the optional ClearArea radius in IL.'

    $histories = 'FivePD.Server.Repositories.IncidentHistoryRepository'
    $save = Get-Method $server $histories 'Add'
    $attach = Get-Method $server $histories 'AttachUser'
    Assert (@(Get-Calls $save 'Save').Count -eq 1 -and @(Get-Calls $save 'ExecuteScalar').Count -eq 0) 'Incident history must not request an auto-increment id.'
    Assert (@(Get-Calls $attach 'AttachUser').Count -eq 1) 'Incident users must use the Enhanced history writer.'
    $registerStop = Get-Method $server 'FivePD.Server.Services.TrafficStopServices.TrafficStopService' 'GenerateTrafficStop'
    $assigned = @(Get-Calls $registerStop 'AssignUnitToTrafficStop')
    $publish = @(Get-Calls $registerStop 'get_InternalTrafficStops')
    Assert ($assigned.Count -eq 1 -and $publish.Count -eq 1 -and $assigned[0].Offset -lt $publish[0].Offset -and
        $assigned[0].Next.OpCode.Name -like 'brtrue*') 'Traffic stops must not be published until the assignment succeeds.'
    $resilient = Get-Method $server 'FivePD.Server.Database.ResilientConnection' 'IsDatabaseUnavailable'
    $handleError = Get-Method $server 'FivePD.Server.LifecycleHandler' 'HandleError'
    Assert (@(Get-Calls $resilient 'IsMySqlOutage').Count -eq 1 -and @(Get-Calls $handleError 'IsMySqlOutage').Count -eq 1) 'SQL statement errors must not use the outage path.'

    $bootstrap = Get-Method $server 'FivePD.Server.Bootstrapper' 'RunNextPhaseAsync'
    $begin = $bootstrap.Body.Instructions[0]
    Assert ($begin.OpCode.Name -eq 'ldsfld' -and $begin.Operand.Name -eq 'IsStopped' -and
        $begin.Next.OpCode.Name -like 'brtrue*') 'Bootstrap continued after lifecycle shutdown.'
    $queue = $server.GetType('FivePD.Server.Services.ConcurrentTickQueueService')
    $oldTickCalls = @($queue.Methods | Where-Object HasBody | ForEach-Object { Get-Calls $_ 'ScheduleResourceTick' })
    Assert ($oldTickCalls.Count -eq 0) 'The Enhanced queue still calls the deprecated ScheduleResourceTick native.'

    $handler = $server.GetType('FivePD.Server.FeedbackHandler')
    $webhook = @(Get-AllTypes $handler | ForEach-Object { $_.Methods } | Where-Object HasBody |
        ForEach-Object { $_.Body.Instructions } | Where-Object {
            $_.Operand -is [string] -and $_.Operand -like 'https://discord.com/api/webhooks/*'
        })
    Assert ($webhook.Count -eq 0) 'Server DLL still contains a built-in webhook URL.'
    Write-Output 'Gameplay build checks passed: welcome, locations, cuffs, traffic stops, vehicle spawning, database, startup, localization, state, feedback.'
}
finally {
    $bridge.Dispose()
    $server.Dispose()
    $client.Dispose()
}
