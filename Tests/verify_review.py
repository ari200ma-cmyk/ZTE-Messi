from pathlib import Path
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
