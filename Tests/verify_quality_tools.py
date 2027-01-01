from pathlib import Path
root = Path(__file__).resolve().parents[1]
api = (root/'ZTEControl/RouterAPI.swift').read_text()
ui = (root/'ZTEControl/ZTEControlApp.swift').read_text()
profile = (root/'ZTEControl/Profiles.swift').read_text()
assert 'URLSessionTaskMetrics' in api, 'Missing native request timing'
assert 'NWPathMonitor(requiredInterfaceType: .wifi)' in ui, 'Missing Wi-Fi path diagnostic'
assert 'lastRequestMetrics' in profile and 'lastRequestMetrics' in ui, 'Missing read-only UI diagnostic'

def function_body(source, marker):
    """Return the brace-matched body of the function containing marker."""
    start = source.find(marker)
    assert start != -1, f'Missing {marker}'
    opening = source.find('{', start)
    assert opening != -1, f'Missing body for {marker}'
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[opening + 1:index]
    raise AssertionError(f'Unbalanced braces in {marker}')

metrics_body = function_body(api, 'didFinishCollecting')
assert metrics_body.strip(), 'Empty didFinishCollecting body'
for secret in ('password', 'credential'):
    assert secret not in metrics_body.lower(), 'Do not log login credentials'
assert (root/'UITests/RouterUITests.swift').exists(), 'Missing UI tests'
print('PASS: network diagnostic wiring and UI-test source present')
