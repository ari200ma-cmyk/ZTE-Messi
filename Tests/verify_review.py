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

# Every static accessibility identifier the UI tests query must exist
# in the app source, literally or as a dynamic prefix the app builds
# (band-home-n78 from "band-home-", cell-row-1300-30 from "cell-row-").
tests = (root/'UITests/RouterUITests.swift').read_text()
queried = set(re.findall(
    r'app\.(?:buttons|staticTexts|textFields|links|descendants\(matching:\.any\))\["([A-Za-z][A-Za-z0-9\-]+)"\]', tests))
prefixes = set(re.findall(r'"([a-z][a-z0-9\-]*-)"', source))
missing = [i for i in sorted(queried)
           if i not in source and not any(i.startswith(p) for p in prefixes)]
assert not missing, f'UI test identifiers missing from app: {missing}'
print(f'PASS: {len(queried)} UI test identifiers resolve in app source')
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
print(f'PASS: {len(_defined)} verify* checks defined and all called')

# UI test and snapshot counts are pinned: dropping a test or a
# snapshot must be a deliberate, reviewed change to these numbers.
_ui_tests = re.findall(r'^\s*func (test\w+)\s*\(', tests, re.M)
assert len(_ui_tests) == 26, f'UI test count changed: {len(_ui_tests)} {_ui_tests}'
assert len(set(_ui_tests)) == len(_ui_tests), 'duplicate UI test names'
_snapshots_py = (root/'Tests/ui_snapshots.py').read_text()
_snapshot_names = re.findall(r'"((?:home|rtl)-[\w-]+)"', _snapshots_py.split('NAMES = (',1)[1].split(')',1)[0])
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
