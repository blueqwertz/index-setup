# index-setup

Local, offline AI search index for a university course folder (statutes, slides, textbooks, past exams) with page-exact citations, exposed to Claude Code / Codex via an MCP server.

**This repository is written for AI agents.** If you are an agent: read [`AGENTS.md`](AGENTS.md) and follow it. It contains the full setup procedure.

## For the human

Open Claude Code in your course folder and paste:

> Set up the index from https://github.com/blueqwertz/index-setup in this folder. Clone the repo, read its AGENTS.md and follow it.

Stack: [qmd](https://www.npmjs.com/package/@tobilu/qmd) (hybrid search + MCP), [Docling](https://github.com/docling-project/docling) (PDF → Markdown), tesseract/Apple Vision (OCR), poppler. Everything runs locally.

Layout: `AGENTS.md` (playbook) · `install.sh` (installs into a course folder) · `payload/.index/` (`build.sh`, `tools/split.py`, OCR helpers) · `templates/` (course rules).
