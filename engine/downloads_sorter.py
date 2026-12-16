#!/usr/bin/env python3
"""
Smart Downloads sorter for macOS (v3).

Runs from a launch agent whenever ~/Downloads changes, plus once a day.
Decides where each new download goes, in this order:

  1. Project rules     filename keywords -> a project folder (e.g. ~/OffPay/docs)
  2. Name patterns     WhatsApp media, screenshots, ... -> Media/<source>
  3. College subjects  learns from the files already in ~/Clg/<subject>
                       (plus explicit keywords) and files new ones there
  4. Download source   the site macOS recorded the file came from
  5. File type         Documents/PDF, Media/Images, Installers, ...

It only ever MOVES files and never overwrites (a clash becomes
"name (1).ext"). It never deletes or trashes anything on its own: old
installers, unzipped archives and exact duplicates are only *suggested*,
once a day at most, and go to the Trash only when you approve them in the
Downloads Sorter app. Every move is journalled so it can be undone there.

Settings: ~/.config/downloads-sorter/config.toml, plus settings.json (written
by the app, overrides the TOML).

Usage (the app covers all of this; these are for scripting):
  downloads_sorter.py               sort new downloads (what launchd runs)
  downloads_sorter.py --dry-run     show what would happen, change nothing
  downloads_sorter.py --tidy        also re-file already-sorted files when a
                                    smart rule (1-4) knows a better place
  downloads_sorter.py --explain F   show how a filename would be classified
"""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import fcntl
import hashlib
import json
import logging
import logging.handlers
import mimetypes
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlparse

HOME = Path.home()
CONFIG_DIR = HOME / ".config" / "downloads-sorter"
CONFIG_PATH = CONFIG_DIR / "config.toml"
SETTINGS_PATH = CONFIG_DIR / "settings.json"   # changed from the app
STATE_PATH = CONFIG_DIR / "state.json"         # what you've been asked about
APP_PATH = HOME / "Applications" / "Downloads Sorter.app"
LOG_DIR = HOME / "Library" / "Logs"
LOG_FILE = LOG_DIR / "downloads_sorter.log"
JOURNAL_FILE = LOG_DIR / "downloads_sorter.journal.jsonl"
LOCK_FILE = LOG_DIR / "downloads_sorter.lock"

log = logging.getLogger("downloads_sorter")

# --------------------------------------------------------------------------
# Built-in defaults (config.toml overrides these)
# --------------------------------------------------------------------------

TYPE_FOLDERS = {
    # Installers & disk images
    "dmg": "Installers", "pkg": "Installers", "iso": "Installers",
    "app": "Installers", "exe": "Installers", "msi": "Installers",
    "apk": "Installers", "aab": "Installers", "ipa": "Installers",
    # Documents
    "pdf": "Documents/PDF",
    "doc": "Documents/Word", "docx": "Documents/Word", "pages": "Documents/Word",
    "odt": "Documents/Word", "rtf": "Documents/Word",
    "xls": "Documents/Spreadsheets", "xlsx": "Documents/Spreadsheets",
    "csv": "Documents/Spreadsheets", "numbers": "Documents/Spreadsheets",
    "ods": "Documents/Spreadsheets",
    "ppt": "Documents/Presentations", "pptx": "Documents/Presentations",
    "key": "Documents/Presentations", "odp": "Documents/Presentations",
    "txt": "Documents/Text",
    "tex": "Documents/LaTeX", "bib": "Documents/LaTeX",
    "epub": "Documents/Ebooks", "mobi": "Documents/Ebooks",
    "drawio": "Documents/Diagrams",
    # Images
    **{e: "Media/Images" for e in (
        "png jpg jpeg gif webp svg heic heif avif jfif ico bmp tiff tif "
        "psd ai fig sketch").split()},
    # Video / audio
    **{e: "Media/Videos" for e in "mp4 mkv mov avi webm flv wmv m4v".split()},
    **{e: "Media/Audio" for e in "mp3 m4a wav flac aac ogg opus wma aiff".split()},
    # Archives
    **{e: "Archives" for e in "zip tar gz tgz 7z rar bz2 xz".split()},
    # Code
    "py": "Code/Python", "ipynb": "Code/Python",
    "java": "Code/Java", "jar": "Code/Java",
    "kt": "Code/Kotlin", "kts": "Code/Kotlin",
    **{e: "Code/Web" for e in "html htm css scss less js jsx ts tsx vue svelte".split()},
    **{e: "Code/Configs" for e in "json xml yaml yml toml env".split()},
    "sql": "Code/Database",
    "sh": "Code/Shell", "bash": "Code/Shell", "zsh": "Code/Shell",
    "c": "Code/C-Cpp", "cpp": "Code/C-Cpp", "h": "Code/C-Cpp", "hpp": "Code/C-Cpp",
    "go": "Code/Go", "rs": "Code/Rust", "dart": "Code/Dart",
    "md": "Code/Docs",
    # Fonts / binaries
    **{e: "Fonts" for e in "ttf otf woff woff2".split()},
    "bin": "Binaries",
}

# Still downloading, or a browser's temp file
INCOMPLETE_EXTENSIONS = {"crdownload", "download", "part", "partial", "tmp",
                         "temp", "ytdl", "aria2", "opdownload"}

INSTALLER_EXTENSIONS = {"dmg", "pkg", "iso", "exe", "msi"}
ARCHIVE_EXTENSIONS = {"zip", "tar", "gz", "tgz", "7z", "rar", "bz2", "xz"}

# Words that say nothing about which subject a file belongs to
STOPWORDS = set("""
    pdf doc docx ppt pptx the and for with from into of to in on at by an
    btech tech cse b sem semester assignment assignments assinment notes note
    unit module chapter final copy new old draft version scan scanned
    docscanner worksheet sheet list file files document page pages part
    mid midterm end endterm term exam exams paper papers test question
    questions answer answers solution solutions sample set autumn spring
    jan feb mar apr may jun jul aug sep sept oct nov dec main readme
    lab labs compressed handout introduction intro image img
""".split())

DEFAULT_CONFIG: dict = {
    "general": {"downloads": "~/Downloads", "paused": False},
    "cleanup": {                    # suggestions only — you approve each one
        "enabled": True,
        "ask": True,                # daily "N files could be cleaned" dialog
        "identical_copies": True,   # suggest byte-for-byte duplicates
        "installer_days": 14,
        "extracted_archive_days": 7,
    },
    "college": {
        "enabled": True,
        "root": "~/Clg",
        "extensions": ["pdf", "doc", "docx", "ppt", "pptx", "key", "pages",
                       "txt", "xlsx", "xls"],
        "min_score": 1.5,   # how sure the learner must be
        "min_margin": 1.0,  # how far ahead of the runner-up
        "keywords": {},     # "<subject folder>" = ["word", ...]
    },
    "name_rules": [],
    "domain_rules": [],
    "projects": [],
}

# --------------------------------------------------------------------------
# Config
# --------------------------------------------------------------------------


def expand(p: str) -> Path:
    return Path(os.path.expanduser(p))


def load_config(path: Path) -> dict:
    cfg = json.loads(json.dumps(DEFAULT_CONFIG))  # deep copy
    if path.exists():
        with path.open("rb") as fh:
            user = tomllib.load(fh)
        for key, value in user.items():
            if isinstance(value, dict) and isinstance(cfg.get(key), dict):
                cfg[key].update(value)
            else:
                cfg[key] = value
    # Toggles changed in the app win over the TOML file
    for section, values in _read_json(SETTINGS_PATH).items():
        if isinstance(values, dict) and isinstance(cfg.get(section), dict):
            cfg[section].update(values)
    return cfg


# --------------------------------------------------------------------------
# Small helpers
# --------------------------------------------------------------------------


def ext_of(path: Path) -> str:
    return path.suffix.lstrip(".").lower()


_libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
_libc.getxattr.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p,
                           ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int]
_libc.getxattr.restype = ctypes.c_ssize_t


def download_source_domain(path: Path) -> str | None:
    """The site macOS recorded this file was downloaded from, if any."""
    name = b"com.apple.metadata:kMDItemWhereFroms"
    p = os.fsencode(path)
    size = _libc.getxattr(p, name, None, 0, 0, 0)
    if size <= 0:
        return None
    buf = ctypes.create_string_buffer(size)
    if _libc.getxattr(p, name, buf, size, 0, 0) <= 0:
        return None
    try:
        urls = plistlib.loads(buf.raw)
    except Exception:
        return None
    for url in urls or []:
        host = urlparse(str(url)).hostname
        if host:
            return host.lower()
    return None


def keyword_in(name_lower: str, keyword: str) -> bool:
    """Whole-word match, so 'cbt' doesn't fire inside an unrelated word."""
    return re.search(rf"(?<![a-z0-9]){re.escape(keyword.lower())}(?![a-z0-9])",
                     name_lower) is not None


_CODE_RE = re.compile(r"(?<![a-z])([a-z]{2,5})[\s_\-]?(?:a[\s_\-]?)?(\d{3})(?!\d)")


def tokens_of(name: str) -> set[str]:
    """Meaningful words of a filename; course codes normalised (TCS-392 -> tcs392)."""
    stem = Path(name).stem.lower() if "." in name else name.lower()
    toks = {a + b for a, b in _CODE_RE.findall(stem)}
    for word in re.split(r"[^a-z0-9]+", stem):
        if len(word) >= 3 and not word.isdigit() and word not in STOPWORDS:
            toks.add(word)
    return toks


def is_course_code(tok: str) -> bool:
    return bool(re.fullmatch(r"[a-z]{2,5}\d{3}", tok))


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def find_identical(path: Path, folder: Path) -> Path | None:
    """A file in `folder` with exactly the same contents, if there is one."""
    if not folder.is_dir():
        return None
    try:
        size = path.stat().st_size
    except OSError:
        return None
    candidates = []
    with os.scandir(folder) as it:
        for entry in it:
            if entry.is_file() and entry.path != str(path):
                try:
                    if entry.stat().st_size == size:
                        candidates.append(Path(entry.path))
                except OSError:
                    pass
    if not candidates:
        return None
    digest = sha256(path)  # only hash when a same-size file exists
    for other in candidates:
        if sha256(other) == digest:
            return other
    return None


def unique_path(folder: Path, name: str) -> Path:
    target = folder / name
    if not target.exists():
        return target
    stem, suffix = Path(name).stem, Path(name).suffix
    n = 1
    while (folder / f"{stem} ({n}){suffix}").exists():
        n += 1
    return folder / f"{stem} ({n}){suffix}"


def is_stable(path: Path, max_wait: float = 8.0, settle: float = 2.0) -> bool:
    """True once the file has stopped changing (finished downloading)."""
    deadline = time.time() + max_wait
    while time.time() < deadline:
        try:
            st = path.stat()
            age = time.time() - st.st_mtime
            if age < settle:
                time.sleep(settle - age + 0.2)
                continue
            size = st.st_size
            time.sleep(0.3)
            if path.stat().st_size == size:
                return True
        except OSError:
            return False
    return False


# --------------------------------------------------------------------------
# College subject learner
# --------------------------------------------------------------------------

LEARN_EXTS = {"pdf", "doc", "docx", "ppt", "pptx", "key", "pages", "txt",
              "xlsx", "xls", "md"}
SKIP_DIRS = {".git", "node_modules", "venv", ".venv", "__pycache__", "build",
             "dist", "target", "src"}


@dataclass
class SubjectModel:
    root: Path
    vocab: dict[str, set[str]] = field(default_factory=dict)   # subject -> tokens
    doc_freq: dict[str, int] = field(default_factory=dict)     # token -> #subjects
    keywords: dict[str, list[str]] = field(default_factory=dict)

    @classmethod
    def build(cls, root: Path, keywords: dict[str, list[str]],
              max_depth: int = 3, max_names: int = 400) -> "SubjectModel":
        model = cls(root=root)
        if not root.is_dir():
            return model
        for subject_dir in sorted(root.iterdir()):
            if not subject_dir.is_dir() or subject_dir.name.startswith((".", "_")):
                continue
            toks = set(tokens_of(subject_dir.name + ".dir"))
            seen = 0
            stack = [(subject_dir, 0)]
            while stack and seen < max_names:
                folder, depth = stack.pop()
                try:
                    entries = list(os.scandir(folder))
                except OSError:
                    continue
                for e in entries:
                    if e.name.startswith("."):
                        continue
                    if e.is_dir(follow_symlinks=False):
                        if depth < max_depth and e.name not in SKIP_DIRS:
                            toks |= tokens_of(e.name + ".dir")
                            stack.append((Path(e.path), depth + 1))
                    elif ext_of(Path(e.name)) in LEARN_EXTS:
                        toks |= tokens_of(e.name)
                        seen += 1
            model.vocab[subject_dir.name] = toks
        for toks in model.vocab.values():
            for t in toks:
                model.doc_freq[t] = model.doc_freq.get(t, 0) + 1
        model.keywords = {s: [k.lower() for k in ks] for s, ks in keywords.items()
                          if (root / s).is_dir()}
        return model

    def scores(self, filename: str) -> list[tuple[float, str, list[str]]]:
        name_lower = filename.lower()
        file_toks = tokens_of(filename)
        results = []
        for subject, vocab in self.vocab.items():
            score, why = 0.0, []
            for t in file_toks & vocab:
                w = (3.0 if is_course_code(t) else 1.0) / self.doc_freq[t]
                score += w
                why.append(t)
            for kw in self.keywords.get(subject, []):
                # keyword matches the start of a word: 'antonym' ~ 'antonyms'
                if re.search(rf"(?<![a-z0-9]){re.escape(kw)}", name_lower):
                    score += 3.0
                    why.append(f"keyword:{kw}")
            if score:
                results.append((score, subject, sorted(why)))
        results.sort(reverse=True)
        return results

    def classify(self, filename: str, min_score: float,
                 min_margin: float) -> tuple[str | None, str]:
        ranked = self.scores(filename)
        if not ranked:
            return None, "no matching words"
        best_score, best, why = ranked[0]
        runner_up = ranked[1][0] if len(ranked) > 1 else 0.0
        detail = f"{best}={best_score:.1f} ({', '.join(why)})"
        if len(ranked) > 1:
            detail += f", next {ranked[1][1]}={runner_up:.1f}"
        if best_score < min_score:
            return None, f"not sure enough: {detail}"
        if best_score - runner_up < min_margin:
            return None, f"too close to call: {detail}"
        return best, detail




# --------------------------------------------------------------------------
# Deciding where a file goes
# --------------------------------------------------------------------------


@dataclass
class Decision:
    dest: Path
    rule: str      # which rule fired
    detail: str = ""
    smart: bool = False   # True for rules 1-4 (used when tidying old files)

    @property
    def why(self) -> str:
        return self.rule + (f": {self.detail}" if self.detail else "")


@dataclass
class Candidate:
    """Something that could go to the Trash — only ever with your OK."""
    kind: str        # installer | extracted | identical
    path: Path
    reason: str
    size: int

    @property
    def key(self) -> str:
        try:
            m = int(self.path.stat().st_mtime)
        except OSError:
            m = 0
        return f"{self.path}|{self.size}|{m}"


# Folders inside Downloads that get checked for identical copies
COPY_CHECK_FOLDERS = ("Documents/PDF", "Documents/Word", "Documents/Presentations",
                      "Documents/Spreadsheets", "Documents/Text", "Media/Images",
                      "Media/Videos", "Media/Audio", "Media/WhatsApp",
                      "Media/Screenshots", "Installers", "Archives")
TIDY_FOLDERS = ("Documents/PDF", "Documents/Word", "Documents/Presentations",
                "Documents/Spreadsheets", "Documents/Text", "Media/Images",
                "Media/Videos", "Media/Audio")


class Sorter:
    def __init__(self, cfg: dict, dry_run: bool = False):
        self.cfg = cfg
        self.dry_run = dry_run
        self.downloads = expand(cfg["general"]["downloads"])
        self._college: SubjectModel | None = None
        self._college_built = False
        self.name_rules = [(re.compile(r["pattern"], re.I), r["to"])
                           for r in cfg.get("name_rules", [])]
        self.managed = {p.split("/")[0] for p in TYPE_FOLDERS.values()} | {"Other"}
        self.managed |= {r["to"].split("/")[0] for r in cfg.get("name_rules", [])}
        self.managed |= {r["to"].split("/")[0] for r in cfg.get("domain_rules", [])
                         if not r["to"].startswith(("~", "/"))}
        self.actions = 0

    @property
    def college(self) -> SubjectModel | None:
        """Built only when a file actually needs it (keeps idle runs cheap)."""
        if not self._college_built:
            self._college_built = True
            col = self.cfg["college"]
            if col.get("enabled"):
                self._college = SubjectModel.build(expand(col["root"]),
                                                   col.get("keywords", {}))
        return self._college

    # -- rules -------------------------------------------------------------

    def _project(self, path: Path, ext: str) -> Decision | None:
        name_lower = path.name.lower()
        for proj in self.cfg.get("projects", []):
            if not any(keyword_in(name_lower, k) for k in proj.get("keywords", [])):
                continue
            root = expand(proj["root"])
            if not root.is_dir():
                continue
            for route in proj.get("routes", []):
                ext_ok = not route.get("ext") or ext in route["ext"]
                kws = route.get("keywords", [])
                kw_ok = not kws or any(k in name_lower for k in kws)
                if ext_ok and kw_ok:
                    return Decision(root / route["to"], f"project {proj['name']}",
                                    smart=True)
            if proj.get("default"):
                return Decision(root / proj["default"], f"project {proj['name']}",
                                smart=True)
        return None

    def _name_rule(self, path: Path) -> Decision | None:
        for pattern, to in self.name_rules:
            if pattern.search(path.name):
                return Decision(self.downloads / to, "name pattern",
                                to.split("/")[-1], smart=True)
        return None

    def _college_rule(self, path: Path, ext: str) -> Decision | None:
        col = self.cfg["college"]
        if not col.get("enabled") or ext not in col["extensions"]:
            return None
        model = self.college
        if not model:
            return None
        subject, detail = model.classify(path.name, col["min_score"],
                                         col["min_margin"])
        if subject:
            return Decision(model.root / subject, "college subject", detail,
                            smart=True)
        return None

    def _domain(self, path: Path) -> Decision | None:
        rules = self.cfg.get("domain_rules", [])
        if not rules:
            return None
        host = download_source_domain(path)
        if not host:
            return None
        for r in rules:
            d = r["domain"].lower()
            if host == d or host.endswith("." + d):
                to = r["to"]
                dest = expand(to) if to.startswith(("~", "/")) else self.downloads / to
                return Decision(dest, "downloaded from", host, smart=True)
        return None

    def _by_type(self, path: Path, ext: str) -> Decision:
        if ext in TYPE_FOLDERS:
            return Decision(self.downloads / TYPE_FOLDERS[ext], "file type")
        if not ext:
            if path.is_file() and os.access(path, os.X_OK):
                return Decision(self.downloads / "Binaries", "executable")
            return Decision(self.downloads / "Other" / "No_Extension", "no extension")
        mime, _ = mimetypes.guess_type(path.name)
        if mime:
            for prefix, folder in (("image/", "Media/Images"),
                                   ("video/", "Media/Videos"),
                                   ("audio/", "Media/Audio"),
                                   ("text/", "Documents/Text")):
                if mime.startswith(prefix):
                    return Decision(self.downloads / folder, "mime type", mime)
        return Decision(self.downloads / "Other" / ext.upper(), "unknown type")

    def decide(self, path: Path, smart_only: bool = False) -> Decision | None:
        ext = ext_of(path)
        for rule in (lambda: self._project(path, ext),
                     lambda: self._name_rule(path),
                     lambda: self._college_rule(path, ext),
                     lambda: self._domain(path)):
            d = rule()
            if d:
                return d
        return None if smart_only else self._by_type(path, ext)

    # -- actions -----------------------------------------------------------

    def move(self, path: Path, dest_dir: Path, why: str) -> Path | None:
        """Move a file, never overwriting: a clash becomes 'name (1).ext'."""
        self.actions += 1
        if self.dry_run:
            print(f"[dry-run] MOVE   {nice(path)}\n"
                  f"          -> {nice(dest_dir)}/   [{why}]")
            return None
        dest_dir.mkdir(parents=True, exist_ok=True)
        target = unique_path(dest_dir, path.name)
        try:
            shutil.move(str(path), str(target))
        except OSError as e:
            log.error("Failed to move '%s' -> '%s': %s", path, target, e)
            return None
        log.info("Moved '%s' -> '%s' [%s]", path.name, target, why)
        journal_add("move", path, target, why)
        return target

    def trash(self, path: Path, why: str) -> bool:
        """Send to the macOS Trash. Only called after you approve it."""
        if self.dry_run:
            print(f"[dry-run] TRASH  {nice(path)}  ({why})")
            return True
        result = subprocess.run(["/usr/bin/trash", str(path)],
                                capture_output=True, text=True)
        if result.returncode != 0:
            log.error("Could not trash %s: %s", path, result.stderr.strip())
            return False
        log.info("Trashed '%s' (%s)", path, why)
        journal_add("trash", path, None, why)
        return True

    # -- new downloads -----------------------------------------------------

    def sort_new(self) -> list[Path]:
        """Sort loose items at the top of Downloads. Returns ones not ready yet."""
        not_ready = []
        for item in sorted(self.downloads.iterdir()):
            if item.name.startswith("."):
                continue
            ext = ext_of(item)
            if item.is_dir():
                # Leave folders alone except unzipped .app bundles
                if item.name in self.managed or ext != "app":
                    continue
            if ext in INCOMPLETE_EXTENSIONS:
                continue
            if not self.dry_run and not is_stable(item):
                not_ready.append(item)
                continue
            d = self.decide(item)
            self.move(item, d.dest, d.why)
        return not_ready

    # -- tidying already-sorted files ---------------------------------------

    def plan_tidy(self) -> tuple[list[dict], list[Candidate]]:
        """Files a smart rule would re-file. Ones whose identical copy is
        already at the destination are not moved; they become Trash
        suggestions instead (so nothing gets duplicated)."""
        moves, identical = [], []
        for rel in TIDY_FOLDERS:
            folder = self.downloads / rel
            if not folder.is_dir():
                continue
            for item in sorted(folder.iterdir()):
                if item.name.startswith(".") or not item.is_file():
                    continue
                d = self.decide(item, smart_only=True)
                if not d or d.dest.resolve() == folder.resolve():
                    continue
                twin = find_identical(item, d.dest)
                if twin:
                    identical.append(Candidate(
                        "identical", item,
                        f"Exact same contents already in {nice(twin)}",
                        item.stat().st_size))
                else:
                    moves.append({"src": item, "dest": d.dest, "why": d.why})
        return moves, identical

    def tidy(self) -> None:
        moves, identical = self.plan_tidy()
        for m in moves:
            self.move(m["src"], m["dest"], m["why"])
        if identical:
            print(f"{len(identical)} file(s) left in place: an identical copy is "
                  "already filed. Review them in the Downloads Sorter app.")

    # -- clean-up suggestions (never acted on without your OK) ---------------

    def cleanup_candidates(self, include_tidy: bool = True) -> list[Candidate]:
        cl = self.cfg["cleanup"]
        out: list[Candidate] = []
        now = time.time()

        def days_in_folder(p: Path) -> float:
            # ctime changes when a file is moved in, so this is roughly
            # "days since it landed here (or was last opened/changed)".
            return (now - p.stat().st_ctime) / 86400

        installers = self.downloads / "Installers"
        days = cl.get("installer_days") or 0
        if days and installers.is_dir():
            for item in sorted(installers.iterdir()):
                if item.is_file() and ext_of(item) in INSTALLER_EXTENSIONS:
                    age = days_in_folder(item)
                    if age > days:
                        out.append(Candidate("installer", item,
                                             f"Installer, untouched for {int(age)} days",
                                             item.stat().st_size))

        archives = self.downloads / "Archives"
        days = cl.get("extracted_archive_days") or 0
        if days and archives.is_dir():
            folders = set()
            for base in (self.downloads, archives):
                with os.scandir(base) as it:
                    folders |= {e.name.lower() for e in it if e.is_dir()}
            for item in sorted(archives.iterdir()):
                if not item.is_file() or ext_of(item) not in ARCHIVE_EXTENSIONS:
                    continue
                stem = re.sub(r"\.tar$", "", item.stem, flags=re.I)
                stem = re.sub(r"\s*\(\d+\)$", "", stem).lower()
                if stem in folders and days_in_folder(item) > days:
                    out.append(Candidate("extracted", item,
                                         f"Already unzipped (folder '{stem}' exists)",
                                         item.stat().st_size))

        if cl.get("identical_copies", True):
            out += self._identical_within_folders()
            if include_tidy:
                out += self.plan_tidy()[1]
        # de-duplicate by path
        seen, unique = set(), []
        for c in out:
            if c.path not in seen:
                seen.add(c.path)
                unique.append(c)
        return unique

    def _identical_within_folders(self) -> list[Candidate]:
        """Byte-for-byte identical files inside the same folder. Only files
        with the same size are hashed; same name alone never counts."""
        out = []
        for rel in COPY_CHECK_FOLDERS:
            folder = self.downloads / rel
            if not folder.is_dir():
                continue
            by_size: dict[int, list[Path]] = {}
            for e in os.scandir(folder):
                if e.is_file() and not e.name.startswith("."):
                    by_size.setdefault(e.stat().st_size, []).append(Path(e.path))
            for size, files in by_size.items():
                if len(files) < 2 or size == 0:
                    continue
                by_hash: dict[str, list[Path]] = {}
                for f in files:
                    by_hash.setdefault(sha256(f), []).append(f)
                for group in by_hash.values():
                    if len(group) < 2:
                        continue
                    # keep the plainest name (no "(1)"), then the oldest
                    group.sort(key=lambda p: (bool(re.search(r"\(\d+\)", p.stem)),
                                              p.stat().st_birthtime))
                    keeper = group[0]
                    for dup in group[1:]:
                        out.append(Candidate("identical", dup,
                                             f"Exact same contents as '{keeper.name}'",
                                             size))
        return out

    def maybe_ask_about_cleanup(self) -> None:
        """At most once a day: if there are new suggestions, show a dialog
        that offers to open the app. Never trashes anything itself."""
        cl = self.cfg["cleanup"]
        if not cl.get("enabled", True) or not cl.get("ask", True):
            return
        state = load_state()
        if time.time() - state.get("last_check", 0) < 20 * 3600:
            return
        state["last_check"] = time.time()
        cands = self.cleanup_candidates(include_tidy=False)
        known = set(state.get("asked", [])) | set(state.get("kept", []))
        new = [c for c in cands if c.key not in known]
        state["asked"] = sorted(set(state.get("asked", [])) | {c.key for c in new})
        save_state(state)
        if not new:
            return
        total = sum(c.size for c in new)
        msg = (f"{len(new)} file(s) in Downloads could go to the Trash "
               f"({human_size(total)}): old installers, unzipped archives or "
               f"exact duplicates.\n\nNothing is removed unless you pick it.")
        script = (
            f'set r to display dialog {applescript_str(msg)} with title "Downloads Sorter" '
            'buttons {"Not now", "Review…"} default button "Review…" '
            'giving up after 3600\n'
            'if button returned of r is "Review…" then '
            f'do shell script "open " & quoted form of {applescript_str(str(APP_PATH))}'
        )
        # Detached so the sorter itself exits right away.
        subprocess.Popen(["/usr/bin/osascript", "-e", script],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)


# --------------------------------------------------------------------------
# Journal (for undo), state, settings
# --------------------------------------------------------------------------


def nice(p: Path) -> str:
    try:
        return "~/" + str(Path(p).relative_to(HOME))
    except ValueError:
        return str(p)


def human_size(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit in ("B", "KB") else f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} GB"


def applescript_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def journal_add(action: str, src: Path, dst: Path | None, why: str) -> None:
    JOURNAL_FILE.parent.mkdir(parents=True, exist_ok=True)
    with JOURNAL_FILE.open("a") as fh:
        fh.write(json.dumps({"t": time.strftime("%Y-%m-%d %H:%M:%S"),
                             "action": action, "src": str(src),
                             "dst": str(dst) if dst else None,
                             "why": why}) + "\n")


def journal_entries() -> list[dict]:
    if not JOURNAL_FILE.exists():
        return []
    entries = []
    for i, line in enumerate(JOURNAL_FILE.read_text().splitlines()):
        if line.strip():
            e = json.loads(line)
            e["id"] = i
            entries.append(e)
    undone = {e["ref"] for e in entries if e["action"] == "undo"}
    for e in entries:
        e["undone"] = e["id"] in undone
    return [e for e in entries if e["action"] != "undo"]


def undo_entry(entry: dict) -> str:
    if entry["action"] != "move":
        return "This one is in the Trash: open the Trash, right-click it, Put Back."
    if entry.get("undone"):
        return "Already undone."
    src, dst = Path(entry["src"]), Path(entry["dst"])
    if not dst.exists():
        return "The file has been moved or deleted since."
    target = src if not src.exists() else unique_path(src.parent, src.name)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(dst), str(target))
    log.info("Undo: '%s' -> '%s'", dst, target)
    with JOURNAL_FILE.open("a") as fh:
        fh.write(json.dumps({"t": time.strftime("%Y-%m-%d %H:%M:%S"),
                             "action": "undo", "ref": entry["id"]}) + "\n")
    return f"Moved back to {nice(target)}"


def _read_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def _write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2))
    tmp.replace(path)


def load_state() -> dict:
    return _read_json(STATE_PATH)


def save_state(state: dict) -> None:
    _write_json(STATE_PATH, state)


def save_settings(updates: dict) -> None:
    """Settings changed in the app; they override config.toml."""
    current = _read_json(SETTINGS_PATH)
    for section, values in updates.items():
        current.setdefault(section, {}).update(values)
    _write_json(SETTINGS_PATH, current)


def explain(sorter: Sorter, filename: str) -> dict:
    path = Path(filename)
    if not path.exists():
        path = sorter.downloads / filename
    d = sorter.decide(path)
    info = {"name": path.name, "dest": nice(d.dest), "rule": d.why}
    if sorter.college:
        col = sorter.cfg["college"]
        info["college"] = sorter.college.classify(path.name, col["min_score"],
                                                  col["min_margin"])[1]
    return info


# --------------------------------------------------------------------------


def setup_logging() -> None:
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    if log.handlers:
        return
    handler = logging.handlers.RotatingFileHandler(LOG_FILE, maxBytes=1_000_000,
                                                   backupCount=2)
    handler.setFormatter(logging.Formatter("%(asctime)s [%(levelname)s] %(message)s",
                                           "%Y-%m-%d %H:%M:%S"))
    log.addHandler(handler)
    log.setLevel(logging.INFO)


def main() -> int:
    ap = argparse.ArgumentParser(description="Smart Downloads sorter")
    ap.add_argument("--dry-run", action="store_true",
                    help="show what would happen, change nothing")
    ap.add_argument("--tidy", "--reorganize", dest="tidy", action="store_true",
                    help="also re-file already sorted files")
    ap.add_argument("--explain", metavar="FILENAME")
    ap.add_argument("--config", type=Path, default=CONFIG_PATH)
    args = ap.parse_args()
    setup_logging()

    cfg = load_config(args.config)
    sorter = Sorter(cfg, dry_run=args.dry_run)
    if not sorter.downloads.is_dir():
        return 0
    if args.explain:
        for k, v in explain(sorter, args.explain).items():
            print(f"{k:>8}: {v}")
        return 0
    if cfg["general"].get("paused") and not args.dry_run:
        return 0

    # One run at a time (launchd never overlaps, but manual runs might)
    lock = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0

    not_ready = sorter.sort_new()
    # Files still being written: retry a few times (sleeping costs nothing),
    # then the next Downloads change or the daily run picks them up.
    for _ in range(4):
        if not not_ready:
            break
        time.sleep(15)
        not_ready = sorter.sort_new()
    if args.tidy:
        sorter.tidy()
    if args.dry_run:
        for c in sorter.cleanup_candidates():
            print(f"[suggest] TRASH? {nice(c.path)}  ({c.reason})")
        print(f"\n{sorter.actions} move(s) would be made.")
    else:
        sorter.maybe_ask_about_cleanup()
    return 0


if __name__ == "__main__":
    sys.exit(main())
