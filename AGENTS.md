# AGENTS.md – playbook for AI agents (Claude Code, Codex, …)

You were pointed at this repository by a user who wants a **local, offline knowledge index over a university course folder** (PDF/DOCX/PPTX: statutes, slides, textbooks, past exams). After setup, the user's agent can search the folder with hybrid search (keyword + semantic + rerank) through an MCP server and must cite sources precisely (norm, page, margin number).

**Speak German with the user** unless they write in another language. Work autonomously; ask only the questions in step 1. Do not publish, push, or upload anything. Everything runs locally.

## What the system is

```
<course-dir>/                      one index per course folder
├── <any subfolders with PDF/DOCX/PPTX>
├── .index/
│   ├── build.sh                   one command: convert -> split -> index -> embed (incremental)
│   ├── index.conf                 INDEX_NAME, DESCRIPTION
│   ├── names.json                 {"short":{}, "aliases":{}, "spelling":{}, "legal_dirs":["Gesetze"]}
│   ├── tools/split.py             one file per § / Art. (laws) or per heading part (slides, books)
│   ├── tools/ocr.swift | ocr-linux.sh   OCR fallback for scanned PDFs
│   ├── raw/                       Docling output, 1 Markdown per source (generated)
│   └── md/                        split chunks, THIS is what gets indexed (generated)
├── .mcp.json                      registers `qmd --index <name> mcp` as MCP server
└── .claude/CLAUDE.md              citation / correctness rules for the agent
~/.cache/qmd/<name>.sqlite         database, deliberately OUTSIDE cloud-sync folders
~/.config/qmd/<name>.yml           qmd config (embedding model pinned here by build.sh)
```

Key design points (do not "simplify" these away):
- **PDF page markers.** For PDFs outside `legal_dirs`, `build.sh` exports page-wise Markdown with `<!-- Seite N -->`; `split.py` turns these into `**[PDF-S. N]**` so every chunk carries verifiable page numbers.
- **One file per norm.** Chunks of statutes are `§`/`Art` granular and start with a `>` line: `Quelle · Fassung vom … · Norm: …`, plus a `Suchbegriffe:` line with citation variants (`§ 170`, `§170`, `Par 170`).
- **DB outside the cloud folder**, files in `md/` are only rewritten when content changed (avoids sync storms).
- Fully local: Docling (convert), tesseract / Apple Vision (OCR), qmd (search, embeddings via a local GGUF model).

## Setup procedure

### 1. Ask the user (one message, all questions together)
1. Path of the course folder (the folder that contains the course PDFs). Default: current working directory.
2. Index name: `[a-z0-9_-]+`, e.g. `steuerrecht`.
3. One-sentence description of the contents (becomes search context).
4. Which top-level subfolders contain **statutes/treaties** (split per § / Art.)? Default `Gesetze`. All other folders are treated as slides/books/notes.
5. Citation style for the course (e.g. Austrian: `§ 110 Abs 1 Z 1 StPO`).

### 2. Check and install prerequisites (only what is missing; tell the user before installing)
| Tool | Check | Install |
|---|---|---|
| Node.js + npm | `node -v` | macOS `brew install node`; Linux via distro/nvm |
| qmd | `qmd --help` | `npm install -g @tobilu/qmd` |
| docling | `docling --help` | `uv tool install docling` or `pipx install docling` |
| poppler (`pdftotext`, `pdftoppm`, `pdfinfo`) | `pdftotext -v` | macOS `brew install poppler`; Debian `apt install poppler-utils` |
| tesseract + `deu`, `eng` (optional but recommended, OCR for scans) | `tesseract --list-langs` | macOS `brew install tesseract tesseract-lang`; Debian `apt install tesseract-ocr tesseract-ocr-deu` |
| Python 3.9+ | `python3 -V` | system |

Platform notes: macOS and Linux work as is. On Windows use WSL2 (the scripts are bash). `build.sh` hard-codes `PATH="/opt/homebrew/bin:$HOME/.local/bin:$PATH"` – extend it if tools live elsewhere. On macOS, `build.sh` compiles `tools/ocr.swift` with `swiftc` if available (Apple Vision OCR); otherwise it falls back to tesseract.
Machine with ≤ 8 GB RAM: warn the user that the first build is heavy; run it in the background and offer to convert in batches.

### 3. Install into the course folder
```bash
bash install.sh "<course-dir>" "<index-name>" "<description>" <legal_dir> [<legal_dir> ...]
```
This copies `.index/build.sh` and `.index/tools/*`, and creates `index.conf`, `names.json`, `.mcp.json`, `.claude/CLAUDE.md`, `.index/README.md`. It never overwrites existing user files (writes `*.new` instead). If `.claude/CLAUDE.md` existed already, merge the rules from the `*.new` file into it by hand. Then fill the citation-style line at the end of `.claude/CLAUDE.md`.

If the course folder is inside OneDrive/iCloud/Dropbox: that is fine (the DB lives in `~/.cache/qmd`), but tell the user that `.index/raw` and `.index/md` will sync.

### 4. First build (long-running, run in background, report progress)
```bash
bash "<course-dir>/.index/build.sh"
```
It downloads the embedding model on first use (`Qwen3-Embedding-0.6B`, a few hundred MB) – tell the user beforehand. Read the output to the end. If a source is reported as "keine Rohdatei" or empty, simply run `build.sh` once more (incremental; Docling conversion can fail transiently on the first run, e.g. while models download) and only then investigate. The last block lists sources with < 400 characters of text: report these (scanned or broken PDFs); re-run helps only after fixing OCR.

### 5. Verify (mandatory, show the user the results)
1. `qmd --index <name> status` – document count > 0, embeddings generated.
2. Read one statute chunk, one slide chunk and (if present) one book chunk via `qmd --index <name> get "<path>"`; compare against the source PDF: complete text? page number right? `>` line has a Fassung date?
3. Three test searches with `qmd --index <name> query "…"` (exact citation, keyword, paraphrase). Show hits.
4. Look for statutes that were not split per § / Art (one giant file instead of many): fix `legal_dirs` in `names.json`, then `bash .index/build.sh --full`.

### 6. Hand over
- Tell the user to restart Claude Code in the course folder and check `/mcp` shows `qmd` connected. (Codex: add the same server to `.codex/config.toml`.)
- Explain updates: new files → `bash .index/build.sh`; changes to `names.json`/`split.py` → `bash .index/build.sh --full`.
- Summarise: files indexed, problem sources, where everything lives. Do not invent numbers; use the real output.

## Extending (only if the user asks)
- Short names/aliases for sources: `names.json` → `short` (file stem → display name), `aliases`, `spelling`; then `--full`.
- Official legal database (e.g. Austrian RIS) as a second MCP server: separate, not part of this repo.
- A second course: run `install.sh` again with another folder and another index name. One index per course.

## Do not
- Do not write the tooling from scratch – use `payload/`. Adapt paths/OCR only if the platform requires it.
- Do not put the qmd DB or `raw/`/`md/` into git or into this repo.
- Do not make up law text, page numbers or citations while verifying; read the source.
