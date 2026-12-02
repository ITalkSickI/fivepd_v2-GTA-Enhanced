# FivePD für GTA V Enhanced

Der Ordner [`fivepd`](fivepd/) enthält den Stand `2.0.0-enhanced.19` als installierbare FiveM-Ressource. Die Kompatibilitätspatches und ihre Build-Eingaben liegen unter [`fivepd/Compat`](fivepd/Compat/). Der ältere Projektstand bleibt auf dem Branch [`master`](https://github.com/ITalkSickI/fivepd_v2-GTA-Enhanced/tree/master) erhalten.

## Installieren

Kopiere den Ordner `fivepd` in das Ressourcenverzeichnis deines Enhanced-FXServers. Übernimm bei einem Update deine bisherige `Config` und `eula.txt`. Richte für eine Neuinstallation eine MySQL- oder MariaDB-Verbindung in der Kopie von `Config/general.yaml` auf dem Server ein und bestätige dort nach dem Lesen die EULA. Die [Installationsanleitung](fivepd/ENHANCED.md) enthält auch Schritte zum Testen von Willkommensfenster, Standortpunkten, Handschellen und Traffic Stops.

Für den optionalen Feedback-Versand kann der Serverbetreiber einen eigenen Discord-Webhook über die serverseitige ConVar `fivepd_feedbackWebhook` setzen. Diese Einstellung gehört in die private Serverkonfiguration.

## Kompatibilitätspatches neu bauen

Der Windows-Build verwendet die Original-Assemblies aus dem [offiziellen FivePD-2.0-Download](https://drive.proton.me/urls/P75XQ2P3Q4#X6KjEU8HuXx0). Lege die folgenden Dateien in deiner lokalen Arbeitskopie ab.

| Originaldatei unter `Libraries` | Ziel unter `fivepd/Compat/Legacy` |
|---|---|
| `FivePD.Client/FivePD.Client.net.dll` | `FivePD.Client.net.legacy.dll` |
| `FivePD.Server/FivePD.Server.net.dll` | `Server/FivePD.Server.net.legacy.dll` |
| `FivePD.Server/Serilog.Sinks.Console.dll` | `Server/Serilog.Sinks.Console.legacy.dll` |
| `FivePD.Server/SQLitePCLRaw.provider.e_sqlite3.dll` | `Server/SQLitePCLRaw.provider.e_sqlite3.legacy.dll` |
| `FivePD.Server/SQLitePCLRaw.batteries_v2.dll` | `Server/SQLitePCLRaw.batteries_v2.legacy.dll` |
| `FivePD.Server/System.Data.SQLite.dll` | `Server/System.Data.SQLite.legacy.dll` |

Starte im lokalen Verzeichnis `enhanced/fivepd` den Build.

```powershell
powershell -ExecutionPolicy Bypass -File .\Compat\build.ps1
powershell -ExecutionPolicy Bypass -File .\Compat\Test-GameplayBuild.ps1
```
