"""Tests for add_reel_audio.py. Run: python -m unittest discover -s scripts/marketing"""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
import urllib.error
import urllib.request
from email.message import Message
from pathlib import Path
from unittest import mock

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import add_reel_audio as audio

KEY = "not-a-real-key"
VOICE_ID = "FakeVoice123"
MODEL = "eleven_multilingual_v2"
STARTS = {"hook": 0, "coach": 1.6, "approve": 7.8, "workout": 15.7, "heart": 19.9, "outro": 23.9}
LENGTH = 26.9
PCM = (np.sin(np.arange(24000) / 10) * 16000).astype("<i2").tobytes()


class FakeHTTP:
    """Stands in for the URL opener and records each request."""

    def __init__(self, body=PCM, error=None):
        self.body, self.error, self.requests = body, error, []

    def open(self, request, timeout):
        self.requests.append(request)
        if self.error:
            raise self.error
        return io.BytesIO(self.body)


class TempFolderTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def file(self, name, content, encoding="utf-8"):
        path = self.folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding=encoding)
        return path

    def frames(self, **counts):
        for scene, count in counts.items():
            for n in range(count):
                self.file(f"frames/{scene}/{n:04}.png", "")
        return self.folder / "frames"

    def fails(self, call, *args, **kwargs):
        """Returns everything a user would see from a failing call."""
        shown = io.StringIO()
        with contextlib.redirect_stdout(shown), contextlib.redirect_stderr(shown):
            with self.assertRaises(SystemExit) as caught:
                call(*args, **kwargs)
        self.assertNotIn(caught.exception.code, (None, 0))
        self.assertNotIn(KEY, shown.getvalue() + str(caught.exception))
        return shown.getvalue() + str(caught.exception)


class KeyTest(TempFolderTest):
    def key(self, path=None, env=None):
        with mock.patch.dict(os.environ, {"ELEVENLABS_API_KEY": env} if env else {}, clear=True):
            return audio.read_key(path)

    def test_reads_environment(self):
        self.assertEqual(self.key(env=KEY), KEY)

    def test_reads_file_before_environment(self):
        self.assertEqual(self.key(self.file("key", KEY + "\n", "utf-8-sig"), env="sk_other"), KEY)

    def test_missing_key(self):
        self.assertIn("ELEVENLABS_API_KEY", self.fails(self.key))

    def test_refuses_file_inside_this_repository(self):
        self.assertIn("inside a repository", self.fails(self.key, audio.ROOT / "key.txt"))

    def test_refuses_file_inside_any_checkout(self):
        (self.folder / ".git").mkdir()
        path = self.file("deep/key.txt", KEY)
        self.assertIn("inside a repository", self.fails(self.key, path, env=KEY))

    def test_bad_keys_are_not_shown(self):
        for bad in (KEY + "\nsecond", KEY + " x", KEY + "\u00e9"):
            with self.subTest(bad=bad):
                self.fails(self.key, self.file("key", bad))

    def test_key_given_as_a_path_is_not_shown(self):
        self.fails(self.key, Path(KEY))

    def test_unreadable_encoding(self):
        self.fails(self.key, self.file("key", KEY, "utf-16"))


class ElevenLabsTest(TempFolderTest):
    def speak(self, http, line="Hello.", voice_id=VOICE_ID, model=MODEL):
        with mock.patch.object(audio, "HTTP", http):
            return audio.elevenlabs_voice(KEY, voice_id, model, self.folder / "cache")(line)

    def test_request(self):
        http = FakeHTTP()
        self.speak(http)
        request = http.requests[0]
        self.assertEqual(
            request.full_url, f"https://api.elevenlabs.io/v1/text-to-speech/{VOICE_ID}?output_format=pcm_24000"
        )
        self.assertEqual(request.get_method(), "POST")
        self.assertEqual(request.get_header("Xi-api-key"), KEY)
        self.assertEqual(json.loads(request.data), {"text": "Hello.", "model_id": MODEL})

    def test_decodes_pcm(self):
        samples, rate = self.speak(FakeHTTP(np.array([0, 16384, -32768], "<i2").tobytes()))
        self.assertEqual(rate, 24000)
        np.testing.assert_allclose(samples, [0, 0.5, -1])

    def test_repeat_uses_cache(self):
        http = FakeHTTP()
        first, second = self.speak(http)[0], self.speak(http)[0]
        self.assertEqual(len(http.requests), 1)
        np.testing.assert_array_equal(first, second)

    def test_cache_depends_on_text_voice_and_model(self):
        http = FakeHTTP()
        for change in ({}, {"line": "Bye."}, {"voice_id": "Other"}, {"model": "eleven_v3"}):
            self.speak(http, **change)
        self.assertEqual(len(http.requests), 4)

    def test_cache_never_holds_the_key(self):
        self.speak(FakeHTTP())
        files = list((self.folder / "cache").iterdir())
        self.assertEqual(len(files), 1)
        self.assertNotIn(KEY, files[0].name)
        self.assertNotIn(KEY.encode(), files[0].read_bytes())

    def test_errors_hide_the_key_and_are_not_cached(self):
        denied = urllib.error.HTTPError("https://x", 401, KEY, Message(), io.BytesIO(KEY.encode()))
        for http, expected in (
            (FakeHTTP(error=denied), "401"),
            (FakeHTTP(error=urllib.error.URLError(KEY)), "reach"),
            (FakeHTTP(error=TimeoutError(KEY)), "reach"),
            (FakeHTTP(b""), "no usable audio"),
            (FakeHTTP(b"abc"), "no usable audio"),
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, self.fails(self.speak, http))
                self.assertEqual(list((self.folder / "cache").iterdir()), [])

    def test_voice_id_cannot_change_the_url_or_carry_a_key(self):
        for bad in (KEY, "../voices", "a?b", ""):
            http = FakeHTTP()
            with self.subTest(bad=bad):
                self.assertIn("voice id", self.fails(self.speak, http, voice_id=bad))
                self.assertEqual(http.requests, [])

    def test_redirects_are_refused(self):
        seen = []

        class Redirecting(urllib.request.HTTPSHandler):
            def https_open(self, request):
                seen.append(request.full_url)
                headers = Message()
                headers["Location"] = "https://elsewhere.test/"
                reply = urllib.request.addinfourl(io.BytesIO(), headers, request.full_url, 302)
                reply.msg = "Found"
                return reply

        opener = urllib.request.build_opener(audio.NoRedirect, Redirecting)
        self.assertIn("302", self.fails(self.speak, opener))
        self.assertEqual(len(seen), 1)


class ScriptTest(TempFolderTest):
    def load(self, content):
        text = content if isinstance(content, str) else json.dumps(content)
        return audio.load_script(self.file("script.json", text), STARTS, LENGTH)

    def test_defaults_to_built_in(self):
        self.assertEqual(audio.load_script(None, STARTS, LENGTH), audio.SCRIPT)

    def test_loads_file(self):
        self.assertEqual(self.load([["hook", 0, "Hi."], ["outro", 0.5, "Bye."]]),
                         [("hook", 0, "Hi."), ("outro", 0.5, "Bye.")])

    def test_unknown_scene(self):
        message = self.fails(self.load, [["intro", 0, "Hi."]])
        self.assertIn("intro", message)
        self.assertIn("hook, coach, approve, workout, heart, outro", message)

    def test_bad_shapes(self):
        for bad in ("{", {}, [], ["hook"], [["hook", 0]], [["hook", "0", "Hi."]], [["hook", True, "Hi."]],
                    [["hook", -1, "Hi."]], [["hook", 0, " "]], '[["hook", NaN, "Hi."]]', [["outro", 9, "Hi."]],
                    [[["hook"], 0, "Hi."]]):
            with self.subTest(bad=bad):
                self.assertIn("script", self.fails(self.load, bad).lower())

    def test_missing_file(self):
        self.assertIn("script", self.fails(audio.load_script, self.folder / "none.json", STARTS, LENGTH).lower())


class NarrationTest(TempFolderTest):
    def narrate(self, script, seconds=1.0, level=0.5):
        def speak(line):
            return np.full(round(24000 * seconds), level), 24000

        with contextlib.redirect_stdout(io.StringIO()):
            return audio.narration(script, speak, STARTS, LENGTH)

    def test_places_lines(self):
        track = self.narrate([("coach", 0.5, "Hi.")])
        first = np.flatnonzero(np.abs(track) > 0.1)[0] / audio.RATE
        self.assertAlmostEqual(first, 2.1, places=2)
        self.assertEqual(len(track), round(LENGTH * audio.RATE))

    def test_overlap(self):
        message = self.fails(self.narrate, [("hook", 0, "One."), ("hook", 0.5, "Two.")])
        self.assertIn("does not fit", message)
        self.assertIn("Two.", message)

    def test_runs_past_the_end(self):
        self.assertIn("does not fit", self.fails(self.narrate, [("outro", 2.5, "Late.")]))

    def test_silent_line(self):
        self.assertIn("silent", self.fails(self.narrate, [("hook", 0, "Hm.")], level=0.0))


    def test_built_in_lines_fit_the_recorded_scenes(self):
        """Uses the line lengths measured with Kokoro and the recorded frame counts."""
        seconds = dict(zip((line for _, _, line in audio.SCRIPT), (1.49, 4.66, 2.29, 2.33, 2.14, 1.74, 2.77)))
        frames = self.frames(coach=421, workout=122, heart=120)
        with mock.patch.multiple(audio, HOOK_SECONDS=1.6, OUTRO_SECONDS=3.0):
            starts, length = audio.timeline(frames, {"approve": 187})
        self.assertAlmostEqual(length, 26.70, places=2)
        script = audio.load_script(None, starts, length)
        with contextlib.redirect_stdout(io.StringIO()):
            audio.narration(script, lambda line: (np.ones(round(24000 * seconds[line])), 24000), starts, length)
        self.assertLessEqual(audio.SCRIPT[0][1] + seconds[audio.SCRIPT[0][2]], 1.6)


class MusicTest(unittest.TestCase):
    def loudness(self, track, start, seconds):
        part = track[round(start * audio.RATE) : round((start + seconds) * audio.RATE)]
        return np.sqrt(np.mean(part**2))

    def test_hits_at_once_and_drops_with_the_app(self):
        for drop in (1.6, 2.4):
            with self.subTest(drop=drop):
                track = audio.music(12, drop, 7, 8, 10)
                opening = self.loudness(track, 0, 0.15)
                self.assertGreater(opening, 1.5 * self.loudness(track, drop / 2, 0.15))
                self.assertGreater(opening, 0.7 * self.loudness(track, drop, 0.15))
                self.assertGreater(self.loudness(track, drop, 2), 1.3 * self.loudness(track, 0.3, drop - 0.3))


class CommandLineTest(TempFolderTest):
    def test_positional_arguments_still_work(self):
        args = audio.parse_args(["frames", "models", "silent.mp4"])
        self.assertEqual((args.frames, args.models, args.video, args.voice),
                         (Path("frames"), Path("models"), Path("silent.mp4"), "kokoro"))

    def test_frames_alone_means_music_only(self):
        self.assertIsNone(audio.parse_args(["frames"]).voice)

    def test_video_flag(self):
        self.assertEqual(audio.parse_args(["frames", "--video", "a.mp4"]).video, Path("a.mp4"))

    def test_incomplete_choices(self):
        for extra, expected in (
            (["--voice", "kokoro"], "model folder"),
            (["--voice", "elevenlabs", "--cache-dir", "c"], "--voice-id"),
            (["--voice", "elevenlabs", "--voice-id", "v"], "--cache-dir"),
            (["--script", "s.json"], "--voice"),
            (["silent.mp4", "--voice", "elevenlabs", "--voice-id", "v", "--cache-dir", "c"], "--video"),
        ):
            with self.subTest(extra=extra):
                self.assertIn(expected, self.fails(audio.parse_args, ["frames", *extra]))

    def test_elevenlabs_end_to_end(self):
        """Runs main with fake frames, a fake HTTP layer and no ffmpeg."""
        frames = self.frames(coach=150, workout=150, heart=150)
        self.file("frames/coach/marks.json", json.dumps({"taps": [40, 120], "keys": [10], "approve": 60}))
        self.file("frames/workout/marks.json", json.dumps({"taps": [40], "keys": []}))
        script = self.file("script.json", json.dumps([["hook", 0.03, "Hi."], ["outro", 0.2, "Bye."]]))
        key, silent, http = self.file("key", KEY), self.folder / "silent.mp4", FakeHTTP()
        shown = io.StringIO()
        with mock.patch.object(audio, "HTTP", http), mock.patch.object(audio, "export") as export, \
                contextlib.redirect_stdout(shown):
            audio.main([str(frames), "--voice", "elevenlabs", "--voice-id", VOICE_ID,
                        "--elevenlabs-key-file", str(key), "--cache-dir", str(self.folder / "cache"),
                        "--script", str(script), "--video", str(silent)])
        self.assertEqual(len(http.requests), 2)
        self.assertEqual([call.args[2].name for call in export.call_args_list],
                         ["silent_music.mp4", "silent_full_audio.mp4", "silent_voice_only.mp4"])
        self.assertNotIn(KEY, shown.getvalue())


if __name__ == "__main__":
    unittest.main()
