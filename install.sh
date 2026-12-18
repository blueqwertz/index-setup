#!/usr/bin/env bash
# Installs the index tooling into ONE course folder. Does NOT build the index (run .index/build.sh afterwards).
# Usage: bash install.sh <course-dir> <index-name> "<description>" [legal_dir ...]
#   index-name : lowercase, no spaces, e.g. steuerrecht
#   description: one sentence, used as qmd context (what is in the folder)
#   legal_dir  : top-level folders (relative to course-dir) whose PDFs are statutes, split per § / Art. Default: Gesetze
# Idempotent: existing index.conf / names.json / .mcp.json / .claude/CLAUDE.md are never overwritten (a *.new file is written instead).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
COURSE="${1:?course-dir missing}"; NAME="${2:?index-name missing}"; DESC="${3:?description missing}"; shift 3 || true
LEGAL=("$@"); [[ ${#LEGAL[@]} -gt 0 ]] || LEGAL=(Gesetze)
[[ -d "$COURSE" ]] || { echo "not a directory: $COURSE" >&2; exit 1; }
[[ "$NAME" =~ ^[a-z0-9_-]+$ ]] || { echo "index-name must match [a-z0-9_-]+" >&2; exit 1; }
COURSE="$(cd "$COURSE" && pwd)"
COURSE_NAME="$(basename "$COURSE")"

put() { # put <dest> ; content on stdin; never overwrite
  local dest="$1"; mkdir -p "$(dirname "$dest")"
  if [[ -e "$dest" ]]; then cat > "$dest.new"; echo "exists, wrote $dest.new instead"; else cat > "$dest"; echo "created $dest"; fi
}

# 1. tooling (build.sh, tools/) - always refreshed, these are not user data
mkdir -p "$COURSE/.index/tools"
cp "$HERE/payload/.index/build.sh" "$COURSE/.index/build.sh"
cp "$HERE"/payload/.index/tools/* "$COURSE/.index/tools/"
chmod +x "$COURSE/.index/build.sh" "$COURSE/.index/tools/ocr-linux.sh"

# 2. index.conf (shell-quoted, sourced by build.sh)
{ printf 'INDEX_NAME=%q\n' "$NAME"; printf 'DESCRIPTION=%q\n' "$DESC"; } | put "$COURSE/.index/index.conf"

# 3. names.json
python3 - "${LEGAL[@]}" <<'PY' | put "$COURSE/.index/names.json"
import json, sys
print(json.dumps({"short": {}, "aliases": {}, "spelling": {}, "legal_dirs": sys.argv[1:]}, ensure_ascii=False, indent=2))
PY

# 4. .mcp.json (qmd MCP server). PATH contains the dir where qmd lives.
QMD_DIR="$(dirname "$(command -v qmd 2>/dev/null || echo /usr/local/bin/qmd)")"
python3 - "$NAME" "$QMD_DIR" <<'PY' | put "$COURSE/.mcp.json"
import json, sys
name, qdir = sys.argv[1:3]
path = ":".join(dict.fromkeys([qdir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]))
print(json.dumps({"mcpServers": {"qmd": {"command": "/usr/bin/env", "args": ["qmd", "--index", name, "mcp"], "env": {"PATH": path}}}}, indent=2))
PY

# 5. .claude/CLAUDE.md from template
sed -e "s|__COURSE__|$COURSE_NAME|g" -e "s|__INDEX__|$NAME|g" "$HERE/templates/course-CLAUDE.md" | put "$COURSE/.claude/CLAUDE.md"

# 5b. .index/README.md
sed -e "s|<name>|$NAME|g" "$HERE/templates/README-index.md" | put "$COURSE/.index/README.md"

# 6. keep the index tooling out of git noise if the folder is a repo
if [[ -d "$COURSE/.git" ]] && ! grep -qs '^\.index/raw/' "$COURSE/.gitignore" 2>/dev/null; then
  printf '.index/raw/\n.index/md/\n.index/tools/ocr\n' >> "$COURSE/.gitignore"
fi

echo
echo "Done. Next: bash \"$COURSE/.index/build.sh\"   (first run converts everything and downloads models; can take long)"
