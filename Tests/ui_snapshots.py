import argparse
import os
import base64
import hashlib
import json
import math
from pathlib import Path
import re
import stat
import struct
import tempfile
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

# Size caps are checked from lstat/fstat before any bytes are read,
# so a hostile or corrupt gate input cannot exhaust memory. The
# baseline cap is generous against the ~140 KB a full 10-entry
# baseline needs; a screenshot PNG is a few MB at most.
MAX_MANIFEST_BYTES = 4 * 1024 * 1024
MAX_ENVIRONMENT_BYTES = 64 * 1024
MAX_BASELINE_BYTES = 1024 * 1024
MAX_PNG_BYTES = 32 * 1024 * 1024
MAX_PIXELS = 8_000_000

RUNNER_PATTERNS = (
    re.compile(r"Xcode \d+\.\d+"),
    re.compile(r"Build version [A-Za-z0-9][A-Za-z0-9._-]*"),
    re.compile(r"-- iOS \d+\.\d+ --"),
)


def read_regular_bytes(path, max_bytes, label):
    """Read a regular file only, capped, without following links.

    lstat + S_ISREG rejects symlinks, directories, FIFOs and
    devices before opening; O_NOFOLLOW closes the swap race
    between the check and the open; the fstat size and the capped
    read bound memory even if the file grows after the check.
    """
    info = os.lstat(path)
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"{label} is not a regular file: {path}")
    if info.st_size > max_bytes:
        raise ValueError(
            f"{label} is {info.st_size} bytes, over the "
            f"{max_bytes}-byte cap: {path}")
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f"{label} is not a regular file: {path}")
        if info.st_size > max_bytes:
            raise ValueError(
                f"{label} is {info.st_size} bytes, over the "
                f"{max_bytes}-byte cap: {path}")
        chunks = []
        remaining = max_bytes + 1
        while remaining > 0:
            chunk = os.read(fd, min(remaining, 1024 * 1024))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
    finally:
        os.close(fd)
    data = b"".join(chunks)
    if len(data) > max_bytes:
        raise ValueError(
            f"{label} grew over the {max_bytes}-byte cap: {path}")
    return data


def atomic_write_bytes(path, payload, before_replace=None):
    """Write payload to path atomically via a fresh temp file.

    mkstemp creates a uniquely named temp in the target directory,
    so a pre-planted symlink at a predictable .tmp path is never
    followed. The temp is fsynced before os.replace; on any
    failure (including before_replace refusing) it is unlinked
    and the target is left untouched.
    """
    path = Path(path)
    fd, tmp_name = tempfile.mkstemp(
        dir=str(path.parent), prefix=path.name + ".", suffix=".tmp")
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        try:
            mode = stat.S_IMODE(os.stat(path).st_mode)
        except OSError:
            mode = 0o644
        os.chmod(tmp, mode)
        if before_replace is not None:
            before_replace()
        os.replace(tmp, path)
        tmp = None
    finally:
        if tmp is not None:
            try:
                tmp.unlink()
            except FileNotFoundError:
                pass


def validate_runner(runner):
    if (not isinstance(runner, list) or len(runner) != 3
            or not all(isinstance(line, str) for line in runner)
            or not all(pattern.fullmatch(line)
                       for pattern, line in zip(RUNNER_PATTERNS, runner))):
        raise ValueError(
            "runner must be exactly ['Xcode X.Y', "
            "'Build version TOKEN', '-- iOS X.Y --'], "
            f"got {runner!r}")
    return runner


def parse_runner(lines):
    # Exactly one line of each kind, in Xcode/Build/iOS order,
    # each in its strict format. A duplicate, a missing line, a
    # reordering or a malformed variant (Xcode 16, Xcode 16.2.1,
    # -- iOS 18 --) is a broken environment capture, not a runner
    # identity to compare against the baseline.
    candidates = [line.strip() for line in lines
                  if line.startswith(("Xcode", "Build version", "-- iOS"))
                  or re.match(r"--\s*iOS\b", line)]
    if len(candidates) != 3:
        raise ValueError(
            "environment must contain exactly one Xcode, one "
            f"Build version and one iOS line, found {candidates!r}")
    return validate_runner(candidates)


def validate_snapshot_entry(name, entry):
    if not isinstance(entry, dict) or set(entry) != {"device", "size", "rgb"}:
        raise ValueError(
            f"baseline entry {name} must have exactly the keys "
            f"device/size/rgb, got {entry!r}")
    if not isinstance(entry["device"], str) or not entry["device"].strip():
        raise ValueError(f"baseline entry {name} device must be a "
                         f"non-empty string, got {entry['device']!r}")
    size = entry["size"]
    if (not isinstance(size, list) or len(size) != 2
            or not all(type(value) is int for value in size)
            or not all(0 < value <= 10000 for value in size)
            or size[0] * size[1] > MAX_PIXELS):
        raise ValueError(
            f"baseline entry {name} size must be two integers "
            f"(no bool/float) within the pixel cap, got {size!r}")
    rgb = entry["rgb"]
    if not isinstance(rgb, str):
        raise ValueError(f"baseline entry {name} rgb must be a "
                         f"base64 string, got {rgb!r}")
    try:
        decoded = base64.b64decode(rgb, validate=True)
    except ValueError as error:
        raise ValueError(
            f"baseline entry {name} rgb is not valid base64: "
            f"{error}") from error
    if (len(decoded) != WIDTH * HEIGHT * 3
            or base64.b64encode(decoded).decode("ascii") != rgb):
        raise ValueError(
            f"baseline entry {name} rgb is not canonical base64 "
            f"of {WIDTH * HEIGHT * 3} bytes")
    return entry


def validate_baseline(reference):
    """Strict baseline schema, checked before any comparison.

    Returns True for a pending re-record baseline. A pending
    baseline may hold a subset of NAMES (and omit runner); a
    strict baseline must hold exactly NAMES and a valid runner.
    Anything else is malformed gate input, never a comparison.
    """
    if not isinstance(reference, dict):
        raise ValueError("baseline is not a JSON object")
    unknown = set(reference) - {"runner", "snapshots", "pending_rerecord"}
    if unknown:
        raise ValueError(
            "baseline has unknown top-level keys: "
            + ", ".join(sorted(unknown)))
    if "pending_rerecord" in reference and not isinstance(
            reference["pending_rerecord"], bool):
        raise ValueError("pending_rerecord must be a boolean")
    pending = reference.get("pending_rerecord") is True
    if "runner" in reference:
        validate_runner(reference["runner"])
    elif not pending:
        raise ValueError("strict baseline is missing runner")
    snapshots = reference.get("snapshots")
    if not isinstance(snapshots, dict):
        raise ValueError("baseline snapshots must be an object")
    if pending:
        extra = set(snapshots) - set(NAMES)
        if extra:
            raise ValueError(
                "pending baseline has unknown snapshot entries: "
                + ", ".join(sorted(extra)))
    elif set(snapshots) != set(NAMES):
        raise ValueError(
            "strict baseline snapshots must be exactly the pinned "
            f"names, got {sorted(snapshots)}")
    for name, entry in snapshots.items():
        validate_snapshot_entry(name, entry)
    return pending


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

    try:
        return json.loads(text, object_pairs_hook=no_duplicates,
                          parse_constant=reject_constant,
                          parse_float=finite_float)
    except RecursionError:
        # Pathologically nested input is malformed gate input,
        # reported like any other parse failure, no traceback.
        raise ValueError("JSON nesting is too deep") from None


def paeth(left, above, corner):
    estimate = left + above - corner
    dl = abs(estimate - left)
    da = abs(estimate - above)
    dc = abs(estimate - corner)
    if dl <= da and dl <= dc:
        return left
    return above if da <= dc else corner


def png_rows(png):
    data = read_regular_bytes(png, MAX_PNG_BYTES, "PNG screenshot")
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Expected a PNG screenshot: {png}")
    # Strict chunk walk against an allowlist: a corrupt or
    # colour-managed container must fail here, not sign silently.
    # iCCP/gAMA/sRGB/cHRM/cICP/mDCV change how the same RGB bytes
    # render; sPLT/iTXt/zTXt/eXIf and any unknown chunk carry data
    # no simulator screenshot attachment should smuggle past the
    # gate. tRNS is allowed only as a validated chunk whose
    # transparent colour no pixel actually uses (checked below),
    # so the RGB signature never hides transparency.
    allowed = {b"IHDR", b"PLTE", b"IDAT", b"IEND", b"tRNS", b"bKGD",
               b"hIST", b"pHYs", b"sBIT", b"tIME", b"tEXt"}
    singletons = {b"IHDR", b"PLTE", b"tRNS", b"bKGD", b"hIST", b"pHYs",
                  b"sBIT", b"tIME", b"IEND"}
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
    transparent = None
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
        if kind not in allowed:
            raise ValueError(
                f"Unexpected PNG chunk {kind.decode('ascii')} in screenshot {png}")
        if kind in singletons and kind in seen:
            raise ValueError(
                f"Duplicate PNG chunk {kind.decode('ascii')} in {png}")
        # PNG chunk ordering: sBIT precedes PLTE and IDAT;
        # bKGD/hIST/tRNS follow PLTE (hIST requires one, checked
        # below) and precede IDAT; PLTE and pHYs precede IDAT.
        if kind == b"sBIT" and (b"PLTE" in seen or b"IDAT" in seen):
            raise ValueError(f"sBIT chunk after PLTE/IDAT in {png}")
        if kind in {b"PLTE", b"bKGD", b"hIST", b"tRNS", b"pHYs"} \
                and b"IDAT" in seen:
            raise ValueError(
                f"PNG chunk {kind.decode('ascii')} after IDAT in {png}")
        if kind == b"PLTE" and seen and \
                {b"bKGD", b"hIST", b"tRNS"} & set(seen):
            raise ValueError(f"PLTE chunk after bKGD/hIST/tRNS in {png}")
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
            if not all(1 <= value <= 8 for value in payload):
                raise ValueError(
                    f"sBIT values must be within 1..8 in {png}")
        elif kind == b"bKGD":
            if length != bkgd_lengths.get(color_type):
                raise ValueError(
                    f"Malformed bKGD chunk length {length} for colour "
                    f"type {color_type} in {png}")
            if color_type == 3:
                if plte_length is not None \
                        and payload[0] >= plte_length // 3:
                    raise ValueError(
                        f"bKGD palette index out of range in {png}")
            else:
                samples = struct.unpack(
                    ">" + "H" * (length // 2), payload)
                if not all(value <= 255 for value in samples):
                    raise ValueError(
                        f"bKGD values must be within 0..255 in {png}")
        elif kind == b"tRNS":
            if color_type in (4, 6):
                raise ValueError(
                    f"tRNS chunk not allowed with an alpha channel in {png}")
            elif color_type == 3:
                if plte_length is None or not 1 <= length <= plte_length // 3:
                    raise ValueError(
                        f"Malformed tRNS chunk length {length} in {png}")
            elif color_type in (0, 2):
                expected_length = 2 if color_type == 0 else 6
                if length != expected_length:
                    raise ValueError(
                        f"Malformed tRNS chunk length {length} for "
                        f"colour type {color_type} in {png}")
                samples = struct.unpack(
                    ">" + "H" * (length // 2), payload)
                if not all(value <= 255 for value in samples):
                    raise ValueError(
                        f"tRNS values must be within 0..255 in {png}")
                if color_type == 2:
                    transparent = bytes(samples)
            else:
                raise ValueError(
                    f"tRNS chunk for colour type {color_type} in {png}")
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
            year, month, day, hour, minute, second = \
                struct.unpack(">HBBBBB", payload)
            if not (year >= 1 and 1 <= month <= 12 and 1 <= day <= 31
                    and hour <= 23 and minute <= 59 and second <= 60):
                raise ValueError(f"tIME values out of range in {png}")
        elif kind == b"pHYs":
            if length != 9:
                raise ValueError(
                    f"Malformed pHYs chunk length {length} in {png}")
            if payload[8] not in (0, 1):
                raise ValueError(
                    f"pHYs unit must be 0 or 1 in {png}")
        elif kind == b"tEXt":
            # Keyword (1-79 printable Latin-1 bytes, no leading,
            # trailing or doubled spaces), one NUL separator, then
            # text with no further NUL.
            separator = payload.find(b"\x00")
            keyword = payload[:separator] if separator >= 0 else b""
            if (separator < 0 or not 1 <= separator <= 79
                    or b"\x00" in payload[separator + 1:]
                    or keyword != keyword.strip(b" ")
                    or b"  " in keyword
                    or not all(32 <= byte <= 126 or byte >= 161
                               for byte in keyword)):
                raise ValueError(f"Malformed tEXt chunk in {png}")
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
    if size_x * size_y > MAX_PIXELS:
        raise ValueError(
            f"PNG dimensions {size_x}x{size_y} exceed the "
            f"{MAX_PIXELS}-pixel cap: {png}")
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
            if transparent is not None and any(
                    row[start:start + 3] == transparent
                    for start in range(0, stride, channels)):
                raise ValueError(
                    f"tRNS transparent colour used by a pixel in {png}")
            yield row
            previous = row

    return size_x, size_y, channels, rows()


def signature(png):
    return _signature_and_digest(png)[0]


def _signature_and_digest(png):
    # The digest covers the full decoded RGB rows plus the
    # dimensions, never the file bytes: the same pixels in a
    # different PNG encoding (filter choice, ancillary chunks,
    # RGB vs opaque RGBA) are the same screenshot, and the same
    # colour at different dimensions is not. It is a duplicate
    # guard only and is never stored in the baseline.
    size_x, size_y, channels, rows = png_rows(png)
    # Exclude simulator status indicators and the home indicator.
    top, bottom = size_y * 7 // 100, size_y * 97 // 100
    sampling = 4
    xs = [((2 * i + 1) * size_x // (2 * WIDTH * sampling)) * channels
          for i in range(WIDTH * sampling)]
    ys_list = [top + (2 * i + 1) * (bottom - top)
               // (2 * HEIGHT * sampling)
               for i in range(HEIGHT * sampling)]
    # Every sample point must land on its own pixel: an image too
    # small to distinguish all 192 x-points and 288 y-points
    # would silently average some pixels twice and skip others.
    if len(set(xs)) != WIDTH * sampling \
            or len(set(ys_list)) != HEIGHT * sampling:
        raise ValueError(
            f"PNG {size_x}x{size_y} is too small to distinguish "
            f"all {WIDTH * sampling} x-points and "
            f"{HEIGHT * sampling} y-points: {png}")
    ys = {y: i // sampling for i, y in enumerate(ys_list)}
    totals = [[0] * (WIDTH * 3) for _ in range(HEIGHT)]
    digest = hashlib.sha256()
    digest.update(struct.pack(">II", size_x, size_y))
    for y, row in enumerate(rows):
        if channels == 3:
            digest.update(bytes(row))
        else:
            rgb_row = bytearray(size_x * 3)
            rgb_row[0::3] = row[0::4]
            rgb_row[1::3] = row[1::4]
            rgb_row[2::3] = row[2::4]
            digest.update(bytes(rgb_row))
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
    entry = {"size": [size_x, size_y],
             "rgb": base64.b64encode(rgb).decode("ascii")}
    return entry, digest.hexdigest()


def load_snapshots(results):
    attachments = results / "attachments"
    if not stat.S_ISDIR(os.lstat(attachments).st_mode):
        raise ValueError(f"attachments is not a directory: {attachments}")
    manifest = strict_json_loads(read_regular_bytes(
        attachments / "manifest.json", MAX_MANIFEST_BYTES,
        "attachments manifest").decode("utf-8-sig"))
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
    # The files actually exported (recursively) must be exactly
    # manifest.json plus the manifest's exportedFileName set: an
    # extra file is a foreign capture mixed into the export, a
    # missing one is a broken export, and neither may pass by
    # only looking at the entries the manifest chooses to list.
    expected_files = {"manifest.json"} | {
        item["exportedFileName"] for item in files}
    actual_files = set()
    stack = [(attachments, "")]
    while stack:
        directory, prefix = stack.pop()
        with os.scandir(directory) as entries:
            for entry in entries:
                relative = prefix + entry.name
                if entry.is_dir(follow_symlinks=False):
                    stack.append((Path(entry.path), relative + "/"))
                else:
                    actual_files.add(relative)
    if actual_files != expected_files:
        raise ValueError(
            "Attachments files do not match the manifest: "
            f"extra {sorted(actual_files - expected_files)}, "
            f"missing {sorted(expected_files - actual_files)}")
    lines = read_regular_bytes(
        results / "environment.txt", MAX_ENVIRONMENT_BYTES,
        "environment capture").decode("utf-8-sig").splitlines()
    runner = parse_runner(lines)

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
        entry, digest = _signature_and_digest(exported)
        if digest in hash_seen:
            raise ValueError(
                f"Identical decoded screenshot content "
                f"(sha256 {digest}) for {hash_seen[digest]} and {name}")
        exported_seen[item["exportedFileName"]] = name
        exported_seen[str(exported)] = name
        hash_seen[digest] = name
        snapshots[name] = {"device": item["deviceName"], **entry}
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
    if not isinstance(reference.get("snapshots"), dict):
        raise ValueError("Snapshot baseline snapshots must be an object")
    missing = [name for name in names if name not in reference["snapshots"]]
    if missing:
        raise ValueError("Snapshot baseline is missing entries (re-record and review first): "
                         + ", ".join(missing))
    for name in names:
        validate_snapshot_entry(name, reference["snapshots"][name])
    failures = []
    for name in names:
        new = validate_snapshot_entry(name, actual["snapshots"][name])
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
            baseline_bytes = read_regular_bytes(
                args.baseline, MAX_BASELINE_BYTES, "baseline")
            existing = strict_json_loads(
                baseline_bytes.decode("utf-8-sig"))
        except (OSError, UnicodeDecodeError, ValueError) as error:
            # ValueError covers JSONDecodeError and the strict
            # loader's duplicate-key / non-finite rejections; a
            # corrupt baseline is a refusal, never a traceback.
            parser.exit(2, f"record refused: baseline unreadable: {error}\n")
        # Hash the exact baseline bytes the guard approved; the
        # write re-checks them immediately before os.replace so a
        # baseline changed mid-record is never overwritten blind.
        baseline_digest = hashlib.sha256(baseline_bytes).hexdigest()
        try:
            existing_pending = validate_baseline(existing)
        except ValueError as error:
            parser.exit(2, "record refused: baseline schema "
                           f"invalid: {error}\n")
        if args.expected_candidate_sha256 and not re.fullmatch(
                r"[0-9a-fA-F]{64}", args.expected_candidate_sha256):
            parser.exit(2, "record refused: --expected-candidate-sha256 "
                           "must be 64 hex characters\n")
        # Replacing an approved baseline is as deliberate as
        # replacing a pending one: both need the explicit flag.
        if not args.replace_pending_baseline:
            state = ("pending re-record" if existing_pending
                     else "approved")
            parser.exit(2, f"baseline is {state}; pass "
                           "--replace-pending-baseline after visual review\n")
        # Replacing a pending baseline is the moment the reviewed
        # candidate becomes approved, so pinning its hash (printed
        # by the pending verify run) is mandatory there; replacing
        # an approved baseline keeps the pin optional.
        if existing_pending and not args.expected_candidate_sha256:
            parser.exit(2, "record refused: replacing a pending "
                           "baseline requires "
                           "--expected-candidate-sha256 from the "
                           "pending verify run\n")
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
            def baseline_unchanged():
                current = read_regular_bytes(
                    args.baseline, MAX_BASELINE_BYTES, "baseline")
                if hashlib.sha256(current).hexdigest() != baseline_digest:
                    raise ValueError(
                        "baseline changed since the record guard; "
                        "refusing to overwrite it")

            atomic_write_bytes(args.baseline, payload.encode("utf-8"),
                               before_replace=baseline_unchanged)
            first = next(iter(actual["snapshots"].values()))
            print(f"recorded {len(actual['snapshots'])} snapshots "
                  f"device={first['device']} "
                  f"size={first['size'][0]}x{first['size'][1]} "
                  f"runner={actual['runner']} candidate-sha256={digest}")
        else:
            reference = strict_json_loads(read_regular_bytes(
                args.baseline, MAX_BASELINE_BYTES,
                "baseline").decode("utf-8-sig"))
            # Strict schema (including literal-boolean
            # pending_rerecord) before any comparison.
            if validate_baseline(reference):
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
                            if name in reference["snapshots"]]
                missing = [name for name in NAMES
                           if name not in reference["snapshots"]]
                drift = []
                if existing:
                    drift = compare(actual, reference, names=existing, fail=False)
                candidate = args.results / "recorded-baseline.json"
                payload = json.dumps(actual, indent=2, sort_keys=True) + "\n"
                atomic_write_bytes(candidate, payload.encode("utf-8"))
                digest = hashlib.sha256(payload.encode("utf-8")).hexdigest()
                first = next(iter(actual["snapshots"].values()))
                print("::warning::snapshot baseline pending re-record; "
                      f"compared {len(existing)}/{len(NAMES)} entries, "
                      f"missing {len(missing)} "
                      f"({', '.join(missing) or 'none'}), "
                      f"drifted {len(drift)} "
                      f"({', '.join(drift) or 'none'})")
                print("warning: snapshot baseline pending re-record after redesign; "
                      f"device={first['device']} "
                      f"size={first['size'][0]}x{first['size'][1]}; "
                      f"candidate written to {candidate} for visual review "
                      f"(candidate-sha256={digest}; pin it with "
                      "--expected-candidate-sha256 when recording)")
            else:
                compare(actual, reference)
    except (ValueError, OSError, KeyError, TypeError, AttributeError, IndexError,
            ZeroDivisionError, OverflowError, RecursionError,
            json.JSONDecodeError, zlib.error, struct.error) as error:
        # A malformed manifest/baseline/PNG is a gate failure with
        # a readable reason, never a traceback in the build log.
        parser.exit(1, f"ui_snapshots: {error}\n")


if __name__ == "__main__":
    main()
