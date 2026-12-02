$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
$fixture = [IO.Directory]::CreateTempSubdirectory('fivepd-seating-fixture-').FullName
$exe = Join-Path $fixture 'NpcSeatingFixture.exe'
& $compiler /nologo /target:exe /langversion:5 "/out:$exe" `
    (Join-Path $PSScriptRoot 'FivePD.NpcSeating.cs') `
    (Join-Path $PSScriptRoot 'Tests/NpcSeatingFixture.cs')
if ($LASTEXITCODE -ne 0) { throw 'NPC seating fixture did not compile.' }
& $exe
if ($LASTEXITCODE -ne 0) { throw 'NPC seating fixture failed.' }
