# FivePD 1.5.2 und Enhanced.18

Das installierbare Paket verwendet die originale 1.5.2-MDT-Oberfläche und die FivePD-2.0-Spiel- und Datenbankdienste. Es startet keine alten DLLs. Der bestehende 2.0-Datenbankstand bleibt erhalten. FivePD registriert die sieben nachgebauten Einsatztypen in `fivepd_callout_details`; die `AmbientEvents`-Demo wird nicht gestartet. Aktivierung und Abteilungsregeln verwaltest du weiterhin im 2.0-MDT.

## Neu in diesem Build

- **Classic-MDT `F3`:** Originale 1.5.2-Oberfläche mit demselben Konto wie im 2.0-MDT (`B`). Personen, Kennzeichen, Lizenzen und aktive Einsätze werden aus 2.0 abgefragt. Abteilungen und Rufzeichen verwenden die bestehende Konfiguration; Classic hat keine getrennte Anmeldung.
- **Classic-Akten:** Freie Berichte, Arrestberichte und Personen- oder Fahrzeugtickets landen mit ihren 1.5-Formularfeldern in derselben MySQL/MariaDB-Datenbank. Auch ohne zugeordneten 2.0-Einsatz lassen sie sich speichern. Sie erscheinen im Classic-Archiv beim Eigentümer. Classic-Akten sind nicht als neue 2.0-Berichte im modernen MDT sichtbar.
- **Original-Ausrüstung und Fragen:** `F6` enthält alle fünf klassischen Streifenfahrzeuge, drei Ausrüstungslisten mit Anbauteilen und Munition, sechs Fragen sowie die zehn alten Suchgegenstände in der ausgelieferten `Config/items.yaml`. Classic-Fahrzeuge und -Loadouts beachten den 2.0-Zugriffsmodus aus `Config/general.yaml` und die alten Rang-/Abteilungsregeln.
- **Sieben Einsätze:** Active Shooters, Mugging, Slow Vehicle, Unconscious Person, Parking Violation, Domestic Dispute und Trespassing. Die Einsatztypen haben Orte und passende NPCs oder Fahrzeuge. Die Szene wird erzeugt, wenn ein zugewiesener Beamter den Einsatzradius betritt. Die alten Namen und Szenen stammen aus den Callout-Paketen von FivePD und NorthCam18.
- **Streifenmenü `F6`:** Dienststatus, Empfang von Einsätzen, Stationsroute und optionaler Stationsteleport, Gefängnisübergabe, Garage, ID-Karte, Traffic-Stop-Positionierung, Nagelband, Heilung außerhalb von Einsätzen und Motor-an-Funktion. Die meisten Aktionen erfordern einen Dienststatus und eine Abteilung.
- **Karte und Garage:** Neun alte Stationspositionen, zehn Gefängnispunkte und die Paleto-Bay-Garage sind enthalten. Im MDT eingerichtete Gefängnispunkte haben Vorrang. Die Garage stellt ein Fahrzeug bereit, wenn Spieler in der Nähe sind und der Stellplatz frei ist. Von Spielern besetzte Fahrzeuge werden nicht automatisch gelöscht. Im Menü können FivePD-Admins die Garagenflotte zurücksetzen.
- **Fahrzeugfunktionen:** Tempomat, Positionieren und Beenden aktiver Traffic Stops und Anzeige der letzten bekannten Position, wenn ein Fahrzeug aus der Clientsicht verschwindet.
- **Hilfsdienste:** Das Classic-MDT leitet seine verfügbaren Buttons an die Enhanced-Dienste weiter. Feuerwehr, Luftrettung, Mechaniker, Gefangenentransport und Tierkontrolle sind zusätzlich im `F6`-Menü. Die modernen Dienste (Rettungswagen, Leichentransport, Abschleppdienst und Ride Share) bleiben im 2.0-System. Ein Hilfsdienst braucht ein geeignetes Ziel und kann serverseitig deaktiviert sein.

## Standardtasten

| Taste | Funktion |
|---|---|
| `F3` | Originales Classic-MDT öffnen; mit `Esc` schließen |
| `F6` | Legacy-Streifenmenü. Die 2.0-Menüs bleiben unverändert (`F4` Dispatch, `F10` Fahrzeuge, `F11` Ausrüstung, `B` MDT). |
| `O` | Route zum nächsten Gefängnispunkt, wenn ein festgesetzter NPC in der Nähe oder im Fahrzeug ist |
| `U` | NPC an einem Gefängnispunkt übergeben |
| `J` | Führerschein eines angehaltenen NPCs in der Nähe anzeigen |
| `K`, Numpad `+` / `-` | Tempomat einschalten und Geschwindigkeit einstellen |
| Pfeiltasten, `Q`, `E`, Rücktaste | Nach **Adjust traffic stop** Marker verschieben, drehen, bestätigen oder abbrechen |

## Konfiguration und Grenzen

In `LegacyPatrol/layout.json` stehen die öffentlichen Standortdaten. `stationBlips` schaltet die Stationssymbole ein; im Spiel lassen sie sich mit `fivepd_legacy_station_blips` umschalten. `stationTeleport` kann serverseitig deaktiviert werden. `spawnOnJoin` ist bewusst `null`, damit FivePD keine andere Spawn- oder Charakter-Ressource beeinflusst. Wer den alten Startteleport ausdrücklich will, setzt dort eine Position mit `x`, `y`, `z` und optional `heading`. `ignoreAmbientAi` ist standardmäßig aus.

`LegacyPatrol/stock/` enthält die ursprünglichen Kataloge. Weil die alte SQLite-Datei keine Abteilungen enthält, sind die Ausstattungen für alte Abteilungs-IDs `18` und `19` zunächst gesperrt. Prüfe mit `SELECT Id, Name FROM fivepd_departments ORDER BY Id;`, welche neuen IDs du eintragen willst. Erst danach z. B. `{"18":4,"19":7}` in `LegacyPatrol/stock/department-map.json` setzen. Das ist nur ein Beispiel: Die alten Zahlen werden niemals automatisch als aktuelle IDs interpretiert. Rangnamen wie `Officer I` müssen im eigenen Enhanced-Department vorhanden sein.

Festnehmen, Einsteigen, Alkohol- und Drogentests, ALPR, Szenenmanagement und die 2.0-Abteilungsverwaltung bleiben erhalten. Die portierten Einsätze und Dienste sind Neuimplementierungen; die alten Plugin-DLLs, das 1.x-Bewerbungsverfahren, der alte Admin-Code, alte Mitteilungen und die 1.x-Sammellöschung wurden nicht übernommen. Ränge und Serverrollen können weiterhin im 2.0-MDT verwaltet werden. Die Suchgegenstände behalten ihre Fundorte und den Illegal-Status; Enhanced übernimmt nicht die alten Zufallsgewichte. Die bereitgestellte SQLite-Datei war leer (keine Spieler, Abteilungen oder Akten), deshalb werden keine 1.x-Zeilen importiert.

## MySQL/MariaDB prüfen

Eine bestehende Enhanced-Datenbank weiterverwenden und das vollständige Schema **nicht** erneut importieren. Die App legt beim ersten Öffnen des Classic-MDT `fivepd_classic_records` in der bestehenden Datenbank an, sofern es noch fehlt. Der Datenbankbenutzer braucht für die erste Anlage in diesem Schema `CREATE` und die für den Fremdschlüssel nötigen Rechte auf `fivepd_users`. Danach genügen für die Classic-Tabelle `SELECT`, `INSERT` und `DELETE`; Namensänderungen nutzen das vorhandene `UPDATE`-Recht auf `fivepd_users`. Kein Root-Konto im FivePD-Konfigurationsfile eintragen.

Führe auf dem Linux-Host im normalen Terminal aus (nicht in txAdmin):

```sh
mysql --protocol=TCP -h 127.0.0.1 -P 3306 -u fivepd_app -p -D fivepd
```

Nach einmaligem Öffnen von `F3` zeigt Folgendes, ob du das richtige Schema verwendest und die Classic-Tabelle angelegt wurde:

```sql
SELECT DATABASE(), CURRENT_USER();
SHOW TABLES LIKE 'fivepd_classic_records';
SELECT Kind, COUNT(*) AS Anzahl FROM fivepd_classic_records GROUP BY Kind;
```

`Kind`: `0` freier Bericht, `1` Arrestbericht, `2` Personenticket, `3` Fahrzeugticket. Eine leere Ergebnisliste der letzten Abfrage ist bei einem neuen Archiv normal. Die mitgelieferte `MARIADB-CHECK.sql` kontrolliert zusätzlich das 2.0-Basisschema.

## Im Spiel testen

1. Stelle sicher, dass nur die neue Ressource `fivepd` aktiv ist. Sichere deinen bestehenden Ordner, übernimm deine private `Config/general.yaml`, `eula.txt` und eigene Änderungen gezielt. Übernimm nicht den gesamten alten `Libraries`-Ordner. Nach dem Start muss FivePD das LegacyPatrol-Add-on registrieren. Die migrierte `Config/items.yaml` kannst du mit deinem eigenen Katalog zusammenführen.
2. Tritt einer Abteilung bei, öffne `F6`, gehe in den Dienst und schalte den Einsatzempfang ein. Wähle im MDT bei Bedarf einen Legacy-Einsatz manuell aus und fahre in den markierten Bereich. Prüfe, ob die zur Beschreibung passenden NPCs bzw. Fahrzeuge erscheinen.
3. Halte einen NPC an und prüfe `J`. Setze ihn fest und nimm ihn mit. `O` soll zur Übergabe führen, `U` am Gefängnispunkt den NPC übernehmen. Anschließend den Arrestbericht wie gewohnt im MDT schreiben.
4. Fahre zur Paleto-Bay-Garage und nimm ein Fahrzeug über `F6`. Prüfe den nächsten verfügbaren Wagen, wenn du den Stellplatz verlassen hast. Platziere und entferne ein Nagelband an einem verfügbaren Streifenwagen.
5. Starte einen Traffic Stop. Positioniere das Fahrzeug über **Adjust traffic stop** und bestätige mit `E`. Prüfe danach Tempomat und die zusätzlichen Dienste an einem passenden NPC oder Fahrzeug.
6. Schließe das 2.0-MDT, öffne `F3`, prüfe eine Personen- bzw. Kennzeichensuche und speichere einen Testbericht. Schließe mit `Esc` und öffne erneut: Der Bericht muss noch da sein. Prüfe auch, dass `B` anschließend das 2.0-MDT öffnet.
