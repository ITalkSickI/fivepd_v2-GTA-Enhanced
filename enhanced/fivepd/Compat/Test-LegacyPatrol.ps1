param([string]$ResourceRoot = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$srv = Join-Path $ResourceRoot 'Libraries/FivePD.Server.Enhanced'
[void][Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot 'References/CitizenFX.Core.Server.dll'))
foreach ($name in @('Serilog', 'Newtonsoft.Json', 'FivePD.Server.net', 'FivePD.ResourceFiles', 'FivePD.IA.LegacyPatrol')) {
    $module = [Reflection.Assembly]::LoadFrom((Join-Path $srv "$name.dll"))
}

$calloutType = [FivePD.Server.API.Callout]
$scenarios = @($module.GetTypes() | Where-Object { !$_.IsAbstract -and $_.IsSubclassOf($calloutType) })
$expected = @('ActiveShooters', 'Mugging', 'SlowVehicle', 'UnconsciousPerson', 'ParkingViolation', 'DomesticDispute', 'Trespassing')
Assert ($scenarios.Count -eq $expected.Count -and @($scenarios | Where-Object Name -NotIn $expected).Count -eq 0) 'Missing or duplicate 1.5 callout types.'
foreach ($type in $scenarios) {
    $example = [Activator]::CreateInstance($type, [object[]]@($null))
    $details = $example.Setup().GetAwaiter().GetResult()
    Assert ($details.ActivityRadius -ge 20 -and $details.ActivityRadius -le 80) 'Invalid activity radius.'
    Assert (![string]::IsNullOrWhiteSpace($details.Title) -and ![string]::IsNullOrWhiteSpace($details.Description)) 'Missing callout title or briefing.'
    $points = @($details.Locations)
    Assert ($points.Count -ge 2 -and @($points | Where-Object {($_.X -eq 0 -and $_.Y -eq 0) -or $_.Z -lt 0}).Count -eq 0) 'Callout coordinates were not loaded.'
    Assert ($example.CanBeDispatched().GetAwaiter().GetResult()) 'A shipped callout cannot be dispatched.'
}

$layoutClass = [FivePD.IA.LegacyPatrol.PatrolLayout]
$layout = $layoutClass::Parse((Get-Content -Raw -LiteralPath (Join-Path $ResourceRoot 'LegacyPatrol/layout.json')))
Assert ($layout.Stations.Count -eq 9 -and $layout.Jails.Count -eq 10 -and $layout.Garages.Count -eq 1) 'The legacy station, jail, or garage configuration was not ported.'
Assert ($null -eq $layout.SpawnOnJoin -and $layout.Garages[0].Name -eq 'Paleto Bay PD') 'Unexpected join-spawn or Paleto garage configuration.'
$broken = $layoutClass::Parse('{"stations":[{"name":"Missing position"}],"jails":[{"x":12000,"y":0,"z":0}],"garages":[{"x":0,"y":3,"z":15,"model":"police","type":"unknown"}]}')
Assert ($broken.Stations.Count -eq 0 -and $broken.Jails.Count -eq 0 -and $broken.Garages.Count -eq 0) 'Invalid layout entries must be ignored.'

$layoutClass.GetField('_loaded', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $layout)
$stock = Join-Path $ResourceRoot 'LegacyPatrol/stock'
$vehicles = Get-Content -Raw -LiteralPath (Join-Path $stock 'vehicles.json')
$loadouts = Get-Content -Raw -LiteralPath (Join-Path $stock 'loadouts.json')
$questions = Get-Content -Raw -LiteralPath (Join-Path $stock 'questions.json')
$catalogType = [FivePD.IA.LegacyPatrol.ClassicPatrolCatalog]
$catalog = $catalogType::Parse($vehicles, $loadouts, $questions, '{}')
Assert ($catalog.Vehicles.Count -eq 5 -and $catalog.Loadouts.Count -eq 3 -and $catalog.Groups.Count -eq 3) 'Classic stock catalog was not read correctly.'
Assert (@($catalog.Groups | ForEach-Object Questions).Count -eq 6) 'Expected six legacy questions.'
Assert ($catalog.Allows($catalog.Vehicles[0], 5, $null) -and $catalog.Allows($catalog.Loadouts[1], 5, 'Officer II')) 'Open or rank-allowed gear was not usable.'
Assert (!$catalog.Allows($catalog.Vehicles[1], 5, 'Recruit') -and !$catalog.Allows($catalog.Vehicles[2], 18, 'Detective I')) 'An unauthorized rank or unmapped ID obtained classic gear.'
$mapped = $catalogType::Parse($vehicles, $loadouts, $questions, '{"18":5}')
Assert ($mapped.Allows($mapped.Loadouts[2], 5, $null) -and !$mapped.Allows($mapped.Loadouts[2], 18, $null)) 'A mapped original department must not grant access to the same numeric V2 ID by accident.'
$catalogType.GetField('_loaded', [Reflection.BindingFlags]'Static,NonPublic').SetValue($null, $catalog)
$menu = [FivePD.IA.LegacyPatrol.LegacyPatrolMenu]::new($null, $null, $null, $null, $null, $null, $null)
$itemsMethod = $menu.GetType().GetMethod('CreateItems', [Reflection.BindingFlags]'Instance,NonPublic')
$items = $itemsMethod.Invoke($menu, $null)
Assert ($menu.Key -ceq 'F6' -and @($items | Where-Object Title -EQ 'Toggle duty').Count -eq 1) 'The legacy duty menu is not registered at its documented key.'
$services = $items | Where-Object Title -EQ 'Legacy assistance'
Assert (@($services.Options).Count -eq 5) 'The legacy assistance menu is missing service types.'
Assert (@($items | Where-Object Title -EQ 'Classic loadouts').Options.Count -eq 3) 'The classic loadouts are missing from F6.'

$manifest = Get-Content -Raw -LiteralPath (Join-Path $ResourceRoot 'fxmanifest.lua')
Assert ($manifest -match [regex]::Escape('LegacyPatrol/client.lua') -and $manifest -match [regex]::Escape('Libraries/Addons/LegacyPatrol/metadata.yaml')) 'Missing client script or add-on registration in manifest.'
'Legacy Patrol checks passed: seven callouts, nine stations, ten jails, one garage, five additional services, six questions, five vehicles and three loadouts with original access restrictions.'
