"""Builds the "Forgot what you lifted last time?" video, with voice and music.

Usage: python scripts/marketing/make_next_set_short.py youtube|play <frames folder> <output.mp4> [kokoro model folder]
youtube is vertical and ends on a question; play is landscape and ends on the app name.
Give --voice-id and --cache-dir in place of the Kokoro folder to use ElevenLabs, with its key in ELEVENLABS_API_KEY.
Frames come from the "sets" scene of demo_reel_capture.dart. Needs the packages add_reel_audio.py needs.
"""

import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import add_reel_audio as audio
from make_demo_reel import (
    FPS, HOOK_PHONE_TOP, HOOK_SECONDS, LILAC, OUTRO_SECONDS, SOFT, W, H, background, curtain, demo, ease, encode, film,
    text,
)
from make_store_assets import landscape, paste_icon, words

HOOK = ["Forgot what you", "lifted last time?"]
# Part of the screen that lists the last session, as fractions of its height.
LAST_SESSION = (0.815, 0.875)
TITLES = [
    (0, "Last time: 80 × 5", "Already on your screen"),
    (2.5, "Today: try 80 × 6", "Just one more rep"),
    (4.1, "Tap to fill it in", "No typing between sets"),
    (5.1, "Tap to log it", "Weight and reps saved"),
    (5.57, "Rest starts itself", "Put your phone down"),
    (7.7, "One more rep", "Than last time. That's progress."),
]
CAMERA = [
    (0, 2.25, 0.28, 0.86), (2.2, 2.35, 0.28, 0.86), (2.7, 1.2, 0.5, 0.25), (3.9, 1.24, 0.5, 0.25),
    (4.2, 1.2, 0.52, 0.32), (4.8, 1.2, 0.52, 0.34), (5.15, 1.15, 0.5, 0.86), (5.56, 1.15, 0.5, 0.86),
    (5.7, 1.1, 0.5, 0.42), (6.9, 1.16, 0.5, 0.42), (7.2, 1.0, 0.5, 0.8), (7.6, 1.1, 0.45, 0.78),
    (8.1, 2.1, 0.28, 0.81), (10.2, 2.25, 0.28, 0.81),
]
QUESTION_SECONDS = 4.0
SCRIPT = [
    ("hook", 0.03, "Forgot what you lifted last time?"),
    ("sets", 0.2, "It was eighty kilos, for five."),
    ("sets", 2.9, "Today, try one more."),
    ("sets", 4.68, "Tap to log it."),
    ("sets", 6.05, "Then rest."),
    ("again", 0.75, "One more rep than last time."),
]
ENDINGS = {
    "youtube": (QUESTION_SECONDS, [("outro", 0.1, "So, what was your last set? Comment it, before you forget.")]),
    "play": (OUTRO_SECONDS, [("outro", 0.1, "Rep Forge. Free on Android.")]),
}


def hook(ready):
    """Opens on the last session with its numbers blurred, so the question is real."""
    screen = Image.open(ready).convert("RGB")
    top, bottom = (round(screen.height * v) for v in LAST_SESSION)
    box = (0, top, screen.width, bottom)
    hidden = screen.crop(box).filter(ImageFilter.GaussianBlur(7))
    screen.paste(hidden.point(lambda v: v + 2 * max(0, v - 14)), box)
    keys = [(0, 1.95, 0.29, 0.86), (0.2, 2.15, 0.28, 0.86), (HOOK_SECONDS, 2.25, 0.28, 0.86)]
    for i in range(round(HOOK_SECONDS * FPS)):
        frame = film("hook", screen, keys, i / FPS, HOOK_PHONE_TOP)
        for n, line in enumerate(HOOK):
            text(frame, line, 310 + n * 135, size=128, weight=800)
        yield frame


def question():
    """Ends by asking for a comment, on the backdrop the hook opens on."""
    comment = "Bench, 80 × 6"
    for i in range(round(QUESTION_SECONDS * FPS)):
        t = i / FPS
        lit = background("hook", QUESTION_SECONDS - t)
        frame = Image.composite(lit, Image.new("RGB", (W, H), (7, 6, 13)), curtain(1080))
        text(frame, "What was", 330, t + 0.1, size=150, weight=800)
        text(frame, "your last set?", 480, t, size=150, weight=800)
        text(frame, "Comment it before you forget", 610, t - 1.4, size=54, color=LILAC, weight=500)
        ImageDraw.Draw(frame).rounded_rectangle((120, 700, 960, 830), 65, fill=(33, 31, 44), outline=(109, 40, 217), width=4)
        typed = comment[: max(0, round((t - 1.6) * 12))]
        cursor = "|" if t * 2 % 1 < 0.6 else ""
        words(frame, typed + cursor, (175, 765), 56, weight=500)
        paste_icon(frame, (250, 915), 130, ease((t - 0.3) / 0.3))
        words(frame, "RepForge", (410, 955), 72, weight=800, alpha=ease((t - 0.3) / 0.3))
        words(frame, "Free on Android", (412, 1015), 42, SOFT, 500, alpha=ease((t - 0.3) / 0.3))
        yield frame


def labelled(shot):
    for frame in shot:
        text(frame, "Demo data", 205, size=32, color=SOFT, weight=500)
        yield frame


def sound(marks, starts, length, script, speak):
    tap = [starts["sets"] + frame / FPS for frame in marks["taps"]]
    track = np.zeros(round(length * audio.RATE))
    for at in tap:
        audio.put(track, audio.click(), at, 0.3)
    audio.put(track, audio.chime(), tap[1] + 0.08, 0.15)
    audio.put(track, audio.chime(), starts["again"] + 0.75, 0.17)
    for scene in ("sets", "outro"):
        audio.put(track, audio.whoosh(), starts[scene] - 0.22, 0.28)
    voice = audio.level(audio.narration(script, speak, starts, length), 0.16)
    bed = audio.level(audio.music(length, HOOK_SECONDS, tap[2] - 0.9, tap[2], starts["outro"]), 0.085)
    fade = np.clip((length - audio.time(length)) / 1.0, 0, 1)
    return voice + track + bed * fade * (1 - 0.72 * audio.envelope(voice))


def picture(kind, frames, files, out):
    if kind == "play":
        return encode(landscape(files), out, (1920, 1080))
    shots = [hook(frames / "sets/ready.png"), demo("workout", files, TITLES, CAMERA)]
    return encode([*map(labelled, shots), question()], out)


def parse_args():
    parser = argparse.ArgumentParser(description="Builds the next-set video with voice and music.")
    parser.add_argument("kind", choices=ENDINGS)
    parser.add_argument("frames", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("models", type=Path, nargs="?", help="Kokoro model folder")
    parser.add_argument("--voice-id", help="ElevenLabs voice id")
    parser.add_argument("--model-id", default=audio.ELEVENLABS_MODEL)
    parser.add_argument("--cache-dir", type=Path, help="keeps ElevenLabs audio, so repeats cost nothing")
    parser.add_argument("--keep-picture", action="store_true", help="reuse the silent video from the last run")
    args = parser.parse_args()
    if not args.models and not (args.voice_id and args.cache_dir):
        parser.error("give a Kokoro model folder, or --voice-id and --cache-dir")
    return args


def main():
    args = parse_args()
    files, marks = sorted((args.frames / "sets").glob("[0-9]*.png")), audio.read_marks(args.frames, "sets")
    # Hold on the tapped button, so the dot is never seen over the next screen.
    logged = marks["taps"][1]
    files[logged : logged + 5] = [files[logged - 1]] * 5
    starts = {"hook": 0, "sets": HOOK_SECONDS, "again": HOOK_SECONDS + marks["again"] / FPS}
    starts["outro"] = HOOK_SECONDS + len(files) / FPS
    seconds, ending = ENDINGS[args.kind]
    if args.models:
        speak = audio.kokoro_voice(args.models)
    else:
        speak = audio.elevenlabs_voice(audio.read_key(None), args.voice_id, args.model_id, args.cache_dir)
    mix = sound(marks, starts, starts["outro"] + seconds, SCRIPT + ending, speak)
    silent = args.out.with_name(f"next_set_{args.kind}_silent.mp4")
    if not (args.keep_picture and silent.exists()):
        picture(args.kind, args.frames, files, silent)
    audio.export(silent, mix, args.out)


if __name__ == "__main__":
    main()
