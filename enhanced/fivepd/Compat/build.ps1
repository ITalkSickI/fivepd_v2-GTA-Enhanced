param(
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"

$compatRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$resourceRoot = Split-Path -Parent $compatRoot
$compiler = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$referenceDirectory = Join-Path $compatRoot "References"
$legacyServerDirectory = Join-Path $compatRoot "Legacy\Server"
$legacyFrameworkDirectory = Join-Path $compatRoot "Legacy\Framework"
$vendorDirectory = Join-Path $compatRoot "Vendor"
$citizenFx = Join-Path $referenceDirectory "CitizenFX.Core.Server.dll"
$source = Join-Path $compatRoot "FivePD.EnhancedCompat.cs"
$output = Join-Path $resourceRoot "Libraries\FivePD.Server.Enhanced\FivePD.EnhancedCompat.net.dll"
$serverDirectory = Join-Path $resourceRoot "Libraries\FivePD.Server.Enhanced"
$serverAssembly = Join-Path $serverDirectory "FivePD.Server.net.dll"
$serverBackup = Join-Path $legacyServerDirectory "FivePD.Server.net.legacy.dll"
$clientAssembly = Join-Path $resourceRoot "Libraries\FivePD.Client\FivePD.Client.net.dll"
$clientDirectory = Split-Path -Parent $clientAssembly
$clientBackup = Join-Path $compatRoot "Legacy\FivePD.Client.net.legacy.dll"
$clientBridge = Join-Path $clientDirectory "FivePD.ClientCompat.dll"
$clientReference = Join-Path $clientDirectory "CitizenFX.Core.Client.dll"
$compatibilityValues = Join-Path $compatRoot "FivePD.CompatibilityValues.cs"
$resourceFilesSource = Join-Path $compatRoot "FivePD.ResourceFiles.cs"
$resourceFiles = Join-Path $serverDirectory "FivePD.ResourceFiles.dll"
$bundledAddon = Join-Path $resourceRoot "Libraries\Addons\AmbientEvents\FivePD.IA.AmbientEvents.dll"
$sqliteAssembly = Join-Path $serverDirectory "System.Data.SQLite.dll"
$sqliteBackup = Join-Path $legacyServerDirectory "System.Data.SQLite.legacy.dll"
$batteriesAssembly = Join-Path $serverDirectory "SQLitePCLRaw.batteries_v2.dll"
$batteriesBackup = Join-Path $legacyServerDirectory "SQLitePCLRaw.batteries_v2.legacy.dll"
$providerAssembly = Join-Path $serverDirectory "SQLitePCLRaw.provider.e_sqlite3.dll"
$providerBackup = Join-Path $legacyServerDirectory "SQLitePCLRaw.provider.e_sqlite3.legacy.dll"
$consoleAssembly = Join-Path $serverDirectory "Serilog.Sinks.Console.dll"
$consoleBackup = Join-Path $legacyServerDirectory "Serilog.Sinks.Console.legacy.dll"
$cecil = Join-Path $compatRoot "Tools\Mono.Cecil.dll"
$netstandard = Join-Path $compatRoot "Tools\netstandard.dll"
$patcherSource = Join-Path $compatRoot "PatchFivePDServer.cs"
$patcher = Join-Path $compatRoot "Tools\PatchFivePDServer.exe"
$databaseAdapter = Join-Path $serverDirectory "Dapper.dll"
$pinnedDatabaseDependencies = @{
    "MySqlConnector.dll" = "A3104353E86CC96123D8015FC5A3BF4AB88B127B9180CAAA4DB9A006C49F467B"
    "Microsoft.Extensions.Logging.Abstractions.dll" = "45C22524218541717E4A0ADE36847C1CDA4921F5945B4975A1C78DDFE023D0B1"
}

if (-not (Test-Path -LiteralPath $compiler)) {
    throw "C# compiler not found: $compiler"
}

if (-not (Test-Path -LiteralPath $cecil)) {
    throw "Mono.Cecil build dependency not found: $cecil"
}

if (-not (Test-Path -LiteralPath $netstandard)) {
    throw ".NET Standard reference assembly not found: $netstandard"
}

foreach ($dependency in $pinnedDatabaseDependencies.GetEnumerator()) {
    $vendorFile = Join-Path $vendorDirectory $dependency.Key
    if (-not (Test-Path -LiteralPath $vendorFile) -or
        (Get-FileHash -LiteralPath $vendorFile -Algorithm SHA256).Hash -ne $dependency.Value) {
        throw "Missing or unexpected vendor dependency: $vendorFile"
    }
}

New-Item -ItemType Directory -Force -Path $referenceDirectory | Out-Null
New-Item -ItemType Directory -Force -Path $legacyServerDirectory | Out-Null
New-Item -ItemType Directory -Force -Path $legacyFrameworkDirectory | Out-Null

# Enhanced supplies CitizenFX.Core.Server and the .NET 10 framework itself.
# Keep FivePD's legacy runtime copies as build references and backups only.
$activeCitizenFx = Join-Path $serverDirectory "CitizenFX.Core.Server.dll"
if (-not (Test-Path -LiteralPath $citizenFx)) {
    if (-not (Test-Path -LiteralPath $activeCitizenFx)) {
        throw "CitizenFX server reference not found: $activeCitizenFx"
    }

    Move-Item -LiteralPath $activeCitizenFx -Destination $citizenFx
}
elseif (Test-Path -LiteralPath $activeCitizenFx) {
    $activeHash = (Get-FileHash -LiteralPath $activeCitizenFx -Algorithm SHA256).Hash
    $referenceHash = (Get-FileHash -LiteralPath $citizenFx -Algorithm SHA256).Hash
    if ($activeHash -ne $referenceHash) {
        throw "Active CitizenFX reference differs from the archived build reference."
    }

    Remove-Item -LiteralPath $activeCitizenFx
}

$frameworkAssemblies = @(
    "Microsoft.CSharp.dll",
    "System.Buffers.dll",
    "System.Diagnostics.DiagnosticSource.dll",
    "System.Memory.dll",
    "System.Numerics.Vectors.dll",
    "System.Reflection.Emit.ILGeneration.dll",
    "System.Reflection.Emit.Lightweight.dll",
    "System.Runtime.CompilerServices.Unsafe.dll",
    "System.Text.Encodings.Web.dll",
    "System.Text.Json.dll",
    "System.Threading.Tasks.Extensions.dll"
)

foreach ($frameworkAssembly in $frameworkAssemblies) {
    $activeFrameworkAssembly = Join-Path $serverDirectory $frameworkAssembly
    if (-not (Test-Path -LiteralPath $activeFrameworkAssembly)) {
        continue
    }

    $archivedFrameworkAssembly = Join-Path `
        $legacyFrameworkDirectory `
        $frameworkAssembly
    if (Test-Path -LiteralPath $archivedFrameworkAssembly) {
        $activeHash = (Get-FileHash `
            -LiteralPath $activeFrameworkAssembly `
            -Algorithm SHA256).Hash
        $archiveHash = (Get-FileHash `
            -LiteralPath $archivedFrameworkAssembly `
            -Algorithm SHA256).Hash
        if ($activeHash -ne $archiveHash) {
            throw "Active framework assembly differs from archive: $frameworkAssembly"
        }

        Remove-Item -LiteralPath $activeFrameworkAssembly
        continue
    }

    Move-Item `
        -LiteralPath $activeFrameworkAssembly `
        -Destination $archivedFrameworkAssembly
}

$oldBackupLocations = @{
    $serverBackup = Join-Path $serverDirectory "FivePD.Server.net.legacy.dll"
    $sqliteBackup = Join-Path $serverDirectory "System.Data.SQLite.legacy.dll"
    $batteriesBackup = Join-Path $serverDirectory "SQLitePCLRaw.batteries_v2.legacy.dll"
    $providerBackup = Join-Path $serverDirectory "SQLitePCLRaw.provider.e_sqlite3.legacy.dll"
    $consoleBackup = Join-Path $serverDirectory "Serilog.Sinks.Console.legacy.dll"
}

foreach ($backup in $oldBackupLocations.GetEnumerator()) {
    if (-not (Test-Path -LiteralPath $backup.Key) -and
        (Test-Path -LiteralPath $backup.Value)) {
        Move-Item -LiteralPath $backup.Value -Destination $backup.Key
    }
}

if (-not (Test-Path -LiteralPath $serverBackup)) {
    Copy-Item -LiteralPath $serverAssembly -Destination $serverBackup
}

if (-not (Test-Path -LiteralPath $clientBackup)) {
    Copy-Item -LiteralPath $clientAssembly -Destination $clientBackup
}

foreach ($dependencyName in @($pinnedDatabaseDependencies.Keys) + @("Dapper.dll")) {
    $installed = Join-Path $serverDirectory $dependencyName
    $backup = Join-Path $legacyServerDirectory ($dependencyName -replace '\.dll$', '.legacy.dll')
    if ((Test-Path -LiteralPath $installed) -and -not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $installed -Destination $backup
    }
}

if (-not (Test-Path -LiteralPath $sqliteBackup)) {
    Copy-Item -LiteralPath $sqliteAssembly -Destination $sqliteBackup
}

if (-not (Test-Path -LiteralPath $batteriesBackup)) {
    Copy-Item -LiteralPath $batteriesAssembly -Destination $batteriesBackup
}

if (-not (Test-Path -LiteralPath $providerBackup)) {
    Copy-Item -LiteralPath $providerAssembly -Destination $providerBackup
}

if (-not (Test-Path -LiteralPath $consoleBackup)) {
    Copy-Item -LiteralPath $consoleAssembly -Destination $consoleBackup
}

& $compiler `
    /nologo `
    /target:exe `
    /optimize+ `
    /debug- `
    /langversion:5 `
    "/reference:$cecil" `
    "/out:$patcher" `
    $patcherSource `
    (Join-Path $compatRoot "PatchFivePDClient.cs") `
    (Join-Path $compatRoot "PatchFivePDRuntime.cs") `
    (Join-Path $compatRoot "PatchFivePDStartupAndStorage.cs")

if ($LASTEXITCODE -ne 0) {
    throw "FivePD server patcher build failed with exit code $LASTEXITCODE."
}

& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    "/reference:$citizenFx" `
    "/reference:$netstandard" `
    "/reference:$serverBackup" `
    "/reference:$(Join-Path $serverDirectory 'Newtonsoft.Json.dll')" `
    "/reference:$(Join-Path $serverDirectory 'Serilog.dll')" `
    "/reference:$(Join-Path $serverDirectory 'YamlDotNet.dll')" `
    "/out:$resourceFiles" `
    $resourceFilesSource `
    (Join-Path $compatRoot "FivePD.IncidentStorage.cs") `
    (Join-Path $compatRoot "FivePD.VehicleSpawner.cs") `
    $compatibilityValues
if ($LASTEXITCODE -ne 0) {
    throw "FivePD resource-file assembly build failed with exit code $LASTEXITCODE."
}

& $patcher $serverBackup $serverAssembly $resourceFiles
if ($LASTEXITCODE -ne 0) {
    throw "FivePD server patch failed with exit code $LASTEXITCODE."
}

$jsonAssembly = Join-Path $serverDirectory "Newtonsoft.Json.dll"
Copy-Item -LiteralPath $jsonAssembly -Destination (Join-Path $clientDirectory "Newtonsoft.Json.dll") -Force
& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    "/reference:$clientReference" `
    "/reference:$netstandard" `
    "/reference:$jsonAssembly" `
    "/out:$clientBridge" `
    (Join-Path $compatRoot "FivePD.ClientCompat.cs") `
    (Join-Path $compatRoot "FivePD.NpcSeating.cs") `
    $compatibilityValues
if ($LASTEXITCODE -ne 0) {
    throw "FivePD client compatibility assembly build failed with exit code $LASTEXITCODE."
}

& $patcher --patch-client $clientBackup $clientAssembly $clientBridge
if ($LASTEXITCODE -ne 0) {
    throw "FivePD client patch failed with exit code $LASTEXITCODE."
}

& $patcher --neutralize-pinvoke `
    $providerBackup $providerAssembly 152
if ($LASTEXITCODE -ne 0) {
    throw "SQLite provider patch failed with exit code $LASTEXITCODE."
}

& $patcher --neutralize-pinvoke `
    $consoleBackup $consoleAssembly 3
if ($LASTEXITCODE -ne 0) {
    throw "Console sink patch failed with exit code $LASTEXITCODE."
}

& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    /reference:System.Data.dll `
    "/out:$sqliteAssembly" `
    (Join-Path $compatRoot "System.Data.SQLite.Stub.cs")

if ($LASTEXITCODE -ne 0) {
    throw "SQLite compatibility facade build failed with exit code $LASTEXITCODE."
}

& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    "/out:$batteriesAssembly" `
    (Join-Path $compatRoot "SQLitePCLRaw.batteries_v2.Stub.cs")

if ($LASTEXITCODE -ne 0) {
    throw "SQLitePCL compatibility facade build failed with exit code $LASTEXITCODE."
}

& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    "/reference:$citizenFx" `
    "/reference:$netstandard" `
    "/reference:$serverAssembly" `
    "/out:$output" `
    $source

if ($LASTEXITCODE -ne 0) {
    throw "Compatibility assembly build failed with exit code $LASTEXITCODE."
}

& $compiler `
    /nologo `
    /target:library `
    /optimize+ `
    /debug- `
    /langversion:5 `
    /reference:System.Data.dll `
    "/out:$databaseAdapter" `
    (Join-Path $compatRoot "FivePD.DataAccess.cs")
if ($LASTEXITCODE -ne 0) {
    throw "FivePD database compatibility build failed with exit code $LASTEXITCODE."
}

foreach ($dependencyName in $pinnedDatabaseDependencies.Keys) {
    Copy-Item -LiteralPath (Join-Path $vendorDirectory $dependencyName) -Destination $serverDirectory -Force
}
Copy-Item -LiteralPath $bundledAddon -Destination $serverDirectory -Force

$legacyPatrolDir = Join-Path $compatRoot 'LegacyPatrol'
$legacyPatrolAssembly = Join-Path $serverDirectory 'FivePD.IA.LegacyPatrol.dll'
$legacyPatrolSources = @(Get-ChildItem -LiteralPath $legacyPatrolDir -File -Filter '*.cs' | ForEach-Object FullName)
& $compiler `
    /nologo /target:library /optimize+ /debug- /langversion:5 `
    /reference:System.Data.dll `
    "/reference:$citizenFx" `
    "/reference:$netstandard" `
    "/reference:$serverAssembly" `
    "/reference:$jsonAssembly" `
    "/out:$legacyPatrolAssembly" `
    $legacyPatrolSources
if ($LASTEXITCODE -ne 0) {
    throw "FivePD Legacy Patrol add-on build failed with exit code $LASTEXITCODE."
}
Write-Host "Built Enhanced-compatible FivePD server assemblies and $output"
