"""Register candidate sprite sheets and draft geometry for the existing pipeline."""
import argparse
import hashlib
import json
from pathlib import Path

from PIL import Image, ImageDraw

from sprites import extract, read_json


def safe_child(root, value):
    path = (root / value).resolve()
    if not path.is_relative_to(root.resolve()):
        raise ValueError(f"Path must stay inside the character directory: {value}")
    return path


def register(manifest_path, asset_id, name, source, target, columns, rows, frame_count):
    manifest_path = manifest_path.resolve()
    root = manifest_path.parent.resolve()
    target_path = safe_child(root, target)
    source_path = Path(source).resolve()
    if source_path != target_path:
        raise ValueError("Candidate input must already be at its explicit target path")
    manifest = read_json(manifest_path)
    if any(item["id"] == asset_id for item in manifest["assets"]):
        raise ValueError(f"Asset ID already exists: {asset_id}")
    for item in manifest["assets"]:
        for record in (item.get("raw", {}), item.get("normalized", {})):
            if record.get("path"):
                recorded = safe_child(root, record["path"])
                if recorded == target_path:
                    raise ValueError(f"Manifest already references target path: {target}")
    if not target_path.is_file():
        raise ValueError(f"Candidate file does not exist: {target_path}")
    with Image.open(target_path) as image:
        image.verify()
    with Image.open(target_path) as image:
        width, height = image.size
    if min(columns, rows, frame_count) < 1 or frame_count > columns * rows:
        raise ValueError("Invalid row-major grid dimensions")
    if width % columns or height % rows:
        raise ValueError("Image dimensions must divide evenly across the declared grid")
    record = {"id": asset_id, "name": name, "status": "candidate",
              "raw": {"path": target, "sha256": hashlib.sha256(target_path.read_bytes()).hexdigest(),
                      "size_px": [width, height]},
              "columns": columns, "rows": rows, "frame_count": frame_count,
              "cell_size_px": [width // columns, height // rows], "frame_order": "row-major",
              "playback": "loop"}
    manifest["assets"].append(record)
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return record


def verify_candidate(manifest_path, asset):
    root = manifest_path.parent.resolve()
    record = asset.get("raw", {})
    path = safe_child(root, record.get("path", ""))
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if digest != record.get("sha256"):
        raise ValueError(f"Candidate checksum mismatch: {path}")
    with Image.open(path) as image:
        if list(image.size) != record.get("size_px"):
            raise ValueError(f"Candidate dimensions mismatch: {path}")
        image.verify()
    return path


def analyze_frames(manifest_path, asset_id):
    manifest = read_json(manifest_path)
    asset = next((item for item in manifest["assets"] if item["id"] == asset_id), None)
    if asset is None or "raw" not in asset:
        raise ValueError(f"Unknown asset or missing raw image: {asset_id}")
    sheet_path = verify_candidate(manifest_path, asset)
    with Image.open(sheet_path) as image:
        frames = extract(image.convert("RGBA"), asset, {})
    measurements = []
    for index, frame in enumerate(frames, 1):
        alpha = frame.getchannel("A")
        bbox = alpha.getbbox()
        if bbox is None:
            raise ValueError(f"Frame {index} has no visible alpha")
        pix = alpha.load()
        bottom = bbox[3] - 1
        rows = []
        for y in range(max(0, bottom - 4), min(frame.height, bottom + 1)):
            xs = [x for x in range(frame.width) if pix[x, y] > 0]
            if xs:
                rows.append({"y": y, "x_min": min(xs), "x_max": max(xs), "pixels": len(xs)})
        contacts = [row for row in rows if row["y"] == bottom]
        measurements.append({"frame": index, "visible_bounds": list(bbox),
                             "touches_cell_edge": bbox[0] == 0 or bbox[1] == 0 or bbox[2] == frame.width or bbox[3] == frame.height,
                             "lowest_visible_row": bottom, "bottom_row_spans": contacts,
                             "near_bottom_rows": rows})
    return asset, frames, measurements


def clip_draft(asset_id, asset, frames, measurements, duration_ms, anchor):
    ground = [entry["lowest_visible_row"] for entry in measurements]
    contacts = [entry["bottom_row_spans"] for entry in measurements]
    ambiguous = len(set(ground)) > 1 or any(len(row) != 1 for row in contacts)
    # The bottommost visible row is only a provisional geometric anchor; review its meaning.
    source_y = round(sum(ground) / len(ground)) + 1
    warnings = ["Contact geometry cannot identify a paw or stable ground contact. The lowest-alpha row is a provisional anchor; visually review before alignment."]
    if any(m["touches_cell_edge"] for m in measurements):
        warnings.append("Visible bounds touch a cell edge; check for clipping.")
    if ambiguous:
        warnings.append("Ground height varies or contact is ambiguous across frames; inspect the GIF before choosing alignment.")
    heights = [entry["visible_bounds"][3] - entry["visible_bounds"][1] for entry in measurements]
    geometry = {"frames": measurements, "warnings": warnings,
                "scale_review": "Scale 1 is a starting point; pose and viewpoint can change silhouette bounds.",
                "review_only": True,
                "silhouette_height_px": heights,
                "silhouette_scale_comparison": None}
    return {"asset": asset_id, "source": "raw",
            "source_anchor": [asset["cell_size_px"][0] // 2, source_y],
            "target_anchor": anchor, "scale": 1,
            "timing_source": "Draft timing; review before approval.",
            "durations_ms": [duration_ms] * len(frames),
            "_geometry_review": geometry}


def fresh_write(path, writer):
    path = Path(path)
    if path.exists() or path.is_symlink():
        raise ValueError(f"Refusing to overwrite: {path}")
    path = path.resolve()
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        with path.open("xb") as stream:
            writer(stream)
    except FileExistsError:
        raise ValueError(f"Refusing to overwrite: {path}") from None
    return path


def draft(manifest_path, asset_id, clip, output_path, duration_ms, landmarks=None):
    if duration_ms <= 0 or duration_ms % 10:
        raise ValueError("Frame duration must be a positive multiple of 10 ms")
    manifest_path = Path(manifest_path).resolve()
    asset, frames, measurements = analyze_frames(manifest_path, asset_id)
    canvas = [asset["cell_size_px"][0] + 64, asset["cell_size_px"][1] + 64]
    anchor = [canvas[0] // 2, canvas[1] - 24]
    clip_spec = clip_draft(asset_id, asset, frames, measurements, duration_ms, anchor)
    geometry = clip_spec.pop("_geometry_review")
    spec = {"canvas_size": canvas, "anchor": anchor, "reference_height": canvas[1],
            "island_cleanup_max_pixels": 0, "background": "#e8e4df", "preview_heights": [64, 96, 128],
            "animations": {clip: clip_spec}, "sequence": [{"clip": clip}],
            "review_guides": True, "geometry_review": {clip: geometry}}
    if landmarks is not None:
        if len(landmarks) != 2 or any(len(point) != 2 for point in landmarks):
            raise ValueError("Landmarks must be a pair of two-dimensional points")
        spec["reference_landmarks"] = landmarks
        spec["animations"][clip]["landmarks"] = landmarks
    output_path = Path(output_path).resolve()
    if output_path == manifest_path:
        raise ValueError("Draft output must be a new file distinct from its inputs")
    fresh_write(output_path, lambda stream: stream.write((json.dumps(spec, indent=2) + "\n").encode()))
    return spec


def extend_draft(manifest_path, input_path, output_path, clip_assets, duration_ms=120,
                 references=None, contact_sheet=None):
    manifest_path, input_path, output_path = map(Path, (manifest_path, input_path, output_path))
    manifest_path, input_path, output_path = (p.resolve() for p in (manifest_path, input_path, output_path))
    if input_path == output_path or manifest_path == output_path:
        raise ValueError("Draft output must be a new file distinct from its inputs")
    if output_path.exists() or output_path.is_symlink():
        raise ValueError(f"Refusing to overwrite: {output_path}")
    contact_path = Path(contact_sheet).resolve() if contact_sheet is not None else None
    if contact_path is not None:
        if contact_path in (output_path, input_path, manifest_path):
            raise ValueError("Contact sheet must be a distinct new file")
        if contact_path.exists() or contact_path.is_symlink():
            raise ValueError(f"Refusing to overwrite: {contact_path}")
    if not clip_assets or len({clip for clip, _ in clip_assets}) != len(clip_assets):
        raise ValueError("Provide distinct clip=asset pairs")
    if duration_ms <= 0 or duration_ms % 10:
        raise ValueError("Frame duration must be a positive multiple of 10 ms")
    config = read_json(input_path)
    added = {}
    measurements = {}
    for clip, asset_id in clip_assets:
        if clip in config["animations"]:
            raise ValueError(f"Clip already exists in input draft: {clip}")
        asset, frames, geometry = analyze_frames(manifest_path, asset_id)
        added[clip] = clip_draft(asset_id, asset, frames, geometry, duration_ms,
                                 config["anchor"])
        measurements[clip] = geometry
    references = references or {}
    for clip, reference_clip in references.items():
        if clip not in added or reference_clip not in config["animations"] and reference_clip not in added:
            raise ValueError(f"Unknown silhouette comparison: {clip}={reference_clip}")
        reference_measurements = measurements.get(reference_clip)
        if reference_measurements is None:
            reference_id = config["animations"][reference_clip]["asset"]
            _, _, reference_measurements = analyze_frames(manifest_path, reference_id)
        reference_bounds = [entry["visible_bounds"] + [reference_clip] for entry in reference_measurements]
        added[clip]["_geometry_review"]["silhouette_scale_comparison"] = reference_bounds
    geometry_review = dict(config.get("geometry_review", {}))
    if "frames" in geometry_review:
        existing_clip = next(iter(config["animations"]))
        geometry_review = {existing_clip: geometry_review}
    for clip, spec in added.items():
        geometry = spec.pop("_geometry_review")
        reference_bounds = geometry.get("silhouette_scale_comparison")
        if reference_bounds is not None:
            heights = geometry["silhouette_height_px"]
            ref_height = sorted([b[3] - b[1] for b in reference_bounds])[len(reference_bounds) // 2]
            ratios = [value / ref_height for value in heights]
            review_recommended = any(value < 0.75 or value > 1.33 for value in ratios)
            geometry["silhouette_scale_comparison"] = {
                "reference_clip": reference_bounds[0][4], "reference_median_height_px": ref_height,
                "frame_height_ratios": [round(value, 3) for value in ratios],
                "review_only": True,
                "review_recommended": review_recommended,
                "warning": "Silhouette height also changes with pose and viewpoint; confirm scale visually."}
            if review_recommended:
                geometry["warnings"].append("Silhouette height differs substantially from the selected reference; review scale visually. No scale was changed.")
        geometry_review[clip] = geometry
        config["animations"][clip] = spec
        if not any(step.get("clip") == clip for step in config["sequence"]):
            config["sequence"].append({"clip": clip})
    config["geometry_review"] = geometry_review
    if contact_path is not None:
        guide_contact_sheet(manifest_path, [asset_id for _, asset_id in clip_assets], contact_path)
    fresh_write(output_path, lambda stream: stream.write((json.dumps(config, indent=2) + "\n").encode()))
    return config


def guide_contact_sheet(manifest_path, asset_ids, output_path):
    if isinstance(asset_ids, str):
        asset_ids = [asset_ids]
    groups = [analyze_frames(manifest_path, asset_id) for asset_id in asset_ids]
    max_width = max(asset["cell_size_px"][0] * len(frames) for asset, frames, _ in groups)
    total_height = sum(asset["cell_size_px"][1] + 20 for asset, _, _ in groups)
    canvas = Image.new("RGB", (max_width, total_height), "#e8e4df")
    draw = ImageDraw.Draw(canvas)
    y0 = 0
    for asset, frames, measurements in groups:
        thumb_w, thumb_h = asset["cell_size_px"]
        for i, (frame, measure) in enumerate(zip(frames, measurements)):
            x = i * thumb_w
            canvas.paste(frame, (x, y0 + 20), frame)
            y = y0 + 20 + measure["lowest_visible_row"]
            draw.line((x, y, x + thumb_w - 1, y), fill="#e04b35", width=1)
            ax = x + thumb_w // 2
            draw.ellipse((ax - 3, y - 3, ax + 3, y + 3), fill="#185adb", outline="white")
            draw.text((x + 4, y0 + 3), f"Frame {i + 1}", fill="#292625")
        y0 += thumb_h + 20
    output_path = Path(output_path).resolve()
    fresh_write(output_path, lambda stream: canvas.save(stream, format="PNG"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    reg = sub.add_parser("register")
    for key in ("manifest", "id", "name", "source", "target"):
        reg.add_argument(f"--{key}", required=True, type=Path if key in {"manifest", "source"} else str)
    for key in ("columns", "rows", "frames"):
        reg.add_argument(f"--{key}", required=True, type=int)
    cal = sub.add_parser("draft")
    cal.add_argument("--manifest", required=True, type=Path)
    cal.add_argument("--asset", required=True)
    cal.add_argument("--clip", required=True)
    cal.add_argument("--output", required=True, type=Path)
    cal.add_argument("--duration-ms", type=int, default=120)
    cal.add_argument("--contact-sheet", type=Path)
    extend = sub.add_parser("extend")
    extend.add_argument("--manifest", required=True, type=Path)
    extend.add_argument("--input", required=True, type=Path)
    extend.add_argument("--output", required=True, type=Path)
    extend.add_argument("--clip", action="append", required=True, metavar="NAME=ASSET")
    extend.add_argument("--compare", action="append", default=[], metavar="NAME=REFERENCE_CLIP")
    extend.add_argument("--duration-ms", type=int, default=120)
    extend.add_argument("--contact-sheet", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "register":
            result = register(args.manifest, args.id, args.name, args.source, args.target,
                              args.columns, args.rows, args.frames)
            print(f"Registered candidate {result['id']} ({result['raw']['size_px'][0]}×{result['raw']['size_px'][1]} px). Status remains candidate.")
        elif args.command == "draft":
            if args.contact_sheet:
                outputs = {args.output.resolve(), args.manifest.resolve()}
                contact = args.contact_sheet.resolve()
                if contact in outputs:
                    raise ValueError("Draft and contact sheet must be distinct new files")
                if args.contact_sheet.exists() or args.contact_sheet.is_symlink():
                    raise ValueError(f"Refusing to overwrite: {args.contact_sheet}")
            result = draft(args.manifest, args.asset, args.clip, args.output, args.duration_ms)
            if args.contact_sheet:
                guide_contact_sheet(args.manifest, args.asset, args.contact_sheet)
            print("Review draft written. It is not an approved or packageable final runtime. Use tools/sprites.py with --candidate-review for visual QA.")
            for warning in result["geometry_review"][args.clip]["warnings"]:
                print(f"Warning: {warning}")
        else:
            def pairs(values, label):
                parsed = []
                for value in values:
                    if "=" not in value:
                        raise ValueError(f"{label} must use NAME=VALUE form")
                    parsed.append(tuple(value.split("=", 1)))
                return parsed
            result = extend_draft(args.manifest, args.input, args.output,
                                  pairs(args.clip, "--clip"), args.duration_ms,
                                  dict(pairs(args.compare, "--compare")), args.contact_sheet)
            print("Extended review draft written. The candidate-review build produces QA sheets and GIFs without runtime.json; review output is not an approved package.")
            for clip in result["animations"]:
                for warning in result.get("geometry_review", {}).get(clip, {}).get("warnings", []):
                    print(f"Warning ({clip}): {warning}")
    except (ValueError, OSError, KeyError, TypeError, IndexError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
