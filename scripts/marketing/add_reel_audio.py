"""Adds narration, original music and tap sounds to the silent demo reel.

Usage: python scripts/marketing/add_reel_audio.py <frames folder> [kokoro model folder] [silent video]
   or: python scripts/marketing/add_reel_audio.py <frames folder> --voice elevenlabs --voice-id ID --cache-dir DIR
Needs scipy, Pillow and ffmpeg. Without a voice it makes a music-only version.
Kokoro needs kokoro-onnx plus kokoro-v1.0.onnx and voices-v1.0.bin.
ElevenLabs needs a key in ELEVENLABS_API_KEY or in --elevenlabs-key-file. Run with --help for every option.
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import urllib.error
import urllib.request
from http.client import HTTPException
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, resample_poly, sosfilt

from make_demo_reel import FPS, HOOK_SECONDS, OUTRO_SECONDS, ROOT

RATE, VOICE, SPEED = 48000, "af_heart", 1.0
TARGET_BEAT = 0.55
KEY_VARIABLE = "ELEVENLABS_API_KEY"
ELEVENLABS_URL = "https://api.elevenlabs.io/v1/text-to-speech"
ELEVENLABS_MODEL, ELEVENLABS_RATE = "eleven_multilingual_v2", 24000
SCRIPT = [
    ("hook", 0.03, "Bench stuck for five weeks?"),
    ("coach", 0.25, "Ask your own training log. The coach reads your real sets, and shows you where you stalled."),
    ("approve", 0.05, "Need a fix? It drafts a second bench day."),
    ("approve", 2.4, "But nothing changes, until you approve it."),
    ("workout", 0.25, "Mid workout, it suggests your next set."),
    ("heart", 0.25, "Then shows how well you recovered."),
    ("outro", 0.05, "Rep Forge. Free, open source, and no account."),
]
# Root note in Hz and chord steps for Am, F, C and G.
CHORDS = [(55.0, (0, 3, 7)), (43.65, (0, 4, 7)), (65.41, (0, 4, 7)), (49.0, (0, 4, 7))]
noise = np.random.default_rng(7).standard_normal


def time(seconds):
    return np.arange(round(seconds * RATE)) / RATE


def band(x, cut, kind="low"):
    return sosfilt(butter(2, cut, kind, fs=RATE, output="sos"), x)


def tone(freq, t, harmonics=10):
    return sum(np.sin(2 * np.pi * freq * n * t) / n for n in range(1, harmonics + 1))


def put(track, sound, at, gain=1.0):
    start = round(at * RATE)
    sound = sound[: max(0, len(track) - start)]
    track[start : start + len(sound)] += sound * gain


def kick():
    t = time(0.32)
    return np.sin(2 * np.pi * (48 * t + 9 * (1 - np.exp(-t * 28)))) * np.exp(-t * 11)


def clap():
    t = time(0.2)
    return band(noise(len(t)), (900, 5000), "band") * np.exp(-t * 24)


def hat():
    t = time(0.06)
    return band(noise(len(t)), 7500, "high") * np.exp(-t * 75)


def click(pitch=1500, decay=70):
    t = time(0.09)
    return (np.sin(2 * np.pi * pitch * t) + 0.3 * noise(len(t))) * np.exp(-t * decay)


def chime():
    t = time(0.9)
    late = np.clip(t - 0.09, 0, None)
    return np.sin(2 * np.pi * 880 * t) * np.exp(-t * 6) + np.sin(2 * np.pi * 1318.5 * late) * np.exp(-late * 5)


def whoosh(seconds=0.5):
    t = time(seconds)
    return band(noise(len(t)), (500, 3500), "band") * np.sin(np.pi * t / seconds) ** 3


def riser(seconds):
    t = time(seconds)
    return band(noise(len(t)), 2500, "high") * (t / seconds) ** 3


def impact():
    t = time(1.4)
    return np.sin(2 * np.pi * (38 * t + 4 * (1 - np.exp(-t * 12)))) * np.exp(-t * 3)


def music(length, drop, pause, resume, end):
    """Hits on the first frame, drops with the app, and holds its breath before Approve."""
    lead = max(1, round(drop / TARGET_BEAT))
    beat = drop / lead
    drums, synth = np.zeros(round(length * RATE)), np.zeros(round(length * RATE))
    pump = np.ones(len(synth))
    for count in range(-lead, int((length - drop) / beat) + 1):
        at = drop + count * beat
        root, steps = CHORDS[count // 4 % 4]
        playing = 0 <= count and at < end - 0.1 and not pause <= at < resume
        if count % 4 == 0 or count == -lead:
            t = time(beat * (4 - count % 4))
            pad = sum(tone(root * 4 * 2 ** (s / 12) * d, t, 5) for s in steps for d in (0.997, 1.003))
            edge = np.clip(np.minimum(t, t[-1] - t) / 0.12, 0, 1)
            put(synth, band(pad, 1100) * edge, at, 0.028)
        for eighth in range(4):
            step = steps[(count * 4 + eighth) % 3]
            t = time(0.3)
            pluck = band(tone(root * 8 * 2 ** (step / 12), t, 6), 2600) * np.exp(-t * 13)
            put(synth, pluck, at + eighth * beat / 4, 0.05 if playing or count < 0 else 0.025)
        if not playing:
            continue
        put(drums, kick(), at, 0.62)
        put(drums, hat(), at + beat / 2, 0.13)
        put(drums, hat(), at + beat * 0.75, 0.06)
        if count % 2:
            put(drums, clap(), at, 0.3)
        t = time(beat)
        duck = 1 - 0.75 * np.exp(-t * 9)
        start = round(at * RATE)
        part = pump[start : start + len(t)]
        part *= duck[: len(part)]
        for half in (0, 0.5):
            t = time(beat * 0.45)
            put(synth, band(tone(root, t, 8), 420) * np.exp(-t * 4), at + half * beat, 0.2)
    put(drums, riser(drop), 0, 0.16)
    put(drums, riser(resume - pause), pause, 0.12)
    for hit in (0, drop, resume, end):
        put(drums, impact(), hit, 0.5)
    put(drums, kick(), 0, 0.62)
    put(drums, clap(), 0, 0.5)
    return drums + synth * pump


def kokoro_voice(models):
    """Returns a function that speaks one line with the local Kokoro model."""
    from kokoro_onnx import Kokoro

    kokoro = Kokoro(str(models / "kokoro-v1.0.onnx"), str(models / "voices-v1.0.bin"))
    return lambda line: kokoro.create(line, voice=VOICE, speed=SPEED, lang="en-us")


def read_key(path):
    """Reads the ElevenLabs key without ever repeating it, or the path, in an error."""
    if path is None:
        key = os.environ.get(KEY_VARIABLE, "")
    else:
        folders = path.resolve().parents
        if ROOT in folders or any((folder / ".git").exists() for folder in folders):
            raise SystemExit("The ElevenLabs key file is inside a repository. Move it out first.")
        try:
            key = path.read_text(encoding="utf-8-sig")
        except (OSError, ValueError):
            raise SystemExit("The ElevenLabs key file can't be read as UTF-8 text.") from None
    key = key.strip()
    if not key:
        raise SystemExit(f"No ElevenLabs key found. Set {KEY_VARIABLE} or use --elevenlabs-key-file.")
    if not re.fullmatch("[!-~]+", key):
        raise SystemExit("The ElevenLabs key must be one line without spaces or special characters.")
    return key


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Stops a redirect from carrying the key to another address."""

    def redirect_request(self, *_):
        return None


HTTP = urllib.request.build_opener(NoRedirect)


def request_speech(key, voice_id, model_id, line):
    """Returns 16-bit mono PCM for one line."""
    request = urllib.request.Request(
        f"{ELEVENLABS_URL}/{voice_id}?output_format=pcm_{ELEVENLABS_RATE}",
        data=json.dumps({"text": line, "model_id": model_id}).encode(),
        headers={"xi-api-key": key, "Content-Type": "application/json"},
    )
    try:
        with HTTP.open(request, timeout=60) as reply:
            pcm = reply.read()
    except urllib.error.HTTPError as error:
        raise SystemExit(
            f"ElevenLabs refused the request (HTTP {error.code}). Check the key, credits, voice id and model."
        ) from None
    except (OSError, HTTPException):
        raise SystemExit("Could not reach ElevenLabs.") from None
    if not pcm or len(pcm) % 2:
        raise SystemExit("ElevenLabs returned no usable audio.")
    return pcm


def elevenlabs_voice(key, voice_id, model_id, cache):
    """Returns a function that speaks one line, asking ElevenLabs only for lines not cached yet."""
    if not re.fullmatch("[A-Za-z0-9]+", voice_id) or voice_id == key:
        raise SystemExit("That is not a voice id. Copy the ID from the voice's menu in ElevenLabs.")
    cache.mkdir(parents=True, exist_ok=True)

    def speak(line):
        parts = json.dumps([line, voice_id, model_id, ELEVENLABS_RATE])
        saved = cache / f"{hashlib.sha256(parts.encode()).hexdigest()}.pcm"
        if not saved.exists():
            partial = saved.with_suffix(".part")
            partial.write_bytes(request_speech(key, voice_id, model_id, line))
            partial.replace(saved)
        return np.frombuffer(saved.read_bytes(), "<i2") / 32768, ELEVENLABS_RATE

    return speak


def load_script(path, starts, length):
    """Reads [scene, offset, line] entries and checks them before any speech is made."""
    try:
        script = SCRIPT if path is None else json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as error:
        raise SystemExit(f"Can't read the script {path}: {error}") from None
    if not isinstance(script, list) or not script:
        raise SystemExit("The script must be a list of [scene, offset, line] entries.")
    for number, entry in enumerate(script, 1):
        where = f"Script entry {number}"
        if not isinstance(entry, (list, tuple)) or len(entry) != 3:
            raise SystemExit(f"{where} must be [scene, offset, line].")
        scene, offset, line = entry
        if not isinstance(scene, str) or scene not in starts:
            raise SystemExit(f"{where} has the unknown scene {scene!r}. Use one of: {', '.join(starts)}.")
        if type(offset) not in (int, float) or not 0 <= offset < length - starts[scene]:
            raise SystemExit(f"{where} needs an offset in seconds, from 0 and before the video ends.")
        if not isinstance(line, str) or not line.strip():
            raise SystemExit(f"{where} has no line to say.")
    return [tuple(entry) for entry in script]


def trim(samples, line):
    loud = np.flatnonzero(np.abs(samples) > 0.01)
    if not len(loud):
        raise SystemExit(f"The voice was silent for: {line}")
    return samples[loud[0] : loud[-1] + RATE // 20]


def narration(script, speak, starts, length):
    track, free = np.zeros(round(length * RATE)), 0.0
    for scene, offset, line in script:
        samples, rate = speak(line)
        samples = trim(resample_poly(samples, RATE, rate), line)
        at = starts[scene] + offset
        finish = at + len(samples) / RATE
        print(f"{at:5.2f}-{finish:5.2f}  {line}")
        if at < free:
            raise SystemExit(f"Narration does not fit, the line before it ends at {free:.2f} s: {line}")
        if finish > length:
            raise SystemExit(f"Narration does not fit, the video ends at {length:.2f} s: {line}")
        put(track, samples, at)
        free = finish
    return track


def envelope(x):
    level = band(np.abs(x), 5)
    return np.clip(level / np.percentile(level[level > 0.005], 60), 0, 1)


def level(x, rms):
    active = x[np.abs(x) > 0.01]
    return x * rms / np.sqrt(np.mean(active**2))


def read_marks(frames, scene):
    return json.loads((frames / scene / "marks.json").read_text())


def timeline(frames, coach):
    """Returns the start of each scene and the length of the video, in seconds."""
    seconds = {n: len(list((frames / n).glob("[0-9]*.png"))) / FPS for n in ("coach", "workout", "heart")}
    starts = {"hook": 0, "coach": HOOK_SECONDS}
    starts["approve"] = HOOK_SECONDS + coach["approve"] / FPS
    starts["workout"] = HOOK_SECONDS + seconds["coach"]
    starts["heart"] = starts["workout"] + seconds["workout"]
    starts["outro"] = starts["heart"] + seconds["heart"]
    return starts, starts["outro"] + OUTRO_SECONDS


def effects(coach, workout, starts, length):
    track = np.zeros(round(length * RATE))
    for n, frame in enumerate(coach["keys"]):
        put(track, click(2100 + 170 * (n % 3), 170), starts["coach"] + frame / FPS, 0.1)
    for scene, marks in (("coach", coach), ("workout", workout)):
        for frame in marks["taps"]:
            put(track, click(), starts[scene] + frame / FPS, 0.3)
    put(track, chime(), starts["coach"] + coach["taps"][-1] / FPS + 0.08, 0.17)
    put(track, chime(), starts["workout"] + workout["taps"][-1] / FPS + 0.08, 0.12)
    for scene in ("approve", "workout", "heart", "outro"):
        put(track, whoosh(), starts[scene] - 0.22, 0.28)
    return track


def export(video, audio, out):
    wav = out.with_suffix(".wav")
    wavfile.write(wav, RATE, (np.tanh(audio) * 32767 * 0.9).astype(np.int16))
    subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-i", str(video), "-i", str(wav), "-map", "0:v", "-map", "1:a",
         "-c:v", "copy", "-af", "loudnorm=I=-14:TP=-1.5:LRA=9", "-ar", "48000", "-c:a", "aac", "-b:a", "192k",
         "-movflags", "+faststart", str(out)],
        check=True,
    )
    wav.unlink()
    print(out)


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description="Adds narration, music and tap sounds to the silent demo reel.")
    parser.add_argument("frames", type=Path, help="folder of recorded frames")
    parser.add_argument("models", type=Path, nargs="?", help="Kokoro model folder")
    parser.add_argument("silent", type=Path, nargs="?", help="silent video")
    parser.add_argument("--video", type=Path, default=ROOT / "marketing/repforge_demo_reel.mp4",
                        help="silent video, when no Kokoro folder is given")
    parser.add_argument("--voice", choices=("kokoro", "elevenlabs"), help="default: kokoro if its folder is given")
    parser.add_argument("--script", type=Path, help="JSON list of [scene, offset, line] entries")
    parser.add_argument("--voice-id", help="ElevenLabs voice id")
    parser.add_argument("--model-id", default=ELEVENLABS_MODEL, help="ElevenLabs model (default: %(default)s)")
    parser.add_argument("--elevenlabs-key-file", type=Path, help=f"key file, instead of {KEY_VARIABLE}")
    parser.add_argument("--cache-dir", type=Path, help="folder that keeps ElevenLabs audio for later renders")
    args = parser.parse_args(argv)
    args.video = args.silent or args.video
    args.voice = args.voice or ("kokoro" if args.models else None)
    if args.voice == "kokoro" and not args.models:
        parser.error("--voice kokoro needs the Kokoro model folder")
    if args.voice == "elevenlabs" and not (args.voice_id and args.cache_dir):
        parser.error("--voice elevenlabs needs --voice-id and --cache-dir")
    if args.voice == "elevenlabs" and args.models and not args.models.is_dir():
        parser.error("the second argument is the Kokoro folder; give the silent video with --video")
    if args.script and not args.voice:
        parser.error("--script needs a --voice")
    return args


def make_voice(args):
    if args.voice == "kokoro":
        return kokoro_voice(args.models)
    return elevenlabs_voice(read_key(args.elevenlabs_key_file), args.voice_id, args.model_id, args.cache_dir)


def main(argv=None):
    args = parse_args(argv)
    coach, workout = (read_marks(args.frames, scene) for scene in ("coach", "workout"))
    starts, length = timeline(args.frames, coach)
    if args.voice:
        script = load_script(args.script, starts, length)
        voice = level(narration(script, make_voice(args), starts, length), 0.16)

    approved = starts["coach"] + coach["taps"][-1] / FPS
    sounds = effects(coach, workout, starts, length)
    fade = np.clip((length - time(length)) / 1.0, 0, 1)
    bed = level(music(length, HOOK_SECONDS, approved - 1.2, approved, starts["outro"]), 0.085)
    bed *= fade[: len(bed)]

    def save(sound, name):
        export(args.video, sound, args.video.with_stem(f"{args.video.stem}_{name}"))

    save(bed + sounds, "music")
    if args.voice:
        save(voice + sounds + bed * (1 - 0.72 * envelope(voice)), "full_audio")
        save(voice + sounds, "voice_only")


if __name__ == "__main__":
    main()
