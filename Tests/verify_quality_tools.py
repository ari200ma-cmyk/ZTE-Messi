if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_quality_tools.py (no arguments)')
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
api = (root/'ZTEControl/RouterAPI.swift').read_text(encoding='utf-8')
ui = (root/'ZTEControl/ZTEControlApp.swift').read_text(encoding='utf-8')
profile = (root/'ZTEControl/Profiles.swift').read_text(encoding='utf-8')
assert 'URLSessionTaskMetrics' in api, 'Missing native request timing'
assert 'NWPathMonitor(requiredInterfaceType: .wifi)' in ui, 'Missing Wi-Fi path diagnostic'
assert 'lastRequestMetrics' in profile and 'lastRequestMetrics' in ui, 'Missing read-only UI diagnostic'

def sanitize_swift(text):
    """Blank comments and string contents (keeping quotes and
    newlines) so a decoy in a comment/string cannot satisfy a
    signature match and braces inside them cannot break body
    extraction. Handles nested block comments, raw strings,
    triple-quoted strings and interpolation nesting."""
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
            out.append(''.join(c if c == '\n' else ' ' for c in text[i:end]))
            i = end
        elif string_at(i):
            end = scan_string(i)
            out.append('"' + ''.join(
                c if c == '\n' else ' ' for c in text[i:end]) + '"')
            i = end
        else:
            out.append(text[i]); i += 1
    return ''.join(out)

def function_body(source, signature_pattern):
    """Brace-matched body of the declaration whose signature
    matches signature_pattern in sanitized Swift."""
    code = sanitize_swift(source)
    matches = list(re.finditer(signature_pattern, code))
    assert len(matches) == 1, \
        f'Signature {signature_pattern} matched {len(matches)} times'
    match = matches[0]
    opening = code.find('{', match.end())
    assert opening != -1, f'Missing body for {signature_pattern}'
    depth = 0
    for index in range(opening, len(code)):
        if code[index] == '{':
            depth += 1
        elif code[index] == '}':
            depth -= 1
            if depth == 0:
                return code[opening + 1:index]
    raise AssertionError(f'Unbalanced braces in {signature_pattern}')

metrics_body = function_body(
    api, r'\bfunc\s+urlSession\s*\([^)]*\bdidFinishCollecting\b')
assert metrics_body.strip(), 'Empty didFinishCollecting body'
# Diagnostics must never carry secrets or identifying network data:
# credentials, session token, AD signature, IMEI, IP/host, headers.
for secret in ('password', 'credential', 'stok', 'imei', 'cookie',
               'authorization', 'allhttpheaderfields',
               'value(forhttpheaderfield', 'absoluteString'.lower(),
               'originalrequest', 'currentrequest'):
    assert secret not in metrics_body.lower(), f'Diagnostics leak: {secret}'
assert not re.search(r'\bAD\b', metrics_body), 'Diagnostics leak: AD signature'
assert not re.search(r'\b\d{1,3}(?:\.\d{1,3}){3}\b', metrics_body), 'Diagnostics leak: IP literal'
# The metrics value itself may hold only duration and HTTP status.
# Fields are read at struct depth only, accepting access
# modifiers and semicolon-separated declarations on one line.
_metrics_struct = function_body(api, r'\bstruct\s+RouterRequestMetrics\b')
_depth_zero = []
_depth = 0
for _char in _metrics_struct:
    if _char == '{':
        _depth += 1
    elif _char == '}':
        _depth -= 1
    elif _depth == 0:
        _depth_zero.append(_char)
    elif _char == '\n':
        _depth_zero.append('\n')
_fields = re.findall(
    r'(?:^|[;{\n])\s*(?:@\w+(?:\([^)]*\))?\s+)*'
    r'(?:(?:public|private|internal|fileprivate|open|final|static|'
    r'lazy|weak|unowned|override|required|convenience)\s+|'
    r'private\(set\)\s+|internal\(set\)\s+)*'
    r'(?:let|var)\s+(\w+)',
    ''.join(_depth_zero))
assert _fields == ['durationMS', 'httpStatus'], f'Metrics fields grew: {_fields}'
# No ad-hoc logging anywhere in the app target, including the
# standard-error and os.Logger routes. (Verified 2027-01-02: the
# app target uses none of these legitimately.)
_logging = re.compile(
    r'\b(?:print|debugPrint|NSLog|NSLogv|os_log|fputs|fwrite|'
    r'printf|puts|perror|syslog|dump)\s*\('
    r'|\bLogger\s*\('
    r'|\bos\s*\.\s*Logger\b'
    r'|\bFileHandle\s*\.\s*standard(?:Error|Output)\b'
    r'|\bDispatchQueue\s*\.\s*main\s*\.\s*async\s*\{[^}]*\bprint\b')
for _swift in sorted((root/'ZTEControl').glob('*.swift')):
    _text = sanitize_swift(_swift.read_text(encoding='utf-8'))
    assert not _logging.search(_text), \
        f'{_swift.name}: unreviewed logging'
assert (root/'UITests/RouterUITests.swift').exists(), 'Missing UI tests'
print('PASS: network diagnostic wiring and UI-test source present')

# --- Hardening: sanitized wiring, second bindings, print alias ---
# The first three checks in this file run on raw text, so a
# comment/string decoy satisfied them; re-check sanitized.
_api_code = sanitize_swift(api)
_ui_code = sanitize_swift(ui)
_profile_code = sanitize_swift(profile)
assert _api_code.count('URLSessionTaskMetrics') >= 1
assert _ui_code.count('NWPathMonitor(requiredInterfaceType: .wifi)') >= 1
assert _profile_code.count('lastRequestMetrics') >= 1
assert _ui_code.count('lastRequestMetrics') >= 1
# A second binding in one declaration (`let a, b: Int`) escaped
# the field extraction above, which captures only the first
# name. Parse every comma-separated binding at struct depth.
_depth_zero_text = ''.join(_depth_zero)
_all_bindings = []
for _decl in re.finditer(
        r'(?:^|[;{\n])\s*(?:@\w+(?:\([^)]*\))?\s+)*'
        r'(?:(?:public|private|internal|fileprivate|open|final|static|'
        r'lazy|weak|unowned|override|required|convenience)\s+|'
        r'private\(set\)\s+|internal\(set\)\s+)*'
        r'(?:let|var)\s+([^\n;{]+)', _depth_zero_text):
    _names_part = _decl.group(1).split('=')[0].split(':')[0]
    _all_bindings += [name.strip() for name in _names_part.split(',')
                      if name.strip()]
assert _all_bindings == ['durationMS', 'httpStatus'], _all_bindings
# Logging through an alias (`let p = print; p(...)`,
# `Swift.print`, `typealias Log = Logger`) escapes the call-site
# pattern above; the bare names may not appear in app code at all.
for _swift in sorted((root/'ZTEControl').glob('*.swift')):
    _text = sanitize_swift(_swift.read_text(encoding='utf-8'))
    for _word in ('print', 'debugPrint', 'NSLog', 'NSLogv', 'os_log',
                  'printf', 'puts', 'perror', 'syslog', 'dump',
                  'Logger'):
        assert not re.search(r'\b' + _word + r'\b', _text), \
            f'{_swift.name}: logging name {_word} (alias escape)'
print('PASS: sanitized wiring, all bindings, no logging aliases')
