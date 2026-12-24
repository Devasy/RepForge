"""Builds the Google Play screenshots, banner and icon, and draws the landscape video.

Usage: python scripts/marketing/make_store_assets.py <frames folder>
Frames come from demo_reel_capture.dart. Needs Pillow.
"""

import sys
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

from make_demo_reel import FPS, HERE, HOOK_SECONDS, OUTRO_SECONDS, ROOT, SOFT, VIOLET, WHITE, camera, ease, font

STORE = ROOT / "play-store/en-GB/images"
MARK = ROOT / "workout-logger/assets/icon/repforge_signal_foreground_v7.png"
ICON = ROOT / "fastlane/metadata/android/en-US/images/icon.png"
CYAN = (34, 211, 238)
# Screen, headline, supporting line, backdrop, tilt, and props as (name, size, centre, angle, in front).
SHOTS = [
    ("coach/answer", ["Ask why your", "bench stalled"], "Optional AI coach, with your own Gemini key", "cyan", 0,
     [("chalk", 1050, (860, 760), 0, False), ("barbell", 400, (60, 1760), -8, True)]),
    ("coach/approval", ["It plans.", "You approve."], "Nothing changes until you tap", "violet", 0,
     [("plate", 560, (985, 640), 12, False), ("kettlebell", 380, (950, 1730), 6, True)]),
    ("workout/ready", ["Know your", "next set"], "Suggested on your phone, even offline", "ember", 4,
     [("chalk", 1000, (240, 1250), 90, False), ("dumbbell", 500, (930, 1440), -6, True)]),
    ("screens/stats", ["See what you", "really trained"], "Weekly volume and muscle focus", "cyan", 0,
     [("dumbbell", 520, (110, 700), 20, False), ("plate", 400, (985, 1750), -10, True)]),
    ("heart/heart", ["Watch your", "recovery"], "Heart rate between sets, from Health Connect", "violet", -4,
     [("chalk", 900, (900, 860), 180, False), ("kettlebell", 380, (985, 1745), 8, True)]),
    ("screens/home", ["No account.", "No ads."], "Free, open source and stored on your phone", "ember", 0,
     [("barbell", 520, (1000, 700), 10, False), ("dumbbell", 380, (60, 1790), 0, True)]),
]


@lru_cache
def backdrop(size, name):
    image = Image.open(HERE / "art" / f"{name}.jpg").convert("RGB")
    scale = max(size[0] / image.width, size[1] / image.height)
    image = image.resize((round(image.width * scale) + 1, round(image.height * scale) + 1), Image.LANCZOS)
    x, y = (image.width - size[0]) // 2, (image.height - size[1]) // 2
    return image.crop((x, y, x + size[0], y + size[1]))


def paste_phone(canvas, screen, box, width, focus, radius=58):
    """Shows part of the screen inside box (left, top, bottom), cut off by the canvas edge."""
    left, top, bottom = box
    height = round(width * screen.height / screen.width)
    y = top - round(max(0, height - (bottom - top)) * focus)
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    shape = Image.new("L", (width, height), 0)
    ImageDraw.Draw(shape).rounded_rectangle((0, 0, width - 1, height - 1), radius, fill=255)
    layer.paste(screen.resize((width, height), Image.LANCZOS), (left, y), shape)
    ImageDraw.Draw(layer).rounded_rectangle(
        (left - 5, y - 5, left + width + 4, y + height + 4), radius + 5, outline=(84, 78, 106, 255), width=6
    )
    canvas.paste(layer.convert("RGB"), (0, 0), layer.getchannel("A"))


def words(canvas, line, at, size, color=WHITE, weight=700, anchor="lm", alpha=1.0):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).text(at, line, font=font(size, weight), fill=(*color, round(255 * alpha)), anchor=anchor)
    canvas.paste(layer, (0, 0), layer)


def paste_icon(canvas, at, size, alpha=1.0):
    icon = Image.open(ICON).convert("RGB").resize((size, size), Image.LANCZOS)
    mask = Image.new("L", icon.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), size * 0.23, fill=round(255 * alpha))
    canvas.paste(icon, at, mask)


def handset(screen, width):
    """The whole screen inside a dark metal phone frame, with a transparent margin."""
    height, rim, pad = round(width * screen.height / screen.width), 16, 40
    size = (width + 2 * (rim + pad), height + 2 * (rim + pad))
    phone = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(phone)
    box = (pad, pad, size[0] - pad - 1, size[1] - pad - 1)
    draw.rounded_rectangle(box, 84, fill=(12, 11, 18, 255), outline=(126, 118, 156, 255), width=4)
    shape = Image.new("L", (width, height), 0)
    ImageDraw.Draw(shape).rounded_rectangle((0, 0, width - 1, height - 1), 68, fill=255)
    phone.paste(screen.resize((width, height), Image.LANCZOS), (pad + rim, pad + rim), shape)
    draw.ellipse((size[0] // 2 - 13, pad + 38, size[0] // 2 + 13, pad + 64), fill=(0, 0, 0, 255), outline=(38, 36, 50, 255))
    return phone


def stamp(canvas, sprite, centre, angle, glow=None, shadow=0.75):
    """Pastes a rotated sprite over a blurred glow or drop shadow of its own outline."""
    sprite = sprite.rotate(angle, Image.BICUBIC, expand=True)
    at = (round(centre[0] - sprite.width / 2), round(centre[1] - sprite.height / 2))
    outline = Image.new("L", canvas.size, 0)
    outline.paste(sprite.getchannel("A"), at)
    if glow:
        for color, dx in ((VIOLET, -26), (CYAN, 26)):
            halo = ImageChops.offset(outline, dx, 0).filter(ImageFilter.GaussianBlur(60)).point(lambda a: a * glow)
            canvas.paste(Image.new("RGB", canvas.size, color), (0, 0), halo)
    if shadow:
        dark = ImageChops.offset(outline, 0, 26).filter(ImageFilter.GaussianBlur(30)).point(lambda a: a * shadow)
        canvas.paste((0, 0, 0), (0, 0, *canvas.size), dark)
    canvas.paste(sprite, at, sprite)


def props(canvas, items, front):
    for name, size, centre, angle, in_front in items:
        if in_front == front:
            sprite = Image.open(HERE / "art" / f"prop_{name}.png").convert("RGBA").resize((size, size), Image.LANCZOS)
            stamp(canvas, sprite, centre, angle, shadow=0 if name == "chalk" else 0.8)


def screenshot(frames, number, name, title, note, scene, tilt, items):
    canvas = backdrop((1080, 1920), f"bg_{scene}").copy()
    props(canvas, items, front=False)
    phone = handset(Image.open(frames / f"{name}.png").convert("RGB"), 700)
    stamp(canvas, phone, (540, 430 + phone.height / 2 - 40), tilt, glow=0.5)
    props(canvas, items, front=True)
    for i, line in enumerate(title):
        words(canvas, line, (540, 125 + i * 122), 122, weight=800, anchor="mm")
    words(canvas, note, (540, 352), 42, (205, 190, 255), 500, "mm")
    path = STORE / "phoneScreenshots" / f"{number}_{name.split('/')[1]}.png"
    canvas.save(path)
    return path


def banner(frames):
    canvas = backdrop((1024, 500), "bg_banner").copy()
    paste_icon(canvas, (56, 80), 88)
    words(canvas, "RepForge", (164, 124), 66, weight=800)
    words(canvas, "Know why you stalled.", (56, 246), 46)
    words(canvas, "Know your next set.", (56, 304), 46)
    words(canvas, "Free, open-source workout log", (56, 386), 28, (205, 190, 255), 500)
    path = STORE / "featureGraphic.png"
    canvas.save(path)
    return path


def store_icon():
    """The app's own launcher mark, larger and lit from behind, on the launcher's background colour."""
    mark = Image.open(MARK).convert("RGBA")
    mark = mark.crop(mark.getchannel("A").getbbox())
    mark = mark.resize((408, round(408 * mark.height / mark.width)), Image.LANCZOS)
    canvas = Image.new("RGB", (512, 512), (7, 7, 10))
    light = Image.new("L", canvas.size, 0)
    ImageDraw.Draw(light).ellipse((76, 76, 436, 436), fill=120)
    canvas.paste((91, 33, 182), (0, 0, 512, 512), light.filter(ImageFilter.GaussianBlur(80)))
    stamp(canvas, mark, (256, 256), 0, shadow=0.6)
    path = STORE / "icon.png"
    canvas.convert("RGBA").save(path)
    return path


def images(frames):
    (STORE / "phoneScreenshots").mkdir(parents=True, exist_ok=True)
    paths = [screenshot(frames, i + 1, *shot) for i, shot in enumerate(SHOTS)]
    return [*paths, banner(frames), store_icon()]


def card(name, seconds, draw):
    for i in range(round(seconds * FPS)):
        frame = backdrop((1920, 1080), "bg_banner").copy()
        draw(frame, i / FPS)
        yield frame


def demo(files, title, note, keys):
    for i, file in enumerate(files):
        t = i / FPS
        frame = backdrop((1920, 1080), "bg_banner").copy()
        zoom, focus = camera(keys, t)
        width, slide = round(600 * zoom), round(120 * (1 - ease(t / 0.45)))
        with Image.open(file) as screen:
            paste_phone(frame, screen.convert("RGB"), (1370 - width // 2 + slide, 0, 1080), width, focus, 50)
        for n, line in enumerate(title):
            k = ease((t - n * 0.12) / 0.35)
            words(frame, line, (130, 455 + n * 118 + 24 * (1 - k)), 104, alpha=k)
        words(frame, note, (134, 700), 44, VIOLET, 500, alpha=ease((t - 0.3) / 0.35))
        yield frame


def hook(frame, t):
    for n, line in enumerate(["Forgot what you", "lifted last time?"]):
        words(frame, line, (130, 420 + n * 134), 112, weight=800)
    words(frame, "Your phone remembers.", (134, 700), 52, VIOLET, 500, alpha=ease((t - 0.5) / 0.35))


def outro(frame, t):
    paste_icon(frame, (130, 180), 180, ease(t / 0.35))
    words(frame, "RepForge", (130, 480), 140, alpha=ease((t - 0.1) / 0.35))
    words(frame, "Free and open source. No account.", (136, 610), 50, SOFT, 500, alpha=ease((t - 0.3) / 0.35))
    for n, line in enumerate(["Set suggestions work offline.", "Screens show demo data."]):
        words(frame, line, (136, 720 + n * 48), 32, SOFT, 400, alpha=ease((t - 0.6) / 0.35))


def landscape(files):
    """The next-set story in 1920x1080, one video frame per recorded frame."""
    yield card("hook", HOOK_SECONDS, hook)
    for first, last, title, note, keys in [
        (0, 75, ["Last time:", "80 × 5"], "Already on your screen", [(0, 1.45, 1), (2.5, 1.5, 1)]),
        (75, 123, ["Today:", "try 80 × 6"], "Just one more rep", [(0, 1.4, 0.06), (1.6, 1.45, 0.06)]),
        (123, 167, ["Tap to", "log it"], "Weight and reps filled in", [(0, 1.4, 0.06), (0.4, 1.4, 0.06), (0.9, 1.3, 1)]),
        (167, 225, ["Rest starts", "itself"], "Put your phone down", [(0, 1.1, 0.35), (1.9, 1.15, 0.35)]),
        (225, len(files), ["One more", "rep"], "Than last time. That's progress.", [(0, 1.45, 1), (2.7, 1.55, 1)]),
    ]:
        yield demo(files[first:last], title, note, keys)
    yield card("outro", OUTRO_SECONDS, outro)


if __name__ == "__main__":
    for made in images(Path(sys.argv[1])):
        print(made)
