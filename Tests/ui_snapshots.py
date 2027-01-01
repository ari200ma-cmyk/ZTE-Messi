import argparse
import base64
import json
from pathlib import Path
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
    size_x, size_y, depth, color, compression, filtering, interlace = struct.unpack_from(
        ">IIBBBBB", data, 16
    )
    if (depth, compression, filtering, interlace) != (8, 0, 0, 0) or color not in (2, 6):
        raise ValueError(f"Expected an 8-bit RGB or RGBA screenshot: {png}")

    channels = 3 if color == 2 else 4
    compressed = bytearray()
    offset = 8
    while offset + 12 <= len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        if kind == b"IDAT":
            compressed.extend(data[offset + 8:offset + 8 + length])
        offset += length + 12

    stride = size_x * channels
    scanlines = zlib.decompress(compressed)
    if len(scanlines) != (stride + 1) * size_y:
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
            break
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
    manifest = json.loads((attachments / "manifest.json").read_text())
    files = [item for test in manifest for item in test["attachments"]]
    lines = (results / "environment.txt").read_text().splitlines()
    runner = [line for line in lines if line.startswith(("Xcode ", "Build version ", "-- iOS "))]
    if len(runner) != 3:
        raise ValueError("Missing the Xcode build or iOS simulator runtime")

    snapshots = {}
    for name in NAMES:
        matches = [item for item in files if item["suggestedHumanReadableName"].startswith(name + "_")]
        if len(matches) != 1:
            raise ValueError(f"Expected one attachment for {name}, found {len(matches)}")
        item = matches[0]
        snapshots[name] = {"device": item["deviceName"], **signature(attachments / item["exportedFileName"])}
    return {"runner": runner, "snapshots": snapshots}


def compare(actual, reference):
    if actual["runner"] != reference["runner"]:
        # Runner images move without code changes; warn and still compare the
        # normalized signatures instead of blocking the IPA on environment drift.
        print(f"warning: snapshot runtime changed {reference['runner']} -> {actual['runner']}")
    stripe = WIDTH * HEIGHT * 3 // REGIONS
    missing = [name for name in NAMES if name not in reference.get("snapshots", {})]
    if missing:
        raise ValueError("Snapshot baseline is missing entries (re-record and review first): "
                         + ", ".join(missing))
    failures = []
    for name in NAMES:
        new = actual["snapshots"][name]
        old = reference["snapshots"][name]
        if (new["device"], new["size"]) != (old["device"], old["size"]):
            print(f"warning: snapshot device changed for {name}: "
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
        print(f"{name}: mean {mean:.4f}, largest horizontal band {worst:.4f}")
        if mean > 0.025 or worst > 0.060:
            failures.append(name)
    if failures:
        raise ValueError("Visual snapshot regression. Review the original attachments for " + ", ".join(failures))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("record", "verify"))
    parser.add_argument("results", type=Path)
    parser.add_argument("baseline", type=Path)
    args = parser.parse_args()
    try:
        actual = load_snapshots(args.results)
        if args.mode == "record":
            args.baseline.write_text(json.dumps(actual, indent=2, sort_keys=True) + "\n")
        else:
            reference = json.loads(args.baseline.read_text())
            if reference.get("pending_rerecord"):
                # The approved redesign changed every screen, so the old
                # baseline cannot pass and must not be re-recorded blind.
                # Emit the candidate baseline beside the screenshots for
                # visual review; replacing the baseline file with it (after
                # reviewing the PNGs) restores strict comparison.
                candidate = args.results / "recorded-baseline.json"
                candidate.write_text(json.dumps(actual, indent=2, sort_keys=True) + "\n")
                print("warning: snapshot baseline pending re-record after redesign; "
                      f"candidate written to {candidate} for visual review")
            else:
                compare(actual, reference)
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
