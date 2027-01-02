"""Synthetic unit checks for ui_snapshots logic.

The snapshot gate itself only runs on macOS after UI tests; these
checks prove its comparison, PNG signature, attachment containment
and record guards on any platform, so a broken gate cannot hide
behind a pending baseline.
"""
import base64
import hashlib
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

# Drift in only the last pinned name is reported as exactly that
# name (an off-by-one dropping the tail must not pass silently).
_last = bundle(10)
_last["snapshots"][snap.NAMES[-1]] = entry(255)
assert snap.compare(_last, bundle(10), fail=False) == [snap.NAMES[-1]]
try:
    snap.compare(_last, bundle(10))
except ValueError as error:
    assert snap.NAMES[-1] in str(error) and snap.NAMES[0] not in str(error)
else:
    raise AssertionError("compare accepted last-name drift")

# Runner/device/size drift vs an approved baseline fails strict
# comparison; only drift reporting (fail=False) downgrades it to a
# warning, so pending/record previews keep showing the diffs.
for _mutate, _needle in (
        (lambda b: b.update(runner=["Xcode 2", "Build version 2",
                                    "-- iOS 2 --"]), "runtime"),
        (lambda b: b["snapshots"][snap.NAMES[0]].update(device="Other"),
         "device/size"),
        (lambda b: b["snapshots"][snap.NAMES[0]].update(size=[200, 200]),
         "device/size")):
    _drifted = bundle(10)
    _mutate(_drifted)
    assert snap.compare(_drifted, bundle(10), fail=False) == []
    try:
        snap.compare(_drifted, bundle(10))
    except ValueError as error:
        assert _needle in str(error), error
    else:
        raise AssertionError(f"compare accepted environment drift: {_needle}")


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
    env = {k: v for k, v in os.environ.items()
           if k not in ("GITHUB_ACTIONS", "UI_SNAPSHOTS_ALLOW_RECORD")}
    for baseline, extra, needle in (
            (tmp / "missing.json",
             ["--i-reviewed-the-screenshots"], "unreadable"),
            (tmp / "corrupt.json",
             ["--i-reviewed-the-screenshots"], "unreadable"),
            (tmp / "pending.json", [], "--i-reviewed-the-screenshots"),
            # Reviewed but no replace flag: the pending guard itself
            # must be what refuses, not the review guard before it.
            (tmp / "pending.json",
             ["--i-reviewed-the-screenshots"], "pending")):
        if baseline.name == "corrupt.json":
            baseline.write_text("{not json")
        if baseline.name == "pending.json":
            baseline.write_text('{"pending_rerecord": true, "snapshots": {}}')
        run = subprocess.run(tool + [str(baseline)] + extra,
                             capture_output=True, text=True, env=env)
        assert run.returncode == 2, (baseline, run.returncode, run.stderr)
        assert needle in run.stderr, (needle, run.stderr)
        assert "Traceback" not in run.stderr
    # CI record without the explicit allowance is refused even with
    # both review and replace flags present.
    ci_env = dict(env, GITHUB_ACTIONS="true")
    run = subprocess.run(
        tool + [str(tmp / "pending.json"),
                "--i-reviewed-the-screenshots",
                "--replace-pending-baseline"],
        capture_output=True, text=True, env=ci_env)
    assert run.returncode == 2, (run.returncode, run.stderr)
    assert "UI_SNAPSHOTS_ALLOW_RECORD" in run.stderr, run.stderr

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

def _chunk(kind, data, crc_delta=0):
    return (struct.pack(">I", len(data)) + kind + data +
            struct.pack(">I", (zlib.crc32(kind + data) ^ crc_delta)
                        & 0xFFFFFFFF))


def _png_pixels(width, height, pixel, color=2):
    channels = 3 if color == 2 else 4
    raw = b"".join(
        b"\x00" + b"".join(bytes(pixel(x, y)) for x in range(width))
        for y in range(height))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color, 0, 0, 0)
    assert channels == len(pixel(0, 0))
    return (b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr) +
            _chunk(b"IDAT", zlib.compress(raw)) + _chunk(b"IEND", b""))


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    # Non-uniform signature vector. At 192x320 the sampler averages
    # exact 4x4 blocks: x in [4cx, 4cx+4), y in [22+4cy, 22+4cy+4)
    # (top crop 22 rows, bottom crop from row 310). Sentinel rows
    # outside the crop must not leak into the signature.
    def _pixel(x, y):
        if y < 22 or y >= 310:
            return (255, 0, 255)
        cx, cy = x // 4, (y - 22) // 4
        return (cx * 3 + cy + (x % 4), cx + cy * 2, cx + cy)

    shot = tmp / "vector.png"
    shot.write_bytes(_png_pixels(192, 320, _pixel))
    # R averages the +0..3 in-block ramp: base + 24//16 = base + 1.
    expected = bytes(
        value for cy in range(snap.HEIGHT) for cx in range(snap.WIDTH)
        for value in (cx * 3 + cy + 1, cx + cy * 2, cx + cy))
    vector = snap.signature(shot)
    assert vector["size"] == [192, 320]
    assert base64.b64decode(vector["rgb"]) == expected, "signature vector"

    # Opaque RGBA signs like the same RGB image; any alpha below
    # 255 (including in the cropped tail) is rejected.
    rgba = tmp / "rgba.png"
    rgba.write_bytes(_png_pixels(192, 320, lambda x, y: (10, 20, 30, 255),
                                 color=6))
    rgb_shot = tmp / "rgb.png"
    rgb_shot.write_bytes(png_bytes(192, 320, (10, 20, 30)))
    assert snap.signature(rgba)["rgb"] == snap.signature(rgb_shot)["rgb"]

    ihdr = struct.pack(">IIBBBBB", 192, 320, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + bytes((10, 20, 30)) * 192
                   for _ in range(320))
    compressed = zlib.compress(raw)
    head = b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr)
    tail = _chunk(b"IEND", b"")
    bad_pngs = {
        "bad-crc": head + _chunk(b"IDAT", compressed, crc_delta=1) + tail,
        "missing-iend": head + _chunk(b"IDAT", compressed),
        "trailing-after-iend": head + _chunk(b"IDAT", compressed) + tail
                               + b"x",
        "iccp": head + _chunk(b"iCCP", b"p\x00\x00" + zlib.compress(b"x"))
                + _chunk(b"IDAT", compressed) + tail,
        "gama": head + _chunk(b"gAMA", struct.pack(">I", 45455))
                + _chunk(b"IDAT", compressed) + tail,
        "trns": head + _chunk(b"tRNS", b"\x00\x00" * 3)
                + _chunk(b"IDAT", compressed) + tail,
        "ihdr-not-first": b"\x89PNG\r\n\x1a\n" + _chunk(b"tEXt", b"k\x00v")
                          + head[8:] + _chunk(b"IDAT", compressed) + tail,
        "duplicate-ihdr": head + _chunk(b"IHDR", ihdr)
                          + _chunk(b"IDAT", compressed) + tail,
        "split-idat": head + _chunk(b"IDAT", compressed[:10])
                      + _chunk(b"tEXt", b"k\x00v")
                      + _chunk(b"IDAT", compressed[10:]) + tail,
        "plte-after-idat": head + _chunk(b"IDAT", compressed)
                           + _chunk(b"PLTE", b"\x00\x00\x00") + tail,
        "unknown-critical": head + _chunk(b"ABCD", b"")
                            + _chunk(b"IDAT", compressed) + tail,
        "truncated": (head + _chunk(b"IDAT", compressed) + tail)[:-5],
        "alpha-tail": _png_pixels(
            192, 320,
            lambda x, y: (10, 20, 30, 0 if y == 319 else 255), color=6),
        "alpha-254": _png_pixels(
            192, 320,
            lambda x, y: (10, 20, 30, 254 if (x, y) == (0, 100) else 255),
            color=6),
    }
    for label, data in bad_pngs.items():
        bad = tmp / f"{label}.png"
        bad.write_bytes(data)
        try:
            snap.signature(bad)
        except ValueError:
            pass
        else:
            raise AssertionError(f"signature accepted bad PNG: {label}")


def _manifest_results(parent, label, entries):
    results = parent / label
    (results / "attachments").mkdir(parents=True)
    (results / "environment.txt").write_text(
        "Xcode 1\nBuild version 1\n-- iOS 1 --\n")
    manifest = [{"attachments": [
        {"suggestedHumanReadableName": suggested,
         "deviceName": device,
         "exportedFileName": exported}
        for suggested, exported, device, _ in entries]}]
    (results / "attachments/manifest.json").write_text(json.dumps(manifest))
    for _, exported, _, data in entries:
        if data is not None:
            (results / "attachments" / exported).write_bytes(data)
    return results


def _manifest_entries():
    return [[name + "_0.png", f"shot{index}.png", "iPhone",
             png_bytes(192, 320, (index * 20 % 256, 30, 30))]
            for index, name in enumerate(snap.NAMES)]


with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    good = _manifest_results(tmp, "good", _manifest_entries())
    loaded = snap.load_snapshots(good)
    assert len(loaded["snapshots"]) == len(snap.NAMES)
    assert {e["device"] for e in loaded["snapshots"].values()} == {"iPhone"}
    assert {tuple(e["size"]) for e in loaded["snapshots"].values()} == \
        {(192, 320)}

    def _rejected(label, mutate):
        entries = _manifest_entries()
        mutate(entries)
        results = _manifest_results(tmp, label, entries)
        try:
            snap.load_snapshots(results)
        except ValueError:
            return
        raise AssertionError(f"load_snapshots accepted manifest: {label}")

    _rejected("missing", lambda e: e.pop())
    _rejected("duplicate-exported",
              lambda e: e[1].__setitem__(1, e[0][1]))
    _rejected("duplicate-content",
              lambda e: e[1].__setitem__(3, e[0][3]))
    _rejected("suffix-retry",
              lambda e: e[0].__setitem__(
                  0, snap.NAMES[0] + "_0_retry.png"))
    _rejected("suffix-alpha",
              lambda e: e[0].__setitem__(0, snap.NAMES[0] + "_x.png"))
    _rejected("mixed-device", lambda e: e[3].__setitem__(2, "Other"))
    _rejected("mixed-size",
              lambda e: e[3].__setitem__(
                  3, png_bytes(96, 320, (200, 30, 30))))

    # Record over an approved baseline: replace flag required,
    # candidate hash pinned when given, drift printed on success.
    tool = [sys.executable, str(root / "Tests/ui_snapshots.py"), "record",
            str(good)]
    env = {k: v for k, v in os.environ.items()
           if k not in ("GITHUB_ACTIONS", "UI_SNAPSHOTS_ALLOW_RECORD")}
    approved = tmp / "approved.json"
    approved.write_text(json.dumps(bundle(10)))
    before = approved.read_text()
    payload = json.dumps(loaded, indent=2, sort_keys=True) + "\n"
    digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
    for extra, needle in (
            (["--i-reviewed-the-screenshots"], "approved"),
            (["--i-reviewed-the-screenshots", "--replace-pending-baseline",
              "--expected-candidate-sha256", "0" * 64], "candidate sha256"),
            (["--i-reviewed-the-screenshots", "--replace-pending-baseline",
              "--expected-candidate-sha256", "xyz"],
             "--expected-candidate-sha256")):
        run = subprocess.run(tool + [str(approved)] + extra,
                             capture_output=True, text=True, env=env)
        assert run.returncode == 2, (extra, run.returncode, run.stderr)
        assert needle in run.stderr, (needle, run.stderr)
        assert approved.read_text() == before, "refused record rewrote baseline"
    run = subprocess.run(
        tool + [str(approved), "--i-reviewed-the-screenshots",
                "--replace-pending-baseline",
                "--expected-candidate-sha256", digest],
        capture_output=True, text=True, env=env)
    assert run.returncode == 0, (run.returncode, run.stderr)
    assert "drift vs existing baseline:" in run.stdout, run.stdout
    assert f"candidate-sha256={digest}" in run.stdout, run.stdout
    assert approved.read_text() == payload

print("PASS: snapshot compare/signature/containment/record guards")
