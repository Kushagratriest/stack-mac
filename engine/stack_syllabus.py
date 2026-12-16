"""stack_syllabus: pull ONE subject's units and topics out of syllabus text.

Stdlib only.  Designed for noisy on-device OCR of whole-programme syllabi
(hundreds of pages, dozens of subjects).

Public API
----------
find_subjects(text)            -> [{"code", "title", "start", "end"}, ...]
match_subject(subjects, query) -> subject dict | None
extract_units(text, subject)   -> [{"title", "topics": [...]}, ...]
parse(text, query)             -> {"subject", "units", "candidates"}
resolve(sources, query)        -> parse() over several syllabi, best one wins (+ "source")
related_files(query, subject)  -> notes / past papers on this Mac for one subject (Spotlight)
file_kind(name)                -> "Syllabus" | "Past paper" | "Notes"

Design choices (documented because they are judgement calls)
------------------------------------------------------------
* Sub-headings inside a unit ("Counting:", "Methods of Proof:") are NOT split
  into separate units.  The sub-heading text becomes a topic of its own and the
  items after it follow as ordinary topics of the same unit.  The same holds
  for any "label: item, item" pattern ("Distributions: Binomial, Poisson").
* A unit title is recognised only when it looks like a title: a short line
  without commas/semicolons, or a short "Title:" prefix.  If the heading is
  followed directly by a topic list (common in TCS 101/201 style layouts) the
  title falls back to "Unit N" and everything becomes topics.
* " - " is split only when one side has 3+ words, so "Relations - properties"
  stays one topic while "Logical Equivalence - The Laws of Logic" splits.
* A unit whose heading was lost entirely by OCR (e.g. a bare "4" instead of
  "Unit 4:") cannot be recovered; its text is absorbed by the previous unit.
"""

import os
import re
import subprocess

__all__ = ["find_subjects", "match_subject", "extract_units", "parse", "resolve", "related_files", "file_kind"]

MAX_TOPICS = 20
MAX_TOPIC_LEN = 90
MAX_CANDIDATES = 5

STOPWORDS = frozenset(
    "a an and of the to in for with on at by from its is or as using"
    " lab laboratory".split()
)
# 'lab' is a stopword for token overlap only; see _title_tokens (kept for
# initials too, since "OOP lab" should not become "OOPL").

# ---------------------------------------------------------------- subjects

_SUBJ_RE = re.compile(r"^[ \t]*(?:\d+\s*[.)]\s*)?Subject\s*Code", re.I | re.M)
_CODE_RE = re.compile(r"\b([A-Za-z]{2,4})\s*[-_]?\s*(\d{3}[A-Za-z]?)\b")
_TITLE_RE = re.compile(r"Course\s*T\w*\s*[:.]?", re.I)
_TITLE_STOP_RE = re.compile(
    r"^(?:\d+\s*[.)]|\d+\b|contact|examination|l\s*:|t\s*:|p\s*:|theory|"
    r"practical|relative|credits|semester|category|pre-?\s*req|subject|"
    r"name of|course\s*t)",
    re.I,
)
_PAGE_RE = re.compile(r"^[ \t]*---\s*page\s*\d+", re.I | re.M)


def _norm_code(s):
    return re.sub(r"[\s\-_]+", "", s).upper()


def find_subjects(text):
    """Every subject section in the document (see module docstring)."""
    starts = [m.start() for m in _SUBJ_RE.finditer(text)]
    out = []
    for i, st in enumerate(starts):
        nxt = starts[i + 1] if i + 1 < len(starts) else len(text)
        end = nxt
        if i + 1 < len(starts):
            # pull the end back to the page marker that precedes the next
            # subject's header block, if it is close by
            pm = [m.start() for m in _PAGE_RE.finditer(text, st, nxt)]
            if pm and nxt - pm[-1] < 800:
                end = pm[-1]
        head = text[st:min(end, st + 600)]
        code = ""
        m = re.search(r"Subject\s*Code\s*[:.]?", head, re.I)
        after = head[m.end():] if m else head
        cm = _CODE_RE.search(after[:120])
        if cm:
            code = _norm_code(cm.group(1) + cm.group(2))
        title = ""
        tm = _TITLE_RE.search(head)
        if tm:
            lines = head[tm.end():].split("\n")
            parts = []
            for j, ln in enumerate(lines[:6]):
                ln = ln.strip()
                if not ln:
                    continue
                if j > 0 and _TITLE_STOP_RE.match(ln):
                    break
                if j == 0 and _TITLE_STOP_RE.match(ln):
                    break
                parts.append(ln)
                if len(parts) >= 3:
                    break
            title = re.sub(r"\s+", " ", " ".join(parts)).strip()
        if len(title) < 6:
            # OCR of two-column headers can put the start of the title ABOVE the
            # "Subject Code" line ("Data structures with" / Subject Code / TCS 302 /
            # Course Title / "C"): take up to two plain lines just before the header
            got = []
            for ln in reversed(text[max(0, st - 240):st].split("\n")):
                ln = ln.strip()
                if not ln:
                    continue
                if re.match(r"^\d+\s*[.)]?$", ln):
                    if got:
                        break
                    continue
                if len(ln) > 60 or re.search(r"department|semester|name of|programme|course|---|:", ln, re.I):
                    break
                got.insert(0, ln)
                if len(got) >= 2:
                    break
            if got:
                title = re.sub(r"\s+", " ", " ".join(got) + " " + title).strip()
        if len(title) < 2 and tm:
            # still nothing: the title got pushed below the header labels
            # ("Course Title:" / Contact Hours / L: / 3 / "Information Security and" / ...)
            got = []
            for ln in head[tm.end():].split("\n")[:16]:
                ln = ln.strip()
                junk = (not ln or _TITLE_STOP_RE.match(ln) or re.match(r"^[A-Za-z]{1,4}\s*:?$|^[\d.\s:]+$|^[IVX]+$", ln)
                        or re.search(r"hours|weight|duration|credits|category|requisite", ln, re.I))
                if junk:
                    if got:
                        break
                    continue
                got.append(ln)
                if len(got) >= 2:
                    break
            title = re.sub(r"\s+", " ", " ".join(got)).strip()
        if len(title) < 2:
            title = ""
        out.append({"code": code, "title": title, "start": st, "end": end})
    return out


# ---------------------------------------------------------------- matching

def _stem(w):
    if len(w) > 4 and w.endswith("ies"):
        return w[:-3] + "y"
    if len(w) > 3 and w.endswith("s") and not w.endswith("ss"):
        return w[:-1]
    return w


def _tokens(s):
    return [t for t in re.findall(r"[a-z0-9]+", s.lower())]


def _title_tokens(title):
    return [t for t in _tokens(title) if t not in STOPWORDS]


def _tok_match(q, t):
    if q == t:
        return True
    sq, st = _stem(q), _stem(t)
    if sq == st:
        return True
    return len(sq) >= 4 and st.startswith(sq)


def _score(subject, query):
    """Return a score in [0, 1000]; 0 means no reasonable match."""
    q = query.strip()
    if not q:
        return 0.0
    cm = _CODE_RE.search(q)
    if cm and subject.get("code"):
        if _norm_code(cm.group(1) + cm.group(2)) == subject["code"]:
            return 1000.0
    qt = [t for t in _tokens(q) if t not in STOPWORDS]
    tt = _title_tokens(subject.get("title", ""))
    tt = [t for t in tt if len(t) > 1] or tt     # "with C": a lone letter isn't a word to match
    if not qt or not tt:
        return 0.0
    # initials, e.g. "DSC" -> Discrete Structures and Combinatorics
    if len(qt) == 1 and 2 <= len(qt[0]) <= 8 and qt[0].isalpha():
        ini = "".join(t[0] for t in tt if len(t) > 1)
        if qt[0] == ini:
            return 90.0
        if len(qt[0]) >= 3 and ini.startswith(qt[0]):
            return 70.0
    matched = sum(1 for x in qt if any(_tok_match(x, t) for t in tt))
    need = 1.0 if len(qt) <= 2 else 0.5
    if matched == 0 or matched / len(qt) < need:
        return 0.0
    recall = matched / len(qt)
    covered = sum(1 for t in tt if any(_tok_match(x, t) for x in qt))
    precision = covered / len(tt)
    return round(10 + 40 * recall + 40 * precision, 3)


def _ranked(subjects, query):
    scored = []
    qlab = "lab" in _tokens(query)
    for i, s in enumerate(subjects):
        sc = _score(s, query)
        if 0 < sc < 1000 and "lab" in _tokens(s.get("title", "")):
            # prefer the theory paper unless the student said "lab"
            sc += 5 if qlab else -5
        if sc > 0:
            scored.append((sc, i, s))
    scored.sort(key=lambda x: (-x[0], x[1]))
    return scored


def match_subject(subjects, query):
    """Best subject for what the student typed, or None."""
    r = _ranked(subjects, query)
    return r[0][2] if r else None


# ---------------------------------------------------------------- units

_UNIT_RE = re.compile(
    r"^[ \t]*(?:\d{1,2}\s*[.)]?[ \t]+)?(?:unit|module)\s*[-–.]?\s*"
    r"(\d{1,2}|[IViVxXl|]{1,5})(?![A-Za-z0-9])[ \t]*[:.\-–]?[ \t]*(.*)$",
    re.I | re.M,
)
_SECTION_START_RE = re.compile(
    r"Details\s+of\s+the\s+Course|Detail(?:ed)?\s+Syllabus|Course\s+Contents?",
    re.I,
)
_STOP_RE = re.compile(
    r"^[ \t]*(?:\d+\s*[.)]?\s*)?(?:total\b|suggested\s+books|text\s*books?|"
    r"reference\s+books?|references?\b|mode\s+of\s+evaluation|"
    r"name\s+of\s+authors)",
    re.I | re.M,
)
_BOILER_RE = re.compile(
    r"^\s*(?:---\s*page|graphic\s+era|semester\b|name\s+of\s+department)", re.I
)
_JUNK_LINE_RE = re.compile(
    r"^[\W\d_]*$|^(?:contact\s*)?hours?$|^contact$|^hrs\.?$|^contents?$|"
    r"^s[li]\.?$|^no\.?$|^s\.?\s*no\.?$|^sl\.?\s*no\.?$|^unit$",
    re.I,
)
_JUNK_TOPIC = frozenset(
    ["contact hours", "contact", "hours", "contents", "content", "total",
     "sl", "no", "si", "sl no", "s no", "unit", "contact hrs"]
)

_ROMAN = {"I": 1, "V": 5, "X": 10}


def _unit_number(tok, fallback):
    if tok.isdigit():
        return int(tok)
    t = tok.upper().replace("L", "I").replace("|", "I")
    if not t or any(c not in _ROMAN for c in t):
        return fallback
    total = 0
    for i, c in enumerate(t):
        v = _ROMAN[c]
        if i + 1 < len(t) and _ROMAN[t[i + 1]] > v:
            total -= v
        else:
            total += v
    return total if 0 < total <= 20 else fallback


def _clean_line(ln):
    ln = ln.replace("•", " ").replace("·", " ").replace("●", " ")
    return re.sub(r"[ \t]+", " ", ln).strip()


def _is_junk_line(ln):
    return bool(_JUNK_LINE_RE.match(ln.strip()))


def _looks_like_title_line(ln):
    return (
        2 <= len(ln) <= 60
        and not re.search(r"[,;:]", ln)
        and len(ln.split()) <= 8
        and not ln.endswith("-")
    )


def _split_top(s, seps):
    """Split s on any char in seps, ignoring those inside parentheses."""
    out, buf, depth = [], [], 0
    for ch in s:
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth = max(0, depth - 1)
        if depth == 0 and ch in seps:
            out.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    out.append("".join(buf))
    return out


_DASH_RE = re.compile(r"\s[-–—]\s")
_SENT_RE = re.compile(r"(?<=[a-z0-9\)])\.\s+(?=[A-Z])")


def _split_dash(piece):
    parts = _DASH_RE.split(piece)
    if len(parts) < 2:
        return [piece]
    if max(len(p.split()) for p in parts) >= 3:
        return parts
    return [piece]


def _clean_topic(t):
    t = re.sub(r"\s+", " ", t).strip()
    t = re.sub(r"(?<![\w/])[1l]/O\b", "I/O", t)      # OCR reads I/O as 1/O
    t = t.strip(" \t-–—*•.,;:'\"")
    t = re.sub(r"^(?:and|&)\s+", "", t, flags=re.I)
    return t.strip(" .,;:-")


def _topics_from_text(body):
    # join lines; glue hyphenated line breaks ("decision-" + "based")
    lines = []
    for raw in body.split("\n"):
        ln = _clean_line(raw)
        if not ln or _BOILER_RE.match(ln) or _is_junk_line(ln):
            continue
        lines.append(ln)
    joined = ""
    for ln in lines:
        if (joined and ln.endswith(":") and len(ln.split()) <= 6
                and "," not in ln and not joined.endswith((",", ";", ":"))):
            joined += ","  # a stand-alone "Counting:" line starts a new group
        if joined.endswith("-") and joined[-2:-1].isalpha() and ln[:1].islower():
            joined += ln
        else:
            joined += (" " if joined else "") + ln
    topics, seen = [], set()
    for chunk in _split_top(joined, ",;:"):
        for sent in _SENT_RE.split(chunk):
            for piece in _split_dash(sent):
                t = _clean_topic(piece)
                if len(t) < 3 or re.fullmatch(r"[\W\d_]+", t):
                    continue
                if t.lower() in _JUNK_TOPIC:
                    continue
                if len(t) > MAX_TOPIC_LEN:
                    t = t[:MAX_TOPIC_LEN].rsplit(" ", 1)[0].rstrip(" ,;:-") \
                        if " " in t[:MAX_TOPIC_LEN] else t[:MAX_TOPIC_LEN]
                key = t.lower()
                if key in seen:
                    continue
                seen.add(key)
                topics.append(t)
                if len(topics) >= MAX_TOPICS:
                    return topics
    return topics


def _split_title(first_line, rest_lines):
    """Decide whether first_line is a unit title.

    Returns (title, leftover_text_of_first_line).
    """
    ln = first_line
    if ":" in ln:
        pre, post = ln.split(":", 1)
        pre = pre.strip()
        if pre and not re.search(r"[,;]", pre) and len(pre) <= 70 \
                and 1 <= len(pre.split()) <= 9 and not re.fullmatch(r"[\W\d_]+", pre):
            return pre, post
        return "", ln
    if _looks_like_title_line(ln):
        return ln, ""
    return "", ln


def extract_units(text, subject):
    """Units/topics for ONE subject (the dict from find_subjects)."""
    if not subject:
        return []
    sec = text[subject["start"]:subject["end"]]
    m = _SECTION_START_RE.search(sec)
    base = m.end() if m else 0
    heads = []
    for hm in _UNIT_RE.finditer(sec, base):
        heads.append(hm)
    if not heads:
        return []

    # first stop marker after the last heading ends the section's units
    stop_after = len(sec)
    last = heads[-1].end()
    sm = _STOP_RE.search(sec, last)
    if sm:
        stop_after = sm.start()

    units, seen_nums, prev = [], set(), 0
    for i, hm in enumerate(heads):
        n = _unit_number(hm.group(1), prev + 1)
        end = heads[i + 1].start() if i + 1 < len(heads) else stop_after
        # an intermediate stop marker also ends this unit
        sm2 = _STOP_RE.search(sec, hm.end(), end)
        if sm2:
            end = sm2.start()
        if n in seen_nums or n <= prev:
            continue
        seen_nums.add(n)
        prev = n
        rest = hm.group(2)
        body_after = sec[hm.end():end]
        # candidate lines for the title: heading remainder, else first real line
        lines = ([rest] if rest.strip() else []) + body_after.split("\n")
        idx, first = None, ""
        for j, raw in enumerate(lines):
            ln = _clean_line(raw)
            if not ln or _BOILER_RE.match(ln) or _is_junk_line(ln):
                continue
            idx, first = j, ln
            break
        title = ""
        remaining = lines
        if first:
            title, left = _split_title(first, lines[idx + 1:])
            remaining = [left] + lines[idx + 1:]
        if not title:
            title = "Unit %d" % n
        topics = _topics_from_text("\n".join(remaining))
        units.append({"title": _clean_topic(title) or "Unit %d" % n,
                      "topics": topics})
    return units


# ---------------------------------------------------------------- convenience

def parse(text, query):
    subjects = find_subjects(text)
    ranked = _ranked(subjects, query)
    subject = ranked[0][2] if ranked else None
    units = []
    if subject:
        units = extract_units(text, subject)
        if not units and subject.get("code"):
            # the same code can appear in more than one section (OCR/layout)
            for _, _, s in ranked:
                if s.get("code") == subject["code"] and s is not subject:
                    u = extract_units(text, s)
                    if u:
                        subject, units = s, u
                        break
    cands, seen = [], set()
    for sc, _, s in ranked:
        key = (s["code"], s["title"])
        if key in seen:
            continue
        seen.add(key)
        c = dict(s)
        c["score"] = sc
        cands.append(c)
        if len(cands) >= MAX_CANDIDATES:
            break
    return {"subject": subject, "units": units, "candidates": cands}


def resolve(sources, query):
    """parse() over several syllabus texts ([(name, text), ...]).

    The best-scoring subject wins (ties: the one with more units, then the
    earlier source).  Candidates from every source are merged for "did you
    mean", best first, without repeats.
    """
    best, cands, seen = None, [], set()
    for name, text in sources:
        r = parse(text or "", query)
        for c in r["candidates"]:
            cands.append({**c, "source": name})
        if r["subject"]:
            sc = max((c["score"] for c in r["candidates"]
                      if c["code"] == r["subject"].get("code")), default=0)
            key = (sc, len(r["units"]))
            if best is None or key > best[0]:
                best = (key, {"subject": r["subject"], "units": r["units"], "source": name})
    out = best[1] if best else {"subject": None, "units": [], "source": None}
    merged = []
    for c in sorted(cands, key=lambda c: -c["score"]):
        k = (c["code"], c["title"])
        if k not in seen:
            seen.add(k)
            merged.append(c)
    out["candidates"] = merged[:MAX_CANDIDATES]
    return out


# ---------------------------------------------------------------- files on this Mac
# Shared by the app's Add exam dialog and the Stack MCP server, so both find the
# same things.  Spotlight only (mdfind): no crawling, cheap on battery.

FILE_EXTS = {".pdf", ".doc", ".docx", ".ppt", ".pptx", ".key", ".pages", ".txt", ".md",
             ".jpg", ".jpeg", ".png", ".heic"}
_SKIP_PARTS = ("/Library/", "/.Trash/", "/node_modules/", ".app/", "/.git/")
_PAPER_RE = re.compile(r"pyq|paper|question|(?:mid|end)[\s_-]?(?:sem|term)|\bmst\b|\bete\b|sessional|\bexam|\b20[12]\d\b", re.I)
MAX_FILES = 30


def file_kind(name):
    if re.search(r"syllab", name, re.I):
        return "Syllabus"
    if _PAPER_RE.search(name):
        return "Past paper"
    return "Notes"


def _name_terms(query, subject):
    """(regex, spotlight glob) pairs a related file name should match: the
    course code, the subject's initials, or its first two title words.
    The glob is broad; the regex then keeps word-start matches only."""
    terms = []
    code = (subject or {}).get("code") or ""
    m = _CODE_RE.search(code) or _CODE_RE.search(query or "")
    if m:
        a, n = m.group(1).lower(), m.group(2).lower()
        terms.append((r"(?<![a-z])%s[\s_\-]?%s(?!\d)" % (a, n), "*%s*%s*" % (a, n)))
    words = _title_tokens((subject or {}).get("title") or "")
    if len(words) >= 2:
        ini = "".join(w[0] for w in words)[:3]
        if len(ini) == 3:
            terms.append((r"(?<![a-z])%ss?(?![a-z])" % ini, "*%s*" % ini))
        w1, w2 = words[0][:6], words[1][:6]
        terms.append((r"(?<![a-z])%s[\s_\-]*%s" % (w1, w2), "*%s*%s*" % (w1, w2)))
    q = (query or "").strip().lower()
    if q.isalpha() and 3 <= len(q) <= 6 and all(q != g.strip("*") for _, g in terms):
        terms.append((r"(?<![a-z])%s(?![a-z])" % q, "*%s*" % q))
    return terms


def _mdfind(raw_query, root):
    try:
        return subprocess.run(["mdfind", "-onlyin", root, raw_query],
                              capture_output=True, text=True, timeout=10).stdout.splitlines()
    except Exception:  # noqa: BLE001 — Spotlight off or slow: just find nothing
        return []


def related_files(query, subject, home=None, folder=None, mdfind=_mdfind):
    """Notes and past papers for one subject: Spotlight name matches under the
    home folder plus everything in the subject's own folder (e.g. ~/Clg/OOPS).
    Newest first, past papers before notes, at most MAX_FILES."""
    home = str(home or os.path.expanduser("~"))
    pairs = _name_terms(query, subject)
    terms = [re.compile(r, re.I) for r, _ in pairs]
    paths = []
    if pairs:
        q = " || ".join('kMDItemFSName == "%s"c' % g.replace('"', "") for _, g in pairs)
        paths += [x for x in mdfind(q, home) if any(t.search(os.path.basename(x)) for t in terms)]
    if folder and os.path.isdir(folder):
        for dirpath, dirs, files in os.walk(folder):
            dirs[:] = [d for d in dirs if not d.startswith(".")]
            if dirpath.count(os.sep) - folder.count(os.sep) > 2:
                dirs[:] = []
            paths += [os.path.join(dirpath, f) for f in files]
    out, seen = [], set()
    for x in paths:
        if x in seen or any(s in x for s in _SKIP_PARTS) or "/." in x.replace(home, "", 1):
            continue
        seen.add(x)
        if os.path.splitext(x)[1].lower() not in FILE_EXTS or not os.path.isfile(x):
            continue
        kind = file_kind(os.path.basename(x))
        if kind == "Syllabus":
            continue
        out.append({"path": x, "name": os.path.basename(x), "kind": kind, "mtime": os.path.getmtime(x)})
    out.sort(key=lambda f: (f["kind"] != "Past paper", -f["mtime"]))
    return out[:MAX_FILES]
