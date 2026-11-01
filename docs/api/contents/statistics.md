# Datenschnittstelle für Statistiken

Zu jedem Datenendpunkt lässt sich eine Statistik über ein Attribut abrufen: Die über den Endpunkt ausgelieferten Inhalte werden nach Zeitpunkt gruppiert und gezählt. Es gelten dieselben Filter wie beim Abruf der Inhalte selbst, also die im Datenendpunkt hinterlegte Filterkonfiguration sowie alle zusätzlich übergebenen Parameter (`filter[...]`, `search`, ...).

#### HTTP-GET:

```url
_/api/v4/endpoints/<ENDPOINT-ID>/statistics/<ATTRIBUT>?token=<YOUR_ACCESS_TOKEN>&groupBy=day&time[in][min]=2026-01-01&time[in][max]=2026-12-31
```

#### HTTP-POST:

Wie beim Abruf der Inhalte können alle Parameter auch als JSON-Body übergeben werden. Das empfiehlt sich bei umfangreichen Filtern, die eine URL über ihre Längenbeschränkung hinaus wachsen lassen würden.

```url
_/api/v4/endpoints/<ENDPOINT-ID>/statistics/<ATTRIBUT>
```
JSON-Body:
```json
{
  "token": "YOUR_ACCESS_TOKEN",
  "groupBy": "day",
  "time": {
    "in": {
      "min": "2026-01-01",
      "max": "2026-12-31"
    }
  },
  "filter": {
    "classifications": {
      "in": {
        "withSubtree": ["3b9b4787-99e5-47c1-8d09-db65c1db43cc"]
      }
    }
  }
}
```

Über ein zusätzliches Format-Segment kann statt JSON auch CSV angefordert werden:

```url
_/api/v4/endpoints/<ENDPOINT-ID>/statistics/<ATTRIBUT>/csv?token=<YOUR_ACCESS_TOKEN>&groupBy=day
```

### Attribute

##### ```dct:created```, ```dct:modified```

Zählt Inhalte nach dem Zeitpunkt ihrer Erstellung bzw. letzten Änderung. Jeder Inhalt landet in genau einem Zeit-Bucket. Ohne `groupBy` werden die einzelnen Inhalte mit ihrem Zeitstempel ausgegeben.

##### Termin-Attribute (z.B. ```eventSchedule```)

Zählt Inhalte pro Kalendertag, an dem einer ihrer Termine stattfindet. Der Anwendungsfall ist ein Veranstaltungskalender, der für jeden Tag die Anzahl der Veranstaltungen anzeigt, ohne dafür alle Veranstaltungen laden zu müssen.

Dabei gilt:

* Eine mehrtägige Veranstaltung zählt an jedem Tag, den sie berührt. Ein Termin vom 11. bis 13. September zählt am 11., 12. und 13., nicht am 14. (Termine haben ein **exklusives Ende**, siehe [Terminfilter mit einem Zeitpunkt](/docs/api/contents#terminfilter-mit-einem-zeitpunkt)).
* Eine wiederkehrende Veranstaltung zählt an jedem Tag, an dem ein Termin der Serie stattfindet.
* Hat eine Veranstaltung mehrere Termine am selben Tag, zählt sie an diesem Tag trotzdem nur einmal.
* Tage ohne Veranstaltungen werden nicht ausgegeben. Ein fehlender Tag bedeutet 0, ein Zeitraum ganz ohne Termine liefert `"data": []`.
* Als Tagesgrenze gilt die Zeitzone der dataCycle-Instanz. `x` ist ein reines Datum (`"2026-01-03"`), kein Zeitstempel.

Es funktioniert jedes Attribut vom Typ Termin, das über die Datenschnittstelle ausgeliefert wird, etwa auch `openingHoursSpecification`.

Für Termin-Attribute sind `groupBy` (mindestens `day`) sowie `time[in][min]` und `time[in][max]` verpflichtend. Der Zeitraum darf höchstens zwei Jahre umfassen und muss innerhalb des Fensters liegen, für das dataCycle Termine vorberechnet (standardmäßig ein Jahr zurück bis fünf Jahre voraus). Verletzt eine Anfrage eine dieser Regeln, antwortet die Datenschnittstelle mit HTTP 400 und einer Fehlermeldung im Feld `error`.

### Rückgabewert

Der Rückgabewert hat folgendes Schema, je nachdem welches `dataFormat` angefragt wurde. `meta.scaleX` wiederholt die verwendete Gruppierung.

#### dataFormat array (default):
```json
{
  "data": [
    ["2026-01-03", 2],
    ["2026-01-04", 7]
  ],
  "meta": { "scaleX": "day" }
}
```

#### dataFormat object:
```json
{
  "data": [
    { "x": "2026-01-03", "y": 2 },
    { "x": "2026-01-04", "y": 7 }
  ],
  "meta": { "scaleX": "day" }
}
```

Bei `dct:created` und `dct:modified` ist `x` der Beginn des Zeit-Buckets als Zeitstempel, z.B. `"2026-01-03T00:00:00+01:00"`.

### Parameter

##### ```groupBy```
Größe des Zeit-Buckets: "hour", "day", "week", "month", "quarter", "year". Für Termin-Attribute ist "hour" nicht zulässig.

##### ```time[in][min]``` (ISO 8601 String)
Beginn des betrachteten Zeitraums. Für Termin-Attribute verpflichtend.

##### ```time[in][max]``` (ISO 8601 String)
Ende des betrachteten Zeitraums, der Tag selbst zählt bei Termin-Attributen noch mit. Für Termin-Attribute verpflichtend.

##### ```dataFormat``` (default: "array")
Es gibt aktuell zwei Formate, siehe Beispiele.

* "array"
* "object"
