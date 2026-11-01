# MCP (Model Context Protocol) — Doku-Übersicht

| Datei | Wofür |
|---|---|
| [`setup.md`](setup.md) | **Einstieg.** Einschalten, Kontext der Instanz, Zugang, Client-Config, Rauchtest, Fallstricke. |
| [`claude-desktop/`](claude-desktop/README.md) | Dieselben Server in **Claude Desktop**, das keine HTTP-Server lädt und dafür die stdio-Brücke [`mcp-http-bridge.py`](claude-desktop/mcp-http-bridge.py) braucht. |

Architektur und Begründungen stehen als Doc-Blöcke am Code: `DataCycleCore::Mcp`,
`McpTransportConcern`, `Mcp::Servers::Base`, `Mcp::Tools::Base`.

Was nur für eine Instanz gilt (Test-Endpoints, Prüfabfragen mit Sollwerten, Beschreibungen der eigenen
Klassifizierungsbäume), liegt im Repo dieser Instanz.
