"""stack_groups -- content-based grouping engine for Stack's "Organizer 2".

Instead of guessing a folder per file from its name, files are clustered by
what they contain (TF-IDF + average-linkage agglomerative clustering) and ONE
destination is proposed per cluster, only when the evidence is clear.

Stdlib only, deterministic (input order does not matter), no I/O.

Public API: build_groups(files, destinations, now=None) -> dict
"""

import hashlib
import math
import os
import re
import time
from collections import Counter

# --------------------------------------------------------------------------
# Tunables
# --------------------------------------------------------------------------
MERGE_THRESHOLD = 0.18      # min avg-linkage cosine to merge two clusters
MAX_GROUP_SIZE = 40
MIN_DEST_SCORE = 0.12       # min cosine(centroid, destination profile)
DEST_RATIO = 1.4            # best must beat runner-up by this factor
HIGH_SCORE = 0.22           # >= -> "high", else "medium"
MIN_ALT_SCORE = 0.02        # alternatives below this are not worth showing
TEXT_TOKEN_CAP = 3000
NAME_WEIGHT = 2.0
CODE_WEIGHT = 3.0
CLEANUP_DAYS = 120
LABEL_MAX = 40

# --------------------------------------------------------------------------
# Tokenizer
# --------------------------------------------------------------------------
_STOP_COMMON = """
the and for are but not you all any can had her was one our out has have him his
how its may new now old see two way who boy did get let put say she too use
this that with from they will would there their what when which about into than
them these those then some such only over also been being were your more most
other very just like make made many much each both does done doing here where
while after before again because between during through under until upon within
without could should shall might must said says same still own off per via etc
yes against among another around down even every few first however last least
less long next once rather since though too up us we he it is in on at to of or
as by an be if so no do my me am
"""
_STOP_DOMAIN = """
roll marks mark question questions answer answers page pages semester sem
examination exam time hours hour note notes attempt following btech tech cse
pdf docx doc pptx xlsx txt csv jpg jpeg png final copy section total max
maximum min minutes instructions instruction all candidates candidate name
enrollment enrolment code paper
lorem ipsum dolor sit amet consectetur adipiscing elit sed eiusmod tempor incididunt labore dolore magna aliqua
enim minim veniam quis nostrud exercitation ullamco laboris nisi aliquip commodo consequat
compressed merged ilovepdf scan scanned untitled
"""
STOPWORDS = frozenset(_STOP_COMMON.split()) | frozenset(_STOP_DOMAIN.split())
# "paper" / "copy" are tokens the user's folders may legitimately hinge on, but
# they are boilerplate for exam sheets and file copies, so they are dropped.

_CODE_RE = re.compile(r"\b([a-z]{2,4})[\s\-]?(\d{3})(?!\d)")
_CODE_TOKEN_RE = re.compile(r"^[a-z]{2,4}\d{3}$")
_WORD_RE = re.compile(r"[a-z0-9]+")


def _stem(w):
    if len(w) > 4 and w.endswith("s") and not w.endswith("ss"):
        w = w[:-1]
    if len(w) > 6 and w.endswith("ing"):
        w = w[:-3]
    return w


def _normalise_codes(s):
    def repl(m):
        if m.group(1) in STOPWORDS:
            return m.group(0)
        return " " + m.group(1) + m.group(2) + " "
    return _CODE_RE.sub(repl, s)


def tokenize(s, surface=None):
    """Lowercase, normalise course codes, drop stopwords/digits, light stem."""
    if not s:
        return []
    s = s.lower().replace("_", " ")
    s = _normalise_codes(s)
    out = []
    for w in _WORD_RE.findall(s):
        if len(w) < 3 or w.isdigit() or w in STOPWORDS:
            continue
        st = w if _CODE_TOKEN_RE.match(w) else _stem(w)
        if st in STOPWORDS or len(st) < 3:
            continue
        if surface is not None:
            surface.setdefault(st, Counter())[w] += 1
        out.append(st)
    return out


def _stem_of_name(name):
    base = os.path.splitext(name or "")[0]
    return base


# --------------------------------------------------------------------------
# Sparse vector helpers
# --------------------------------------------------------------------------
def _norm(v):
    n = math.sqrt(sum(x * x for x in v.values()))
    if n == 0:
        return {}
    return {k: x / n for k, x in v.items()}


def _cos(a, b):
    if len(a) > len(b):
        a, b = b, a
    return sum(x * b.get(k, 0.0) for k, x in a.items())


def _weigh(counts, idf):
    v = {}
    for t, c in counts.items():
        if c <= 0:
            continue
        w = (1.0 + math.log(c)) * idf.get(t, 1.0)
        if w <= 0:
            continue
        if _CODE_TOKEN_RE.match(t):
            w *= CODE_WEIGHT
        v[t] = w
    return _norm(v)


def _file_counts(f, surface):
    c = Counter()
    for t in tokenize(_stem_of_name(f.get("name") or os.path.basename(f.get("path", ""))), surface):
        c[t] += NAME_WEIGHT
    for t in tokenize(f.get("text") or "", surface)[:TEXT_TOKEN_CAP]:
        c[t] += 1.0
    return c


def _dest_counts(d, surface):
    c = Counter()
    for t in tokenize(d.get("title") or "", surface):
        c[t] += 3.0
    for kw in d.get("keywords") or []:
        for t in tokenize(kw, surface):
            c[t] += 3.0
    for s in d.get("samples") or []:
        for t in tokenize(_stem_of_name(s.get("name") or ""), surface):
            c[t] += 1.0
        for t in tokenize(s.get("text") or "", surface)[:TEXT_TOKEN_CAP]:
            c[t] += 0.5
    return c


# --------------------------------------------------------------------------
# Cleanup detection
# --------------------------------------------------------------------------
_GENERIC = {"export", "download", "untitled", "copy", "document", "scan", "img"}
_IGNORABLE = _GENERIC | {"canva", "final", "new", "file", "the", "and", "from",
                         "image", "photo", "pic", "doc", "docx", "pdf", "txt"}


def _generic_name(name):
    base = os.path.splitext(name or "")[0].lower()
    toks = [t for t in re.split(r"[^a-z]+", base) if len(t) >= 2]
    norm = []
    for t in toks:
        if t.endswith("s") and t[:-1] in _GENERIC:
            t = t[:-1]
        norm.append(t)
    if not any(t in _GENERIC for t in norm):
        return False
    return all(t in _IGNORABLE for t in norm)


def _is_cleanup(f, now):
    if (f.get("text") or "").strip():
        return False
    if now - float(f.get("mtime") or 0) <= CLEANUP_DAYS * 86400:
        return False
    return _generic_name(f.get("name") or "")


# --------------------------------------------------------------------------
# Clustering (average linkage on cosine similarity)
# --------------------------------------------------------------------------
def _cluster(ids, vecs):
    """ids sorted; returns list of lists of ids."""
    members = {i: [i] for i in ids}           # key = min member id
    # sums[a][b] = sum of pairwise similarities between clusters a and b
    sums = {i: {} for i in ids}
    n = len(ids)
    for x in range(n):
        for y in range(x + 1, n):
            s = _cos(vecs[ids[x]], vecs[ids[y]])
            if s > 0:
                sums[ids[x]][ids[y]] = s
                sums[ids[y]][ids[x]] = s
    while True:
        best = None
        for a, row in sums.items():
            la = len(members[a])
            for b, tot in row.items():
                if a >= b:
                    continue
                lb = len(members[b])
                if la + lb > MAX_GROUP_SIZE:
                    continue
                avg = tot / (la * lb)
                if avg < MERGE_THRESHOLD:
                    continue
                key = (-avg, a, b)
                if best is None or key < best[0]:
                    best = (key, a, b)
        if best is None:
            break
        _, a, b = best
        keep, drop = (a, b) if a < b else (b, a)
        members[keep] = members[a] + members[b]
        del members[drop]
        row_k, row_d = sums.pop(keep), sums.pop(drop)
        merged = {}
        for src in (row_k, row_d):
            for c, t in src.items():
                if c in (keep, drop):
                    continue
                merged[c] = merged.get(c, 0.0) + t
        sums[keep] = merged
        for c in list(sums):
            if c == keep:
                continue
            r = sums[c]
            r.pop(drop, None)
            r.pop(keep, None)
            if c in merged:
                r[keep] = merged[c]
    return [sorted(m) for m in members.values()]


def _centroid(vs):
    c = {}
    for v in vs:
        for k, x in v.items():
            c[k] = c.get(k, 0.0) + x
    return _norm(c)


# --------------------------------------------------------------------------
# Labels / reasons
# --------------------------------------------------------------------------
_NOUN_STEMS = {"worksheet", "exercise", "paper", "note", "document", "practice",
               "assignment"}
_EXAM_RE = re.compile(r"\b(examination|exam|semester|sem|marks|end ?term|mid ?term|question paper|papers?)\b")
_WORKSHEET_RE = re.compile(r"\b(worksheets?|exercises?|practice|assignments?)\b")
_NOTES_RE = re.compile(r"\b(notes?|chapters?|chapterwise|lectures?|units?|syllabus|modules?)\b")
_PHOTO_RE = re.compile(r"^(whatsapp image|img[-_ ]\d|img[-_]|photo[-_ ])")


def group_id(ids):
    return hashlib.sha1("\n".join(sorted(ids)).encode("utf-8")).hexdigest()[:16]


def _display(tok, surface):
    if _CODE_TOKEN_RE.match(tok):
        return tok.upper()
    c = surface.get(tok)
    if not c:
        return tok
    # most common surface form; ties -> shortest then alphabetical
    return sorted(c.items(), key=lambda kv: (-kv[1], len(kv[0]), kv[0]))[0][0]


def _clean_name(name):
    base = os.path.splitext(name or "")[0]
    base = re.sub(r"[_\-]+", " ", base)
    base = re.sub(r"\s+", " ", base).strip() or (name or "File")
    if len(base) > LABEL_MAX:
        base = base[:LABEL_MAX - 1].rstrip() + "…"
    return base


def _noun(fs):
    n = len(fs)
    blobs = [((f.get("name") or "") + " " + (f.get("text") or "")[:4000]).lower().replace("_", " ")
             for f in fs]
    frac = {
        "papers": sum(1 for b in blobs if _EXAM_RE.search(b)) / n,
        "worksheets": sum(1 for b in blobs if _WORKSHEET_RE.search(b)) / n,
        "notes": sum(1 for b in blobs if _NOTES_RE.search(b)) / n,
    }
    need = {"papers": 0.5, "worksheets": 0.3, "notes": 0.3}
    ok = [(frac[k], k) for k in frac if frac[k] >= need[k]]
    if not ok:
        return "documents"
    # highest fraction wins; ties by priority papers > worksheets > notes
    prio = {"papers": 0, "worksheets": 1, "notes": 2}
    ok.sort(key=lambda t: (-t[0], prio[t[1]]))
    return ok[0][1]


_NAME_NOISE = re.compile(r"^(?:\d+|v\d+|copy|final|new|compressed|merged|ilovepdf|scan(?:ned)?|untitled|download|document|file|img|"
                         r"[0-9a-f]{6,}|[a-z]{1,2})$", re.I)


def _shared_name_words(fs):
    """'Black and White Modern Pitch Deck Presentation (1).pdf' x3 -> 'Pitch deck presentation';
    invoices -> 'Invoices'. Words must appear in most file names, in their order of first use."""
    if len(fs) < 2:
        return ""
    seqs = []
    for f in fs:
        base = os.path.splitext(f.get("name") or "")[0]
        words = [w for w in re.split(r"[^A-Za-z0-9]+", base) if w and not _NAME_NOISE.match(w)]
        seqs.append([w.lower() for w in words])
    need = max(2, (len(fs) + 1) // 2)
    counts = {}
    for seq in seqs:
        for w in set(seq):
            counts[w] = counts.get(w, 0) + 1
    common = [w for w in dict.fromkeys(w for seq in seqs for w in seq) if counts[w] >= need
              and not re.search(r"(.)\1\1", w)
              and w not in STOPWORDS and w not in {"black", "white", "modern", "and", "the"}]
    if not common:
        # singular/plural family, e.g. invoice-123.pdf + invoices.pdf
        stems = {}
        for seq in seqs:
            for w in set(_stem(x) for x in seq):
                stems[w] = stems.get(w, 0) + 1
        common = [w for w, c in stems.items() if c >= need and len(w) > 3 and w not in STOPWORDS]
        if common:
            w = common[0]
            return (w if w.endswith("s") else w + "s").capitalize()
        return ""
    words = common[:4]
    lab = " ".join(words)
    lab = lab[0].upper() + lab[1:]
    if len(lab) > LABEL_MAX:
        lab = " ".join(words[:2]).capitalize()
    acronyms = {"upi", "rbi", "kyc", "tbi", "cbt", "pdf", "ai", "ui", "ux", "otp", "dsa", "cv"}
    return " ".join(w.upper() if w.lower() in acronyms else w for w in lab.split(" "))


def _label(fs, keywords_stems, surface):
    names = [(f.get("name") or "").lower() for f in fs]
    n = len(fs)
    if sum(1 for x in names if x.startswith("whatsapp image")
           or re.match(r"^img[-_]", x)) * 2 > n:
        return "WhatsApp photos"
    if sum(1 for x in names if x.startswith("screenshot")
           or x.startswith("screen shot")) * 2 > n:
        return "Screenshots"
    if n == 1:
        return _clean_name(fs[0].get("name") or "")
    shared = _shared_name_words(fs)
    noun = _noun(fs)
    if shared:
        # a name that already says what the files are wins as-is ("Pitch deck presentation", "Invoices")
        if re.search(r"\b(deck|presentation|slides|survey|invoices?|certs?|certificates?|reports?|resumes?|cv|letters?|"
                     r"statements?|receipts?|forms?|handouts?|proposals?)\b", shared, re.I):
            return shared
        words = [w for w in shared.split(" ") if not re.match(r"^(3rd|\d+(st|nd|rd|th)?|worksheets?|papers?|notes?)$", w, re.I)]
        if noun != "documents":
            if words:                         # "Verbal reasoning worksheets", "End term papers"
                lab = " ".join(words + [noun])
                lab = lab[0].upper() + lab[1:]
                if len(lab) <= LABEL_MAX:
                    return lab
        elif words:
            return shared
    kws = [k for k in keywords_stems if k not in _NOUN_STEMS]
    for take in (2, 1):
        words = [_display(k, surface) for k in kws[:take]]
        if not words:
            break
        words = [words[0].capitalize() if not _CODE_TOKEN_RE.match(words[0].lower())
                 else words[0]] + [w if w.isupper() else w.lower() for w in words[1:]]
        lab = " ".join(words) + " " + noun
        if len(lab) <= LABEL_MAX:
            return lab
    return noun.capitalize()


def _reason(fs, dest, centroid, profile, surface, confident):
    shared = []
    if profile is not None:
        for t, _ in sorted(centroid.items(), key=lambda kv: (-kv[1], kv[0])):
            if t in profile and t not in _NOUN_STEMS:
                shared.append(_display(t, surface))
            if len(shared) == 3:
                break
    if dest is not None and confident:
        if shared:
            lead = "Mostly" if len(fs) > 1 else "Mentions"
            return "%s %s — like the files in %s" % (lead, ", ".join(shared), dest["title"])
        return "Closest match is %s" % dest["title"]
    if len(fs) > 1:
        return "Similar to each other, but no single folder stood out"
    return "No clear match for any folder"


# --------------------------------------------------------------------------
# Main entry
# --------------------------------------------------------------------------
def _tighten(groups, unsure, files):
    """Post-pass: a lone file needs content evidence to get a folder; groups bound
    for the same folder merge; lone files with no folder go to 'unsure'."""
    has_text = {str(f["id"]): bool((f.get("text") or "").strip()) for f in files}
    out = []
    for g in groups:
        if len(g["files"]) == 1 and g.get("dest_id"):
            fid = g["files"][0]
            if not has_text.get(fid) or g.get("confidence") != "high":
                g = {**g, "dest_id": None, "dest_title": None, "confidence": None}
        if len(g["files"]) == 1 and not g.get("dest_id"):
            unsure = list(unsure) + g["files"]
            continue
        out.append(g)
    merged, by_dest = [], {}
    for g in out:
        d = g.get("dest_id")
        if d and d in by_dest:
            m = by_dest[d]
            ids = sorted(set(m["files"]) | set(g["files"]))[:MAX_GROUP_SIZE]
            leaf = (m.get("dest_title") or "").split(" / ")[-1].replace("-", " ").strip()
            m.update({"files": ids, "id": group_id(ids),
                      "label": (leaf[:1].upper() + leaf[1:] + " files") if leaf else m["label"],
                      "reason": f"These look like the files already in {m.get('dest_title')}"})
            if m.get("confidence") != "high" and g.get("confidence") == "high":
                m["confidence"] = "high"
            continue
        g = dict(g)
        if d:
            by_dest[d] = g
        merged.append(g)
    return merged, sorted(set(unsure))


def build_groups(files, destinations, now=None):
    if now is None:
        now = time.time()
    files = sorted(files or [], key=lambda f: str(f.get("id")))
    destinations = sorted(destinations or [], key=lambda d: str(d.get("id")))
    by_id = {str(f["id"]): f for f in files}

    surface = {}
    cleanup_files = [f for f in files if _is_cleanup(f, now)]
    cleanup_ids = {str(f["id"]) for f in cleanup_files}
    live = [f for f in files if str(f["id"]) not in cleanup_ids]

    f_counts = {str(f["id"]): _file_counts(f, surface) for f in live}
    d_counts = {str(d["id"]): _dest_counts(d, surface) for d in destinations}

    # IDF over files + destination profiles
    df = Counter()
    docs = list(f_counts.values()) + list(d_counts.values())
    for c in docs:
        for t in c:
            df[t] += 1
    N = len(docs)
    idf = {t: math.log((1.0 + N) / (1.0 + k)) + 1.0 for t, k in df.items()}

    fvec = {i: _weigh(c, idf) for i, c in f_counts.items()}
    dvec = {i: _weigh(c, idf) for i, c in d_counts.items()}
    dest_by_id = {str(d["id"]): d for d in destinations}

    ids = sorted(fvec)
    clusters = _cluster(ids, fvec) if ids else []

    groups = []
    unsure = []
    for members in clusters:
        fs = [by_id[i] for i in members]
        cen = _centroid([fvec[i] for i in members])
        scored = sorted(((_cos(cen, p), did) for did, p in dvec.items()),
                        key=lambda t: (-t[0], t[1]))
        dest_id = conf = None
        profile = None
        if scored:
            s1, d1 = scored[0]
            s2 = scored[1][0] if len(scored) > 1 else 0.0
            if s1 >= MIN_DEST_SCORE and s1 >= DEST_RATIO * s2:
                dest_id = d1
                conf = "high" if s1 >= HIGH_SCORE else "medium"
                profile = dvec[d1]
        alts = [{"dest_id": did, "dest_title": dest_by_id[did].get("title"),
                 "score": round(s, 3)}
                for s, did in scored if did != dest_id and s >= MIN_ALT_SCORE][:2]
        top = [t for t, _ in sorted(cen.items(), key=lambda kv: (-kv[1], kv[0]))]
        kw_stems = top[:5]
        # label keywords: skip pure boilerplate nouns but keep for `keywords`
        dest = dest_by_id.get(dest_id) if dest_id else None
        grp = {
            "id": group_id(members),
            "label": _label(fs, top, surface),
            "files": members,
            "keywords": [_display(t, surface) for t in kw_stems],
            "dest_id": dest_id,
            "dest_title": dest.get("title") if dest else None,
            "confidence": conf,
            "reason": _reason(fs, dest, cen, profile, surface, dest is not None),
            "alternatives": alts,
        }
        if len(members) == 1 and dest_id is None:
            unsure.append(members[0])
        else:
            groups.append(grp)

    groups, unsure = _tighten(groups, unsure, files)
    groups.sort(key=lambda g: (g["dest_id"] is None, -len(g["files"]), g["label"], g["id"]))

    cleanup = None
    if cleanup_files:
        cids = sorted(str(f["id"]) for f in cleanup_files)
        cleanup = {
            "id": group_id(cids),
            "label": "Probably safe to clear out",
            "files": cids,
            "keywords": [],
            "dest_id": None,
            "dest_title": None,
            "confidence": None,
            "reason": "Old files with no readable text and a generic name",
            "alternatives": [],
        }
    return {"groups": groups, "unsure": sorted(unsure), "cleanup": cleanup}
