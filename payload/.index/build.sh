#!/usr/bin/env bash
# Rebuild the knowledge index for this folder.
#   1. Docling: convert new/changed PDF/DOCX/PPTX -> .index/raw/*.md (incremental)
#   2. split.py: one Markdown file per § / Artikel (laws) or per part (slides, notes) -> .index/md/
#   (Wiki/*.md des Kurses wird unverändert mit indexiert -> md/Wiki/)
#   3. qmd: re-index + embed into this folder's own named index (DB in ~/.cache/qmd, outside OneDrive)
# Usage: .index/build.sh            (incremental)
#        .index/build.sh --full     (re-convert everything)
set -euo pipefail
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$PATH"

IDX="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$IDX")"
RAW="$IDX/raw"
# shellcheck source=/dev/null
source "$IDX/index.conf"
: "${INDEX_NAME:?INDEX_NAME fehlt in .index/index.conf}"
EMBED_MODEL="${EMBED_MODEL:-hf:Qwen/Qwen3-Embedding-0.6B-GGUF/Qwen3-Embedding-0.6B-Q8_0.gguf}"
Q=(qmd --index "$INDEX_NAME")
CFG="${QMD_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/qmd}/$INDEX_NAME.yml"

mkdir -p "$RAW"
[[ "${1:-}" == "--full" ]] && rm -f "$RAW"/*.md

# --- 1. Docling (incremental) ---------------------------------------------
# PDFs ausserhalb der legal_dirs (Bücher, Folien, Skripten ...) werden als JSON konvertiert und seitenweise nach
# Markdown exportiert ("<!-- Seite N -->"), damit split.py PDF-Seitenzahlen in die Chunks schreiben kann.
# Gesetze (legal_dirs) und DOCX gehen direkt nach Markdown (keine Seitenangaben nötig).
cd "$ROOT"
sources_json="{"
while IFS= read -r -d '' f; do
  rel="${f#./}"
  stem="$(basename "${rel%.*}")"
  sources_json+="$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1])+":"+json.dumps(sys.argv[2])+",")' "$stem" "$rel")"
done < <(find . \( -name '.*' -a ! -name '.' \) -prune -o \
          -type f \( -iname '*.pdf' -o -iname '*.docx' -o -iname '*.pptx' \) ! -name '~$*' -print0)
echo "${sources_json%,}}" > "$RAW/_sources.json"

# Python des Docling-Tools (hat docling_core); Fallback: python3
DOCLING_PY="$(head -1 "$(command -v docling)" | sed -n 's/^#!//p')"
[[ -x "$DOCLING_PY" ]] || DOCLING_PY=python3

plan="$(python3 - "$IDX" "$RAW" "$ROOT" <<'PY'
import json, os, sys, pathlib
idx, raw, root = map(pathlib.Path, sys.argv[1:4])
src = json.loads((raw / "_sources.json").read_text())
cfgp = idx / "names.json"
legal = (json.loads(cfgp.read_text()).get("legal_dirs") if cfgp.exists() else None) or ["Gesetze"]
for stem, rel in src.items():
    out = raw / f"{stem}.md"
    is_pdf = rel.lower().endswith(".pdf")
    paged = is_pdf and rel.split("/")[0] not in legal
    todo = (not out.exists()) or os.path.getmtime(root / rel) > os.path.getmtime(out)
    if not todo and paged:
        head = out.read_text(encoding="utf-8", errors="replace")[:200]
        todo = "<!-- Seiten:" not in head and "<!-- OCR -->" not in head
    if todo:
        print(("P" if paged else "M") + "\t" + rel)
PY
)"
todoP=(); todoM=()
while IFS=$'\t' read -r kind rel; do
  [[ "$kind" == P ]] && todoP+=("$rel")
  [[ "$kind" == M ]] && todoM+=("$rel")
done <<< "$plan"

if (( ${#todoM[@]} )); then
  echo "Docling (Markdown): ${#todoM[@]} Datei(en) konvertieren ..."
  docling --to md --no-ocr --image-export-mode placeholder --output "$RAW" "${todoM[@]}" >> "$RAW/_docling.log" 2>&1
fi
if (( ${#todoP[@]} )); then
  echo "Docling (mit Seitenzahlen): ${#todoP[@]} PDF(s) konvertieren ..."
  JT="$RAW/.json-tmp"; rm -rf "$JT"; mkdir -p "$JT"
  docling --to json --no-ocr --image-export-mode placeholder --output "$JT" "${todoP[@]}" >> "$RAW/_docling.log" 2>&1 || true
  "$DOCLING_PY" - "$JT" "$RAW" <<'PY' 2>&1 | grep -v 'redirects.py' || true
import sys, pathlib
from docling_core.types.doc import DoclingDocument
jt, raw = map(pathlib.Path, sys.argv[1:3])
for j in sorted(jt.glob("*.json")):
    try:
        d = DoclingDocument.load_from_json(j)
        pages = sorted(d.pages)
        parts = [f"<!-- Seiten: {max(pages) if pages else 0} -->"]
        for n in pages:
            t = d.export_to_markdown(page_no=n, image_placeholder="<!-- image -->").strip()
            if t.replace("<!-- image -->", "").strip():
                parts.append(f"<!-- Seite {n} -->\n\n{t}")
        (raw / f"{j.stem}.md").write_text("\n\n".join(parts) + "\n", encoding="utf-8")
    except Exception as e:
        print("Seiten-Export fehlgeschlagen:", j.name, e)
PY
  rm -rf "$JT"
fi
(( ${#todoM[@]} + ${#todoP[@]} )) || echo "Docling: nichts Neues."

# --- 1b. OCR-Fallback für gescannte PDFs (offline) ---------------------------
# Docling läuft mit --no-ocr; PDFs ohne Textebene kommen leer zurück -> hier nachholen.
# macOS: Apple Vision (tools/ocr.swift)   Linux: tesseract + pdftoppm (tools/ocr-linux.sh)
OCR_BIN=""
if [[ "$(uname)" == "Darwin" ]] && command -v swiftc >/dev/null; then
  OCR_BIN="$IDX/tools/ocr"
  if [[ ! -x "$OCR_BIN" || "$IDX/tools/ocr.swift" -nt "$OCR_BIN" ]]; then
    swiftc -O "$IDX/tools/ocr.swift" -o "$OCR_BIN" 2>&1 | tail -3 || true
  fi
elif [[ -f "$IDX/tools/ocr-linux.sh" ]] && command -v tesseract >/dev/null && command -v pdftoppm >/dev/null; then
  chmod +x "$IDX/tools/ocr-linux.sh" 2>/dev/null || true
  OCR_BIN="$IDX/tools/ocr-linux.sh"
fi
if [[ -n "$OCR_BIN" ]]; then
  python3 - "$RAW" "$ROOT" "$OCR_BIN" <<'PY'
import json, re, subprocess, sys, pathlib
raw, root, ocr = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
src = json.loads((raw / "_sources.json").read_text())
WM = re.compile(r"(?:dmuwodmf)+-?[0-9a-f]*")
MARK = re.compile(r"<!--.*?-->")
for stem, rel in src.items():
    md = raw / f"{stem}.md"
    if not rel.lower().endswith(".pdf") or not md.exists() or not pathlib.Path(ocr).exists():
        continue
    t = md.read_text(encoding="utf-8")
    if "<!-- OCR -->" in t:
        continue
    real = MARK.sub("", WM.sub("", t)).strip()
    m = re.search(r"<!-- Seiten: (\d+) -->", t)
    npages = int(m.group(1)) if m else 1
    if len(real) >= 1500 or len(real) >= 300 * npages:
        continue
    print("OCR:", rel, flush=True)
    r = subprocess.run([ocr, str(root / rel)], capture_output=True, text=True)
    text = WM.sub("", r.stdout).strip()
    if r.returncode == 0 and len(MARK.sub("", text).strip()) > len(real):
        md.write_text(f"<!-- OCR -->\n\n{text}\n", encoding="utf-8")
    else:
        print("  OCR ohne Ergebnis:", rel, r.stderr[:200])
PY
fi

# --- 1c. Seitenweise ergänzen (Folien/Bücher mit Seitenmarken) -------------------
# Docling übersieht Text in Grafiken/Formen einzelner Folien. Für Seiten mit (fast) keinem Text:
# zuerst pdftotext (Textebene), sonst tesseract-OCR nur dieser Seite. Ergebnis ersetzt den Seitenblock.
# Bereits geprüfte Dateien tragen "<!-- Seitenergänzung -->" und werden übersprungen.
if command -v pdftotext >/dev/null; then
  python3 - "$RAW" "$ROOT" <<'PY'
import json, re, shutil, subprocess, sys, tempfile, pathlib
raw, root = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
src = json.loads((raw / "_sources.json").read_text())
ocr_ok = bool(shutil.which("tesseract") and shutil.which("pdftoppm"))
langs = "deu+eng"
MARK = re.compile(r"<!--.*?-->")
WM = re.compile(r"(?:dmuwodmf)+-?[0-9a-f]*")
def dens(s):
    return len(re.sub(r"\s", "", MARK.sub("", WM.sub("", s))))
for stem, rel in src.items():
    md = raw / f"{stem}.md"
    if not rel.lower().endswith(".pdf") or not md.exists():
        continue
    t = md.read_text(encoding="utf-8")
    m = re.search(r"<!-- Seiten: (\d+) -->", t)
    if not m or "<!-- Seitenergänzung -->" in t:
        continue
    n = int(m.group(1))
    parts = re.split(r"<!-- Seite (\d+) -->", t)
    head, pages = parts[0], {int(parts[i]): parts[i + 1] for i in range(1, len(parts), 2)}
    filled = 0
    for p in range(1, n + 1):
        old = pages.get(p, "")
        if dens(old) >= 60:
            continue
        new = subprocess.run(["pdftotext", "-layout", "-f", str(p), "-l", str(p), str(root / rel), "-"],
                             capture_output=True, text=True).stdout
        new = "\n".join(l.rstrip() for l in WM.sub("", new).splitlines()).strip()
        if dens(new) < 60 and ocr_ok:
            with tempfile.TemporaryDirectory() as td:
                subprocess.run(["pdftoppm", "-scale-to", "3000", "-gray", "-png", "-f", str(p), "-l", str(p),
                                str(root / rel), f"{td}/p"], capture_output=True)
                imgs = sorted(pathlib.Path(td).glob("p*.png"))
                if imgs:
                    new = subprocess.run(["tesseract", str(imgs[0]), "-", "-l", langs],
                                         capture_output=True, text=True).stdout.strip()
        if dens(new) > dens(old):
            pages[p] = f"\n\n{new}\n\n"
            filled += 1
    out = head.replace(m.group(0), m.group(0) + "\n<!-- Seitenergänzung -->", 1)
    out += "".join(f"<!-- Seite {p} -->{pages[p]}" for p in sorted(pages))
    md.write_text(out, encoding="utf-8")
    if filled:
        print(f"Seitenergänzung: {rel}: {filled} Seite(n)")
PY
fi

# --- 1d. Randziffern (Lehrbücher) ------------------------------------------------
# Docling verliert die Position der Randziffern (sie landen lose am Seitenende). Über die Koordinaten
# aus "pdftotext -bbox-layout" wird jede Rz der Zeile in gleicher Höhe zugeordnet und als
# "**[Rz N]**" vor den Absatz gesetzt. Nur bei klarer Rz-Folge (>= 100 Rz, >= 80 % zugeordnet).
if command -v pdftotext >/dev/null; then
  python3 - "$RAW" "$ROOT" <<'PY'
import html, json, re, subprocess, sys, pathlib, bisect

raw, root = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
only = None
src = json.loads((raw / "_sources.json").read_text())
LINE = re.compile(r'<line xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</line>', re.S)
WORD = re.compile(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">([^<]*)</word>')
PAGE = re.compile(r'<page width="([\d.]+)" height="([\d.]+)">(.*?)</page>', re.S)


def norm(s):
    s = re.sub(r"-\s*\n\s*", "", s)
    return re.sub(r"[^0-9a-zäöüß]+", "", s.lower())


def lis(seq):  # longest strictly increasing subsequence by value -> indices
    tails, prev, idx = [], [-1] * len(seq), []
    for i, v in enumerate(seq):
        k = bisect.bisect_left([seq[j] for j in idx], v)
        if k == len(idx):
            idx.append(i)
        else:
            idx[k] = i
        prev[i] = idx[k - 1] if k else -1
    out, i = [], idx[-1] if idx else -1
    while i >= 0:
        out.append(i); i = prev[i]
    return out[::-1]


def candidates(pdf):
    h = subprocess.run(["pdftotext", "-bbox-layout", str(pdf), "-"], capture_output=True, text=True).stdout
    res = []  # (page, rz, first words of line)
    for pno, pm in enumerate(PAGE.finditer(h), 1):
        W, H = float(pm.group(1)), float(pm.group(2))
        words = [(float(a), float(b), float(c), float(d), html.unescape(t)) for a, b, c, d, t in WORD.findall(pm.group(3))]
        # gedrehte Wasserzeichen am Rand (höher als breit) ignorieren
        words = [w for w in words if not ((w[3] - w[1]) > 1.5 * (w[2] - w[0]) and len(w[4]) > 2)]
        body = [w for w in words if len(w[4]) > 3 and not w[4].isdigit()]
        if len(body) < 30:
            continue
        xs = sorted(w[0] for w in body)
        xe = sorted(w[2] for w in body)
        cmin, cmax = xs[len(xs) // 50], xe[-len(xe) // 50 - 1]
        for w in words:
            if not re.fullmatch(r"\d{1,4}", w[4]) or w[1] > H * 0.88 or w[1] < H * 0.05:
                continue
            if not (w[2] < cmin - 2 or w[0] > cmax + 2):
                continue
            line = sorted([v for v in words if abs(v[1] - w[1]) < 3 and cmin - 2 <= v[0] <= cmax + 2], key=lambda v: v[0])
            if len(line) < 3:
                continue
            res.append((pno, int(w[4]), " ".join(v[4] for v in line[:6])))
    keep = lis([r[1] for r in res])
    return [res[i] for i in keep], len(res)


def apply(md, cands):
    t = md.read_text(encoding="utf-8")
    parts = re.split(r"(<!-- Seite \d+ -->)", t)
    pos = {int(re.search(r"\d+", parts[i]).group()): i + 1 for i in range(1, len(parts), 2)}
    hit = miss = 0
    for pno, rz, first in cands:
        i = pos.get(pno)
        if i is None:
            miss += 1; continue
        txt = parts[i]
        key = norm(first)[:28]
        if len(key) < 10:
            miss += 1; continue
        # map normalized index -> original index
        lines = txt.split("\n")
        done = False
        for li, l in enumerate(lines):
            if key[:18] and norm(l).startswith(key[:18]) or (len(norm(l)) > 40 and key in norm(l)[:len(key) + 4]):
                lines[li] = f"**[Rz {rz}]** " + re.sub(rf"\s+{rz}\s*$", "", l)
                # drop the loose margin number line on this page
                for lj, l2 in enumerate(lines):
                    if l2.strip() == str(rz):
                        lines[lj] = ""
                        break
                done = True
                break
        if done:
            parts[i] = "\n".join(lines); hit += 1
        else:
            miss += 1
    return "".join(parts), hit, miss


for stem, rel in src.items():
    if not rel.lower().endswith(".pdf") or (only and only not in rel):
        continue
    md = raw / f"{stem}.md"
    if not md.exists():
        continue
    t0 = md.read_text(encoding="utf-8")
    if "<!-- Seite " not in t0 or "<!-- Randziffern -->" in t0:
        continue
    c, total = candidates(root / rel)
    if len(c) < 50:
        continue
    new, hit, miss = apply(md, c)
    if len(c) >= 100 and hit >= 0.8 * len(c):
        new = re.sub(r"(<!-- Seiten: \d+ -->)", r"\1\n<!-- Randziffern -->", new, count=1)
        md.write_text(new, encoding="utf-8")
        print(f"Randziffern: {rel}: {hit} von {len(c)} zugeordnet")
PY
fi

python3 - "$RAW" <<'PY'
import json, sys, pathlib
raw = pathlib.Path(sys.argv[1]); src = json.loads((raw / "_sources.json").read_text())
for md in raw.glob("*.md"):
    if md.stem not in src:
        md.unlink(); print("entfernt:", md.name)
PY

# Warnliste: Quellen mit (fast) leerem Text -> würden unauffindbar im Index fehlen
warn_empty() {
python3 - "$RAW" <<'PY'
import json, re, sys, pathlib
raw = pathlib.Path(sys.argv[1]); src = json.loads((raw / "_sources.json").read_text())
WM = re.compile(r"(?:dmuwodmf)+-?[0-9a-f]*"); MARK = re.compile(r"<!--.*?-->")
bad = []
for stem, rel in sorted(src.items(), key=lambda kv: kv[1]):
    md = raw / f"{stem}.md"
    n = len(re.sub(r"\s+", "", MARK.sub("", WM.sub("", md.read_text(encoding="utf-8")))) ) if md.exists() else -1
    if n < 400:
        bad.append((rel, n))
if bad:
    print("\n" + "!" * 70)
    print(f"WARNUNG: {len(bad)} Quelle(n) mit < 400 Zeichen Text (nach OCR) – NICHT durchsuchbar:")
    for rel, n in bad:
        print(f"  - {rel}  ({'keine Rohdatei' if n < 0 else str(n) + ' Zeichen'})")
    print("!" * 70)
else:
    print("Leere-Dokumente-Check: alle Quellen haben Text (>= 400 Zeichen).")
PY
}

# --- 2. Split ---------------------------------------------------------------
python3 "$IDX/tools/split.py" "$ROOT"

# --- 3. qmd -----------------------------------------------------------------
if ! "${Q[@]}" collection list 2>/dev/null | grep "^$INDEX_NAME\b" >/dev/null; then  # ohne -q: sonst SIGPIPE + pipefail
  "${Q[@]}" collection add "$IDX/md" --name "$INDEX_NAME"
  [[ -n "${DESCRIPTION:-}" ]] && "${Q[@]}" context add "qmd://$INDEX_NAME/" "$DESCRIPTION"
fi
# Pin the multilingual embedding model in this index's config
python3 - "$CFG" "$EMBED_MODEL" <<'PY'
import re, sys, pathlib
p, model = pathlib.Path(sys.argv[1]), sys.argv[2]
s = p.read_text() if p.exists() else ""
if re.search(r"^\s+embed:.*$", s, re.M):
    s = re.sub(r"^(\s+embed:).*$", lambda m: f"{m.group(1)} {model}", s, flags=re.M)
elif re.search(r"^models:", s, re.M):
    s = re.sub(r"^models:\n", f"models:\n  embed: {model}\n", s, flags=re.M)
else:
    s += f"\nmodels:\n  embed: {model}\n"
p.write_text(s)
PY
"${Q[@]}" update
"${Q[@]}" embed
"${Q[@]}" status | sed -n '1,12p'
warn_empty
