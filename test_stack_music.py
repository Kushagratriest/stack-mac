import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stack_music as sm  # noqa: E402


class FakeSpotify:
    def __init__(self):
        self.calls, self.volume = [], 60

    def __call__(self, script, timeout=6.0):
        self.calls.append(script)
        if "return sound volume" in script:
            return str(self.volume)
        if "player state" in script:
            return "playing|Weightless|Marconi Union|https://i.scdn.co/x|spotify:track:1"
        return ""


class MusicTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = FakeSpotify()
        self.clock = [1_000_000.0]
        self.m = sm.Music(Path(self.tmp.name), runner=self.fake, now=lambda: self.clock[0])
        self._installed, self._running = sm.Music.installed, sm.Music.running
        sm.Music.installed = staticmethod(lambda: True)
        sm.Music.running = staticmethod(lambda: True)

    def tearDown(self):
        sm.Music.installed, sm.Music.running = self._installed, self._running
        self.tmp.cleanup()

    def test_off_by_default_never_touches_spotify(self):
        self.m.on_timer("start")
        self.assertEqual(self.fake.calls, [])
        self.assertIsNone(self.m.now_playing())

    def test_links_become_uris(self):
        self.assertEqual(sm.to_uri("https://open.spotify.com/playlist/37i9dQZF1DWZeKCadgRdKQ?si=abc"),
                         "spotify:playlist:37i9dQZF1DWZeKCadgRdKQ")
        self.assertEqual(sm.to_uri("spotify:album:1A2b3C"), "spotify:album:1A2b3C")
        with self.assertRaises(ValueError):
            sm.to_uri("not a link")

    def test_start_plays_focus_playlist_resume_resumes(self):
        self.m.update(enabled=True, focus_uri="https://open.spotify.com/playlist/ABC123", volume=40)
        self.m.on_timer("start")
        self.assertIn('play track "spotify:playlist:ABC123"', self.fake.calls[-1])
        self.assertIn("set sound volume to 40", self.fake.calls[-1])
        self.m.on_timer("pause")
        self.assertIn("pause", self.fake.calls[-1])
        self.m.on_timer("start", resumed=True)
        self.assertIn("play\n", self.fake.calls[-1])
        self.assertNotIn("play track", self.fake.calls[-1])

    def test_break_modes(self):
        self.m.update(enabled=True)
        self.m.on_timer("start", mode="break")
        self.assertIn("pause", self.fake.calls[-1])
        self.m.update(break_mode="playlist")
        self.m.on_timer("start", mode="break")
        self.assertIn("play track", self.fake.calls[-1])

    def test_finish_fades_then_pauses_and_restores_volume(self):
        self.m.update(enabled=True)
        self.m.fade_out(0.05)
        time.sleep(0.4)
        vols = [c for c in self.fake.calls if "set sound volume to" in c and "pause" not in c]
        self.assertGreaterEqual(len(vols), 10)
        self.assertIn("set sound volume to 0", vols[-1])
        self.assertIn("pause", self.fake.calls[-1])
        self.assertIn("set sound volume to 60", self.fake.calls[-1])

    def test_permission_error_message(self):
        def boom(script, timeout=6.0):
            raise RuntimeError("execution error: Not authorised to send Apple events to Spotify. (-1743)")
        m = sm.Music(Path(self.tmp.name), runner=boom)
        m.update(enabled=True)
        self.assertIn("Automation", m.on_timer("start"))

    def test_now_playing(self):
        self.m.update(enabled=True)
        np = self.m.now_playing()
        self.assertEqual(np["name"], "Weightless")
        self.assertEqual(np["artist"], "Marconi Union")

    def test_controls_only_on_click(self):
        self.m.update(enabled=True)
        np = self.m.control("next")
        self.assertIn("next track", self.fake.calls[0])
        self.assertEqual(np["name"], "Weightless")
        with self.assertRaises(ValueError):
            self.m.control("louder")

    def test_settings_validation(self):
        with self.assertRaises(ValueError):
            self.m.update(nope=1)
        with self.assertRaises(ValueError):
            self.m.update(break_mode="loud")
        self.assertEqual(self.m.update(volume=500)["volume"], 100)

    def _session(self, music, completed):
        self.m.update(enabled=music)
        self.m.log("start", "focus", music)
        self.clock[0] += 60
        self.m.log("finish" if completed else "stop", "focus", music)
        self.clock[0] += 60

    def test_insights_music_vs_silence(self):
        for _ in range(5):
            self._session(True, True)
        for i in range(5):
            self._session(False, i == 0)
        ins = self.m.insights()
        self.assertEqual(ins["music"], {"with": 1.0, "without": 0.2})
        self.assertIn("with music", ins["message"])

    def test_insights_suggest_shorter_or_longer(self):
        for _ in range(6):
            self._session(False, False)
        self.assertEqual(self.m.insights(25)["suggested_focus"], 15)
        for _ in range(8):
            self._session(False, True)
        self.assertEqual(self.m.insights(25)["suggested_focus"], 35)

    def test_breaks_not_logged(self):
        self.m.log("start", "break", False)
        self.assertEqual(self.m.sessions(), [])


if __name__ == "__main__":
    unittest.main()
