import argparse
import os
import base64
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import zlib

WIDTH, HEIGHT, REGIONS = 48, 72, 4
NAMES = (
    "home-430pt-arabic-offline",
    "rtl-bands-430pt-applied",
    "rtl-cells-430pt-neighbors",
    "rtl-antenna-430pt-carriers",
    "rtl-band-shortcuts-320pt-accessibility2",
    "rtl-band-grid-320pt-accessibility2",
    "rtl-antenna-320pt-partial-reading",
    "rtl-services-430pt",
    "rtl-settings-430pt",
    "rtl-admin-430pt-settings",
)


def strict_json_loads(text):
    """Parse JSON strictly: no duplicate keys, no NaN/Infinity.

    Shared by every manifest/baseline read here and by
    verify_review.py. Python's default parser silently keeps the
    last duplicate key and accepts the non-standard NaN/Infinity
    constants (and overflowing floats such as 1e999); a gate input
    carrying any of those is malformed, not a value to guess at.
    """
    def no_duplicates(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate JSON key {key!r}")
            result[key] = value
        return result

    def reject_constant(constant):
        raise ValueError(f"non-finite JSON constant {constant}")

    def finite_float(token):
        value = float(token)
        if not math.isfinite(value):
            raise ValueError(f"non-finite JSON number {token}")
        return value

    return json.loads(text, object_pairs_hook=no_duplicates,
                      parse_constant=reject_constant,
                      parse_float=finite_float)


def paeth(left, above, corner):
    estimate = left + above - corner
    dl = abs(estimate - left)
    da = abs(estimate - above)
    dc = abs(estimate - corner)
    if dl <= da and dl <= dc:
        return left
    return above if da <= dc else corner


def png_rows(png):
    data = png.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Expected a PNG screenshot: {png}")
    # Strict chunk walk: a corrupt or colour-managed container must
    # fail here, not sign silently. iCCP/gAMA/sRGB/cHRM change how
    # the same RGB bytes render, tRNS adds transparency the RGB
    # signature cannot see, and eXIf carries metadata no simulator
    # screenshot attachment should smuggle past the gate.
    rejected = {b"iCCP", b"gAMA", b"tRNS", b"sRGB", b"cHRM", b"eXIf"}
    before_idat = {b"PLTE", b"bKGD", b"hIST", b"pHYs", b"sBIT", b"sPLT"}
    singletons = {b"IHDR", b"PLTE", b"bKGD", b"hIST", b"pHYs",
                  b"sBIT", b"tIME", b"IEND"}
    known_critical = {b"IHDR", b"PLTE", b"IDAT", b"IEND"}
    # Fixed payload lengths for the known ancillary chunks whose
    # size depends on the IHDR colour type (PNG spec table):
    # sBIT holds one byte per channel, bKGD a palette index or a
    # grey/RGB background sample.
    sbit_lengths = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
    bkgd_lengths = {0: 2, 2: 6, 3: 1, 4: 2, 6: 6}
    compressed = bytearray()
    seen = []
    ihdr = None
    color_type = None
    plte_length = None
    offset = 8
    while True:
        if offset + 12 > len(data):
            raise ValueError(f"Truncated PNG chunk (missing IEND?) in {png}")
        length, kind = struct.unpack_from(">I4s", data, offset)
        if length > 0x7FFFFFFF or offset + 12 + length > len(data):
            raise ValueError(f"Truncated PNG chunk in {png}")
        if not kind.isalpha() or not kind[2:3].isupper():
            raise ValueError(f"Invalid PNG chunk type {kind!r} in {png}")
        payload = data[offset + 8:offset + 8 + length]
        crc, = struct.unpack_from(">I", data, offset + 8 + length)
        if zlib.crc32(kind + payload) & 0xFFFFFFFF != crc:
            raise ValueError(
                f"PNG chunk CRC mismatch ({kind.decode('ascii')}) in {png}")
        if not seen and kind != b"IHDR":
            raise ValueError(f"First PNG chunk is not IHDR in {png}")
        if kind in rejected:
            raise ValueError(
                f"Unexpected PNG chunk {kind.decode('ascii')} in screenshot {png}")
        if kind[:1].isupper() and kind not in known_critical:
            raise ValueError(
                f"Unknown critical PNG chunk {kind.decode('ascii')} in {png}")
        if kind in singletons and kind in seen:
            raise ValueError(
                f"Duplicate PNG chunk {kind.decode('ascii')} in {png}")
        if kind in before_idat and b"IDAT" in seen:
            raise ValueError(
                f"PNG chunk {kind.decode('ascii')} after IDAT in {png}")
        if kind == b"IDAT" and b"IDAT" in seen and seen[-1] != b"IDAT":
            raise ValueError(f"Non-consecutive IDAT chunks in {png}")
        if kind == b"IHDR":
            if length != 13:
                raise ValueError(f"Malformed IHDR chunk in {png}")
            ihdr = payload
            color_type = payload[9]
        elif kind == b"PLTE":
            # 1-256 RGB triples; anything else is not a palette.
            if length % 3 or not 3 <= length <= 768:
                raise ValueError(
                    f"Malformed PLTE chunk length {length} in {png}")
            plte_length = length
        elif kind == b"sBIT":
            if length != sbit_lengths.get(color_type):
                raise ValueError(
                    f"Malformed sBIT chunk length {length} for colour "
                    f"type {color_type} in {png}")
        elif kind == b"bKGD":
            if length != bkgd_lengths.get(color_type):
                raise ValueError(
                    f"Malformed bKGD chunk length {length} for colour "
                    f"type {color_type} in {png}")
        elif kind == b"hIST":
            # Histogram entries count palette entries, so hIST is
            # meaningless (and invalid) without a preceding PLTE.
            if plte_length is None:
                raise ValueError(f"hIST chunk without preceding PLTE in {png}")
            if length != 2 * (plte_length // 3):
                raise ValueError(
                    f"Malformed hIST chunk length {length} for "
                    f"{plte_length // 3} palette entries in {png}")
        elif kind == b"tIME":
            if length != 7:
                raise ValueError(
                    f"Malformed tIME chunk length {length} in {png}")
        elif kind == b"pHYs":
            if length != 9:
                raise ValueError(
                    f"Malformed pHYs chunk length {length} in {png}")
        elif kind == b"IDAT":
            compressed.extend(payload)
        elif kind == b"IEND":
            if length != 0:
                raise ValueError(f"Malformed IEND chunk in {png}")
            if offset + 12 + length != len(data):
                raise ValueError(f"Trailing bytes after IEND in {png}")
            seen.append(kind)
            break
        seen.append(kind)
        offset += length + 12
    if ihdr is None or b"IDAT" not in seen:
        raise ValueError(f"PNG without IHDR/IDAT image data: {png}")

    size_x, size_y, depth, color, compression, filtering, interlace = \
        struct.unpack(">IIBBBBB", ihdr)
    if not (0 < size_x <= 10000 and 0 < size_y <= 10000):
        raise ValueError(f"Implausible PNG dimensions {size_x}x{size_y}: {png}")
    if (depth, compression, filtering, interlace) != (8, 0, 0, 0) or color not in (2, 6):
        raise ValueError(f"Expected an 8-bit RGB or RGBA screenshot: {png}")

    channels = 3 if color == 2 else 4
    stride = size_x * channels
    expected = (stride + 1) * size_y
    inflater = zlib.decompressobj()
    try:
        scanlines = inflater.decompress(bytes(compressed), expected + 1)
    except zlib.error as error:
        raise ValueError(f"Corrupt PNG image data in {png}: {error}") from error
    if (len(scanlines) != expected or not inflater.eof
            or inflater.unused_data or inflater.unconsumed_tail):
        raise ValueError(f"Incomplete PNG scanlines: {png}")

    def rows():
        previous = bytearray(stride)
        for start in range(0, len(scanlines), stride + 1):
            mode = scanlines[start]
            row = bytearray(scanlines[start + 1:start + 1 + stride])
            if mode == 1:
                for i in range(channels, stride):
                    row[i] = (row[i] + row[i - channels]) & 255
            elif mode == 2:
                row = bytearray((value + above) & 255 for value, above in zip(row, previous))
            elif mode == 3 or mode == 4:
                # The first pixel in a row has no left or upper-left neighbor.
                for i in range(channels):
                    adjustment = previous[i] // 2 if mode == 3 else previous[i]
                    row[i] = (row[i] + adjustment) & 255
                for i in range(channels, stride):
                    left, above = row[i - channels], previous[i]
                    adjustment = (left + above) // 2 if mode == 3 else paeth(
                        left, above, previous[i - channels]
                    )
                    row[i] = (row[i] + adjustment) & 255
            elif mode != 0:
                raise ValueError(f"Unknown PNG row filter {mode}")
            # The signature samples RGB only, so any transparency
            # would be invisible to it: screenshots must be opaque.
            if channels == 4 and row[3::4] != b"\xff" * size_x:
                raise ValueError(f"Non-opaque alpha in PNG screenshot: {png}")
            yield row
            previous = row

    return size_x, size_y, channels, rows()


def signature(png):
    size_x, size_y, channels, rows = png_rows(png)
    # Exclude simulator status indicators and the home indicator.
    top, bottom = size_y * 7 // 100, size_y * 97 // 100
    sampling = 4
    xs = [((2 * i + 1) * size_x // (2 * WIDTH * sampling)) * channels
          for i in range(WIDTH * sampling)]
    ys = {top + (2 * i + 1) * (bottom - top) // (2 * HEIGHT * sampling): i // sampling
          for i in range(HEIGHT * sampling)}
    totals = [[0] * (WIDTH * 3) for _ in range(HEIGHT)]
    for y, row in enumerate(rows):
        if y >= bottom:
            # Keep unfiltering (and alpha-checking) the cropped
            # tail: transparency below the crop is still a bad
            # screenshot, even though it is not sampled.
            continue
        if y in ys:
            target = totals[ys[y]]
            for index, x in enumerate(xs):
                start = (index // sampling) * 3
                for channel in range(3):
                    target[start + channel] += row[x + channel]
    rgb = bytes(value // (sampling * sampling) for row in totals for value in row)
    return {"size": [size_x, size_y], "rgb": base64.b64encode(rgb).decode("ascii")}


def load_snapshots(results):
    attachments = results / "attachments"
    manifest = strict_json_loads(
        (attachments / "manifest.json").read_text(encoding="utf-8-sig"))
    try:
        files = [item for test in manifest for item in test["attachments"]]
        for item in files:
            if not all(isinstance(item[field], str) and item[field] for field in
                       ("suggestedHumanReadableName", "exportedFileName",
                        "deviceName")):
                raise ValueError(f"malformed attachment entry {item!r}")
    except (TypeError, KeyError) as error:
        raise ValueError(f"Malformed attachments manifest: {error}") from error
    # Every exported attachment must be one of the pinned snapshot
    # names. Nothing in the code documents xcresult exporting any
    # other attachment for a passing run (only the keepAlways
    # retainScreenshot images), so an extra attachment means the
    # export mixed in a foreign capture and must not pass silently.
    patterns = [re.compile(re.escape(name) + r"_\d+(?:\.png)?")
                for name in NAMES]
    unknown = [item["suggestedHumanReadableName"] for item in files
               if not any(pattern.fullmatch(
                   item["suggestedHumanReadableName"])
                   for pattern in patterns)]
    if unknown:
        raise ValueError(
            "Attachments manifest has non-snapshot attachments: "
            + ", ".join(sorted(unknown)))
    lines = (results / "environment.txt").read_text(
        encoding="utf-8-sig").splitlines()
    runner = [line for line in lines if line.startswith(("Xcode ", "Build version ", "-- iOS "))]
    if len(runner) != 3:
        raise ValueError("Missing the Xcode build or iOS simulator runtime")

    snapshots = {}
    exported_seen = {}
    hash_seen = {}
    for name in NAMES:
        # Strict numeric suffix only ("<name>_0.png"): a prefix match
        # would also accept "<name>_0_retry.png" or another screen
        # whose name merely starts with this one.
        pattern = re.compile(re.escape(name) + r"_\d+(?:\.png)?")
        matches = [item for item in files
                   if pattern.fullmatch(item["suggestedHumanReadableName"])]
        if len(matches) != 1:
            raise ValueError(f"Expected one attachment for {name}, found {len(matches)}")
        item = matches[0]
        exported = (attachments / item["exportedFileName"]).resolve()
        if attachments.resolve() not in exported.parents:
            raise ValueError(f"Attachment path escapes results directory: {item['exportedFileName']}")
        # One exported file (or byte-identical content) serving two
        # screens means a capture/export mix-up, not two screenshots.
        if item["exportedFileName"] in exported_seen or str(exported) in exported_seen:
            raise ValueError(
                f"Duplicate exportedFileName {item['exportedFileName']} "
                f"for {exported_seen.get(item['exportedFileName'], exported_seen.get(str(exported)))} and {name}")
        digest = hashlib.sha256(exported.read_bytes()).hexdigest()
        if digest in hash_seen:
            raise ValueError(
                f"Identical screenshot content (sha256 {digest}) "
                f"for {hash_seen[digest]} and {name}")
        exported_seen[item["exportedFileName"]] = name
        exported_seen[str(exported)] = name
        hash_seen[digest] = name
        snapshots[name] = {"device": item["deviceName"], **signature(exported)}
    # The whole set must come from one simulator at one size; a mix
    # would make signatures incomparable with each other/baseline.
    devices = {entry["device"] for entry in snapshots.values()}
    sizes = {tuple(entry["size"]) for entry in snapshots.values()}
    if len(devices) != 1 or len(sizes) != 1:
        raise ValueError(
            f"Snapshot set mixes devices {sorted(devices)} / sizes {sorted(sizes)}")
    return {"runner": runner, "snapshots": snapshots}


def compare(actual, reference, names=NAMES, fail=True):
    # Environment drift (runner/device/size) is a failure against an
    # approved baseline: signatures from another simulator or Xcode
    # are not evidence about this UI. fail=False is only for drift
    # reporting (pending baseline / record preview), where the same
    # differences stay warnings so the diffs remain visible.
    environment = []
    if actual.get("runner") != reference.get("runner"):
        environment.append(
            f"snapshot runtime changed {reference.get('runner')} "
            f"-> {actual.get('runner')}")
    stripe = WIDTH * HEIGHT * 3 // REGIONS
    missing = [name for name in names if name not in reference.get("snapshots", {})]
    if missing:
        raise ValueError("Snapshot baseline is missing entries (re-record and review first): "
                         + ", ".join(missing))
    failures = []
    for name in names:
        new = actual["snapshots"][name]
        old = reference["snapshots"][name]
        if (new["device"], new["size"]) != (old["device"], old["size"]):
            environment.append(
                f"snapshot device/size changed for {name}: "
                f"{old['device']} {old['size']} -> {new['device']} {new['size']}")
        current = base64.b64decode(new["rgb"], validate=True)
        approved = base64.b64decode(old["rgb"], validate=True)
        if len(current) != WIDTH * HEIGHT * 3 or len(approved) != len(current):
            raise ValueError(f"Invalid RGB signature for {name}")
        differences = [abs(left - right) for left, right in zip(current, approved)]
        mean = sum(differences) / (len(differences) * 255)
        worst = max(
            sum(differences[start:start + stripe]) / (stripe * 255)
            for start in range(0, len(differences), stripe)
        )
        print(f"{name}: mean {mean:.6f} (threshold 0.025000), "
              f"largest horizontal band {worst:.6f} (threshold 0.060000)")
        if mean > 0.025 or worst > 0.060:
            failures.append(name)
    for change in environment:
        print(("error: " if fail else "warning: ") + change)
    if fail and (failures or environment):
        problems = []
        if failures:
            problems.append(
                "Visual snapshot regression. Review the original "
                "attachments for " + ", ".join(failures))
        if environment:
            problems.append(
                "Snapshot environment differs from the approved "
                "baseline (re-record and review first): "
                + "; ".join(environment))
        raise ValueError(" | ".join(problems))
    return failures


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("record", "verify"))
    parser.add_argument("results", type=Path)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("--replace-pending-baseline", "--replace-baseline",
                        dest="replace_pending_baseline", action="store_true",
                        help="required for record over any existing baseline, "
                             "pending_rerecord or approved")
    parser.add_argument("--i-reviewed-the-screenshots", action="store_true",
                        help="required for record: confirms the PNGs were visually reviewed")
    parser.add_argument("--expected-candidate-sha256", metavar="HEX",
                        help="record only: refuse unless the candidate "
                             "baseline hashes to this sha256 (printed by "
                             "the pending-baseline verify run)")
    args = parser.parse_args()
    if args.mode != "record" and (args.expected_candidate_sha256
                                  or args.replace_pending_baseline
                                  or args.i_reviewed_the_screenshots):
        parser.exit(2, "record flags (--replace-pending-baseline, "
                       "--i-reviewed-the-screenshots, "
                       "--expected-candidate-sha256) are only valid "
                       "for record\n")
    # Refuse before decoding anything: a stray record invocation
    # must fail on the guard, not on screenshot contents.
    if args.mode == "record":
        if not args.i_reviewed_the_screenshots:
            parser.exit(2, "record requires --i-reviewed-the-screenshots "
                           "after visually reviewing every PNG\n")
        if os.environ.get("GITHUB_ACTIONS") == "true" and \
                os.environ.get("UI_SNAPSHOTS_ALLOW_RECORD") != "1":
            parser.exit(2, "record refused in CI without UI_SNAPSHOTS_ALLOW_RECORD=1\n")
        # A missing or corrupt baseline must not silently skip the
        # pending guard or create a stray file at a mistyped path.
        try:
            existing = strict_json_loads(
                args.baseline.read_text(encoding="utf-8-sig"))
        except (OSError, UnicodeDecodeError, ValueError) as error:
            # ValueError covers JSONDecodeError and the strict
            # loader's duplicate-key / non-finite rejections; a
            # corrupt baseline is a refusal, never a traceback.
            parser.exit(2, f"record refused: baseline unreadable: {error}\n")
        if not isinstance(existing, dict):
            parser.exit(2, "record refused: baseline is not a JSON object\n")
        if "pending_rerecord" in existing and not isinstance(
                existing["pending_rerecord"], bool):
            parser.exit(2, "record refused: pending_rerecord must be "
                           "a boolean\n")
        if args.expected_candidate_sha256 and not re.fullmatch(
                r"[0-9a-fA-F]{64}", args.expected_candidate_sha256):
            parser.exit(2, "record refused: --expected-candidate-sha256 "
                           "must be 64 hex characters\n")
        # Replacing an approved baseline is as deliberate as
        # replacing a pending one: both need the explicit flag.
        if not args.replace_pending_baseline:
            state = ("pending re-record"
                     if existing.get("pending_rerecord") is True
                     else "approved")
            parser.exit(2, f"baseline is {state}; pass "
                           "--replace-pending-baseline after visual review\n")
    try:
        actual = load_snapshots(args.results)
        if args.mode == "record":
            payload = json.dumps(actual, indent=2, sort_keys=True) + "\n"
            digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
            if (args.expected_candidate_sha256
                    and digest != args.expected_candidate_sha256.lower()):
                parser.exit(2, "record refused: candidate sha256 "
                               f"{digest} != expected "
                               f"{args.expected_candidate_sha256.lower()}; "
                               "the screenshots changed since review\n")
            # Show what this record changes before it lands.
            present = [name for name in NAMES
                       if name in existing.get("snapshots", {})]
            if present:
                try:
                    drift = compare(actual, existing, names=present,
                                    fail=False)
                except (ValueError, KeyError, TypeError,
                        AttributeError) as error:
                    print(f"warning: drift vs existing baseline "
                          f"unavailable: {error}")
                else:
                    print("drift vs existing baseline: "
                          + (", ".join(drift) if drift else "none"))
            else:
                print("drift vs existing baseline: no existing entries")
            # Atomic replace: an interrupted write must not corrupt
            # the approved baseline.
            tmp = args.baseline.with_suffix(".json.tmp")
            tmp.write_text(payload)
            os.replace(tmp, args.baseline)
            print(f"recorded {len(actual['snapshots'])} snapshots "
                  f"runner={actual['runner']} candidate-sha256={digest}")
        else:
            reference = strict_json_loads(
                args.baseline.read_text(encoding="utf-8-sig"))
            if not isinstance(reference, dict):
                raise ValueError("baseline is not a JSON object")
            # Only the literal JSON true means pending; a truthy
            # string/number must not downgrade strict comparison
            # to a warning.
            if "pending_rerecord" in reference and not isinstance(
                    reference["pending_rerecord"], bool):
                raise ValueError("pending_rerecord must be a boolean")
            if reference.get("pending_rerecord") is True:
                # The approved redesign changed every screen, so the old
                # baseline cannot pass and must not be re-recorded blind.
                # Emit the candidate baseline beside the screenshots for
                # visual review; replacing the baseline file with it (after
                # reviewing the PNGs) restores strict comparison.
                # The entries that do exist still report their
                # diffs (without failing): a pending baseline must
                # not make regressions in 7 of 10 screens invisible
                # until re-record.
                existing = [name for name in NAMES
                            if name in reference.get("snapshots", {})]
                if existing:
                    drift = compare(actual, reference, names=existing, fail=False)
                    if drift:
                        print("warning: pending-baseline entries drifted: "
                              + ", ".join(drift))
                candidate = args.results / "recorded-baseline.json"
                payload = json.dumps(actual, indent=2, sort_keys=True) + "\n"
                tmp = candidate.with_suffix(".json.tmp")
                tmp.write_text(payload)
                os.replace(tmp, candidate)
                digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
                print("::warning::snapshot baseline pending re-record; no visual comparison ran")
                print("warning: snapshot baseline pending re-record after redesign; "
                      f"candidate written to {candidate} for visual review "
                      f"(candidate-sha256={digest}; pin it with "
                      "--expected-candidate-sha256 when recording)")
            else:
                compare(actual, reference)
    except (ValueError, OSError, KeyError, TypeError, AttributeError, IndexError,
            ZeroDivisionError, OverflowError,
            json.JSONDecodeError, zlib.error, struct.error) as error:
        # A malformed manifest/baseline/PNG is a gate failure with
        # a readable reason, never a traceback in the build log.
        parser.exit(1, f"ui_snapshots: {error}\n")


if __name__ == "__main__":
    main()
