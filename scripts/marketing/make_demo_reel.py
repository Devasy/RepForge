"""Builds the vertical demo reel from frames recorded by demo_reel_capture.dart.

Usage: python scripts/marketing/make_demo_reel.py <frames folder> [output.mp4] [--hook "Line one|Line two"]
Needs Pillow and ffmpeg.
"""

import argparse
import json
import subprocess
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

W, H, FPS = 1080, 1920, 30
HOOK_SECONDS, OUTRO_SECONDS = 1.6, 3.0
HOOK = "Bench stuck|for 5 weeks?"
VIOLET, WHITE, SOFT = (167, 139, 250), (255, 255, 255), (190, 190, 205)
LILAC, CYAN = (205, 190, 255), (34, 211, 238)
OUTRO_NOTES = ["AI coach is optional and uses your own Gemini key.", "Android app. Screens show demo data."]
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FONT = ROOT / "workout-logger/assets/fonts/Geist-Variable.ttf"
# Where the camera's focus point lands, left of centre to clear the Shorts buttons.
AIM = (505, 1000)
BEZEL, GLOW_SCALE, BLEND, FADE = 56, 8, 4, 80
PHONE_TOP, HOOK_PHONE_TOP = 430, 530
# Backdrop and props per scene, as (name, size, centre, angle, in front).
SETS = {
    "hook": ("cyan", [("plate", 400, (1020, 1790), 12, True)]),
    "coach": ("violet", [("plate", 480, (1020, 860), 12, False), ("dumbbell", 360, (50, 1820), -6, True)]),
    "approve": ("cyan", [("plate", 480, (40, 860), -12, False), ("kettlebell", 360, (1020, 1800), 8, True)]),
    "workout": ("ember", [("chalk", 900, (960, 1000), 90, False), ("dumbbell", 380, (1020, 1810), -6, True)]),
    "heart": ("violet", [("barbell", 460, (40, 900), -8, False), ("kettlebell", 360, (50, 1820), -8, True)]),
    "outro": ("cyan", [("chalk", 640, (540, 375), 0, False)]),
}


@lru_cache
def font(size, weight=700):
    face = ImageFont.truetype(str(FONT), size)
    face.set_variation_by_axes([weight])
    return face


def ease(x):
    x = min(max(x, 0), 1)
    return x * x * (3 - 2 * x)


def camera(keys, t):
    """Interpolates keys of (time, *values), easing between neighbours."""
    before = keys[0]
    for key in keys:
        if key[0] > t:
            k = ease((t - before[0]) / (key[0] - before[0]))
            return [a + (b - a) * k for a, b in zip(before[1:], key[1:])]
        before = key
    return before[1:]


@lru_cache
def stage(name):
    """The scene's backdrop with its rear props, and its front props as a layer."""
    from make_store_assets import backdrop, props

    scene, items = SETS[name]
    back, front = backdrop((W, H), f"bg_{scene}").copy(), Image.new("RGBA", (W, H), (0, 0, 0, 0))
    props(back, items, front=False)
    props(front, items, front=True)
    return back, front


def background(name, t):
    zoom = 1.02 + 0.012 * t
    w, h = W / zoom, H / zoom
    x, y = (W - w) / 2, (H - h) / 2
    return stage(name)[0].resize((W, H), Image.BILINEAR, (x, y, x + w, y + h))


@lru_cache
def curtain(top):
    """A mask that is clear above top and solid once FADE pixels below it."""
    mask = Image.new("L", (W, H), 255)
    draw = ImageDraw.Draw(mask)
    for y in range(top + FADE):
        draw.line((0, y, W, y), fill=round(255 * ease((y - top) / FADE)))
    return mask


def glow(frame, box):
    """Lights the backdrop around the phone, violet on the left and cyan on the right."""
    for color, dx in ((VIOLET, -30), (CYAN, 30)):
        halo = Image.new("L", (W // GLOW_SCALE, H // GLOW_SCALE), 0)
        shape = [(v + (dx if i % 2 == 0 else 0)) / GLOW_SCALE for i, v in enumerate(box)]
        ImageDraw.Draw(halo).rounded_rectangle(shape, 10, fill=130)
        halo = halo.filter(ImageFilter.GaussianBlur(56 / GLOW_SCALE)).resize((W, H), Image.BICUBIC)
        frame.paste(color, (0, 0, W, H), halo)


def film(name, screen, keys, t, top=PHONE_TOP):
    """One frame of a scene: backdrop, glowing phone seen by the camera, then front props."""
    from make_store_assets import handset

    zoom, u, v = camera(keys, t)
    phone = handset(screen, screen.width)
    left = u * screen.width + BEZEL - AIM[0] / zoom
    above = v * screen.height + BEZEL - AIM[1] / zoom
    view = phone.transform((W, H), Image.AFFINE, (1 / zoom, 0, left, 0, 1 / zoom, above), Image.BICUBIC)
    empty = background(name, t)
    frame = empty.copy()
    edges = (40 - left, 40 - above, phone.width - 40 - left, phone.height - 40 - above)
    glow(frame, [edge * zoom for edge in edges])
    frame.paste(view, (0, 0), view)
    frame = Image.composite(frame, empty, curtain(top))
    front = stage(name)[1]
    frame.paste(front, (0, round(6 * t)), front)
    return frame


def text(frame, line, y, t=9, size=84, color=WHITE, weight=700, width=940):
    """Draws a centred line that pops up into place, shrunk to fit the width."""
    from make_store_assets import words

    size = min(size, int(size * width / font(size, weight).getlength(line)))
    k = ease(t / 0.2)
    words(frame, line, (W / 2, y + 30 * (1 - k)), size, color, weight, "mm", k)


def demo(name, files, titles, keys):
    """One video frame per recorded frame, with titles as (start, title, note)."""
    for i, file in enumerate(files):
        t = i / FPS
        with Image.open(file) as screen:
            frame = film(name, screen.convert("RGB"), keys, t)
        start, title, note = [entry for entry in titles if entry[0] <= t][-1]
        text(frame, title, 290, t - start + 0.1, size=100, weight=800)
        text(frame, note, 385, t - start, size=46, color=LILAC, weight=500)
        yield frame


def hook(frames, lines):
    screen = Image.open(frames / "coach/answer.png").convert("RGB")
    keys = [(0, 1.0, 0.5, 0.45), (0.2, 1.16, 0.52, 0.45), (0.75, 1.18, 0.52, 0.45), (0.95, 1.29, 0.6, 0.45),
            (HOOK_SECONDS, 1.31, 0.6, 0.45)]
    for i in range(round(HOOK_SECONDS * FPS)):
        frame = film("hook", screen, keys, i / FPS, HOOK_PHONE_TOP)
        for n, line in enumerate(lines):
            text(frame, line, 300 + n * 155, size=160, weight=800)
        yield frame


def button(frame, label, y, t):
    """A violet call to action that pops in, then bumps once to draw the eye."""
    size = round(52 * (0.8 + 0.2 * ease(t / 0.2)) * (1 + 0.07 * ease(1 - abs(t - 1.1) / 0.2)))
    half = font(size).getlength(label) / 2 + 44
    if t > 0:
        ImageDraw.Draw(frame).rounded_rectangle((W / 2 - half, y - size, W / 2 + half, y + size), size, fill=(109, 40, 217))
        text(frame, label, y, size=size)


def outro(notes=OUTRO_NOTES):
    from make_store_assets import paste_icon

    for i in range(round(OUTRO_SECONDS * FPS)):
        t = i / FPS
        # Ends at the zoom the hook starts on, so the loop cuts on the same backdrop.
        lit = background("outro", OUTRO_SECONDS - t)
        frame = Image.composite(lit, ImageEnhance.Brightness(lit).enhance(0.4), curtain(1110))
        paste_icon(frame, (W // 2 - 120, 255), 240)
        text(frame, "RepForge", 665, t + 0.1, size=160, weight=800)
        text(frame, "Free and open source. No account.", 790, t - 0.15, size=52, weight=500)
        button(frame, "Link on our profile", 910, t - 0.35)
        for n, line in enumerate(notes):
            text(frame, line, 1030 + n * 48, t - 0.5, size=34, color=SOFT, weight=500, width=820)
        yield frame


def scenes(frames, hook_lines):
    def files(name):
        return sorted((frames / name).glob("[0-9]*.png"))

    coach, cut = files("coach"), json.loads((frames / "coach/marks.json").read_text())["approve"]
    yield hook(frames, hook_lines)
    yield demo(
        "coach", coach[:cut],
        [(0, "Ask your own log", "Optional AI coach, your own Gemini key"),
         (2.4, "It reads your sets", "And shows where you stalled"),
         (4.6, "One bench day a week", "There's your clue")],
        [(0, 0.95, 0.5, 0.7), (0.3, 1.05, 0.5, 0.72), (1.5, 1.08, 0.5, 0.72), (1.85, 1.05, 0.5, 0.34),
         (2.4, 1.05, 0.5, 0.36), (2.7, 1.15, 0.52, 0.45), (3.6, 1.17, 0.52, 0.45), (3.9, 1.27, 0.58, 0.44),
         (4.6, 1.28, 0.58, 0.44), (4.9, 1.2, 0.5, 0.76), (6.3, 1.24, 0.5, 0.76)],
    )
    yield demo(
        "approve", coach[cut:],
        [(0, "Ask for a fix", "A second bench day"),
         (2.1, "It drafts a plan", "Nothing is saved yet"),
         (3.8, "You approve it", "Nothing is saved until you tap"),
         (5.0, "Now it's saved", "Only after your tap"),
         (6.6, "Bench Day 2, ready", "Added to your routines")],
        [(0, 1.05, 0.5, 0.75), (1.1, 1.08, 0.5, 0.75), (1.4, 1.0, 0.5, 0.66), (2.1, 1.0, 0.5, 0.62),
         (2.4, 1.12, 0.48, 0.6), (3.8, 1.14, 0.48, 0.6), (4.1, 1.28, 0.42, 0.66), (4.9, 1.3, 0.42, 0.66),
         (5.2, 1.02, 0.5, 0.7), (6.3, 1.04, 0.5, 0.72), (6.6, 1.18, 0.52, 0.76), (7.8, 1.22, 0.52, 0.76)],
    )
    yield demo(
        "workout", files("workout"),
        [(0, "Know your next set", "Suggested from your last session"),
         (1.7, "One tap to log it", "Weight and reps filled in"),
         (2.6, "Rest starts itself", "Next exercise lined up")],
        [(0, 0.95, 0.5, 0.3), (0.3, 1.18, 0.5, 0.34), (1.6, 1.2, 0.5, 0.34), (1.9, 1.05, 0.5, 0.74),
         (2.45, 1.05, 0.5, 0.74), (2.7, 1.1, 0.5, 0.45), (4.1, 1.25, 0.5, 0.45)],
    )
    yield demo(
        "heart", files("heart"),
        [(0, "Every set, saved", "On your phone"),
         (1.4, "See your recovery", "Heart rate from Health Connect"),
         (2.7, "Pulse down, 8 of 8", "Every rest did its job")],
        [(0, 0.95, 0.5, 0.3), (0.3, 1.05, 0.5, 0.32), (1.1, 1.05, 0.5, 0.36), (1.6, 1.12, 0.5, 0.68),
         (2.7, 1.14, 0.5, 0.68), (3.0, 1.22, 0.5, 0.76), (4.0, 1.24, 0.5, 0.76)],
    )
    yield outro()


def encode(shots, out, size=(W, H)):
    out.parent.mkdir(parents=True, exist_ok=True)
    encoder = subprocess.Popen(
        ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "{}x{}".format(*size),
         "-r", str(FPS), "-i", "-", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo", "-shortest",
         "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p",
         "-c:a", "aac", "-movflags", "+faststart", str(out)],
        stdin=subprocess.PIPE,
    )
    previous = None
    for shot in shots:
        for i, frame in enumerate(shot):
            blending = previous is not None and i < BLEND - 1
            shown = Image.blend(previous, frame, ease((i + 1) / BLEND)) if blending else frame
            encoder.stdin.write(shown.tobytes())
        previous = frame
    encoder.stdin.close()
    if encoder.wait():
        raise SystemExit("ffmpeg failed")


def main():
    parser = argparse.ArgumentParser(description="Builds the vertical demo reel from recorded app frames.")
    parser.add_argument("frames", type=Path)
    parser.add_argument("out", type=Path, nargs="?", default=ROOT / "marketing/repforge_short.mp4")
    parser.add_argument("--hook", default=HOOK, help="opening words, with | between the two lines")
    args = parser.parse_args()
    lines = [line.strip() for line in args.hook.split("|") if line.strip()]
    if not 1 <= len(lines) <= 2:
        parser.error("--hook needs one or two lines")
    encode(scenes(args.frames, lines), args.out)
    print(args.out)


if __name__ == "__main__":
    main()
