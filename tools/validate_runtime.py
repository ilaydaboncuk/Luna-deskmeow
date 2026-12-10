"""Validate the files copied into a standalone DeskLoaf runtime package."""
import json
import sys
from pathlib import Path, PurePosixPath

from PIL import Image


def validate(directory):
    root = Path(directory)
    metadata = json.loads((root / "runtime.json").read_text())
    canvas = metadata.get("canvas_size")
    anchor = metadata.get("anchor")
    if not isinstance(canvas, list) or len(canvas) != 2 or not all(type(x) is int and x > 0 for x in canvas):
        raise ValueError("canvas_size must contain two positive integers")
    if not isinstance(anchor, list) or len(anchor) != 2 or not all(type(x) is int and 0 <= x <= canvas[i] for i, x in enumerate(anchor)):
        raise ValueError("anchor must be a two-pixel coordinate inside the canvas")
    animations = metadata.get("animations", {})
    core = {"seated-idle", "walk-right", "walk-left"}
    walk_transitions = {"stand-right", "stand-left", "sit-right", "sit-left"}
    sleep = {"sleeping-idle", "lie-down", "wake-up"}
    loaf = {"loaf-idle", "seated-to-loaf", "loaf-to-seated"}
    sleep_loaf = {"loaf-to-sleep", "sleep-to-loaf"}
    missing = sorted(core - animations.keys())
    if missing:
        raise ValueError("runtime missing required clips: " + ", ".join(missing))
    for group in (walk_transitions, sleep, loaf, sleep_loaf):
        if group & animations.keys() and not group <= animations.keys():
            raise ValueError("supply all clips in the group: " + ", ".join(sorted(group)))
    if sleep_loaf <= animations.keys() and not sleep | loaf <= animations.keys():
        raise ValueError("sleep/loaf transitions require both sleep and loaf support")
    loop_ids = core | {"sleeping-idle", "loaf-idle"}
    for name, clip in animations.items():
        relative = PurePosixPath(clip["path"])
        path = (root / Path(*relative.parts)).resolve()
        if relative.is_absolute() or not path.is_relative_to(root.resolve()):
            raise ValueError(f"sheet path escapes runtime directory for {name}: {clip['path']}")
        if not path.is_file():
            raise ValueError(f"missing sheet for {name}: {clip['path']}")
        if clip.get("playback") not in ("loop", "once") or not clip.get("frames"):
            raise ValueError(f"{name} needs frames and playback loop or once")
        expected = "loop" if name in loop_ids else "once"
        if clip["playback"] != expected:
            raise ValueError(f"{name} playback must be {expected}")
        with Image.open(path) as sheet:
            sheet_size = sheet.size
            if sheet.mode != "RGBA":
                raise ValueError(f"{name} sheet must be RGBA with transparency")
            if sheet.getchannel("A").getextrema()[0] != 0:
                raise ValueError(f"{name} sheet has no transparent pixels")
        for frame in clip["frames"]:
            rect = frame.get("rect", [])
            if (len(rect) != 4 or any(type(edge) is not int for edge in rect) or rect[0] < 0 or rect[1] < 0 or rect[2] > sheet_size[0] or rect[3] > sheet_size[1]
                    or rect[2] - rect[0] != canvas[0] or rect[3] - rect[1] != canvas[1]
                    or type(frame.get("duration_ms")) is not int or frame["duration_ms"] <= 0):
                raise ValueError(f"invalid frame rectangle or duration in {name}")
    profile = root / "behavior.json"
    if not profile.exists():
        raise ValueError("generic character runtime requires adjacent behavior.json")
    if profile.exists():
        data = json.loads(profile.read_text())
        required = ("seatedSeconds", "sleepSeconds", "stretchAfterWakeChance", "yawnCooldownSeconds",
                    "walkCycles", "walkSourcePixelsPerSecond", "walkWeight", "sleepWeight", "yawnWeight")
        missing = [key for key in required if key not in data]
        if missing:
            raise ValueError("behavior profile missing required fields: " + ", ".join(missing))
        pairs = ("seatedSeconds", "sleepSeconds", "walkCycles")
        if any(not isinstance(data[k], list) or len(data[k]) != 2 or data[k][0] <= 0 or data[k][1] < data[k][0] for k in pairs):
            raise ValueError("behavior duration and walk ranges must be positive [minimum, maximum] pairs")
        if not 0 <= data["stretchAfterWakeChance"] <= 1 or data["walkSourcePixelsPerSecond"] <= 0:
            raise ValueError("behavior chance must be 0...1 and walk speed must be positive")
    return len(animations)


if __name__ == "__main__":
    print(f"PASS: validated {validate(sys.argv[1])} runtime clips")
