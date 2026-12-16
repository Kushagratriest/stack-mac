"""stack_suggest: "suggested folder" hints for the Stack file organizer.

Stdlib only.  For each file in an Inbox, score every destination folder using
(a) the file name, (b) the document text (if available) and (c) what the user
has filed before, and explain the best match in a short human-readable reason.

Scoring is deterministic and explainable; see ``Suggester`` and the constants
below.  Nothing here touches anything outside ``data_dir`` (for state) and the
files/folders it is explicitly asked about.
"""
from __future__ import annotations

import collections
import hashlib
import html
import json
import math
import os
import re
import signal
import subprocess
import threading
import zipfile
from pathlib import Path

__all__ = ["Suggester", "tokenize"]

# ----------------------------------------------------------------- constants

STOPWORDS = frozenset("""
pdf docx ppt pptx btech tech cse sem semester final copy new notes note unit
module chapter assignment worksheet sheet list file document page part end term
mid exam paper test question answer answers solution sample set the and for with
from into jan feb mar apr may jun jul aug sep sept oct nov dec main readme lab
compressed handout introduction intro image img scan scanned docscanner untitled
export download downloads version draft
""".split())

CODE_RE = re.compile(r"(?<![a-z])([a-z]{2,5})[\s_\-]?(?:a[\s_\-]?)?(\d{3})(?!\d)")
CODE_TOKEN_RE = re.compile(r"[a-z]{2,5}\d{3}")
_WORD_RE = re.compile(r"[^\W_]+")
_CAMEL_RE = re.compile(r"(?<=[a-z])(?=[A-Z])")
_ALNUM_SPLIT_RE = re.compile(r"(?<=[^\W\d_])(?=\d)|(?<=\d)(?=[^\W\d_])")
_EXT_RE = re.compile(r"\.[A-Za-z0-9]{1,5}$")
_TAG_RE = re.compile(r"<[^>]+>")
_BREAK_RE = re.compile(r"</(?:w|a):p>|<(?:w|a):(?:br|tab)\s*/>")

TITLE_WEIGHT = 3.0
SAMPLE_WEIGHT = 1.0
SAMPLE_COUNT_CAP = 3          # a token seen in many sample names counts up to 3x
LEARNED_PER_COUNT = 2.0
LEARNED_CAP = 6.0
CODE_MULT = 3.0
CONTENT_WEIGHT = 0.35
CONTENT_CAP = 3.0
CONTENT_TOP = 60
LEARN_TEXT_TOP = 15
SCORE_FLOOR = 1.0
MAX_TEXT_CHARS = 6000
MAX_SAMPLES = 400
TEXT_FILE_BYTES = 8192
MAX_XML_BYTES = 4_000_000
CACHE_MAX_ENTRIES = 3000

LQ, RQ = "“", "”"

_TEXT_EXTS = {".txt", ".md", ".csv", ".html", ".htm"}


# ---------------------------------------------------------------- tokenizing

def _stem(w: str) -> str:
    if len(w) > 4 and w.endswith("s") and not w.endswith("ss"):
        return w[:-1]
    return w


def tokenize(text: str, is_filename: bool = False) -> list[str]:
    """Return tokens (course codes included as e.g. 'tcs392'), in order, with repeats."""
    if is_filename:
        text = _EXT_RE.sub("", text)
    text = _CAMEL_RE.sub(" ", text).lower()
    out: list[str] = [m.group(1) + m.group(2) for m in CODE_RE.finditer(text)]
    rest = CODE_RE.sub(" ", text)
    rest = _ALNUM_SPLIT_RE.sub(" ", rest)
    for w in _WORD_RE.findall(rest):
        if len(w) < 3 or w.isdigit() or w in STOPWORDS:
            continue
        w = _stem(w)
        if len(w) < 3 or w in STOPWORDS:
            continue
        out.append(w)
    return out


def _is_code(tok: str) -> bool:
    return CODE_TOKEN_RE.fullmatch(tok) is not None


def _norm_path(p: str) -> str:
    return os.path.normpath(os.path.expanduser(str(p)))


def _same_dir(a: str, b: str) -> bool:
    try:
        return os.path.samefile(a, b)
    except OSError:
        return os.path.realpath(a) == os.path.realpath(b)


def _atomic_write_json(path: Path, obj) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + ".%d.tmp" % os.getpid())
        tmp.write_text(json.dumps(obj, ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)
    except OSError:
        pass


def _read_json_dict(path: Path) -> dict:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def _list_samples(folder: str) -> list[str]:
    names: list[str] = []
    try:
        with os.scandir(folder) as it:
            for e in it:
                if e.name.startswith("."):
                    continue
                try:
                    if e.is_file():
                        names.append(e.name)
                except OSError:
                    continue
    except OSError:
        return []
    names.sort()
    return names[:MAX_SAMPLES]


# -------------------------------------------------------------------- model

class _Dest:
    __slots__ = ("id", "title", "path", "title_w", "sample_w", "learned_w")

    def __init__(self, id_, title, path, title_w, sample_w, learned_w):
        self.id, self.title, self.path = id_, title, path
        self.title_w, self.sample_w, self.learned_w = title_w, sample_w, learned_w

    def has(self, tok: str) -> bool:
        return tok in self.title_w or tok in self.sample_w or tok in self.learned_w


class _Model:
    __slots__ = ("dests", "idf")

    def __init__(self, dests, idf):
        self.dests, self.idf = dests, idf


def _confidence_for(score: float, best: float, runner: float, is_best: bool) -> str:
    if is_best and best >= 4 and best >= 1.6 * runner:
        return "high"
    if score >= 2:
        return "medium"
    return "low"


# ----------------------------------------------------------------- Suggester

class Suggester:
    def __init__(self, data_dir: Path, text_helper: Path | None = None, timeout: float = 25.0):
        self.data_dir = Path(data_dir)
        self.text_helper = Path(text_helper) if text_helper else None
        self.timeout = float(timeout)
        self._lock = threading.RLock()
        self._learned: dict | None = None     # path -> {token: count}
        self._text: dict | None = None        # abs path -> {size, mtime, name, text}
        self._rev = 0                         # bumps whenever learned data changes
        self._model_cache: tuple[str, _Model] | None = None

    # ------------------------------------------------------------ persistence
    @property
    def _learned_file(self) -> Path:
        return self.data_dir / "learned.json"

    @property
    def _text_file(self) -> Path:
        return self.data_dir / "textcache.json"

    def _load_learned(self) -> dict:
        with self._lock:
            if self._learned is None:
                raw = _read_json_dict(self._learned_file)
                clean: dict = {}
                for path, toks in raw.items():
                    if isinstance(toks, dict):
                        clean[path] = {t: int(c) for t, c in toks.items()
                                       if isinstance(c, (int, float)) and c > 0}
                self._learned = clean
            return self._learned

    def _load_text(self) -> dict:
        with self._lock:
            if self._text is None:
                raw = _read_json_dict(self._text_file)
                self._text = {k: v for k, v in raw.items()
                              if isinstance(v, dict) and isinstance(v.get("text"), str)}
            return self._text

    def _save_text(self) -> None:
        with self._lock:
            _atomic_write_json(self._text_file, self._load_text())

    # ----------------------------------------------------------- text extract
    def _lookup(self, file_path: Path):
        """Return (abs, size, mtime_ns, cached_text_or_None) or None if unstat-able."""
        try:
            ap = os.path.abspath(str(file_path))
            st = os.stat(ap)
        except OSError:
            return None
        with self._lock:
            ent = self._load_text().get(ap)
            if ent and ent.get("size") == st.st_size and ent.get("mtime") == st.st_mtime_ns:
                return ap, st.st_size, st.st_mtime_ns, ent["text"]
        return ap, st.st_size, st.st_mtime_ns, None

    def cached_text(self, file_path: Path) -> str | None:
        try:
            info = self._lookup(Path(file_path))
        except Exception:
            return None
        return info[3] if info else None

    def extract_text(self, file_path: Path) -> str:
        return self._extract(Path(file_path), save=True)[0]

    def _extract(self, file_path: Path, save: bool) -> tuple[str, bool]:
        """Return (text, newly_cached)."""
        try:
            info = self._lookup(file_path)
            if info is None:
                return "", False
            ap, size, mtime, cached = info
            if cached is not None:
                return cached, False
            ext = os.path.splitext(ap)[1].lower()
            if ext == ".pdf":
                text = self._run_helper(ap)
            elif ext in (".docx", ".pptx"):
                text = self._read_office(ap, ext)
            elif ext in _TEXT_EXTS:
                text = self._read_plain(ap, ext)
            else:
                return "", False
            if text is None:                       # failure: don't cache, retry later
                return "", False
            text = " ".join(text.split())[:MAX_TEXT_CHARS]
            with self._lock:
                cache = self._load_text()
                cache.pop(ap, None)
                cache[ap] = {"size": size, "mtime": mtime,
                             "name": os.path.basename(ap), "text": text}
                while len(cache) > CACHE_MAX_ENTRIES:
                    cache.pop(next(iter(cache)))
                if save:
                    self._save_text()
            return text, True
        except Exception:
            return "", False

    def _run_helper(self, path: str) -> str | None:
        helper = self.text_helper
        if helper is None:
            return None
        try:
            proc = subprocess.Popen([str(helper), path], stdin=subprocess.DEVNULL,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    start_new_session=True)
        except (OSError, ValueError):
            return None
        try:
            out, _ = proc.communicate(timeout=self.timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                proc.kill()
            try:
                proc.communicate(timeout=2)
            except Exception:
                pass
            return None
        except Exception:
            proc.kill()
            return None
        if proc.returncode != 0:
            return None
        return out.decode("utf-8", errors="replace")

    @staticmethod
    def _strip_xml(xml: str) -> str:
        xml = _BREAK_RE.sub(" ", xml)
        return html.unescape(_TAG_RE.sub("", xml))

    def _read_office(self, path: str, ext: str) -> str | None:
        try:
            with zipfile.ZipFile(path) as zf:
                if ext == ".docx":
                    members = ["word/document.xml"]
                else:
                    slides = [n for n in zf.namelist()
                              if re.fullmatch(r"ppt/slides/slide\d+\.xml", n)]
                    members = sorted(slides, key=lambda n: int(re.findall(r"\d+", n)[-1]))
                parts: list[str] = []
                total = 0
                for m in members:
                    try:
                        with zf.open(m) as fh:
                            xml = fh.read(MAX_XML_BYTES).decode("utf-8", errors="ignore")
                    except KeyError:
                        continue
                    t = self._strip_xml(xml)
                    parts.append(t)
                    total += len(t)
                    if total >= MAX_TEXT_CHARS * 2:
                        break
                return " ".join(parts)
        except (OSError, zipfile.BadZipFile, ValueError, RuntimeError):
            return None

    @staticmethod
    def _read_plain(path: str, ext: str) -> str | None:
        try:
            with open(path, "rb") as fh:
                raw = fh.read(TEXT_FILE_BYTES)
        except OSError:
            return None
        text = raw.decode("utf-8", errors="ignore")
        if ext in (".html", ".htm"):
            text = html.unescape(_TAG_RE.sub(" ", text))
        return text

    def warm(self, files: list[Path], stop_event=None) -> int:
        newly = 0
        try:
            for f in files:
                if stop_event is not None and stop_event.is_set():
                    break
                _, fresh = self._extract(Path(f), save=False)
                if fresh:
                    newly += 1
        finally:
            if newly:
                self._save_text()
        return newly

    # --------------------------------------------------------------- learning
    def record_move(self, file_name: str, dest_id: str, dest_path: str) -> None:
        toks = list(tokenize(file_name, is_filename=True))
        with self._lock:
            cache = self._load_text()
            for ent in reversed(list(cache.values())):
                if ent.get("name") == file_name:
                    toks += [t for t, _ in self._top_tokens(ent["text"], LEARN_TEXT_TOP)]
                    break
            if not toks:
                return
            learned = self._load_learned()
            bucket = learned.setdefault(_norm_path(dest_path), {})
            for t in set(toks):
                bucket[t] = bucket.get(t, 0) + 1
            self._rev += 1
            _atomic_write_json(self._learned_file, learned)

    def forget(self, dest_path: str) -> None:
        with self._lock:
            learned = self._load_learned()
            if learned.pop(_norm_path(dest_path), None) is not None:
                self._rev += 1
                _atomic_write_json(self._learned_file, learned)

    # ------------------------------------------------------------------ model
    @staticmethod
    def _top_tokens(text: str, n: int) -> list[tuple[str, int]]:
        counts = collections.Counter(tokenize(text))
        return sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[:n]

    def _fingerprint(self, dests: list[dict]) -> str:
        h = hashlib.sha1()
        h.update(str(self._rev).encode())
        for d in dests:
            h.update(json.dumps([d.get("id"), d.get("title"), d.get("path"),
                                 d.get("keywords"), d.get("sample_names")],
                                sort_keys=True, default=str).encode("utf-8", "replace"))
            if d.get("sample_names") is None and d.get("path"):
                try:
                    h.update(str(os.stat(_norm_path(d["path"])).st_mtime_ns).encode())
                except OSError:
                    h.update(b"0")
        return h.hexdigest()

    def _get_model(self, destinations: list[dict]) -> _Model:
        key = self._fingerprint(destinations)
        cached = self._model_cache
        if cached is not None and cached[0] == key:
            return cached[1]
        model = self._build_model(destinations)
        self._model_cache = (key, model)
        return model

    def _build_model(self, destinations: list[dict]) -> _Model:
        with self._lock:
            learned = {p: dict(t) for p, t in self._load_learned().items()}
        dests: list[_Dest] = []
        for d in destinations:
            if not isinstance(d, dict) or not d.get("path") or d.get("id") is None:
                continue
            path = _norm_path(d["path"])
            title = str(d.get("title") or os.path.basename(path) or path)
            title_w: dict[str, float] = {}
            for src in [title] + [str(k) for k in (d.get("keywords") or [])]:
                for t in tokenize(src):
                    title_w[t] = TITLE_WEIGHT
            names = d.get("sample_names")
            if names is None:
                names = _list_samples(path)
            sample_cnt: collections.Counter = collections.Counter()
            for n in names:
                sample_cnt.update(set(tokenize(str(n), is_filename=True)))
            sample_w = {t: SAMPLE_WEIGHT * min(c, SAMPLE_COUNT_CAP) for t, c in sample_cnt.items()}
            learned_w = {t: min(LEARNED_CAP, LEARNED_PER_COUNT * c)
                         for t, c in learned.get(path, {}).items()}
            dests.append(_Dest(str(d["id"]), title, path, title_w, sample_w, learned_w))
        df: collections.Counter = collections.Counter()
        for d in dests:
            df.update(set(d.title_w) | set(d.sample_w) | set(d.learned_w))
        n = len(dests)
        idf = {t: math.log(1 + n / c) for t, c in df.items()}
        return _Model(dests, idf)

    # ---------------------------------------------------------------- suggest
    def suggest(self, file_path: Path, destinations: list[dict],
                use_text: bool = True, top: int = 3) -> list[dict]:
        model = self._get_model(destinations)
        return self._suggest_one(Path(file_path), model, use_text, top)

    def suggest_many(self, files: list[Path], destinations: list[dict],
                     use_text: bool = True) -> dict[str, list[dict]]:
        model = self._get_model(destinations)
        return {str(f): self._suggest_one(Path(f), model, use_text, 3) for f in files}

    def _suggest_one(self, file_path: Path, model: _Model, use_text: bool, top: int) -> list[dict]:
        if top <= 0 or not model.dests:
            return []
        name_toks = set(tokenize(file_path.name, is_filename=True))
        content: list[str] = []
        if use_text:
            text = self.extract_text(file_path)
            if text:
                content = [t for t, _ in self._top_tokens(text, CONTENT_TOP)
                           if t not in name_toks]
        parent = os.path.dirname(os.path.abspath(str(file_path)))

        scored: list[tuple[float, _Dest, str]] = []
        for d in model.dests:
            if _same_dir(parent, d.path):
                continue
            code_hits: dict[str, float] = {}
            word_hits: dict[str, float] = {}
            learn_hits: dict[str, float] = {}
            for t in name_toks:
                idf = model.idf.get(t)
                if idf is None or not d.has(t):
                    continue
                mult = CODE_MULT if _is_code(t) else 1.0
                base = (d.title_w.get(t, 0.0) + d.sample_w.get(t, 0.0)) * idf * mult
                if base:
                    (code_hits if mult != 1.0 else word_hits)[t] = base
                lw = d.learned_w.get(t, 0.0) * idf * mult
                if lw:
                    learn_hits[t] = lw
            content_hits = {t: CONTENT_WEIGHT * model.idf[t] for t in content
                            if t in model.idf and d.has(t)}
            content_total = min(CONTENT_CAP, sum(content_hits.values()))
            groups = [
                (sum(code_hits.values()), 0, code_hits),
                (sum(word_hits.values()), 1, word_hits),
                (sum(learn_hits.values()), 2, learn_hits),
                (content_total, 3, content_hits),
            ]
            score = sum(g[0] for g in groups)
            if score <= 0:
                continue
            best_g = max(groups, key=lambda g: (g[0], -g[1]))
            scored.append((score, d, self._reason(best_g[1], best_g[2])))

        scored.sort(key=lambda s: (-s[0], s[1].title.lower(), s[1].id))
        if not scored:
            return []
        best = scored[0][0]
        runner = scored[1][0] if len(scored) > 1 else 0.0
        results = []
        for i, (score, d, reason) in enumerate(scored):
            if score < SCORE_FLOOR or len(results) >= top:
                break
            results.append({"dest_id": d.id, "title": d.title, "score": round(score, 3),
                            "confidence": _confidence_for(score, best, runner, i == 0),
                            "reason": reason})
        return results

    @staticmethod
    def _reason(kind: int, hits: dict[str, float]) -> str:
        if kind == 3:      # stable sort: ties keep document-frequency order
            ranked = [t for t, _ in sorted(hits.items(), key=lambda kv: -kv[1])]
        else:
            ranked = [t for t, _ in sorted(hits.items(), key=lambda kv: (-kv[1], kv[0]))]
        if kind == 2:
            return "You filed similar files here"
        if kind == 0:
            return "Name mentions " + ", ".join(LQ + t + RQ for t in ranked[:2])
        if kind == 1:
            return "Matches " + ", ".join(LQ + t + RQ for t in ranked[:2])
        return "Contents mention " + ", ".join(ranked[:3])
