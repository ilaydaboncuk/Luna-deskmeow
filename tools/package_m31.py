"""Add approved M3.1 loaf clips to an existing deterministic runtime export."""
import json
import sys
from pathlib import Path

from PIL import Image


def frames(root, runtime, name):
    spec = runtime["animations"][name]
    with Image.open(root / spec["path"]) as sheet:
        return [(sheet.crop(tuple(item["rect"])), item["duration_ms"])
                for item in spec["frames"]]


def write_clip(root, runtime, name, cells, playback):
    width, height = runtime["canvas_size"]
    sheet = Image.new("RGBA", (width * len(cells), height))
    entries = []
    for index, (cell, duration) in enumerate(cells):
        if cell.size != (width, height) or duration <= 0:
            raise ValueError(f"Invalid frame in {name}")
        sheet.paste(cell, (index * width, 0))
        entries.append({"rect": [index * width, 0, (index + 1) * width, height],
                        "duration_ms": duration})
    path = f"sheets/{name}.png"
    sheet.save(root / path, format="PNG", optimize=False, compress_level=9)
    runtime["animations"][name] = {"path": path, "frames": entries, "playback": playback}
    preview = root / "previews" / f"{name}.gif"
    preview.parent.mkdir(exist_ok=True)
    images = [cell.convert("RGBA").quantize(colors=255, method=Image.Quantize.FASTOCTREE)
              for cell, _ in cells]
    images[0].save(preview, save_all=True, append_images=images[1:],
                   duration=[duration for _, duration in cells], loop=0, disposal=2)


def package(runtime_dir, derivative_dir):
    runtime_dir, root = Path(runtime_dir), Path(derivative_dir)
    runtime = json.loads((runtime_dir / "runtime.json").read_text())
    (runtime_dir / "sheets").mkdir(exist_ok=True)
    manifest = json.loads((root / "characters/yoko/manifest.json").read_text())
    assets = {item["id"]: item for item in manifest["assets"]}

    def source_cells(asset_id):
        asset = assets[asset_id]
        columns, rows = asset["columns"], asset["rows"]
        cell_width, cell_height = asset["cell_size_px"]
        count, durations = asset["frame_count"], asset["frame_durations_ms"]
        if (min(columns, rows, cell_width, cell_height, count) < 1
                or count > columns * rows or len(durations) != count
                or asset["frame_order"] != "row-major"):
            raise ValueError(f"Invalid row-major frame grid for {asset_id}")
        path = root / "characters/yoko" / asset["normalized"]["path"]
        cells = []
        with Image.open(path) as sheet:
            if sheet.size != (columns * cell_width, rows * cell_height):
                raise ValueError(f"Unexpected sheet dimensions for {asset_id}: {sheet.size}")
            for i in range(count):
                x, y = (i % columns) * cell_width, (i // columns) * cell_height
                cell = sheet.crop((x, y, x + cell_width, y + cell_height)).convert("RGBA")
                if cell.getchannel("A").getbbox() is None:
                    raise ValueError(f"Empty alpha in {asset_id} frame {i + 1}")
                canvas = Image.new("RGBA", (576, 512))
                canvas.paste(cell, (32, 0))
                cells.append((canvas, durations[i]))
        return cells

    p09 = source_cells("P09")
    p10 = source_cells("P10")
    p11 = source_cells("P11")
    # Endpoints are direct runtime copies, as specified by the approvals.
    p10[0] = (frames(runtime_dir, runtime, "seated-idle")[0][0], p10[0][1])
    p10[-1] = (p09[0][0], p10[-1][1])
    sleep_neutral = frames(runtime_dir, runtime, "sleeping-idle")[0][0]
    p11[0] = (p09[0][0], p11[0][1])
    p11[-1] = (sleep_neutral, p11[-1][1])
    # Approved P11 playback correction: scale only the four in-between cels,
    # around the runtime's existing center/ground anchor. Archive pixels are untouched.
    scale = 0.78
    anchor = tuple(runtime["anchor"])
    for i in range(1, len(p11) - 1):
        cell, duration = p11[i]
        scaled = cell.resize(tuple(round(n * scale) for n in cell.size), Image.Resampling.NEAREST)
        staged = Image.new("RGBA", cell.size)
        staged.paste(scaled, tuple(round(n * (1 - scale)) for n in anchor))
        p11[i] = (staged, duration)
    write_clip(runtime_dir, runtime, "loaf-idle", p09, "loop")
    write_clip(runtime_dir, runtime, "seated-to-loaf", p10, "once")
    write_clip(runtime_dir, runtime, "loaf-to-seated", list(reversed(p10)), "once")
    write_clip(runtime_dir, runtime, "loaf-to-sleep", p11, "once")
    write_clip(runtime_dir, runtime, "sleep-to-loaf", list(reversed(p11)), "once")
    (runtime_dir / "runtime.json").write_text(json.dumps(runtime, indent=2) + "\n")
    report = {
        "source_assets": {key: assets[key]["normalized"]["sha256"] for key in ("P09", "P10", "P11")},
        "clips": {name: {"durations_ms": [duration for _, duration in cells],
                         "playback": runtime["animations"][name]["playback"]}
                  for name, cells in (("loaf-idle", p09), ("seated-to-loaf", p10),
                                      ("loaf-to-seated", list(reversed(p10))),
                                      ("loaf-to-sleep", p11),
                                      ("sleep-to-loaf", list(reversed(p11))))},
        "p11_intermediate_scale": {"factor": scale, "runtime_anchor": list(anchor)},
        "endpoint_sources": {"seated": "m1/sheets/seated-idle.png#frame1",
                             "loaf": "normalized/P09#frame1",
                             "sleep": "m1/sheets/sleeping-idle.png#frame1"},
    }
    (runtime_dir / "m31-validation.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    package(sys.argv[1], sys.argv[2])
