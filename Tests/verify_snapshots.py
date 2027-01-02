"""Synthetic unit checks for ui_snapshots logic.

The snapshot gate itself only runs on macOS after UI tests; these
checks prove its comparison, PNG signature, attachment containment
and record guards on any platform, so a broken gate cannot hide
behind a pending baseline.
"""
import base64
import importlib.util
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "ui_snapshots", root / "Tests/ui_snapshots.py")
snap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(snap)


def entry(value):
    rgb = bytes([value]) * (snap.WIDTH * snap.HEIGHT * 3)
    return {"device": "iPhone", "size": [100, 200],
            "rgb": base64.b64encode(rgb).decode("ascii")}


def bundle(value):
    return {"runner": ["Xcode 1", "Build version 1", "-- iOS 1 --"],
            "snapshots": {name: entry(value) for name in snap.NAMES}}


# Identical signatures pass; a full-contrast flip fails loudly.
snap.compare(bundle(10), bundle(10))
try:
    snap.compare(bundle(255), bundle(0))
except ValueError:
    pass
else:
    raise AssertionError("compare accepted a full-contrast regression")

# A baseline missing entries is rejected, never compared partially.
partial = bundle(10)
del partial["snapshots"][snap.NAMES[0]]
try:
    snap.compare(bundle(10), partial)
except ValueError:
    pass
else:
    raise AssertionError("compare accepted a partial baseline")


def png_bytes(width, height, rgb):
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
            chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    shot = tmp / "shot.png"
    shot.write_bytes(png_bytes(480, 1440, (200, 30, 30)))
    signature = snap.signature(shot)
    assert signature["size"] == [480, 1440]
    decoded = base64.b64decode(signature["rgb"])
    assert len(decoded) == snap.WIDTH * snap.HEIGHT * 3
    assert set(decoded) == {200, 30}

    # Attachment paths escaping the results directory are refused.
    results = tmp / "results"
    (results / "attachments").mkdir(parents=True)
    (results / "environment.txt").write_text(
        "Xcode 1\nBuild version 1\n-- iOS 1 --\n")
    manifest = [{"attachments": [
        {"suggestedHumanReadableName": name + "_0.png",
         "deviceName": "iPhone",
         "exportedFileName": "../shot.png"} for name in snap.NAMES]}]
    (results / "attachments/manifest.json").write_text(json.dumps(manifest))
    try:
        snap.load_snapshots(results)
    except ValueError:
        pass
    else:
        raise AssertionError("load_snapshots accepted an escaping path")

    # Record guards: missing/corrupt baseline and unreviewed record
    # are refused before anything is written.
    tool = [sys.executable, str(root / "Tests/ui_snapshots.py"), "record",
            str(results)]
    env = {k: v for k, v in os.environ.items() if k != "GITHUB_ACTIONS"}
    for baseline, extra in ((tmp / "missing.json",
                             ["--i-reviewed-the-screenshots"]),
                            (tmp / "corrupt.json",
                             ["--i-reviewed-the-screenshots"]),
                            (tmp / "pending.json", [])):
        if baseline.name == "corrupt.json":
            baseline.write_text("{not json")
        if baseline.name == "pending.json":
            baseline.write_text('{"pending_rerecord": true, "snapshots": {}}')
        run = subprocess.run(tool + [str(baseline)] + extra,
                             capture_output=True, text=True, env=env)
        assert run.returncode == 2, (baseline, run.returncode, run.stderr)
        assert "Traceback" not in run.stderr

# Pending-baseline subset comparison reports drift without
# raising, so existing entries stay visible before re-record.
_drift = snap.compare(bundle(255), bundle(0),
                      names=snap.NAMES[:3], fail=False)
assert _drift == list(snap.NAMES[:3]), _drift
assert snap.compare(bundle(10), bundle(10), names=snap.NAMES[:3],
                    fail=False) == []

# Every PNG row filter decodes to the same signature: simulator
# screenshots may use any of them, and only filter 0 was covered.
def _paeth(left, above, corner):
    estimate = left + above - corner
    dl, da, dc = (abs(estimate - left), abs(estimate - above),
                  abs(estimate - corner))
    if dl <= da and dl <= dc:
        return left
    return above if da <= dc else corner


def _filtered_png(width, height, mode):
    rows = [bytes((x * 7 + y * 13) % 256 for x in range(width * 3))
            for y in range(height)]
    raw = bytearray()
    previous = bytes(width * 3)
    for row in rows:
        raw.append(mode)
        for i, value in enumerate(row):
            left = row[i - 3] if i >= 3 else 0
            above = previous[i]
            corner = previous[i - 3] if i >= 3 else 0
            predictor = {0: 0, 1: left, 2: above,
                         3: (left + above) // 2,
                         4: _paeth(left, above, corner)}[mode]
            raw.append((value - predictor) & 255)
        previous = row

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
            chunk(b"IDAT", zlib.compress(bytes(raw))) +
            chunk(b"IEND", b""))


with tempfile.TemporaryDirectory() as tmp:
    signatures = []
    for mode in range(5):
        shot = Path(tmp) / f"filter{mode}.png"
        shot.write_bytes(_filtered_png(192, 288, mode))
        signatures.append(snap.signature(shot)["rgb"])
    assert len(set(signatures)) == 1, "PNG filter decoding diverged"

print("PASS: snapshot compare/signature/containment/record guards")
