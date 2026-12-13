"""
stack_intel — learn from past exam papers.

Finds past papers for an exam's course on the Mac, reads them (embedded text or
on-device OCR via the `stack-text` helper), cuts out the course's section from
combined semester papers, splits it into sub-questions, maps each to a unit and
topic (keyword matching + the paper's CO tags), and spots questions that repeat
across years. Results are cached; nothing leaves the Mac.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import threading
import time
from pathlib import Path

# ---------------------------------------------------------------- knowledge
# Hand-made course maps live as JSON in ~/.config/downloads-sorter/courses/*.json:
#   {"code", "title", "match": {"codes", "subject_words", "subjects_without_code"},
#    "paper_patterns": [regex], "file_words": [word], "insight": "... {n_end} ...",
#    "seed": {"subject", "folder", "units": [{"title", "topics", "keywords"}]},
#    "knowledge": {unit: {"co": [...], "topics": {topic: [keyword]}}}}
# A course without a file gets a map built from its own syllabus units.
COURSES_DIR = Path.home() / ".config" / "downloads-sorter" / "courses"


def courses() -> list[dict]:
    out = []
    for f in sorted(COURSES_DIR.glob("*.json")) if COURSES_DIR.is_dir() else []:
        try:
            c = json.loads(f.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(c, dict):
            out.append(c)
    return out


def course_for(exam: dict) -> dict | None:
    """The course file that matches this exam by code or subject, if any."""
    code, subj = (exam.get("code") or "").upper().replace(" ", ""), (exam.get("subject") or "").lower()
    for c in courses():
        m = c.get("match") or {}
        if code and code in [x.upper() for x in m.get("codes", [c.get("code") or ""])]:
            return c
        if subj and any(w.lower() in subj for w in m.get("subject_words", [])):
            return c
        if not code and subj in [x.lower() for x in m.get("subjects_without_code", [])]:
            return c
    return None
CO_ALIASES = {"COI": "CO1", "COL": "CO1", "CO|": "CO1", "COZ": "CO2", "CO 1": "CO1", "CO 2": "CO2",
              "CO 3": "CO3", "CO 4": "CO4", "CO 5": "CO5", "CO 6": "CO6", "COS": "CO5", "CO8": "CO3"}

STOP = set("the a an of to in and or for is are be with that this from by as on at it its find show prove determine "
           "also given if then let which what where when any each all two one three marks question sub following "
           "using use write define explain".split())


def _norm(s: str) -> str:
    return re.sub(r"\s+", " ", s.lower()).strip()


def _tokens(s: str) -> set[str]:
    return {w for w in re.findall(r"[a-z0-9]{3,}", s.lower()) if w not in STOP}


# ---------------------------------------------------------------- reading

class Reader:
    def __init__(self, cache_dir: Path, helper: Path | None):
        self.cache_dir = cache_dir
        self.helper = helper

    def text(self, path: Path) -> str | None:
        """Full text with '--- page N' markers; cached by content hash. None = not read yet."""
        key = self._key(path)
        f = self.cache_dir / f"{key}.txt"
        if f.exists():
            return f.read_text(errors="ignore")
        return None

    def read(self, path: Path) -> str:
        cached = self.text(path)
        if cached is not None:
            return cached
        out = ""
        if self.helper and self.helper.exists():
            try:
                r = subprocess.run([str(self.helper), str(path), "60"], capture_output=True, text=True, timeout=600)
                out = r.stdout
            except Exception:
                out = ""
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        (self.cache_dir / f"{self._key(path)}.txt").write_text(out)
        return out

    @staticmethod
    def _key(path: Path) -> str:
        st = path.stat()
        # "v2": scans made before the sharper reader (2026-12-09) are read again once
        return hashlib.sha1(f"v2|{path.name}|{st.st_size}|{int(st.st_mtime)}".encode()).hexdigest()[:16]


# ---------------------------------------------------------------- parsing

def course_patterns(exam: dict) -> list[str]:
    """Regexes that identify this course in a paper."""
    pats = list((course_for(exam) or {}).get("paper_patterns", []))
    code = re.match(r"([A-Za-z]{2,4})(\d{3}[A-Za-z]?)$", exam.get("code") or "")
    if code:
        pats.append(re.escape(code.group(1)) + r"[\s\-]?" + re.escape(code.group(2)))
    subj = (exam.get("subject") or "").lower()
    if subj and subj not in ("maths", "math", "mathematics"):
        pats.append(re.escape(subj))
    return pats


def paper_meta(text: str) -> dict:
    t = _norm(text[:4000])
    kind = "End-sem" if re.search(r"end\s*sem|end\s*term", t) else "Mid-sem" if re.search(r"mid\s*sem|mid\s*term", t) else "Paper"
    year = None
    m = re.search(r"examination[^0-9]{0,40}(20\d\d)", t) or re.search(r"\b(20[12]\d)\b", t)
    if m:
        year = int(m.group(1))
    month = None
    mm = re.search(r"\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s*(20\d\d)", t)
    if mm:
        month = mm.group(1).title()
    return {"kind": kind, "year": year, "month": month}


PAPER_CODE = re.compile(r"\b([A-Z]{2,4})\s?-?\s?(\d{3}[A-Z]?)\b")


def course_section(text: str, pats: list[str]) -> str:
    """For a combined semester paper (every subject's paper in one PDF) keep only this course's pages.
    A paper's code sits at the top of its first page; the pages after it, until the next code, belong to
    the same paper (continuation pages rarely repeat the code)."""
    pages = [p for p in re.split(r"^--- page \d+\s*$", text, flags=re.M) if p.strip()]
    heads = [p[:600] for p in pages]
    codes = [{a + b for a, b in PAPER_CODE.findall(h)} for h in heads]
    bundle = len(set().union(*codes)) >= 2 if codes else False
    if not bundle:
        if len(pages) <= 4:
            return text if any(re.search(p, text, re.I) for p in pats) else ""
        return "\n".join(p for p in pages if any(re.search(pt, p[:600], re.I) for pt in pats)) or (
            text if any(re.search(p, text, re.I) for p in pats) else "")
    keep, mine = [], False
    for page, head, cs in zip(pages, heads, codes):
        ours = any(re.search(pt, head, re.I) for pt in pats)
        if cs or ours:                      # a paper starts here: is it this course?
            mine = ours
        if mine:
            keep.append(page)
    return "\n".join(keep)


ITEM_START = re.compile(r"^\s*(?:Q\.?\s*\d+\s*)?(?:\d+\.\s*)?\(?([a-c])\)\s*|^\s*OR\s*$", re.I | re.M)


def split_items(section: str) -> list[str]:
    """Sub-questions: split on (a)/(b)/(c) markers and 'OR' lines."""
    idx = [m.start() for m in ITEM_START.finditer(section)]
    if not idx:
        return []
    chunks = [section[a:b] for a, b in zip(idx, idx[1:] + [len(section)])]
    out = []
    for c in chunks:
        c = re.sub(r"^\s*OR\s*$", "", c, flags=re.M | re.I)
        c = re.sub(r"P\.\s*T\.\s*O\.?|Roll No\.?.*|--- page \d+|^\s*\(\d\)\s*$|^\s*(?-i:[A-Z]{2,4}-?\s?\d{3}[A-Z]?)\s*$", "", c, flags=re.M | re.I)
        c = re.sub(r"\n{2,}", "\n", c).strip()
        if len(_tokens(c)) >= 4:
            out.append(c)
    return out


STARTERS = re.compile(r"^(?:Let|Draw|Show|Find|Prove|If|Solve|Using|In how many|Determine|Define|Check|Explain|Consider|"
                      r"Suppose|What|How|Write|Construct|Obtain|Verify|Test|Assuming|A |An |The |Given|Use|Out of|"
                      r"From|Among|Two|Three|Five|Six|Seven|Ten|Calculate|Compute|Evaluate|Discuss|State|Is |Are |"
                      r"Create|Differentiate|Distinguish|Answer|Describe|Compare|Implement|Design|Develop|"
                      r"Illustrate|List|Give|There (?:are|is) )", re.M)


def split_by_starters(section: str) -> list[str]:
    """Fallback for table-layout papers, where OCR separates (a)/(b) labels from the text."""
    lines = [l for l in section.splitlines() if l.strip()]
    chunks, cur = [], []
    for i, l in enumerate(lines):
        prev = lines[i - 1].rstrip() if i else ""
        if STARTERS.match(l.strip()) and (not prev or prev[-1:] in ".?):" or len(prev) < 25) and cur:
            chunks.append("\n".join(cur)); cur = []
        cur.append(l)
    if cur:
        chunks.append("\n".join(cur))
    return [c for c in chunks if len(_tokens(c)) >= 5]


def knowledge(exam: dict) -> dict:
    """Unit -> topics -> keywords for classifying questions. A course with a file in
    COURSES_DIR uses its hand-made map; any other gets one built from its own units."""
    c = course_for(exam)
    if c and c.get("knowledge"):
        return c["knowledge"]
    kb = {}
    for i, u in enumerate(exam.get("units", []), 1):
        topics = {}
        for t in (u.get("topics") or [])[:20]:
            low = _norm(t)
            kws = [low] if 3 <= len(low) <= 40 else []
            kws += sorted(w for w in _tokens(t) if len(w) >= 5)
            if kws:
                topics[t] = kws
        if not topics:   # no topics: the unit title's words stand in
            topics[u["title"]] = sorted(w for w in _tokens(u["title"]) if len(w) >= 4) or [_norm(u["title"])]
        kb[u["title"]] = {"co": [f"CO{i}"], "topics": topics}
    return kb


MARKS_RE = re.compile(r"[\(\[]\s*(\d{1,2})\s*(?:marks?|m)?\s*[\)\]]\s*$|\b(\d{1,2})\s*marks?\b", re.I)


def marks_of(item: str) -> int | None:
    m = MARKS_RE.search(item.strip()[-60:])
    if not m:
        return None
    v = int(m.group(1) or m.group(2))
    return v if 1 <= v <= 30 else None


def classify(item: str, kb: dict | None = None) -> tuple[str | None, str | None, float]:
    """-> (unit key, topic, score) using keywords + CO tag."""
    low = _norm(item)
    cos = set()
    for m in re.finditer(r"\(?\b(CO\s?[0-9IZLS|])\)?", item):
        tag = m.group(1).replace(" ", "")
        cos.add(CO_ALIASES.get(tag.upper(), tag.upper()))
    best = (None, None, 0.0)
    for unit, info in (kb or {}).items():
        unit_score, best_topic, best_ts = 0.0, None, 0.0
        for topic, kws in info["topics"].items():
            ts = sum((1.5 if " " in k else 1.0) for k in kws if k in low)
            unit_score += ts
            if ts > best_ts:
                best_topic, best_ts = topic, ts
        if cos & set(info["co"]):
            unit_score += 3
        if unit_score > best[2]:
            best = (unit, best_topic, unit_score)
    if best[2] < 1.5:
        return None, None, 0.0
    return best


def snippet(item: str, n: int = 150) -> str:
    s = re.sub(r"\(?\bCO\s?[0-9IZLS|]\)?", "", item)
    s = re.sub(r"^\s*(?:Q\.?\s*\d+\s*)?(?:\d+\.\s*)?\(?[a-c]\)\s*", "", s)
    s = re.sub(r"\s+", " ", s).strip()
    return s[:n] + ("…" if len(s) > n else "")


def match_unit(unit_key: str, units: list[dict]) -> dict | None:
    kt = _tokens(unit_key)
    best, score = None, 0
    for u in units:
        sc = len(kt & _tokens(u.get("title", "")))
        if sc > score:
            best, score = u, sc
    return best


# ---------------------------------------------------------------- analysis

class Intel:
    def __init__(self, data_dir: Path, helper: Path | None, roots: list[Path], extra: list[Path] | None = None):
        self.data_dir = data_dir
        self.reader = Reader(data_dir / "text", helper)
        self.roots = roots
        self.extra = list(extra or [])     # files the Add exam scan found (past papers anywhere)
        self._lock = threading.Lock()
        self._thread: threading.Thread | None = None
        self.progress = {"done": 0, "total": 0}

    def candidates(self) -> list[Path]:
        seen, out = set(), []
        words = [w for c in courses() for w in c.get("file_words", []) if w]   # e.g. a course code in file names
        for root in self.roots:
            if not root.is_dir():
                continue
            for p in root.rglob("*.pdf"):
                if any(part.startswith(".") for part in p.parts) or "/Library/" in str(p):
                    continue
                name = p.name.lower()
                if not (re.search(r"end\s*term|mid\s*term|end\s*sem|mid\s*sem|exam|paper|assignment", name)
                        or any(w.lower() in name for w in words)):
                    continue
                try:
                    h = hashlib.sha1(p.read_bytes()).hexdigest()
                except OSError:
                    continue
                if h in seen:
                    continue
                seen.add(h)
                out.append(p)
        for p in self.extra:              # same bytes as a paper already found = the same paper
            if p.suffix.lower() != ".pdf" or not p.is_file() or p in out:
                continue
            if re.search(r"term[\s_-]*work|practical|\blab\b|_lab_|outputs?", p.name, re.I):
                continue                      # lab work, not a question paper
            try:
                h = hashlib.sha1(p.read_bytes()).hexdigest()
            except OSError:
                continue
            if h not in seen:
                seen.add(h)
                out.append(p)
        return sorted(out)

    def read_all(self, files: list[Path]) -> None:
        self.progress = {"done": 0, "total": len(files)}
        for f in files:
            try:
                self.reader.read(f)
            except Exception:
                pass
            self.progress["done"] += 1

    def ensure_reading(self) -> dict:
        files = self.candidates()
        todo = [f for f in files if self.reader.text(f) is None]
        with self._lock:
            if todo and not (self._thread and self._thread.is_alive()):
                self._thread = threading.Thread(target=self.read_all, args=(todo,), daemon=True)
                self._thread.start()
        return {"files": files, "pending": len(todo)}

    def analyze(self, exam: dict) -> dict:
        info = self.ensure_reading()
        pats = course_patterns(exam)
        kb = knowledge(exam)
        papers, items, unmatched = [], [], []
        # This course's part of each file. The same paper can come twice (its own PDF, and inside a semester
        # bundle): those are different files, but one paper, so it's counted once (the smaller file is kept).
        found = []
        for f in info["files"]:
            txt = self.reader.text(f)
            if not txt:
                continue
            sec = course_section(txt, pats)
            if sec.strip():
                found.append((len(txt), f, sec, set(_tokens(sec))))
        found.sort(key=lambda x: x[0])
        unique, seen = [], []
        for _, f, sec, toks in found:
            if any(len(toks & k) / max(1, len(toks | k)) >= 0.8 for k in seen):
                continue
            seen.append(toks)
            unique.append((f, sec))
        for f, sec in unique:
            is_assignment = "assignment" in f.name.lower()
            meta = paper_meta(sec)
            if is_assignment:
                meta["kind"] = "Assignment"
            its = split_items(sec)
            alt = split_by_starters(sec)
            if len(alt) > len(its) * 1.6:      # table layout: labels and text came apart
                its = alt
            label = f"{meta['kind']} {meta.get('month') + ' ' if meta.get('month') else ''}{meta['year'] or ''}".strip()
            pi = {"name": f.name, "path": str(f), "label": label, **meta, "questions": 0}
            for it in its:
                unit, topic, sc = classify(it, kb)
                if not unit:
                    if len(unmatched) < 80 and len(it.split()) >= 4:
                        unmatched.append({"paper": label, "text": " ".join(it.split())[:400], "marks": marks_of(it)})
                    continue
                items.append({"paper": label, "kind": meta["kind"], "unit": unit, "topic": topic,
                              "text": snippet(it), "full": " ".join(it.split())[:900], "tokens": _tokens(it),
                              "marks": marks_of(it)})
                pi["questions"] += 1
            if pi["questions"]:
                papers.append(pi)
        exams_only = [i for i in items if i["kind"] != "Assignment"]
        units_out = []
        user_units = exam.get("units", [])
        for unit, kb_u in kb.items():
            ui = [i for i in exams_only if i["unit"] == unit]
            topics = {}
            for i in ui:
                if i["topic"]:
                    t = topics.setdefault(i["topic"], {"name": i["topic"], "count": 0, "papers": set(), "examples": []})
                    t["count"] += 1
                    t["papers"].add(i["paper"])
                    if len(t["examples"]) < 4:
                        t["examples"].append({"text": i["text"], "full": i.get("full", i["text"]), "paper": i["paper"]})
            tl = sorted(topics.values(), key=lambda t: (-len(t["papers"]), -t["count"]))
            never = [t for t in kb_u["topics"] if t not in topics]
            um = match_unit(unit, user_units)
            units_out.append({
                "key": unit, "unit_id": um["id"] if um else None, "title": um["title"] if um else unit,
                "questions": len(ui), "papers": len({i["paper"] for i in ui}),
                "marks": sum(i["marks"] or 0 for i in ui),
                "endsem_questions": sum(1 for i in ui if i["kind"] == "End-sem"),
                "topics": [{**t, "papers": sorted(t["papers"])} for t in tl], "never_asked": never,
            })
        repeats = self._repeats(exams_only)
        n_end = sum(1 for p in papers if p["kind"] == "End-sem")
        return {"papers": papers, "units": units_out, "repeats": repeats,
                "total_questions": len(exams_only), "endsem_papers": n_end,
                "pending": info["pending"], "progress": self.progress, "unmatched": unmatched,
                "insight": self._insight(course_for(exam), n_end)}

    @staticmethod
    def _repeats(items: list[dict]) -> list[dict]:
        groups: list[dict] = []
        for it in items:
            for g in groups:
                if g["unit"] != it["unit"] or it["paper"] in g["papers"]:
                    continue
                a, b = g["tokens"], it["tokens"]
                if a and b and len(a & b) / len(a | b) >= 0.42:
                    g["papers"].append(it["paper"])
                    break
            else:
                groups.append({"unit": it["unit"], "topic": it["topic"], "text": it["text"],
                               "tokens": it["tokens"], "papers": [it["paper"]]})
        rep = [g for g in groups if len(g["papers"]) >= 2]
        rep.sort(key=lambda g: -len(g["papers"]))
        return [{k: v for k, v in g.items() if k != "tokens"} for g in rep[:12]]

    @staticmethod
    def _insight(course, n_end) -> str:
        """A course file's note about its paper pattern ("{n_end}" = end-sem papers seen)."""
        if not n_end or not course or not course.get("insight"):
            return ""
        return course["insight"].replace("{n_end}", str(n_end))


def json_safe(obj):
    return json.loads(json.dumps(obj, default=list))


def priorities(result: dict) -> dict:
    """The no-AI heuristic: how much each unit is worth, from past papers.
    -> {unit_id: {"priority": 0..1, "queue": [topics, most-asked first]}}.
    Score = papers it appears in (repeats count most), plus marks when printed."""
    units = [u for u in result.get("units", []) if u.get("unit_id")]
    if not units or not any(u["questions"] for u in units):
        return {}
    score = {u["unit_id"]: 2 * u["papers"] + u["questions"] + u.get("marks", 0) / 10 for u in units}
    top = max(score.values()) or 1
    rep_by_unit = {}
    for g in result.get("repeats", []):
        rep_by_unit.setdefault(g["unit"], []).append(f"Repeated {len(g['papers'])}x: {g['text'][:80]}")
    out = {}
    for u in units:
        q = rep_by_unit.get(u["key"], [])[:3] + [t["name"] for t in u["topics"]][:6]
        out[u["unit_id"]] = {"priority": round(score[u["unit_id"]] / top, 2), "queue": q[:8]}
    return out


# ---------------------------------------------------------------- one paper, readable

_LABEL_ONLY = re.compile(r"^\s*[-–•.]?\s*(?:Q\.?\s*\d+|\(?[a-z1lG]\)|\([ivxl1]+\)\.?|CO\s?\d+|\d+\.?|[ivx]+\.?)\s*$", re.I)
_MARKS = re.compile(r"\(\s*(\d{1,2})\s*marks?\s*\)", re.I)
_ASK = re.compile(r"^(?:Discuss|Define|Explain|Write|Create|Differentiate|Distinguish|Answer|Describe|Compare|Implement|"
                  r"Design|Develop|Illustrate|Consider|What is|What are|How|Why|State|Prove|Find|Solve|Draw|List|Give|Construct)\b")


def _paper_parts(text: str, three: bool) -> list[str]:
    """A question's parts: a new part starts at an asking verb after a finished sentence.
    When the paper says each question has a, b & c, extra pieces are merged back (shortest pair first)."""
    lines = [l for l in text.split("\n") if l.strip()]
    widths = sorted(len(l) for l in lines)
    full = widths[len(widths) * 3 // 4] if widths else 80          # a full-width line of this paper
    parts, cur = [], []
    for l in lines:
        done = " ".join(cur).rstrip()
        ended = done[-1:] in ".?:)" or (cur and len(cur[-1].rstrip()) < full * 0.8)   # full stop, or a short last line
        if cur and _ASK.match(l) and ended and len(done) >= 50:
            parts.append(" ".join(cur)); cur = []
        cur.append(l)
    if cur:
        parts.append(" ".join(cur))
    parts = [re.sub(r"\s+", " ", x).strip() for x in parts if len(_tokens(x)) >= 4]
    while three and len(parts) > 3:
        i = min(range(1, len(parts)), key=lambda k: len(parts[k - 1]) + len(parts[k]))
        parts[i - 1:i + 1] = [parts[i - 1] + " " + parts[i]]
    return parts


def paper_view(text: str, kb: dict | None = None) -> dict:
    """A scanned paper as data Stack can show in its own type: title, code, time, marks, notes,
    and the questions with their parts (each tagged with the unit it belongs to).
    OCR of table layouts separates the (a)/(b)/(c) labels from the text, so parts are split
    where a question starts ("Discuss…", "Write a program…"); letters are only given when a
    question has exactly three parts."""
    t = re.sub(r"^--- page \d+\s*$", "", text or "", flags=re.M)
    lines = [l.strip() for l in t.split("\n")]
    head = "\n".join(lines[:45])
    pick = lambda rx: (lambda m: re.sub(r"\s+", " ", m.group(1)).strip() if m else None)(re.search(rx, head, re.I))
    meta = {"title": pick(r"((?:odd|even)?\s*(?:end|mid)[\s-]*(?:semester|sem|term)[^\n]*examination[^\n]*|[^\n]*examination[^\n]*20\d\d)"),
            "code": pick(r"paper\s*code[:\s]*([A-Z]{2,4}\s?-?\s?\d{3}[A-Z]?)") or pick(r"(?m)^\s*([A-Z]{3}\s?-\s?\d{3})\s*$"),
            "time": (lambda t: re.sub(r"\s*maximum.*$", "", t, flags=re.I) if t else t)(pick(r"time[:\s]*([0-9][^\n]{0,20})")),
            "max_marks": pick(r"maximum\s*marks[:\s]*(\d{2,3})")}
    notes, body, in_notes = [], [], False
    for i, l in enumerate(lines):
        nm = re.match(r"^note\s*:?-?\s*(.*)$", l, re.I)
        if nm:
            in_notes = True
            first = re.match(r"^(?:\([ivxl1]+\)|[ivx]+[.)])\.?\s+(.{6,})$", nm.group(1).strip(), re.I)
            if first:
                notes.append(first.group(1).strip())
            continue
        if in_notes:
            m = re.match(r"^(?:\([ivxl1]+\)|[ivx]+[.)])\.?\s+(.{6,})$", l, re.I)
            if m:
                notes.append(m.group(1).strip())
                continue
            if l:
                in_notes = False
        if not in_notes and i > 3:
            body.append(l)
    if not notes:
        body = [l for l in lines if l]
    raw_body = "\n".join(l for l in body if l)          # before label-only lines go ("Q1" matters below)
    if len(re.findall(r"^\([a-e]\)\s", raw_body, re.M)) >= 3 and len(re.findall(r"^Q\d{1,2}$", raw_body, re.M)) >= 2:
        qs = _lined_questions(raw_body, kb)           # the page reader put "Q1" / "(a) …" back together
        ns = [q["n"] for q in qs]
        if len(qs) >= 3 and ns == sorted(set(ns)) and all(len(q["parts"]) >= 2 for q in qs):   # only if it's clearly right
            return {**meta, "notes": notes, "questions": qs}
    body = [l for l in body if l and not _LABEL_ONLY.match(l)]
    # drop the header lines (they're in meta) from the body
    body = [l for l in body if not re.match(r"^(roll\s*no|name of the|semester|paper code|time\s*:|maximum marks|b\.?\s*tech|odd|even)", l, re.I)]
    chunks = _MARKS.split("\n".join(re.sub(r"^\([a-e]\)\s+", "", l) for l in body))   # stray labels the reader attached
    questions = []
    if len(chunks) >= 3:                       # [before, marks, text, marks, text, ...]
        for k in range(1, len(chunks) - 1, 2):
            questions.append({"marks": int(chunks[k]), "text": chunks[k + 1]})
    else:
        questions.append({"marks": None, "text": "\n".join(body)})
    joined = "\n".join(body)
    if re.search(r"^\s*1\s*\.\s*\(a\)", joined, re.M):
        return {**meta, "notes": notes, "questions": _labelled_questions(joined, kb)}

    three = any(re.search(r"\ba\s*,\s*b\s*(?:&|and)\s*c\b", n_, re.I) for n_ in notes)
    out = []
    for n, q in enumerate(questions, 1):
        parts = []
        for txt in _paper_parts(q["text"], three):
            unit, _, score = classify(txt, kb) if kb else (None, None, 0)
            parts.append({"text": txt, "unit": unit if score >= 3 else None})   # a wrong tag is worse than none
        if parts:
            if len(parts) == 3:
                for p_, letter in zip(parts, "abc"):
                    p_["label"] = letter
            out.append({"n": n, "marks": q["marks"], "parts": parts})
    return {**meta, "notes": notes, "questions": out}


def _flow(txt: str) -> str:
    """Join the scan's wrapped lines into sentences; keep line breaks in program listings."""
    lines = [re.sub(r"[ \t]+", " ", l).strip() for l in txt.strip().split("\n")]
    code = sum(l.count(";") + l.count("{") + l.count("}") + ("#include" in l) + ("cout" in l) for l in lines)
    if code >= 4:
        return "\n".join(l for l in lines if l)
    return re.sub(r"\s+", " ", " ".join(lines)).strip()


def _labelled_questions(body: str, kb: dict | None) -> list[dict]:
    """Papers whose text keeps its numbering: 1. (a) … (b) … (c) … 2. (a) …"""
    t = re.sub(r"^\s*P\.\s*T\.\s*O\.?\s*$|^\s*\(\d+\)\s+[A-Z]{3}\s?-\s?\d{3}\s*$", "", body, flags=re.M)
    qs = re.split(r"^\s*(\d{1,2})\s*\.\s*(?=\(a\))", t, flags=re.M)
    out = []
    for k in range(1, len(qs) - 1, 2):
        parts = []
        for m in re.finditer(r"\(([a-e])\)\s*(.*?)(?=^\s*\([a-e]\)\s|\Z)", qs[k + 1], re.S | re.M):
            txt = re.sub(r"\(\s*CO\s?\d+(?:\s*,\s*CO\s?\d+)*\s*\)", "", m.group(2))     # course-outcome tags
            txt = re.sub(r"[\s'’,•*]*\b[A-Z]{3}\s?-\s?\d{3}\s*$", "", txt.strip())          # page footer (TCS-307)
            txt = re.sub(r"[\s'’,•*]+$", "", _flow(txt))
            if len(_tokens(txt)) < 3:
                continue
            unit, _, score = classify(txt, kb) if kb else (None, None, 0)
            if parts and m.group(1) == "a":          # (a) again: the next question lost its number in the scan
                out.append({"n": (out[-1]["n"] + 1) if out else int(qs[k]), "marks": None, "parts": parts})
                parts = []
            parts.append({"label": m.group(1), "text": txt, "unit": unit if score >= 3 else None})
        if parts:
            out.append({"n": (out[-1]["n"] + 1) if out and out[-1]["n"] >= int(qs[k]) else int(qs[k]), "marks": None, "parts": parts})
    return out


def _lined_questions(body: str, kb: dict | None) -> list[dict]:
    """The page reader's output for table papers: a "Q1" line, then "(a) …", "(b) …" lines."""
    out, cur, part = [], None, None
    for raw in body.split("\n"):
        l = raw.strip()
        if not l or re.match(r"^page \d+ of \d+$", l, re.I):
            continue
        mq = re.match(r"^Q(\d{1,2})$", l)
        mp = re.match(r"^\(([a-e])\)\s+(.*)$", l)
        mm = _MARKS.search(l)
        if mq:
            cur = {"n": int(mq.group(1)), "marks": None, "parts": []}
            out.append(cur); part = None
            continue
        if mm and cur is not None and cur["marks"] is None:
            cur["marks"] = int(mm.group(1))
            l = _MARKS.sub("", l).strip()
            if not l:
                continue
        if mp and cur is not None:
            part = {"label": mp.group(1), "lines": [mp.group(2)]}
            cur["parts"].append(part)
        elif part is not None:
            part["lines"].append(l)
    res = []
    for q in out:
        parts = []
        for p_ in q["parts"]:
            txt = re.sub(r"\(?\s*\bC[O0О]\s?[0-9IlSЗ]{1,2}\b\s*\)?", "", "\n".join(p_["lines"]))
            txt = _flow_keep_points(txt)
            if len(_tokens(txt)) >= 3:
                unit, _, score = classify(txt, kb) if kb else (None, None, 0)
                parts.append({"label": p_["label"], "text": txt, "unit": unit if score >= 3 else None})
        if parts:
            res.append({"n": q["n"], "marks": q["marks"], "parts": parts})
    return res


def _flow_keep_points(txt: str) -> str:
    """Like _flow, but numbered sub-points (1., 2.) and "Sample Input/Output" start their own lines."""
    t = _flow(txt)
    if "\n" in t:                      # code: keep as is
        return t
    return re.sub(r"\s+(?=(?:\d\.\s+[A-Z])|(?:Sample (?:Input|Output)))", "\n", t).strip()
