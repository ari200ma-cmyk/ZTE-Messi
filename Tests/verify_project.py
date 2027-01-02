"""Structural check only; run Swift checks and xcodebuild on macOS."""
from pathlib import Path
import re, plistlib, json, xml.etree.ElementTree as ET, hashlib
root=Path(__file__).resolve().parents[1]
# Fail early if the README headline drifts from the shipped version.
with (root/'ZTEControl/Info.plist').open('rb') as f:
    _info=plistlib.load(f)
_readme_head=(root/'README.md').read_text().splitlines()[0]
assert _readme_head.startswith(f"# ZTE Messi {_info['CFBundleShortVersionString']} ({_info['CFBundleVersion']})"),_readme_head
# Dashboard UI version must match Info.plist everywhere it is written
# literally: the design-token comment and the review IPA name in README.
_version=_info['CFBundleShortVersionString']; _build=_info['CFBundleVersion']
_design_head=(root/'ZTEControl/MessiDesign.swift').read_text().splitlines()[:60]
assert any(f"{_version} dashboard" in line for line in _design_head),(
    f"Dashboard UI version mismatch: expected {_version}, found design comment {_design_head}")
_readme=(root/'README.md').read_text()
assert f"zte-Messi-{_version}-build{_build}-review.ipa" in _readme,(
    f"Dashboard UI version mismatch: expected {_version} build {_build} IPA name in README")
api=(root/'ZTEControl/RouterAPI.swift').read_text()
ui=(root/'ZTEControl/ZTEControlApp.swift').read_text()
profile=(root/'ZTEControl/Profiles.swift').read_text()
pbx=(root/'ZTEControl.xcodeproj/project.pbxproj').read_text()
definitions=set(re.findall(r'^\s*([A-F0-9]{24}) =',pbx,re.M))
references=set(re.findall(r'\b[A-F0-9]{24}\b',pbx))
assert references==definitions,(references-definitions,definitions-references)
for path in re.findall(r'path = ([\w.]+);',pbx):
    if path.endswith(('.swift','.plist','.xcassets','.json','.xcprivacy')):
        assert (root/'ZTEControl'/path).exists() or (root/'UITests'/path).exists(),path
# GameServers.json must be copied into the app bundle, not merely
# referenced: its PBXBuildFile must sit in a Resources phase.
_game_ref=re.search(r'([A-F0-9]{24}) = \{isa = PBXFileReference;[^}]*path = GameServers\.json;',pbx)
assert _game_ref,'GameServers.json file reference missing'
_game_build=re.search(r'([A-F0-9]{24}) = \{isa = PBXBuildFile; fileRef = '+_game_ref.group(1)+r';\}',pbx)
assert _game_build,'GameServers.json build file missing'
_resource_phases=re.findall(r'isa = PBXResourcesBuildPhase;[^}]*files = \(([^)]*)\);',pbx)
assert any(_game_build.group(1) in phase for phase in _resource_phases),(
    'GameServers.json is not in a Resources build phase')
# Privacy manifest: UserDefaults is a required-reason API; without
# PrivacyInfo.xcprivacy in Resources, App Store upload is rejected.
_priv_ref=re.search(r'([A-F0-9]{24}) = \{isa = PBXFileReference;[^}]*path = PrivacyInfo\.xcprivacy;',pbx)
assert _priv_ref,'PrivacyInfo.xcprivacy file reference missing'
_priv_build=re.search(r'([A-F0-9]{24}) = \{isa = PBXBuildFile; fileRef = '+_priv_ref.group(1)+r';\}',pbx)
assert _priv_build and any(_priv_build.group(1) in phase for phase in _resource_phases),(
    'PrivacyInfo.xcprivacy is not in a Resources build phase')
with (root/'ZTEControl/PrivacyInfo.xcprivacy').open('rb') as f:
    _priv=plistlib.load(f)
assert _priv['NSPrivacyTracking'] is False
assert any(e['NSPrivacyAccessedAPIType']=='NSPrivacyAccessedAPICategoryUserDefaults'
           and 'CA92.1' in e['NSPrivacyAccessedAPITypeReasons']
           for e in _priv['NSPrivacyAccessedAPITypes'])
# Reverse direction: a Swift file on disk that never entered the
# project would silently not compile into the app or tests.
_pbx_swift=set(re.findall(r'path = ([\w]+\.swift);',pbx))
_disk_swift={p.name for p in (root/'ZTEControl').rglob('*.swift')} | {p.name for p in (root/'UITests').rglob('*.swift')}
assert _disk_swift==_pbx_swift,(_disk_swift-_pbx_swift,_pbx_swift-_disk_swift)
# Same reverse check for bundle resources anywhere under ZTEControl.
_pbx_res=set(re.findall(r'path = ([\w.]+\.(?:json|xcprivacy|xcassets));',pbx))
_disk_res={p.name for p in (root/'ZTEControl').rglob('*')
           if (p.suffix in ('.json','.xcprivacy') and not any(part.endswith('.xcassets') for part in p.parts)) or p.suffix=='.xcassets'}
assert _disk_res==_pbx_res,(_disk_res-_pbx_res,_pbx_res-_disk_res)
# Every Swift file and the asset catalog must sit in a build phase,
# not merely be referenced: a leaf file dropped from Sources would
# silently vanish from the app (or zero out the UI tests).
_source_phases=re.findall(r'isa = PBXSourcesBuildPhase;[^}]*files = \(([^)]*)\)',pbx)
for _path in sorted(_pbx_swift)+['Assets.xcassets']:
    _ref=re.search(r'([A-F0-9]{24}) = \{isa = PBXFileReference;[^}]*path = '+re.escape(_path)+r';',pbx)
    assert _ref,_path
    _build=re.search(r'([A-F0-9]{24}) = \{isa = PBXBuildFile; fileRef = '+_ref.group(1)+r';\}',pbx)
    _phases=_resource_phases if _path.endswith('.xcassets') else _source_phases
    assert _build and any(_build.group(1) in phase for phase in _phases),(
        _path+' is referenced but not in a build phase')
with (root/'ZTEControl/Info.plist').open('rb') as f:
    info=plistlib.load(f)
assert 'NSLocalNetworkUsageDescription' in info and info['CFBundleDisplayName']=='zte Messi'
ET.parse(root/'ZTEControl.xcodeproj/xcshareddata/xcschemes/ZTEControl.xcscheme')
for asset in root.rglob('Contents.json'): json.loads(asset.read_text())
for field in ['BAND_SELECT','WAN_PERFORM_NR5G_BAND_LOCK','lte_band_mask','nr5g_band_mask','LD','SHA256','stok','AD']:
    assert field in api,field
mask=int(re.search(r'lteAutoMask: UInt64 = (0x[0-9A-F]+)',api).group(1),16)
for band in [28,8,3,1,40,20,41,38]:
    assert mask & (1<<(band-1)),band
assert sum(1<<(i-1) for i in (1,3,20))==0x80005
assert sum(1<<(i-1) for i in (28,8,3,1,40))==0x8008000085
assert '"STC":[1,3,8,28,40]' in profile
assert '"Mobily":[1,3,20,38,41]' in profile
nr_auto_bands=set(map(int,re.search(r"static let nrAutoBands = \[([0-9, ]+)\]",api).group(1).split(",")))
assert 40 not in nr_auto_bands
assert 'nrBands = (nrAutoBands + [40]).sorted()' in api
assert '(auto ? nrAutoBands : bands.sorted())' in api
nr_bands=nr_auto_bands|{40}
for carrier, expected in {"STC":{40,77,78},"Mobily":{41,77,78},"Zain":{41,78}}.items():
    match=re.search(r'"'+carrier+r'": \[([0-9, ]+)\]',api)
    assert set(map(int,match.group(1).split(",")))==expected
    assert expected <= nr_bands
assert 'draft.presets' in ui and 'RouterProtocol.saudiNRCores' in profile
assert '[1,28,40,41,77,78]' in profile and '[1,3,7,8,20,28,38,40,41]' in profile and 'draft.current.toggle(band)' in ui
assert '3.3–4.2 GHz' in api and '3.3–3.8 GHz' in api

assert 'kSecAttrAccessibleWhenUnlockedThisDeviceOnly' in profile
assert 'config.allowsCellularAccess = false' in api
assert 'completionHandler(nil)' in api
assert all('WKWebView' not in p.read_text() for p in (root/'ZTEControl').glob('*.swift'))
assert 'struct RadioSnapshot' in api and 'case active, waiting, single, unknown' in api
assert 'net_select' in api and 'Z5g_rsrq' in api
assert 'loginViaGET' not in api and '"goformId":"LOGIN"' in api and 'isLogin: true' in api
assert 'NSAllowsLocalNetworking' in (root/'ZTEControl/Info.plist').read_text()
assert 'NSAllowsArbitraryLoads' not in (root/'ZTEControl/Info.plist').read_text()
assert 'loginfo' in api.split('static let statusFields',1)[1].split('\n',1)[0]
assert 'md5(md5(inner + firmware) + rd)' in api and 'tokenAlgorithm' not in api
assert 'read("RD",multiData:false)' in api
assert 'func changeCombined' in profile and 'DisclosureGroup("خيارات الدمج"' in ui
assert 'store.apply(item)' in ui and '.sheet(item:$request)' in ui and 'BandConfirmSheet' in ui
assert 'struct CombinedBandView' not in ui and 'struct JointBandPicker' not in ui
assert 'BandView(store:store)' in ui and 'nav-home' in ui and 'nav-services' in ui
assert '.disabled(!store.ready || !draft.current.valid)' in ui
readback=profile.split('private func refreshStatus',1)[1].split('func apply(',1)[0]
assert 'startPolling(immediate: true)' in profile
assert 'if case RouterError.noSession = error' in readback
# Slice to the end of the noSession block, not the first return inside
# it: the endSession fallback sits after that return.
_nosession=readback.split('if case RouterError.noSession = error',1)[1].split('interruptReading()',1)[0]
assert 'await recoverAndRefresh(current,original:original)' in _nosession
assert _nosession.index('recoverAndRefresh') < _nosession.index('await endSession(current,expired:true)')
assert readback.count('await recoverAndRefresh(current,original:original)') == 2
assert 'interruptReading()' in readback and 'await refreshStatus(current)' in profile.split('func changeCombined',1)[1].split('private func recordTelemetry',1)[0]
assert 'try await verifyRecoveryBoundary()' in (root/'Tests/ProtocolChecks.swift').read_text()
section=profile.split('func changeCombined',1)[1]
assert section.index('RouterProtocol.lteMask') < section.index('current.setLTE')
assert section.index('RouterProtocol.nrMask') < section.index('current.setLTE') < section.index('current.setNR')
assert 'modeBlocksDual' in section
diag=(root/'Diagnostics/Router_ReadOnly_Diagnostic.js').read_text()
assert 'method:"GET"' in diag and 'redirect:"error"' in diag
assert 'goform_set_cmd_process' not in diag
assert 'https://' not in diag

swift_checks=(root/'Tests/ProtocolChecks.swift').read_text()
expected_hash=hashlib.sha256((hashlib.sha256(b'test-password').hexdigest().upper()+'TEST-CHALLENGE').encode()).hexdigest().upper()
expected_ad=hashlib.md5((hashlib.md5(b'AB').hexdigest()+'C').encode()).hexdigest()
assert expected_hash in swift_checks and expected_ad in swift_checks
# iOS 16.0 target: presentationBackground (16.4) only behind availability.
_design=(root/'ZTEControl/MessiDesign.swift').read_text()
assert '#available(iOS 16.4, *)' in _design and _design.count('presentationBackground(.clear)') == 1
assert 'clearPresentationBackground()' in _design
# Drafts are not seeded; cells open on neighbors; fixture Wi-Fi is on.
_dashboard=(root/'ZTEControl/DashboardView.swift').read_text()
assert 'seedDraft' not in _dashboard and 'seedDraftFromConfigured' not in ui
assert 'initialSection:Int = 1' in (root/'ZTEControl/RadioViews.swift').read_text()
assert 'wifiAvailable = true' in profile
# --- Scheme, assets, target-phase and group-path pins ---
# Parse pbx objects once: id -> fields (quoted values unquoted,
# parenthesised lists kept as id lists).
def _pbx_objects(text):
    objects = {}
    for line in text.splitlines():
        match = re.match(r'\s*([A-F0-9]{24}) = \{(.*)\};\s*$', line)
        if not match:
            continue
        fields = {}
        for part in re.findall(r'(\w+) = ("(?:[^"\\]|\\.)*"|\([^)]*\)|[^;]+);',
                               match.group(2)):
            key, value = part
            value = value.strip()
            if value.startswith('"'):
                value = value[1:-1]
            elif value.startswith('('):
                value = [item.strip() for item in
                         value[1:-1].split(',') if item.strip()]
            fields[key] = value
        objects[match.group(1)] = fields
    return objects
_objects = _pbx_objects(pbx)
_targets = {fields['name']: (oid, fields) for oid, fields in _objects.items()
            if fields.get('isa') == 'PBXNativeTarget'}
assert set(_targets) == {'ZTEControl', 'ZTEControlUITests'}, _targets.keys()
# Scheme: UI tests are not skipped, blueprint ids are the real
# target ids, and both targets build for testing.
_scheme = ET.parse(root/'ZTEControl.xcodeproj/xcshareddata/xcschemes/ZTEControl.xcscheme').getroot()
_testables = _scheme.findall('.//TestableReference')
assert _testables and all(el.get('skipped') == 'NO' for el in _testables), \
    'UI tests skipped in scheme'
for _el in _testables:
    _ref = _el.find('BuildableReference')
    assert _ref is not None
    assert _ref.get('BlueprintName') == 'ZTEControlUITests'
    assert _ref.get('BlueprintIdentifier') == _targets['ZTEControlUITests'][0]
_build_entries = _scheme.findall('.//BuildActionEntry')
assert _build_entries, 'scheme has no build entries'
for _entry in _build_entries:
    assert _entry.get('buildForTesting') == 'YES', 'target not built for testing'
    _ref = _entry.find('BuildableReference')
    assert _ref is not None and _ref.get('BlueprintName') in _targets
    assert _ref.get('BlueprintIdentifier') == \
        _targets[_ref.get('BlueprintName')][0]
# Every filename named in a Contents.json exists beside it, and
# the 1024 app icon really is 1024x1024 (PNG IHDR).
for _contents_path in sorted(root.rglob('Contents.json')):
    _contents = json.loads(_contents_path.read_text())
    for _image in _contents.get('images', []):
        _filename = _image.get('filename')
        if not _filename:
            continue
        _file = _contents_path.parent / _filename
        assert _file.is_file(), f'{_contents_path}: missing {_filename}'
        if _image.get('size') == '1024x1024':
            _head = _file.read_bytes()[:24]
            assert _head[:8] == b'\x89PNG\r\n\x1a\n', _file
            _width = int.from_bytes(_head[16:20], 'big')
            _height = int.from_bytes(_head[20:24], 'big')
            assert (_width, _height) == (1024, 1024), \
                f'{_file}: icon is {_width}x{_height}'
# Files belong to their own target's phase specifically: app
# sources/resources in the app target, UI-test source in the
# UI-test target, and nowhere else.
_file_refs = {fields['path']: oid for oid, fields in _objects.items()
              if fields.get('isa') == 'PBXFileReference' and 'path' in fields}
_build_files = {fields['fileRef']: oid for oid, fields in _objects.items()
                if fields.get('isa') == 'PBXBuildFile'}
def _phase_files(target_name, isa):
    _oid, _fields = _targets[target_name]
    files = set()
    for _phase_id in _fields['buildPhases']:
        _phase = _objects[_phase_id]
        if _phase.get('isa') == isa:
            files.update(_phase.get('files', []))
    return files
_app_sources = _phase_files('ZTEControl', 'PBXSourcesBuildPhase')
_app_resources = _phase_files('ZTEControl', 'PBXResourcesBuildPhase')
_ui_sources = _phase_files('ZTEControlUITests', 'PBXSourcesBuildPhase')
_ui_resources = _phase_files('ZTEControlUITests', 'PBXResourcesBuildPhase')
for _path in sorted(_pbx_swift):
    _build_id = _build_files[_file_refs[_path]]
    if _path == 'RouterUITests.swift':
        assert _build_id in _ui_sources and _build_id not in _app_sources, _path
    else:
        assert _build_id in _app_sources and _build_id not in _ui_sources, _path
for _path in sorted(_pbx_res):
    _build_id = _build_files[_file_refs[_path]]
    assert _build_id in _app_resources and _build_id not in _ui_resources, _path
# Group paths resolve against the project root: ZTEControl and
# UITests groups keep path + sourceTree "<group>", every file
# reference sits in its group, and the resolved path exists.
_groups = {oid: fields for oid, fields in _objects.items()
           if fields.get('isa') == 'PBXGroup'}
_group_by_path = {}
for _oid, _fields in _groups.items():
    if 'path' in _fields:
        assert _fields.get('sourceTree') == '<group>', _fields
        _group_by_path[_fields['path']] = (_oid, _fields)
assert set(_group_by_path) == {'ZTEControl', 'UITests'}, _group_by_path.keys()
for _group_path, (_oid, _fields) in _group_by_path.items():
    assert (root / _group_path).is_dir(), _group_path
    for _child in _fields.get('children', []):
        _child_fields = _objects[_child]
        assert _child_fields.get('sourceTree') == '<group>', _child_fields
        assert (root / _group_path / _child_fields['path']).exists(), \
            (_group_path, _child_fields['path'])
for _path, _oid in _file_refs.items():
    if _path.endswith(('.app', '.xctest')):
        continue
    _expected_group = 'UITests' if _path == 'RouterUITests.swift' else 'ZTEControl'
    assert _oid in _group_by_path[_expected_group][1].get('children', []), _path
print('PASS: project references, property list, scheme, assets, endpoint fields, carrier presets, reference test vectors, credential/transport constraints.')
print('NOT RUN: Swift compilation, iOS simulator, signed IPA, live router.')
