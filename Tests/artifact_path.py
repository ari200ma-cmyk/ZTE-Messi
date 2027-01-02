"""Print the project-relative unsigned review artifact path, without building."""
if not __debug__:
    raise SystemExit('artifact_path must not run under PYTHONOPTIMIZE/-O')
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def _xml_plist_duplicate_keys(raw):
    # ElementTree decodes entities (&#67;FBundleVersion is
    # CFBundleVersion), so duplicates are compared after
    # decoding, per dict: the same key in two different dicts
    # is legitimate, twice in one dict is not.
    root = ET.fromstring(raw)

    def walk(element):
        if element.tag == 'dict':
            keys = [child.text or '' for child in element
                    if child.tag == 'key']
            if len(keys) != len(set(keys)):
                raise ValueError('duplicate keys in one plist dict')
        for child in element:
            walk(child)

    walk(root)


def _binary_plist_duplicate_keys(raw):
    # Minimal bplist00 walk: plistlib silently keeps the last
    # duplicate dict key, so dict key refs are checked here.
    # Bounds are validated throughout; a malformed table is a
    # ValueError, never a crash or an unbounded walk.
    if len(raw) < 8 + 32 or raw[:8] != b'bplist00':
        raise ValueError('not a binary plist')
    trailer = raw[-32:]
    offset_size = trailer[6]
    ref_size = trailer[7]
    num_objects = int.from_bytes(trailer[8:16], 'big')
    top_object = int.from_bytes(trailer[16:24], 'big')
    offset_table = int.from_bytes(trailer[24:32], 'big')
    if not (1 <= offset_size <= 8 and 1 <= ref_size <= 8
            and 0 < num_objects <= 1_000_000
            and top_object < num_objects
            and offset_table + num_objects * offset_size <= len(raw) - 32):
        raise ValueError('malformed binary plist trailer')
    offsets = [int.from_bytes(
        raw[offset_table + i * offset_size:
            offset_table + (i + 1) * offset_size], 'big')
        for i in range(num_objects)]
    if any(not 8 <= offset < offset_table for offset in offsets):
        raise ValueError('malformed binary plist offset table')

    def read_int(pos, size):
        if size > 16 or pos + size > offset_table:
            raise ValueError('malformed binary plist integer')
        return int.from_bytes(raw[pos:pos + size], 'big'), pos + size

    def object_header(index):
        pos = offsets[index]
        marker = raw[pos]
        pos += 1
        kind, info = marker >> 4, marker & 0x0F
        if info == 0x0F:
            # Extended count: an int object follows the marker.
            if pos >= offset_table or raw[pos] >> 4 != 0x1:
                raise ValueError('malformed binary plist count')
            count, pos = read_int(pos + 1, 1 << (raw[pos] & 0x0F))
        else:
            count = info
        return kind, count, pos

    def read_refs(pos, count):
        if count > num_objects or pos + count * ref_size > offset_table:
            raise ValueError('malformed binary plist references')
        refs = [int.from_bytes(
            raw[pos + i * ref_size:pos + (i + 1) * ref_size], 'big')
            for i in range(count)]
        if any(ref >= num_objects for ref in refs):
            raise ValueError('malformed binary plist reference')
        return refs

    def key_string(index):
        kind, count, pos = object_header(index)
        if kind == 0x5:  # ASCII string
            if pos + count > offset_table:
                raise ValueError('malformed binary plist string')
            return raw[pos:pos + count].decode('ascii')
        if kind == 0x6:  # UTF-16BE string, count is characters
            if pos + count * 2 > offset_table:
                raise ValueError('malformed binary plist string')
            return raw[pos:pos + count * 2].decode('utf-16-be')
        raise ValueError('binary plist dict key is not a string')

    visited = set()

    def walk(index, depth):
        if depth > 100:
            raise ValueError('binary plist nesting is too deep')
        if index in visited:
            return
        visited.add(index)
        kind, count, pos = object_header(index)
        if kind == 0xD:  # dict: key refs, then value refs
            keys = [key_string(ref) for ref in read_refs(pos, count)]
            if len(keys) != len(set(keys)):
                raise ValueError('duplicate keys in one plist dict')
            for ref in read_refs(pos + count * ref_size, count):
                walk(ref, depth + 1)
        elif kind in (0xA, 0xC):  # array / set of refs
            for ref in read_refs(pos, count):
                walk(ref, depth + 1)

    walk(top_object, 0)


def assert_no_duplicate_plist_keys(raw, label='plist'):
    """Reject duplicate keys in any dict of an XML or binary plist.

    plistlib silently keeps the last duplicate, so a second
    CFBundleVersion (spelled with an entity, or in a binary
    plist) would make the value a gate reads ambiguous.
    """
    try:
        if raw.startswith(b'bplist00'):
            _binary_plist_duplicate_keys(raw)
        else:
            _xml_plist_duplicate_keys(raw)
    except ValueError as error:
        raise ValueError(f'{label}: {error}') from error
    except (ET.ParseError, UnicodeDecodeError, IndexError) as error:
        raise ValueError(f'{label}: unreadable plist: {error}') from error


def artifact_path():
    project = Path(__file__).resolve().parents[1]
    raw = (project/'ZTEControl/Info.plist').read_bytes()
    assert_no_duplicate_plist_keys(raw, 'Info.plist')
    metadata = plistlib.loads(raw)
    version = metadata['CFBundleShortVersionString']
    build = metadata['CFBundleVersion']
    # No leading zeros and no build 0: "0.08.8"/"033" would name a
    # different artifact than the version the app reports.
    component = r'(?:0|[1-9][0-9]*)'
    if not isinstance(version, str) or not isinstance(build, str) \
            or not re.fullmatch(
                component + r'(?:\.' + component + r'){2}', version) \
            or not re.fullmatch(r'[1-9][0-9]*', build):
        raise ValueError('Invalid release version or build number in Info.plist')
    return f'build/zte-Messi-{version}-build{build}-review.ipa'


if __name__ == '__main__':
    if len(sys.argv) != 1:
        print('usage: artifact_path.py (no arguments)', file=sys.stderr)
        sys.exit(2)
    print(artifact_path())
