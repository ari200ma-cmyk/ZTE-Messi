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

# Extraction below runs on sanitized Swift: line and (nested)
# block comments are blanked, and every string literal is replaced
# by a "__STR<n>__" placeholder whose decoded value is kept in a
# side table. A producer/query/retainScreenshot spelled inside a
# comment or inside another string therefore proves nothing; a
# literal only counts in the syntactic position the patterns
# below match, where its placeholder is decoded back. Interpolated
# strings decode to a template with \x00 where the interpolation
# was, so dynamic prefixes stay visible without trusting the
# interpolated code as literal text.
def _sanitize_swift(text):
    strings = []
    out = []
    i, n = 0, len(text)

    def comment_end(j):
        if text.startswith('//', j):
            end = text.find('\n', j)
            return n if end < 0 else end
        depth = 0
        while j < n:
            if text.startswith('/*', j):
                depth += 1
                j += 2
            elif text.startswith('*/', j):
                depth -= 1
                j += 2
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
            quote, triple = '"""', True
        elif j + hashes < n and text[j + hashes] == '"':
            quote, triple = '"', False
        else:
            return None
        return hashes, quote, triple

    def scan_string(j):
        hashes, quote, triple = string_at(j)
        k = j + hashes + len(quote)
        terminator = quote + '#' * hashes
        escape = '\\' + '#' * hashes
        parts, segment = [], []
        while k < n:
            if text.startswith(terminator, k):
                parts.append(''.join(segment))
                return k + len(terminator), '\x00'.join(parts)
            if text.startswith(escape + '(', k):
                parts.append(''.join(segment))
                segment = []
                k += len(escape) + 1
                depth = 1
                while k < n and depth:
                    if text.startswith('//', k) or text.startswith('/*', k):
                        k = comment_end(k)
                    elif string_at(k):
                        k, _ = scan_string(k)
                    elif text[k] == '(':
                        depth += 1
                        k += 1
                    elif text[k] == ')':
                        depth -= 1
                        k += 1
                    else:
                        k += 1
                continue
            if text.startswith(escape, k) and k + len(escape) < n:
                char = text[k + len(escape)]
                k += len(escape) + 1
                if char == 'u' and k < n and text[k] == '{':
                    end = text.find('}', k)
                    if end > k:
                        try:
                            segment.append(chr(int(text[k + 1:end], 16)))
                        except ValueError:
                            segment.append('\ufffd')
                        k = end + 1
                        continue
                segment.append({'n': '\n', 't': '\t', 'r': '\r',
                                '0': '\0'}.get(char, char))
                continue
            if not triple and text[k] == '\n':
                break
            segment.append(text[k])
            k += 1
        parts.append(''.join(segment))
        return k, '\x00'.join(parts)

    while i < n:
        if text.startswith('//', i) or text.startswith('/*', i):
            end = comment_end(i)
            out.append(''.join(c if c == '\n' else ' '
                               for c in text[i:end]))
            i = end
        elif string_at(i):
            end, value = scan_string(i)
            out.append(f'"__STR{len(strings)}__"')
            strings.append(value)
            i = end
        else:
            out.append(text[i])
            i += 1
    return ''.join(out), strings

def _decoded(strings, token):
    match = re.fullmatch(r'__STR(\d+)__', token)
    return strings[int(match.group(1))] if match else token

_code, _code_strings = _sanitize_swift(source)
_tests_code, _tests_strings = _sanitize_swift(tests)
# Any receiver, not only `app`: a second launched app (signalApp)
# queries the same producers and must not escape this gate. Every
# XCUIElementQuery element type is covered, not only the ones in
# use today, plus descendants/children(matching:) with any type.
_element_types = (
    'buttons|staticTexts|textFields|secureTextFields|links|images|'
    'switches|sliders|steppers|segmentedControls|searchFields|'
    'tables|cells|collectionViews|scrollViews|otherElements|'
    'navigationBars|tabBars|toolbars|alerts|sheets|menus|menuItems|'
    'pickers|datePickers|progressIndicators|activityIndicators|'
    'webViews|windows|dialogs|keys|radioButtons|radioGroups|'
    'checkBoxes|disclosureTriangles|outlines|outlineRows|groups|'
    'layoutAreas|layoutGuides|statusBars|valueIndicators|'
    'colorWells|ratingIndicators|splitGroups|relevanceIndicators|'
    'touchBars|dockItems|rulers|rulerMarkers|grids|timelines|'
    'tabGroups|matte|incrementArrows|decrementArrows|textViews|maps')
_query = (r'\b\w+\.(?:' + _element_types +
          r'|(?:descendants|children)\(matching:\.\w+\))')
queried = {_decoded(_tests_strings, token) for token in re.findall(
    _query + r'\["(__STR\d+__)"\]', _tests_code)}
queried = {q for q in queried if re.fullmatch(r'[A-Za-z][A-Za-z0-9\-]+', q)}
# matching(identifier:) / element(matching:identifier:) query
# forms, if they ever appear, are pinned the same way instead of
# escaping: any identifier:"..." literal in the tests is a query.
queried |= {_decoded(_tests_strings, token) for token in re.findall(
    r'\bidentifier:"(__STR\d+__)"', _tests_code)}
_ternary = re.findall(
    _query + r'\[\w+\s*\?\s*"(__STR\d+__)"\s*:\s*"(__STR\d+__)"\]',
    _tests_code)
assert _ternary, 'display-mode ternary query vanished from UI tests'
for _pair in _ternary:
    queried |= {_decoded(_tests_strings, token) for token in _pair
                if re.fullmatch(r'[A-Za-z][\w-]+',
                                _decoded(_tests_strings, token))}
queried |= {_decoded(_tests_strings, token) for token in re.findall(
    r'tapSegment\(\w+,identifier:"(__STR\d+__)"', _tests_code)}
# Every `for id in [...]` list, not only the first: a later list
# querying unproduced identifiers must not escape this gate.
_ids = re.findall(r'for id in \[((?:"__STR\d+__",?\s*)+)\]', _tests_code)
assert _ids, 'safe-band id list vanished from UI tests'
for _id_list in _ids:
    queried |= {_decoded(_tests_strings, token)
                for token in re.findall(r'"(__STR\d+__)"', _id_list)}
assert 'let cards =' in _tests_code, 'band card table vanished from UI tests'
queried |= {'band-' + band for band in
            (_decoded(_tests_strings, token) for token in re.findall(
                r'"(__STR\d+__)"',
                _tests_code.split('let cards =')[1].split(']')[0]))
            if re.fullmatch(r'B\d+', band)}
# Capture-table targets are queried through a variable; pin them too.
for _argument, _target in re.findall(
        r'\("(__STR\d+__)",\s*"(__STR\d+__)"', _tests_code):
    if _decoded(_tests_strings, _argument).startswith('-bands-capture-'):
        queried.add(_decoded(_tests_strings, _target))
# No other subscript-with-literal form may hide a query: every
# identifier-shaped literal subscripted in the tests must already
# be in `queried` (launch-argument and label literals are not
# identifier-shaped, and dictionary subscripts would fail here
# deliberately until reviewed).
_subscripted = {_decoded(_tests_strings, token) for token in re.findall(
    r'\["(__STR\d+__)"\]', _tests_code)}
_unpinned = {q for q in _subscripted
             if re.fullmatch(r'[A-Za-z][A-Za-z0-9\-]+', q)} - queried
assert not _unpinned, f'query forms escaping identifier gate: {_unpinned}'
def _literal_producers(pattern):
    return [value for value in
            (_decoded(_code_strings, token)
             for token in re.findall(pattern, _code))
            if re.fullmatch(r'[A-Za-z][\w-]*', value)]
_producers = _literal_producers(
    r'accessibilityIdentifier\("(__STR\d+__)"\)')
for _a, _b in re.findall(
        r'accessibilityIdentifier\((?:\w+ \? )?"(__STR\d+__)" : '
        r'"(__STR\d+__)"\)', _code):
    _producers += [_decoded(_code_strings, _a),
                   _decoded(_code_strings, _b)]
# Locale(identifier:) is not an accessibility producer.
_producers += _literal_producers(
    r'(?<!Locale\()\b\w*[Ii]dentifier:\s*"(__STR\d+__)"')
_producers += _literal_producers(
    r'navButton\([^)]*,\s*"(__STR\d+__)"\)')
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
# String literals that are really concatenated, used as a ternary
# branch, or interpolated: their decoded values/templates are the
# only dynamic-prefix evidence, never a comment or label mention.
_concatenated = {_decoded(_code_strings, token) for token in re.findall(
    r'"(__STR\d+__)"\s*(?:\)\s*)?\+', _code)}
_ternary_literals = {_decoded(_code_strings, token) for token in re.findall(
    r'"(__STR\d+__)"\s*:', _code)}
_interpolated = {value for value in _code_strings if '\x00' in value}
for _prefix in _dynamic:
    assert (any(value.startswith(_prefix) for value in _concatenated) or
            any(value.startswith(_prefix) for value in _ternary_literals) or
            any(value.startswith(_prefix) for value in _interpolated) or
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
assert len(queried) == 90, f'queried identifier count changed: {len(queried)}'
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
# reachable by real calls from the @main entry point: a check
# mentioned in a comment/string, called only by itself, or called
# only from another uncalled check silently proves nothing.
# Comments and strings are sanitized away before this scan.
_checks = {name: _sanitize_swift((root/'Tests'/name).read_text())[0]
           for name in ('ProtocolChecks.swift','TransportChecks.swift','AdvancedChecks.swift')}
def _function_body(code, match_end):
    # match_end sits just after the parameter list's opening '('.
    depth = 1
    start = None
    for index in range(match_end, len(code)):
        char = code[index]
        if char == '(':
            depth += 1
        elif char == ')':
            depth -= 1
        elif char == '{' and depth == 0:
            start = index
            break
    assert start is not None, 'function without a body in check files'
    depth = 0
    for index in range(start, len(code)):
        if code[index] == '{':
            depth += 1
        elif code[index] == '}':
            depth -= 1
            if depth == 0:
                return code[start + 1:index]
    raise AssertionError('unbalanced braces in check files')
_bodies = {}
for _text in _checks.values():
    for _match in re.finditer(r'\bfunc (verify\w+)\s*\(', _text):
        assert _match.group(1) not in _bodies, \
            f'duplicate verify* definition: {_match.group(1)}'
        _bodies[_match.group(1)] = _function_body(_text, _match.end())
_defined = set(_bodies)
assert '@main' in _checks['ProtocolChecks.swift'], '@main entry point vanished'
_main_match = re.search(r'\bstatic func main\s*\(',
                        _checks['ProtocolChecks.swift'])
assert _main_match, 'check entry point main() vanished'
_reachable = set()
_frontier = [_function_body(_checks['ProtocolChecks.swift'],
                            _main_match.end())]
while _frontier:
    _body = _frontier.pop()
    for _called_name in re.findall(r'\b(verify\w+)\s*\(', _body):
        if _called_name in _defined and _called_name not in _reachable:
            _reachable.add(_called_name)
            _frontier.append(_bodies[_called_name])
_uncalled = sorted(_defined - _reachable)
assert not _uncalled, \
    f'verify* checks not reachable from @main: {_uncalled}'
assert len(_defined) == 25, f'verify* check count changed: {len(_defined)}'
print(f'PASS: {len(_defined)} verify* checks defined and reachable from @main')

# UI test and snapshot counts are pinned: dropping a test or a
# snapshot must be a deliberate, reviewed change to these numbers.
_ui_tests = re.findall(r'^\s*func (test\w+)\s*\(', _tests_code, re.M)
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
# No later rebinding of the pinned names in any form (plain or
# augmented assignment, annotated assignment, loop/comprehension
# target, walrus, import, def/class, del): each pinned name may
# be bound exactly once, by its defining assignment below.
_pinned = ('NAMES', 'WIDTH', 'HEIGHT', 'REGIONS')
_bindings = {name: [] for name in _pinned}
def _bound_names(target):
    if isinstance(target, _ast.Name):
        return [target.id]
    if isinstance(target, (_ast.Tuple, _ast.List)):
        return [name for elt in target.elts
                for name in _bound_names(elt)]
    if isinstance(target, _ast.Starred):
        return _bound_names(target.value)
    return []
for _node in _ast.walk(_snap_tree):
    _targets = []
    if isinstance(_node, _ast.Assign):
        _targets = _node.targets
    elif isinstance(_node, (_ast.AugAssign, _ast.AnnAssign,
                            _ast.For, _ast.AsyncFor, _ast.comprehension)):
        _targets = [_node.target]
    elif isinstance(_node, _ast.NamedExpr):
        _targets = [_node.target]
    elif isinstance(_node, _ast.Delete):
        _targets = _node.targets
    elif isinstance(_node, (_ast.FunctionDef, _ast.AsyncFunctionDef,
                            _ast.ClassDef)):
        _targets = [_ast.Name(id=_node.name)]
    elif isinstance(_node, (_ast.Import, _ast.ImportFrom)):
        _targets = [_ast.Name(id=(alias.asname or alias.name).split('.')[0])
                    for alias in _node.names]
    for _target in _targets:
        for _bound in _bound_names(_target):
            if _bound in _bindings:
                _bindings[_bound].append(type(_node).__name__)
assert _bindings == {name: ['Assign'] for name in _pinned}, \
    f'pinned snapshot names rebound: {_bindings}'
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
_retained = {_decoded(_tests_strings, token) for token in re.findall(
    r'retainScreenshot\("(__STR\d+__)"', _tests_code)}
for _argument, _target, _name in re.findall(
        r'\("(__STR\d+__)",\s*"(__STR\d+__)",\s*"(__STR\d+__)"\)',
        _tests_code):
    if _decoded(_tests_strings, _argument).startswith('-bands-capture-'):
        _retained.add(_decoded(_tests_strings, _name))
assert _retained == set(_snapshot_names), (_retained, _snapshot_names)
print(f'PASS: {len(_ui_tests)} UI tests and {len(_snapshot_names)} snapshots pinned')

# Identifier hygiene: an empty identifier is duplicated on every
# row that omits one, and a container identifier without
# accessibilityElement(children:) distributes to its children,
# making UI queries match the wrong element.
assert not any(_decoded(_code_strings, token) == '' for token in
               re.findall(r'accessibilityIdentifier\(\s*"(__STR\d+__)"\s*\)',
                          _code)), 'empty accessibility identifier'
assert not any(_decoded(_code_strings, token) == '' for token in
               re.findall(r'identifier \?\? "(__STR\d+__)"', _code)), \
    'empty fallback accessibility identifier'
# Known container identifiers must stay contained, not distributed.
for _cid in ('band-audit', 'gaming-method-single'):
    _matches = [match for match in re.finditer(
        r'accessibilityIdentifier\("(__STR\d+__)"\)', _code)
        if _decoded(_code_strings, match.group(1)) == _cid]
    assert _matches, _cid
    for _match in _matches:
        assert 'accessibilityElement(children:' in \
            _code[max(0, _match.start() - 200):_match.start()], _cid
_static_ids = _producers
_dupes = sorted({i for i in _static_ids if _static_ids.count(i) > 1})
# Intentional repeats: same control rebuilt per tab/section is
# still one element at a time; anything else must be listed here
# deliberately after checking it cannot coexist on screen.
# editor-password: TextField/SecureField in if/else branches of
# showPassword, so the two producers can never coexist on screen.
_ALLOWED_DUPES = {'editor-password'}
assert not [d for d in _dupes if d not in _ALLOWED_DUPES], f'duplicate static identifiers: {_dupes}'
print(f'PASS: {len(_static_ids)} literal identifier producers, no empty or duplicate')

# Snapshot baseline must describe exactly the pinned names with
# well-formed signatures, or pending_rerecord explicitly; a
# partial baseline would compare a subset and pass silently.
import base64 as _b64
import importlib.util as _importlib_util
# The same strict JSON loader as ui_snapshots.py: duplicate keys
# and NaN/Infinity in the baseline fail here too, not only there.
_spec = _importlib_util.spec_from_file_location(
    'ui_snapshots', root/'Tests/ui_snapshots.py')
_ui_snapshots = _importlib_util.module_from_spec(_spec)
_spec.loader.exec_module(_ui_snapshots)
_baseline = _ui_snapshots.strict_json_loads(
    (root/'Tests/ui-snapshot-baseline.json').read_text(encoding='utf-8-sig'))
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
if _baseline.get('pending_rerecord') is True:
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
      + (' (pending re-record)' if _baseline.get('pending_rerecord') is True else ''))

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
