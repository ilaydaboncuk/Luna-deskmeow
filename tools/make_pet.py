#!/usr/bin/env python3
"""Turn AI-generated sprite strips into a desktop pet for macOS and Windows.

    python3 tools/make_pet.py my-pet/

my-pet/pet.json      name, id and options (see prompts/README.md)
my-pet/strips/*.png  one image per animation, frames side by side on a white background

Output (my-pet/build/):
    <Name>-desk-pet.zip   everything a person needs, no coding:
                            Windows/  double-click build.bat
                            Mac/      double-click "Install on Mac.command"
                            Previews/ a GIF of every animation
    runtime/              the raw runtime (runtime.json, behavior.json, sheets/)
    previews/             GIFs plus overview.png to compare sizes

Only seated.png and walk.png are required; every other strip is optional.
Strips are expected to face RIGHT (walk, jump, knead, hunt, stretch, loaf).
"""

import json
import os
import re
import shutil
import sys
import unicodedata
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

try:
    from scipy import ndimage
except ImportError:  # pragma: no cover
    sys.exit("make_pet.py needs scipy:  python3 -m pip install scipy pillow numpy")

REPO = Path(__file__).resolve().parent.parent
REF = 350                    # seated height in sheet pixels
W, H = 1400, 760             # working canvas
AX, AY = W // 2, 640         # working anchor (the paws)
BG = (22, 44, 80, 255)       # preview background

# Strip name -> expected frame count.
STRIPS = {
    "seated": 4, "walk": 6, "sleep": 6, "sleep-pose": 1, "loaf": 8, "stretch": 8, "yawn": 6,
    "pet": 6, "jump": 6, "held": 4, "cheek-rub": 6, "groom": 8, "knead": 6, "hunt": 4, "belly-up": 4,
}

# Heights relative to the seated pose, for strips that have no seated frame to measure.
# A sitting dog is taller than a standing one, so dogs get their own starting values.
DEFAULT_SCALE = {
    "cat": {"walk": 1.0, "jump": 1.0, "knead": 0.95, "hunt": 0.68, "belly-up": 0.71,
            "held": 1.37, "sleep-pose": 0.54},
    "dog": {"walk": 0.9, "jump": 0.9, "knead": 0.9, "hunt": 0.72, "belly-up": 0.62,
            "held": 1.3, "sleep-pose": 0.5},
}

DURATIONS = {
    "seated-idle": [2000, 100, 120, 180], "walk": [100] * 6,
    "lie-down": [200, 170, 170, 190, 210, 260], "sleeping-idle": [1100, 500, 1100, 500],
    "wake-up": [220, 190, 170, 160, 150, 150], "seated-to-loaf": [150, 170, 180, 190, 200, 260],
    "loaf-to-seated": [200, 180, 170, 160, 150, 150], "loaf-idle": [3000, 180, 2200, 220],
    "stretch": [100, 180, 220, 250, 800, 650, 300, 150], "yawn": [400, 220, 240, 650, 280, 500],
    "pet-reaction": [120, 450, 300, 700, 600, 200], "jump": [120, 100, 140, 140, 100, 120],
    "held": [260, 220, 260, 220], "cheek-rub": [150, 260, 600, 600, 300, 200],
    "groom": [200, 260, 380, 380, 420, 420, 260, 200], "knead": [220, 160] * 3, "hunt": [160] * 4,
    "belly-up": [300] * 4, "slow-blink": [200, 350, 1100, 400, 600],
    "roll-onto-back": [150, 150, 160, 170, 200], "roll-off-back": [200, 170, 160, 150, 150],
}
LOOPS = {"seated-idle", "walk-right", "walk-left", "sleeping-idle", "loaf-idle"}


# ------------------------------------------------------------------ image helpers

def alpha(img):
    return np.asarray(img)[:, :, 3]


def bbox(img):
    a = alpha(img)
    ys, xs = np.where(a > 0)
    if len(xs) == 0:
        return None
    return xs.min(), ys.min(), xs.max() + 1, ys.max() + 1


def crisp(img):
    a = np.asarray(img).copy()
    a[:, :, 3] = np.where(a[:, :, 3] >= 128, 255, 0)
    return Image.fromarray(a)


def scaled(img, s):
    return crisp(img.resize((max(1, round(img.width * s)), max(1, round(img.height * s))), Image.LANCZOS))


def blank():
    return Image.new("RGBA", (W, H), (0, 0, 0, 0))


def put(img, left, top):
    frame = blank()
    frame.alpha_composite(img, (int(round(left)), int(round(top))))
    return frame


def remove_background(path):
    """Plain background -> transparent. The background colour is read from the image border, so a
    white pet can be drawn on green (or any flat colour) and keep its white fur."""
    a = np.asarray(Image.open(path).convert("RGB")).astype(int)
    border = np.concatenate([a[0], a[-1], a[:, 0], a[:, -1]])
    bg = np.median(border, axis=0)
    distance = np.abs(a - bg).max(axis=2)
    near = distance <= 17
    labels, _ = ndimage.label(near)
    edge = set(np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))) - {0}
    keep = ~np.isin(labels, list(edge))
    # Trim the thin halo the background colour leaves on the outline (common in JPG files).
    for _ in range(2):
        edge_px = keep & ndimage.binary_dilation(~keep) & (distance <= 70)
        keep &= ~edge_px
    # Enclosed patches of the background colour (between legs, under the tail) are background too.
    holes, count = ndimage.label((distance <= 11) & keep)
    if count:
        sizes = ndimage.sum(np.ones_like(holes), holes, range(1, count + 1))
        for index, size in enumerate(sizes, 1):
            if size > 25:
                keep[holes == index] = False
    return a, keep


def split(path, count):
    """Cut a strip into `count` frames. Returns [(tight RGBA crop, left x, bottom y)]."""
    a, keep = remove_background(path)
    labels, n = ndimage.label(keep)
    if n == 0:
        raise SystemExit(f"{path.name}: no drawing found on a plain background")
    sizes = ndimage.sum(keep, labels, range(1, n + 1))
    order = list(np.argsort(sizes)[::-1] + 1)
    chosen = order[:count]
    if len(chosen) < count or sizes[chosen[-1] - 1] < 0.25 * sizes[chosen[0] - 1]:
        raise SystemExit(
            f"{path.name}: expected {count} separate frames but found {sum(sizes > 0.25 * sizes.max())}. "
            "Regenerate it with more empty space between the frames, or check the frame count.")
    out = []
    for label in sorted(chosen, key=lambda k: ndimage.center_of_mass(labels == k)[1]):
        mask = labels == label
        ys, xs = np.where(mask)
        x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
        rgba = np.dstack([a[y0:y1, x0:x1], np.where(mask[y0:y1, x0:x1], 255, 0)]).astype(np.uint8)
        out.append((Image.fromarray(rgba), x0, y1))
    return out


def lock(frames, keep):
    """Copy the `keep` region of frame 0 into every frame, so the AI's redrawn fur stops flickering."""
    mask = Image.fromarray((keep * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(8))
    body = Image.fromarray((alpha(frames[0]) > 0).astype(np.uint8) * 255)
    mask = Image.composite(mask, Image.new("L", mask.size, 0), body)
    out = [frames[0]]
    for frame in frames[1:]:
        frame = frame.copy()
        frame.paste(frames[0], (0, 0), mask)
        out.append(frame)
    return out


# ------------------------------------------------------------------ the builder

class Pet:
    def __init__(self, folder):
        self.folder = Path(folder)
        self.strips = self.folder / "strips"
        self.config = json.loads((self.folder / "pet.json").read_text()) if (self.folder / "pet.json").exists() else {}
        self.species = "dog" if str(self.config.get("species", "cat")).lower() == "dog" else "cat"
        self.scale = dict(DEFAULT_SCALE[self.species], **self.config.get("scale", {}))
        self.clips = {}       # name -> list of working-canvas frames
        self.notes = []

    def find(self, name):
        """strips/walk.png, Walk.JPG, walk.webp ... any common image format, any letter case."""
        if not self.strips.is_dir():
            return None
        for path in sorted(self.strips.iterdir()):
            if path.stem.lower().strip() == name and path.suffix.lower() in (".png", ".jpg", ".jpeg", ".webp"):
                return path
        return None

    def has(self, name):
        return self.find(name) is not None

    def load(self, name):
        return split(self.find(name), STRIPS[name])

    # ---- seated family: same pose, only the head changes ----------------------------

    def seated_like(self, name, lock_bottom=0.5, low_band=0.45):
        parts = self.load(name)
        h0 = parts[0][0].height
        band = int(h0 * low_band)
        lowers = []
        for img, _, _ in parts:
            low = alpha(img)[img.height - band:]
            xs = np.where(low.any(axis=0))[0]
            lowers.append((xs.min(), xs.max()))
        width0 = lowers[0][1] - lowers[0][0]
        if name == "seated":
            s = REF / h0
            self.seat_low = None
        else:
            s = self.seat_lower_width / width0
        frames = []
        for (img, _, _), (lx0, _) in zip(parts, lowers):
            g = scaled(img, s)
            left = (self.seat_lower_left if name != "seated" else AX - width0 * s / 2) - lx0 * s
            frames.append(put(g, left, AY - g.height))
        keep = np.zeros((H, W), bool)
        keep[AY - int(h0 * s * lock_bottom):, :] = True
        frames = lock(frames, keep)
        if name == "seated":
            self.seat_lower_left = AX - width0 * s / 2
            self.seat_lower_width = width0 * s
        return frames

    # ---- strips that start from the seated pose (sleep, loaf, stretch) ---------------

    def from_seated(self, name):
        parts = self.load(name)
        s = REF / parts[0][0].height
        cell = Image.open(self.find(name)).width / len(parts)
        c0 = parts[0][1] + parts[0][0].width / 2
        seat_box = bbox(self.seated)
        seat_cx = (seat_box[0] + seat_box[2]) / 2
        frames = []
        for i, (img, x0, _) in enumerate(parts):
            g = scaled(img, s)
            rel = (x0 + img.width / 2 - i * cell) - c0
            frames.append(put(g, seat_cx + rel * s - g.width / 2, AY - g.height))
        frames[0] = self.seated
        return frames

    # ---- side views without a seated frame ---------------------------------------

    def side(self, name, ratio_of, lock_fn=None, airborne=False):
        parts = self.load(name)
        heights = [img.height for img, _, _ in parts]
        ref_h = heights[ratio_of] if ratio_of is not None else float(np.median(heights))
        s = REF * self.scale.get(name, 1.0) / ref_h
        ground = max(bottom for _, _, bottom in parts)
        frames = []
        for img, x0, bottom in parts:
            g = scaled(img, s)
            if airborne and ground - bottom > 0.03 * ref_h:
                # In the air: keep the body centred on the standing pose; the app draws the arc.
                top = AY - ref_h * s / 2 - g.height / 2
            else:
                top = AY - g.height
            frames.append(put(g, AX - g.width / 2, top))
        if name == "walk":
            frames = self.align_heads(frames)
        if lock_fn is not None:
            box = bbox(frames[0])
            keep = lock_fn(*box)
            frames = lock(frames, keep)
        return frames

    @staticmethod
    def align_heads(frames):
        """Walk cycles: keep the head steady, so the body does not drift between frames."""
        ref = np.asarray(frames[0]).astype(int)
        box = bbox(frames[0])
        x0, y0, x1, y1 = box
        hx0 = x0 + int((x1 - x0) * 0.65)
        hy1 = y0 + int((y1 - y0) * 0.4)
        out = [frames[0]]
        for frame in frames[1:]:
            a = np.asarray(frame).astype(int)
            best = (1e18, 0)
            for dx in range(-30, 31):
                shifted = np.roll(a, dx, axis=1)
                d = np.abs(shifted[y0:hy1, hx0:x1, 3] - ref[y0:hy1, hx0:x1, 3]).sum()
                if d < best[0]:
                    best = (d, dx)
            out.append(Image.fromarray(np.roll(np.asarray(frame), best[1], axis=1)))
        return out

    # ---- build everything -----------------------------------------------------

    def build(self):
        if not self.has("seated") or not self.has("walk"):
            found = sorted(p.name for p in self.strips.iterdir()) if self.strips.is_dir() else []
            raise SystemExit("Two pictures are required: strips/seated.png and strips/walk.png "
                             f"(found: {', '.join(found) or 'nothing'}).")
        c = self.clips

        seated = self.seated_like("seated", lock_bottom=0.55)
        self.seated = seated[0]
        c["seated-idle"] = seated
        c["slow-blink"] = [seated[0], seated[1], seated[2], seated[3], seated[0]]

        walk = self.side("walk", None)
        c["walk-right"] = walk
        c["walk-left"] = [f.transpose(Image.FLIP_LEFT_RIGHT) for f in walk]

        for name, clip, cut in (("pet", "pet-reaction", 0.5), ("yawn", "yawn", 0.5),
                                ("cheek-rub", "cheek-rub", 0.5), ("groom", "groom", 0.22)):
            if self.has(name):
                frames = self.seated_like(name, lock_bottom=cut)
                c[clip] = [self.seated] + frames[1:-1] + [self.seated]

        if self.has("sleep"):
            lie = self.from_seated("sleep")
            if self.has("sleep-pose"):
                img = self.load("sleep-pose")[0][0]
                g = scaled(img, REF * self.scale["sleep-pose"] / img.height)
                lie[-1] = put(g, AX - g.width / 2, AY - g.height)
            final = lie[-1]
            c["lie-down"] = lie
            c["sleeping-idle"] = [final, self.breathe(final, 0.02), self.breathe(final, 0.04), self.breathe(final, 0.02)]
            c["wake-up"] = list(reversed(lie))
            c["roll-onto-back"] = lie[:5]
            c["roll-off-back"] = list(reversed(lie[:5]))

        if self.has("loaf"):
            loaf = self.from_seated("loaf")
            base = loaf[5]
            x0, y0, x1, y1 = bbox(base)
            keep = np.zeros((H, W), bool)
            keep[y0:y0 + int((y1 - y0) * 0.6), x0 + int((x1 - x0) * 0.45):x1] = True
            eyes = lambda src: lock([base, src], ~keep)[1]  # noqa: E731  body from base, face from src
            c["seated-to-loaf"] = loaf[:6]
            c["loaf-to-seated"] = list(reversed(loaf[:6]))
            c["loaf-idle"] = [base, eyes(loaf[6]), eyes(loaf[7]), eyes(loaf[6])]

        if self.has("stretch"):
            stretch = self.from_seated("stretch")
            c["stretch"] = stretch[:7] + [self.seated]

        if self.has("jump"):
            jump = self.side("jump", STRIPS["jump"] - 1, airborne=True)
            c["jump-right"] = jump
            c["jump-left"] = [f.transpose(Image.FLIP_LEFT_RIGHT) for f in jump]

        if self.has("held"):
            parts = self.load("held")
            s = REF * self.scale["held"] / parts[0][0].height
            frames = []
            for img, _, _ in parts:
                g = scaled(img, s)
                frames.append(put(g, AX - g.width / 2, AY - REF * 1.125))
            keep = np.zeros((H, W), bool)
            keep[:int(AY - REF * 1.125 + REF * self.scale["held"] * 0.5), :] = True
            c["held"] = lock(frames, keep)

        def front_paws_move(x0, y0, x1, y1):
            k = np.ones((H, W), bool)
            k[y0 + int((y1 - y0) * 0.55):, x0 + int((x1 - x0) * 0.55):] = False
            return k

        def hind_end_moves(x0, y0, x1, y1):
            k = np.zeros((H, W), bool)
            k[:, x0 + int((x1 - x0) * 0.55):] = True
            return k

        # Cats knead with their front paws; for dogs the same slot is a tail wag (the rear moves).
        knead_fn = hind_end_moves if self.species == "dog" else front_paws_move
        for name, fn in (("knead", knead_fn), ("hunt", hind_end_moves)):
            if self.has(name):
                frames = self.side(name, 0, lock_fn=fn)
                c[f"{name}-right"] = frames
                c[f"{name}-left"] = [f.transpose(Image.FLIP_LEFT_RIGHT) for f in frames]

        if self.has("belly-up"):
            c["belly-up-right"] = self.side("belly-up", 0)

    @staticmethod
    def breathe(img, amount):
        x0, y0, x1, y1 = bbox(img)
        body = img.crop((0, y0, W, y1))
        h = round((y1 - y0) * (1 + amount))
        frame = blank()
        frame.alpha_composite(body.resize((W, h), Image.NEAREST), (0, y1 - h))
        return frame

    # ---- write the runtime -----------------------------------------------------

    def package_existing(self, runtime, out):
        """Package a finished runtime folder (e.g. characters/luna) without reprocessing pictures."""
        runtime = Path(runtime)
        out.mkdir(parents=True, exist_ok=True)
        previews = out / "previews"
        previews.mkdir(exist_ok=True)
        meta = json.loads((runtime / "runtime.json").read_text())
        for name, clip in meta["animations"].items():
            sheet = Image.open(runtime / clip["path"]).convert("RGBA")
            frames = [sheet.crop(tuple(f["rect"])) for f in clip["frames"]]
            self.preview(name, frames, [f["duration_ms"] for f in clip["frames"]], previews)
        seat = meta["animations"]["seated-idle"]
        first = Image.open(runtime / seat["path"]).convert("RGBA").crop(tuple(seat["frames"][0]["rect"]))
        first.save(previews / "overview.png")
        windows = out / "windows"
        if windows.exists():
            shutil.rmtree(windows)
        windows.mkdir()
        for name in ("Luna.cs", "build.bat", "BENIOKU.txt", "README.txt"):
            if (REPO / "windows" / name).exists():
                shutil.copy(REPO / "windows" / name, windows / name)
        shutil.copytree(runtime, windows / "pet")
        x0, y0, x1, y1 = bbox(first)
        side = max(x1 - x0, y1 - y0)
        square = Image.new("RGBA", (side, side), (0, 0, 0, 0))
        square.alpha_composite(first.crop((x0, y0, x1, y1)), ((side - (x1 - x0)) // 2, side - (y1 - y0)))
        square.resize((64, 64), Image.LANCZOS).save(windows / "pet" / "icon.png")
        self.package(out, runtime)

    def write(self):
        out = self.folder / "build"
        runtime = out / "runtime"
        if runtime.exists():
            shutil.rmtree(runtime)
        (runtime / "sheets").mkdir(parents=True)
        (out / "previews").mkdir(parents=True, exist_ok=True)

        # One canvas for every clip, symmetric around the paws.
        boxes = [bbox(f) for frames in self.clips.values() for f in frames]
        left = min(b[0] for b in boxes); right = max(b[2] for b in boxes)
        top = min(b[1] for b in boxes); bottom = max(b[3] for b in boxes)
        half = int(max(AX - left, right - AX)) + 8
        cw = half * 2
        crop = (AX - half, int(max(0, top - 8)), AX + half, int(min(H, bottom + 8)))
        ch = int(crop[3] - crop[1])
        anchor = [int(half), int(AY - crop[1])]

        animations = {}
        for name, frames in self.clips.items():
            frames = [f.crop(crop) for f in frames]
            sheet = Image.new("RGBA", (cw * len(frames), ch), (0, 0, 0, 0))
            for i, f in enumerate(frames):
                sheet.paste(f, (i * cw, 0))
            sheet.save(runtime / "sheets" / f"{name}.png", optimize=True)
            key = name.replace("-right", "").replace("-left", "")
            durations = DURATIONS.get(name, DURATIONS.get(key, [150] * len(frames)))
            if len(durations) != len(frames):
                durations = [150] * len(frames)
            clip = {"path": f"sheets/{name}.png",
                    "frames": [{"rect": [i * cw, 0, (i + 1) * cw, ch], "duration_ms": d}
                               for i, d in enumerate(durations)],
                    "playback": "loop" if name in LOOPS else "once"}
            if name == "seated-idle":
                clip["idle"] = {"neutral_frame": 1, "blink_frames": [2, 3, 4, 1],
                                "blink_interval_ms": [6000, 14000]}
            animations[name] = clip
            self.preview(name, frames, durations, out / "previews")
        (runtime / "runtime.json").write_text(json.dumps(
            {"canvas_size": [cw, ch], "anchor": anchor, "animations": animations}, indent=2))

        behavior = json.loads((REPO / "characters" / "behavior-template.json").read_text())
        behavior["name"] = self.config.get("name", "Pet")
        behavior["startAsleep"] = bool(self.config.get("startAsleep", True)) and "sleeping-idle" in animations
        behavior["exploreWindows"] = bool(self.config.get("exploreWindows", True))
        if "loaf-idle" not in animations:
            behavior["seatedNextLoafWeight"] = 0
        (runtime / "behavior.json").write_text(json.dumps(behavior, indent=2))
        self.overview(out / "previews" / "overview.png")

        sys.path.insert(0, str(REPO / "tools"))
        from validate_runtime import validate
        print(f"Validated {validate(runtime)} clips.")

        windows = out / "windows"
        if windows.exists():
            shutil.rmtree(windows)
        windows.mkdir()
        for name in ("Luna.cs", "build.bat", "BENIOKU.txt", "README.txt"):
            if (REPO / "windows" / name).exists():
                shutil.copy(REPO / "windows" / name, windows / name)
        shutil.copytree(runtime, windows / "pet")
        icon = self.clips["seated-idle"][0].crop(crop)
        x0, y0, x1, y1 = bbox(icon)
        side = max(x1 - x0, y1 - y0)
        square = Image.new("RGBA", (side, side), (0, 0, 0, 0))
        square.alpha_composite(icon.crop((x0, y0, x1, y1)), ((side - (x1 - x0)) // 2, side - (y1 - y0)))
        square.resize((64, 64), Image.LANCZOS).save(windows / "pet" / "icon.png")
        self.package(out, runtime)
        return out

    def slug(self):
        raw = self.config.get("id") or self.config.get("name", "my-pet")
        text = unicodedata.normalize("NFKD", raw.replace("ı", "i").replace("İ", "I"))
        text = re.sub(r"[^a-z0-9]+", "-", text.encode("ascii", "ignore").decode().lower()).strip("-")
        return (text or "my-pet")[:48]

    def package(self, out, runtime):
        """One zip with a Windows folder, a Mac folder and previews, ready to hand to anyone."""
        name = self.config.get("name", "Pet")
        pet_id = self.slug()
        safe = re.sub(r"[^A-Za-z0-9 _-]+", "", unicodedata.normalize("NFKD", name)).strip() or "Pet"
        root = out / "package" / f"{safe} Desk Pet"
        if root.parent.exists():
            shutil.rmtree(root.parent)
        (root / "Previews").mkdir(parents=True)
        shutil.copytree(out / "windows", root / "Windows")
        exe = re.sub(r"[^A-Za-z0-9]+", "", safe) or "DeskPet"
        bat = root / "Windows" / "build.bat"
        bat.write_text(bat.read_text().replace("Luna.exe", f"{exe}.exe"))
        if name.lower() != "luna" and (root / "Windows" / "BENIOKU.txt").exists():
            (root / "Windows" / "BENIOKU.txt").unlink()
        mac = root / "Mac"
        mac.mkdir()
        shutil.copytree(REPO / "app" / "Sources", mac / "app" / "Sources")
        for item in ("build.sh", "Info.plist"):
            shutil.copy(REPO / "app" / item, mac / "app" / item)
        (mac / "tools").mkdir()
        for item in ("validate_runtime.py", "package_m31.py"):
            shutil.copy(REPO / "tools" / item, mac / "tools" / item)
        shutil.copytree(runtime, mac / "pet")
        (mac / "pet" / "name.txt").write_text(name)
        (mac / "pet" / "id.txt").write_text(pet_id)
        for item in ("Install on Mac.command", "README.txt"):
            shutil.copy(REPO / "mac" / item, mac / item)
        for gif in (out / "previews").glob("*.gif"):
            shutil.copy(gif, root / "Previews" / gif.name)
        shutil.copy(out / "previews" / "overview.png", root / "Previews" / "overview.png")
        (root / "START HERE.txt").write_text(
            f"{name} - your desk pet\n\n"
            "Windows: open the Windows folder and double-click build.bat\n"
            "Mac:     open the Mac folder and double-click \"Install on Mac.command\"\n"
            "         (if it is blocked: right-click it, choose Open, then Open again)\n\n"
            "Previews: GIFs of every animation.\n")
        archive = out / f"{safe.replace(' ', '-')}-desk-pet.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
            for path in sorted(root.rglob("*")):
                if path.is_dir():
                    continue
                info = zipfile.ZipInfo.from_file(path, path.relative_to(root.parent).as_posix())
                executable = path.suffix in (".command", ".sh")
                info.external_attr = ((0o755 if executable else 0o644) | 0o100000) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                z.writestr(info, path.read_bytes())
        self.archive = archive

    @staticmethod
    def preview(name, frames, durations, folder):
        shots = []
        for f in frames:
            b = Image.new("RGBA", f.size, BG)
            b.alpha_composite(f)
            shots.append(b.convert("RGB").resize((f.width // 2, f.height // 2), Image.LANCZOS))
        shots[0].save(folder / f"{name}.gif", save_all=True, append_images=shots[1:],
                      duration=durations, loop=0)

    def overview(self, path):
        names = list(self.clips)
        frames = [self.clips[n][len(self.clips[n]) // 2] for n in names]
        boxes = [bbox(f) for f in frames]
        top = min(b[1] for b in boxes) - 10
        tile = [max(b[2] - b[0] for b in boxes) + 20, AY - top + 30]
        sheet = Image.new("RGBA", (tile[0] * len(frames), tile[1]), BG)
        for i, (f, b) in enumerate(zip(frames, boxes)):
            cx = (b[0] + b[2]) // 2
            sheet.alpha_composite(f.crop((cx - tile[0] // 2, top, cx + tile[0] // 2, top + tile[1])), (i * tile[0], 0))
        sheet = sheet.convert("RGB")
        sheet.resize((sheet.width // 3, sheet.height // 3), Image.LANCZOS).save(path)


def main():
    if len(sys.argv) == 5 and sys.argv[1] == "--package":
        # python3 tools/make_pet.py --package characters/luna Luna dist/
        pet = Pet(Path(sys.argv[4]))
        pet.config = {"name": sys.argv[3]}
        pet.package_existing(sys.argv[2], Path(sys.argv[4]))
        print(f"Ready to share: {pet.archive}")
        return
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    pet = Pet(sys.argv[1])
    pet.build()
    out = pet.write()
    print(f"Made {len(pet.clips)} clips: {', '.join(sorted(pet.clips))}")
    print(f"Check {out / 'previews'} (overview.png shows every pose side by side at the same scale).")
    print(f"\nReady to share: {pet.archive}")
    print("  Windows: open the Windows folder and double-click build.bat")
    print('  Mac:     open the Mac folder and double-click "Install on Mac.command"')


if __name__ == "__main__":
    main()
