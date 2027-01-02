if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import zipfile, sys, os, hashlib, struct, plistlib, json, re, stat
from pathlib import Path
from artifact_path import artifact_path, assert_no_duplicate_plist_keys
if len(sys.argv) != 2:
    print('usage: verify_ipa.py <ipa>', file=sys.stderr)
    sys.exit(2)


def _strict_json_loads(text):
    """Bundle JSON with duplicate keys rejected, not last-wins."""
    def _no_duplicates(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f'duplicate JSON key {key!r}')
            result[key] = value
        return result
    def _reject_constant(constant):
        raise ValueError(f'non-finite JSON constant {constant}')
    return json.loads(text, object_pairs_hook=_no_duplicates,
                      parse_constant=_reject_constant)


path = Path(sys.argv[1])
assert path.name == Path(artifact_path()).name
source_root = Path(__file__).resolve().parents[1]
_source_plist_raw = (source_root/"ZTEControl/Info.plist").read_bytes()
assert_no_duplicate_plist_keys(_source_plist_raw, 'source Info.plist')
source_plist = plistlib.loads(_source_plist_raw)
version = source_plist["CFBundleShortVersionString"]
build = source_plist["CFBundleVersion"]
root = "Payload/ZTEControl.app/"
with zipfile.ZipFile(path) as archive:
    assert archive.testzip() is None
    names = archive.namelist()
    assert len(names) == len(set(names))
    # Case-insensitive duplicates collide on the device filesystem
    # even though the zip allows both spellings.
    assert len(names) == len({n.lower() for n in names}), "case-duplicate entries"
    # No symlinks or special files: every entry is a regular file
    # or a directory, whatever its external attributes claim.
    for info_entry in archive.infolist():
        mode = info_entry.external_attr >> 16
        if stat.S_IFMT(mode):
            assert stat.S_ISREG(mode) or stat.S_ISDIR(mode), \
                (info_entry.filename, oct(mode))
    # Bundle tree whitelist: exactly the app payload this project
    # ships, nothing smuggled beside it.
    allowed_files = {root + name for name in (
        "ZTEControl", "Info.plist", "Assets.car", "GameServers.json",
        "PrivacyInfo.xcprivacy", "PkgInfo")}
    allowed_dirs = {"Payload/", root}
    for n in names:
        if n.endswith("/"):
            assert n in allowed_dirs, f"unexpected directory {n}"
        else:
            assert n in allowed_files, f"unexpected bundle file {n}"
    assert {root + name for name in (
        "ZTEControl", "Info.plist", "Assets.car", "GameServers.json",
        "PrivacyInfo.xcprivacy", "PkgInfo")} <= set(names), \
        "bundle file missing"
    # Assets.car and PkgInfo must carry content, not just exist.
    # PkgInfo's exact bytes are not pinned: nothing in the gates
    # or docs records the creator code of the real IPA, so only
    # presence + non-empty is asserted (no APPL???? guess).
    assert archive.getinfo(root+"Assets.car").file_size > 0, \
        "Assets.car is empty"
    assert archive.getinfo(root+"PkgInfo").file_size > 0, \
        "PkgInfo is empty"
    assert all(n == "Payload/" or (n.startswith(root) and ".." not in n.split("/")) for n in names)
    # Unsigned review IPA: no signature, provisioning profile or
    # entitlements anywhere, including inside _CodeSignature/.
    lowered = [n.lower() for n in names]
    assert not any("_codesignature/" in n or n.endswith("_codesignature") for n in lowered)
    assert not any("embedded.mobileprovision" in n or n.endswith(".mobileprovision") for n in lowered)
    assert not any("entitlement" in n for n in lowered)
    assert not any(n.endswith((".p12",".cer",".key",".swift",".pem")) for n in lowered)
    _plist_raw = archive.read(root+"Info.plist")
    assert_no_duplicate_plist_keys(_plist_raw, 'bundled Info.plist')
    plist = plistlib.loads(_plist_raw)
    assert plist["CFBundleIdentifier"] == "com.nasser.ztecontrol"
    assert plist["CFBundleDisplayName"] == "zte Messi"
    assert plist["CFBundleShortVersionString"] == version and plist["CFBundleVersion"] == build
    assert plist["CFBundleSupportedPlatforms"] == ["iPhoneOS"] and plist["UIDeviceFamily"] == [1]
    assert plist["MinimumOSVersion"] == "16.0" and plist["NSLocalNetworkUsageDescription"]
    assert plist["CFBundleExecutable"] == "ZTEControl" and root+"Assets.car" in names
    # The gaming catalog is loaded from the bundle at runtime; an
    # IPA without it would silently fall back to the mirrored table.
    assert root+"GameServers.json" in names, "GameServers.json missing from IPA"
    _game_db = _strict_json_loads(
        archive.read(root+"GameServers.json").decode('utf-8'))
    assert _game_db["schemaVersion"] == 1 and len(_game_db["entries"]) == 13
    # The bundled catalog is the source catalog, byte-for-byte
    # after parsing: a stale or edited copy must not ship.
    _source_db = _strict_json_loads(
        (source_root/"ZTEControl/GameServers.json").read_text(encoding='utf-8'))
    assert _game_db == _source_db, "bundled GameServers.json != source"
    # Privacy manifest must ship inside the app, not only exist in
    # the project: App Store rejection is about the bundle.
    assert root+"PrivacyInfo.xcprivacy" in names, "PrivacyInfo.xcprivacy missing from IPA"
    _priv_raw = archive.read(root+"PrivacyInfo.xcprivacy")
    assert_no_duplicate_plist_keys(_priv_raw, 'bundled PrivacyInfo.xcprivacy')
    _priv = plistlib.loads(_priv_raw)
    assert _priv["NSPrivacyTracking"] is False
    assert any(e["NSPrivacyAccessedAPIType"]=="NSPrivacyAccessedAPICategoryUserDefaults"
               and "CA92.1" in e["NSPrivacyAccessedAPITypeReasons"]
               for e in _priv["NSPrivacyAccessedAPITypes"])
    _source_priv_raw = \
        (source_root/"ZTEControl/PrivacyInfo.xcprivacy").read_bytes()
    assert_no_duplicate_plist_keys(
        _source_priv_raw, 'source PrivacyInfo.xcprivacy')
    _source_priv = plistlib.loads(_source_priv_raw)
    assert _priv == _source_priv, "bundled privacy manifest != source"
    ats = plist.get("NSAppTransportSecurity", {})
    assert ats.get("NSAllowsArbitraryLoads") is not True, "ATS must not allow arbitrary loads"
    assert ats.get("NSAllowsLocalNetworking") is True, "ATS local networking must stay explicit"
    assert not any(k.startswith("NSException") for k in ats), "ATS exceptions are not approved"
    # ATS and privacy keys in the bundle equal the source plist:
    # no extra NS* usage description or exception may appear only
    # in the shipped bundle.
    assert ats == source_plist.get("NSAppTransportSecurity"), ats
    assert {k for k in plist if k.startswith("NS")} == \
        {k for k in source_plist if k.startswith("NS")}, sorted(plist)
    assert plist["NSLocalNetworkUsageDescription"] == \
        source_plist["NSLocalNetworkUsageDescription"]
    # Bundle Info.plist keys: source keys plus the generated keys
    # Xcode adds, nothing else.
    assert set(plist) <= set(source_plist) | {
        "BuildMachineOSBuild", "CFBundleIconName", "CFBundleIcons",
        "CFBundleSupportedPlatforms", "DTCompiler", "DTPlatformBuild",
        "DTPlatformName", "DTPlatformVersion", "DTSDKBuild",
        "DTSDKName", "DTXcode", "DTXcodeBuild", "MinimumOSVersion",
        "UIDeviceFamily"}, sorted(set(plist) - set(source_plist))
    for key, value in source_plist.items():
        if isinstance(value, str) and value.startswith("$("):
            continue
        assert plist.get(key) == value, (key, plist.get(key), value)
    executable = root+plist["CFBundleExecutable"]
    assert archive.getinfo(executable).external_attr >> 16 & 0o111
    # Fixture arguments derived from the code that reads them
    # (CommandLine.arguments/args/arguments .contains("-...")),
    # so a new fixture cannot ship by being absent from a
    # hand-kept list here.
    fixture_args = set()
    for swift_path in (source_root/"ZTEControl").glob("*.swift"):
        fixture_args |= set(re.findall(
            r'(?:CommandLine\.arguments|\bargs|\barguments)'
            r'\.contains\("(-[a-z][a-z0-9-]+)"\)',
            swift_path.read_text(encoding='utf-8')))
    assert len(fixture_args) >= 15, fixture_args
    for argument in (b"-offline-radio", b"-dashboard-fixture",
                     b"-wide-fixture", b"-sa-with-stale-lte",
                     b"-band-fixture", b"-neighbor-fixture",
                     b"-neighbor-scan-fixture", b"-nr-lock-fixture",
                     b"nr-lock-switch-fixture", b"-bands-capture-grid",
                     b"-conflict", b"-lte-plus", b"-missing-lte-band",
                     b"-bands-capture-shortcuts",
                     b"-ui-toolkit-large-type",
                     b"-reset-dashboard-professional",
                     b"-reset-saved-routers", b"-reset-gaming-last-game"):
        fixture_args.add(argument.decode())
    # Every file in the bundle is scanned, not only the main
    # executable: a fixture string or marker in any shipped file
    # means debug code reached the bundle.
    macho_magics = {0xfeedfacf, 0xfeedface, 0xcafebabe, 0xcafebabf}
    allowed_load_commands = {
        0x19,        # LC_SEGMENT_64
        0x80000022,  # LC_DYLD_INFO_ONLY
        0x80000033,  # LC_DYLD_EXPORTS_TRIE
        0x80000034,  # LC_DYLD_CHAINED_FIXUPS
        0x2,         # LC_SYMTAB
        0xb,         # LC_DYSYMTAB
        0xe,         # LC_LOAD_DYLINKER
        0x1b,        # LC_UUID
        0x25,        # LC_VERSION_MIN_IPHONEOS
        0x32,        # LC_BUILD_VERSION
        0x2a,        # LC_SOURCE_VERSION
        0x80000028,  # LC_MAIN
        0xc,         # LC_LOAD_DYLIB
        0x80000018,  # LC_LOAD_WEAK_DYLIB
        0x8000001c,  # LC_RPATH
        0x26,        # LC_FUNCTION_STARTS
        0x29,        # LC_DATA_IN_CODE
        0x2c,        # LC_ENCRYPTION_INFO_64
        0x1f,        # LC_REEXPORT_DYLIB
        0x8000001f,  # LC_LOAD_UPWARD_DYLIB
        0x80000023,  # LC_DYLD_ENVIRONMENT
    }
    binaries = []
    for n in names:
        if n.endswith("/"):
            continue
        data = archive.read(n)
        for argument in fixture_args:
            assert argument.encode() not in data, (n, argument)
        assert b"DO-NOT-SAVE" not in data, n
        if len(data) >= 4 and struct.unpack_from(">I", data)[0] \
                in macho_magics or len(data) >= 4 and \
                struct.unpack_from("<I", data)[0] in macho_magics:
            binaries.append(n)
            # Only the main executable may be a Mach-O binary.
            assert n == executable, f"unexpected binary {n}"
    assert binaries == [executable], binaries
    code = archive.read(executable)
    magic, cpu, _, kind, ncmds = struct.unpack_from("<5I", code)
    assert (magic, cpu, kind) == (0xfeedfacf, 0x0100000c, 2)
    pos = 32
    platforms = []
    min_versions = []
    text_segments = []
    entry_offsets = []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", code, pos)
        assert cmd != 0x1d, "LC_CODE_SIGNATURE present in unsigned review IPA"
        assert cmd in allowed_load_commands, \
            f"unreviewed Mach-O load command {cmd:#x}"
        assert size >= 8 and pos + size <= len(code)
        if cmd == 0x19:  # LC_SEGMENT_64
            assert size >= 72, "truncated LC_SEGMENT_64"
            segname = code[pos + 8:pos + 24].split(b"\0")[0]
            fileoff, filesize = struct.unpack_from(
                "<QQ", code, pos + 40)
            if segname == b"__TEXT":
                text_segments.append((fileoff, filesize))
        if cmd == 0x80000028:  # LC_MAIN: entryoff, stacksize
            assert size >= 24, "truncated LC_MAIN"
            entry_offsets.append(
                struct.unpack_from("<Q", code, pos + 8)[0])
        if cmd == 0x32:  # LC_BUILD_VERSION: platform, minos, sdk
            platform, minos, _sdk = struct.unpack_from(
                "<III", code, pos + 8)
            platforms.append(platform)
            min_versions.append(minos)
        if cmd == 0x25:  # LC_VERSION_MIN_IPHONEOS: version, sdk
            min_versions.append(
                struct.unpack_from("<I", code, pos + 8)[0])
        pos += size
    # Exactly one __TEXT segment whose file range lies inside
    # the executable, and the LC_MAIN entry point inside that
    # range: a header-only or out-of-file segment/entry is not
    # a runnable app binary, whatever the magic says.
    assert len(text_segments) == 1, \
        f"__TEXT segments: {text_segments}"
    _text_off, _text_size = text_segments[0]
    assert _text_size > 0 and _text_off <= len(code) \
        and _text_size <= len(code) - _text_off, \
        f"__TEXT file range {_text_off}+{_text_size} outside " \
        f"{len(code)}-byte executable"
    assert len(entry_offsets) == 1, f"LC_MAIN entries: {entry_offsets}"
    assert _text_off <= entry_offsets[0] < _text_off + _text_size, \
        f"entryoff {entry_offsets[0]} outside __TEXT filesize " \
        f"range {_text_off}..{_text_off + _text_size}"
    assert platforms == [2]
    # Minimum OS in the binary itself is 16.0, matching
    # MinimumOSVersion and the deployment target.
    assert min_versions and all(
        version == (16 << 16) for version in min_versions), min_versions
report = f"""### zte Messi {version} ({build}) — IPA file inspection only
- This script inspected only the IPA file passed to it; it did not run project, protocol, transport, model, command-fixture or UI tests, and it does not report their results
- Checked: filename matches the expected review artifact name; archive integrity (`testzip`), no duplicate or case-duplicate entries, entries confined to the whitelisted `Payload/ZTEControl.app/` tree with no `..` path components, no symlinks, and no `_CodeSignature/`, provisioning profile, entitlements, certificate, key or Swift-source entries anywhere in the archive
- Checked ATS in `Info.plist`: arbitrary loads not allowed, local networking explicitly allowed, no ATS exception domains
- Checked `Info.plist`: bundle identifier, display name, version/build matching the source plist, `iPhoneOS` platform, iPhone device family, minimum OS 16.0, local-network usage description, executable name, and presence of `Assets.car`, a `GameServers.json` identical to the source catalog, and a privacy manifest identical to the source
- Checked the executable: execute permission bit, arm64 Mach-O executable header, whitelisted load commands with iOS as the sole build-version platform and minimum OS 16.0 in the binary, exactly one `__TEXT` segment whose file range lies inside the executable with the `LC_MAIN` entry offset inside it, non-empty `Assets.car` and `PkgInfo` (PkgInfo content not pinned), no duplicate plist keys (entity-decoded, XML or binary) or duplicate JSON keys in the bundle catalog, no other Mach-O binary in the bundle, and absence of the simulator fixture arguments (derived from the app code) and `DO-NOT-SAVE` marker in every bundle file
- No live device or router test was performed by this script
- SHA-256 `{hashlib.sha256(path.read_bytes()).hexdigest()}`
"""
print(report)
if os.getenv("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"],"a") as f:
        f.write(report)
