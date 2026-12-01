# Download & Import aus externen Systemen

Ein Abgleich mit einem externen System läuft in zwei Schritten:

1. **Download**: `dataCycle` holt die Daten über die Schnittstelle des Quellsystems und legt sie weitgehend unverändert als Rohdaten in der Staging-Datenbank ab (siehe [Systemarchitektur](/docs/architecture)).
2. **Import**: `dataCycle` wandelt die Rohdaten in Inhalte nach den `dataCycle`-Templates um und speichert sie.

## Änderungsprüfung

`dataCycle` prüft auf drei Stufen, ob sich ein Datensatz geändert hat. Stellt eine Stufe keine Änderung fest, wird der Datensatz nicht weiter verarbeitet.

1. **Rohdaten**: Der Download vergleicht jeden Datensatz mit den zuletzt gespeicherten Rohdaten. Nur Datensätze, deren Rohdaten sich geändert haben, verarbeitet der nächste Import. Manche Importer berücksichtigen zusätzlich das Änderungsdatum aus dem Quellsystem: Ist es älter als der letzte Download, gilt der Datensatz als unverändert.
2. **Umgewandelte Daten**: Der Import vergleicht das Ergebnis der Umwandlung mit dem des letzten Imports. Ist es gleich, wird der Inhalt nicht gespeichert.
3. **Gespeicherter Inhalt**: Beim Speichern wird der Inhalt mit seinem gespeicherten Stand verglichen. Ohne inhaltliche Änderung wird nichts gespeichert und keine neue Version in der Historie angelegt.

## Modi

| Modus      | Download                                                                                   | Import                                                                     |
| ---------- | ------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------- |
| Delta      | nur seit dem letzten Download geänderte Datensätze, sofern das Quellsystem das unterstützt | nur Datensätze, deren Rohdaten sich seit dem letzten Import geändert haben |
| Full Delta | alle Datensätze                                                                            | nur Datensätze, deren Rohdaten sich seit dem letzten Import geändert haben |
| Full       | alle Datensätze                                                                            | alle Datensätze, ohne Stufe 1                                              |
| Rebuild    | alle Datensätze                                                                            | alle Datensätze, ohne Stufe 1 und 2                                        |

- **Delta** ist der Standard für regelmäßige Abgleiche: schnell und mit wenig Datenvolumen. Kann ein Quellsystem keine Änderungen liefern, lädt auch Delta alle Datensätze herunter, importiert aber nur die geänderten.
- **Full Delta** ist für Quellsysteme gedacht, deren Abfrage nach Änderungen nicht jede Änderung meldet. Es lädt alle Datensätze herunter, der Import verarbeitet aber nur die, deren Rohdaten sich tatsächlich geändert haben. Der Import ist damit deutlich schneller als bei Full, erkennt aber nur Änderungen im Quellsystem.
- **Full** ist nötig, wenn sich auf `dataCycle`-Seite etwas geändert hat, etwa die Umwandlung oder das Mapping eines Importers: Die Rohdaten bleiben dann gleich, Delta und Full Delta würden die betroffenen Datensätze überspringen. Außerdem verarbeitet Full alle im Quellsystem gelöschten Datensätze erneut; Delta und Full Delta tun das je nach Importer nur für die seit dem letzten Lauf neu gelöschten.
- **Rebuild** gibt jeden Datensatz zum Speichern weiter, auch wenn sich das Ergebnis der Umwandlung nicht geändert hat. Gespeichert wird trotzdem nur, was vom gespeicherten Stand abweicht (Stufe 3). Nötig ist das nur, wenn gespeicherte Inhalte vom Ergebnis des Imports abweichen, ohne dass sich dieses geändert hat, etwa weil sie außerhalb des Imports verändert wurden.

Im Admin-Bereich lässt sich jeder Modus je externem System manuell starten. Geplante Abgleiche laufen nach einem Zeitplan, der pro Instanz festgelegt ist; jeder Eintrag darin bestimmt seinen Modus und läuft ohne Angabe als Delta. Jeder Modus kann geplant werden, z.B. täglich Delta und einmal pro Woche Full Delta.

## Änderungen an Feldern im Quellsystem

- Ein **neues Feld** wird nur übernommen, wenn der Importer es einem Attribut des Templates zuordnet; sonst wird es ignoriert.
- Fällt ein **Feld weg** oder wird es **umbenannt**, hängt es vom Importer ab, ob der bisher gespeicherte Wert erhalten bleibt oder geleert wird. Eine Umbenennung wirkt wie das Wegfallen des alten und ein neues Feld.
- Ändert sich der **Datentyp** eines Felds, wird der neue Wert übernommen, wenn der Importer ihn umwandeln kann. Besteht er die Validierung nicht, wird der Datensatz nicht gespeichert (siehe [Validierung](#validierung)).

Dass ein Quellsystem Felder hinzufügt, entfernt oder ihren Datentyp ändert, meldet `dataCycle` nicht automatisch.

## Validierung

Ein Importer kann einzelne ungültige Werte schon bei der Umwandlung verwerfen; der Datensatz wird dann ohne diese Werte importiert. Danach wird jeder Datensatz gegen sein Template validiert, z.B. auf Pflichtfelder und Formate. Schlägt diese Validierung fehl, wird der gesamte Datensatz nicht gespeichert: Der Inhalt behält seinen bisherigen Stand und der Fehler wird im Import protokolliert.
