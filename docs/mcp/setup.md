# dataCycle-MCP-Server einrichten

Die Engine bringt zwei MCP-Server mit, beide ausgeschaltet:

| Mount | URL | Bereich |
|---|---|---|
| global | `POST /api/mcp` | alle Inhalte, die der Nutzer im Backend sieht, dazu Endpoint-Suche, Klassifizierungsbäume und Schema |
| endpoint | `POST /api/v4/endpoints/<id>/mcp` | eine gespeicherte Suche oder Merkliste, die der Nutzer im Backend öffnen darf, samt ihrer Facetten |

Beide Server folgen dem Backend, nicht der API: Sie zeigen die Inhalte, die der Nutzer im Dashboard
oder in der Merkliste sieht, also unter seinen erzwungenen Benutzerfiltern, und damit auch
abgelaufene Inhalte. Nur die Darstellung eines Inhalts kommt aus der APIv4, ohne deren Filter für
verknüpfte Inhalte.

Instanzspezifisches (Test-Endpoints, Prüfabfragen mit Sollwerten, Beschreibungen der eigenen Bäume)
gehört ins Repo der Instanz, nicht hierher.

## Einschalten

Im `config/configurations/features.yml` der Instanz, die den `deep_merge` gegen die Engine gewinnt:

```yaml
:mcp:
  :enabled: true
  :mounts:
    :global:
      :enabled: true
    :endpoint:
      :enabled: true
```

- Die Routen entstehen beim Booten, in der Entwicklung nach einer Änderung erneut beim nächsten
  Request. In Produktion wirkt eine Änderung daher erst nach `docker compose restart web`. Ein
  ausgeschalteter Mount hat keine Route und antwortet mit 404.
- Die erlaubten Hostnamen kommen aus `config.hosts` der App. `403 Invalid Host header` heißt, dass
  der Hostname dort fehlt, und dann fehlt er der ganzen App.
- `:write_enabled:` je Mount schaltet `list_writable_attributes`, `create_content` und
  `update_content` frei. Der eigene Schalter verhindert, dass ein Upgrade Schreib-Tools einschleust;
  am besten nur in `config/configurations/development/features.yml` setzen.

## Kontext der Instanz

Was ein Modell über die Daten einer Instanz wissen muss, pflegt die Instanz selbst:

| Was | Wo |
|---|---|
| Hinweise zum Datenmodell, z. B. welches Template oder welcher Baum eine Sache trägt | `:mcp: :instance_notes:` (`de:`/`en:` oder ein String für alle Sprachen), angehängt an die Server-Instructions |
| Beschreibung eines Klassifizierungsbaums | Klassifizierungsverwaltung: Baum bearbeiten, „Beschreibungstext“ je Sprache; oder `description` am Baum in `classifications.yml`, das nur leere Sprachen füllt. Der Editor kennt nur fett, kursiv und unterstrichen: Wer den Baum in einer Sprache speichert, verwirft dort Links, Listen und anderes Markup aus `classifications.yml` |
| Ortsauflösung für `resolve_place` und `place` | `:mcp: :geo: :resolution_trees:`; Standard ist nur „Administrative Einheiten", Regionsbäume der Instanz ergänzen (ein Ortsname gilt in jedem gelisteten Baum; steht er in einem Baum für mehrere Orte, filtert `place` auf alle und meldet das mit deren Pfaden) |
| Was ein Endpoint enthält | die Beschreibung des Endpoints, die `list_endpoints` mitliefert |

Alles davon geht mit jeder Anfrage in den Kontext des Modells, also kurz halten. Open WebUI (v0.11)
liest die Server-Instructions nicht; dort liefert `describe_endpoint` sie samt `instance_notes` aus.

## Zugang

Die Mounts nehmen denselben Bearer-Token wie die REST-API (`users.access_token`) und prüfen dieselben
Rechte. Jeder verwendet seinen eigenen Token, sonst laufen die Abfragen mit fremden Rechten. Erzeugen
lässt er sich im eigenen Profil über die Checkbox „API Token" (Recht `generate_access_token`) oder per
Konsole:

```bash
docker compose exec web bin/rails runner \
  'u = DataCycleCore::User.find_by(email: "DEINE@MAIL"); u.update_access_token!; puts u.access_token'
```

Open WebUI (Feature `ai_cockpit`) braucht keinen eigenen Token: Es reicht das OAuth-Access-Token der
dataCycle-Anmeldung durch (Scope `mcp`, siehe [OAuth](../oauth.md.erb)), die Tools laufen also mit
den Rechten der Person, die gerade chattet.

## Client einrichten

Claude Code, in `~/.claude.json` im Block des Projekt-Pfads oder per `claude mcp add`:

```json
"mcpServers": {
  "datacycle": {
    "type": "http",
    "url": "http://localhost:3003/api/mcp",
    "headers": { "Authorization": "Bearer DEIN_TOKEN" }
  },
  "datacycle-endpoint": {
    "type": "http",
    "url": "http://localhost:3003/api/v4/endpoints/<ENDPOINT-ID>/mcp",
    "headers": { "Authorization": "Bearer DEIN_TOKEN" }
  }
}
```

`3003` ist der Standard von `PUBLIC_APPLICATION_PORT`, `3036` der Vite-Dev-Server. Die Endpoint-IDs
liefert `list_endpoints` am globalen Server. Claude Desktop lädt keine HTTP-Server und braucht eine
Brücke: [`claude-desktop/`](claude-desktop/README.md).

## Rauchtest

```bash
curl -s -X POST "http://localhost:3003/api/mcp" \
  -H "Authorization: Bearer $DC_API_TOKEN" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_endpoints","arguments":{}}}'
```

Jedes Tool antwortet in derselben Hülle: `{"ok": true, "data": …}`, im Fehlerfall `{"ok": false,
"errors": [{"source", "title", "detail"}]}` wie die REST-API. `warnings` steht nur dabei, wenn eine
Zahl auf etwas beruht, das nicht gegriffen hat, etwa eine Concept-ID, die nichts filtert.
`measured_at` steht bei `describe_endpoint`, `list_details`, `list_templates`, `list_facets` und `resolve_place`:
Deren Zählungen kommen aus einem Cache und können bis zu einem Tag alt sein; `measured_at` sagt, wann
sie gemessen wurden. Die Zählungen von `search_contents` sind immer aktuell.

## Fallstricke

- **401 bei jedem Tool**: der Token fehlt oder ist ungültig, oder der Nutzer darf die gespeicherte
  Suche oder Merkliste im Backend nicht öffnen; alle Fälle antworten absichtlich gleich. Erst den
  Token gegen `/api/mcp` prüfen, dann die Endpoint-ID.
- **Tools fehlen**: Mount oder `:write_enabled:` ist aus, oder der Client cacht die Tool-Liste. Nach
  einer Änderung `web` und den Client neu starten.
- **Attributnamen beim Schreiben** kommen aus `list_writable_attributes`, nicht aus `get_schema`: ein
  API-Name als Schlüssel legt den Datensatz an und verwirft den Wert.
- **Attribut wird ignoriert**: geschrieben wird nur, was der Nutzer im Editor desselben Inhalts
  bearbeiten darf. Bei importierten Inhalten sind das meist nur wenige Felder;
  `list_writable_attributes` mit der `id` des Inhalts nennt sie.
