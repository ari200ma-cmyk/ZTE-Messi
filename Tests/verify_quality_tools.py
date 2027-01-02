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
# Diagnostics must never carry secrets or identifying network data:
# credentials, session token, AD signature, IMEI, IP/host, headers.
for secret in ('password', 'credential', 'stok', 'imei', 'cookie',
               'authorization', 'allhttpheaderfields',
               'value(forhttpheaderfield', 'absoluteString'.lower(),
               'originalrequest', 'currentrequest'):
    assert secret not in metrics_body.lower(), f'Diagnostics leak: {secret}'
import re as _re
assert not _re.search(r'\bAD\b', metrics_body), 'Diagnostics leak: AD signature'
assert not _re.search(r'\b\d{1,3}(?:\.\d{1,3}){3}\b', metrics_body), 'Diagnostics leak: IP literal'
# The metrics value itself may hold only duration and HTTP status.
_metrics_struct = function_body(api, 'struct RouterRequestMetrics')
_fields = _re.findall(r'^\s*(?:let|var) (\w+)', _metrics_struct, _re.M)
assert _fields == ['durationMS', 'httpStatus'], f'Metrics fields grew: {_fields}'
# No ad-hoc logging anywhere in the app target.
for _swift in sorted((root/'ZTEControl').glob('*.swift')):
    _text = _swift.read_text()
    assert not _re.search(r'\b(?:print|debugPrint|NSLog|os_log|Logger)\s*\(', _text), \
        f'{_swift.name}: unreviewed logging'
assert (root/'UITests/RouterUITests.swift').exists(), 'Missing UI tests'
print('PASS: network diagnostic wiring and UI-test source present')
