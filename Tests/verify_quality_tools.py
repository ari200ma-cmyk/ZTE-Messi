from pathlib import Path
root = Path(__file__).resolve().parents[1]
api = (root/'ZTEControl/RouterAPI.swift').read_text()
ui = (root/'ZTEControl/ZTEControlApp.swift').read_text()
profile = (root/'ZTEControl/Profiles.swift').read_text()
assert 'URLSessionTaskMetrics' in api, 'Missing native request timing'
assert 'NWPathMonitor(requiredInterfaceType: .wifi)' in ui, 'Missing Wi-Fi path diagnostic'
assert 'lastRequestMetrics' in profile and 'lastRequestMetrics' in ui, 'Missing read-only UI diagnostic'
assert 'privacy' not in api or 'password' not in api.split('didFinishCollecting:',1)[-1].split('}',1)[0], 'Do not log login credentials'
assert (root/'UITests/RouterUITests.swift').exists(), 'Missing UI tests'
print('PASS: network diagnostic wiring and UI-test source present')
