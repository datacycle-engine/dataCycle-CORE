# Verknüpfung zu externen Systemen

## Übersicht

dataCycle unterstützt die Verwaltung von Inhalten, die in mehreren externen Systemen existieren. Diese Dokumentation beschreibt das Verhalten bei Import, Export und Löschen solcher Inhalte.

## Verknüpfungstypen

dataCycle unterscheidet drei Arten von externen Verknüpfungen:

- **"Importiert von"**: Quellsysteme, aus denen Inhalte importiert wurden
- **"Duplikat"**: Zusätzliche externe Referenzen auf denselben Inhalt
- **"Exportiert nach"**: Zielsysteme, in die Inhalte exportiert wurden

## Import von Inhalten mit mehreren Referenzen

### Beispiel: Outdooractive-Import mit feratel Deskline-ID

Bestimmte Importer (z.B. Outdooractive) liefern zusätzlich zu ihren eigenen IDs auch IDs anderer Systeme (z.B. feratel Deskline).

#### Fall 1: Neuer Inhalt

Wenn der Inhalt noch nicht in dataCycle existiert:

1. **Outdooractive** wird als primäre Verknüpfung vom Typ "Importiert von" angelegt
2. **feratel Deskline** wird als zusätzliche Verknüpfung vom Typ "Duplikat" hinzugefügt

#### Fall 2: Inhalt bereits vorhanden

Wenn der Inhalt bereits von feratel Deskline importiert wurde:

1. Der bestehende Inhalt wird über die feratel Deskline-ID erkannt
2. **Outdooractive** wird als zusätzliche Verknüpfung vom Typ "Importiert von" ergänzt
3. **feratel Deskline** bleibt die **primäre Verknüpfung** (aktuellste "Importiert von"-Verknüpfung)

## Löschen von Inhalten durch den Importer

### Verhalten beim Löschen der primären Quelle

Wenn ein Inhalt aus seinem primären Import-System gelöscht wird (z.B. feratel Deskline), prüft der Importer zunächst die vorhandenen Verknüpfungen.

#### Szenario A: Alternative Import-Verknüpfungen vorhanden

**Bedingung**: Mindestens eine weitere Verknüpfung vom Typ "Importiert von" existiert, deren System einen Import konfiguriert hat und nicht deaktiviert ist. Eine Verknüpfung mit demselben System und derselben ID wie die primäre Verknüpfung zählt nicht.

**Aktion**:
1. Die **zuletzt synchronisierte** dieser Verknüpfungen wird zur neuen primären Verknüpfung. Eine Verknüpfung, die noch nie synchronisiert wurde, kommt erst nach allen anderen zum Zug.
2. Die Verknüpfung zum ursprünglichen System (feratel Deskline) wird gelöscht
3. **Der Inhalt bleibt erhalten**

**Ausnahme**: Eine Verknüpfung, deren ID ein anderer Inhalt bereits als primäre Verknüpfung hat, wird übersprungen, und die nächste kommt zum Zug. Trifft das auf alle zu, bleibt der Inhalt unverändert. Er behält seine bisherige primäre Verknüpfung und alle Verknüpfungen.

#### Szenario B: Keine alternativen Import-Verknüpfungen

**Bedingung**: Keine Verknüpfung erfüllt die Bedingung aus Szenario A

**Aktion**:
- **Der Inhalt wird gelöscht**

### Löschen einzelner Sprachen

Löscht das Quellsystem eine Sprache, entfernt dataCycle diese Übersetzung und alle automatischen Übersetzungen, die aus ihr oder aus einer dieser Übersetzungen erzeugt wurden (Häkchen „Automatisch übersetzen“ gesetzt). Sprachen ohne dieses Häkchen bleiben bestehen: importierte, von Hand gepflegte und automatische Übersetzungen, bei denen die Redaktion das Häkchen entfernt hat. Ebenso bleibt jede Sprache, die das Quellsystem selbst noch liefert.

Liefert das Quellsystem den Inhalt in keiner Sprache mehr oder bliebe keine Sprache übrig, gilt das Verhalten oben, bevor die erste Sprache entfernt wird: Der Inhalt wird mit allen Sprachen übergeben (Szenario A). Ohne alternative Import-Verknüpfung entfernt dataCycle die gelöschten Sprachen, und ist keine mehr übrig, wird der Inhalt gelöscht (Szenario B).

### Verknüpfungen anderer Inhalte

Löscht ein System eine ID, entfernt dataCycle bei allen Inhalten die Verknüpfungen vom Typ "Duplikat" und "Importiert von" zu diesem System mit dieser ID. Liefert das System die ID in einer anderen Sprache weiterhin, bleiben diese Verknüpfungen erhalten. Verknüpfungen vom Typ "Exportiert nach" bleiben bestehen. Ein Löschvorgang, der auf bestimmte Templates beschränkt ist, lässt die IDs von Inhalten anderer Templates unberührt.

## Beispiel-Workflow

```
Zeitlicher Ablauf:

1. Import von feratel Deskline
   → Inhalt A erstellt
   → Primäre Verknüpfung: feratel Deskline (Importiert von)

2. Import von Outdooractive (mit feratel Deskline-ID)
   → Inhalt A wird erkannt
   → Neue Verknüpfung: Outdooractive (Importiert von)
   → Primäre Verknüpfung bleibt: feratel Deskline

3. Löschen in feratel Deskline
   → Prüfung: Outdooractive-Verknüpfung eines aktiven Imports vorhanden?
   → Outdooractive wird neue primäre Verknüpfung
   → feratel Deskline-Verknüpfung wird entfernt
   → Inhalt A bleibt erhalten
```

## Hinweise

- Die **primäre Verknüpfung** ist immer die erste Quelle, aus der ein Inhalt importiert wurde, außer es wurden **Prioritäten** konfiguriert
- Beim Löschen von Inhalten durch den Importer wird die **zuletzt synchronisierte** "Importiert von"-Verknüpfung eines aktiven Imports zur neuen primären Verknüpfung
- Über eine Konfiguration kann die **Priorität** von externen Quellen definiert werden
- Die primäre Verknüpfung kann manuell im UI geändert werden
- Verknüpfungen vom Typ "Duplikat" und "Exportiert nach" werden **nicht** zur primären Verknüpfung befördert und haben somit keinen Einfluss auf das Löschen von Inhalten
