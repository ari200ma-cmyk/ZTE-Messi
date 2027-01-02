if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_snapshots.py (no arguments)')
"""Synthetic unit checks for ui_snapshots logic.

The snapshot gate itself only runs on macOS after UI tests; these
checks prove its comparison, PNG signature, attachment containment
and record guards on any platform, so a broken gate cannot hide
behind a pending baseline.
"""
import base64
import contextlib
import hashlib
import importlib.util
import io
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
    # Distinct rgb per screen: duplicate signatures are rejected
    # by validate_baseline. The first byte carries the index
    # (0 for NAMES[0], keeping threshold sums exact there).
    snapshots = {}
    for index, name in enumerate(snap.NAMES):
        rgb = bytearray([value]) * (snap.WIDTH * snap.HEIGHT * 3)
        rgb[0] = index
        snapshots[name] = {
            "device": "iPhone", "size": [100, 200],
            "rgb": base64.b64encode(bytes(rgb)).decode("ascii")}
    return {"runner": ["Xcode 16.2", "Build version 16C5032a",
                "-- iOS 18.2 --"],
            "snapshots": snapshots}


# Strict JSON: duplicate keys and non-finite constants/numbers
# are malformed gate input, never last-one-wins or a float inf.
for _bad_json in ('{"a": 1, "a": 2}', '{"a": {"b": 1, "b": 2}}',
                  '{"a": NaN}', '{"a": Infinity}',
                  '{"a": -Infinity}', '{"a": 1e999}'):
    try:
        snap.strict_json_loads(_bad_json)
    except ValueError:
        pass
    else:
        raise AssertionError(f"strict_json_loads accepted {_bad_json}")
assert snap.strict_json_loads('{"a": [1, 2.5, true, null]}') == \
    {"a": [1, 2.5, True, None]}

# Identical signatures pass; a full-contrast flip fails loudly.
# Metrics print at 6 decimals with both thresholds beside them.
_printed = io.StringIO()
with contextlib.redirect_stdout(_printed):
    snap.compare(bundle(10), bundle(10))
assert "mean 0.000000 (threshold 0.025000)" in _printed.getvalue()
assert "largest horizontal band 0.000000 (threshold 0.060000)" \
    in _printed.getvalue()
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
        "Xcode 16.2\nBuild version 16C5032a\n-- iOS 18.2 --\n")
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
           if k not in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                         "JENKINS_URL",
                         "UI_SNAPSHOTS_ALLOW_RECORD")}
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
            baseline.write_text(json.dumps(
                {"pending_rerecord": True,
                 "snapshots": {snap.NAMES[0]: entry(10)}}))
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
        shot.write_bytes(_filtered_png(192, 320, mode))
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
        "trns-used": head + _chunk(b"tRNS", b"\x00\x0a\x00\x14\x00\x1e")
                + _chunk(b"IDAT", compressed) + tail,
        # Colour-management / metadata chunks are rejected like
        # iCCP/gAMA: they change rendering or smuggle metadata.
        "srgb": head + _chunk(b"sRGB", b"\x00")
                + _chunk(b"IDAT", compressed) + tail,
        "chrm": head + _chunk(b"cHRM", b"\x00" * 32)
                + _chunk(b"IDAT", compressed) + tail,
        "exif": head + _chunk(b"eXIf", b"MM\x00*")
                + _chunk(b"IDAT", compressed) + tail,
        # Known-chunk payload lengths are validated (RGB = type 2:
        # sBIT 3 bytes, bKGD 6 bytes; tIME 7; pHYs 9; PLTE RGB
        # triples; hIST needs a preceding PLTE).
        "plte-not-triples": head + _chunk(b"PLTE", b"\x00\x00")
                            + _chunk(b"IDAT", compressed) + tail,
        "sbit-wrong-length": head + _chunk(b"sBIT", b"\x08\x08")
                             + _chunk(b"IDAT", compressed) + tail,
        "bkgd-wrong-length": head + _chunk(b"bKGD", b"\x00\x00")
                             + _chunk(b"IDAT", compressed) + tail,
        "hist-without-plte": head + _chunk(b"hIST", b"\x00\x01")
                             + _chunk(b"IDAT", compressed) + tail,
        "hist-wrong-length": head + _chunk(b"PLTE", b"\x00\x00\x00")
                             + _chunk(b"hIST", b"\x00\x01\x00\x02")
                             + _chunk(b"IDAT", compressed) + tail,
        "time-wrong-length": head + _chunk(b"IDAT", compressed)
                             + _chunk(b"tIME", b"\x07\xe9\x01") + tail,
        "phys-wrong-length": head + _chunk(b"pHYs", b"\x00" * 8)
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
        "Xcode 16.2\nBuild version 16C5032a\n-- iOS 18.2 --\n")
    manifest = [{"attachments": [
        {"suggestedHumanReadableName": suggested,
         "deviceName": device,
         "exportedFileName": exported}
        for suggested, exported, device, _ in entries]}]
    (results / "attachments/manifest.json").write_text(json.dumps(manifest))
    for _, exported, _, data in entries:
        if data is not None:
            target = results / "attachments" / exported
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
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
    # An attachment that is not a pinned snapshot name (a foreign
    # capture mixed into the export) is rejected, not ignored.
    _rejected("extra-attachment",
              lambda e: e.append(
                  ["extra_0.png", "extra.png", "iPhone",
                   png_bytes(192, 320, (1, 2, 3))]))

    # BOM-prefixed manifest/environment load via utf-8-sig; a
    # duplicate-key manifest is rejected by the strict loader.
    bom = _manifest_results(tmp, "bom", _manifest_entries())
    for _name in ("attachments/manifest.json", "environment.txt"):
        _path = bom / _name
        _path.write_bytes(b"\xef\xbb\xbf" + _path.read_bytes())
    assert len(snap.load_snapshots(bom)["snapshots"]) == len(snap.NAMES)
    dup = _manifest_results(tmp, "dup-keys", _manifest_entries())
    (dup / "attachments/manifest.json").write_text(
        '{"attachments": [], "attachments": []}')
    try:
        snap.load_snapshots(dup)
    except ValueError as error:
        assert "duplicate" in str(error), error
    else:
        raise AssertionError("load_snapshots accepted duplicate keys")

    # pending_rerecord must be a literal boolean: a truthy string
    # or number must not downgrade verify to a warning, in either
    # mode, and record flags are refused in verify mode.
    _env = {k: v for k, v in os.environ.items()
            if k not in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                         "JENKINS_URL",
                         "UI_SNAPSHOTS_ALLOW_RECORD")}
    for _pending in ('"yes"', '1'):
        _baseline = tmp / "pending-nonbool.json"
        _baseline.write_text(
            '{"pending_rerecord": ' + _pending + ', "snapshots": '
            + json.dumps({snap.NAMES[0]: entry(10)}) + '}')
        for _mode, _extra in (("verify", []),
                              ("record", ["--i-reviewed-the-screenshots",
                                          "--replace-pending-baseline"])):
            run = subprocess.run(
                [sys.executable, str(root / "Tests/ui_snapshots.py"),
                 _mode, str(good), str(_baseline)] + _extra,
                capture_output=True, text=True, env=_env)
            assert run.returncode in (1, 2), (_mode, run.returncode,
                                              run.stderr)
            assert "pending_rerecord must be a boolean" in run.stderr, \
                (_mode, run.stderr)
            assert "Traceback" not in run.stderr
    for _flag in ("--replace-pending-baseline",
                  "--i-reviewed-the-screenshots",
                  "--expected-candidate-sha256=" + "0" * 64):
        run = subprocess.run(
            [sys.executable, str(root / "Tests/ui_snapshots.py"),
             "verify", str(good), str(tmp / "pending-nonbool.json"),
             _flag], capture_output=True, text=True, env=_env)
        assert run.returncode == 2, (_flag, run.returncode, run.stderr)
        assert "only valid for record" in run.stderr, run.stderr
    # Record guard with a BOM baseline reaches the pending refusal
    # (utf-8-sig), and invalid UTF-8 / duplicate keys are a clean
    # refusal, never a traceback.
    _bom_baseline = tmp / "bom-baseline.json"
    _bom_baseline.write_bytes(b'\xef\xbb\xbf' + json.dumps(
        {"pending_rerecord": True,
         "snapshots": {snap.NAMES[0]: entry(10)}}).encode("utf-8"))
    _bad_baseline = tmp / "bad-utf8.json"
    _bad_baseline.write_bytes(b"\xff\xfe{not utf-8")
    _dup_baseline = tmp / "dup-baseline.json"
    _dup_baseline.write_text('{"snapshots": {}, "snapshots": {}}')
    for _baseline, _needle in ((_bom_baseline, "pending"),
                               (_bad_baseline, "unreadable"),
                               (_dup_baseline, "unreadable")):
        run = subprocess.run(
            [sys.executable, str(root / "Tests/ui_snapshots.py"),
             "record", str(good), str(_baseline),
             "--i-reviewed-the-screenshots"],
            capture_output=True, text=True, env=_env)
        assert run.returncode == 2, (_baseline, run.returncode, run.stderr)
        assert _needle in run.stderr, (_needle, run.stderr)
        assert "Traceback" not in run.stderr

    # Record over an approved baseline: replace flag required,
    # candidate hash pinned when given, drift printed on success.
    tool = [sys.executable, str(root / "Tests/ui_snapshots.py"), "record",
            str(good)]
    env = {k: v for k, v in os.environ.items()
           if k not in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                         "JENKINS_URL",
                         "UI_SNAPSHOTS_ALLOW_RECORD")}
    approved = tmp / "approved.json"
    approved.write_text(json.dumps(bundle(10)))
    before = approved.read_text(encoding='utf-8')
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
        assert approved.read_text(encoding='utf-8') == before, "refused record rewrote baseline"
    run = subprocess.run(
        tool + [str(approved), "--i-reviewed-the-screenshots",
                "--replace-pending-baseline",
                "--expected-candidate-sha256", digest],
        capture_output=True, text=True, env=env)
    assert run.returncode == 0, (run.returncode, run.stderr)
    assert "drift vs existing baseline:" in run.stdout, run.stdout
    assert f"candidate-sha256={digest}" in run.stdout, run.stdout
    assert approved.read_text(encoding='utf-8') == payload

# ---- Hardening groups 1-12 (synthetic, platform independent) ----
_clean_env = {k: v for k, v in os.environ.items()
              if k not in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                         "JENKINS_URL",
                         "UI_SNAPSHOTS_ALLOW_RECORD")}


def _run_tool(mode, results, baseline, extra=(), env_extra=None):
    env = dict(_clean_env, **(env_extra or {}))
    return subprocess.run(
        [sys.executable, str(root / "Tests/ui_snapshots.py"),
         mode, str(results), str(baseline)] + list(extra),
        capture_output=True, text=True, env=env)


def _expect_value_error(label, thunk):
    try:
        thunk()
    except ValueError:
        return
    raise AssertionError(f"accepted invalid input: {label}")


# Group 12 (threshold boundaries): sums landing exactly on / one
# unit past each threshold prove the denominator is 255. Mean:
# 0.025 * 10368 * 255 = 66096 exactly. Band: 0.060 * 2592 * 255
# = 39657.6, so 39657 passes and 39658 fails.
def _rgb_entry(rgb):
    return {"device": "iPhone", "size": [100, 200],
            "rgb": base64.b64encode(bytes(rgb)).decode("ascii")}


def _one_name_bundle(rgb):
    data = bundle(0)
    data["snapshots"][snap.NAMES[0]] = _rgb_entry(rgb)
    return data


_total = snap.WIDTH * snap.HEIGHT * 3
_mean_exact = bytearray([6]) * _total
for _i in range(3888):
    _mean_exact[_i] = 7
assert sum(_mean_exact) == 66096
_printed = io.StringIO()
with contextlib.redirect_stdout(_printed):
    assert snap.compare(_one_name_bundle(_mean_exact), bundle(0),
                        names=(snap.NAMES[0],)) == []
assert "mean 0.025000 (threshold 0.025000)" in _printed.getvalue()
_mean_over = bytearray(_mean_exact)
_mean_over[5000] = 7
assert sum(_mean_over) == 66097
_expect_value_error(
    "mean one unit over threshold",
    lambda: snap.compare(_one_name_bundle(_mean_over), bundle(0),
                         names=(snap.NAMES[0],)))
_stripe = _total // snap.REGIONS
_band_under = bytearray(_total)
for _i in range(_stripe):
    _band_under[_i] = 15
for _i in range(777):
    _band_under[_i] = 16
assert sum(_band_under) == 39657
_printed = io.StringIO()
with contextlib.redirect_stdout(_printed):
    assert snap.compare(_one_name_bundle(_band_under), bundle(0),
                        names=(snap.NAMES[0],)) == []
assert "largest horizontal band 0.059999 (threshold 0.060000)" \
    in _printed.getvalue(), _printed.getvalue()
_band_over = bytearray(_band_under)
_band_over[777] = 16
assert sum(_band_over) == 39658
_expect_value_error(
    "band one unit over threshold",
    lambda: snap.compare(_one_name_bundle(_band_over), bundle(0),
                         names=(snap.NAMES[0],)))

# Group 7 (strict JSON depth): the explicit MAX_JSON_DEPTH
# pre-scan rejects deep nesting on every interpreter, including
# builds whose json parser accepts it without RecursionError
# (build #58). Exactly at the cap parses; one past it, nested
# objects, and mixed brackets are refused; brackets inside
# strings (even after escaped quotes) never count.
_expect_value_error("deeply nested JSON",
                    lambda: snap.strict_json_loads(
                        "[" * 20000 + "]" * 20000))
_expect_value_error("JSON one past depth cap",
                    lambda: snap.strict_json_loads(
                        "[" * (snap.MAX_JSON_DEPTH + 1)
                        + "]" * (snap.MAX_JSON_DEPTH + 1)))
_expect_value_error("deeply nested JSON objects",
                    lambda: snap.strict_json_loads(
                        '{"a":' * (snap.MAX_JSON_DEPTH + 1) + "1"
                        + "}" * (snap.MAX_JSON_DEPTH + 1)))
_at_cap = snap.strict_json_loads(
    "[" * snap.MAX_JSON_DEPTH + "]" * snap.MAX_JSON_DEPTH)
for _ in range(snap.MAX_JSON_DEPTH - 1):
    _at_cap = _at_cap[0]
assert _at_cap == []
assert snap.strict_json_loads(
    '{"a": "' + "[" * 5000 + '\\"' + "{" * 5000 + '"}') == \
    {"a": "[" * 5000 + '"' + "{" * 5000}

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)

    # Group 2: atomic write never follows a planted .tmp symlink,
    # and a refusing before_replace leaves target and directory
    # exactly as they were (no temp left behind).
    _target = tmp / "candidate.json"
    _target.write_text("old")
    _victim = tmp / "victim.txt"
    _victim.write_text("keep")
    (_tmp_link := tmp / "candidate.json.tmp").symlink_to(_victim)
    snap.atomic_write_bytes(_target, b"new")
    assert _target.read_text(encoding='utf-8') == "new"
    assert _victim.read_text(encoding='utf-8') == "keep" and _tmp_link.is_symlink()

    def _refuse():
        raise ValueError("changed since guard")
    try:
        snap.atomic_write_bytes(_target, b"newer", before_replace=_refuse)
    except ValueError:
        pass
    else:
        raise AssertionError("atomic write ignored before_replace refusal")
    assert _target.read_text(encoding='utf-8') == "new"
    assert sorted(p.name for p in tmp.iterdir()) == [
        "candidate.json", "candidate.json.tmp", "victim.txt"]

    # Groups 1/4/7: decoded-content digest, sample-point
    # distinctness, regular-file and pixel caps.
    _plain = tmp / "plain.png"
    _plain.write_bytes(png_bytes(192, 320, (10, 20, 30)))
    _ihdr = struct.pack(">IIBBBBB", 192, 320, 8, 2, 0, 0, 0)
    _raw = b"".join(b"\x00" + bytes((10, 20, 30)) * 192
                    for _ in range(320))
    _with_text = tmp / "with-text.png"
    _with_text.write_bytes(
        b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", _ihdr)
        + _chunk(b"tEXt", b"Comment\x00same pixels")
        + _chunk(b"IDAT", zlib.compress(_raw)) + _chunk(b"IEND", b""))
    _rgba_same = tmp / "rgba-same.png"
    _rgba_same.write_bytes(_png_pixels(
        192, 320, lambda x, y: (10, 20, 30, 255), color=6))
    _digests = {snap._signature_and_digest(p)[1]
                for p in (_plain, _with_text, _rgba_same)}
    assert len(_digests) == 1, "decoded digest depends on file encoding"
    _bigger = tmp / "bigger.png"
    _bigger.write_bytes(png_bytes(384, 640, (10, 20, 30)))
    assert snap._signature_and_digest(_bigger)[1] not in _digests, \
        "decoded digest ignores dimensions"
    _entry0, _ = snap._signature_and_digest(_plain)
    assert set(_entry0) == {"size", "rgb"}, "digest stored in entry"

    for _label, _size in (("narrow", (96, 320)), ("short", (192, 288))):
        _small = tmp / f"{_label}.png"
        _small.write_bytes(png_bytes(_size[0], _size[1], (1, 2, 3)))
        _expect_value_error(f"sample points collapse: {_label}",
                            lambda p=_small: snap.signature(p))

    _link = tmp / "link.png"
    _link.symlink_to(_plain)
    _expect_value_error("symlink PNG", lambda: snap.signature(_link))
    _expect_value_error("directory PNG", lambda: snap.signature(tmp))
    _saved_cap = snap.MAX_PNG_BYTES
    snap.MAX_PNG_BYTES = 10
    try:
        _expect_value_error("PNG size cap", lambda: snap.signature(_plain))
    finally:
        snap.MAX_PNG_BYTES = _saved_cap
    _huge = tmp / "huge.png"
    _huge.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", struct.pack(">IIBBBBB", 4000, 3000,
                                      8, 2, 0, 0, 0))
        + _chunk(b"IDAT", zlib.compress(b"\x00"))
        + _chunk(b"IEND", b""))
    try:
        snap.signature(_huge)
    except ValueError as error:
        assert "pixel" in str(error), error
    else:
        raise AssertionError("signature accepted over pixel cap")

    # Group 5: chunk allowlist, value ranges and ordering.
    def _inserted(before, color=2, pixel=(10, 20, 30)):
        channels = 3 if color == 2 else 4
        ihdr = struct.pack(">IIBBBBB", 192, 320, 8, color, 0, 0, 0)
        raw = b"".join(b"\x00" + bytes(pixel) * 192 for _ in range(320))
        assert channels == len(pixel)
        return (b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr) + before
                + _chunk(b"IDAT", zlib.compress(raw))
                + _chunk(b"IEND", b""))

    _samples = lambda *values: struct.pack(">" + "H" * len(values), *values)
    _allowed_chunks = {
        "text-twice": _chunk(b"tEXt", b"k\x00v")
                      + _chunk(b"tEXt", b"Other Key\x00text"),
        "sbit-plte-bkgd-hist": _chunk(b"sBIT", bytes([8, 8, 8]))
                      + _chunk(b"PLTE", bytes([0, 0, 0]))
                      + _chunk(b"bKGD", _samples(10, 20, 30))
                      + _chunk(b"hIST", _samples(1)),
        "phys-unit-0": _chunk(b"pHYs", struct.pack(">IIB", 2835, 2835, 0)),
        "phys-unit-1": _chunk(b"pHYs", struct.pack(">IIB", 2835, 2835, 1)),
        "time-valid": _chunk(b"tIME", struct.pack(">HBBBBB",
                                                  2027, 1, 2, 3, 4, 5)),
        "trns-unused": _chunk(b"tRNS", _samples(1, 2, 3)),
    }
    for _label, _data in _allowed_chunks.items():
        _shot = tmp / f"allowed-{_label}.png"
        _shot.write_bytes(_inserted(_data))
        assert snap.signature(_shot)["size"] == [192, 320], _label
    _rejected_chunks = {
        "cicp": _inserted(_chunk(b"cICP", b"\x00" * 4)),
        "mdcv": _inserted(_chunk(b"mDCV", b"\x00" * 24)),
        "splt": _inserted(_chunk(b"sPLT", b"name\x00\x08")),
        "itxt": _inserted(_chunk(b"iTXt", b"k\x00\x00\x00\x00\x00v")),
        "ztxt": _inserted(_chunk(b"zTXt", b"k\x00\x00"
                                         + zlib.compress(b"v"))),
        "unknown-ancillary": _inserted(_chunk(b"vpAg", b"\x00")),
        "sbit-zero": _inserted(_chunk(b"sBIT", bytes([0, 8, 8]))),
        "sbit-nine": _inserted(_chunk(b"sBIT", bytes([9, 8, 8]))),
        "sbit-after-plte": _inserted(
            _chunk(b"PLTE", bytes([0, 0, 0]))
            + _chunk(b"sBIT", bytes([8, 8, 8]))),
        "bkgd-256": _inserted(
            _chunk(b"PLTE", bytes([0, 0, 0]))
            + _chunk(b"bKGD", _samples(256, 0, 0))),
        "bkgd-before-plte": _inserted(
            _chunk(b"bKGD", _samples(10, 20, 30))
            + _chunk(b"PLTE", bytes([0, 0, 0]))),
        "phys-unit-2": _inserted(
            _chunk(b"pHYs", struct.pack(">IIB", 2835, 2835, 2))),
        "text-no-nul": _inserted(_chunk(b"tEXt", b"keywordvalue")),
        "text-empty-keyword": _inserted(_chunk(b"tEXt", b"\x00value")),
        "text-long-keyword": _inserted(
            _chunk(b"tEXt", b"k" * 80 + b"\x00value")),
        "text-double-nul": _inserted(_chunk(b"tEXt", b"k\x00v\x00x")),
        "text-double-space": _inserted(_chunk(b"tEXt", b"a  b\x00v")),
        "trns-wrong-length": _inserted(_chunk(b"tRNS", b"\x00" * 4)),
        "trns-256": _inserted(_chunk(b"tRNS", _samples(256, 0, 0))),
        "trns-used": _inserted(_chunk(b"tRNS", _samples(10, 20, 30))),
        "trns-rgba": _inserted(_chunk(b"tRNS", _samples(1, 2, 3)),
                               color=6, pixel=(10, 20, 30, 255)),
    }
    for _label, _values in (("time-month-13", (2027, 13, 2, 3, 4, 5)),
                            ("time-day-0", (2027, 1, 0, 3, 4, 5)),
                            ("time-hour-24", (2027, 1, 2, 24, 4, 5)),
                            ("time-minute-60", (2027, 1, 2, 3, 60, 5)),
                            ("time-second-61", (2027, 1, 2, 3, 4, 61))):
        _rejected_chunks[_label] = _inserted(
            _chunk(b"tIME", struct.pack(">HBBBBB", *_values)))
    for _label, _data in _rejected_chunks.items():
        _shot = tmp / f"rejected-{_label}.png"
        _shot.write_bytes(_data)
        _expect_value_error(f"PNG chunk {_label}",
                            lambda p=_shot: snap.signature(p))

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    _good = _manifest_results(tmp, "good", _manifest_entries())
    _loaded = snap.load_snapshots(_good)
    assert all(set(e) == {"device", "size", "rgb"}
               for e in _loaded["snapshots"].values()), \
        "duplicate digest leaked into baseline entries"

    # Group 3: runner is one line of each kind, in order, strict.
    _valid_env = "Xcode 16.2\nBuild version 16C5032a\n-- iOS 18.2 --\n"
    _extra_lines = _manifest_results(tmp, "env-extra", _manifest_entries())
    (_extra_lines / "environment.txt").write_text(
        "Simulator boot log\n" + _valid_env + "done\n")
    assert snap.load_snapshots(_extra_lines)["runner"] == [
        "Xcode 16.2", "Build version 16C5032a", "-- iOS 18.2 --"]
    for _index, _env in enumerate((
            "Xcode 16.2\nXcode 16.2\nBuild version 16C5032a\n"
            "-- iOS 18.2 --\n",                       # duplicate
            "Build version 16C5032a\nXcode 16.2\n-- iOS 18.2 --\n",
            "Xcode 16.2\n-- iOS 18.2 --\nBuild version 16C5032a\n",
            "Xcode 16\nBuild version 16C5032a\n-- iOS 18.2 --\n",
            "Xcode 16.2.1.4\nBuild version 16C5032a\n-- iOS 18.2 --\n",
            "Xcode 16.2\nBuild version\n-- iOS 18.2 --\n",
            "Xcode 16.2\nBuild version 16C 5032a\n-- iOS 18.2 --\n",
            "Xcode 16.2\nBuild version 16C5032a\n-- iOS 18 --\n",
            "Xcode 16.2\nBuild version 16C5032a\niOS 18.2\n",
            "Xcode 16.2\nBuild version 16C5032a\n")):  # missing iOS
        _results = _manifest_results(tmp, f"env-bad-{_index}",
                                     _manifest_entries())
        (_results / "environment.txt").write_text(_env)
        _expect_value_error(f"runner variant {_index}",
                            lambda r=_results: snap.load_snapshots(r))

    # Group 6: actual attachment files (recursive) must match the
    # manifest set exactly; a nested exported name is legitimate.
    _nested_entries = _manifest_entries()
    _nested_entries[0][1] = "sub/shot0.png"
    _nested = _manifest_results(tmp, "nested-ok", _nested_entries)
    assert len(snap.load_snapshots(_nested)["snapshots"]) == len(snap.NAMES)
    for _label, _mutate in (
            ("extra-flat", lambda r: (r / "attachments/extra.png")
             .write_bytes(png_bytes(192, 320, (1, 1, 1)))),
            ("extra-nested", lambda r: (
                (r / "attachments/sub").mkdir(),
                (r / "attachments/sub/extra.png")
                .write_bytes(png_bytes(192, 320, (1, 1, 1))))),
            ("extra-symlink", lambda r: (r / "attachments/extra.png")
             .symlink_to(r / "attachments/shot0.png"))):
        _results = _manifest_results(tmp, _label, _manifest_entries())
        _mutate(_results)
        _expect_value_error(_label,
                            lambda r=_results: snap.load_snapshots(r))
    _missing_entries = _manifest_entries()
    _missing_entries[0][3] = None
    _missing = _manifest_results(tmp, "missing-file", _missing_entries)
    _expect_value_error("missing exported file",
                        lambda: snap.load_snapshots(_missing))

    # Group 1 at load level: same decoded pixels, different file
    # bytes (opaque RGBA vs RGB) still count as a duplicate.
    _dup_entries = _manifest_entries()
    _dup_entries[1][3] = _png_pixels(
        192, 320, lambda x, y: (0, 30, 30, 255), color=6)
    assert _dup_entries[1][3] != _dup_entries[0][3]
    _dup = _manifest_results(tmp, "dup-decoded", _dup_entries)
    _expect_value_error("duplicate decoded content",
                        lambda: snap.load_snapshots(_dup))

    # Group 7 at load level: symlink manifest, oversized
    # manifest/environment are refused before parsing.
    _link_manifest = _manifest_results(tmp, "link-manifest",
                                       _manifest_entries())
    _real_manifest = tmp / "real-manifest.json"
    _real_manifest.write_bytes(
        (_link_manifest / "attachments/manifest.json").read_bytes())
    (_link_manifest / "attachments/manifest.json").unlink()
    (_link_manifest / "attachments/manifest.json").symlink_to(_real_manifest)
    _expect_value_error("symlink manifest",
                        lambda: snap.load_snapshots(_link_manifest))
    _big_manifest = _manifest_results(tmp, "big-manifest",
                                      _manifest_entries())
    (_big_manifest / "attachments/manifest.json").write_bytes(
        b" " * (snap.MAX_MANIFEST_BYTES + 1))
    _expect_value_error("oversized manifest",
                        lambda: snap.load_snapshots(_big_manifest))
    _big_env = _manifest_results(tmp, "big-env", _manifest_entries())
    (_big_env / "environment.txt").write_bytes(
        b"x" * (snap.MAX_ENVIRONMENT_BYTES + 1))
    _expect_value_error("oversized environment",
                        lambda: snap.load_snapshots(_big_env))

    # Group 9: strict baseline schema before comparison, in both
    # modes; group 7 baseline regular-file/cap/depth refusals.
    def _schema_rejected(label, mutate, mode="verify", extra=(), rc=1):
        data = json.loads(json.dumps(_loaded))
        mutate(data)
        baseline = tmp / f"schema-{label}.json"
        baseline.write_text(json.dumps(data))
        run = _run_tool(mode, _good, baseline, extra)
        assert run.returncode == rc, (label, run.returncode, run.stderr)
        assert "Traceback" not in run.stderr, (label, run.stderr)
        return run

    _first = snap.NAMES[0]
    for _label, _mutate in (
            ("extra-top", lambda d: d.update(extra=1)),
            ("missing-runner", lambda d: d.pop("runner")),
            ("runner-malformed",
             lambda d: d["runner"].__setitem__(0, "Xcode 16")),
            ("missing-snapshot", lambda d: d["snapshots"].pop(_first)),
            ("extra-snapshot",
             lambda d: d["snapshots"].update(extra=dict(
                 d["snapshots"][_first]))),
            ("entry-extra-key",
             lambda d: d["snapshots"][_first].update(extra=1)),
            ("entry-missing-key",
             lambda d: d["snapshots"][_first].pop("rgb")),
            ("size-bool",
             lambda d: d["snapshots"][_first].update(size=[True, 320])),
            ("size-float",
             lambda d: d["snapshots"][_first].update(size=[192.0, 320])),
            ("size-string",
             lambda d: d["snapshots"][_first].update(size=["192", 320])),
            ("size-three",
             lambda d: d["snapshots"][_first].update(size=[192, 320, 3])),
            ("device-int",
             lambda d: d["snapshots"][_first].update(device=7)),
            ("device-empty",
             lambda d: d["snapshots"][_first].update(device="")),
            ("rgb-newline", lambda d: d["snapshots"][_first].update(
                rgb=d["snapshots"][_first]["rgb"][:10] + "\n"
                + d["snapshots"][_first]["rgb"][10:])),
            ("rgb-padding", lambda d: d["snapshots"][_first].update(
                rgb=d["snapshots"][_first]["rgb"] + "=")),
            ("rgb-short", lambda d: d["snapshots"][_first].update(
                rgb=base64.b64encode(b"0123456789").decode("ascii")))):
        _schema_rejected(_label, _mutate)
    _run = _schema_rejected(
        "record-extra-top", lambda d: d.update(extra=1), mode="record",
        extra=("--i-reviewed-the-screenshots",
               "--replace-pending-baseline"), rc=2)
    assert "schema" in _run.stderr, _run.stderr
    # A malformed entry inside a pending subset is refused before
    # any candidate is written.
    _pending_bad_results = _manifest_results(tmp, "pending-bad",
                                             _manifest_entries())
    _pending_bad = {"pending_rerecord": True, "runner": _loaded["runner"],
                    "snapshots": {_first: dict(
                        _loaded["snapshots"][_first], size=[192.0, 320])}}
    _pending_bad_path = tmp / "pending-bad.json"
    _pending_bad_path.write_text(json.dumps(_pending_bad))
    _run = _run_tool("verify", _pending_bad_results, _pending_bad_path)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert not (_pending_bad_results / "recorded-baseline.json").exists()
    for _label, _write in (
            ("symlink", lambda p: p.symlink_to(_pending_bad_path)),
            ("oversized", lambda p: p.write_bytes(
                b" " * (snap.MAX_BASELINE_BYTES + 1))),
            ("deep", lambda p: p.write_text("[" * 20000 + "]" * 20000))):
        _baseline = tmp / f"baseline-{_label}.json"
        _write(_baseline)
        _run = _run_tool("verify", _good, _baseline)
        assert _run.returncode == 1, (_label, _run.returncode, _run.stderr)
        assert "Traceback" not in _run.stderr, (_label, _run.stderr)

    # Groups 8/10/11/12: pending verify succeeds, writes the exact
    # candidate bytes, reports compared/missing/drifted counts and
    # the unified device/size; recording the pending baseline then
    # requires the pinned candidate hash, and so does an approved one.
    _pending = {"pending_rerecord": True, "runner": _loaded["runner"],
                "snapshots": {name: dict(_loaded["snapshots"][name])
                              for name in snap.NAMES[:7]}}
    for _name, _value in ((snap.NAMES[1], 255), (snap.NAMES[4], 254)):
        _pending["snapshots"][_name]["rgb"] = base64.b64encode(
            bytes([_value]) * _total).decode("ascii")
    _pending_path = tmp / "pending.json"
    _pending_path.write_text(json.dumps(_pending))
    _victim = tmp / "candidate-victim.txt"
    _victim.write_text("keep")
    (_good / "recorded-baseline.json.tmp").symlink_to(_victim)
    _run = _run_tool("verify", _good, _pending_path)
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    _payload = json.dumps(_loaded, indent=2, sort_keys=True) + "\n"
    _digest = hashlib.sha256(_payload.encode("utf-8")).hexdigest()
    _candidate = _good / "recorded-baseline.json"
    assert _candidate.read_text(encoding='utf-8') == _payload
    assert hashlib.sha256(_candidate.read_bytes()).hexdigest() == _digest
    assert f"candidate-sha256={_digest}" in _run.stdout, _run.stdout
    assert "compared 7/10 entries, missing 3" in _run.stdout, _run.stdout
    assert "drifted 2" in _run.stdout, _run.stdout
    assert snap.NAMES[1] in _run.stdout and snap.NAMES[-1] in _run.stdout
    assert "no visual comparison ran" not in _run.stdout
    assert "device=iPhone" in _run.stdout, _run.stdout
    assert "size=192x320" in _run.stdout, _run.stdout
    assert _victim.read_text(encoding='utf-8') == "keep"
    _pending_before = _pending_path.read_text(encoding='utf-8')
    for _extra, _needle in (
            (("--i-reviewed-the-screenshots",
              "--replace-pending-baseline"),
             "--expected-candidate-sha256"),
            (("--i-reviewed-the-screenshots",
              "--replace-pending-baseline",
              "--expected-candidate-sha256", "0" * 64),
             "candidate sha256")):
        _run = _run_tool("record", _good, _pending_path, _extra)
        assert _run.returncode == 2, (_extra, _run.returncode, _run.stderr)
        assert _needle in _run.stderr, (_needle, _run.stderr)
        assert _pending_path.read_text(encoding='utf-8') == _pending_before
    _run = _run_tool("record", _good, _pending_path,
                     ("--i-reviewed-the-screenshots",
                      "--replace-pending-baseline",
                      "--expected-candidate-sha256", _digest))
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    assert _pending_path.read_text(encoding='utf-8') == _payload
    assert "device=iPhone" in _run.stdout, _run.stdout
    assert "size=192x320" in _run.stdout, _run.stdout
    _approved_path = tmp / "approved-again.json"
    _approved_path.write_text(_payload)
    _run = _run_tool("record", _good, _approved_path,
                     ("--i-reviewed-the-screenshots",
                      "--replace-pending-baseline"))
    assert _run.returncode == 2, (_run.returncode, _run.stderr)
    assert "--expected-candidate-sha256" in _run.stderr, _run.stderr
    assert _approved_path.read_text(encoding='utf-8') == _payload
    _run = _run_tool("record", _good, _approved_path,
                     ("--i-reviewed-the-screenshots",
                      "--replace-pending-baseline",
                      "--expected-candidate-sha256", _digest))
    assert _run.returncode == 0, (_run.returncode, _run.stderr)

    # Group 8 race: a baseline changed after the record guard
    # (here, while snapshots load) aborts the replace and is left
    # as the interloper wrote it, with no temp file behind.
    _race_path = tmp / "race.json"
    _race_path.write_text(json.dumps(
        {"pending_rerecord": True, "runner": _loaded["runner"],
         "snapshots": {snap.NAMES[0]:
                       dict(_loaded["snapshots"][snap.NAMES[0]])}}))
    _mutated = json.dumps(
        {"pending_rerecord": True,
         "snapshots": {snap.NAMES[0]: entry(11)}})
    _real_load = snap.load_snapshots
    _saved_argv = sys.argv
    _saved_ci = {key: os.environ.pop(key, None)
                 for key in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                             "JENKINS_URL",
                             "UI_SNAPSHOTS_ALLOW_RECORD")}
    snap.load_snapshots = lambda results: (
        _race_path.write_text(_mutated), _loaded)[1]
    sys.argv = ["ui_snapshots.py", "record", str(_good), str(_race_path),
                "--i-reviewed-the-screenshots",
                "--replace-pending-baseline",
                "--expected-candidate-sha256", _digest]
    _stderr = io.StringIO()
    try:
        with contextlib.redirect_stderr(_stderr), \
                contextlib.redirect_stdout(io.StringIO()):
            snap.main()
    except SystemExit as exit_error:
        assert exit_error.code == 1, exit_error.code
    else:
        raise AssertionError("record overwrote a changed baseline")
    finally:
        snap.load_snapshots = _real_load
        sys.argv = _saved_argv
        for _key, _value in _saved_ci.items():
            if _value is not None:
                os.environ[_key] = _value
    assert "baseline changed since the record guard" in _stderr.getvalue()
    assert _race_path.read_text(encoding='utf-8') == _mutated
    assert not list(tmp.glob("race.json.*.tmp")), list(tmp.iterdir())


# ---- Device / symlink / positional / chunk / CLI hardening ----

# Positional gate: one full signature row inverted (48 cells,
# every channel 0->255) is mean 0.013889 / band 0.055556, under
# both average thresholds, and must still fail on strong cells.
_row_flip = bytearray(_total)
for _i in range(snap.WIDTH * 3):
    _row_flip[_i] = 255
_printed = io.StringIO()
with contextlib.redirect_stdout(_printed):
    assert snap.compare(_one_name_bundle(_row_flip), bundle(0),
                        names=(snap.NAMES[0],), fail=False) == \
        [snap.NAMES[0]]
assert "mean 0.013889 (threshold 0.025000)" in _printed.getvalue()
assert "largest horizontal band 0.055556 (threshold 0.060000)" \
    in _printed.getvalue()
assert "strong cells 48 (threshold 24, channel diff >127)" \
    in _printed.getvalue(), _printed.getvalue()
_expect_value_error(
    "full-row flip strict",
    lambda: snap.compare(_one_name_bundle(_row_flip), bundle(0),
                         names=(snap.NAMES[0],)))
# Boundary: 24 strong cells (half a row) pass, 25 fail; a diff of
# exactly 127 is not strong, 128 is.
for _cells, _value, _passes in ((24, 255, True), (25, 255, False),
                                (48, 127, True), (48, 128, False)):
    _rgb = bytearray(_total)
    for _i in range(_cells * 3):
        _rgb[_i] = _value
    if _passes:
        assert snap.compare(_one_name_bundle(_rgb), bundle(0),
                            names=(snap.NAMES[0],)) == [], \
            (_cells, _value)
    else:
        _expect_value_error(
            f"strong cells {_cells} at diff {_value}",
            lambda r=_rgb: snap.compare(_one_name_bundle(r),
                                        bundle(0),
                                        names=(snap.NAMES[0],)))
# Smoothing tolerance kept: 200 cells (50 per band) moving by
# 100 per channel -- far beyond anti-aliasing drift, but under
# half range -- still pass every gate.
_smooth = bytearray(_total)
for _band in range(snap.REGIONS):
    for _k in range(50):
        _cell = _band * (snap.WIDTH * snap.HEIGHT // snap.REGIONS) \
            + _k * 17
        for _channel in range(3):
            _smooth[_cell * 3 + _channel] = 100
assert snap.compare(_one_name_bundle(_smooth), bundle(0),
                    names=(snap.NAMES[0],)) == []

# One device rule: manifest, baseline entry and candidate payload
# all reject the same names, with bounded single-line errors.
for _device in ("iPhone 17 Pro Max", "iPhone", "x" * 128):
    assert snap.validate_device(_device) == _device
for _device in ("", "   ", " iPhone", "iPhone ", "x" * 129,
                "x" * 200000, "::error::boom", "a\nb", "a\rb",
                "a\tb", "a\x7fb", "a\u202eb", "a\u2066b",
                "a\u200fb", "a\ufeffb", "\ud800", "a\udc00b",
                "a\u2028b", 7, None):
    _expect_value_error(f"device {_device!r:.40}",
                        lambda d=_device: snap.validate_device(d))
    _bad_entry = dict(entry(10), device=_device)
    _expect_value_error(
        f"baseline device {_device!r:.40}",
        lambda e=_bad_entry: snap.validate_snapshot_entry(
            snap.NAMES[0], e))
try:
    snap.validate_device("x" * 200000)
except ValueError as _error:
    assert len(str(_error)) < 300, len(str(_error))
    assert "\n" not in str(_error)
try:
    snap.validate_device("::error::boom")
except ValueError as _error:
    assert not str(_error).startswith("::"), _error
_bad_bundle = bundle(10)
for _name in snap.NAMES:
    _bad_bundle["snapshots"][_name]["device"] = "::error::boom"
_expect_value_error("candidate payload invalid device",
                    lambda: snap.candidate_payload(_bad_bundle))
_expect_value_error("validate_baseline invalid device",
                    lambda: snap.validate_baseline(_bad_bundle))
_saved_cap = snap.MAX_BASELINE_BYTES
snap.MAX_BASELINE_BYTES = 10
try:
    _expect_value_error("candidate payload over byte cap",
                        lambda: snap.candidate_payload(bundle(10)))
finally:
    snap.MAX_BASELINE_BYTES = _saved_cap
assert len(snap.candidate_payload(bundle(10))) > 10

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)

    # Chunk semantics: pHYs square non-zero, sBIT all 8, tIME a
    # real calendar date, tEXt control-free with unique keywords.
    def _chunk_png(before):
        ihdr = struct.pack(">IIBBBBB", 192, 320, 8, 2, 0, 0, 0)
        raw = b"".join(b"\x00" + bytes((10, 20, 30)) * 192
                       for _ in range(320))
        return (b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr)
                + before + _chunk(b"IDAT", zlib.compress(raw))
                + _chunk(b"IEND", b""))

    _phys = lambda x, y: _chunk(b"pHYs", struct.pack(">IIB", x, y, 1))
    _time = lambda *v: _chunk(b"tIME", struct.pack(">HBBBBB", *v))
    for _label, _before in (
            ("phys-square", _phys(2835, 2835)),
            ("sbit-8", _chunk(b"sBIT", bytes([8, 8, 8]))),
            ("time-leap-day", _time(2028, 2, 29, 23, 59, 60)),
            ("text-latin1", _chunk(b"tEXt", b"Comment\x00caf\xe9")),
            ("text-distinct-keywords",
             _chunk(b"tEXt", b"Comment\x00a")
             + _chunk(b"tEXt", b"Author\x00b"))):
        _shot = tmp / f"chunk-ok-{_label}.png"
        _shot.write_bytes(_chunk_png(_before))
        assert snap.signature(_shot)["size"] == [192, 320], _label
    for _label, _before in (
            ("phys-non-square", _phys(2835, 1000)),
            ("phys-zero", _phys(0, 0)),
            ("phys-zero-x", _phys(0, 2835)),
            ("sbit-7", _chunk(b"sBIT", bytes([8, 8, 7]))),
            ("sbit-1", _chunk(b"sBIT", bytes([1, 1, 1]))),
            ("time-feb-31", _time(2027, 2, 31, 0, 0, 0)),
            ("time-feb-29-nonleap", _time(2027, 2, 29, 0, 0, 0)),
            ("time-apr-31", _time(2027, 4, 31, 0, 0, 0)),
            ("time-year-0", _time(0, 1, 1, 0, 0, 0)),
            ("time-year-10000", _time(10000, 1, 1, 0, 0, 0)),
            ("text-control", _chunk(b"tEXt", b"k\x00a\x01b")),
            ("text-newline", _chunk(b"tEXt", b"k\x00a\nb")),
            ("text-del", _chunk(b"tEXt", b"k\x00a\x7fb")),
            ("text-c1", _chunk(b"tEXt", b"k\x00a\x85b")),
            ("text-duplicate-keyword",
             _chunk(b"tEXt", b"Comment\x00a")
             + _chunk(b"tEXt", b"Comment\x00b"))):
        _shot = tmp / f"chunk-bad-{_label}.png"
        _shot.write_bytes(_chunk_png(_before))
        _expect_value_error(f"PNG chunk semantics {_label}",
                            lambda p=_shot: snap.signature(p))

    # RGBA row filters Sub/Average/Paeth (and Up/None) decode to
    # the same signature as the RGB image with the same pixels.
    def _rgba_pixel(x, y):
        return ((x * 7 + y * 13) % 256, (x * 3 + y) % 256,
                (x + y * 11) % 256)

    def _filtered_rgba(width, height, mode):
        rows = [b"".join(bytes(_rgba_pixel(x, y) + (255,))
                         for x in range(width))
                for y in range(height)]
        raw = bytearray()
        previous = bytes(width * 4)
        for row in rows:
            raw.append(mode)
            for i, value in enumerate(row):
                left = row[i - 4] if i >= 4 else 0
                above = previous[i]
                corner = previous[i - 4] if i >= 4 else 0
                predictor = {0: 0, 1: left, 2: above,
                             3: (left + above) // 2,
                             4: _paeth(left, above, corner)}[mode]
                raw.append((value - predictor) & 255)
            previous = row
        ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
        return (b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr)
                + _chunk(b"IDAT", zlib.compress(bytes(raw)))
                + _chunk(b"IEND", b""))

    _rgb_shot = tmp / "rgba-filter-rgb.png"
    _rgb_shot.write_bytes(_png_pixels(192, 320, _rgba_pixel))
    _expected_rgb = snap.signature(_rgb_shot)["rgb"]
    for _mode in (1, 3, 4, 2, 0):
        _shot = tmp / f"rgba-filter{_mode}.png"
        _shot.write_bytes(_filtered_rgba(192, 320, _mode))
        assert snap.signature(_shot)["rgb"] == _expected_rgb, _mode

    # Signature vectors at a size not divisible by the sampling
    # grid and at the real baseline size 1320x2868, computed
    # independently from the documented sampling formula.
    def _expected_signature(width, height, pixel):
        top, bottom = height * 7 // 100, height * 97 // 100
        sampling = 4
        xs = [(2 * i + 1) * width // (2 * snap.WIDTH * sampling)
              for i in range(snap.WIDTH * sampling)]
        ys = [top + (2 * i + 1) * (bottom - top)
              // (2 * snap.HEIGHT * sampling)
              for i in range(snap.HEIGHT * sampling)]
        assert len(set(xs)) == len(xs) and len(set(ys)) == len(ys)
        totals = [[0] * (snap.WIDTH * 3) for _ in range(snap.HEIGHT)]
        for index_y, y in enumerate(ys):
            for index_x, x in enumerate(xs):
                for channel, value in enumerate(pixel(x, y)):
                    totals[index_y // sampling][
                        (index_x // sampling) * 3 + channel] += value
        return bytes(value // (sampling * sampling)
                     for row in totals for value in row)

    def _odd_pixel(x, y):
        if y < 23 or y >= 322:
            return (255, 0, 255)
        return ((x * 3 + y) % 256, (x + y * 5) % 256,
                (x // 7 + y // 11) % 256)

    _odd = tmp / "odd-size.png"
    _odd.write_bytes(_png_pixels(200, 333, _odd_pixel))
    _odd_signature = snap.signature(_odd)
    assert _odd_signature["size"] == [200, 333]
    assert base64.b64decode(_odd_signature["rgb"]) == \
        _expected_signature(200, 333, _odd_pixel), "odd-size vector"

    _big_width, _big_height = 1320, 2868
    _big_top = _big_height * 7 // 100
    _big_bottom = _big_height * 97 // 100

    def _big_pixel(x, y):
        if y < _big_top or y >= _big_bottom:
            return (255, 0, 255)
        return (x % 256, y % 256, (x // 256 + y // 256) % 256)

    _template = bytearray(_big_width * 3)
    _template[0::3] = bytes(x % 256 for x in range(_big_width))
    _blue_rows = {}
    _raw = bytearray()
    for _y in range(_big_height):
        _raw.append(0)
        if _y < _big_top or _y >= _big_bottom:
            _raw += bytes((255, 0, 255)) * _big_width
        else:
            _row = bytearray(_template)
            _row[1::3] = bytes([_y % 256]) * _big_width
            _block = _y // 256
            if _block not in _blue_rows:
                _blue_rows[_block] = bytes(
                    (x // 256 + _block) % 256
                    for x in range(_big_width))
            _row[2::3] = _blue_rows[_block]
            _raw += _row
    _big = tmp / "baseline-size.png"
    _big.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", struct.pack(
            ">IIBBBBB", _big_width, _big_height, 8, 2, 0, 0, 0))
        + _chunk(b"IDAT", zlib.compress(bytes(_raw)))
        + _chunk(b"IEND", b""))
    _big_signature = snap.signature(_big)
    assert _big_signature["size"] == [_big_width, _big_height]
    assert base64.b64decode(_big_signature["rgb"]) == \
        _expected_signature(_big_width, _big_height, _big_pixel), \
        "1320x2868 vector"

    # The duplicate digest covers the cropped-out rows too: a
    # difference only above/below the crop keeps the signature
    # but changes the digest; inside the crop both change.
    _base_shot = tmp / "crop-base.png"
    _base_shot.write_bytes(_png_pixels(
        192, 320, lambda x, y: (10, 20, 30)))
    _base_entry, _base_digest = snap._signature_and_digest(_base_shot)
    for _label, _changed_y in (("top", 0), ("bottom", 319)):
        _shot = tmp / f"crop-{_label}.png"
        _shot.write_bytes(_png_pixels(
            192, 320,
            lambda x, y, cy=_changed_y:
                (200, 0, 0) if y == cy else (10, 20, 30)))
        _entry, _digest = snap._signature_and_digest(_shot)
        assert _entry["rgb"] == _base_entry["rgb"], _label
        assert _digest != _base_digest, _label
    _inside = tmp / "crop-inside.png"
    _inside.write_bytes(_png_pixels(
        192, 320,
        lambda x, y: (200, 0, 0) if y == 100 else (10, 20, 30)))
    _entry, _digest = snap._signature_and_digest(_inside)
    assert _entry["rgb"] != _base_entry["rgb"]
    assert _digest != _base_digest

    # A FIFO is rejected without blocking (O_NONBLOCK), and the
    # atomic write fsyncs the destination directory as well as
    # the temp file.
    if hasattr(os, "mkfifo"):
        _fifo = tmp / "fifo.png"
        os.mkfifo(_fifo)
        _expect_value_error("FIFO PNG", lambda: snap.signature(_fifo))
        _expect_value_error(
            "FIFO read_regular_bytes",
            lambda: snap.read_regular_bytes(_fifo, 1024, "FIFO"))
    _fsync_calls = []
    _real_fsync = os.fsync
    os.fsync = lambda fd: _fsync_calls.append(fd)
    try:
        snap.atomic_write_bytes(tmp / "fsync-target.json", b"{}")
    finally:
        os.fsync = _real_fsync
    assert len(_fsync_calls) >= 2, _fsync_calls

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    _good = _manifest_results(tmp, "good", _manifest_entries())
    _loaded = snap.load_snapshots(_good)

    # Manifest deviceName obeys the baseline device rule, so a
    # record can never write a baseline verify rejects; errors
    # stay bounded and single-line.
    for _index, _device in enumerate(
            ("   ", "::error::boom", "x" * 200000, "\ud800",
             " iPhone", "a\n::error::boom")):
        _entries = _manifest_entries()
        for _entry in _entries:
            _entry[2] = _device
        _results = _manifest_results(
            tmp, f"bad-device-{_index}", _entries)
        try:
            snap.load_snapshots(_results)
        except ValueError as _error:
            assert len(str(_error)) < 400, len(str(_error))
            assert "\n::error::" not in str(_error), _error
        else:
            raise AssertionError(
                f"load_snapshots accepted device {_device!r:.40}")

    # A symlink loop (or any symlink) as an exported attachment
    # is a clean ValueError from the lstat check, never a
    # RuntimeError traceback from resolve().
    for _label, _link in (("loop", "shot1.png"),
                          ("self-loop", "shot0.png"),
                          ("outside", None)):
        _results = _manifest_results(tmp, f"link-{_label}",
                                     _manifest_entries())
        _shot0 = _results / "attachments/shot0.png"
        _shot0.unlink()
        if _link is None:
            _outside = tmp / "outside.png"
            _outside.write_bytes(png_bytes(192, 320, (9, 9, 9)))
            _shot0.symlink_to(_outside)
        else:
            _shot0.symlink_to(_link)
            if _label == "loop":
                _shot1 = _results / "attachments/shot1.png"
                _shot1.unlink()
                _shot1.symlink_to("shot0.png")
        try:
            snap.load_snapshots(_results)
        except ValueError as _error:
            assert "symlink" in str(_error), (_label, _error)
        except RuntimeError as _error:
            raise AssertionError(
                f"symlink {_label} escaped as RuntimeError: {_error}")
        else:
            raise AssertionError(f"load_snapshots accepted {_label}")

    # Bounded scan: entry-count and depth caps (directories
    # counted), manifest attachment cap, bounded mismatch and
    # unknown-attachment errors with no CI log injection.
    _many = _manifest_results(tmp, "many-entries",
                              _manifest_entries())
    for _i in range(snap.MAX_ATTACHMENT_ENTRIES + 50):
        (_many / f"attachments/extra{_i}.png").write_bytes(b"")
    try:
        snap.load_snapshots(_many)
    except ValueError as _error:
        assert "entries" in str(_error), _error
        assert len(str(_error)) < 400, len(str(_error))
    else:
        raise AssertionError("load_snapshots scanned unbounded tree")
    _deep = _manifest_results(tmp, "deep-tree", _manifest_entries())
    _nested = _deep / "attachments"
    for _i in range(snap.MAX_ATTACHMENT_DEPTH + 4):
        _nested = _nested / f"level{_i}"
    _nested.mkdir(parents=True)
    try:
        snap.load_snapshots(_deep)
    except ValueError as _error:
        assert "nested deeper" in str(_error), _error
    else:
        raise AssertionError("load_snapshots scanned deep tree")
    _entries = _manifest_entries() * 7
    _capped = _manifest_results(tmp, "manifest-cap", _entries)
    _expect_value_error("manifest attachment cap",
                        lambda: snap.load_snapshots(_capped))
    _entries = _manifest_entries()
    _entries[0][0] = "x" * (snap.MAX_ATTACHMENT_NAME_CHARS + 1)
    _long_name = _manifest_results(tmp, "long-name", _entries)
    try:
        snap.load_snapshots(_long_name)
    except ValueError as _error:
        assert len(str(_error)) < 400, len(str(_error))
    else:
        raise AssertionError("load_snapshots accepted long name")
    _entries = _manifest_entries()
    _entries.append(["x\n::error::boom_0.png", "extra.png",
                     "iPhone", png_bytes(192, 320, (1, 2, 3))])
    _unknown = _manifest_results(tmp, "unknown-inject", _entries)
    try:
        snap.load_snapshots(_unknown)
    except ValueError as _error:
        assert "non-snapshot" in str(_error), _error
        assert "\n::error::" not in str(_error), _error
        assert len(str(_error)) < 400, len(str(_error))
    else:
        raise AssertionError("load_snapshots accepted unknown name")
    _extra = _manifest_results(tmp, "many-extra", _manifest_entries())
    for _i in range(50):
        (_extra / "attachments"
         / (f"extra{_i}-" + "y" * 180 + ".png")).write_bytes(b"")
    try:
        snap.load_snapshots(_extra)
    except ValueError as _error:
        assert "50 item(s)" in str(_error), _error
        assert len(str(_error)) < 600, len(str(_error))
    else:
        raise AssertionError("load_snapshots accepted extra files")

    # CLI verify, strict end to end: identical baseline passes;
    # a one-row flip, device drift and an invalid device in the
    # baseline all fail cleanly with no traceback or injection.
    _strict = tmp / "strict.json"
    _strict.write_text(json.dumps(_loaded))
    _run = _run_tool("verify", _good, _strict)
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    assert _run.stdout.count("strong cells 0") == len(snap.NAMES), \
        _run.stdout
    _flipped = json.loads(json.dumps(_loaded))
    _rgb = bytearray(base64.b64decode(
        _flipped["snapshots"][snap.NAMES[0]]["rgb"]))
    for _i in range(snap.WIDTH * 3):
        _rgb[_i] = 255 - _rgb[_i]
    _flipped["snapshots"][snap.NAMES[0]]["rgb"] = \
        base64.b64encode(bytes(_rgb)).decode("ascii")
    _flipped_path = tmp / "strict-row-flip.json"
    _flipped_path.write_text(json.dumps(_flipped))
    _run = _run_tool("verify", _good, _flipped_path)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert snap.NAMES[0] in _run.stderr, _run.stderr
    assert "Traceback" not in _run.stderr
    for _label, _device in (("drift", "Other"),
                            ("invalid", "::error::boom"),
                            ("surrogate", "\ud800")):
        _data = json.loads(json.dumps(_loaded))
        for _name in snap.NAMES:
            _data["snapshots"][_name]["device"] = _device
        _path = tmp / f"strict-device-{_label}.json"
        _path.write_text(json.dumps(_data))
        _run = _run_tool("verify", _good, _path)
        assert _run.returncode == 1, (_label, _run.returncode,
                                      _run.stderr)
        assert "Traceback" not in _run.stderr, (_label, _run.stderr)
        assert not any(line.startswith("::error::")
                       for line in _run.stderr.splitlines()), \
            (_label, _run.stderr)
        assert all(len(line) < 700
                   for line in _run.stderr.splitlines()), \
            (_label, _run.stderr)

    # An invalid actual at record time is a refusal (exit 1,
    # baseline untouched), not a drift warning; an oversized
    # candidate is refused before the candidate file is written.
    _approved = tmp / "approved-invalid-actual.json"
    _approved.write_text(json.dumps(_loaded))
    _approved_before = _approved.read_text(encoding='utf-8')
    _real_load = snap.load_snapshots
    _saved_argv = sys.argv
    _saved_ci = {key: os.environ.pop(key, None)
                 for key in ("CI", "GITHUB_ACTIONS", "GITLAB_CI",
                             "JENKINS_URL",
                             "UI_SNAPSHOTS_ALLOW_RECORD")}
    snap.load_snapshots = lambda results: _bad_bundle
    sys.argv = ["ui_snapshots.py", "record", str(_good),
                str(_approved), "--i-reviewed-the-screenshots",
                "--replace-pending-baseline",
                "--expected-candidate-sha256", "0" * 64]
    _stderr = io.StringIO()
    try:
        with contextlib.redirect_stderr(_stderr), \
                contextlib.redirect_stdout(io.StringIO()):
            snap.main()
    except SystemExit as _exit:
        assert _exit.code == 1, _exit.code
    else:
        raise AssertionError("record accepted an invalid actual")
    finally:
        snap.load_snapshots = _real_load
        sys.argv = _saved_argv
        for _key, _value in _saved_ci.items():
            if _value is not None:
                os.environ[_key] = _value
    assert "device" in _stderr.getvalue(), _stderr.getvalue()
    assert "warning: drift" not in _stderr.getvalue()
    assert _approved.read_text(encoding='utf-8') == _approved_before

    _pending_small = tmp / "pending-small.json"
    _pending_small.write_text(json.dumps(
        {"pending_rerecord": True, "runner": _loaded["runner"],
         "snapshots": {snap.NAMES[0]:
                       dict(_loaded["snapshots"][snap.NAMES[0]])}}))
    assert not (_good / "recorded-baseline.json").exists()
    _saved_cap = snap.MAX_BASELINE_BYTES
    snap.MAX_BASELINE_BYTES = 10000
    sys.argv = ["ui_snapshots.py", "verify", str(_good),
                str(_pending_small)]
    try:
        with contextlib.redirect_stderr(io.StringIO()), \
                contextlib.redirect_stdout(io.StringIO()):
            snap.main()
    except SystemExit as _exit:
        assert _exit.code == 1, _exit.code
    else:
        raise AssertionError("oversized candidate was written")
    finally:
        snap.MAX_BASELINE_BYTES = _saved_cap
        sys.argv = _saved_argv
    assert not (_good / "recorded-baseline.json").exists()

# ---- Snapshot-gate hardening: candidate/pending/runner/CI ----
# 1/2/6: candidate==baseline refused, empty pending rejected,
# complete pending fails verify, candidate write failure warns.
# 3: three-segment versions, bounded digits/lines, strip first.
# 4/5: every CI marker blocks record; the pin is always required.
# 7/8/9/10: ascii stdout, atomic mode/prefix, duplicate rgb,
# manifest path normalisation. 11/13: -O and argv guards.
# 14: synthetic IPA for verify_ipa + duplicate plist/JSON keys.
assert snap.parse_runner(
    ["  Xcode 16.2.1  ", "\tBuild version 16C5032a",
     " -- iOS 18.2.1 -- "]) == [
        "Xcode 16.2.1", "Build version 16C5032a", "-- iOS 18.2.1 --"]
for _bad_runner in (
        ["Xcode 1234.2", "Build version 16C5032a", "-- iOS 18.2 --"],
        ["Xcode 16.2", "Build version " + "A" * 33, "-- iOS 18.2 --"],
        ["Xcode 16.2", "Build version 16C5032a", "-- iOS 18.2.1.4 --"],
        ["Xcode 16.2", "Build version 16C5032a",
         "-- iOS " + "1" * 60 + " --"]):
    _expect_value_error(f"runner bounds {_bad_runner[0]}",
                        lambda r=_bad_runner: snap.validate_runner(r))
_expect_value_error(
    "empty pending baseline",
    lambda: snap.validate_baseline(
        {"pending_rerecord": True, "snapshots": {}}))
_dup_rgb = bundle(10)
_dup_rgb["snapshots"][snap.NAMES[1]]["rgb"] = \
    _dup_rgb["snapshots"][snap.NAMES[0]]["rgb"]
_expect_value_error("duplicate rgb in baseline",
                    lambda: snap.validate_baseline(_dup_rgb))
assert snap.ci_record_blocked({}) == []
assert snap.ci_record_blocked(
    {"CI": "false", "GITHUB_ACTIONS": "FALSE",
     "GITLAB_CI": "", "JENKINS_URL": " False "}) == []
assert snap.ci_record_blocked({"CI": "0"}) == ["CI"]
assert snap.normalize_manifest_path("./shot.png") == "shot.png"
assert snap.normalize_manifest_path("sub//./shot.png") == "sub/shot.png"
for _bad_path in ("../shot.png", "sub/../shot.png", "/shot.png",
                  ".", "./", ""):
    _expect_value_error(f"manifest path {_bad_path!r}",
                        lambda p=_bad_path:
                        snap.normalize_manifest_path(p))

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    _good = _manifest_results(tmp, "good", _manifest_entries())
    _loaded = snap.load_snapshots(_good)
    _pending7 = {"pending_rerecord": True, "runner": _loaded["runner"],
                 "snapshots": {name: dict(_loaded["snapshots"][name])
                               for name in snap.NAMES[:7]}}
    _pending_path = tmp / "pending7.json"
    _pending_path.write_text(json.dumps(_pending7))
    # Current-shape pending (7/10) still verifies with a warning.
    _run = _run_tool("verify", _good, _pending_path)
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    assert "compared 7/10 entries" in _run.stdout, _run.stdout
    (_good / "recorded-baseline.json").unlink()

    # 1: baseline placed at the candidate path (or hard-linked
    # to it) is refused and left byte-identical.
    _candidate = _good / "recorded-baseline.json"
    _candidate.write_text(json.dumps(_pending7))
    _before = _candidate.read_bytes()
    _run = _run_tool("verify", _good, _candidate)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert "baseline file itself" in _run.stderr, _run.stderr
    assert _candidate.read_bytes() == _before
    _hardlink = tmp / "hardlinked-baseline.json"
    os.link(_candidate, _hardlink)
    _run = _run_tool("verify", _good, _hardlink)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert _candidate.read_bytes() == _before
    _candidate.unlink()

    # 2: empty pending and complete pending both fail verify;
    # the complete one writes no candidate.
    _empty_path = tmp / "pending-empty.json"
    _empty_path.write_text(
        '{"pending_rerecord": true, "snapshots": {}}')
    _run = _run_tool("verify", _good, _empty_path)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert "must not be empty" in _run.stderr, _run.stderr
    _complete = dict(_loaded, pending_rerecord=True)
    _complete_path = tmp / "pending-complete.json"
    _complete_path.write_text(json.dumps(_complete))
    _run = _run_tool("verify", _good, _complete_path)
    assert _run.returncode == 1, (_run.returncode, _run.stderr)
    assert "pending baseline is complete" in _run.stderr, _run.stderr
    assert not _candidate.exists()

    # 6: candidate path occupied by a directory: explicit
    # warning, digest still printed, verify still succeeds.
    _candidate.mkdir()
    _run = _run_tool("verify", _good, _pending_path)
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    assert "candidate baseline could not be written" in _run.stdout, \
        _run.stdout
    assert "candidate-sha256=" in _run.stdout, _run.stdout
    assert "compared 7/10 entries" in _run.stdout, _run.stdout
    _candidate.rmdir()

    # 4: each CI marker blocks record; false/empty do not; the
    # explicit allowance overrides. No replace flag is passed,
    # so an unblocked record reaches the pending refusal.
    for _var in snap.CI_ENV_VARS:
        for _value in ("true", "1", "yes", "https://ci.example/"):
            _run = _run_tool(
                "record", _good, _pending_path,
                ("--i-reviewed-the-screenshots",),
                env_extra={_var: _value})
            assert _run.returncode == 2, (_var, _value, _run.stderr)
            assert "UI_SNAPSHOTS_ALLOW_RECORD" in _run.stderr, \
                (_var, _value, _run.stderr)
        for _value in ("false", "FALSE", ""):
            _run = _run_tool(
                "record", _good, _pending_path,
                ("--i-reviewed-the-screenshots",),
                env_extra={_var: _value})
            assert "pending" in _run.stderr, (_var, _value, _run.stderr)
            assert "UI_SNAPSHOTS_ALLOW_RECORD" not in _run.stderr
    _run = _run_tool("record", _good, _pending_path,
                     ("--i-reviewed-the-screenshots",),
                     env_extra={"CI": "true",
                                "UI_SNAPSHOTS_ALLOW_RECORD": "1"})
    assert "pending" in _run.stderr, _run.stderr

    # 10: ./ and // spellings load; a normalised duplicate and
    # escaping spellings are rejected.
    _entries = _manifest_entries()
    _entries[0][1] = "./shot0.png"
    _entries[1][1] = "sub//shot1.png"
    _normalised = _manifest_results(tmp, "normalised", _entries)
    assert len(snap.load_snapshots(_normalised)["snapshots"]) == \
        len(snap.NAMES)
    for _label, _exported in (("dup-normalised", "./shot0.png"),
                              ("escape", "../shot1.png"),
                              ("absolute", "/shot1.png"),
                              ("dotdot-inside", "sub/../shot1.png")):
        _entries = _manifest_entries()
        _entries[1][1] = _exported
        if _label in ("escape", "absolute"):
            _entries[1][3] = None  # never write outside the tree
        _results = _manifest_results(tmp, _label, _entries)
        _expect_value_error(
            f"manifest path {_label}",
            lambda r=_results: snap.load_snapshots(r))

    # 8: atomic write drops setuid/sticky/group-write and a
    # long target name still fits the temp-name limit.
    _mode_target = tmp / "mode.json"
    _mode_target.write_text("old")
    os.chmod(_mode_target, 0o7777)
    snap.atomic_write_bytes(_mode_target, b"new")
    _mode = _mode_target.stat().st_mode & 0o7777
    assert _mode == 0o755, oct(_mode)
    _long_target = tmp / ("x" * 240 + ".json")
    snap.atomic_write_bytes(_long_target, b"{}")
    assert _long_target.read_bytes() == b"{}"

    # 7: non-UTF-8 stdout prints the device name escaped
    # instead of crashing the pending verdict.
    _entries = _manifest_entries()
    for _entry in _entries:
        _entry[2] = "iPhone é"
    _ascii_results = _manifest_results(tmp, "ascii-stdout", _entries)
    _ascii_loaded = snap.load_snapshots(_ascii_results)
    _ascii_pending = {
        "pending_rerecord": True, "runner": _ascii_loaded["runner"],
        "snapshots": {name: dict(_ascii_loaded["snapshots"][name])
                      for name in snap.NAMES[:7]}}
    _ascii_path = tmp / "pending-ascii.json"
    _ascii_path.write_text(json.dumps(_ascii_pending))
    _run = _run_tool("verify", _ascii_results, _ascii_path,
                     env_extra={"PYTHONIOENCODING": "ascii"})
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    assert "device=iPhone \\xe9" in _run.stdout, _run.stdout

# 11/13: every verify gate refuses -O and stray arguments
# (build.sh calls them with no arguments; verify_ipa with one).
for _script in sorted((root / "Tests").glob("verify_*.py")):
    _run = subprocess.run([sys.executable, "-O", str(_script)],
                          capture_output=True, text=True,
                          env=_clean_env)
    assert _run.returncode != 0, (_script.name, _run.stdout)
    assert "PYTHONOPTIMIZE" in _run.stderr, (_script.name, _run.stderr)
    if _script.name != "verify_ipa.py":  # one argument is its usage
        _run = subprocess.run([sys.executable, str(_script), "extra"],
                              capture_output=True, text=True,
                              env=_clean_env)
        assert _run.returncode != 0, (_script.name, _run.stdout)
        assert "usage:" in _run.stderr, (_script.name, _run.stderr)
for _argv in ([], ["a.ipa", "b.ipa"]):
    _run = subprocess.run(
        [sys.executable, str(root / "Tests/verify_ipa.py")] + _argv,
        capture_output=True, text=True, env=_clean_env)
    assert _run.returncode == 2, (_argv, _run.returncode, _run.stderr)
_run = subprocess.run(
    [sys.executable, str(root / "Tests/artifact_path.py"), "extra"],
    capture_output=True, text=True, env=_clean_env)
assert _run.returncode == 2, (_run.returncode, _run.stderr)

# 14: duplicate plist keys after entity decoding (XML and
# binary), same key in different dicts allowed.
_spec = importlib.util.spec_from_file_location(
    "artifact_path", root / "Tests/artifact_path.py")
_artifact = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_artifact)
_xml_dup = (b'<?xml version="1.0"?><plist version="1.0"><dict>'
            b'<key>CFBundleVersion</key><string>1</string>'
            b'<key>&#67;FBundleVersion</key><string>2</string>'
            b'</dict></plist>')
_expect_value_error(
    "entity-duplicate plist key",
    lambda: _artifact.assert_no_duplicate_plist_keys(_xml_dup))
_xml_nested = (b'<?xml version="1.0"?><plist version="1.0"><dict>'
               b'<key>a</key><dict><key>x</key><true/></dict>'
               b'<key>b</key><dict><key>x</key><false/></dict>'
               b'</dict></plist>')
_artifact.assert_no_duplicate_plist_keys(_xml_nested)
import plistlib as _plistlib
_binary = _plistlib.dumps({"a": {"x": 1}, "b": {"x": 2}},
                          fmt=_plistlib.FMT_BINARY)
_artifact.assert_no_duplicate_plist_keys(_binary)
_binary_dup = bytearray(_plistlib.dumps({"a": 1, "b": 2},
                                        fmt=_plistlib.FMT_BINARY))
_binary_dup[_binary_dup.index(b"b")] = ord("a")
_expect_value_error(
    "binary-duplicate plist key",
    lambda: _artifact.assert_no_duplicate_plist_keys(bytes(_binary_dup)))

# 14: synthetic IPA end to end through verify_ipa.
import zipfile as _zipfile
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    _source_plist = _plistlib.loads(
        (root / "ZTEControl/Info.plist").read_bytes())
    # Mirror the real bundled plist exactly: source keys plus
    # every generated key Xcode/actool add (values as in the
    # shipped 0.8.8 IPA), so verify_ipa's generated-key gate is
    # exercised here instead of first failing on macOS (build
    # 66: CFBundleIcons~ipad/UIRequiredDeviceCapabilities were
    # absent from this fixture and from the gate's allowlist).
    _bundle_plist = dict(
        _source_plist,
        CFBundleExecutable="ZTEControl",
        CFBundleIdentifier="com.nasser.ztecontrol",
        CFBundleName="ZTEControl",
        BuildMachineOSBuild="25A000",
        CFBundleIcons={"CFBundlePrimaryIcon": {
            "CFBundleIconFiles": ["AppIcon60x60"],
            "CFBundleIconName": "AppIcon"}},
        **{"CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {
            "CFBundleIconFiles": ["AppIcon60x60",
                                  "AppIcon76x76"]}}},
        CFBundleSupportedPlatforms=["iPhoneOS"],
        DTCompiler="com.apple.compilers.llvm.clang.1_0",
        DTPlatformBuild="25A000", DTPlatformName="iphoneos",
        DTPlatformVersion="26.0", DTSDKBuild="25A000",
        DTSDKName="iphoneos26.0", DTXcode="2600",
        DTXcodeBuild="17A000",
        UIDeviceFamily=[1], MinimumOSVersion="16.0",
        UIRequiredDeviceCapabilities=["arm64"])

    def _macho(text_off=0, text_size=None, entryoff=100,
               segname=b"__TEXT"):
        cmds = b""
        total = 32 + 72 + 24 + 24
        if text_size is None:
            text_size = total
        cmds += struct.pack(
            "<II16sQQQQIIII", 0x19, 72,
            segname.ljust(16, b"\0"), 0, text_size,
            text_off, text_size, 7, 5, 0, 0)
        cmds += struct.pack("<IIIIII", 0x32, 24, 2, 16 << 16,
                            26 << 16, 0)
        cmds += struct.pack("<IIQQ", 0x80000028, 24, entryoff, 0)
        header = struct.pack("<IIIIIIII", 0xFEEDFACF, 0x0100000C,
                             0, 2, 3, len(cmds), 0, 0)
        return header + cmds

    def _icon_png(px):
        # Minimal PNG header: signature + CgBI (as actool emits)
        # + IHDR at the generated size; verify_ipa checks the
        # signature and IHDR dimensions only.
        def _chunk(kind, data):
            return (struct.pack(">I", len(data)) + kind + data
                    + b"\0\0\0\0")
        return (b"\x89PNG\r\n\x1a\n" + _chunk(b"CgBI", b"\0" * 4)
                + _chunk(b"IHDR", struct.pack(
                    ">IIBBBBB", px, px, 8, 6, 0, 0, 0)))

    def _ipa(label, **overrides):
        files = {
            "Payload/ZTEControl.app/ZTEControl": _macho(),
            "Payload/ZTEControl.app/Info.plist":
                _plistlib.dumps(_bundle_plist,
                                fmt=_plistlib.FMT_BINARY),
            "Payload/ZTEControl.app/Assets.car": b"car",
            "Payload/ZTEControl.app/PkgInfo": b"APPL????",
            "Payload/ZTEControl.app/AppIcon60x60@2x.png":
                _icon_png(120),
            "Payload/ZTEControl.app/AppIcon76x76@2x~ipad.png":
                _icon_png(152),
            "Payload/ZTEControl.app/GameServers.json":
                (root / "ZTEControl/GameServers.json").read_bytes(),
            "Payload/ZTEControl.app/PrivacyInfo.xcprivacy":
                (root / "ZTEControl/PrivacyInfo.xcprivacy").read_bytes(),
        }
        files.update(overrides)
        path = tmp / label / Path(_artifact.artifact_path()).name
        path.parent.mkdir(parents=True, exist_ok=True)
        with _zipfile.ZipFile(path, "w") as archive:
            for name in ("Payload/", "Payload/ZTEControl.app/"):
                info = _zipfile.ZipInfo(name)
                info.external_attr = 0o40755 << 16
                archive.writestr(info, b"")
            for name, data in files.items():
                if data is None:
                    continue
                info = _zipfile.ZipInfo(name)
                mode = 0o100755 if name.endswith("/ZTEControl") \
                    else 0o100644
                info.external_attr = mode << 16
                archive.writestr(info, data)
        return path

    def _verify_ipa(path):
        return subprocess.run(
            [sys.executable, str(root / "Tests/verify_ipa.py"),
             str(path)], capture_output=True, text=True,
            env=_clean_env)

    _run = _verify_ipa(_ipa("good"))
    assert _run.returncode == 0, (_run.returncode, _run.stderr)
    _app = "Payload/ZTEControl.app/"

    def _plist_variant(drop=(), **changes):
        variant = dict(_bundle_plist, **changes)
        for key in drop:
            variant.pop(key, None)
        return _plistlib.dumps(variant, fmt=_plistlib.FMT_BINARY)
    _bad_ipas = {
        "no-text": {_app + "ZTEControl": _macho(segname=b"__DATA")},
        "text-outside": {_app + "ZTEControl":
                         _macho(text_size=10 ** 6)},
        "entry-outside": {_app + "ZTEControl":
                          _macho(entryoff=10 ** 6)},
        "empty-assets": {_app + "Assets.car": b""},
        "empty-pkginfo": {_app + "PkgInfo": b""},
        "missing-pkginfo": {_app + "PkgInfo": None},
        "missing-icon": {_app + "AppIcon60x60@2x.png": None},
        "icon-wrong-size": {_app + "AppIcon60x60@2x.png":
                            _icon_png(60)},
        "icon-not-png": {_app + "AppIcon76x76@2x~ipad.png":
                         b"not a png"},
        "dup-plist-key": {_app + "Info.plist": _xml_dup},
        "dup-json-key": {_app + "GameServers.json":
                         b'{"schemaVersion": 1, "schemaVersion": 1}'},
        "missing-generated-key": {_app + "Info.plist":
            _plist_variant(drop=("CFBundleIcons~ipad",))},
        "missing-capabilities": {_app + "Info.plist":
            _plist_variant(drop=("UIRequiredDeviceCapabilities",))},
        "extra-plist-key": {_app + "Info.plist":
            _plist_variant(CFBundleIconName="AppIcon")},
        "wrong-icon-dict": {_app + "Info.plist":
            _plist_variant(CFBundleIcons={"CFBundlePrimaryIcon": {
                "CFBundleIconFiles": ["AppIcon60x60"]}})},
        "wrong-capabilities": {_app + "Info.plist":
            _plist_variant(
                UIRequiredDeviceCapabilities=["arm64", "telephony"])},
    }
    for _label, _overrides in _bad_ipas.items():
        _run = _verify_ipa(_ipa(_label, **_overrides))
        assert _run.returncode != 0, (_label, _run.stdout)

print("PASS: snapshot compare/signature/containment/record guards "
      "+ hardening groups 1-12 + device/symlink/positional/"
      "chunk/CLI hardening + candidate/pending/runner/CI/IPA hardening")
