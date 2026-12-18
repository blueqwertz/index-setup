#!/usr/bin/env bash
# OCR für gescannte PDFs unter Linux (pdftoppm + tesseract, offline, Deutsch + Englisch).
# Gegenstück zu ocr.swift (macOS); gleiche Ausgabe: Markdown mit "<!-- Seite N -->" je Seite auf stdout.
# Aufruf: ocr-linux.sh <datei.pdf>
# Seiten laufen parallel (1 tesseract-Thread je Seite, so viele Seiten wie CPUs);
# Rendern mit -scale-to 3500 (lange Seite max. 3500 px ≈ 300 dpi bei A4), damit übergroße
# MediaBoxen (z. B. 4284 × 5712 pt) nicht zu 18 000 × 24 000 px-Bildern werden.
set -euo pipefail
pdf="${1:?Usage: ocr-linux.sh <datei.pdf>}"
for c in pdfinfo pdftoppm tesseract xargs; do
  command -v "$c" >/dev/null || { echo "ocr-linux: $c fehlt (apt install poppler-utils tesseract-ocr tesseract-ocr-deu)" >&2; exit 1; }
done
langs="$(tesseract --list-langs 2>/dev/null | grep -xE 'deu|eng' | paste -sd+ -)"
[[ -n "$langs" ]] || langs=eng
export OMP_THREAD_LIMIT=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
n="$(pdfinfo "$pdf" 2>/dev/null | awk '/^Pages:/{print $2}')"
[[ "$n" =~ ^[0-9]+$ ]] || { echo "ocr-linux: Seitenzahl nicht lesbar: $pdf" >&2; exit 1; }
jobs="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
[[ "$jobs" =~ ^[0-9]+$ && "$jobs" -ge 1 ]] || jobs=4
# nproc kann in Containern die Host-Kerne melden (nicht die reservierten) -> begrenzen
if (( jobs > ${INDEX_OCR_JOBS:-8} )); then jobs=${INDEX_OCR_JOBS:-8}; fi

# eine Seite: rendern -> OCR -> $tmp/<i>.txt (fehlende/fehlgeschlagene Seite = leere Datei)
page() {
  local i="$1" d="$tmp/$1"
  mkdir -p "$d"
  pdftoppm -scale-to 3500 -gray -png -f "$i" -l "$i" "$pdf" "$d/p" 2>/dev/null || true
  : > "$tmp/$i.txt"
  for img in "$d"/p*.png; do
    [[ -e "$img" ]] && { tesseract "$img" - -l "$langs" 2>/dev/null >> "$tmp/$i.txt" || true; }
  done
  rm -rf "$d"
}
export -f page
export pdf tmp langs
(( n > 0 )) && seq 1 "$n" | xargs -P "$jobs" -I{} bash -c 'page "$1"' _ {}

for ((i = 1; i <= n; i++)); do
  printf '\n<!-- Seite %d -->\n\n' "$i"
  [[ -f "$tmp/$i.txt" ]] && cat "$tmp/$i.txt"
done
exit 0
