param([string]$ResourceRoot = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$serverDir = Join-Path $ResourceRoot 'Libraries/FivePD.Server.Enhanced'
[void][Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot 'References/CitizenFX.Core.Server.dll'))
foreach ($file in @('Serilog', 'FivePD.Server.net', 'FivePD.ResourceFiles')) {
    [void][Reflection.Assembly]::LoadFrom((Join-Path $serverDir "$file.dll"))
}

Add-Type -TypeDefinition @'
using System;
using System.Reflection;

public class FivePDLocalizationConfigFixture : DispatchProxy
{
    public object General;
    public object User;
    public object[] Reply;

    protected override object Invoke(MethodInfo targetMethod, object[] args)
    {
        if (targetMethod.Name == "get_GeneralConfig")
            return General;
        if (targetMethod.Name == "FindUserOfPlayer")
            return User;
        if (targetMethod.Name == "TriggerEvent")
        {
            Reply = args;
            return null;
        }
        throw new NotSupportedException(targetMethod.Name);
    }
}
'@

$config = [Reflection.DispatchProxy]::Create([FivePD.Server.Interfaces.IConfigService], [FivePDLocalizationConfigFixture])
$playerLookup = [Reflection.DispatchProxy]::Create([FivePD.Server.Interfaces.IPlayerHandlerService], [FivePDLocalizationConfigFixture])
$network = [Reflection.DispatchProxy]::Create([FivePD.Server.Interfaces.INetworkEventService], [FivePDLocalizationConfigFixture])
$config.General = [FivePD.Common.ConfigModels.GeneralConfig]::new()
$config.General.DefaultLanguage = 'en-US'
$service = [FivePD.Server.Services.LocalizationService]::new($null, $network, $playerLookup, $config, $null, $null)
$field = $service.GetType().GetField('_localizationCache', [Reflection.BindingFlags]'Instance,NonPublic')
$cache = $field.GetValue($service)
$english = Get-Content -Raw -LiteralPath (Join-Path $ResourceRoot 'Localizations/en-US.json')
$hungarian = Get-Content -Raw -LiteralPath (Join-Path $ResourceRoot 'Localizations/hu-HU.json')
$cache.Add('en-US', $english)
$cache.Add('hu-HU', $hungarian)
$cache.Add('broken', ' ')

Assert ($service.GetLocalization([NullString]::Value) -ceq $english) 'A null saved preference must use the configured default.'
Assert ($service.GetLocalization('') -ceq $english) 'An empty preference must use the configured default.'
Assert ($service.GetLocalization('   ') -ceq $english) 'A blank preference must use the configured default.'
Assert ($service.GetLocalization('missing') -ceq $english) 'An unavailable preference must use the configured default.'
Assert ($service.GetLocalization('broken') -ceq $english) 'An empty cached translation must use the configured default.'
Assert ($service.GetLocalization('hu-HU') -ceq $hungarian) 'A valid preference must not be replaced.'
Assert ($service.GetLocalization(' HU-hu ') -ceq $hungarian) 'Locale lookups should tolerate case and whitespace.'

$config.General.DefaultLanguage = 'hu-HU'
Assert ($service.GetLocalization([NullString]::Value) -ceq $hungarian) 'Fallback must use the server configuration, not hardcoded English.'
$config.General.DefaultLanguage = 'missing'
Assert ($service.GetLocalization([NullString]::Value) -ceq '{}') 'No usable language must still produce a valid JSON payload.'
$config.General = $null
Assert ($service.GetLocalization('missing') -ceq '{}') 'Unavailable general config must not throw during lookup.'
Assert ($service.GetLocalization('en-US') -ceq $english) 'A loaded locale does not require the general config.'

$request = $service.GetType().GetMethod('OnGetDefaultOrPreferred', [Reflection.BindingFlags]'Instance,NonPublic')
$config.General = [FivePD.Common.ConfigModels.GeneralConfig]::new()
$config.General.DefaultLanguage = 'en-US'
[void]$request.Invoke($service, [object[]]@($null, 'new-profile'))
Assert ($network.Reply[1] -ceq 'new-profile' -and $network.Reply[2][0] -ceq $english) 'A new player must receive the default translation in the network reply.'
$playerLookup.User = [FivePD.Server.Models.User]::new()
$playerLookup.User.PreferredLanguage = [NullString]::Value
[void]$request.Invoke($service, [object[]]@($null, 'saved-profile'))
Assert ($network.Reply[1] -ceq 'saved-profile' -and $network.Reply[2][0] -ceq $english -and
    $null -eq $playerLookup.User.PreferredLanguage) 'A missing saved preference must receive the default without changing the user.'
$playerLookup.User.PreferredLanguage = 'hu-HU'
[void]$request.Invoke($service, [object[]]@($null, 'preferred-profile'))
Assert ($network.Reply[1] -ceq 'preferred-profile' -and $network.Reply[2][0] -ceq $hungarian) 'A player with a valid preference must receive it in the network reply.'

$refresh = $service.GetType().GetMethod('UpdateLocalizationForPlayers', [Reflection.BindingFlags]'Instance,NonPublic')
[Runtime.CompilerServices.RuntimeHelpers]::PrepareMethod($refresh.MethodHandle)
'Localization checks passed: missing preferences, valid locales, configured fallback, valid JSON, and three network replies.'
