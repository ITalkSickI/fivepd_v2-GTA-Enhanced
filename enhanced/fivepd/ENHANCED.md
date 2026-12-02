# FivePD 2.0 auf FiveM für GTAV Enhanced

Dieses Paket enthält eine Kompatibilitätsschicht für den aktuellen Enhanced-
Server. Das Verzeichnis muss weiterhin `fivepd` heißen.

Enhanced.18 bietet das originale FivePD-1.5.2-MDT auf `F3` neben dem
2.0-MDT auf `B`. Installation, Akten, Datenbankprüfung und die Zuordnung
alter Ausrüstungsregeln stehen in `LEGACY-PATROL.md`.

Enhanced.19 behebt einen Client-Absturz beim Einsetzen von NPCs in noch
nicht geladene Fahrzeuge, den von Enhanced abgewiesenen Legacy-Garagenaufruf
und die Aktualisierung der Fahrzeug- und Ausrüstungslisten. Das Datenbankschema
ändert sich gegenüber Enhanced.18 nicht.

## Was angepasst wurde

- Das Manifest liefert nun den tatsächlich vorhandenen Ordner `Localizations`
  an Clients aus.
- OneSync wird bereits beim Laden als Abhängigkeit geprüft.
- Der sichere NUI-Callback-Modus ist auf Legacy und Enhanced explizit aktiv.
- `FivePD.EnhancedCompat.net.dll` räumt beim Disconnect Spieler-Cache, Unit,
  Marker und Speed-Zones auf. Das ist nötig, weil Enhanced freie Server-IDs
  sofort wiederverwenden kann, FivePD 2.0 diese Objekte aber ursprünglich
  dauerhaft zwischenspeichert.
- Direkte P/Invoke-Aufrufe des alten SQLite-Providers und des optionalen
  Console-Sinks wurden für die Enhanced-Sandbox neutralisiert. Die originalen
  Assemblies liegen weiterhin unter `Compat/Legacy/Server`.
- Dateizugriffe für Logs und Localizations werden auf den tatsächlichen
  Resource-Pfad gelenkt; `AppDomain.BaseDirectory` zeigt unter CoreCLR nicht
  zuverlässig auf die FivePD-Resource.
- Die Disconnect-Schicht verwendet eine beim Build freigegebene, direkte
  Kompatibilitätsoberfläche und benötigt keine privaten Reflection-Zugriffe.
- `Config/general.yaml` wird nicht mehr als Client-Datei ausgeliefert. FivePD
  entfernt den Datenbank-Block zusätzlich aus seiner Einstellungsantwort.
- Add-on-Metadaten, Sprachdateien und `eula.txt` werden über die FiveM-Datei-API
  der Resource gelesen. Add-on-DLLs lädt der C#-Lader anhand ihres Assemblynamens.
- Der Server lädt `Config/general.yaml` oder `Config/general.json` über einen
  resource-relativen Pfad. Fehlt die Datei, ist sie leer oder fehlerhaft, hält
  FivePD den Start mit einer konkreten Meldung an.
- Die generierten `init`-Eigenschaften in Server und Client sind mit der
  Enhanced-IL-Prüfung kompatibel. Die Konfiguration kann weiterhin YAML nutzen.
- MySQL/MariaDB verwendet den signierten .NET-10-Build von MySqlConnector 2.6.1.
  FivePDs bisherige Dapper-Aufrufe werden mit einem ADO.NET-Adapter ohne
  dynamisch erzeugten Code ausgeführt. Er deckt die von FivePD benötigten
  Aufrufe ab. Add-ons, die weitere Dapper-Methoden verwenden, brauchen eine
  eigene Anpassung.
- Migrationen schreiben Dezimalwerte unabhängig von der Host-Sprache. Ein
  Datenbankfehler bricht den Start ab. Eine fehlgeschlagene Migration löscht
  keine Tabellen automatisch.
- Callout-Abteilungen werden über die Callout-ID geladen. Vorhandene
  Abteilungszuordnungen können ohne erneute Migration verwendet werden.
- Der Enhanced-Client liest replizierte State Bags mit typisierten Aufrufen
  und verwendet lokale Standardwerte, bis der Server einen Wert übermittelt.
  NUI-Callbacks empfangen die von FiveM gelieferten Dictionaries direkt.
  Skalare Menüwerte verwenden weiter die Typkonvertierung von FiveM.
  Client und Server verwenden Newtonsoft.Json 13.
- Der Server verwendet typisierte State-Bag-Aufrufe und speichert Änderungen
  direkt als replizierten State. Callout-Abbrüche akzeptieren die Dictionaries
  von FiveM. Lokalisierung, Entwicklerwerkzeuge und Feedback verwenden
  typisierte Werte. Feedback verwendet die Standard-TLS-Prüfung.
- Netzwerkantworten ohne Nutzdaten senden eine leere Argumentliste. Der
  Client registriert den Rückruf, bevor er die Anfrage an den Server sendet.
- Beim Serverstart registriert FivePD die vier eingebauten Berichtstypen mit
  ihrem festen Besitzer. In der Oberfläche werden fehlende Berichtsattribute
  und leere Listen für die Anzeige als leere Sammlungen behandelt.
- Die Oberfläche meldet die Bereitschaft ihrer Nachrichtenempfänger vor
  der Anzeige des Willkommensfensters. Menüaktionen senden JSON-Objekte.
  Der Fahrzeug-Spawner prüft die Auswahl und begrenzt die Wartezeit.
- Nach dem Start der Oberfläche liefert FivePD die Startmeldung bei Bedarf
  erneut. Das Willkommensfenster lässt sich mit `fivepd_welcome` in der
  F8-Konsole erneut öffnen, ohne den gespeicherten Status zurückzusetzen.
- Standortdaten werden nach der Client-Initialisierung gesendet. An
  eingetragenen MDT-, Fahrzeug- und Ausrüstungspunkten zeigt FivePD die
  passende Standardtaste an. Bestehende Dienst- und Department-Regeln gelten.
  Neue Kartenpunkte erben beim Speichern die ID ihres Departments.
- NPC-Auswahl sendet Netzwerk-IDs im von FivePD erwarteten Format. Die
  Handschellenaktion setzt beim zuständigen Client auch eine Fesselpose.
- Traffic Stops wählen ein besetztes NPC-Fahrzeug vor dem Streifenwagen.
  Der Server prüft Fahrer, Fahrzeug und Dienststatus vor dem Setzen des
  Stop-Status. Neue NPC-Wrapper überschreiben keinen vorhandenen Stop-Status.
- Der Fahrzeug-Spawner übergibt den vollständigen Parametersatz und wartet
  auf die Netzwerk-ID des neuen Fahrzeugs. Fahrzeugdatenbank und Menüauswahl
  bleiben unverändert.
- Neue Einsatzhistorien verwenden die ID des laufenden Einsatzes als
  Primärschlüssel. Die zugehörigen Benutzer werden mit demselben Vorgang
  gespeichert. SQL-Constraint-Fehler werden nicht mehr mit einer
  unterbrochenen Datenbankverbindung verwechselt.
- FivePD führt nach einem Startabbruch keine weiteren Bootstrap-Phasen aus.
  Die Aufgabenwarteschlange nutzt den regulären Enhanced-Server-Tick.
- Wenn ein Spielerprofil keine gültige Sprache gespeichert hat, verwendet
  FivePD die konfigurierte `DefaultLanguage`. Bestehende Profile werden
  dabei nicht geändert. Die Standardsprache muss weiterhin geladen sein.
- Legacy Patrol bringt die sieben Einsätze aus dem alten Paket und ergänzt
  das Streifenmenü um Gefängnisübergabe, Stationen, Garage, zusätzliche
  Hilfsdienste und weitere Werkzeuge. Siehe [Legacy-Patrol-Anleitung](LEGACY-PATROL.md).

## Installation

Die aktiven Server-Assemblies liegen unter `Libraries/FivePD.Server.Enhanced`.
Bei einem Update den alten Resource-Ordner außerhalb von `resources` sichern
und Version `2.0.0-enhanced.17` in einen neuen Ordner `fivepd` entpacken.
Enhanced bezieht `CitizenFX.Core.Server` und `System.Numerics.Vectors` aus
seinem Serverartefakt. Alte Referenzen bleiben im Quellpaket unter
`Compat/References` und `Compat/Legacy`.

1. Einen aktuellen **FiveM for GTAV Enhanced** Server verwenden. Enhanced ist
   Early Access; Client und Server müssen wegen Protokolländerungen aktuell
   gehalten werden.
2. Diesen Ordner als `resources/[local]/fivepd` installieren.
3. Die Werte aus `server.enhanced.example.cfg` in die echte `server.cfg`
   übernehmen und den eigenen Lizenzschlüssel eintragen.
4. In MySQL/MariaDB einen Benutzer anlegen und `Config/general.yaml` anpassen.
   Die Datenbank selbst wird beim ersten Start durch FivePD angelegt, sofern
   der Benutzer die nötigen Rechte besitzt. SQLite ist mit dem alten nativen
   FivePD-Provider unter Enhanced nicht verfügbar.
5. Bei einem Update die bestehende Konfiguration und `eula.txt` übernehmen.
   Bei einer Neuinstallation die EULA lesen und, falls du zustimmst,
   `EULA: TRUE` in `eula.txt` setzen. Den Cfx-Server vollständig neu starten
   und auf diese Meldungen achten.
   - `Found 1 manifest-declared addons` bei Verwendung des mitgelieferten Add-ons
   - `[FivePD:Enhanced] Player lifetime compatibility enabled.`
   - `FivePD bootstrapping has completed`

## Im Spiel prüfen

1. Mit einem neuen FivePD-Profil beitreten und auf das Willkommensfenster
   achten. Bei einem Profil, das es schon geschlossen hat, `fivepd_welcome`
   in F8 eingeben. FivePD 2.0 enthält keinen Editor für das Aussehen der Figur.
2. Im MDT unter **Settings → Locations** einen Punkt mit dem gewünschten Typ
   setzen. Vor Ort gelten standardmäßig `B` für MDT, `F10` für Fahrzeuge und
   `F11` für Ausrüstung. Departments auf der Karte definieren Einsatzgebiete
   und keine Fahrzeug- oder Ausrüstungspunkte. Zum Test des Einsatzgebiets
   Punkte auf der Department-Karte setzen, speichern und die Seite neu öffnen.
   Für die Menütests zuerst
   einem Department beitreten und `On Duty` gehen. Fahrzeuge und Loadouts
   müssen im MDT hinterlegt sein. Mit `F10` ein Polizeifahrzeug auswählen und
   bestätigen. Prüfen, ob es gespawnt wird und du darin Platz nimmst.
3. Zu Fuß nahe einem freien NPC `E` halten. Sobald der NPC angehalten hat,
   `X` drücken und **Detain / Release** wählen. Erneut wählen, um zu lösen.
4. Im als Polizeifahrzeug konfigurierten Modell hinter ein fahrendes
   NPC-Fahrzeug fahren. Linke Umschalttaste etwa eine halbe Sekunde halten.
   Je nach konfigurierter Wahrscheinlichkeit kann der NPC auch fliehen.
   Nach zwei getrennten Stops prüfen, ob beide mit eigener ID in der
   Einsatzhistorie gespeichert wurden und FivePD weiterhin läuft.

## MariaDB prüfen

Nach dem ersten erfolgreichen Start steht die Initialmigration `20251228`
in `__fivepd_migrations`. Das mitgelieferte `MARIADB-CHECK.sql` prüft,
welche der 31 erwarteten Tabellen vorhanden sind, und zeigt die Struktur der
Callout-Abteilungszuordnung. Eine leere Ausgabe unter `missing_table`
bedeutet, dass alle erwarteten Tabellen vorhanden sind.

`legacy_empty_history_ids` zählt Einträge, die durch den alten Fehler mit
leerer Historien-ID gespeichert wurden. Das Update funktioniert auch, wenn
dort `1` steht, und verändert keine vorhandenen Historien. Es benötigt keine
neue Migration. Die Abfragen ändern keine Daten.

```bash
mysql --protocol=TCP -h 127.0.0.1 -P 3306 -u fivepd_app -p -D fivepd < MARIADB-CHECK.sql
```

## Eigene Add-ons und Sprachen

Für jedes zusätzliche Add-on einen `fivepd_addon`-Eintrag in `fxmanifest.lua`
mit dem Pfad zu seiner `metadata.yaml` oder `metadata.json` ergänzen. Die
in `Assemblies` genannten DLLs und ihre Abhängigkeiten unter
`Libraries/FivePD.Server.Enhanced` ablegen. Jede Datei muss denselben
Basisnamen wie ihre Assembly haben. In `Files` aufgeführte Textdateien liegen
weiterhin relativ zur Add-on-Metadatei. AmbientEvents ist bereits eingerichtet.

Für eine zusätzliche Sprache einen `fivepd_localization`-Eintrag mit dem
Pfad zur JSON-Datei ergänzen.

## Neu bauen

Die Kompatibilitätsschicht ist bewusst klein und ihr Quellcode liegt unter
`Compat/`. Unter Windows kann sie so neu gebaut werden:

```powershell
powershell -ExecutionPolicy Bypass -File .\Compat\build.ps1
```

## Plattformhinweise

### Server-Listing und Port 30120

Bei `Cfx failed to reach the server at IP:30120` müssen TCP **und** UDP 30120
in Firewall, Router/NAT oder beim Hoster auf den Server zeigen. Von einem
externen Anschluss muss auch `http://PUBLIC-IP:30120/info.json` erreichbar sein.
Ist dieser Test erfolgreich, die Cfx-Abfrage scheitert aber dauerhaft, muss eine
strikte Firewall/DDoS-Protection zusätzlich alle aktuell veröffentlichten Cfx-
Ingress-Adressen aus `https://static.cfx.re/ips.txt` zulassen.

`sv_listingIpOverride` und `sv_listingHostOverride` sind keine allgemeine
Portfreigabe. Ohne vorgeschalteten Proxy oder mehrere öffentliche IPs bleiben
beide Variablen ungesetzt. Bei einem Proxy muss der Host-Override auf den
tatsächlich öffentlich erreichbaren Proxy zeigen; bei NAT/mehreren IPs darf
ein IP-Override nur die korrekte öffentliche IP enthalten.

- Enhanced verwendet .NET 10 statt Mono. Die FivePD-Binärdateien laufen über
  die CitizenFX-Fallback-API; die Kompatibilitätsschicht verwendet dieselbe API.
- NUI Strict Mode blockiert absichtlich Callback-Aufrufe aus fremden
  Ressourcen.
- Enhanced unterstützt nur seinen aktuellen Gamebuild. Kein Legacy-
  `sv_enforceGameBuild` in die Konfiguration übernehmen.
- Wenn der .NET-Sandbox-Validator eine konkrete FivePD-Abhängigkeit ablehnt,
  die vollständige Fehlermeldung aus der Serverkonsole sichern. Die Sandbox
  nicht dauerhaft global deaktivieren.

Offizielle Migrationshinweise:
https://docs.fivem.net/docs/developers/legacy-vs-enhanced/
