import zipfile, sys, os, hashlib, struct, plistlib, json
from pathlib import Path
from artifact_path import artifact_path
path = Path(sys.argv[1])
assert path.name == Path(artifact_path()).name
source_plist = plistlib.loads((Path(__file__).resolve().parents[1]/"ZTEControl/Info.plist").read_bytes())
version = source_plist["CFBundleShortVersionString"]
build = source_plist["CFBundleVersion"]
root = "Payload/ZTEControl.app/"
with zipfile.ZipFile(path) as archive:
    assert archive.testzip() is None
    names = archive.namelist()
    assert len(names) == len(set(names))
    assert all(n == "Payload/" or (n.startswith(root) and ".." not in n.split("/")) for n in names)
    # Unsigned review IPA: no signature, provisioning profile or
    # entitlements anywhere, including inside _CodeSignature/.
    lowered = [n.lower() for n in names]
    assert not any("_codesignature/" in n or n.endswith("_codesignature") for n in lowered)
    assert not any("embedded.mobileprovision" in n or n.endswith(".mobileprovision") for n in lowered)
    assert not any("entitlement" in n for n in lowered)
    assert not any(n.endswith((".p12",".cer",".key",".swift",".pem")) for n in lowered)
    plist = plistlib.loads(archive.read(root+"Info.plist"))
    assert plist["CFBundleIdentifier"] == "com.nasser.ztecontrol"
    assert plist["CFBundleDisplayName"] == "zte Messi"
    assert plist["CFBundleShortVersionString"] == version and plist["CFBundleVersion"] == build
    assert plist["CFBundleSupportedPlatforms"] == ["iPhoneOS"] and plist["UIDeviceFamily"] == [1]
    assert plist["MinimumOSVersion"] == "16.0" and plist["NSLocalNetworkUsageDescription"]
    assert plist["CFBundleExecutable"] == "ZTEControl" and root+"Assets.car" in names
    # The gaming catalog is loaded from the bundle at runtime; an
    # IPA without it would silently fall back to the mirrored table.
    assert root+"GameServers.json" in names, "GameServers.json missing from IPA"
    _game_db = json.loads(archive.read(root+"GameServers.json"))
    assert _game_db["schemaVersion"] == 1 and len(_game_db["entries"]) == 13
    # Privacy manifest must ship inside the app, not only exist in
    # the project: App Store rejection is about the bundle.
    assert root+"PrivacyInfo.xcprivacy" in names, "PrivacyInfo.xcprivacy missing from IPA"
    _priv = plistlib.loads(archive.read(root+"PrivacyInfo.xcprivacy"))
    assert _priv["NSPrivacyTracking"] is False
    assert any(e["NSPrivacyAccessedAPIType"]=="NSPrivacyAccessedAPICategoryUserDefaults"
               and "CA92.1" in e["NSPrivacyAccessedAPITypeReasons"]
               for e in _priv["NSPrivacyAccessedAPITypes"])
    ats = plist.get("NSAppTransportSecurity", {})
    assert ats.get("NSAllowsArbitraryLoads") is not True, "ATS must not allow arbitrary loads"
    assert ats.get("NSAllowsLocalNetworking") is True, "ATS local networking must stay explicit"
    assert not any(k.startswith("NSException") for k in ats), "ATS exceptions are not approved"
    executable = root+plist["CFBundleExecutable"]
    assert archive.getinfo(executable).external_attr >> 16 & 0o111
    code = archive.read(executable)
    magic,cpu,_,kind,ncmds = struct.unpack_from("<5I",code)
    assert (magic,cpu,kind)==(0xfeedfacf,0x0100000c,2)
    pos = 32
    platforms = []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II",code,pos)
        assert cmd != 0x1d, "LC_CODE_SIGNATURE present in unsigned review IPA"
        if cmd == 0x32:
            platforms.append(struct.unpack_from("<I",code,pos+8)[0])
        assert size >= 8 and pos + size <= len(code)
        pos += size
    assert platforms == [2]
    assert b"-offline-radio" not in code and b"-dashboard-fixture" not in code and b"-wide-fixture" not in code
    for argument in (b"-sa-with-stale-lte",b"-band-fixture",b"-neighbor-fixture",b"-neighbor-scan-fixture",b"-nr-lock-fixture",b"nr-lock-switch-fixture",b"-bands-capture-grid",b"-conflict",b"-lte-plus",b"-missing-lte-band",b"-bands-capture-shortcuts",b"-ui-toolkit-large-type",b"-reset-dashboard-professional",b"-reset-saved-routers",b"-reset-gaming-last-game"):
        assert argument not in code
    assert b"DO-NOT-SAVE" not in code
report = f"""### zte Messi {version} ({build}) — IPA file inspection only
- This script inspected only the IPA file passed to it; it did not run project, protocol, transport, model, command-fixture or UI tests, and it does not report their results
- Checked: filename matches the expected review artifact name; archive integrity (`testzip`), no duplicate entries, entries confined to `Payload/ZTEControl.app/` with no `..` path components, and no `_CodeSignature/`, provisioning profile, entitlements, certificate, key or Swift-source entries anywhere in the archive
- Checked ATS in `Info.plist`: arbitrary loads not allowed, local networking explicitly allowed, no ATS exception domains
- Checked `Info.plist`: bundle identifier, display name, version/build matching the source plist, `iPhoneOS` platform, iPhone device family, minimum OS 16.0, local-network usage description, executable name, and presence of `Assets.car` and a valid `GameServers.json` (schema 1, 13 entries)
- Checked the executable: execute permission bit, arm64 Mach-O executable header, well-formed load commands with iOS as the sole build-version platform, and absence of the simulator fixture arguments and `DO-NOT-SAVE` marker listed in this script
- No live device or router test was performed by this script
- SHA-256 `{hashlib.sha256(path.read_bytes()).hexdigest()}`
"""
print(report)
if os.getenv("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"],"a") as f:
        f.write(report)
