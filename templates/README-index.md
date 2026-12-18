# Wissens-Index

Lokaler KI-Suchindex über alle Unterlagen dieses Ordners. Läuft komplett offline.

| Pfad | Inhalt |
|---|---|
| `raw/` | Docling-Ausgabe: 1 Markdown pro Quelldatei (PDF/DOCX/PPTX) |
| `md/` | Aufgeteilt: 1 Datei pro § / Artikel (Gesetze) bzw. pro Dokumentteil – **das wird indexiert** |
| `tools/split.py` | Aufteilungs-Logik |
| `build.sh` | Ein Befehl für alles |
| `index.conf` | Index-Name + Beschreibung |
| `names.json` | Kurznamen, Aliase, Schreibvarianten, Gesetze-Ordner |
| `~/.cache/qmd/<name>.sqlite` | Datenbank (bewusst außerhalb von Cloud-Ordnern) |

Update: `bash .index/build.sh` (inkrementell) bzw. `bash .index/build.sh --full`.
Manuell suchen: `qmd --index <name> query "Frage in eigenen Worten"`.
