# dataCycle CORE

## 26.12.02 - 2026-12-04

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Anmeldung und Inhaltssperren
- Bildverarbeitung
- Echtzeitverbindungen

### Für die Redaktion

- **Behoben** (Oberfläche): Die Volltextsuche über alle Sprachen berücksichtigt jetzt die für die Installation konfigurierten Sprachen. Bisher durchsucht sie diese nicht durchgängig korrekt.

### Für Admins

- **Verbessert** (Administration): Administrator:innen sehen in jedem Bereich des Administrations-Dashboards die Anzahl der Module. Fremde Module sind zunächst eingeklappt.
- **Behoben** (Import/Export): Importe überspringen jetzt Einträge ohne ID im Quellsystem. Solche Einträge konnten bisher die regelmäßige Datenübernahme beeinträchtigen.
- **Behoben** (Import/Export): Wird eine Sprache eines importierten Inhalts im Quellsystem gelöscht, entfernt der Bereinigungslauf jetzt auch die daraus automatisch erzeugten Übersetzungen. Bisher blieben diese ohne ihren ursprünglichen Inhalt zurück; anderweitig entstandene Übersetzungen bleiben erhalten.

### Für API-User & Agenturen

- **Geändert** (API): API-User erhalten erzeugte API-Adressen jetzt ohne Subversions-Präfix; die Unterstützung für API-Subversionen entfällt, bestehende Anfragepfade mit einem solchen Präfix werden vorerst weiterhin angenommen und das Präfix ignoriert. Außerdem liefert die Sync-API unter `GET /api/sync/v1/things/deleted` gelöschte Inhalte wieder aus, statt bei Seiten mit gelöschten Inhalten mit einem Serverfehler zu antworten; Integrationen mit zusätzlichen Pfad-Präfixen bitte auf die regulären API-Pfade umstellen.

### Weitere Korrekturen

- Die Videovorschau beim Hochladen wird nicht mehr durch die Sicherheitseinstellungen des Browsers blockiert.
- Die Markierung für neue Release Notes passt optisch zum Hintergrund des Seitenmenü-Buttons.

## 26.12.01 - 2026-12-01

### Das Wichtigste

#### Texte mit dem compliancePixie prüfen

_Redaktion · KI_
Redakteur:innen können Textfelder jetzt mit dem compliancePixie auf Anforderungen der EmpCo-Richtlinie prüfen, die unter anderem Umweltwerbung regelt. Das Pixie liefert Formulierungsvorschläge zur Überarbeitung der Texte.

#### Dubletten mit KI beurteilen

_Redaktion · KI_
Das duplicatePixie unterstützt jetzt dabei, mehrfach vorhandene Inhalte zu erkennen. Es speichert seine Beurteilungen; eine Begründung lässt sich als Hinweis beim Darüberfahren anzeigen.

#### Ältere Versionen gezielter vergleichen

_Redaktion · Oberfläche_
Redakteur:innen können Versionen eines Inhalts jetzt auch dann teilweise vergleichen, wenn sich das Datenmodell dazwischen ändert. Statt den gesamten Vergleich abzubrechen, markiert die Historie nur die Felder, die sich nicht vergleichen lassen.

#### Mehrere Bedingungen für dasselbe Merkmal kombinieren

_API-User · API_
API-User können jetzt beliebig viele Bedingungen für dasselbe Merkmal mit UND verknüpfen. So lassen sich beispielsweise Touren mit „Kondition bis 3“, „Technik bis 5“ und „Landschaft ab 4“ gemeinsam filtern. Bestehende Anfragen bleiben gültig.

#### Release Notes direkt in dataCycle lesen

_Redaktion · Oberfläche_
Alle Nutzer:innen finden Änderungen jetzt im Seitenmenü unter „Ressourcen > Release Notes“. Die Seite gliedert die Informationen nach dataCycle, Modulen und Kundenprojekt und zeigt die jeweils eingesetzten Versionen. Noch nicht angezeigte Release Notes öffnen sich beim Aufruf; bereits gelesene Versionen bleiben zunächst zugeklappt.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Rollenrechte für Verwaltungsfunktionen
- Filterbedingungen von Endpoints
- Filter auf verknüpfte Inhalte in der APIv4
- Verarbeitung von API-Filterparametern
- Bearbeitbarkeit technischer Inhaltsmerkmale
- Verfügbarkeit und Dateiformate von Reports

### Für die Redaktion

- **Neu** (Oberfläche): In der Historie lassen sich alle Inhaltsblöcke gemeinsam auf- und zuklappen. Außerdem zeigt der Versionsvergleich Karten von Inhaltsblöcken wieder korrekt an; bisher fehlten diese beim Vergleich.

- **Verbessert** (Oberfläche): Ergebnislisten im Dashboard laden jetzt nach dem übrigen Seitenaufbau. Auch die Anzeige der Zugehörigkeit zu Inhaltssammlungen benötigt weniger Abfragen, wodurch Ergebnisse gespeicherter Suchen schneller erscheinen.

- **Verbessert** (KI): Pixies sind durch einheitliche Namen sowie eigene Icons und Farben leichter zu unterscheiden. Ein Teaser steht jetzt als eigener Block zur Verfügung.

- **Verbessert** (KI): Das aiCockpit, die Startseite einer Installation für KI-Chats und Workflows, zeigt ein überarbeitetes Design mit angepasster Schrift und Gestaltung.

- **Behoben** (Oberfläche): Jährliche Terminserien bleiben jetzt auch in Schaltjahren am vorgesehenen Datum. Bisher konnten Termine dadurch am falschen Tag liegen und im Terminfilter fehlen.

- **Behoben** (Oberfläche): Terminfilter, Kopfbereich der Detailansicht und Ergebniskacheln berücksichtigen jetzt Overlays – abweichende Werte, die importierte Werte überschreiben oder ergänzen, ohne das Original zu verändern. Bisher werteten diese Bereiche teilweise die ursprünglichen statt der tatsächlich gültigen Termine aus.

- **Behoben** (Oberfläche): Redakteur:innen können bei Öffnungszeiten mit Overlay jetzt auch die Uhrzeit eingeben. Bisher fehlte dieser Bereich, sodass Einträge ohne Uhrzeit beim Speichern verloren gingen.

- **Behoben** (Oberfläche): Beim Speichern weist dataCycle jetzt auf Inhaltsblöcke hin, die an ihrer Position nicht mehr erlaubt sind. Bisher brach das Speichern mit einem allgemeinen Serverfehler ab, ohne den betroffenen Block zu nennen.

### Für Admins

- **Neu** (Administration): Administrator:innen können Benutzergruppen jetzt das Recht geben, über die Benutzer-API neue Benutzer:innen anzulegen. Mitglieder einer entsprechend berechtigten Gruppe können diese Möglichkeit für automatisierte Abläufe nutzen.

- **Neu** (Import/Export): Administrator:innen können bestimmte Quellsysteme von der automatischen Geoverortung ausnehmen. Die Inhalte dieser Quellsysteme behalten damit deren eigene Geoverortung.

- **Neu** (Import/Export): Bereinigungsläufe – Läufe über den Bestand, die Daten nachträglich entfernen oder ergänzen – lassen sich jetzt auf ein Präfix der ID im Quellsystem begrenzen.

- **Neu** (Import/Export): Die Dokumentation beschreibt jetzt die Import-Modi Delta, Full, Full Delta und Rebuild. Administrator:innen finden dort auch, dass Full Delta den gesamten Bestand lädt, aber nur geänderte Inhalte importiert.

- **Verbessert** (Import/Export): Der Import großer Klassifizierungsbäume ist deutlich schneller. Das verkürzt auch Läufe, bei denen sich die Klassifizierungen im Quellsystem nicht ändern.

- **Verbessert** (Import/Export): Importierte Inhalte werden bei einer Verschiebung ihrer zugrunde liegenden Importdaten nicht mehr unnötig erneut gespeichert. Dadurch entfallen vermeidbare Aktualisierungen.

- **Behoben** (Import/Export): Einzelimporte und mengenbegrenzte Läufe verändern jetzt nicht mehr den Fortschrittszeitpunkt eines vollständigen Imports. Bisher konnte der nächste Delta-Import dadurch bereits geladene Inhalte überspringen.

- **Behoben** (Import/Export): Beim Import von Klassifizierungsbäumen entstehen jetzt keine weiteren leeren Kopien, wenn einem bestehenden Baum die ID im Quellsystem fehlt. Bereits vorhandene Kopien ohne diese ID werden zusammengeführt.

- **Behoben** (Import/Export): Unveränderte Klassifizierungsbäume behalten beim Import ihre Erstellungs- und Änderungszeitpunkte. Bisher meldete die Sync-API sie nach jedem Import erneut als geändert.

- **Behoben** (Import/Export): Wird ein Inhalt im primären Quellsystem gelöscht, berücksichtigen beide Löschverfahren jetzt einen aktiven Import aus einem anderen Quellsystem für die Übergabe. Bisher konnte derselbe Inhalt je nach konfiguriertem Verfahren erhalten bleiben oder gelöscht werden.

- **Behoben** (Import/Export): Die Kennzeichnung automatisch geoverorteter Inhalte bezieht sich jetzt auf die tatsächlich berechneten Koordinaten. Importierte oder nicht mehr zutreffende Kennzeichnungen werden entfernt, damit sie nicht fälschlich eine Geoverortung durch die eigene Installation anzeigen.

- **Behoben** (Administration): Beim Löschen, Zusammenführen und Verschieben von Klassifizierungen sowie bei der Art ihrer Verknüpfung werden fehlerhafte Beziehungen korrigiert. Auch bestehende betroffene Beziehungen werden berichtigt.

- **Behoben** (Administration): Nach dem Zusammenführen oder Löschen einer Klassifizierung werden gespeicherte Suchen jetzt auch für Grafana-Dashboards aktualisiert. Bisher konnten diese Dashboards andere Ergebnisse zeigen als dieselbe Suche in dataCycle.

- **Behoben** (Import/Export): Neue Klassifizierungen ohne vorgegebene Reihenfolge werden unter gleichgeordneten Klassifizierungen jetzt nach Namen sortiert. Bisher konnte ihre Reihenfolge zwischen gleichen Importläufen wechseln.

### Für API-User & Agenturen

- **Geändert** (API): Bei einem Datenbankausfall beantwortet die API Anfragen jetzt mit HTTP 503 statt mit einem allgemeinen Serverfehler. Integrationen bitte auf die Behandlung dieses Statuscodes prüfen.

- **Geändert** (API): Nicht lesbare mehrteilige Datei-Uploads werden jetzt mit HTTP 400 statt HTTP 500 beantwortet. Integrationen bitte auf die Behandlung fehlerhafter Upload-Anfragen prüfen.

- **Neu** (API): API-User können mit `dc:originalUrl` jetzt einen Link auf die unverarbeitete Bilddatei abrufen.

- **Neu** (API): Filter für Quellsysteme akzeptieren neben der installationsabhängigen UUID jetzt auch die Kennung des Systems, beispielsweise `eyebase`. Damit lassen sich Filter über mehrere Installationen hinweg verwenden; bestehende UUID-basierte Filter bleiben gültig.

- **Neu** (KI): Integrationen können die Kacheln des aiCockpits jetzt mit einem OAuth-Zugriffstoken mit dem Berechtigungsumfang `ai_cockpit` abrufen. Damit ist der Abruf ohne eine browserbasierte Sitzung möglich.

- **Behoben** (API): Die APIv4 erhält jetzt die sprachabhängige Reihenfolge übersetzbarer Inhaltsblöcke. Bisher konnten Blöcke, die nur in einer Fremdsprache vorhanden sind, am Ende statt an der übergebenen Position erscheinen.

- **Behoben** (API): Bei der Übergabe einer Seite an die Redaktion behalten wiederverwendbare Inhaltsblöcke ihre Zuordnung zum Quellsystem, wenn sie auch in anderen Inhalten verwendet werden. Bisher konnten sie dabei ihre ID im Quellsystem verlieren und ließen sich anschließend nicht mehr in weitere Seiten einbinden.

- **Behoben** (API): Verschachtelte gespeicherte Suchen werden jetzt in der Sprache der Anfrage ausgewertet. Bisher konnten dadurch passende Inhalte in anderssprachigen Suchergebnissen fehlen.

- **Behoben** (API): Die APIv4 liefert bei Klassifizierungen ohne URI, also ohne hinterlegte eindeutige Adresse, jetzt den Namen als Ersatzwert. Bisher blieb die entsprechende Ausgabe leer.

### Weitere Korrekturen

- Nach der Abmeldung führt der Aufruf von Grafana oder Open WebUI, der Chat-Anwendung im aiCockpit, jetzt zur Anmeldung statt zu einem Serverfehler.
- Die Sync-API ist in der Zugriffsprotokollierung jetzt als eigene API erkennbar.
- Beim Wechsel des primären Quellsystems werden veraltete Verweise auf die bisherigen Importdaten entfernt.
- Bei einem einzelnen Veranstaltungstermin blendet die Bearbeitungsmaske die ausgeschlossenen Termine aus.
- Das Dashboard sortiert Inhalte wieder in allen Sprachen nach Namen.
- Die Auswahlliste des Klassifizierungsfilters bleibt innerhalb ihres Bereichs im Dashboard.
- Links in der JSON-Ansicht der Verwaltung öffnen sich wieder korrekt.
- Für BMP-, PSD- und ICO-Bilder werden nicht unterstützte Bildvarianten übersprungen.
- Beim Kopieren von Inhaltsblöcken werden noch nicht fertig geladene Blöcke nicht erneut kopiert.
- Fehlerhafte Anfrageparameter und nicht korrekt codierte Suchtexte führen zu einer Fehlerantwort statt zu einer leeren Serverfehlerseite.
- Die Anmeldung mit externem Konto verwendet in ihrer maschinenlesbaren Konfiguration jetzt durchgehend das Protokoll der ausstellenden Installation.

## 26.11.01 - 2026-11-01

### Das Wichtigste

#### KI-Chats mit dem dataCycle-Konto nutzen

_Redaktion · KI_
Mit dem aiCockpit, der Startseite einer Installation für KI-Chats und Workflows, steht eine gemeinsame Umgebung für die KI-Arbeit bereit. Die Chat-Anwendung Open WebUI nutzt dafür die Anmeldung über dataCycle, sodass kein zweites Benutzerkonto nötig ist. Den Zugang erhalten Benutzer:innen über Benutzergruppen; vergeben dürfen ihn nur Personen mit der Rolle Super-Administrator oder System-Administrator, die selbst die entsprechenden Rechte haben.

#### Zentraler Einstieg in Chats und Workflows

_Redaktion · KI_
Das aiCockpit hat jetzt eine eigene Startseite in dataCycle. Berechtigte Benutzer:innen erreichen darüber Chats und Workflows und sehen deren Status auf einen Blick.

#### Inhalte nach Bedeutung statt nur nach Stichworten finden

_API-User · API_
API-User können Inhalte jetzt nach inhaltlicher Ähnlichkeit filtern und sortieren. Damit lassen sich passende Inhalte auch dann finden, wenn sie nicht dieselben Stichwörter enthalten wie die Suchanfrage.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Benutzergruppen bei der Registrierung
- Anmeldung über externe Links
- Anmeldung über andere Anwendungen
- Erneute Anmeldung und Sitzungsdauer
- Anmeldepflicht für geschützte Bereiche
- Rechte für Klassifizierungen beim Anlegen und Bearbeiten
- Beschreibungen von Klassifizierungen
- Feldrechte für KI-Assistenten
- Freigaben für Datei-Downloads
- Zugang zu n8n
- Vergabe von Benutzergruppen
- Verbindliche Benutzerfilter
- Schutz von Datenbank-Zugangsdaten
- Ermittlung der IP-Adresse bei Anfragen

### Für die Redaktion

- **Neu** (Oberfläche): Bei der Auswahl verknüpfter Inhalte lässt sich jetzt nach Klassifizierungen filtern, etwa nach Tags bei der Bildauswahl. Benutzerfilter berücksichtigen dabei auch den jeweiligen Inhaltsblock.
- **Neu** (Oberfläche): Ausgewählte Punkte im Toureneditor sind jetzt farblich hervorgehoben, damit sie sich auf der Karte leichter erkennen lassen.
- **Neu** (KI): Das descriptionPixie, ein KI-Agent zum Befüllen von Feldern, erstellt Beschreibungstexte aus den bereits vorhandenen Daten eines Inhalts.
- **Neu** (KI): Das stockPixie erzeugt ein Bild für ein Bildfeld.
- **Neu** (KI): Das imageFinderPixie unterstützt die Suche nach passenden Bildern anhand inhaltlicher Ähnlichkeit.
- **Neu** (KI): Im aiCockpit zeigt die Chat-Kachel jetzt die letzten eigenen Chats aus Open WebUI, damit begonnene Gespräche leichter fortgesetzt werden können.
- **Neu** (KI): Im aiCockpit sind eigene und gemeinsame Workflows aus n8n sichtbar, einem Werkzeug für automatisierte Abläufe. Eigene Workflows lassen sich dort ein- und ausschalten; gemeinsame Workflows stehen zum Ausführen bereit.
- **Neu** (KI): Geeignete eigene und gemeinsame Workflows lassen sich im aiCockpit über „Ausführen“ starten, auch bei pausiertem Zeitplan. Die jeweilige Karte zeigt den Lauf bis zum Abschluss an.
- **Neu** (KI): Benutzer:innen können in Chats eigene n8n-Workflows anlegen und ändern. Ausführen lassen sich nur veröffentlichte Workflows.
- **Neu** (KI): Chats in Open WebUI können auf die eigenen n8n-Workflows der angemeldeten Person zugreifen.
- **Verbessert** (Oberfläche): Beim Hochladen mehrerer Dateien werden Dateien mit fehlenden Metadaten gekennzeichnet. Vollständig ausgefüllte Dateien lassen sich bereits speichern.
- **Verbessert** (KI): Pixies, die Bilder an ein KI-Modell schicken, verwenden dafür eine auf 2048 Pixel verkleinerte Bildversion. Damit können sie auch mit großen Originalbildern arbeiten, die bisher an der Dateigrößenbegrenzung scheiterten.
- **Behoben** (Oberfläche): „Inhalte vergleichen“ nutzt jetzt eine gemeinsame Sprache der beiden Inhalte. Bisher konnte der Vergleich mit einer Fehlermeldung abbrechen; außerdem wird die Kennzeichnung sprachabhängiger Änderungen an Inhaltsblöcken korrigiert.
- **Behoben** (Oberfläche): BMP- und SVG-Dateien lassen sich jetzt auch dann hochladen, wenn Auflösung oder Bildmaße geprüft werden. Bisher konnten diese Prüfungen den Upload verhindern.
- **Behoben** (Oberfläche): Beim Ändern des Inhaltstyps bleibt der Inhaltspool erhalten, also der Status „Aktuell“, „Entwurf“ oder „Archiv“. Bisher konnte ein Inhalt dabei seine Statuszuordnung verlieren.
- **Behoben** (Oberfläche): Benutzerfilter blenden bei der Auswahl nicht mehr sämtliche wiederverwendbaren Inhaltsblöcke aus. Passende Blöcke lassen sich wieder auswählen.

### Für Admins

- **Neu** (Administration): Administrator:innen können Klassifizierungsbäume mit übersetzbaren Beschreibungen versehen. APIv4 und der MCP-Server, der Zugang für KI-Assistenten zur APIv4, geben diese Beschreibungen mit aus, damit die Bedeutung der Bäume leichter erkennbar ist.
- **Neu** (Administration): Vertrauenswürdige Anwendungen für die Anmeldung mit externem Konto (OAuth) lassen sich jetzt unter `/oauth/applications` kennzeichnen, statt sie in einer Konfigurationsdatei aufzulisten. Die Verwaltung dieser Anwendungen verwendet außerdem die dataCycle-Oberflächengestaltung und zeigt eine Navigationsleiste zur Orientierung.
- **Neu** (Administration): Im Rohdatenbereich sind jetzt die Zeitpunkte der letzten Sichtung, der letzten Änderung und der Erstellung sichtbar.
- **Neu** (Import/Export): Eine zusätzliche Dublettenregel erkennt Kandidaten anhand ähnlicher Namen und einer gemeinsamen Klassifizierung. Damit lassen sich beispielsweise ähnlich benannte Veranstaltungsorte innerhalb desselben Orts eingrenzen.
- **Neu** (Import/Export): Ein Bereinigungslauf kann vergangene Veranstaltungen und deren nicht mehr benötigte Veranstaltungsorte archivieren. Veranstaltungen mit einem neuen zukünftigen Termin können wieder auf „Aktuell“ gesetzt werden.
- **Neu** (Import/Export): Ein Bereinigungslauf entfernt doppelte Referenzen, die eine bereits bestehende Importverknüpfung wiederholen.
- **Neu** (Import/Export): Bei der Übernahme eines importierten Inhalts in die lokale Pflege speichert dataCycle dessen externe Datei zuvor lokal. Die Datei steht damit auch nach dem Wechsel des führenden Systems zur Verfügung.
- **Verbessert** (Import/Export): Bei einem anhaltenden Fehler eines Quellsystems wird nach Ablauf der konfigurierten Wartezeit nur noch eine E-Mail pro Ausfall verschickt statt einer pro fehlgeschlagenem Lauf. Ein erfolgreicher Lauf setzt die Benachrichtigung zurück; optional sind Erinnerungen in einem festgelegten Intervall möglich.
- **Verbessert** (Import/Export): Nach einem Import werden die Benachrichtigungen an Zielsysteme mit weniger Aufwand vorbereitet. Die Aktualisierung zwischengespeicherter Inhalte wird dadurch nicht mehr von großen Warteschlangen verdrängt.
- **Verbessert** (Import/Export): Webhooks, automatische Benachrichtigungen an Zielsysteme bei Inhaltsänderungen, erzeugen weniger Folgeaufträge. Fehlgeschlagene Übertragungen bleiben für erneute Versuche verfügbar.
- **Behoben** (Import/Export): Webhooks für denselben Inhalt werden unabhängig von der Art der Änderung nacheinander übertragen. Bisher konnten sich unterschiedliche Aktionen bei gleichzeitiger Verarbeitung überschneiden.
- **Behoben** (Import/Export): Kommt dieselbe ID im Quellsystem innerhalb eines gelieferten Datenpakets mehrfach vor, hält dataCycle dafür nur einen Importstand vor. Bisher konnten doppelte Einträge entstehen.
- **Behoben** (Import/Export): Bei mehreren Zugangsdaten zu einem Quellsystem führt dataCycle die Importzeitpunkte jetzt getrennt. Bisher konnte ein Import mit einzelnen Zugangsdaten dazu führen, dass ein späterer gemeinsamer Lauf Änderungen übersah.
- **Behoben** (Import/Export): Wird eine Verknüpfung aufgehoben, werden beide betroffenen Inhalte aktualisiert und erneut exportiert. Bisher konnte auf einer Seite der Verknüpfung ein veralteter Stand erhalten bleiben.
- **Behoben** (Import/Export): Ändert ein Sammelimport Klassifizierungen, werden jetzt auch die zugehörigen Inhalte aktualisiert. Bisher konnten diese den bisherigen Stand behalten.
- **Behoben** (Import/Export): Die Bildverarbeitung blockiert Importe bei einer bestimmten Verarbeitungssperre nicht mehr dauerhaft. Bisher konnten Importläufe dadurch über längere Zeit stehen bleiben.

### Für API-User & Agenturen

- **Geändert** (API): Schreibanfragen an die Push-API werden abgewiesen, wenn die angegebene Sprache nicht der tatsächlich geschriebenen Sprache entspricht. Integrationen, die Sprachangaben mitsenden, bitte prüfen.
- **Geändert** (API): API-Filter mit Punkten im Filterschlüssel werden jetzt mit HTTP 400 abgewiesen. Bestehende Filteranfragen bitte auf solche Schlüssel prüfen.
- **Neu** (API): API-User können Übersetzungen über die Push-API auch als reine Sprachwerte schreiben, ohne zusätzliche sprachunabhängige Werte mitzusenden.
- **Neu** (API): Parameter einer Statistik-Abfrage können jetzt auch per POST übermittelt werden. Das ermöglicht umfangreichere Filter, ohne sie vollständig in der URL unterzubringen.
- **Neu** (API): Die Benutzer-API unterstützt die Suche nach Benutzer:innen anhand ihrer E-Mail-Adresse.
- **Neu** (API): Termin- und Zeitstempelfilter der APIv4 akzeptieren jetzt relative Datumsgrenzen. Damit lassen sich Zeiträume relativ zum jeweiligen Abruf angeben.
- **Neu** (API): SVG-Bilder können jetzt über die Bildausgabe von dataCycle abgerufen werden.
- **Verbessert** (API): Die Sync-API liefert bei einem Änderungsabruf den vollständigen aktuellen Bestand, wenn die gespeicherte Suche oder Inhaltssammlung seit `updated_since` geändert wurde. Damit werden auch ältere Inhalte übertragen, die erst durch diese Änderung zur Treffermenge gehören.
- **Verbessert** (KI): Der MCP-Server liefert kompaktere Antworten und stellt seine verfügbaren Werkzeuge schneller bereit. Die Ortsauflösung unterstützt mehr Fälle; allgemeine Hinweise enthalten keine Beispieldaten einzelner Installationen mehr.
- **Verbessert** (KI): KI-Assistenten erhalten über den MCP-Server besser begrenzte Such- und Werkzeugantworten, damit sie im verfügbaren Kontext des KI-Modells bleiben. Suchergebnisse enthalten außerdem einen Verweis auf den Inhalt im Backend und erreichen Modelle in Open WebUI nicht mehr doppelt.
- **Verbessert** (KI): Der MCP-Server fasst die Beschreibung eines Endpoints, einer veröffentlichten Inhaltssammlung oder gespeicherten Suche mit eigener API-Adresse, kürzer. Ausführliche Listen können KI-Assistenten bei Bedarf gesondert abrufen.
- **Behoben** (API): Beim Wechsel des führenden Systems über die Push-API werden Inhaltsblöcke jetzt mit umgestellt. Bisher konnte die Rückübernahme einer Seite erfolgreich sein, während ihre Inhaltsblöcke weiterhin nicht per API bearbeitbar waren.
- **Behoben** (KI): Der MCP-Server priorisiert Klassifizierungstreffer zuverlässiger, prüft Downloadformate passend zum Inhalt und unterscheidet gleichnamige Orte. Bisher konnten wichtige Treffer fehlen, unbrauchbare Downloadlinks entstehen oder mehrere Orte unbemerkt zusammengefasst werden.

### Weitere Korrekturen

- Breite und Höhe animierter sowie verlustfrei gespeicherter WebP-Bilder werden jetzt erkannt.
- Nach dem Schreiben von Bildmetadaten bleibt die Dateiprüfsumme passend zur gespeicherten Datei.
- Die Rechteübersicht zeigt eine verständliche Bezeichnung für die Aktion des Benutzerrollenfilters.
- Nicht bearbeitbare Listenfelder werden in der Bearbeitungsmaske angezeigt.
- Schaltflächen zum Öffnen, Schließen und Umschalten reagieren bereits, bevor alle Bilder geladen sind.
- Produkte ohne Herstellerfeld lassen sich in der Inhaltsauswahl anzeigen.
- Beim Zurücksetzen einer Bearbeitungsmaske löst die geleerte Inhaltsauswahl keine unnötige Prüfung mehr aus.
- Das Leeren der Klassifizierungen eines Inhaltsblocks über den übergeordneten Inhalt entfernt diese jetzt vollständig.
- Eine anders geschriebene ID desselben Inhaltsblocks führt nicht mehr dazu, dass der Block verloren geht.
- Nicht lesbare PDF-Seiten verhindern nicht mehr die Texterkennung der übrigen Seiten.
- Fehler beim Datei-Download werden auch ohne festgelegtes Ausgabeformat korrekt behandelt.
- Ist eine Datei bereits eindeutig einem anderen Inhalt zugeordnet, nennt die Fehlermeldung diesen Konflikt.
- Webseiten und Produkte haben eigene Icons für ihren Inhaltstyp.
- Statische Fehlerseiten erscheinen in der Sprache des Browsers.
- Kartenaufrufe an Maptoolkit ergänzen einen konfigurierten API-Schlüssel, wenn die URL noch keinen enthält.
- Gruppen von Overlay-Feldern ohne Filter erhalten kein funktionsloses Aufklappverhalten mehr; Overlays sind abweichende Werte, die importierte Werte überschreiben, ohne das Original zu verändern.

## 26.10.01 - 2026-10-01

### Das Wichtigste

#### Inhalte über die ID im Quellsystem finden

_API-User · API_
API-User können Inhalte über die APIv4 jetzt nach ihrer ID im Quellsystem filtern, etwa nach einer Feratel-ID. Der Filter kann sowohl den Wert der ID als auch die Kennung des Quellsystems berücksichtigen.

#### Veranstaltungsanzahl pro Tag abfragen

_API-User · API_
API-User können für Kalenderansichten mit einer Statistik-Abfrage abrufen, wie viele Veranstaltungen an jedem Tag eines Zeitraums stattfinden. Damit entfällt das Laden und Zählen aller Veranstaltungen in der Website oder App.

- Mehrtägige und wiederkehrende Termine zählen an jedem Tag, an dem sie stattfinden.
- Mehrere Termine derselben Veranstaltung an einem Tag zählen an diesem Tag nur einmal.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Anmeldung über externe Links
- Rechteprüfung beim Erstellen und Ändern externer Links

### Für die Redaktion

- **Verbessert** (KI): Bei der Anmeldung am aiHangar, der KI-Plattform von dataCycle mit Portal und Marktplatz für Agenten und Workflows, entfällt die zusätzliche Zustimmungsabfrage für den Zugriff mit dem dataCycle-Konto.
- **Behoben** (Oberfläche): Redakteur:innen können die Verknüpfung eines wiederverwendbaren Inhaltsblocks jetzt unmittelbar nach dem Verknüpfen lösen. Bisher stand die Schaltfläche nicht sofort bereit.

### Für Admins

- **Neu** (Administration): Administrator:innen können für die Anmeldung mit externem Konto (OAuth) jetzt auch lokale Rücksprungadressen über unverschlüsseltes HTTP konfigurieren. Das ermöglicht Anwendungen, die nach der Anmeldung auf denselben Rechner zurückführen.
- **Behoben** (Administration): Administrator:innen können CSV-Dateien mit Zuordnungen jetzt auch dann vollständig importieren, wenn jede Zeile eine Zuordnung enthält. Bisher wurde dieses Dateiformat nicht korrekt übernommen.
- **Behoben** (Administration): Wenn Administrator:innen die Einstellung für ausgeblendete Zuordnungen an einem Klassifizierungsbaum ändern, werden davon abhängige berechnete Felder der betroffenen Inhalte jetzt aktualisiert. Bisher konnten dort veraltete Werte stehen bleiben.
- **Behoben** (Import/Export): Installationsspezifische Einstellungen eines Quellsystems bleiben jetzt erhalten, wenn ein Modul ein Quellsystem mit derselben Kennung mitbringt. Bisher konnten sie überschrieben werden und dadurch Importe etwa aus Outdooractive scheitern.

### Für API-User & Agenturen

- **Behoben** (API): API-User können die Schema-Abfrage jetzt auch dann nutzen, wenn eine einzelne Referenz auf die Definition eines Inhaltsblocks ins Leere zeigt. Bisher scheiterte dadurch die gesamte Abfrage.
- **Behoben** (API): API-User können bei `/api/v4/things/deleted` jetzt `page[limit]` verwenden und erhalten passende Links zum Blättern. Bisher führte der Parameter zu einem Fehler; außerdem fehlten die Seitenlinks.
- **Behoben** (API): Kann eine über die Push-API übermittelte Datei nicht geladen werden, erhalten API-User jetzt eine entsprechende Fehlermeldung der Push-API. Bisher wurde dieser Fehler nicht korrekt als solcher zurückgemeldet.

### Weitere Korrekturen

- Bei deaktiviertem Import werden IDs im Quellsystem nicht mehr verändert.
- Die Bezeichnung des Berechtigungsbereichs für die Push-API wird jetzt übersetzt angezeigt.

## 26.09.04 - 2026-09-24

### Weitere Korrekturen

- In der Suchhistorie lässt sich die nächste Seite jetzt laden; bisher schlug das Nachladen fehl.

## 26.09.02 - 2026-09-24

### Das Wichtigste

#### Inhaltsblöcke verknüpfen statt kopieren

_Redaktion · Oberfläche_
Die Redaktion kann Inhaltsblöcke, etwa Textblöcke, jetzt als wiederverwendbare Inhaltsblöcke auf mehreren Inhalten verknüpfen. Änderungen am Block gelten damit überall, wo er verknüpft ist. Wer eine unabhängige Fassung braucht, kann einen Inhaltsblock auch kopieren – einschließlich neuer oder noch bearbeiteter Blöcke aus der aktuellen Bearbeitungsmaske.

#### Export-Status im Dashboard filtern

_Redaktion · Oberfläche_
Die Redaktion kann Inhalte im Dashboard jetzt nach ihrem Export-Status filtern. Damit lässt sich die Ergebnisliste gezielt auf Inhalte mit dem gesuchten Status eingrenzen.

#### KI-Assistenten Zugang zur APIv4 geben

_API-User · KI_
API-User können die APIv4 jetzt über einen MCP-Server nutzen, den Zugang für KI-Assistenten zur APIv4 einer Installation. Damit können KI-Assistenten Inhalte über diesen Zugang abfragen.

#### Vollständigen Bestand laden, nur Änderungen importieren

_Admins · Import/Export_
Administrator:innen können Importe jetzt im Modus „Full Delta“ ausführen. Dabei lädt dataCycle den gesamten Bestand aus dem Quellsystem, importiert aber nur geänderte Inhalte.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Zugriff auf Anleitungen
- Zugriff auf gespeicherte Suchen über die API
- Schutz von Konfigurationsdateien

### Für die Redaktion

- **Neu** (KI): Die Redaktion erhält die Kennzeichnung „KI-Agent“ und zusätzliche Felder im zugehörigen Dialog. Eine neue Dokumentationsseite erklärt den KI-Agenten.
- **Neu** (KI): Maschinell befüllte Felder können jetzt mit einem KI-Agenten gekennzeichnet werden.
- **Verbessert** (Technik/Performance): Suchen liefern Ergebnisse schneller, weil dataCycle vorhandene Suchindizes gezielter nutzt.
- **Behoben** (Oberfläche): Beim Ermitteln möglicher Dubletten vergleicht dataCycle Namen jetzt innerhalb derselben Sprache. Bisher konnten Namen aus unterschiedlichen Sprachen miteinander verglichen werden.

### Für Admins

- **Geändert** (Administration): Berechnungen, deren Parameter erst später berechnet werden, werden jetzt abgewiesen. Bestehende Berechnungsdefinitionen bitte auf die Reihenfolge ihrer Abhängigkeiten prüfen.
- **Geändert** (Administration): Namen von Templates, also technischen Definitionen von Inhaltstypen mit ihren Feldern, dürfen sich nicht mehr auf dieselbe interne Bezeichnung abbilden. Template-Namen bitte auf solche Überschneidungen prüfen.
- **Neu** (Import/Export): Administrator:innen können im Importschritt festlegen, welcher Inhalt einer Dublettengruppe beim Laden aus dem Quellsystem erhalten bleibt.
- **Verbessert** (Import/Export): Bei Änderungen an verknüpften Inhalten verarbeitet dataCycle Webhooks, also automatische Benachrichtigungen an Zielsysteme, gebündelt.
- **Behoben** (Import/Export): Beim Zusammenführen von Dubletten können jetzt auch zwei IDs im selben Quellsystem übernommen werden. Bisher verhinderte diese Konstellation das Zusammenführen.
- **Behoben** (Import/Export): Der Import aus Contwise berücksichtigt die umbenannten Felder für Anreiseinformationen. Bisher wurden diese Felder unter ihren neuen Namen nicht erkannt.
- **Behoben** (Import/Export): Bei Bildern aus Quellsystemen erkennt dataCycle das Dateiformat jetzt anhand des URL-Pfads oder des Dateiinhalts. Bisher konnte die Formaterkennung bei solchen Bildern fehlschlagen.
- **Behoben** (Import/Export): Exportfilter werden jetzt über beide unterstützten Konfigurationsschlüssel erkannt und vor dem Einplanen eines Webhooks geprüft. Bisher konnte der vorgesehene Filter unberücksichtigt bleiben.

### Für API-User & Agenturen

- **Geändert** (API): APIv4-Anfragen mit falsch aufgebauten Filterstrukturen werden jetzt mit HTTP 400 abgewiesen. Integrationen bitte auf korrekt aufgebaute Filter prüfen.
- **Verbessert** (API): Bei ungültigen Sortierangaben nennt die Fehlermeldung jetzt den betroffenen Sortierparameter, damit API-User die Anfrage gezielter korrigieren können.
- **Behoben** (API): API-User können `notIn` jetzt auch für boolesche Zusatzfelder verwenden, also Felder mit Ja/Nein-Werten. Bisher führte dieser Filter zu einem Fehler.
- **Behoben** (API): Die APIv4 liefert bei den Typangaben eines Inhalts jetzt auch den spezifischsten Typ des Templates. Bisher konnte dieser fehlen; bestehende Inhalte werden entsprechend ergänzt.
- **Behoben** (API): Die Push-API überspringt jetzt Inhaltsblöcke, deren Template keinen Namen hat. Bisher brach die Verarbeitung dabei mit einem Fehler ab.
- **Behoben** (API): Eine unvollständige Sortierangabe für `proximity.geographic_with` wird jetzt mit HTTP 400 als fehlerhafte Anfrage beantwortet. Bisher lieferte sie einen internen Serverfehler.

### Weitere Korrekturen

- Zeitlich sortierte Ergebnisse mit zusammengeführten Terminen berücksichtigen die Sortiergrenze jetzt korrekt.
- Asynchrone Feldberechnungen warten auf das Speichern ihrer Ausgangswerte und verlieren vorgemerkte Berechnungen nicht mehr durch verschachtelte Verarbeitung.
- Gelöschte Zuordnungen hinterlassen keine indirekten Klassifizierungsverknüpfungen oder zugehörigen Inhalte in abgeleiteten Listen mehr.
- Klassifizierungslisten werden in einer stabilen Reihenfolge ausgegeben.
- Fehlgeschlagene Importe werden auch dann protokolliert, wenn sich die Fehlerdetails nicht vollständig speichern lassen.
- Interne Angaben zu Inhaltsblöcken lösen keinen unnötigen nächtlichen Export des gesamten Bestands mehr aus.
- Bei überlasteter Warteschlange werden bereits eingeplante Hintergrundaufträge nicht erneut eingeplant.
- Bei einem veralteten Serverprozess erscheint jetzt eine Wartungsseite mit HTTP 503 statt eines internen Serverfehlers.

## 26.09.01 - 2026-09-02

### Das Wichtigste

#### Inhalte mit überschriebenen Importwerten finden

_Redaktion · Oberfläche_
Ein neuer erweiterter Filter findet Inhalte mit Overlay – abweichenden Werten, die importierte Werte überschreiben, ohne das Original zu verändern. Damit lassen sich gezielt Inhalte prüfen, bei denen die Redaktion vom Quellsystem abweichende Angaben pflegt. Der Filter berücksichtigt auch bestehende Inhalte.

#### Zuordnungen vorbereiten und vorübergehend ausblenden

_Admins · Administration_
Administrator:innen können Zuordnungen zwischen Klassifizierungen jetzt auf Ebene eines Klassifizierungsbaums ausblenden. Ausgeblendete Zuordnungen erscheinen weder in der Detailansicht noch in der API-Ausgabe und werden beim Filtern nicht berücksichtigt. Die Einstellung gilt für alle Klassifizierungen des Baums und ermöglicht es, Zuordnungen vorzubereiten oder vorübergehend zu deaktivieren.

#### Importierte Rohdaten direkt prüfen

_Admins · Administration_
Benutzer:innen mit der Rolle Administrator oder Super-Administrator können in der Detailansicht die verfügbaren Rohdaten aus dem Quellsystem einsehen. Das erleichtert den Vergleich zwischen gelieferten Angaben und den Werten in dataCycle. Für ältere Inhalte können die Rohdaten erst nach einem erneuten Import im Modus Full verfügbar sein.

#### API-Ergebnisse gezielt reihen

_API-User · API_
API-User können Inhalte jetzt nach einer vorgegebenen Liste von Klassifizierungen oder Inhalts-IDs sortieren. Damit lässt sich beispielsweise die Reihenfolge einer vorgelagerten Suche bei der Abfrage in dataCycle beibehalten.

- `sort: classification[uuid1,uuid2,...]` priorisiert Klassifizierungen in der angegebenen Reihenfolge. Bei mehreren Treffern zählt die erste passende Klassifizierung; Inhalte ohne Treffer folgen danach.
- `sort: ids[uuid1,uuid2,...]` reiht Inhalte nach den angegebenen IDs.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Zugriffsrechte auf verknüpfte Inhalte in der APIv4
- Zugriffsrechte auf Bild- und Dateidetails
- Begrenzung von Exporten auf die hinterlegte Inhaltssammlung
- Kontoverwaltung
- Rechteprüfung beim Verknüpfen von Klassifizierungsbäumen
- Rechte der Rolle Super-Administrator
- Anzeige importierter Rohdaten

### Für die Redaktion

- **Neu** (Oberfläche): In der Baumansicht des Dashboards lassen sich jetzt Quellsysteme aufklappen, um deren importierte Inhalte gezielt aufzurufen.
- **Neu** (Oberfläche): Bei Verbindungen zu Zielsystemen zeigt ein Tooltip – ein Hinweis beim Darüberfahren – die Fehlermeldung eines fehlgeschlagenen Webhooks an. Ein Webhook ist eine automatische Benachrichtigung an ein Zielsystem bei Inhaltsänderungen; er lässt sich dort auch erneut auslösen.
- **Neu** (Oberfläche): Der Texteditor unterstützt einen Modus, in dem ausschließlich Listen gepflegt werden können.
- **Verbessert** (Oberfläche): Das Seitenmenü bündelt Profil, Bearbeitung und Einstellungen übersichtlicher. „Abmelden“ steht ganz unten, zusätzliche Links und Grafana stehen unter „Reports“.
- **Verbessert** (Oberfläche): Die Anmeldung erhält eine modernisierte Gestaltung. Die Schriftfarbe der Anmeldeschaltfläche passt sich an die Farbe der Installation an; auch die Gastanmeldung nutzt die neue Gestaltung.
- **Verbessert** (Oberfläche): Bei einem gesperrten Konto zeigt die Anmeldung jetzt eine eigene Meldung statt eines Hinweises auf ungültige Zugangsdaten.
- **Verbessert** (Oberfläche): Auswahlfelder für Inhaltstypen sind nach ihren übersetzten Namen sortiert.
- **Verbessert** (Oberfläche): Der Tooltip einer Klassifizierung zeigt jetzt auch ihre externe Adresse an.
- **Verbessert** (Oberfläche): Die Volltextsuche berücksichtigt zusätzlich das Textfeld `dc:text`.
- **Verbessert** (Oberfläche): Überschriebene Klassifizierungen gelten jetzt unmittelbar nach dem Speichern, statt erst nach einer nachgelagerten Berechnung.
- **Verbessert** (Oberfläche): Gespeicherte Suchen mit benutzerabhängigen Filtern und Filter mit negierten Suchkombinationen werden schneller verarbeitet.
- **Behoben** (Oberfläche): Beim manuellen Zusammenführen von Dubletten wird die Zusammenführung jetzt direkt abgeschlossen. Bisher konnten die zusammengeführten Inhalte anschließend weiterhin zur Auswahl stehen.
- **Behoben** (Oberfläche): Im Toureneditor lädt die Liste der verfügbaren POIs wieder. Bisher erschien beim Öffnen der Liste eine Fehlermeldung.

### Für Admins

- **Geändert** (Import/Export): Sprachneutrale Felder werden beim Import jetzt ausschließlich aus der primären Sprache übernommen. Zusätzliche Sprachen schreiben nur übersetzbare Felder und überschreiben damit beispielsweise keine Klassifizierungen mehr; die primäre Sprache und die dort gelieferten sprachneutralen Werte sind zu prüfen.
- **Neu** (Administration): Administrator:innen können Zuordnungen zwischen zwei Klassifizierungsbäumen anhand gleicher Klassifizierungsnamen per Bereinigungslauf erstellen lassen.
- **Neu** (Administration): Klassifizierungsbäume lassen sich einschließlich ihrer Klassifizierungen per Bereinigungslauf entfernen.
- **Neu** (Administration): Zusätzliche Links im Seitenmenü sind konfigurierbar, etwa für weitere Verwaltungswerkzeuge.
- **Neu** (Administration): Der Testdatengenerator kann Inhalte in eine bestehende Inhaltssammlung aufnehmen und auch Inhaltstypen berücksichtigen, die normalerweise nicht manuell angelegt werden können.
- **Neu** (Administration): Automatisch erzeugte Testinhaltssammlungen werden mit Benutzer:innen der Rolle System-Administrator geteilt.
- **Neu** (Import/Export): Ein Bereinigungslauf – eine nachträgliche Bearbeitung des Bestands – kann fehlende Geopositionen aus Adressen ergänzen. Er füllt Lücken, ohne bereits selbst ergänzte Positionen erneut zu berechnen; ungeeignete Adressen werden nicht verortet.
- **Neu** (Import/Export): Die automatische Dublettenzusammenführung lässt sich auf Inhalte desselben Quellsystems begrenzen.
- **Neu** (Import/Export): Dubletten lassen sich anhand einer Tabellenliste zusammenführen, um festgelegte Altbestände gezielt zu bereinigen.
- **Neu** (Import/Export): Ein Bereinigungslauf kann verwaiste Inhalte archivieren, etwa Veranstaltungsorte ohne verknüpfte Veranstaltungen.
- **Neu** (Import/Export): Wiederholte Punkte in Tourenverläufen einer Inhaltssammlung lassen sich per Bereinigungslauf entfernen.
- **Neu** (Import/Export): Importabläufe können Inhalte gezielt archivieren oder reaktivieren.
- **Neu** (Import/Export): Bei gruppierten Dubletten kann der Importablauf festlegen, welcher Inhalt bestehen bleibt.
- **Neu** (Administration): Für Zeitserien lässt sich konfigurieren, dass längere Abschnitte mit unverändertem Wert auf zwei gespeicherte Randwerte reduziert werden.
- **Neu** (Administration): Berechnete Verknüpfungen können um gezielt ausgeschlossene Inhalte bereinigt werden. Die zugehörige Inhaltsauswahl lässt sich auf bereits verknüpfte Inhalte beschränken.
- **Neu** (Administration): Die verfügbaren Sprachen eines Inhalts können aus verknüpften Inhalten übernommen werden.
- **Neu** (Administration): Klassifizierungen können in berechneten Feldern als Zahlen ausgegeben werden; beim Zusammenfügen mehrerer Klassifizierungen ist das Trennzeichen konfigurierbar.
- **Verbessert** (Import/Export): Importergebnisse zählen jetzt auch archivierte und gelöschte Inhalte.
- **Verbessert** (Import/Export): Importe verarbeiten wiederkehrende Informationen zu Inhaltstypen und Quellsystemen schneller.
- **Verbessert** (Import/Export): Der Export von Inhaltssammlungen im JSON-LD-Format benötigt weniger Arbeitsspeicher und läuft schneller.
- **Verbessert** (Import/Export): Die Bereinigung verwaister Inhalte kann je Inhaltstyp auf einer gespeicherten Suche aufbauen.
- **Verbessert** (Administration): Änderungen an Zuordnungen lösen notwendige Neuberechnungen gebündelt aus und verursachen dadurch weniger Verarbeitungsaufwand.
- **Behoben** (Administration): Gesperrte Benutzer:innen werden jetzt auch in der Benutzerliste und der Detailansicht einheitlich als gesperrt angezeigt. Bisher konnten diese Ansichten trotz bestehender Sperre „nicht gesperrt“ anzeigen.
- **Behoben** (Administration): In der Klassifizierungsverwaltung lassen sich gespeicherte Suchen anzeigen, die eine Klassifizierung oder einen Klassifizierungsbaum verwenden. Bisher konnte diese Anzeige fehlschlagen.
- **Behoben** (Administration): Klassifizierungen teilen sich nicht mehr unbeabsichtigt dieselbe primäre Klassifizierung. Dies behebt fehlerhafte doppelte Einträge.
- **Behoben** (Import/Export): Import-Schritte ohne Priorität überschreiben keine höher priorisierten Angaben mehr. Bisher konnten dadurch beispielsweise Texte verschwinden.
- **Behoben** (Import/Export): Gelieferte Felder kollidieren nicht mehr mit internen Importangaben. Bisher konnten dadurch Aktualisierungen wie der Live-Status aus Intermaps ausbleiben.
- **Behoben** (Import/Export): Inhalte werden nicht mehr entfernt, nur weil sie in einem einzelnen Sprachdurchlauf fehlen. Import-Schritte ohne ermittelbare ID im Quellsystem brechen mit einem Fehler ab.
- **Behoben** (Import/Export): Überschreitet ein einzelner Inhalt die zulässige Größe, läuft die Übernahme der übrigen Inhalte weiter. Bisher konnte dadurch der gesamte Import-Schritt abbrechen.
- **Behoben** (Import/Export): Beim Import über APIv4-Webhooks werden Koordinaten auch als Zeichenketten übernommen. Bisher scheiterte deren Zuordnung.
- **Behoben** (Import/Export): Automatische Dublettenzusammenführungen brechen kontrolliert ab, wenn die zugrunde liegende gespeicherte Suche fehlt. Bisher führte dies zu einem Fehler.

### Für API-User & Agenturen

- **Geändert** (API): Die Push-API weist nicht umwandelbare Wahrheitswerte mit einer Fehlermeldung aus, statt sie still als `false` zu speichern. Integrationen sind auf gültige Werte für solche Felder zu prüfen.
- **Neu** (API): Die Push-API übernimmt jetzt Inhaltssammlungen und gespeicherte Suchen als dynamische Quellen, beispielsweise für Kachelmodule. Auch Tabellenfelder und Felder für eingebettete Medieninhalte werden unterstützt.
- **Neu** (API): API-User mit entsprechenden Verwaltungsrechten können Benutzer:innen per `PUT` oder `PATCH` über `/api/v4/users/:id` aktualisieren, auch mit einem Service-Token.
- **Neu** (API): Bei Facettenabfragen lässt sich mit `conceptFilter` einschränken, welche Klassifizierungen in den Ergebnissen zurückgegeben werden.
- **Neu** (API): Die APIv4 liefert die externe Detailadresse eines Inhalts innerhalb von `identifier` als `url`, beispielsweise die Adresse einer Tour in Outdooractive.
- **Neu** (API): Der Kontext der APIv4 enthält jetzt den Namensraum `og` für OpenGraph-Angaben, also Metadaten für die Darstellung geteilter Webseiten.
- **Neu** (KI): Der Grad der KI-Beteiligung eines Inhalts kann aus seinen verknüpften Inhalten berechnet werden.
- **Verbessert** (API): APIv4 sowie die Kartenformate GeoJSON und MVT liefern Klassifizierungen für das Haupt-Icon eines Inhalts. Bei der Ersatzauswahl wird der Inhaltstyp bevorzugt; Änderungen an Zuordnungen aktualisieren auch direkt klassifizierte Inhalte.
- **Verbessert** (API): Bei PDFs verweist `thumbnailUrl` bevorzugt auf das verknüpfte Vorschaubild.
- **Verbessert** (API): Die Sync-API bereitet Inhalte für die Übertragung schneller auf.
- **Behoben** (API): Die Push-API speichert als JSON gesendete Wahrheitswerte auch in verschachtelten Feldern korrekt. Bisher konnte `true` als `false` gespeichert werden.
- **Behoben** (API): Änderungen an untergeordneten Inhalten werden nach einem Push auch bei den übergeordneten Inhalten berücksichtigt. Bisher konnten dort veraltete Werte verbleiben.
- **Behoben** (API): Die Push-API akzeptiert reine Referenzen auf Inhaltsblöcke auch in Feldern, die mehrere Inhaltstypen zulassen. Bisher wurden solche Referenzen nicht korrekt übernommen.
- **Behoben** (API): Die Sync-API überträgt Bild- und Dateiinhalte nicht mehr unbeabsichtigt als `null`. Bisher konnten dadurch Bilder nach der Übernahme fehlen.
- **Behoben** (API): Links zum Weiterblättern in Klassifizierungsabfragen der APIv4 enthalten jetzt vollständige Adressen. Bisher wurden relative Links ausgegeben.
- **Behoben** (API): PDF-Downloads aus dem Veranstaltungswidget zeigen wieder die vorgesehenen Kategorien. Bisher konnten zusätzliche Klassifizierungen den Download stark verlängern.

### Weitere Korrekturen

- Unveränderte Zuordnungen erhalten beim erneuten Speichern keinen neuen Änderungszeitpunkt mehr.
- Änderungen an Klassifizierungsfeldern berücksichtigen den jeweils zugehörigen Klassifizierungsbaum.
- Beim Verknüpfen von Klassifizierungsbäumen erscheint keine irrtümliche Meldung „Verbindung unterbrochen“ mehr.
- Bildfelder in verschachtelten Auswahlmasken werden korrekt dargestellt.
- Platzhaltertexte im Texteditor bleiben auch bei strenger Inhaltsbereinigung erhalten.
- Pflichtfeld- und Mengenprüfungen greifen auch bei Feldern für Inhaltssammlungen.
- Die APIv2 liefert Wochentage statt einer leeren Liste.
- Monatsbezogene Abfragen scheitern nicht mehr an Klassifizierungen außerhalb der zwölf Monate.
- Datumsbereichsfilter unterstützen auch verschachtelte Feldpfade.
- Gleichzeitige Neuberechnungen von Dublettenkandidaten blockieren sich seltener und tolerieren zwischenzeitlich entfernte Inhalte.
- Rohdaten lassen sich aus dem Administrationsbereich korrekt kopieren.
- Der Inhaltstyp „LocalBusiness“ wird auf „Betrieb“ vereinheitlicht.
- Bestehende Verknüpfungen von Touren mit Start- und Zielorten werden nachträglich ergänzt.

## 26.07.03 - 2026-07-07

### Für die Redaktion

- **Verbessert** (Oberfläche): HTML-Tabellen unterstützen zusätzliche Tabellenelemente, sodass etwa importierte Preistabellen aus Micado vollständiger dargestellt werden.
- **Behoben** (Oberfläche): In Auswahlfeldern mit zusätzlichen Abfrageparametern lassen sich wieder mehrere Werte auswählen; bisher funktionierte dort die Mehrfachauswahl nicht korrekt.

### Für Admins

- **Neu** (Administration): Administrator:innen können über einen Bereinigungslauf nicht mehr verknüpfte Inhalte gezielt nach Inhaltstyp und weiteren Filtern löschen lassen. Bei gleichzeitigen Zugriffen, die sich gegenseitig blockieren, wird die Löschung erneut versucht.

### Für API-User & Agenturen

- **Behoben** (API): API-User erhalten für Öffnungszeiten einen verlässlicheren Änderungszeitpunkt in `dct:modified`: Wird nur ein Zeitplan geändert, bleiben die Änderungszeitpunkte der anderen Zeitpläne unverändert. Bisher konnten sich diese ebenfalls ändern.

### Weitere Korrekturen

- Die automatische Übersetzung scheitert nicht mehr an einer sprachabhängigen internen Zuordnung.
- Wird ein Inhalt im Quellsystem gelöscht, werden auch seine Verknüpfungen für den Abgleich mit diesem Quellsystem entfernt.

## 26.07.01 - 2026-07-01

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Abfragen von Klassifizierungsbäumen

### Für Admins

- **Behoben** (Administration): Administrator:innen sehen jetzt die Fehlermeldung, wenn das Anlegen oder Löschen einer Benutzergruppe an einer Gültigkeitsprüfung scheitert. Bisher fehlte die Erklärung, warum der Vorgang nicht möglich war.

## 26.06.11 - 2026-06-30

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Zugriffsrechte für die Administration

### Für Admins

- **Behoben** (Import/Export): XLSX-Exporte sind gegen Endlosschleifen durch sich wiederholt selbst aufrufende Templates abgesichert. Bisher konnten solche Templates den Export zum Scheitern bringen.

### Für API-User & Agenturen

- **Behoben** (API): API-User können Kartenkacheln im Vektorformat jetzt auch mit PostgreSQL 18 zuverlässig abrufen. Bisher konnte die Erzeugung der Kartenkacheln mit dieser Datenbankversion fehlschlagen.

## 26.06.09 - 2026-06-29

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Filter in der Oberfläche und der API
- Anzeige von Inhalten
- Zugriff auf Geodaten von Klassifizierungen
- Zugriff auf Feldwerte und Höhenprofile
- Rechte beim gleichzeitigen Anlegen mehrerer Inhalte
- Sichtbarkeit von Inhalten in der APIv4
- Vergabe von Rollen
- Anmeldung mit externem Konto
- Laden von Skripten in der Oberfläche

### Für die Redaktion

- **Verbessert** (Import/Export): Beim Umwandeln importierter Inhalte in lokale Inhalte lädt dataCycle die zugehörigen externen Dateien jetzt automatisch herunter.
- **Behoben** (Oberfläche): Im Toureneditor lassen sich wieder Daten in die TourSprung-Karte importieren. Bisher funktionierte diese Übernahme nicht.

### Für Admins

- **Neu** (Administration): System-Administrator:innen können die Neuberechnung automatisch berechneter Felder jetzt über das Admin-Dashboard in Auftrag geben. Dafür ist keine direkte Verbindung zum Server mehr nötig.
- **Neu** (Administration): Für das Einrichten einer Installation lassen sich Testinhalte erzeugen: je ein vollständig befüllter Beispielinhalt pro Template, der technischen Definition eines Inhaltstyps mit seinen Feldern.

### Weitere Korrekturen

- Beim Laden verknüpfter Inhalte bleibt die angeforderte Reihenfolge erhalten.

## 26.06.02 - 2026-06-18

### Das Wichtigste

#### Klassifizierungen mit KI vorschlagen lassen

_Redaktion · KI_
Das classificationPixie, ein KI-Agent zum Vorschlagen von Klassifizierungen, unterstützt die Redaktion beim Einordnen von Inhalten. Im Dialog stehen die Klassifizierungsbäume links und die Ergebnisse rechts; nach dem Speichern lädt die Seite automatisch neu.

- Die im Dialog angebotenen Klassifizierungsbäume lassen sich in der Klassifizierungsverwaltung konfigurieren.
- Fehlermeldungen zeigen auch an, wenn die Verarbeitung übersprungen wird.

#### Benutzergruppen gezielt zusätzliche Rechte geben

_Admins · Administration_
Administrator:innen können Benutzergruppen für ausgewählte Inhaltssammlungen zusätzliche Rechte zum Archivieren und zum Zusammenführen von Dubletten geben. Mitglieder dieser Gruppen können damit die betreffenden Inhalte betreuen, ohne weitergehende Rechte für den gesamten Bestand zu erhalten.

#### FAQs als Inhaltsblöcke pflegen

_Redaktion · Oberfläche_
Die Redaktion kann Fragen und Antworten als FAQ-Inhaltsblöcke in strukturierten Artikeln pflegen. Die Überschriften lassen sich konfigurieren.

### Sicherheit

Im Rahmen unserer regelmäßigen Sicherheitsprüfungen verbessert:

- Rechte beim Kopieren von Dateien
- Zugriff auf Dokumentationsseiten
- Schutz bei Änderungen über die Oberfläche
- Zugriff auf Administrationsansichten
- Schutz beim Laden von Seiteninhalten
- Rechte für Echtzeitmeldungen zu Inhalten und Inhaltssammlungen
- Zugriffsrechte auf verknüpfte Bilder über die API
- Rechte für Inhaltssammlungen über die API
- Meldungen auf öffentlichen Seiten
- Verarbeitung formatierter Texte
- Suche nach Benutzer:innen
- Weiterleitungen bei Passwortzurücksetzung und Kontobestätigung
- Rollenrechte und geschützte Verwaltungsfunktionen

### Für die Redaktion

- **Neu** (Oberfläche): Kartenfilter stehen jetzt auch für Overlays zur Verfügung, also für abweichende Werte, die importierte Werte überschreiben, ohne das Original zu verändern. Die Kartenansicht ist auch bei schreibgeschützten Inhalten verfügbar.
- **Neu** (Oberfläche): Ein Report listet die selbst angelegten und die mit der eigenen Person geteilten Inhaltssammlungen auf und lässt sich bei Bedarf herunterladen.
- **Neu** (Oberfläche): Bei Inhaltsblöcken lässt sich die ID direkt in der Detailansicht kopieren.
- **Neu** (Oberfläche): Beim Hochladen von Bildern steht eine Vorschau als Tooltip, also als Hinweis beim Darüberfahren, zur Verfügung.
- **Neu** (Oberfläche): Globale Feldhinweise lassen sich auch in Hochlade- und Bearbeitungsmasken anzeigen.
- **Neu** (Oberfläche): Felder können abhängig von einer Auswahl zu Pflichtfeldern werden. So lässt sich etwa eine zusätzliche Angabe verpflichtend machen, sobald die zugehörige Option ausgewählt ist.
- **Neu** (Oberfläche): Im Texteditor lassen sich Platzhalter für Inhalte einfügen, die erst nach einer Einwilligung angezeigt werden.
- **Verbessert** (Oberfläche): Im Dashboard ist das Kombinieren gespeicherter Suchen standardmäßig verfügbar.
- **Verbessert** (Oberfläche): Zusätzliche Icons erleichtern die Orientierung beim Festlegen des Bildfokuspunkts.
- **Verbessert** (Technik/Performance): Das Löschen von Inhalten ist schneller.
- **Verbessert** (Technik/Performance): Beim Speichern werden zwischengespeicherte Daten effizienter aktualisiert, wodurch Wartezeiten bei umfangreichen Änderungen sinken.
- **Behoben** (Oberfläche): Im Klassifizierungsfilter des Dashboards erscheinen jetzt alle passenden Auswahloptionen. Bisher fehlte teilweise ein Teil der Treffer.
- **Behoben** (Oberfläche): Änderungen an übersetzten Feldern in Inhaltsblöcken lassen sich zuverlässig speichern. Bisher mehrfach angezeigte Felder konnten dazu führen, dass Änderungen nicht erkannt wurden.
- **Behoben** (Oberfläche): Übersetzungen verschachtelter Inhaltsblöcke bleiben erhalten. Bisher konnten beispielsweise Antworten in übersetzten FAQs fehlen.
- **Behoben** (Oberfläche): Archive lassen sich auch dann herunterladen, wenn enthaltene Dateien über entfernte Datei-Adressen bereitgestellt werden. Bisher konnte der Download daran scheitern.
- **Behoben** (Oberfläche): Die Werkzeugleisten der Bildbearbeitung sind wieder vollständig sichtbar. Bisher waren sie teilweise blass oder ausgeblendet.
- **Behoben** (Oberfläche): Bei gleichen URL-Namen ergänzt dataCycle wieder zunächst fortlaufende Zahlen wie „-1“ und „-2“. Bisher erschien schon früh eine zufällige Zeichenfolge; diese kommt jetzt erst bei sehr vielen gleichen Namen zum Einsatz.
- **Behoben** (Oberfläche): Kennzahlen im Toureneditor lassen sich nach Änderungen am Tourenverlauf wieder berechnen. Bisher lieferte die Berechnung nach Aktualisierungen des Kartendienstes keine zuverlässigen Ergebnisse.
- **Behoben** (Oberfläche): Berechnete Werte wie die Inhaltsbewertung werden nach Änderungen zuverlässiger aktualisiert. Bisher konnten Dashboard und Detailansicht unterschiedliche Bewertungen zeigen.
- **Behoben** (Technik/Performance): Termine weit in der Zukunft führen beim Erzeugen der Einzeltermine nicht mehr zu einem Datenbankfehler.

### Für Admins

- **Neu** (Administration): Nicht bestätigte Konten können automatisch bereinigt werden. Der Bereinigungslauf entfernt täglich Konten, deren Registrierung seit sieben Tagen unbestätigt ist.
- **Neu** (Administration): Die Anmeldung mit externem Konto (OAuth) steht jetzt allen Benutzerrollen zur Verfügung, damit auch Benutzer:innen ohne erhöhte Rolle darüber auf Anwendungen zugreifen können.
- **Neu** (Administration): Templates, also technische Definitionen von Inhaltstypen und ihren Feldern, sowie Importkonfigurationen lassen sich als abstrakt markieren. Sie dienen dann als Basis für weitere Definitionen, ohne selbst in die Installation übernommen zu werden.
- **Neu** (Import/Export): Cloud-Sync übernimmt jetzt auch direkt an Feldern hinterlegte Overlays. Bestehende und neue Overlay-Formen werden dabei auch bei verknüpften Inhalten berücksichtigt.
- **Neu** (Import/Export): Beim Import aus Contentdesk.io lassen sich jetzt Sprachvarianten und Übersetzungen übernehmen.
- **Neu** (Import/Export): Für geschlossene Einrichtungen lässt sich die übernommene Besucherzahl auf null setzen, damit gemeldete Auslastungswerte während der Schließzeit nicht in Prognosen einfließen.
- **Neu** (Import/Export): Ein Bereinigungslauf für Daten aus Quellsystemen kann mehrere Inhaltstypen gemeinsam bearbeiten.
- **Neu** (Import/Export): Für die Bestandsbereinigung steht ein Werkzeug bereit, das alle Inhalte einer festgelegten Inhaltssammlung dauerhaft löscht.
- **Verbessert** (Administration): Die Einstellungen zur Sichtbarkeit von Klassifizierungsbäumen sind übersichtlicher gruppiert und mit erklärenden Hinweisen versehen.
- **Behoben** (Import/Export): Manuell gepflegte, sprachübergreifende Verknüpfungen bleiben beim Import erhalten. Bisher konnten beispielsweise zugeordnete Bahnhöfe überschrieben werden.
- **Behoben** (Import/Export): Die Importkonfiguration wird auf einen erforderlichen Schritt zum Erkennen weiterhin vorhandener Inhalte geprüft. Bisher konnten bei fehlender Konfiguration noch vorhandene Inhalte als gelöscht behandelt werden.
- **Behoben** (Import/Export): Beim Erkennen gelöschter Inhalte werden mehrere gemeinsam verarbeitete Inhaltstypen korrekt berücksichtigt. Bisher konnten zu viele Inhalte als gelöscht markiert werden.
- **Behoben** (Import/Export): Beim Löschen importierter Inhalte berücksichtigt dataCycle als Ersatz nur Quellsysteme, aus denen der Inhalt tatsächlich importiert wird. Bisher konnte eine reine Dublettenverknüpfung dazu führen, dass der Inhalt erhalten blieb.
- **Behoben** (Import/Export): Beim Weiterverarbeiten bereits geladener Daten werden Angaben zum Quellsystem und die Filterung nach Zugangsdaten korrekt übernommen. Bisher fehlten diese Angaben teilweise oder der Filter griff nicht richtig.
- **Behoben** (Import/Export): Vorschaubilder lassen sich auch in Fällen importieren, in denen ein Fehler beim Anlegen der Bilddatei bisher die Übernahme verhinderte.
- **Behoben** (Import/Export): Zusammengeführte Inhalte übernehmen auch Klassifizierungen, die im Basisinhalt in eigenen Feldern liegen. Bisher konnten dadurch insbesondere Lizenzangaben fehlen.

### Für API-User & Agenturen

- **Geändert** (API): Die allgemeine Konfigurationsausgabe verwendet ein neues Schlüsselformat und enthält zusätzliche Zeitangaben. Integrationen, die diese Ausgabe auswerten, bitte auf das geänderte Schlüsselformat prüfen.
- **Neu** (API): API-User können mehrere Inhalte anhand ihrer IDs im Quellsystem gemeinsam abrufen, statt für jede ID eine eigene Anfrage zu stellen.
- **Neu** (API): API-User können über alle Termin- und Gültigkeitsfelder eines Inhalts gleichzeitig filtern. Dafür steht beispielsweise `filter[schedule][all][in][min]` zur Verfügung.
- **Neu** (API): Filter auf Verknüpfungen unterstützen `*` als Platzhalter für alle Felder. Mit `related_to_exists` und `related_to_not_exists` lässt sich außerdem nach vorhandenen oder fehlenden Verknüpfungen filtern.
- **Neu** (API): API-User können den Startpunkt von Touren auch aus zweifach verschachtelten Feldern abrufen.
- **Neu** (API): Bei Öffnungszeiten lässt sich das Änderungsdatum über `dct:modified` ausdrücklich anfordern, um auf Websites die letzte Aktualisierung anzuzeigen.
- **Neu** (API): Bei der Abfrage von Filterausprägungen lässt sich mit `conceptLanguage` die Sprache der Klassifizierungen angeben.
- **Neu** (API): Beim Herunterladen einer Tour im GPX-Dateiformat akzeptiert die API jetzt auch den Parameter `serializeFormat`.
- **Neu** (API): Die Datenschema-Ausgabe enthält zusätzlich `api_name` und `api_schema_types`, damit API-User die für die API vorgesehenen Namen und Typen auswerten können.
- **Neu** (API): Für Websites lassen sich Pfade und weitere Werte aus konfigurierten Feldern berechnen. Felder können außerdem als optional für die API-Ausgabe definiert werden.
- **Neu** (API): Klassifizierungswerte lassen sich über eine konfigurierte Ableitung als Text ausgeben.
- **Verbessert** (API): Neu angelegte Inhalte lassen sich unmittelbar über ihren Sprachfilter abrufen, ohne auf die Aktualisierung der Volltextsuche zu warten.
- **Behoben** (API): Ausgenommene Feiertage unterbrechen jetzt die ausgegebenen Gültigkeitszeiträume von Öffnungszeiten. Bisher konnte die API reguläre Öffnungszeiten auch für ausgeschlossene Feiertage ausgeben.
- **Behoben** (API): Öffnungszeitenfilter berücksichtigen auch Abfragen mit identischem Beginn und Ende genau an einer Intervallgrenze. Bisher lieferten solche Abfragen teilweise keine Treffer.
- **Behoben** (API): Veranstaltungen werden bei der Sortierung mit `proximity.occurrence` innerhalb eines Tages nach ihrer Uhrzeit geordnet. Bisher konnte die Reihenfolge fehlerhaft sein.
- **Behoben** (API): Suchen mit zwischengespeicherten Abfragen berücksichtigen die angefragte Sprache korrekt. Bisher fehlten dadurch teilweise passende Suchergebnisse.
- **Behoben** (API): Übersetzbare Inhaltsblöcke enthalten nur die Felder der angefragten Sprache. Bisher konnten zusätzliche Sprachvarianten als scheinbar doppelte Beschreibungsblöcke erscheinen.

### Weitere Korrekturen

- Währungsnamen und -beschreibungen unterstützen mehrere Sprachen; bisher konnte bei englischer Anzeige eine falsche Währung erscheinen.
- Im Auswahldialog für verknüpfte Inhalte bleiben Titel und Icons auch bei längeren Titeln korrekt angeordnet.
- Das Vorschau-Icon erscheint nur, wenn eine Vorschau-Adresse vorhanden ist.
- Felder in Bearbeitungsmasken halten ihre konfigurierte Reihenfolge zuverlässiger ein.
- Bei der Auswahl von Benutzergruppen-Klassifizierungen bleiben entfernte Werte nicht mehr unbeabsichtigt gesetzt.
- Die Icons für Gültigkeitszeiträume in der Detailansicht werden korrekt dargestellt.
- dataCycle verwendet ein Standard-Symbol im Browser-Tab, wenn kein eigenes hinterlegt ist.
- Die farbige Linie an der Anmeldemaske entfällt.
- Das Höhenprofil und die Schaltflächen zum Aktualisieren von Tourenkennzahlen reagieren wieder korrekt auf Änderungen.
- Beim Import von Klassifizierungen mit vorangestellten IDs erhalten auch die übergeordneten Klassifizierungen denselben ID-Zusatz.
- Umfangreiche CSV-Zuordnungen brechen nicht mehr allein wegen einer Zeitbegrenzung der Datenbankabfrage ab.
- Beim Entfernen von Quellsystem-Verknüpfungen nach Inhaltstyp werden nicht mehr zu viele Verknüpfungen gelöscht.
- Die Prüfung eines Endpoints, einer veröffentlichten Inhaltssammlung oder gespeicherten Suche mit eigener API-Adresse, bricht bei gelöschten Inhalten nicht mehr mit einem Fehler ab.
- Eingebettete Medien werden nach früheren Abruffehlern zuverlässiger erneut geladen.
- Die Datenschema-Ausgabe behandelt nicht vorhandene Templates und rekursive Verknüpfungen zuverlässiger.
- Administrator:innen können die JSON-Ausgabe eines Inhalts in der Detailansicht wieder aufrufen.
- Beim Bearbeiten von Benutzer:innen steht die Rollenauswahl korrekt zur Verfügung.
