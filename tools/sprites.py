"""Verify an approved archive and build deterministic animation frames and previews."""
import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps

NEAREST = Image.Resampling.NEAREST


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def relative_file(root, name):
    path = (root / name).resolve()
    if not path.is_relative_to(root.resolve()):
        raise ValueError(f"Archive path must stay inside the character directory: {name}")
    return path


def verify_file(root, record):
    path = relative_file(root, record["path"])
    if hashlib.sha256(path.read_bytes()).hexdigest() != record["sha256"]:
        raise ValueError(f"Checksum mismatch: {path}")
    with Image.open(path) as image:
        if list(image.size) != record["size_px"]:
            raise ValueError(f"Dimensions mismatch: {path}")
        image.verify()
    return path


def load_archive(path, allow_candidates=False):
    manifest = read_json(path)
    assets = {}
    for asset in manifest["assets"]:
        key = asset["id"]
        allowed = {"approved", "accepted_for_prototype"} | ({"candidate"} if allow_candidates else set())
        if key in assets or asset["status"] not in allowed:
            raise ValueError(f"Duplicate or unapproved asset: {key}")
        for field in ("raw", "normalized"):
            if field in asset:
                verify_file(path.parent, asset[field])
        if "raw" not in asset:
            raise ValueError(f"Missing raw asset: {key}")
        assets[key] = asset
    for preview in manifest.get("previews", []):
        verify_file(path.parent, preview)
    return assets


def extract(sheet, asset, overrides):
    columns, rows, count = (asset[field] for field in ("columns", "rows", "frame_count"))
    width, height = asset["cell_size_px"]
    if (min(columns, rows, width, height, count) < 1 or count > columns * rows
            or sheet.size != (width * columns, height * rows)
            or asset["frame_order"] != "row-major"):
        raise ValueError(f"Invalid grid: {asset['id']}")
    if any(key not in {str(i) for i in range(1, count + 1)} for key in overrides):
        raise ValueError(f"Invalid frame override index: {asset['id']}")
    boxes = []
    for i in range(count):
        x, y = i % columns * width, i // columns * height
        box = overrides.get(str(i + 1), [x, y, x + width, y + height])
        l, t, r, b = box
        if not (0 <= l < r <= sheet.width and 0 <= t < b <= sheet.height):
            raise ValueError(f"Frame {i + 1} has an out-of-sheet extraction box")
        for pl, pt, pr, pb in boxes:
            if max(l, pl) < min(r, pr) and max(t, pt) < min(b, pb):
                raise ValueError(f"Frame {i + 1} overlaps another extraction box")
        boxes.append(box)
    return [sheet.crop(box) for box in boxes]


def inspect_alpha(frame, noise_limit, allow_edge=False):
    """Report eight-connected islands and partial alpha. Drop tiny islands only."""
    alpha = frame.getchannel("A")
    box = alpha.getbbox()
    if box is None or alpha.getextrema()[0] != 0:
        raise ValueError("Frame needs visible artwork and transparent background")
    edge = box[0] == 0 or box[1] == 0 or box[2] == frame.width or box[3] == frame.height
    if edge and not allow_edge:
        raise ValueError("Artwork touches a cell boundary. Check clipping or extraction overrides.")
    mask = alpha.tobytes()
    width, height = frame.size
    visited = bytearray(len(mask))
    groups = []
    for start, value in enumerate(mask):
        if not value or visited[start]:
            continue
        stack = [start]
        visited[start] = 1
        group = []
        while stack:
            index = stack.pop()
            group.append(index)
            y, x = divmod(index, width)
            for ny in range(max(y - 1, 0), min(y + 2, height)):
                for nx in range(max(x - 1, 0), min(x + 2, width)):
                    neighbor = ny * width + nx
                    if mask[neighbor] and not visited[neighbor]:
                        visited[neighbor] = 1
                        stack.append(neighbor)
        groups.append(group)
    islands = sorted(groups, key=len, reverse=True)[1:]
    removed = [index for group in islands if len(group) <= noise_limit for index in group]
    if removed:
        clean = bytearray(mask)
        for index in removed:
            clean[index] = 0
        frame = frame.copy()
        frame.putalpha(Image.frombytes("L", frame.size, bytes(clean)))
    # Clear hidden RGB without changing visible colors, including soft edge pixels.
    clean_frame = Image.new("RGBA", frame.size)
    clean_frame.paste(frame, mask=frame.getchannel("A").point([0] + [255] * 255))
    return clean_frame, dict(edge=edge, islands=[len(group) for group in islands],
                             removed_pixels=len(removed), partial_alpha=sum(alpha.histogram()[1:255]))


def landmark_span(points):
    from math import dist
    if len(points) != 2 or any(len(point) != 2 for point in points):
        raise ValueError("Landmarks require a pair of two-dimensional points")
    value = dist(*points)
    if not value:
        raise ValueError("Landmark span must be positive")
    return value


def normalize(frame, size, source_anchor, target_anchor, factor):
    bounds = frame.getbbox()
    sprite = frame.crop(bounds)
    sprite = sprite.resize(tuple(max(1, round(n * factor)) for n in sprite.size), NEAREST)
    x, y = (round(target + (edge - source) * factor)
            for edge, source, target in zip(bounds[:2], source_anchor, target_anchor))
    if not (0 < x and 0 < y and x + sprite.width < size[0] and y + sprite.height < size[1]):
        raise ValueError(f"Processed sprite overflows output canvas at {(x, y)}")
    canvas = Image.new("RGBA", size)
    canvas.paste(sprite, (x, y))
    return canvas


def variant(frames, durations, mirror=False, reverse=False, pinned=None):
    ordered = list(zip(frames, durations))
    if mirror:
        ordered = [(pinned[i] if pinned and i in pinned else ImageOps.mirror(image), duration)
                   for i, (image, duration) in enumerate(ordered)]
    if reverse:
        ordered.reverse()
    return ordered


def load_animations(manifest, config, assets):
    size = tuple(config["canvas_size"])
    origin = config["anchor"]
    if len(size) != 2 or min(size) < 2 or len(origin) != 2 or origin[0] * 2 != size[0]:
        raise ValueError("The output anchor must sit on the horizontal mirror axis")
    if config["island_cleanup_max_pixels"] < 0 or config["reference_height"] <= 0:
        raise ValueError("Invalid cleanup limit or reference height")
    reference_points = config.get("reference_landmarks")
    reference = landmark_span(reference_points) if reference_points is not None else None
    before, after, report = {}, {}, {}
    for name, spec in config["animations"].items():
        asset = assets[spec["asset"]]
        with Image.open(manifest.parent / asset[spec.get("source", "normalized")]["path"]) as source:
            sheet = source.convert("RGBA")
        frames = extract(sheet, asset, spec.get("boxes", {}))
        anchors = spec.get("frame_anchors", {})
        if any(key not in {str(i) for i in range(1, len(frames) + 1)} for key in anchors):
            raise ValueError(f"Invalid frame anchor index: {name}")
        timing = asset.get("frame_durations_ms", spec.get("durations_ms"))
        if (not timing or len(timing) != len(frames)
                or any(type(t) is not int or t <= 0 or t % 10 for t in timing)):
            raise ValueError(f"GIF timing in {name} requires one positive multiple of 10 ms per frame")
        if "frame_durations_ms" in asset and "durations_ms" in spec and timing != spec["durations_ms"]:
            raise ValueError(f"Config overrides approved timing: {name}")
        measured = landmark_span(spec["landmarks"]) if "landmarks" in spec else None
        scale = spec.get("scale")
        if scale is None:
            if measured is None or reference is None:
                raise ValueError(f"{name} needs a fixed scale or both landmark pairs")
            scale = reference / measured
        if scale <= 0:
            raise ValueError(f"Invalid scale for {name}")
        base, normalized = [], []
        checks = []
        for i, frame in enumerate(frames, 1):
            try:
                clean, check = inspect_alpha(frame, config["island_cleanup_max_pixels"])
                normalized.append(normalize(clean, size, anchors.get(str(i), spec["source_anchor"]),
                                            spec.get("target_anchor", origin), scale))
                if frame.width > size[0] or frame.height > size[1]:
                    raise ValueError("Output canvas must contain the baseline preview cell")
                baseline = Image.new("RGBA", size)
                # Position the baseline in the same stage coordinates as the calibrated render.
                baseline_anchor = config.get("baseline_anchor", [frame.width // 2, origin[1]])
                offset = tuple(target - source for target, source in zip(origin, baseline_anchor))
                baseline.paste(frame, offset)
                base.append(baseline)
                checks.append(check)
            except ValueError as exc:
                raise ValueError(f"{name} frame {i}: {exc}") from exc
        # Copy from the unpatched normalized frames, so patch order never changes the source.
        patches = spec.get("region_copies", [])
        patched = normalized.copy()
        for patch in patches:
            source, target = patch["source_frame"], patch["target_frame"]
            l, t, r, b = patch["box"]
            if not (1 <= source <= len(normalized) and 1 <= target <= len(normalized)
                    and 0 <= l < r <= size[0] and 0 <= t < b <= size[1]):
                raise ValueError(f"Invalid region copy in {name}")
            if patched[target - 1] is normalized[target - 1]:
                patched[target - 1] = normalized[target - 1].copy()
            patched[target - 1].paste(normalized[source - 1].crop((l, t, r, b)), (l, t))
        for target in sorted({patch["target_frame"] for patch in patches}):
            patched[target - 1], checks[target - 1] = inspect_alpha(
                patched[target - 1], config["island_cleanup_max_pixels"])
        normalized = patched
        before[name] = list(zip(base, timing))
        after[name] = list(zip(normalized, timing))
        report[name] = {"scale": round(scale, 5), "landmark_span": round(measured, 2) if measured is not None else None,
                        "timing_source": spec["timing_source"], "frames": checks}
        if "geometry_review" in config:
            geometry = config["geometry_review"]
            report[name]["geometry_review"] = geometry.get(name, geometry) if isinstance(geometry, dict) else geometry
    return before, after, report


def add_variants(clips, specs, use_pins=True):
    result = dict(clips)
    for name, spec in specs.items():
        frames, durations = zip(*result[spec["clip"]])
        pinned = {}
        if use_pins:
            for index, (clip, frame) in spec.get("pins", {}).items():
                position = int(index) - 1
                if not 0 <= position < len(frames) or not 1 <= frame <= len(result[clip]):
                    raise ValueError(f"Invalid pinned frame in {name}")
                pinned[position] = result[clip][frame - 1][0]
        result[name] = variant(frames, durations, spec.get("mirror", False),
                               spec.get("reverse", False), pinned)
    return result


def assemble(clips, sequence, moving):
    """Return [image, duration, horizontal position] for each playback frame."""
    result = []
    position = 0
    for step in sequence:
        frames = clips[step["clip"]]
        if type(step.get("repeat", 1)) is not int or step.get("repeat", 1) < 1:
            raise ValueError("Sequence repeat must be a positive integer")
        if "frame" in step:
            frame = step["frame"]
            if not 1 <= frame <= len(frames):
                raise ValueError("Sequence frame index out of range")
            frames = frames[frame - 1:frame]
        for image, duration in frames * step.get("repeat", 1):
            duration = step.get("hold_ms", duration)
            if type(duration) is not int or duration <= 0 or duration % 10:
                raise ValueError("Sequence duration must be a positive multiple of 10 ms")
            result.append((image, duration, position))
            if moving:
                position += step.get("speed_px_per_second", 0) * duration / 1000
    return result


def stage_frames(sequence, height, config):
    scale = height / config["reference_height"]
    size = tuple(round(n * scale) for n in config["canvas_size"])
    # Resize relative to the calibrated origin. Allow for all signed travel.
    positions = [round(p * scale) for _, _, p in sequence]
    stage_size = (size[0] + max(positions) - min(positions), size[1])
    rendered = []
    for (image, duration, _), position in zip(sequence, positions):
        stage = Image.new("RGB", stage_size, config["background"])
        rgba = image.resize(size, NEAREST)
        stage.paste(rgba, (position - min(positions), 0), rgba)
        rendered.append((stage, duration))
    return rendered


def write_gif(path, frames):
    images, durations = zip(*frames)
    # One global palette avoids per-frame flicker. Repeated frames may coalesce.
    samples = Counter()
    for frame in images:
        samples.update(dict((color, count) for count, color in frame.getcolors(frame.width * frame.height)))
    palette = Image.new("P", (1, 1))
    palette.putpalette([c for color, _ in samples.most_common(256) for c in color])
    indexed = [image.quantize(palette=palette, dither=Image.Dither.NONE) for image in images]
    indexed[0].save(path, save_all=True, append_images=indexed[1:], duration=list(durations),
                    disposal=1, loop=0, optimize=False)


def comparison(before, after, height, config):
    rows = []
    for key in before:
        for clips in (before, after):
            frames = stage_frames([(f, d, 0) for f, d in clips[key]], height, config)
            rows.append((f"{key} {'before' if clips is before else 'after'}", frames))
    w, h = rows[0][1][0][0].size
    canvas = Image.new("RGB", (w * max(len(frames) for _, frames in rows), (h + 16) * len(rows)),
                       config["background"])
    painter = ImageDraw.Draw(canvas)
    for row, (name, frames) in enumerate(rows):
        y = row * (h + 16)
        painter.text((5, y), name, fill="#292625")
        for i, (frame, _) in enumerate(frames):
            canvas.paste(frame, (i * w, y + 16))
        if config.get("review_guides"):
            ground = round(config["anchor"][1] * 64 / config["reference_height"])
            anchor_x = round(config["anchor"][0] * 64 / config["reference_height"])
            painter.line((0, y + 16 + ground, w * len(frames), y + 16 + ground), fill="#e04b35", width=1)
            for i in range(len(frames)):
                x = i * w + anchor_x
                painter.ellipse((x - 3, y + 16 + ground - 3, x + 3, y + 16 + ground + 3),
                                fill="#185adb", outline="white")
    return canvas


def build(manifest, config_path, output, allow_candidates=False):
    if output.exists():
        raise ValueError(f"Choose a fresh output directory: {output}")
    config = read_json(config_path)
    assets = load_archive(manifest, allow_candidates=allow_candidates)
    before, after, report = load_animations(manifest, config, assets)
    before = add_variants(before, config.get("variants", {}), use_pins=False)
    after = add_variants(after, config.get("variants", {}))
    sequence = config["sequence"]
    for clips in (before, after):
        assemble(clips, sequence, moving=True)
    output.mkdir(parents=True)
    (output / "sheets").mkdir()
    (output / "previews").mkdir()
    runtime = {"canvas_size": config["canvas_size"], "anchor": config["anchor"],
               "animations": {}}
    for name, clip in after.items():
        if not name.replace("-", "").replace("_", "").isalnum():
            raise ValueError(f"Invalid output clip name: {name}")
        # Pack at most four cells per row while retaining a rectangle for each frame.
        width, height = config["canvas_size"]
        columns = min(4, len(clip))
        rows = (len(clip) + columns - 1) // columns
        sheet = Image.new("RGBA", (columns * width, rows * height))
        frames = []
        for index, (frame, duration) in enumerate(clip):
            x, y = index % columns * width, index // columns * height
            sheet.paste(frame, (x, y))
            frames.append({"rect": [x, y, x + width, y + height], "duration_ms": duration})
        path = f"sheets/{name}.png"
        sheet.save(output / path)
        spec = config["animations"].get(name)
        playback = "once"
        if spec is not None:
            playback = assets[spec["asset"]]["playback"]
        elif name in config.get("variants", {}):
            source_name = config["variants"][name]["clip"]
            playback = runtime["animations"][source_name]["playback"]
        item = {"path": path, "frames": frames, "playback": playback}
        if spec and "idle" in spec:
            item["idle"] = spec["idle"]
        runtime["animations"][name] = item
        write_gif(output / f"previews/{name}.gif", stage_frames(assemble(after, [{"clip": name}], False), 96, config))
    for height in config["preview_heights"]:
        write_gif(output / f"previews/combined-{height}.gif",
                  stage_frames(assemble(after, sequence, False), height, config))
    for label, clips in (("before", before), ("after", after)):
        write_gif(output / f"previews/{label}-moving-96.gif",
                  stage_frames(assemble(clips, sequence, True), 96, config))
    source_names = config["animations"]
    comparison({k: before[k] for k in source_names}, {k: after[k] for k in source_names},
               64, config).save(output / "previews/contact-sheet.png")
    outputs = [("validation.json", report)]
    if not allow_candidates:
        outputs.append(("runtime.json", runtime))
    for name, data in outputs:
        (output / name).write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("config", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--candidate-review", action="store_true",
                        help="Allow candidate assets for local review output; does not approve them")
    args = parser.parse_args()
    try:
        build(args.manifest, args.config, args.output, allow_candidates=args.candidate_review)
    except (ValueError, OSError, KeyError, TypeError, IndexError) as exc:
        parser.exit(1, f"{exc}\n")
