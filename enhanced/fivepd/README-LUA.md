# FivePD Classic für FiveM Enhanced

Diese Resource ersetzt die FivePD-1.5.2-Client- und Serverlogik durch Lua 5.4. Sie verwendet das mitgelieferte Classic-MDT und die vorhandenen JSON-Kataloge für Streife, Einsatzstellen, Fragen, Fahrzeuge, Ausrüstung und Strafkataloge. Das Manifest verwendet OneSync und den strikten NUI-Callback-Modus.

## Installation

1. Einen aktuellen [FiveM-Server für GTA V Enhanced](https://docs.fivem.net/docs/server-manual/onboarding-guide-fivem-for-gtav-enhanced/) mit gültigem Cfx-Lizenzschlüssel einsetzen.
2. Den Ordner `fivepd` aus dem Lua-ZIP unter `resources/[local]` installieren. Bei einem Wechsel den bisher installierten FivePD-Ordner außerhalb von `resources` sichern und die Lua-Resource alleine aktivieren.
3. Die folgenden Zeilen in die Serverkonfiguration übernehmen. `group.admin` steht hier für die Gruppe, der du die FivePD-Verwaltung geben möchtest.

```cfg
set onesync on
add_ace group.admin fivepd.admin allow
ensure fivepd
```

4. Mit dem Enhanced-Client beitreten. Im MDT mit `B` eine Abteilung anlegen und beitreten. Danach mit `F11` in den Dienst gehen und einen Einsatz anfordern oder auf einen Dispatch warten.

Mit `config.json` → `allowlist: true` erhalten Administratoren und Spieler mit der ACE-Berechtigung `fivepd.access` Zugriff. Für freie Streife ohne Abteilung kann `set fivepd_require_department 0` vor `ensure fivepd` gesetzt werden. Fahrzeuge und Ausrüstung mit Rang- oder Abteilungsbindung erfordern weiterhin die passende Zuordnung in `config/vehicles.json` und `config/loadouts.json`.

## Bedienung

| Taste | Funktion |
|---|---|
| B oder F3 | Classic-MDT |
| F11 oder F6 | Streifenmenü |
| Z oder F4 | Dispatch und Verstärkung |
| Y | Einsatz oder den nächsten Verstärkungsruf annehmen |
| G | Einsatzstelle, Kennzeichenabfrage und Hilfsdienste |
| F9 | Automatischer Kennzeichenscanner |
| E halten | Einen NPC zu Fuß anhalten |
| E kurz | Einen gefesselten NPC in ein nahes Fahrzeug setzen |
| Linke Umschalttaste | Im Dienst ein NPC-Fahrzeug vor dem Streifenwagen markieren und das Blaulicht einschalten. FivePD bestätigt den Stillstand im HUD. Langes Halten beendet die Kontrolle und gibt das Fahrzeug frei. |
| X | NPC-Menü und Fahrzeugpositionierung bei Verkehrskontrollen |
| J / O / U | Ausweis prüfen, Route zur Übergabestelle setzen, NPC übergeben |
| Linke Umschalttaste + E | Nagelband neben einem Streifenwagen platzieren oder aufnehmen |
| Linke Strg-Taste und Numpad + / − | Tempomat und Geschwindigkeitsanpassung |

Die Streife enthält sieben Einsätze, Spieler-Verstärkung, NPC-Kontrollen und Gefangenenübergaben. Einsätze werden bei Annäherung aufgebaut. Hilfsdienste arbeiten je nach Dienst mit dem ausgewählten NPC, dem nächsten passenden Fahrzeug oder der Einsatzstelle. Die Besetzung von NPC-Fahrzeugen und das Setzen eines Spielers in den Streifenwagen erfolgen erst nach dem lokalen Laden des Fahrzeugs.

## Daten und Erweiterungen

Profile, Abteilungen, Ränge, Berichte und Tickets werden in `fivepd-lua-data-a.json` und `fivepd-lua-data-b.json` im Resource-Ordner gespeichert. Der Server benötigt dort Schreibzugriff. Beide Dateien gehören gemeinsam ins Backup. Die Resource wählt beim Start die jüngste lesbare Version. Officer-Profile werden per Rockstar-Lizenz zugeordnet, Dienst und laufende Einsätze sind sitzungsgebunden. Personen- und Kennzeichenabfragen beziehen sich auf die im aktuellen Serverlauf kontrollierten NPCs und Fahrzeuge.

Die mitgelieferte 1.5.2-SQLite-Datei ist leer. Für eine bereits befüllte SQLite-, MySQL- oder FivePD-2.0-Datenbank ist eine separate Migration nötig. Alte .NET-Plugins und zusätzliche Callout-DLLs brauchen eigene Lua-Ports. Discord-Integration, alte Nachrichten, die Sammellöschung und eigene Sprachpakete fehlen in dieser Version. Die eingebauten MDT-Abfragen und Streifenabläufe laufen eigenständig mit OneSync.

Die Lua-Serverabläufe wurden automatisiert und das originale MDT zusätzlich im Browser geprüft. Im Live-Test mit Enhanced-Server b177 und Enhanced-Client b176 liefen Serverstart, Beitritt, Profilanlage, Dienststatus, Streifenmenü und Classic-MDT. Der Streifenwagen wurde geladen, besetzt und bewegt. Im Einsatz „Domestic dispute“ führte der NPC seine konfigurierte Aufgabe aus. Anhalten, Ausweisprüfung, Fesseln, Freilassen und der Einsatzabschluss waren erfolgreich.

Mit zwei Enhanced-Clients wurden derselbe Streifenwagen und Einsatz-NPC synchronisiert. Der zweite Beamte konnte den zugewiesenen NPC sehen, während FivePD dessen Übernahme sperrte. Verstärkungsruf, Annahme der Route und Entfernen der Einsatzszene funktionierten auch beim zweiten Client. Einzelprüfungen der anderen Einsatztypen und Hilfsdienste stehen aus.

Mit Enhanced-Server b180 und Enhanced-Client b179 wurde die korrigierte Verkehrskontrolle mit NPCs aus dem laufenden Straßenverkehr geprüft. Die Fahrzeuge bremsten bis zum Stillstand. FivePD bestätigte den Halt. Nach der Freigabe konnte der NPC weiterfahren. Der Start über die linke Umschalttaste mit eingeschaltetem Blaulicht wurde ebenfalls geprüft.
