#!/usr/bin/env python3
"""Split Docling markdown (.index/raw/*.md) into one file per legal unit (§ / Artikel)
or, for slides and notes, into heading-based parts. Output: .index/md/<Kategorie>/<Kurzname>/...

Usage: python3 split.py <course_root>
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1]).resolve()
IDX = ROOT / ".index"
RAW = IDX / "raw"
OUT = IDX / "md"


# Generated files are only rewritten when their content changes, so unchanged chunks keep their
# mtime. Otherwise every nightly build bumps ~10k files and Syncthing/OneDrive see them as changed.
import unicodedata
_STALE = {}


def _key(path):
    return unicodedata.normalize("NFC", str(path))


def _emit(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    _STALE.pop(_key(path), None)
    try:
        if path.read_text(encoding="utf-8") == text:
            return
    except (FileNotFoundError, UnicodeDecodeError):
        pass
    path.write_text(text, encoding="utf-8")

SOURCES = json.loads((RAW / "_sources.json").read_text(encoding="utf-8"))

# Folder-specific settings live in .index/names.json (optional):
#   {"short": {"<file stem>": "<short name>"}, "legal_dirs": ["Gesetze"]}
# short: display names for sources; legal_dirs: top-level folders split per § / Artikel
# (without legal_dirs, any file with >= 10 detected provisions is split per provision).
_cfg_path = IDX / "names.json"
CFG = json.loads(_cfg_path.read_text(encoding="utf-8")) if _cfg_path.exists() else {}
SHORT = CFG.get("short", {})
LEGAL_DIRS = CFG.get("legal_dirs")
# aliases: extra names per short name (e.g. "DBA AT-DE": ["DBA Österreich-Deutschland", ...])
# spelling: term found in body -> variants added as search terms (e.g. Betriebsstätte -> Betriebstätte)
ALIASES = CFG.get("aliases", {})
SPELLING = CFG.get("spelling", {})


def search_terms(short, kind, num, part, body_text):
    """Alias line so keyword search (BM25) finds a norm under common spellings/citations."""
    names = [short] + ALIASES.get(short, [])
    if kind == "§":
        cites = [f"§ {num}", f"§{num}", f"Paragraph {num}", f"Par {num}"]
    else:
        cites = [f"Art. {num}", f"Artikel {num}", f"Article {num}", f"Art{num}"]
    terms = [f"{c} {n}" for n in names for c in cites[:2]] + cites[2:]
    if part:
        terms.append(f"{part} {cites[0]} {short}")
    low = body_text.lower()
    for word, variants in SPELLING.items():
        if word.lower() in low:
            terms += variants
    seen, out = set(), []
    for t in terms:
        if t not in seen:
            seen.add(t); out.append(t)
    return " · ".join(out)

HEAD_UNIT = re.compile(r"^#{1,6}\s+(?:Zu\s+)?(Artikel|Article|ARTICLE|Art\.)\s+(\d+[a-z]?(?:\.\d+)?)\b[:.]?\s*[-–]?\s*(.*)$")
HEAD_ZU = re.compile(r"^#{1,6}\s+Zu\s+(?:Artikel|Art\.)\s+(\d+[a-z]?)", re.I)
# Docling setzt §-Anfänge mitunter als Fortsetzung einer nummerierten Liste ("3. § 296. ..."):
# optionales "N. "-Präfix zulassen, sonst landet der Paragraph im vorigen.
BODY_UNIT = re.compile(r"^(?:#{1,6}\s+)?(?:- )?(?:\d{1,3}\.\s)?(?:\(Anm\.: )?(§|Artikel|Art\.)\s?(\d+[a-z]*)\.(?:\s|$)")
TOC_ENTRY = re.compile(r"^(?:- )?(?:\(Anm\.: )?(§|Artikel|Art\.)\s?(\d+[a-z]*)\.\s+(.{3,160})$")
PARTS = [  # heading pattern -> part label (sections after the main treaty text)
    (re.compile(r"^#{1,6}\s+(SCHLUSS|ZUSATZ|Schluss|Zusatz)?(PROTOKOLL|Protokoll|protokoll)\b.{0,60}$"), "Protokoll"),
    (re.compile(r"^#{1,6}\s+.*Vorbehalte und Notifikationen"), "Vorbehalte AT"),
    (re.compile(r"^#{1,6}\s+.*(GENERIERTER TEXT DES MLI|SYNTHESI[SZ]ED TEXT)", re.I), "MLI-Synthese"),
]


def part_of(line):
    for rx, label in PARTS:
        if rx.match(line):
            return label
    return None
STRUCT = re.compile(r"(TEIL|Teil|ABSCHNITT|Abschnitt|HAUPTSTÜCK|Hauptstück|Chapter|CHAPTER|Part )")
HEADING = re.compile(r"^#{1,6}\s+(.*)$")


# Download-Wasserzeichen ("dmuwodmf…-<hash>") aus PDFs entfernen, damit sie Suche/Embeddings nicht stören
WATERMARK = re.compile(r"[ \t]*(?:dmuwodmf)+-?[0-9a-f]*")


def clean(lines):
    out = [l for l in lines if l.strip() != "<!-- image -->"]
    text = "\n".join(out)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip() + "\n"


def pad(num):
    m = re.match(r"(\d+)(.*)", num)
    return f"{int(m.group(1)):03d}{m.group(2)}" if m else num


def safe(name):
    return re.sub(r'[/:\\*?"<>|]', "-", name).strip()


def find_units(lines, use_parts=True):
    """Return (start_index_of_body, list of (line_no, kind, num, title_hint, part), via_head).

    use_parts: recognise treaty annexes ("Protokoll", MLI synthesis ...) as parts. Only meaningful
    for Art.-based treaties; for §-based laws (e.g. StPO § 96 "Protokoll") it is switched off below."""
    text_start = 0
    for i, l in enumerate(lines):
        if l.strip() == "## Text":
            text_start = i + 1
            break
    head_hits, body_hits = [], []
    part = ""
    for i in range(text_start, len(lines)):
        l = lines[i]
        pl = part_of(l) if use_parts else None
        if pl:
            part = pl
        m = HEAD_UNIT.match(l)
        if m and not l.lstrip("# ").startswith("§"):
            kind = "Art."
            zu = bool(HEAD_ZU.match(l))
            head_hits.append((i, kind, m.group(2), m.group(3).strip(), ("Protokoll" if zu and not part else part)))
            continue
        m = BODY_UNIT.match(l)
        if m:
            kind = "§" if m.group(1) == "§" else "Art."
            body_hits.append((i, kind, m.group(2), "", part))
    via_head = len(head_hits) >= len(body_hits)
    hits = head_hits if via_head else body_hits
    if use_parts and hits and sum(1 for h in hits if h[1] == "§") > len(hits) / 2:
        # §-based law: a heading like "Protokoll" is an ordinary section title, not a treaty annex
        return find_units(lines, use_parts=False)
    return text_start, hits, via_head


def toc_titles(lines, end):
    titles = {}
    for l in lines[:end]:
        m = TOC_ENTRY.match(l.strip())
        if m:
            kind = "§" if m.group(1) == "§" else "Art."
            t = m.group(3).strip().rstrip(")")
            if re.match(r"^(\(|\d+[a-z]?\.\s|[-–]\s)", t) or len(t) > 90 or t[-1:] in ":.;,":
                continue  # body text, not a table-of-contents title
            titles.setdefault((kind, m.group(2)), t)
    return titles


def next_heading_title(lines, i):
    for j in range(i + 1, min(i + 4, len(lines))):
        l = lines[j].strip()
        if not l:
            continue
        m = HEADING.match(l)
        if m and not HEAD_UNIT.match(l) and len(m.group(1)) < 120:
            return m.group(1).strip(), j
        return "", None
    return "", None


def split_back(buf, floor=0):
    """Move trailing headings / 'Beachte' notes of the previous unit to the next one.
    floor: index up to which nothing may be moved (the unit's own first line + carried-in lines)."""
    k = len(buf)
    while k > floor and (not buf[k - 1].strip() or HEADING.match(buf[k - 1])):
        k -= 1
    for j in range(max(floor, k - 8), k):
        if buf[j].strip().startswith("## Beachte für folgende Bestimmung"):
            k = j
            break
    return buf[:k], buf[k:]


SUB_BREAK = re.compile(r"^(?:- )?(?:\(\d+[a-z]?\)|\d+[a-z]?\.)\s")


def subsplit(body, limit=15000):
    """Split very long units (e.g. Übergangsbestimmungen) into parts at Abs./Z boundaries."""
    if sum(len(l) + 1 for l in body) <= limit:
        return [body]
    parts, cur, size = [], [], 0
    for l in body:
        if size > limit * 0.8 and SUB_BREAK.match(l):
            parts.append(cur)
            cur, size = [], 0
        cur.append(l)
        size += len(l) + 1
    if cur:
        parts.append(cur)
    return parts


def write(path, title, meta, body):
    _emit(path, f"# {title}\n\n> {meta}\n\n{clean(body)}")


def preceding_title(carry):
    """Title of a unit in RIS layout: the heading right before the '§ N.' line (not a structure
    heading, not a 'Beachte' note)."""
    for l in reversed(carry):
        m = HEADING.match(l)
        if not m:
            continue
        h = m.group(1).strip()
        if h.startswith(("Beachte für folgende Bestimmung", "Umsetzungshinweis", "(Anm.")) or HEAD_UNIT.match(l):
            continue
        if STRUCT.search(h) and len(h) < 120:
            continue
        if len(h) < 120:
            return h
    return ""


def split_legal(stem, src_rel, lines, outdir):
    short = SHORT.get(stem, stem)
    text_start, hits, via_head = find_units(lines)
    titles = toc_titles(lines, text_start or len(lines))
    stand = ""
    for l in lines[:10]:
        m = re.search(r"Fassung vom ([\d.]+)", l)
        if m:
            stand = f" · Fassung vom {m.group(1)}"
    n = 0
    # Preamble / general part (trailing headings belong to the first unit)
    first = hits[0][0] if hits else len(lines)
    pre_lines, carry = split_back(lines[:first]) if hits else (lines[:first], [])
    pre = subsplit(pre_lines)
    for ci, chunk in enumerate(pre, 1):
        suffix = f" Teil {ci:02d}" if len(pre) > 1 else ""
        write(outdir / f"{safe(short)} 000 Allgemein{suffix}.md", f"{short} – Titel, Präambel, Inhalt{suffix}",
              f"Quelle: {src_rel}{stand}", chunk)
        n += 1
    # Bei mehrfach vorkommender Nummer (RIS stellt z. B. Vorbehalte anderer Staaten "Artikel 1" vor den
    # Vertragstext) bekommt der Treffer mit echter Artikelüberschrift den Hauptnamen, die übrigen "(2)", "(3)" ...
    def rank(i):  # 2 = RIS-Artikelüberschrift "Artikel N - Titel", 1 = sonstiger Titel, 0 = ohne
        ln, _, _, hint, _ = hits[i]
        if re.match(r"^#{1,6}\s+(?:Artikel|Art\.)\s+\d+[a-z]?\s+[-–]\s+\S", lines[ln]):
            return 2
        return 1 if hint else 0
    primary = {}
    for i, (_, kind, num, hint, part) in enumerate(hits):
        key = (part, kind, num)
        if key not in primary or rank(i) > rank(primary[key]):
            primary[key] = i
    seen = {}
    struct = ""
    for idx, (ln, kind, num, hint, part) in enumerate(hits):
        end = hits[idx + 1][0] if idx + 1 < len(hits) else len(lines)
        carried_in = carry
        body = carried_in + lines[ln:end]
        own, carry = split_back(body, len(carried_in) + 1) if idx + 1 < len(hits) else (body, [])
        for l in own:
            hm = HEADING.match(l)
            if hm and STRUCT.search(hm.group(1)) and len(hm.group(1)) < 120:
                struct = hm.group(1).strip()
        title = hint
        if not title:
            title = preceding_title(carried_in)
        if not title and via_head:
            title, _ = next_heading_title(lines, ln)
        if not title:
            title = titles.get((kind, num), "")
        key = (part, kind, num)
        if primary[key] == idx:
            dup = ""
        else:
            seen[key] = seen.get(key, 1) + 1
            dup = f" ({seen[key]})"
        prefix = f"{part} – " if part else ""
        label = f"{kind} {num}"
        full_title = f"{short} – {prefix}{label}" + (f" {title}" if title else "") + dup
        part_tag = (safe(part)[:40] + " ") if part else ""
        fname = f"{safe(short)} {part_tag}{kind.replace('.', '')} {pad(num)}{dup}.md"
        meta = f"Quelle: {src_rel}{stand} · Norm: {label} {short}" + (f" · Gliederung: {struct}" if struct else "")
        meta += "\n>\n> Suchbegriffe: " + search_terms(short, kind, num, part, "\n".join(own))
        chunks = subsplit(own)
        for ci, chunk in enumerate(chunks, 1):
            if len(chunks) == 1:
                write(outdir / fname, full_title, meta, chunk)
            else:
                write(outdir / fname.replace(".md", f" Teil {ci:02d}.md"),
                      f"{full_title} (Teil {ci}/{len(chunks)})", meta, chunk)
            n += 1
    return n


# Seitenmarker aus der Konvertierung: "<!-- Seite N -->" (Docling-Seiten bzw. OCR), "<!-- Seiten: N -->" = Seitenzahl
PAGE_MARK = re.compile(r"^<!--\s*Seite\s+(\d+)\s*-->\s*$")
META_MARK = re.compile(r"^<!--\s*(?:Seiten:\s*\d+|OCR)\s*-->\s*$")


def strip_marks(lines):
    return [l for l in lines if not PAGE_MARK.match(l) and not META_MARK.match(l)]


def page_label(p1, p2):
    return f"PDF-S. {p1}" if p1 == p2 else f"PDF-S. {p1}–{p2}"


def split_parts(stem, src_rel, lines, outdir, limit=6000):
    """Books / slides / notes: chunks of ~limit characters at headings. If the raw text carries page
    markers, every chunk states its PDF page range; low-text-density documents (slides) are split
    only at page boundaries so a chunk maps to whole slides."""
    has_pages = any(PAGE_MARK.match(l) for l in lines)
    lines = [l for l in lines if not META_MARK.match(l)]
    slide_mode = False
    if has_pages:
        npages = max(int(PAGE_MARK.match(l).group(1)) for l in lines if PAGE_MARK.match(l))
        chars = sum(len(l) + 1 for l in lines if not PAGE_MARK.match(l) and l.strip() != "<!-- image -->")
        slide_mode = chars / max(npages, 1) < 1200
    groups = []  # (lines, first_page, last_page)
    cur, size, page, p1, p2 = [], 0, 0, 0, 0
    page_start = False

    def flush():
        nonlocal cur, size, p1, p2
        if "".join(cur).replace("<!-- image -->", "").strip():
            groups.append((cur, p1, p2))
        cur, size, p1, p2 = [], 0, 0, 0

    for l in lines:
        m = PAGE_MARK.match(l)
        if m:
            page = int(m.group(1))
            if slide_mode and size > 3500:
                flush()
            page_start = True
            continue
        if not cur and not l.strip():
            continue
        if cur:
            if not slide_mode and size > limit and HEADING.match(l):
                flush()
            elif not slide_mode and not has_pages and size > limit * 1.6 and not l.strip():
                flush()  # no headings, no pages: break at a blank line
                continue
            elif not slide_mode and has_pages and size > limit * 1.6 and page_start:
                flush()  # heading-less text: break at a page boundary
        if has_pages and page and (not cur or page_start) and l.strip():
            if not cur:
                p1 = page
            cur += [f"**[PDF-S. {page}]**", ""]
            page_start = False
        if has_pages and page and l.strip():
            p2 = page
        cur.append(l)
        size += len(l) + 1
    flush()
    for i, (g, a, b) in enumerate(groups, 1):
        first = next((HEADING.match(l).group(1).strip() for l in g if HEADING.match(l)), "")
        meta = f"Quelle: {src_rel} · Teil {i} von {len(groups)}" + (f" · {page_label(a, b)}" if a else "")
        rz = [int(x) for x in re.findall(r"\*\*\[Rz (\d+)\]\*\*", "\n".join(g))]
        if rz:
            meta += f" · Rz {rz[0]}" + (f"–{rz[-1]}" if rz[-1] != rz[0] else "")
        write(outdir / f"{safe(stem)} – Teil {i:02d}.md", f"{stem} – Teil {i:02d}: {first}", meta, g)
    return len(groups)


def split_wiki(max_bytes=12000):
    """Kuratierte Wiki-Seiten: <Kurs>/Wiki/**/*.md -> md/Wiki/... unverändert (1 Datei = 1 Dokument);
    nur > max_bytes wird an '## '-Überschriften geteilt."""
    wd = next((p for p in ROOT.iterdir() if p.is_dir() and p.name.lower() == "wiki"), None)
    if not wd:
        return 0
    n = 0
    for f in sorted(wd.rglob("*.md")):
        rel = f.relative_to(wd)
        if any(part.startswith(".") for part in rel.parts) or f.name.startswith("~$"):
            continue
        text = f.read_text(encoding="utf-8")
        dest = OUT / "Wiki" / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        if len(text.encode("utf-8")) <= max_bytes:
            _emit(dest, text)
            n += 1
            continue
        secs, cur, fence = [], [], False
        for l in text.splitlines(keepends=True):
            if l.lstrip().startswith("```"):
                fence = not fence
            if not fence and l.startswith("## ") and cur:
                secs.append("".join(cur))
                cur = []
            cur.append(l)
        secs.append("".join(cur))
        parts, buf = [], ""
        for sec in secs:
            if buf and len((buf + sec).encode("utf-8")) > max_bytes:
                parts.append(buf)
                buf = ""
            buf += sec
        if buf:
            parts.append(buf)
        h1 = next((l[2:].strip() for l in text.splitlines() if l.startswith("# ")), f.stem)
        for i, pt in enumerate(parts, 1):
            if i > 1:
                pt = f"# {h1} (Teil {i}/{len(parts)})\n\n> Quelle: Wiki/{rel.as_posix()} · Teil {i} von {len(parts)}\n\n{pt}"
            out = dest.with_name(f"{dest.stem} – Teil {i:02d}.md") if len(parts) > 1 else dest
            _emit(out, pt)
            n += 1
    return n


def main():
    if OUT.exists():
        # Remember existing documents; whatever this run does not produce again is removed at the end.
        _STALE.update((_key(p), p) for p in OUT.rglob("*.md"))
    total = 0
    for md in sorted(RAW.glob("*.md")):
        stem = md.stem
        src_rel = SOURCES.get(stem, stem)
        category = src_rel.split("/")[0] if "/" in src_rel else "Allgemein"
        outdir = OUT / category / safe(SHORT.get(stem, stem))
        lines = WATERMARK.sub("", md.read_text(encoding="utf-8")).splitlines()
        _, hits, _ = find_units(strip_marks(lines))
        legal = (category in LEGAL_DIRS and len(hits) >= 5) if LEGAL_DIRS else len(hits) >= 10
        if legal:
            n = split_legal(stem, src_rel, strip_marks(lines), outdir)
        else:
            n = split_parts(stem, src_rel, lines, outdir)
        print(f"{n:5d}  {src_rel}")
        total += n
    w = split_wiki()
    if w:
        print(f"{w:5d}  Wiki/ (kuratierte Seiten)")
        total += w
    for stale in _STALE.values():
        stale.unlink(missing_ok=True)
    if _STALE:
        print(f"{len(_STALE):5d}  veraltete Dateien entfernt")
    print(f"{total:5d}  Dateien gesamt -> {OUT}")


if __name__ == "__main__":
    main()
