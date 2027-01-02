from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
source=''.join(p.read_text() for p in (root/'ZTEControl').glob('*.swift'))
for identifier in ['simulatorWidth','home-aim','aim-empty','apply-draft','select-all','aim-header-','aim-missing-','-offline-radio','PreviousSettings','CellRow','GameRecord','CellLog']:
    assert identifier in source, identifier
project=(root/'ZTEControl.xcodeproj/project.pbxproj').read_text()
for file in ('Measurements.swift','RadioViews.swift'):
    assert 'path = '+file+';' in project
assert 'Measurements.swift' in (root/'Tests/build.sh').read_text()
assert 'https://fast.com' in source
assert 'requiredInterfaceType = .wifi' in source
print('PASS: dashboard, aiming, offline simulator and measurement wiring')

# Every accessibility identifier the UI tests query must have a
# real producer in the app: a direct/ternary literal, an
# identifier: argument, a navButton argument, or a dynamic prefix
# with a validated suffix. Substring presence (a comment or label)
# and unscoped hyphen strings ("dns-", "mode-") prove nothing.
tests = (root/'UITests/RouterUITests.swift').read_text()
# Producer extraction ignores full-line comments: a commented-out
# identifier is not a producer, however green the text search is.
_code = '\n'.join(line for line in source.splitlines()
                  if not line.lstrip().startswith('//'))
# Any receiver, not only `app`: a second launched app (signalApp)
# queries the same producers and must not escape this gate.
queried = set(re.findall(
    r'\b\w+\.(?:buttons|staticTexts|textFields|links|descendants\(matching:\.any\))\["([A-Za-z][A-Za-z0-9\-]+)"\]', tests))
_ternary = re.findall(r'\b\w+\.buttons\[\w+\s*\?\s*"([\w-]+)"\s*:\s*"([\w-]+)"\]', tests)
assert _ternary, 'display-mode ternary query vanished from UI tests'
for _pair in _ternary:
    queried |= set(_pair)
queried |= set(re.findall(r'tapSegment\(app,identifier:"([\w-]+)"', tests))
_ids = re.findall(r'for id in \[((?:"[\w-]+",?)+)\]', tests)
assert _ids, 'safe-band id list vanished from UI tests'
queried |= set(_ids[0].replace('"','').split(','))
assert 'let cards =' in tests, 'band card table vanished from UI tests'
queried |= {'band-' + b for b in re.findall(r'"(B\d+)"', tests.split('let cards =')[1].split(']')[0])}
# Capture-table targets are queried through a variable; pin them too.
queried |= set(re.findall(r'\("-bands-capture-[\w-]+",\s*"([\w-]+)"', tests))
_producers = re.findall(r'accessibilityIdentifier\("([A-Za-z][\w-]*)"\)', _code)
for _a, _b in re.findall(r'accessibilityIdentifier\((?:\w+ \? )?"([\w-]+)" : "([\w-]+)"\)', _code):
    _producers += [_a, _b]
# Locale(identifier:) is not an accessibility producer.
_producers += re.findall(r'(?<!Locale\()\b\w*[Ii]dentifier:\s*"([\w-]+)"', _code)
_producers += re.findall(r'navButton\([^)]*,\s*"([\w-]+)"\)', _code)
_dynamic = {
    'band-': r'B\d+', 'band-home-': r'(B\d+|n\d+)',
    'cell-row-': r'\d+-\d+', 'signal-': r'[45]G(-(RSRP|RSRQ|SINR|RSSI|band-unknown))?(-missing)?',
    'aim-header-': r'[45]G', 'aim-missing-': r'(RSRP|RSRQ|RSSI|SINR)(-\w+)?',
    'aim-nr-missing-': r'(RSRP|RSRQ|RSSI|SINR)(-\w+)?',
    'aim-plot-': r'[45]G-(RSRP|RSRQ|SINR|RSSI)(-\w+)?',
    'gaming-section-': r'(ping|speed|servers)',
    'gaming-lock-reason-': r'(ping|speed)',
    'servers-city-': r'[a-z]+', 'servers-entry-': r'[\w-]+',
    'servers-measure-': r'[\w-]+', 'home-auto-': r'[45]G(-extras)?',
    'home-all-': r'5G(-extras)?', 'home-mode-': r'[\w-]+',
}
for _prefix in _dynamic:
    # A prefix in a comment or label proves nothing: require a real
    # concatenation/interpolation, or a literal producer under it.
    assert (re.search(r'"' + re.escape(_prefix) + r'[^"]*"\s*(?:\)\s*)?\+', _code) or
            re.search(r'"' + re.escape(_prefix) + r'[^"]*"\s*:', _code) or
            ('"' + _prefix + '\\(') in _code or
            any(p.startswith(_prefix) for p in _producers)), \
        f'dynamic identifier prefix has no producer: {_prefix}'
def _resolves(identifier):
    if identifier in _producers:
        return True
    return any(identifier.startswith(p) and
               re.fullmatch(pat, identifier[len(p):])
               for p, pat in _dynamic.items())
missing = [i for i in sorted(queried) if not _resolves(i)]
assert not missing, f'UI test identifiers without producers: {missing}'
assert len(queried) == 89, f'queried identifier count changed: {len(queried)}'
print(f'PASS: {len(queried)} UI test identifiers have producers')

# FixtureClock must stay DEBUG-simulator-only: an unconditional
# freeze would stop production clocks and no other gate notices.
_profiles=(root/'ZTEControl/Profiles.swift').read_text()
_clock=_profiles.split('enum FixtureClock',1)[1].split('}',1)[0]
assert '#if DEBUG && targetEnvironment(simulator)' in _clock and '"-offline-radio"' in _clock
print('PASS: FixtureClock stays behind DEBUG simulator fixture')

# Concurrency guards from the deep audit must not regress silently.
for marker in ['refreshingOwners','advancedInFlight','guard api === current else { return }',
               'pendingAPI','func setInactive()']:
    assert marker in _profiles, marker
print('PASS: concurrency guards present')

# Capability-parser honesty: documented modes only from the forwarding
# wrapper, never from the word appearing anywhere in a source.
_advanced=(root/'ZTEControl/AdvancedModels.swift').read_text()
assert 'SET_BEARER_PREFERENCE#forwarded' in _advanced
assert 'contains("strBearerPreference")' not in _advanced
print('PASS: documented modes require forwarding wrapper')

# Every verify* check defined in the Swift check files must be
# called from the check entry point (or another check); a defined
# but uncalled check silently proves nothing.
_checks = {name: (root/'Tests'/name).read_text()
           for name in ('ProtocolChecks.swift','TransportChecks.swift','AdvancedChecks.swift')}
_defined = set()
for _text in _checks.values():
    _defined |= set(re.findall(r'func (verify\w+)\s*\(', _text))
_called = set()
for _text in _checks.values():
    _called |= set(re.findall(r'(?<!func )(verify\w+)\s*\(', _text))
_uncalled = sorted(_defined - _called)
assert not _uncalled, f'verify* checks defined but never called: {_uncalled}'
assert len(_defined) == 25, f'verify* check count changed: {len(_defined)}'
print(f'PASS: {len(_defined)} verify* checks defined and all called')

# UI test and snapshot counts are pinned: dropping a test or a
# snapshot must be a deliberate, reviewed change to these numbers.
_ui_tests = re.findall(r'^\s*func (test\w+)\s*\(', tests, re.M)
assert len(_ui_tests) == 26, f'UI test count changed: {len(_ui_tests)} {_ui_tests}'
assert len(set(_ui_tests)) == len(_ui_tests), 'duplicate UI test names'
_snapshots_py = (root/'Tests/ui_snapshots.py').read_text()
# Snapshot names/geometry/thresholds come from the AST, not a
# regex first match: a decoy string or comment mentioning other
# values must not satisfy (or break) these pins, and a second
# assignment redefining them must fail rather than shadow.
import ast as _ast
_snap_tree = _ast.parse(_snapshots_py)
def _assignments(name):
    return [node.value for node in _ast.walk(_snap_tree)
            if isinstance(node, _ast.Assign)
            and any(isinstance(t, _ast.Name) and t.id == name
                    for t in node.targets)]
_names_assignments = _assignments('NAMES')
assert len(_names_assignments) == 1, 'NAMES assigned more than once'
assert isinstance(_names_assignments[0], _ast.Tuple), 'NAMES is not a tuple'
_snapshot_names = [elt.value for elt in _names_assignments[0].elts
                   if isinstance(elt, _ast.Constant)
                   and isinstance(elt.value, str)]
assert len(_snapshot_names) == len(_names_assignments[0].elts), \
    'NAMES contains a non-string entry'
assert len(_snapshot_names) == 10, f'snapshot count changed: {_snapshot_names}'
# Snapshot names reach retainScreenshot both directly and through
# the capture tuple table; derive both from the test source instead
# of hand-listing names here, where a rename would silently pass.
_retained = set(re.findall(r'retainScreenshot\("([\w-]+)"', tests))
_retained |= set(re.findall(
    r'\("-bands-capture-[\w-]+",\s*"[\w-]+",\s*"((?:home|rtl)-[\w-]+)"\)',
    tests))
assert _retained == set(_snapshot_names), (_retained, _snapshot_names)
print(f'PASS: {len(_ui_tests)} UI tests and {len(_snapshot_names)} snapshots pinned')

# Identifier hygiene: an empty identifier is duplicated on every
# row that omits one, and a container identifier without
# accessibilityElement(children:) distributes to its children,
# making UI queries match the wrong element.
assert not re.search(r'accessibilityIdentifier\(\s*""\s*\)', _code), 'empty accessibility identifier'
assert 'identifier ?? ""' not in _code, 'empty fallback accessibility identifier'
# Known container identifiers must stay contained, not distributed.
for _cid in ('band-audit', 'gaming-method-single'):
    _at = _code.index(f'accessibilityIdentifier("{_cid}")')
    assert 'accessibilityElement(children:' in _code[max(0,_at-200):_at], _cid
_static_ids = _producers
_dupes = sorted({i for i in _static_ids if _static_ids.count(i) > 1})
# Intentional repeats: same control rebuilt per tab/section is
# still one element at a time; anything else must be listed here
# deliberately after checking it cannot coexist on screen.
_ALLOWED_DUPES = set()
assert not [d for d in _dupes if d not in _ALLOWED_DUPES], f'duplicate static identifiers: {_dupes}'
print(f'PASS: {len(_static_ids)} literal identifier producers, no empty or duplicate')

# Snapshot baseline must describe exactly the pinned names with
# well-formed signatures, or pending_rerecord explicitly; a
# partial baseline would compare a subset and pass silently.
import base64 as _b64
import json as _json
_baseline = _json.loads((root/'Tests/ui-snapshot-baseline.json').read_text())
assert isinstance(_baseline, dict), 'baseline must be an object'
assert isinstance(_baseline.get('snapshots'), dict), 'baseline snapshots must be an object'
assert _baseline['snapshots'], 'baseline has no snapshots'
assert set(_baseline['snapshots']) <= set(_snapshot_names), 'baseline has unknown snapshots'
assert _baseline.get('pending_rerecord') is True or \
    _baseline.get('pending_rerecord') is False or \
    'pending_rerecord' not in _baseline, 'pending_rerecord must be bool'
assert len(_snapshot_names) == len(set(_snapshot_names)) == 10, 'duplicate snapshot names'
assert len(_retained) == 10
_runner = _baseline.get('runner')
assert isinstance(_runner, list) and len(_runner) == 3 and all(isinstance(x, str) and x for x in _runner), 'baseline runner malformed'
assert _runner[0].startswith('Xcode ') and _runner[1].startswith('Build version ') \
    and _runner[2].startswith('-- iOS ') and _runner[2].endswith(' --'), \
    f'baseline runner lines malformed: {_runner}'
if _baseline.get('pending_rerecord'):
    # Pin exactly which entries are missing: a further silent
    # drop must fail here, not shrink comparison coverage.
    assert set(_snapshot_names) - set(_baseline['snapshots']) == {
        'rtl-services-430pt', 'rtl-settings-430pt', 'rtl-admin-430pt-settings'}
else:
    assert set(_baseline['snapshots']) == set(_snapshot_names), 'baseline missing snapshots'
_devices, _sizes, _signatures = set(), set(), []
for _name, _entry in _baseline.get('snapshots', {}).items():
    assert isinstance(_entry, dict), _name
    assert isinstance(_entry.get('device'), str) and _entry['device'], _name
    _devices.add(_entry['device'])
    _size = _entry.get('size', [])
    assert len(_size) == 2 and all(type(x) is int and x > 0 for x in _size), _name
    _sizes.add(tuple(_size))
    try:
        _rgb = _b64.b64decode(_entry['rgb'], validate=True)
    except Exception:
        raise AssertionError(f'bad rgb signature for {_name}')
    assert len(_rgb) == 48 * 72 * 3, _name
    assert any(_rgb), f'empty (all-zero) rgb signature for {_name}'
    _signatures.append(_rgb)
# One simulator at one size, and every screen signed differently:
# a mixed set or duplicated signature means captures were mixed up.
assert len(_devices) == 1, f'baseline mixes devices: {_devices}'
assert len(_sizes) == 1, f'baseline mixes sizes: {_sizes}'
assert len(set(_signatures)) == len(_signatures), \
    'baseline signatures are not distinct'
print(f"PASS: snapshot baseline {len(_baseline.get('snapshots', {}))}/10 entries well-formed"
      + (' (pending re-record)' if _baseline.get('pending_rerecord') else ''))

# Comparison thresholds stay tight enough to catch a redesign:
# loosening them must be a deliberate edit here and in the tool.
# Values are read from the AST (see _assignments above), so a
# comment or string quoting other numbers cannot satisfy the pin.
_dims_assignments = [node.value for node in _ast.walk(_snap_tree)
                     if isinstance(node, _ast.Assign)
                     and any(isinstance(t, _ast.Tuple)
                             and [getattr(e, 'id', None) for e in t.elts]
                             == ['WIDTH', 'HEIGHT', 'REGIONS']
                             for t in node.targets)]
assert len(_dims_assignments) == 1, 'WIDTH/HEIGHT/REGIONS assigned more than once'
assert isinstance(_dims_assignments[0], _ast.Tuple) \
    and all(isinstance(e, _ast.Constant) and type(e.value) is int
            for e in _dims_assignments[0].elts), 'snapshot geometry not literal ints'
assert tuple(e.value for e in _dims_assignments[0].elts) == (48, 72, 4), \
    'snapshot signature geometry changed'
assert 'if False' not in _snapshots_py, 'snapshot comparison disabled'
_thresholds = []
for _node in _ast.walk(_snap_tree):
    if not (isinstance(_node, _ast.BoolOp)
            and isinstance(_node.op, _ast.Or)
            and len(_node.values) == 2):
        continue
    _pair = {}
    for _cmp in _node.values:
        if (isinstance(_cmp, _ast.Compare)
                and isinstance(_cmp.left, _ast.Name)
                and _cmp.left.id in ('mean', 'worst')
                and len(_cmp.ops) == 1
                and isinstance(_cmp.ops[0], _ast.Gt)
                and len(_cmp.comparators) == 1
                and isinstance(_cmp.comparators[0], _ast.Constant)
                and type(_cmp.comparators[0].value) is float):
            _pair[_cmp.left.id] = _cmp.comparators[0].value
    if set(_pair) == {'mean', 'worst'}:
        _thresholds.append(_pair)
assert _thresholds == [{'mean': 0.025, 'worst': 0.060}], \
    f'snapshot thresholds changed: {_thresholds}'
assert 0 < 0.025 < 0.060 < 0.25
print('PASS: snapshot geometry 48x72x4 and thresholds mean 0.025 / band 0.060 pinned')
