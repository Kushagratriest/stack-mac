"""
stack_music — focus soundtrack + focus habits for Stack.

* Spotify, lightly: show what's playing and offer previous / play-pause / next.
  Nothing happens unless the user clicks; the timer never touches the music.
  macOS asks once for permission ("Stack wants to control Spotify") the first time.
* A small focus log (start / pause / finish / stop, with music on or off) that
  powers two honest insights: which works better for this user — music or
  silence — and a suggested focus length based on sessions they actually finish.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import threading
import time
from pathlib import Path

DEFAULTS = {
    "enabled": False,                    # off until the user turns it on
    "focus_uri": "spotify:playlist:37i9dQZF1DWZeKCadgRdKQ",   # Spotify "Deep Focus"
    "break_mode": "pause",               # pause | playlist
    "break_uri": "spotify:playlist:37i9dQZF1DX4sWSpwq3LiO",   # Spotify "Peaceful Piano"
    "volume": 55,
    "shuffle": True,
}
SPOTIFY_APP = Path("/Applications/Spotify.app")


def to_uri(link: str) -> str:
    """Accept a Spotify share link or URI: https://open.spotify.com/playlist/ID?si=.. -> spotify:playlist:ID"""
    link = (link or "").strip()
    m = re.match(r"https?://open\.spotify\.com/(?:intl-[a-z]+/)?(playlist|album|track|artist|show)/([A-Za-z0-9]+)", link)
    if m:
        return f"spotify:{m.group(1)}:{m.group(2)}"
    if re.fullmatch(r"spotify:(playlist|album|track|artist|show):[A-Za-z0-9]+", link):
        return link
    raise ValueError("Paste a Spotify playlist, album or track link")


def _osascript(script: str, timeout: float = 6.0) -> str:
    r = subprocess.run(["/usr/bin/osascript", "-e", script], capture_output=True, text=True, timeout=timeout)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip() or "Spotify didn't respond")
    return r.stdout.strip()


class Music:
    def __init__(self, data_dir: Path, runner=None, now=None):
        self.data_dir = Path(data_dir)
        self.run = runner or _osascript          # injectable for tests
        self.now = now or time.time
        self._fade = None

    # ---------- settings ----------
    @property
    def settings_path(self) -> Path:
        return self.data_dir / "music.json"

    def settings(self) -> dict:
        try:
            return {**DEFAULTS, **json.loads(self.settings_path.read_text())}
        except (OSError, ValueError):
            return dict(DEFAULTS)

    def update(self, **fields) -> dict:
        s = self.settings()
        for k, v in fields.items():
            if k not in DEFAULTS:
                raise ValueError(f"Unknown setting: {k}")
            if k in ("focus_uri", "break_uri"):
                v = to_uri(v)
            if k == "volume":
                v = max(0, min(100, int(v)))
            if k == "break_mode" and v not in ("pause", "playlist"):
                raise ValueError("Break music is 'pause' or 'playlist'")
            if k in ("enabled", "shuffle"):
                v = bool(v)
            s[k] = v
        self.data_dir.mkdir(parents=True, exist_ok=True)
        tmp = self.settings_path.with_suffix(".tmp")
        tmp.write_text(json.dumps(s, indent=2))
        os.replace(tmp, self.settings_path)
        return s

    # ---------- Spotify ----------
    @staticmethod
    def installed() -> bool:
        return SPOTIFY_APP.exists()

    @staticmethod
    def running() -> bool:
        """No Apple events involved, so this never triggers a permission prompt."""
        return subprocess.run(["/usr/bin/pgrep", "-x", "Spotify"], capture_output=True).returncode == 0

    def now_playing(self, force: bool = False) -> dict | None:
        """Current track — only after the user switched the Spotify strip on (it needs Automation permission)."""
        if not (force or self.settings()["enabled"]):
            return None
        if not self.running():
            return None
        try:
            out = self.run('if application "Spotify" is running then tell application "Spotify" to return '
                           '(player state as string) & "|" & name of current track & "|" & artist of current track & "|" & '
                           'artwork url of current track & "|" & spotify url of current track & "|" & '
                           '(player position as integer) & "|" & ((duration of current track) div 1000)')
        except Exception:
            return None
        parts = out.split("|")
        if len(parts) < 5:
            return None
        track = {"state": parts[0], "name": parts[1], "artist": parts[2], "art": parts[3], "url": parts[4]}
        if len(parts) >= 7 and parts[5].strip().isdigit() and parts[6].strip().isdigit():
            track["position"], track["duration"] = int(parts[5]), int(parts[6])
        return track

    def _play(self, uri: str, volume: int, shuffle: bool):
        self._cancel_fade()
        self.run(f'tell application "Spotify"\nset shuffling to {"true" if shuffle else "false"}\n'
                 f'set sound volume to {int(volume)}\nplay track "{uri}"\nend tell', timeout=12)

    def _resume(self, volume: int):
        self._cancel_fade()
        self.run(f'tell application "Spotify"\nset sound volume to {int(volume)}\nplay\nend tell')

    def control(self, action: str) -> dict | None:
        """User clicked a control: playpause | next | previous | seek:<seconds> (the island's scrubber)."""
        if action.startswith("seek:"):
            try:
                to = max(0.0, float(action[5:]))
            except ValueError:
                raise ValueError("Unknown control")
            self.run(f'tell application "Spotify" to set player position to {to:.1f}')
            time.sleep(0.15)
            return self.now_playing(force=True)
        cmd = {"playpause": "playpause", "next": "next track", "previous": "previous track"}.get(action)
        if not cmd:
            raise ValueError("Unknown control")
        self.run(f'tell application "Spotify" to {cmd}')
        time.sleep(0.25)
        return self.now_playing(force=True)

    def pause(self):
        self._cancel_fade()
        self.run('if application "Spotify" is running then tell application "Spotify" to pause')

    def next_track(self):
        self.run('tell application "Spotify" to next track')

    def fade_out(self, seconds: float = 6.0, then_pause: bool = True):
        """Lower the volume gradually in the background, then pause and restore the volume."""
        self._cancel_fade()
        stop = threading.Event()

        def work():
            try:
                start = int(self.run('tell application "Spotify" to return sound volume') or 50)
            except Exception:
                return
            steps = 12
            for i in range(1, steps + 1):
                if stop.is_set():
                    return
                try:
                    self.run(f'tell application "Spotify" to set sound volume to {max(0, round(start * (1 - i / steps)))}')
                except Exception:
                    return
                time.sleep(seconds / steps)
            if then_pause and not stop.is_set():
                try:
                    self.run(f'tell application "Spotify"\npause\nset sound volume to {start}\nend tell')
                except Exception:
                    pass

        self._fade = (stop, threading.Thread(target=work, daemon=True))
        self._fade[1].start()

    def _cancel_fade(self):
        if self._fade:
            self._fade[0].set()
            self._fade = None

    # ---------- timer hooks (called by the app on the user's timer actions) ----------
    def on_timer(self, event: str, mode: str = "focus", resumed: bool = False) -> str | None:
        """event: start | pause | finish | stop. Returns a short message on failure, else None."""
        s = self.settings()
        self.log(event, mode, s["enabled"])
        if not s["enabled"] or not self.installed():
            return None
        try:
            if event == "start" and mode == "focus":
                if resumed:
                    self._resume(s["volume"])
                else:
                    self._play(s["focus_uri"], s["volume"], s["shuffle"])
            elif event == "start" and mode == "break":
                if s["break_mode"] == "playlist":
                    self._play(s["break_uri"], max(20, s["volume"] - 15), True)
                else:
                    self.pause()
            elif event == "pause" or event == "stop":
                self.pause()
            elif event == "finish":
                self.fade_out(6.0, then_pause=True)
        except Exception as e:
            msg = str(e)
            if "-1743" in msg or "not allowed" in msg.lower():
                return "Allow Stack to control Spotify in System Settings › Privacy & Security › Automation."
            return "Spotify didn't respond."
        return None

    # ---------- focus log + insights ----------
    @property
    def log_path(self) -> Path:
        return self.data_dir / "focuslog.json"

    def _read_log(self) -> list:
        try:
            return json.loads(self.log_path.read_text())
        except (OSError, ValueError):
            return []

    def log(self, event: str, mode: str, music: bool, length_min: int | None = None):
        if mode != "focus":
            return
        entries = self._read_log()[-500:]
        entries.append({"t": self.now(), "event": event, "music": bool(music), "length": length_min})
        self.data_dir.mkdir(parents=True, exist_ok=True)
        tmp = self.log_path.with_suffix(".tmp")
        tmp.write_text(json.dumps(entries))
        os.replace(tmp, self.log_path)

    def sessions(self) -> list[dict]:
        """Collapse the event log into sessions: started -> finished (completed) or stopped/abandoned."""
        out, cur = [], None
        for e in self._read_log():
            if e["event"] == "start" and cur is None:
                cur = {"start": e["t"], "music": e["music"], "length": e.get("length"), "completed": False}
            elif e["event"] == "finish" and cur:
                cur["completed"] = True
                out.append(cur); cur = None
            elif e["event"] == "stop" and cur:
                out.append(cur); cur = None
            elif e["event"] == "start" and cur and self.now() - cur["start"] > 3 * 3600:
                out.append(cur)      # never closed: count as not completed
                cur = {"start": e["t"], "music": e["music"], "length": e.get("length"), "completed": False}
        return out

    def insights(self, focus_min: int = 25) -> dict:
        ss = self.sessions()[-40:]
        res = {"sessions": len(ss), "music": None, "suggested_focus": None, "message": ""}
        on = [s for s in ss if s["music"]]
        off = [s for s in ss if not s["music"]]
        rate = lambda xs: sum(s["completed"] for s in xs) / len(xs) if xs else None
        if len(on) >= 4 and len(off) >= 4:
            ron, roff = rate(on), rate(off)
            res["music"] = {"with": round(ron, 2), "without": round(roff, 2)}
            if abs(ron - roff) >= 0.15:
                better = "with music" if ron > roff else "in silence"
                res["message"] = f"You finish {round(max(ron, roff) * 100)}% of sessions {better} vs {round(min(ron, roff) * 100)}% otherwise."
        recent = ss[-8:]
        if len(recent) >= 5:
            r = rate(recent)
            if r < 0.5 and focus_min > 15:
                res["suggested_focus"] = max(15, focus_min - 10)
                res["message"] = (res["message"] + " " if res["message"] else "") + \
                    f"You've finished {round(r * 100)}% of recent sessions — try {res['suggested_focus']}-minute focus."
            elif r >= 0.9 and focus_min < 60:
                res["suggested_focus"] = focus_min + 10
                res["message"] = (res["message"] + " " if res["message"] else "") + \
                    f"You finish almost every session — you could stretch to {res['suggested_focus']} minutes."
        return res
