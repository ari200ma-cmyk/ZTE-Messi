if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_project.py (no arguments)')
"""Structural check only; run Swift checks and xcodebuild on macOS."""
from pathlib import Path
import re, plistlib, json, xml.etree.ElementTree as ET, hashlib
root=Path(__file__).resolve().parents[1]
# Fail early if the README headline drifts from the shipped version.
with (root/'ZTEControl/Info.plist').open('rb') as f:
    _info=plistlib.load(f)
_readme_head=(root/'README.md').read_text(encoding='utf-8').splitlines()[0]
assert _readme_head.startswith(f"# ZTE Messi {_info['CFBundleShortVersionString']} ({_info['CFBundleVersion']})"),_readme_head
# Dashboard UI version must match Info.plist everywhere it is written
# literally: the design-token comment and the review IPA name in README.
_version=_info['CFBundleShortVersionString']; _build=_info['CFBundleVersion']
_design_head=(root/'ZTEControl/MessiDesign.swift').read_text(encoding='utf-8').splitlines()[:60]
assert any(f"{_version} dashboard" in line for line in _design_head),(
    f"Dashboard UI version mismatch: expected {_version}, found design comment {_design_head}")
_readme=(root/'README.md').read_text(encoding='utf-8')
assert f"zte-Messi-{_version}-build{_build}-review.ipa" in _readme,(
    f"Dashboard UI version mismatch: expected {_version} build {_build} IPA name in README")
api=(root/'ZTEControl/RouterAPI.swift').read_text(encoding='utf-8')
ui=(root/'ZTEControl/ZTEControlApp.swift').read_text(encoding='utf-8')
profile=(root/'ZTEControl/Profiles.swift').read_text(encoding='utf-8')
pbx=(root/'ZTEControl.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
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
for asset in root.rglob('Contents.json'): json.loads(asset.read_text(encoding='utf-8'))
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
assert all('WKWebView' not in p.read_text(encoding='utf-8') for p in (root/'ZTEControl').glob('*.swift'))
assert 'struct RadioSnapshot' in api and 'case active, waiting, single, unknown' in api
assert 'net_select' in api and 'Z5g_rsrq' in api
assert 'loginViaGET' not in api and '"goformId":"LOGIN"' in api and 'isLogin: true' in api
assert 'NSAllowsLocalNetworking' in (root/'ZTEControl/Info.plist').read_text(encoding='utf-8')
assert 'NSAllowsArbitraryLoads' not in (root/'ZTEControl/Info.plist').read_text(encoding='utf-8')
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
assert 'try await verifyRecoveryBoundary()' in (root/'Tests/ProtocolChecks.swift').read_text(encoding='utf-8')
section=profile.split('func changeCombined',1)[1]
assert section.index('RouterProtocol.lteMask') < section.index('current.setLTE')
assert section.index('RouterProtocol.nrMask') < section.index('current.setLTE') < section.index('current.setNR')
assert 'modeBlocksDual' in section
diag=(root/'Diagnostics/Router_ReadOnly_Diagnostic.js').read_text(encoding='utf-8')
assert 'method:"GET"' in diag and 'redirect:"error"' in diag
assert 'goform_set_cmd_process' not in diag
assert 'https://' not in diag

swift_checks=(root/'Tests/ProtocolChecks.swift').read_text(encoding='utf-8')
expected_hash=hashlib.sha256((hashlib.sha256(b'test-password').hexdigest().upper()+'TEST-CHALLENGE').encode()).hexdigest().upper()
expected_ad=hashlib.md5((hashlib.md5(b'AB').hexdigest()+'C').encode()).hexdigest()
assert expected_hash in swift_checks and expected_ad in swift_checks
# iOS 16.0 target: presentationBackground (16.4) only behind availability.
_design=(root/'ZTEControl/MessiDesign.swift').read_text(encoding='utf-8')
assert '#available(iOS 16.4, *)' in _design and _design.count('presentationBackground(.clear)') == 1
assert 'clearPresentationBackground()' in _design
# Drafts are not seeded; cells open on neighbors; fixture Wi-Fi is on.
_dashboard=(root/'ZTEControl/DashboardView.swift').read_text(encoding='utf-8')
assert 'seedDraft' not in _dashboard and 'seedDraftFromConfigured' not in ui
assert 'initialSection:Int = 1' in (root/'ZTEControl/RadioViews.swift').read_text(encoding='utf-8')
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
    _contents = json.loads(_contents_path.read_text(encoding='utf-8'))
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
# --- Hardening: sanitized, counted, exact re-checks ---
# The raw substring checks above can be satisfied by a comment or
# an unrelated string, and several take a first match or a
# containment where equality is the real invariant. Everything
# below re-checks on comment-stripped source (strings kept) or
# comment-and-string-stripped source (code only), with occurrence
# counts, so a decoy cannot satisfy the gate.
def _strip_swift(text, blank_strings):
    out = []
    i, n = 0, len(text)
    def comment_end(j):
        if text.startswith('//', j):
            end = text.find('\n', j)
            return n if end < 0 else end
        depth = 0
        while j < n:
            if text.startswith('/*', j):
                depth += 1; j += 2
            elif text.startswith('*/', j):
                depth -= 1; j += 2
                if depth == 0:
                    return j
            else:
                j += 1
        return n
    def string_at(j):
        hashes = 0
        while j + hashes < n and text[j + hashes] == '#':
            hashes += 1
        if text.startswith('"""', j + hashes):
            return hashes, '"""'
        if j + hashes < n and text[j + hashes] == '"':
            return hashes, '"'
        return None
    def scan_string(j):
        hashes, quote = string_at(j)
        k = j + hashes + len(quote)
        terminator = quote + '#' * hashes
        escape = '\\' + '#' * hashes
        while k < n:
            if text.startswith(terminator, k):
                return k + len(terminator)
            if text.startswith(escape + '(', k):
                k += len(escape) + 1
                depth = 1
                while k < n and depth:
                    if text.startswith('//', k) or text.startswith('/*', k):
                        k = comment_end(k)
                    elif string_at(k):
                        k = scan_string(k)
                    elif text[k] == '(':
                        depth += 1; k += 1
                    elif text[k] == ')':
                        depth -= 1; k += 1
                    else:
                        k += 1
                continue
            if text.startswith(escape, k):
                k += len(escape) + 1
                continue
            if quote == '"' and text[k] == '\n':
                break
            k += 1
        return k
    while i < n:
        if text.startswith('//', i) or text.startswith('/*', i):
            end = comment_end(i)
            out.append(''.join(c if c == '\n' else ' '
                               for c in text[i:end]))
            i = end
        elif string_at(i):
            end = scan_string(i)
            if blank_strings:
                out.append('"' + ''.join(
                    c if c == '\n' else ' ' for c in text[i:end]) + '"')
            else:
                out.append(text[i:end])
            i = end
        else:
            out.append(text[i]); i += 1
    return ''.join(out)
def _nc(name):
    return _strip_swift((root/'ZTEControl'/name).read_text(encoding='utf-8'), False)
def _code_only(name):
    return _strip_swift((root/'ZTEControl'/name).read_text(encoding='utf-8'), True)
_api_nc, _ui_nc, _profile_nc = (_nc('RouterAPI.swift'),
                               _nc('ZTEControlApp.swift'),
                               _nc('Profiles.swift'))
_api_code, _ui_code, _profile_code = (_code_only('RouterAPI.swift'),
                                      _code_only('ZTEControlApp.swift'),
                                      _code_only('Profiles.swift'))
for _field in ['BAND_SELECT', 'WAN_PERFORM_NR5G_BAND_LOCK', 'lte_band_mask',
               'nr5g_band_mask', 'LD', 'SHA256', 'stok', 'AD']:
    assert _api_nc.count(_field) >= 1, f'{_field} only in a comment'
# Exact masks/band sets, exactly one declaration each: containment
# of a few bits would pass a mask that also sets wrong bands.
_masks = re.findall(r'\blteAutoMask\s*:\s*UInt64\s*=\s*(0x[0-9A-Fa-f]+)',
                    _api_code)
assert len(_masks) == 1 and int(_masks[0], 16) == 0xA3E2AB0908DF, _masks
_nr_auto = re.findall(r'\bnrAutoBands\s*=\s*\[([0-9, ]+)\]', _api_code)
assert len(_nr_auto) == 1, _nr_auto
assert [int(x) for x in _nr_auto[0].split(',')] == [
    1, 2, 3, 5, 7, 8, 20, 28, 38, 41, 50, 51, 66, 70, 71, 74, 75, 76,
    77, 78, 79, 80, 81, 82, 83, 84], _nr_auto
assert _profile_nc.count('"STC":[1,3,8,28,40]') == 1
assert _profile_nc.count('"Mobily":[1,3,20,38,41]') == 1
for _dict_name, _expected_dict in (
        ('saudiNRCores', {'STC': [40, 77, 78], 'Mobily': [41, 77, 78],
                          'Zain': [41, 78]}),
        ('saudiNRExploratory', {'STC': [71], 'Mobily': [28],
                                'Zain': [71]})):
    _dict_match = re.search(
        r'\b' + _dict_name + r'\b[^=]*=\s*\[(.*?)\n    \]',
        _api_nc, re.S)
    assert _dict_match, _dict_name
    _parsed = {carrier: [int(x) for x in bands.split(',')]
               for carrier, bands in re.findall(
                   r'"(\w+)":\s*\[([0-9, ]+)\]', _dict_match.group(1))}
    assert _parsed == _expected_dict, (_dict_name, _parsed)
assert _ui_code.count('draft.presets') >= 1
assert _profile_code.count('RouterProtocol.saudiNRCores') >= 1
assert _profile_nc.count('[1,28,40,41,77,78]') == 1
assert _profile_nc.count('[1,3,7,8,20,28,38,40,41]') == 1
assert _ui_code.count('draft.current.toggle(band)') >= 1
assert _api_nc.count('3.3–4.2 GHz') >= 1
assert _api_nc.count('3.3–3.8 GHz') >= 1
assert _profile_code.count('kSecAttrAccessibleWhenUnlockedThisDeviceOnly') >= 1
assert _api_code.count('config.allowsCellularAccess = false') == 1
assert _api_code.count('completionHandler(nil)') >= 1
for _swift_path in sorted((root/'ZTEControl').glob('*.swift')):
    assert 'WKWebView' not in _strip_swift(
        _swift_path.read_text(encoding='utf-8'), True), _swift_path.name
assert _api_code.count('struct RadioSnapshot') == 1
assert _api_code.count('case active, waiting, single, unknown') == 1
assert _api_nc.count('net_select') >= 1 and _api_nc.count('Z5g_rsrq') >= 1
assert 'loginViaGET' not in _api_code
assert _api_nc.count('"goformId":"LOGIN"') >= 1
assert _api_code.count('isLogin: true') >= 1
# ATS/privacy plists by parsed equality, not raw substrings.
assert info.get('NSAppTransportSecurity') == {'NSAllowsLocalNetworking': True}, \
    info.get('NSAppTransportSecurity')
assert set(info) == {
    'CFBundleDevelopmentRegion', 'CFBundleDisplayName',
    'CFBundleExecutable', 'CFBundleIdentifier',
    'CFBundleInfoDictionaryVersion', 'CFBundleName',
    'CFBundlePackageType', 'CFBundleShortVersionString',
    'CFBundleVersion', 'LSRequiresIPhoneOS',
    'NSLocalNetworkUsageDescription', 'NSAppTransportSecurity',
    'UILaunchScreen', 'UISupportedInterfaceOrientations'}, sorted(info)
assert info['UISupportedInterfaceOrientations'] == [
    'UIInterfaceOrientationPortrait']
assert _priv == {
    'NSPrivacyTracking': False, 'NSPrivacyTrackingDomains': [],
    'NSPrivacyCollectedDataTypes': [],
    'NSPrivacyAccessedAPITypes': [{
        'NSPrivacyAccessedAPIType':
            'NSPrivacyAccessedAPICategoryUserDefaults',
        'NSPrivacyAccessedAPITypeReasons': ['CA92.1']}]}, _priv
# statusFields as a whole: one declaration, exact ordered field
# list, no duplicates; loginfo present there and nowhere it
# would leak into identity/administration reads.
_status = re.findall(r'\bstatic let statusFields\s*=\s*"([^"]*)"', _api_nc)
assert len(_status) == 1, 'statusFields declared more than once'
_status_fields = _status[0].split(',')
assert _status_fields == [
    'lte_pci', 'wan_ipaddr', 'pm_sensor_mdm', 'pm_modem_5g', 'nr5g_pci',
    'nr5g_action_channel', 'nr5g_action_band', 'Z5g_SINR', 'Z5g_rsrp',
    'Z5g_rsrq', 'Z5g_RSRQ', 'Z5g_rssi', 'Z5g_RSSI',
    'nr5g_action_bandwidth', 'wan_active_band', 'wan_active_channel',
    'wan_lte_ca', 'lte_multi_ca_scell_info', 'network_type', 'lte_rsrq',
    'lte_rssi', 'lte_rsrp', 'lte_snr', 'lte_ca_pcell_band',
    'lte_ca_pcell_bandwidth', 'lte_ca_scell_band',
    'lte_ca_scell_bandwidth', 'lte_ca_pcell_arfcn',
    'lte_ca_scell_arfcn', 'ppp_status', 'net_select', 'net_select_mode',
    'current_network_mode', 'lte_band_lock', 'nr5g_band_mask',
    'lte_ca_scell_present', 'lte_ca_scell_ca_activated', 'cell_id',
    'nr5g_cell_id', 'Z5g_CELL_ID', 'ngbr_cell_info', 'lte_pci_lock',
    'lte_earfcn_lock', 'nr5g_cell_lock', 'nr5g_nsa_band_lock',
    'nr5g_sa_band_lock', 'lte_multi_ca_scell_sig_info',
    'realtime_rx_thrpt', 'realtime_tx_thrpt', 'realtime_rx_bytes',
    'realtime_tx_bytes', 'realtime_time', 'monthly_rx_bytes',
    'monthly_tx_bytes', 'dns_mode', 'prefer_dns_manual',
    'standby_dns_manual', 'ipv6_dns_mode', 'ipv6_prefer_dns_manual',
    'ipv6_standby_dns_manual', 'network_provider_fullname',
    'network_provider', 'opms_wan_mode', 'ip_passthrough_enabled',
    'nr5g_bandwidth', 'loginfo'], _status_fields
_identity = re.findall(r'\bidentityFields\s*=\s*"([^"]*)"', _api_nc)
assert len(_identity) == 1
assert _identity[0].split(',') == [
    'hardware_version', 'web_version', 'wa_inner_version', 'cr_version',
    'software_version', 'model_name', 'product_name'], _identity
assert _api_code.count('md5(md5(inner + firmware) + rd)') == 1
assert 'tokenAlgorithm' not in _api_code
assert _api_nc.count('read("RD",multiData:false)') == 2
assert _profile_code.count('func changeCombined') == 1
assert _ui_nc.count('DisclosureGroup("خيارات الدمج"') == 1
assert _ui_code.count('store.apply(item)') >= 1
assert _ui_code.count('.sheet(item:$request)') >= 1
assert _ui_code.count('BandConfirmSheet') >= 1
assert 'struct CombinedBandView' not in _ui_code
assert 'struct JointBandPicker' not in _ui_code
assert _ui_code.count('BandView(store:store)') >= 1
assert _ui_nc.count('nav-home') >= 1 and _ui_nc.count('nav-services') >= 1
assert _ui_code.count('.disabled(!store.ready || !draft.current.valid)') == 1
_readback_nc = _profile_nc.split('private func refreshStatus', 1)[1] \
    .split('func apply(', 1)[0]
assert _profile_code.count('startPolling(immediate: true)') >= 1
assert _readback_nc.count('if case RouterError.noSession = error') >= 1
_nosession_nc = _readback_nc.split(
    'if case RouterError.noSession = error', 1)[1].split(
    'interruptReading()', 1)[0]
assert _nosession_nc.count(
    'await recoverAndRefresh(current,original:original)') >= 1
assert _nosession_nc.index('recoverAndRefresh') < _nosession_nc.index(
    'await endSession(current,expired:true)')
assert _readback_nc.count(
    'await recoverAndRefresh(current,original:original)') == 2
assert _readback_nc.count('interruptReading()') >= 1
assert 'await refreshStatus(current)' in _profile_nc.split(
    'func changeCombined', 1)[1].split('private func recordTelemetry', 1)[0]
_checks_nc = _strip_swift(
    (root/'Tests/ProtocolChecks.swift').read_text(encoding='utf-8'), False)
assert _checks_nc.count('try await verifyRecoveryBoundary()') >= 1
_section_nc = _profile_nc.split('func changeCombined', 1)[1]
assert _section_nc.index('RouterProtocol.lteMask') < \
    _section_nc.index('current.setLTE')
assert _section_nc.index('RouterProtocol.nrMask') < \
    _section_nc.index('current.setLTE') < _section_nc.index('current.setNR')
assert _section_nc.count('modeBlocksDual') >= 1
# Diagnostic JS on comment-stripped source with counts.
_diag_nc = re.sub(r'/\*.*?\*/', '', diag, flags=re.S)
_diag_nc = re.sub(r'(?m)^\s*//.*$', '', _diag_nc)
assert _diag_nc.count('method:"GET"') == 1
assert _diag_nc.count('redirect:"error"') == 1
assert 'goform_set_cmd_process' not in _diag_nc
assert 'https://' not in _diag_nc
assert _checks_nc.count(expected_hash) == 1
assert _checks_nc.count(expected_ad) == 2
_design_nc = _nc('MessiDesign.swift')
_design_code = _code_only('MessiDesign.swift')
assert _design_code.count('#available(iOS 16.4, *)') >= 1
assert _design_code.count('presentationBackground(.clear)') == 1
assert _design_code.count('clearPresentationBackground()') >= 2
_dashboard_code = _code_only('DashboardView.swift')
assert 'seedDraft' not in _dashboard_code
assert 'seedDraftFromConfigured' not in _ui_code
assert _code_only('RadioViews.swift').count('initialSection:Int = 1') == 1
assert _profile_code.count('wifiAvailable = true') >= 1
print('PASS: sanitized counted exact project checks')
# --- Hardening: project/scheme/disk whitelists ---
# A shell-script build phase, an unpinned build setting
# (OTHER_SWIFT_FLAGS, a conditional [sdk=...] key), an xcconfig/
# entitlements/test-plan file, a path escaping the project, a
# symlink, or a duplicated reference name must fail here instead
# of silently changing what builds or what the tests run.
import os as _os
def _tree_files(base):
    found = set()
    for _dirpath, _dirnames, _filenames in _os.walk(base):
        for _name in _dirnames + _filenames:
            _path = Path(_dirpath) / _name
            assert not _path.is_symlink(), f'symlink in project tree: {_path}'
        for _name in _filenames:
            found.add(str((Path(_dirpath) / _name).relative_to(base)))
    return found
assert _tree_files(root/'ZTEControl') == {
    'AdvancedModels.swift', 'AdvancedView.swift',
    'Assets.xcassets/AppIcon.appiconset/Contents.json',
    'Assets.xcassets/AppIcon.appiconset/Radar.png',
    'Assets.xcassets/Contents.json', 'DashboardEvidence.swift',
    'DashboardView.swift', 'GameServers.json', 'GamingEngine.swift',
    'GamingModels.swift', 'GamingViews.swift', 'Info.plist',
    'Measurements.swift', 'MessiDesign.swift', 'NetworkProbe.swift',
    'PrivacyInfo.xcprivacy', 'Profiles.swift', 'RadioViews.swift',
    'RouterAPI.swift', 'UIToolkitPreviews.swift', 'ZTEControlApp.swift'}, \
    sorted(_tree_files(root/'ZTEControl'))
assert _tree_files(root/'UITests') == {'RouterUITests.swift'}
assert _tree_files(root/'ZTEControl.xcodeproj') == {
    'project.pbxproj',
    'xcshareddata/xcschemes/ZTEControl.xcscheme'}, \
    sorted(_tree_files(root/'ZTEControl.xcodeproj'))
assert _tree_files(root/'Diagnostics') == {
    'Router_ReadOnly_Diagnostic.js'}
# Duplicate object ids / reference paths / target names: the
# dict-building above would silently keep only the last one.
_definition_ids = re.findall(r'^\s*([A-F0-9]{24}) =', pbx, re.M)
assert len(_definition_ids) == len(set(_definition_ids)), \
    'duplicate pbxproj object id'
_ref_paths = [fields['path'] for fields in _objects.values()
              if fields.get('isa') == 'PBXFileReference'
              and 'path' in fields]
assert len(_ref_paths) == len(set(_ref_paths)), \
    f'duplicate file reference paths: {_ref_paths}'
_target_names = [fields['name'] for fields in _objects.values()
                 if fields.get('isa') == 'PBXNativeTarget']
assert len(_target_names) == len(set(_target_names)) == 2, _target_names
_group_paths = [fields['path'] for fields in _objects.values()
                if fields.get('isa') == 'PBXGroup' and 'path' in fields]
assert len(_group_paths) == len(set(_group_paths)), _group_paths
_build_file_refs = [fields['fileRef'] for fields in _objects.values()
                    if fields.get('isa') == 'PBXBuildFile']
assert len(_build_file_refs) == len(set(_build_file_refs)), \
    'duplicate build file for one reference'
# No conditional build-setting keys (KEY[sdk=...] escapes plain
# key regexes) and no escaping/absolute paths anywhere.
assert not re.search(r'\w+\s*\[', pbx), 'conditional [sdk=...] key in pbxproj'
for _fields in _objects.values():
    for _key in ('path', 'INFOPLIST_FILE'):
        _value = _fields.get(_key)
        if isinstance(_value, str):
            assert '..' not in Path(_value).parts, _value
            assert not _value.startswith(('/', '~')), _value
    if 'sourceTree' in _fields:
        assert _fields['sourceTree'] in ('<group>', 'BUILT_PRODUCTS_DIR'), \
            _fields
# Object-type and per-type field whitelists: any new phase type
# (PBXShellScriptBuildPhase, copy-files, ...) or new field
# (baseConfigurationReference, packageReferences, buildRules
# content, ...) fails until reviewed here.
_allowed_fields = {
    'PBXProject': {'isa', 'buildConfigurationList',
                   'compatibilityVersion', 'developmentRegion',
                   'hasScannedForEncodings', 'knownRegions', 'mainGroup',
                   'productRefGroup', 'projectDirPath', 'projectRoot',
                   'targets'},
    'PBXGroup': {'isa', 'children', 'path', 'name', 'sourceTree'},
    'PBXNativeTarget': {'isa', 'buildConfigurationList', 'buildPhases',
                        'buildRules', 'dependencies', 'name',
                        'productName', 'productReference', 'productType'},
    'PBXSourcesBuildPhase': {'isa', 'buildActionMask', 'files',
                             'runOnlyForDeploymentPostprocessing'},
    'PBXFrameworksBuildPhase': {'isa', 'buildActionMask', 'files',
                                'runOnlyForDeploymentPostprocessing'},
    'PBXResourcesBuildPhase': {'isa', 'buildActionMask', 'files',
                               'runOnlyForDeploymentPostprocessing'},
    'XCConfigurationList': {'isa', 'buildConfigurations',
                            'defaultConfigurationIsVisible',
                            'defaultConfigurationName'},
    # The flat object parser surfaces buildSettings keys as
    # fields; only the pinned setting names may appear (exact
    # values are pinned by the multiset check below).
    'XCBuildConfiguration': {'isa', 'buildSettings', 'name',
                             'CLANG_ENABLE_MODULES',
                             'DEBUG_INFORMATION_FORMAT',
                             'IPHONEOS_DEPLOYMENT_TARGET', 'SDKROOT',
                             'SWIFT_ACTIVE_COMPILATION_CONDITIONS',
                             'SWIFT_OPTIMIZATION_LEVEL', 'SWIFT_VERSION',
                             'SWIFT_COMPILATION_MODE',
                             'ASSETCATALOG_COMPILER_APPICON_NAME',
                             'CODE_SIGN_STYLE',
                             'GENERATE_INFOPLIST_FILE', 'INFOPLIST_FILE',
                             'PRODUCT_BUNDLE_IDENTIFIER', 'PRODUCT_NAME',
                             'TARGETED_DEVICE_FAMILY', 'TEST_TARGET_NAME'},
    'PBXFileReference': {'isa', 'lastKnownFileType', 'explicitFileType',
                         'includeInIndex', 'path', 'sourceTree'},
    'PBXBuildFile': {'isa', 'fileRef'},
    'PBXTargetDependency': {'isa', 'target', 'targetProxy'},
    'PBXContainerItemProxy': {'isa', 'containerPortal', 'proxyType',
                              'remoteGlobalIDString', 'remoteInfo'},
}
for _oid, _fields in _objects.items():
    assert _fields.get('isa') in _allowed_fields, \
        f"unreviewed pbxproj object type: {_fields.get('isa')}"
    assert set(_fields) <= _allowed_fields[_fields['isa']], \
        (_fields['isa'], sorted(set(_fields)
                                 - _allowed_fields[_fields['isa']]))
# Every object line parsed: a multi-line or otherwise unparsed
# object must not hide from the whitelists above.
assert len(_objects) == len(_definition_ids), \
    (len(_objects), len(_definition_ids))
# Target phase sequence pinned per target.
for _target_name, (_oid, _fields) in _targets.items():
    assert [_objects[phase]['isa'] for phase in _fields['buildPhases']] == [
        'PBXSourcesBuildPhase', 'PBXFrameworksBuildPhase',
        'PBXResourcesBuildPhase'], _target_name
    assert _fields['buildRules'] == [], _target_name
# Build settings by exact multiset: SWIFT_ACTIVE_COMPILATION_
# CONDITIONS only as the pinned Debug value, no OTHER_SWIFT_FLAGS
# or any other unpinned setting in any configuration.
def _build_settings(text):
    configs = []
    for _line in text.splitlines():
        _match = re.search(
            r'isa = XCBuildConfiguration; buildSettings = \{ (.*) \}; '
            r'name = (\w+);', _line)
        if not _match:
            assert 'XCBuildConfiguration' not in _line, _line
            continue
        _settings = {}
        for _pair in _match.group(1).split('; '):
            _key, _value = _pair.split(' = ', 1)
            assert _key not in _settings, f'duplicate build setting {_key}'
            _settings[_key] = _value.strip('";')
        configs.append((_match.group(2), tuple(sorted(_settings.items()))))
    return configs
_project_debug = (('CLANG_ENABLE_MODULES', 'YES'),
                  ('DEBUG_INFORMATION_FORMAT', 'dwarf'),
                  ('IPHONEOS_DEPLOYMENT_TARGET', '16.0'),
                  ('SDKROOT', 'iphoneos'),
                  ('SWIFT_ACTIVE_COMPILATION_CONDITIONS',
                   'DEBUG $(inherited)'),
                  ('SWIFT_OPTIMIZATION_LEVEL', '-Onone'),
                  ('SWIFT_VERSION', '5.0'))
_project_release = (('CLANG_ENABLE_MODULES', 'YES'),
                    ('IPHONEOS_DEPLOYMENT_TARGET', '16.0'),
                    ('SDKROOT', 'iphoneos'),
                    ('SWIFT_COMPILATION_MODE', 'wholemodule'),
                    ('SWIFT_VERSION', '5.0'))
_app_settings = (('ASSETCATALOG_COMPILER_APPICON_NAME', 'AppIcon'),
                 ('CODE_SIGN_STYLE', 'Automatic'),
                 ('GENERATE_INFOPLIST_FILE', 'NO'),
                 ('INFOPLIST_FILE', 'ZTEControl/Info.plist'),
                 ('PRODUCT_BUNDLE_IDENTIFIER', 'com.nasser.ztecontrol'),
                 ('PRODUCT_NAME', '$(TARGET_NAME)'),
                 ('SWIFT_VERSION', '5.0'),
                 ('TARGETED_DEVICE_FAMILY', '1'))
_uitest_settings = (('CODE_SIGN_STYLE', 'Automatic'),
                    ('GENERATE_INFOPLIST_FILE', 'YES'),
                    ('PRODUCT_BUNDLE_IDENTIFIER',
                     'com.nasser.ztecontrol.uitests'),
                    ('PRODUCT_NAME', '$(TARGET_NAME)'),
                    ('SWIFT_VERSION', '5.0'),
                    ('TARGETED_DEVICE_FAMILY', '1'),
                    ('TEST_TARGET_NAME', 'ZTEControl'))
assert sorted(_build_settings(pbx)) == sorted([
    ('Debug', _project_debug), ('Release', _project_release),
    ('Debug', _app_settings), ('Release', _app_settings),
    ('Debug', _uitest_settings), ('Release', _uitest_settings)]), \
    _build_settings(pbx)
# Resolved group/file paths stay inside the project root.
_root_resolved = root.resolve()
for _group_path, (_oid, _fields) in _group_by_path.items():
    for _child in _fields.get('children', []):
        _resolved = (root / _group_path
                     / _objects[_child]['path']).resolve()
        assert _resolved.is_relative_to(_root_resolved), _resolved
# Scheme element/attribute whitelist: SkippedTests, SelectedTests,
# TestPlanReference, command-line arguments, environment
# variables, or a changed buildConfiguration cannot appear
# without failing here.
_scheme_tags = {}
for _element in _scheme.iter():
    _scheme_tags.setdefault(_element.tag, []).append(_element)
assert set(_scheme_tags) == {
    'Scheme', 'BuildAction', 'BuildActionEntries', 'BuildActionEntry',
    'BuildableReference', 'TestAction', 'Testables',
    'TestableReference', 'LaunchAction', 'BuildableProductRunnable',
    'ProfileAction', 'AnalyzeAction', 'ArchiveAction'}, \
    sorted(_scheme_tags)
assert len(_scheme_tags['TestableReference']) == 1
assert len(_scheme_tags['BuildActionEntry']) == 2
for _tag, _elements in _scheme_tags.items():
    for _element in _elements:
        assert not ({'skippedTests', 'selectedTests'} & set(_element.attrib))
_action_configs = {tag: _scheme_tags[tag][0].get('buildConfiguration')
                   for tag in ('TestAction', 'LaunchAction',
                               'ProfileAction', 'AnalyzeAction',
                               'ArchiveAction')}
assert _action_configs == {
    'TestAction': 'Debug', 'LaunchAction': 'Debug',
    'ProfileAction': 'Release', 'AnalyzeAction': 'Debug',
    'ArchiveAction': 'Release'}, _action_configs
_scheme_text = (root/'ZTEControl.xcodeproj/xcshareddata/xcschemes/'
                'ZTEControl.xcscheme').read_text(encoding='utf-8')
for _forbidden in ('SkippedTests', 'SelectedTests', 'TestPlanReference',
                   'CommandLineArguments', 'EnvironmentVariables',
                   'AdditionalOptions', 'MacroExpansion'):
    assert _forbidden not in _scheme_text, _forbidden
print('PASS: project, scheme and disk whitelists; no escaping paths')
# --- Hardening: diagnostic download content, simulated here ---
# The mock test checks the console result and the download name;
# this gate also captures the downloaded Blob itself and inspects
# its content, so a secret reaching only the file is caught.
# The mock's own assertion count has a floor so it cannot be
# hollowed out.
_mock = (root/'Tests/diagnostic_mock_test.cjs').read_text(encoding='utf-8')
assert len(re.findall(r'\bassert(?:\.\w+)?\s*\(', _mock)) >= 11, \
    'diagnostic mock assertions hollowed out'
import subprocess as _subprocess
_diag_sim = r'''
const fs = require("node:fs");
const vm = require("node:vm");
const source = fs.readFileSync(process.argv[1], "utf8");
let calls = [], downloadName = null, blobParts = null, logged = null;
class MockURL extends URL {
    static createObjectURL(blob) { blobParts = blob.parts; return "blob:mock"; }
    static revokeObjectURL() {}
}
class MockBlob { constructor(parts) { this.parts = parts; } }
const origin = "http://192.168.0.1";
const context = {
    location: {hostname: "192.168.0.1", protocol: "http:", origin},
    URL: MockURL, URLSearchParams, Blob: MockBlob,
    AbortSignal,
    document: {createElement() {
        return {click() { downloadName = this.download; }}; }},
    setTimeout: fn => fn(),
    fetch: async (url, options) => {
        const u = new URL(url);
        if (u.origin !== origin) throw new Error("origin");
        if (options.method !== "GET") throw new Error("method");
        if (options.redirect !== "error") throw new Error("redirect");
        calls.push(u.pathname);
        const output = u.pathname.startsWith("/goform/")
            ? JSON.stringify({network_type: "ENDC",
                wan_active_band: "LTE BAND 3", nr5g_action_band: "n77",
                wa_inner_version: "B15", password: "FAKE_SECRET",
                stok: "FAKE_TOKEN", imei: "FAKE_IMEI",
                wan_ipaddr: "FAKE_IP"})
            : u.pathname === "/js/config/config.js"
            ? 'var x={DEVICE:"cpe/MF253V"};'
            : 'var x={AUTO_MODES:[{name:"auto",value:"4G_AND_5G"},'
              + '{name:"nsa",value:"LTE_AND_5G"}]};';
        return {ok: true, text: async () => output};
    },
    console: {log(s) { logged = s; },
              error(...args) { throw new Error(args.join(" ")); }},
};
(async () => {
    await vm.runInNewContext(source, context);
    const downloaded = (blobParts || []).join("");
    const parsed = JSON.parse(downloaded);
    const checks = {
        calls: calls.length,
        downloadName,
        downloadedEqualsLogged: downloaded === logged,
        networkType: parsed.fields.network_type,
        nrBand: parsed.fields.nr5g_action_band,
        modes: parsed.webUI.advertisedModes,
        leaked: downloaded.includes("FAKE_"),
        setCmd: calls.includes("/goform/goform_set_cmd_process"),
    };
    console.log(JSON.stringify(checks));
})().catch(error => { console.error(error); process.exitCode = 1; });
'''
_sim = _subprocess.run(
    ['node', '-e', _diag_sim,
     str(root/'Diagnostics/Router_ReadOnly_Diagnostic.js')],
    capture_output=True, text=True, timeout=30)
assert _sim.returncode == 0, _sim.stderr
_sim_result = json.loads(_sim.stdout.strip().splitlines()[-1])
assert _sim_result == {
    'calls': 3, 'downloadName': 'router-diagnostics.json',
    'downloadedEqualsLogged': True, 'networkType': 'ENDC',
    'nrBand': 'n77', 'modes': ['4G_AND_5G', 'LTE_AND_5G'],
    'leaked': False, 'setCmd': False}, _sim_result
print('PASS: diagnostic downloaded content inspected in simulation')
print('PASS: project references, property list, scheme, assets, endpoint fields, carrier presets, reference test vectors, credential/transport constraints.')
print('NOT RUN: Swift compilation, iOS simulator, signed IPA, live router.')
