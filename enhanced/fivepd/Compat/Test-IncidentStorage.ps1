param(
    [Parameter(Mandatory = $true)][string]$MariaDbRoot,
    [Parameter(Mandatory = $true)][string]$SchemaPath,
    [string]$ResourceRoot = (Split-Path -Parent $PSScriptRoot)
)

# Run this in PowerShell on .NET 10. Only a fresh, private loopback server is used.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-TestSql($Connection, [string]$Sql, [switch]$Scalar) {
    $cmd = $Connection.CreateCommand()
    try {
        $cmd.CommandText = $Sql
        if ($Scalar) { return $cmd.ExecuteScalar() }
        [void]$cmd.ExecuteNonQuery()
    }
    finally { $cmd.Dispose() }
}

Assert ([Environment]::Version.Major -ge 10) 'Run this test with a PowerShell runtime on .NET 10 or later.'
$serverDir = Join-Path $ResourceRoot 'Libraries/FivePD.Server.Enhanced'
$citizenFx = Join-Path $PSScriptRoot 'References/CitizenFX.Core.Server.dll'
[void][Reflection.Assembly]::LoadFrom($citizenFx)
foreach ($assembly in @('Serilog', 'Newtonsoft.Json', 'Microsoft.Extensions.Logging.Abstractions', 'MySqlConnector', 'System.Data.SQLite',
        'Dapper', 'FivePD.Server.net', 'FivePD.ResourceFiles')) {
    [void][Reflection.Assembly]::LoadFrom((Join-Path $serverDir "$assembly.dll"))
}

$serverAssembly = [FivePD.Server.Repositories.IncidentHistoryRepository].Assembly
$binding = [Reflection.BindingFlags]'Public,NonPublic,Instance,Static,DeclaredOnly'
foreach ($pair in @(
        @('FivePD.Server.Services.EntityService', 'SpawnVehicleAsync'),
        @('FivePD.Server.Services.MenuService', 'SetValueOfProperty'),
        @('FivePD.Server.Bootstrapper', 'RunNextPhaseAsync'),
        @('FivePD.Server.Database.ResilientConnection', 'IsMySqlOutage'),
        @('FivePD.Server.Services.TrafficStopServices.TrafficStopService', 'GenerateTrafficStop'),
        @('FivePD.Server.Repositories.IncidentHistoryRepository', 'Add'))) {
    $method = $serverAssembly.GetType($pair[0], $true).GetMethod($pair[1], $binding)
    [Runtime.CompilerServices.RuntimeHelpers]::PrepareMethod($method.MethodHandle)
}

$menuType = [FivePD.Server.Services.MenuService]
$menu = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($menuType)
$opts = [Collections.Generic.List[FivePD.Server.UIModels.MenuModels.MenuListOption]]::new()
$item = [FivePD.Server.UIModels.MenuModels.MenuListItem]::new('Fleet', 'Fixture', $opts, $true)
$fresh = [Collections.Generic.List[FivePD.Server.UIModels.MenuModels.MenuListOption]]::new()
$fresh.Add([FivePD.Server.UIModels.MenuModels.MenuListOption]::new('Replacement', $true))
$optionsProperty = $item.GetType().GetProperty('Options')
[void]$menuType.GetMethod('SetValueOfProperty', $binding).Invoke($menu, @($optionsProperty, $item, $fresh))
Assert ($item.Options.Count -eq 1 -and $item.Options[0].Title -eq 'Replacement') 'Server menu options were not replaced.'
'Menu regression passed: the actual patched server replaces list options.'

$portable = (Resolve-Path -LiteralPath $MariaDbRoot).Path
$installer = Join-Path $portable 'bin/mariadb-install-db.exe'
$serverExe = Join-Path $portable 'bin/mariadbd.exe'
Assert ((Test-Path -LiteralPath $installer) -and (Test-Path -LiteralPath $serverExe)) 'A portable MariaDB directory is required.'
$temp = [IO.Directory]::CreateTempSubdirectory('fivepd-incident-fixture-').FullName
$data = Join-Path $temp 'data'
$lease = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
try { $lease.Start(); $port = $lease.LocalEndpoint.Port } finally { $lease.Stop() }
$password = [Guid]::NewGuid().ToString('N')
$init = Start-Process -FilePath $installer -WorkingDirectory $portable -WindowStyle Hidden -Wait -PassThru `
    -ArgumentList @('--silent', "--port=$port", "--datadir=`"$data`"", "--password=$password") `
    -RedirectStandardOutput (Join-Path $temp 'init.out') -RedirectStandardError (Join-Path $temp 'init.err')
Assert ($init.ExitCode -eq 0) "MariaDB fixture setup failed. Logs: $temp"

$proc = Start-Process -FilePath $serverExe -WorkingDirectory $portable -WindowStyle Hidden -PassThru `
    -ArgumentList @('--no-defaults', '--console', '--bind-address=127.0.0.1', '--skip-name-resolve', "--port=$port", "--datadir=`"$data`"") `
    -RedirectStandardOutput (Join-Path $temp 'server.out') -RedirectStandardError (Join-Path $temp 'server.err')
$settings = [MySqlConnector.MySqlConnectionStringBuilder]::new()
$settings.Server = '127.0.0.1'
$settings.Port = $port
$settings.UserID = 'root'
$settings.Password = $password
$settings.Pooling = $false
$settings.ConnectionTimeout = 2
$conn = [MySqlConnector.MySqlConnection]::new($settings.ConnectionString)
try {
    $start = [Diagnostics.Stopwatch]::StartNew()
    while ($conn.State -ne [Data.ConnectionState]::Open) {
        try { $conn.Open() } catch [MySqlConnector.MySqlException] {
            if ($proc.HasExited -or $start.Elapsed.TotalSeconds -gt 15) { throw "MariaDB did not start. Logs: $temp" }
            Start-Sleep -Milliseconds 200
        }
    }

    $actualData = (Invoke-TestSql $conn 'SELECT @@datadir' -Scalar).Replace('/', '\').TrimEnd('\')
    Assert ($actualData -ieq $data) 'Connection is not the isolated fixture. No schema changes were made.'
    Invoke-TestSql $conn 'CREATE DATABASE fivepd_regression CHARACTER SET utf8mb4'
    $conn.ChangeDatabase('fivepd_regression')
    Invoke-TestSql $conn 'SET SESSION FOREIGN_KEY_CHECKS = 0'
    Invoke-TestSql $conn (Get-Content -Raw -LiteralPath $SchemaPath)
    Invoke-TestSql $conn 'SET SESSION FOREIGN_KEY_CHECKS = 1'
    Invoke-TestSql $conn "INSERT INTO fivepd_users (Id, Name) VALUES (101, 'First'), (102, 'Second')"
    Invoke-TestSql $conn "INSERT INTO fivepd_incident_histories (Id, IncidentId, Title, Priority, Type, GeneratedAt) VALUES ('', 'old', 'legacy', 0, 0, NOW())"

    # Use the actual runtime factory, ResilientConnection and repository against the fixture.
    $settings.Database = 'fivepd_regression'
    $factoryType = [FivePD.Server.Database.DatabaseConnectionFactory]
    $logger = [Serilog.LoggerConfiguration]::new().CreateLogger()
    [FivePD.Server.Database.Sql.Dialect.SqlDialectRegistry]::SetDialect([FivePD.Server.Database.DatabaseType]::MySql)
    $factory = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($factoryType)
    $factoryType.GetField('_connectionString', $binding).SetValue($factory, $settings.ConnectionString)
    $factoryType.GetField('_databaseType', $binding).SetValue($factory, [FivePD.Server.Database.DatabaseType]::MySql)
    $factoryType.GetField('_logger', $binding).SetValue($factory, $logger)
    $repository = [FivePD.Server.Repositories.IncidentHistoryRepository]::new($factory)
    $stopped = $serverAssembly.GetType('FivePD.Server.LifecycleHandler', $true).GetField('IsStopped', $binding)
    $id1 = [Guid]::NewGuid().ToString()
    $id2 = [Guid]::NewGuid().ToString()
    foreach ($id in @($id1, $id2)) {
        $incident = [FivePD.Server.Models.IncidentHistory]::new()
        $incident.IncidentId = $id
        $incident.Title = 'Traffic stop'
        $incident.GeneratedAt = [DateTime]::Now
        $member = [FivePD.Server.Models.IncidentHistoryUser]::new()
        $member.UserId = 101
        $incident.Users.Add($member)
        $saved = $repository.Add($incident)
        Assert ($saved.Id -ceq $id -and $repository.FindById($id).Id -ceq $id) 'An incident ID was not saved and read back.'
        $user = [FivePD.Server.Models.User]::new()
        $user.Id = 102
        $repository.AttachUser($saved, $user)
        $repository.AttachUser($saved, $user)
        Assert (@($repository.GetAllOfUser(102) | Where-Object Id -EQ $id).Count -eq 1) 'The incident/user relation was not deduplicated.'
    }
    Assert ((Invoke-TestSql $conn 'SELECT COUNT(*) FROM fivepd_incident_history_users' -Scalar) -eq 4) 'Initial or additional users were not associated correctly.'
    Assert ((Invoke-TestSql $conn "SELECT COUNT(*) FROM fivepd_incident_histories WHERE Id = ''" -Scalar) -eq 1) 'Existing legacy data was altered.'

    $seen = 0
    try { [void]$repository.Add($incident) } catch { $seen = $_.Exception.GetBaseException().Number }
    Assert ($seen -eq 1062 -and -not $stopped.GetValue($null)) 'Duplicate SQL errors must propagate without shutting down FivePD.'

    $bad = [FivePD.Server.Models.IncidentHistory]::new()
    $bad.IncidentId = [Guid]::NewGuid().ToString()
    $bad.Title = 'Should roll back'
    $bad.GeneratedAt = [DateTime]::Now
    $invalidUser = [FivePD.Server.Models.IncidentHistoryUser]::new()
    $invalidUser.UserId = 999
    $bad.Users.Add($invalidUser)
    $seen = 0
    try { [void]$repository.Add($bad) } catch { $seen = $_.Exception.GetBaseException().Number }
    Assert ($seen -eq 1452 -and -not $stopped.GetValue($null) -and $null -eq $repository.FindById($bad.IncidentId)) 'A failed user link did not roll back the insert.'
    Assert ([FivePD.EnhancedCompat.IncidentStorage]::IsMySqlConnectionError(1042, $null)) 'Unavailable servers must still be detected.'
    'MariaDB checks passed: two new histories, user links, legacy row preserved, duplicate isolation, transaction rollback.'
    $legacy = Join-Path $serverDir 'FivePD.IA.LegacyPatrol.dll'
    if (Test-Path -LiteralPath $legacy) {
        $addon = [Reflection.Assembly]::LoadFrom($legacy)
        $callouts = [FivePD.Server.Repositories.CalloutDetailsRepository]::new($factory)
        foreach ($type in $addon.GetTypes() | Where-Object { !$_.IsAbstract -and $_.IsSubclassOf([FivePD.Server.API.Callout]) }) {
            $record = [FivePD.Server.Models.CalloutDetails]::new()
            $record.TypeName = $type.Name
            $record.AssemblyName = $addon.GetName().Name
            $record.Active = $true
            $record.RulesetType = [FivePD.Server.Models.CalloutDetailsRulesetType]::Deny
            $saved = $callouts.Add($record)
            Assert ($saved.Id -gt 0 -and $callouts.FindById($saved.Id).TypeName -ceq $type.Name) 'FivePD could not store and retrieve a Legacy Patrol callout.'
        }
        Assert ((Invoke-TestSql $conn "SELECT COUNT(*) FROM fivepd_callout_details WHERE AssemblyName = 'FivePD.IA.LegacyPatrol' AND Active = 1" -Scalar) -eq 7) 'Expected seven active Legacy Patrol callout rows.'
        'MariaDB checks passed: seven Legacy Patrol callout records inserted and read back.'

        $appPassword = [Guid]::NewGuid().ToString('N')
        Invoke-TestSql $conn "CREATE USER 'fivepd_fixture'@'127.0.0.1' IDENTIFIED BY '$appPassword'"
        Invoke-TestSql $conn "GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, REFERENCES ON fivepd_regression.* TO 'fivepd_fixture'@'127.0.0.1'"
        $settings.UserID = 'fivepd_fixture'
        $settings.Password = $appPassword
        $factoryType.GetField('_connectionString', $binding).SetValue($factory, $settings.ConnectionString)
        $archive = [FivePD.IA.LegacyPatrol.ClassicRecords]::new($factory)
        $list = [Newtonsoft.Json.Linq.JObject]::Parse('{"Action":"list"}')
        $initial = $archive.Execute(101, $list)
        Assert ($initial['Reports'].Count -eq 0 -and $initial['Citations'].Count -eq 0) 'A new archive was not empty.'
        foreach ($form in @(
            '{"Action":"add","Kind":"default","OwnerId":102,"Record":{"report":"Müller''s independent report","officer":"Officer Fixture","victims":["Alice"]}}',
            '{"Action":"add","Kind":"arrest","Record":{"defendantName":"Alex Fixture","factsOfArrest":"Independent arrest","dateOfArrest":"12/02/2026","timeOfArrest":"22:00","charges":["Trespassing"]}}',
            '{"Action":"add","Kind":"ped","Record":{"name":"Alex Fixture","amount":30,"violations":["Jaywalking"]}}',
            '{"Action":"add","Kind":"vehicle","Record":{"name":"Alex Fixture","amount":"10","isPoint":true,"licensePlate":"TEST 18","violations":["Speeding"]}}'
        )) {
            $saved = $archive.Execute(101, [Newtonsoft.Json.Linq.JObject]::Parse($form))
            Assert ($saved['Status'].ToObject([bool]) -and $saved['Id'].ToString().Length -eq 32) 'A supported classic report or citation did not persist.'
        }
        $archive = [FivePD.IA.LegacyPatrol.ClassicRecords]::new($factory)
        $reopened = $archive.Execute(101, $list)
        $foreign = $archive.Execute(102, $list)
        Assert ($reopened['Reports'].Count -eq 2 -and $reopened['Citations'].Count -eq 2) 'Not all classic forms survived a reopened archive.'
        Assert ($foreign['Reports'].Count -eq 0 -and $foreign['Citations'].Count -eq 0) 'Another officer can read an archive that does not belong to them.'
        Assert ((Invoke-TestSql $conn 'SELECT COUNT(*) FROM fivepd_classic_records WHERE OwnerId = 101' -Scalar) -eq 4) 'Client-provided owner was not ignored.'
        $record = $reopened['Reports'].Children() | Where-Object { $_['type'].ToString() -ceq 'default' }
        Assert ($record['victims'][0].ToString() -ceq 'Alice' -and $record['report'].ToString() -ceq "Müller's independent report") 'Original form fields or Unicode were not preserved.'
        $delete = [Newtonsoft.Json.Linq.JObject]::Parse(('{"Action":"delete","Kind":"default","Id":"' + $record['caseID'].ToString() + '"}'))
        Assert (!$archive.Execute(102, $delete)['Status'].ToObject([bool])) 'A different officer could delete a report.'
        Assert ($archive.Execute(101, $delete)['Status'].ToObject([bool])) 'The owner could not delete their classic report.'
        Assert (!$archive.Execute(101, $delete)['Status'].ToObject([bool])) 'Deletion must not claim success twice.'
        $invalid = [Newtonsoft.Json.Linq.JObject]::Parse('{"Action":"add","Kind":"vehicle","Record":{"name":"Invalid","amount":101,"isPoint":true,"violations":["Speeding"]}}')
        Assert (!$archive.Execute(101, $invalid)['Status'].ToObject([bool])) 'An invalid number of points was accepted.'
        $name = [Newtonsoft.Json.Linq.JObject]::Parse('{"Action":"name","Name":"Officer Classic","OwnerId":102}')
        Assert ($archive.Execute(101, $name)['Status'].ToObject([bool])) 'The classic display name was not updated.'
        Assert ((Invoke-TestSql $conn 'SELECT Name FROM fivepd_users WHERE Id = 101' -Scalar) -ceq 'Officer Classic' -and
            (Invoke-TestSql $conn 'SELECT Name FROM fivepd_users WHERE Id = 102' -Scalar) -ceq 'Second') 'A profile change escaped its authorized identity.'
        'MariaDB checks passed under a non-root app account: four form types, archive ownership, Unicode, validated fines, owner-only delete and profile change.'
    }
}
finally {
    $conn.Dispose()
    if (!$proc.HasExited) { Stop-Process -InputObject $proc }
}
