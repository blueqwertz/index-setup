# Kurs: __COURSE__

## Wissens-Index

- qmd-Collection: `__INDEX__` (MCP-Server `qmd`, Konfiguration in `../.mcp.json`; Aufbau: `.index/README.md`).
- Sind die qmd-Tools noch nicht geladen: `ToolSearch` mit `select:mcp__qmd__query,mcp__qmd__get,mcp__qmd__multi_get`.

## Regeln

### Quellen-Rangfolge
1. **Normtext** aus dem Index (qmd `get`), in der dort angegebenen Fassung.
2. **Kursunterlagen**: Folien, Skripten, Vorbereitungsblätter, Fälle.
3. **Lehrbücher und Literatur** im Index.
4. Offizielle Rechtsdatenbank (z. B. RIS), falls angebunden.
5. Allgemeinwissen – nur wenn nichts anderes vorhanden, und dann ausdrücklich als solches gekennzeichnet.

Widersprechen sich Kursunterlagen und Lehrbuch: beide Positionen nennen, für die Prüfung gilt die Linie der Kursunterlagen.

### Korrektheit
- Normtext **nie aus dem Gedächtnis**. Vor jeder Aussage über den Inhalt einer Norm die Norm per `get` wörtlich lesen.
- Jede rechtliche Aussage braucht eine Fundstelle: Norm (§/Art, Abs, Z) bzw. Quelldatei mit Seite/Folie/Rz. Ohne Fundstelle: `[unbelegt]`.
- Wörtliche Zitate nur aus Stellen, die in dieser Sitzung tatsächlich gelesen wurden.
- Geschäftszahlen, Fundstellen und Autorennamen nie erfinden.
- Fassung: Die `>`-Zeile jeder Index-Datei nennt das Fassungsdatum. Ist es älter als das laufende Semester oder kommt es auf die aktuelle Rechtslage an, gegen die offizielle Datenbank prüfen.
- Kein Treffer im Index heißt: sagen, dass nichts gefunden wurde – nicht raten. Wirkt eine Index-Datei leer oder verstümmelt, das Original-PDF direkt lesen und den Fehler melden.
- Unsicherheit und Streitstände offen ausweisen.

### Arbeitsweise
- Zuerst den Index nutzen, nicht die großen PDFs.
- Bekannte Norm → direkt `get` per Pfad. Sonst `query` mit `intent:` + `lex:` (exakte Begriffe/Fundstellen) + `vec:` (Umschreibung), dann `get`/`multi_get`.
- Jede Index-Datei = eine Norm (§ / Art) bzw. ein Dokumentteil; die `>`-Zeile nennt Quelle, Fassung und Norm. Mit Fundstelle zitieren.
- Index-Updates macht der Nutzer selbst: `bash .index/build.sh` (nach Änderungen an `names.json` oder `split.py`: `--full`).
- Zitierweise: **[hier eintragen, z. B. österreichisch: `§ 110 Abs 1 Z 1 StPO`]**
