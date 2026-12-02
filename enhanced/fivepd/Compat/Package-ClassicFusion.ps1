param(
    [string]$ResourceRoot = (Split-Path -Parent $PSScriptRoot),
    [ValidateSet(18, 19)][int]$Build = 18
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression.FileSystem

$resource = (Resolve-Path -LiteralPath $ResourceRoot).Path
$distribution = Join-Path $resource 'dist'
$source = Join-Path $distribution "fivepd-2.0.0-enhanced.$($Build - 1).zip"
$target = Join-Path $distribution "fivepd-2.0.0-enhanced.$Build.zip"
$expected = @{
    18 = 'CA9AAB61D0717A8C2C57437F4EB6CAEB27D57CADC59D714D34119A669280F394'
    19 = '6AF5A8958C1088EC6A2EC9D3C6614C6D6CF83631DAC598A483FDD30A2CDFCBA2'
}
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -cne $expected[$Build]) { throw 'ZIP does not match the clean baseline.' }
if (Test-Path -LiteralPath $target) { throw "Enhanced.$Build ZIP already exists; no files were replaced." }

$paths = @(
    'fxmanifest.lua', 'ENHANCED.md', 'LEGACY-PATROL.md', 'MARIADB-CHECK.sql', 'Config/items.yaml',
    'Libraries/FivePD.Nui/index.html', 'Libraries/FivePD.Server.Enhanced/FivePD.IA.LegacyPatrol.dll',
    'ClassicMdt/client.lua', 'ClassicMdt/ui/index.html', 'ClassicMdt/ui/classic.css',
    'ClassicMdt/ui/host.css', 'ClassicMdt/ui/host.js', 'ClassicMdt/ui/bridge.js',
    'ClassicMdt/ui/config.json', 'ClassicMdt/ui/charge-config.json', 'ClassicMdt/ui/bundle.js',
    'LegacyPatrol/stock/department-map.json', 'LegacyPatrol/stock/items.json', 'LegacyPatrol/stock/loadouts.json',
    'LegacyPatrol/stock/questions.json', 'LegacyPatrol/stock/vehicles.json'
)
$assets = @(Get-ChildItem -LiteralPath (Join-Path $resource 'ClassicMdt/ui') -File |
    Where-Object Name -CMatch '^[0-9a-f]{31,32}\.(ttf|png|mp3)$' | ForEach-Object { 'ClassicMdt/ui/' + $_.Name })
if ($assets.Count -ne 16) { throw 'The original Classic MDT assets are incomplete.' }
$paths += $assets
$manifest = Get-Content -Raw -LiteralPath (Join-Path $resource 'fxmanifest.lua')
if (!$manifest.Contains("version '2.0.0-enhanced.$Build'")) { throw 'Requested release does not match the resource manifest.' }
if ($Build -eq 19) {
    $paths = @('fxmanifest.lua', 'ENHANCED.md', 'Libraries/FivePD.Client/FivePD.Client.net.dll',
        'Libraries/FivePD.Client/FivePD.ClientCompat.dll', 'Libraries/FivePD.Server.Enhanced/FivePD.Server.net.dll',
        'Libraries/FivePD.Server.Enhanced/FivePD.IA.LegacyPatrol.dll')
}
$bundle = Join-Path $resource 'ClassicMdt/ui/bundle.js'
if ((Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash -cne '10050241E4A5531392EDB40EE593454A6B2FFCF7957DAFF0B677BA950852A7FC') {
    throw 'The original Classic MDT JS bundle was changed.'
}
foreach ($path in $paths) {
    if (!(Test-Path -LiteralPath (Join-Path $resource $path) -PathType Leaf)) { throw "Missing release file: $path" }
}

$temp = Join-Path $distribution (".fivepd-enhanced-$Build-" + [Guid]::NewGuid().ToString('N') + '.zip')
Copy-Item -LiteralPath $source -Destination $temp
$archive = [IO.Compression.ZipFile]::Open($temp, [IO.Compression.ZipArchiveMode]::Update)
try {
    foreach ($path in $paths) {
        $previous = $archive.GetEntry($path)
        if ($null -ne $previous) { $previous.Delete() }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, (Join-Path $resource $path), $path, [IO.Compression.CompressionLevel]::Optimal)
    }
}
finally { $archive.Dispose() }

$archive = [IO.Compression.ZipFile]::OpenRead($temp)
try {
    foreach ($path in $paths) {
        $entry = $archive.GetEntry($path)
        $stream = $entry.Open()
        try { $actual = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
        finally { $stream.Dispose() }
        $local = (Get-FileHash -LiteralPath (Join-Path $resource $path) -Algorithm SHA256).Hash
        if ($actual -cne $local) { throw "Archive entry failed its checksum: $path" }
    }

    $forbidden = @($archive.Entries | Where-Object FullName -Match '(^|/)(fivepd-old/|fivepd\.db$|FivePD_(server|client)\.net\.dll$|\.git/|Logs/|crashes/)')
    if ($forbidden.Count -gt 0) { throw 'The archive contains legacy binaries, private data or logs.' }
    $config = $archive.GetEntry('Config/general.yaml')
    $reader = [IO.StreamReader]::new($config.Open())
    try { $settings = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ($settings -notmatch '(?m)^\s*Password:[ \t]*(?:""|'''')?[ \t]*(?:#[^\r\n]*)?\r?$') {
        throw 'Database password is not blank in the packaged template.'
    }
    $entryCount = $archive.Entries.Count
}
finally { $archive.Dispose() }

Move-Item -LiteralPath $temp -Destination $target
[pscustomobject]@{
    Path = $target
    Entries = $entryCount
    SHA256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
}
