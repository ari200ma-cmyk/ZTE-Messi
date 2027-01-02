if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_review.py (no arguments)')
from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
# build.sh is pinned whole: its preamble, swiftc line and
# xcodebuild line are part of the gate, so any edit to it is a
# deliberate, reviewed change to this digest as well.
import hashlib as _hashlib
assert _hashlib.sha256((root/'Tests/build.sh').read_bytes()).hexdigest() == \
    'ee479b5d25e5597834b314cca8b4a844f30ecdce22d6e4f25d2066df2f159c4a', 'Tests/build.sh changed; review and re-pin its digest'
source=''.join(p.read_text(encoding='utf-8') for p in (root/'ZTEControl').glob('*.swift'))
for identifier in ['simulatorWidth','home-aim','aim-empty','apply-draft','select-all','aim-header-','aim-missing-','-offline-radio','PreviousSettings','CellRow','GameRecord','CellLog']:
    assert identifier in source, identifier
project=(root/'ZTEControl.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
for file in ('Measurements.swift','RadioViews.swift'):
    assert 'path = '+file+';' in project
assert 'Measurements.swift' in (root/'Tests/build.sh').read_text(encoding='utf-8')
assert 'https://fast.com' in source
assert 'requiredInterfaceType = .wifi' in source
print('PASS: dashboard, aiming, offline simulator and measurement wiring')

# Every accessibility identifier the UI tests query must have a
# real producer in the app: a direct/ternary literal, an
# identifier: argument, a navButton argument, or a dynamic prefix
# with a validated suffix. Substring presence (a comment or label)
# and unscoped hyphen strings ("dns-", "mode-") prove nothing.
tests = (root/'UITests/RouterUITests.swift').read_text(encoding='utf-8')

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


def _strip_dead_conditionals(code):
    """Blank #if false branches (keeping #else), and #else of
    #if true. Unknown conditions keep every branch. A producer
    or check inside a dead conditional branch proves nothing."""
    # Directives glued to code on the same line still count.
    code = re.sub(r'([^\s])\s*(#(?:if|elseif|else|endif)\b)',
                  r'\1\n\2', code)
    code = re.sub(r'(#(?:endif|else))\s+(?=\S)', r'\1\n', code)
    out, stack = [], []
    for line in code.splitlines(keepends=True):
        directive = re.match(r'\s*#(if|elseif|else|endif)\b(.*)', line)
        if directive:
            kind, rest = directive.group(1), directive.group(2).strip()
            cond = rest.strip('()').strip()
            known = cond in ('true', 'false')
            parent = stack[-1]['active'] if stack else True
            if kind == 'if':
                if known:
                    active = parent and cond == 'true'
                    stack.append({'parent': parent, 'known': True,
                                  'taken': cond == 'true', 'active': active})
                    out.append('\n' if line.endswith('\n') else '')
                else:
                    stack.append({'parent': parent, 'known': False,
                                  'taken': False, 'active': parent})
                    out.append(line if parent else '\n')
            elif kind in ('elseif', 'else') and stack:
                frame = stack[-1]
                if frame['known']:
                    if frame['taken']:
                        frame['active'] = False
                    elif kind == 'else':
                        frame['active'] = frame['parent']
                        frame['taken'] = True
                    elif known:
                        frame['active'] = frame['parent'] and cond == 'true'
                        frame['taken'] = cond == 'true'
                    else:
                        frame['active'] = frame['parent']
                        frame['known'] = False
                    out.append('\n' if line.endswith('\n') else '')
                else:
                    frame['active'] = frame['parent']
                    out.append(line if frame['parent'] else '\n')
            elif kind == 'endif' and stack:
                frame = stack.pop()
                out.append(line if not frame['known'] and frame['parent']
                           else ('\n' if line.endswith('\n') else ''))
            else:
                out.append(line)
            continue
        active = stack[-1]['active'] if stack else True
        out.append(line if active else ''.join(
            c if c == '\n' else ' ' for c in line))
    return ''.join(out)

def _balanced_span(code, opening, open_char='(', close_char=')'):
    """(start, end) of the balanced span whose opener is at
    `opening`; end is just past the closer."""
    depth = 0
    for index in range(opening, len(code)):
        if code[index] == open_char:
            depth += 1
        elif code[index] == close_char:
            depth -= 1
            if depth == 0:
                return opening, index + 1
    raise AssertionError('unbalanced delimiters in Swift source')

def _call_spans(code, name):
    """Argument text and span for every `name(...)` call."""
    calls = []
    for match in re.finditer(r'\b' + re.escape(name) + r'\s*\(', code):
        start, end = _balanced_span(code, match.end() - 1)
        calls.append((match.start(), end, code[start + 1:end - 1]))
    return calls

def _resolve_literal_expr(expr, strings):
    """Possible literal values of an identifier expression made
    of string literals, `+` concatenation, ternaries and `??`.
    A non-literal leaf (variable, interpolation) yields None for
    that branch, so `"band-" + key` is unknown, while
    `(nr ? "home-auto-5G" : "home-auto-4G") + (x ? "-extras" : "")`
    resolves to its four literal outcomes, empty branch included."""
    tokens = re.findall(
        r'"__STR\d+__"|[A-Za-z_]\w*|\d[\w.]*|\?\?|==|!=|<=|>=|&&|\|\||\?\.|.',
        expr, re.S)
    tokens = [tok for tok in tokens if tok.strip()]
    pos = [0]
    def peek():
        return tokens[pos[0]] if pos[0] < len(tokens) else None
    def take():
        tok = peek(); pos[0] += 1; return tok
    def skip_balanced(open_tok, close_tok):
        depth = 0
        while pos[0] < len(tokens):
            tok = take()
            if tok == open_tok:
                depth += 1
            elif tok == close_tok:
                depth -= 1
                if depth == 0:
                    return
    def primary():
        tok = take()
        if tok is None:
            return {None}
        match = re.fullmatch(r'"(__STR\d+__)"', tok)
        if match:
            value = _decoded(strings, match.group(1))
            return {value} if '\x00' not in value else {None}
        if tok == '(':
            value = ternary()
            if peek() == ')':
                take()
            return value
        if tok == '[':
            pos[0] -= 1; skip_balanced('[', ']'); return {None}
        if tok == '.':
            take(); return {None}
        return {None}
    def postfix():
        value = primary()
        while True:
            tok = peek()
            if tok in ('.', '?.'):
                take(); take(); value = {None}
            elif tok == '(':
                skip_balanced('(', ')'); value = {None}
            elif tok == '[':
                skip_balanced('[', ']'); value = {None}
            elif tok == '{':
                skip_balanced('{', '}'); value = {None}
            else:
                return value
    def unary():
        if peek() in ('!', '-', '+'):
            take(); unary(); return {None}
        return postfix()
    precedence = {'??': 1, '||': 2, '&&': 3, '==': 4, '!=': 4,
                  '<': 4, '>': 4, '<=': 4, '>=': 4, '+': 5, '-': 5,
                  '*': 6, '/': 6, '%': 6}
    def binary(min_prec):
        left = unary()
        while peek() in precedence and precedence[peek()] >= min_prec:
            op = take()
            right = binary(precedence[op] + 1)
            if op == '+':
                left = {(a + b) if a is not None and b is not None else None
                        for a in left for b in right}
            elif op == '??':
                # A nil left side takes the right value; a non-nil
                # literal left side keeps it. Both stay possible,
                # and an unknown left side may also be non-nil.
                left = {(a if a is not None else b)
                        for a in left for b in right} | \
                       ({None} if None in left else set())
            else:
                left = {None}
            if len(left) > 64:
                left = {None}
        return left
    def ternary():
        value = binary(0)
        if peek() == '?':
            take()
            when_true = ternary()
            if peek() == ':':
                take()
            when_false = ternary()
            return when_true | when_false
        return value
    return ternary()

def _strip_dead_if_blocks(code):
    """Remove `if false { ... }` (keeping its else branch) and
    the else branch of `if true`, so calls in dead branches do
    not count as reachable."""
    pattern = re.compile(r'\bif\s+(false|true)\s*\{')
    while True:
        match = pattern.search(code)
        if not match:
            return code
        start, end = _balanced_span(code, match.end() - 1, '{', '}')
        rest = code[end:]
        else_match = re.match(r'\s*else\s*\{', rest)
        if else_match:
            e_start, e_end = _balanced_span(
                code, end + else_match.end() - 1, '{', '}')
            keep = (code[e_start + 1:e_end - 1] if match.group(1) == 'false'
                    else code[start + 1:end - 1])
            code = code[:match.start()] + keep + code[e_end:]
        else:
            keep = code[start + 1:end - 1] if match.group(1) == 'true' else ''
            code = code[:match.start()] + keep + code[end:]

_code, _code_strings = _sanitize_swift(source)
_code = _strip_dead_conditionals(_code)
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
# Producers are resolved literal outcomes (item: concatenation
# and ternary branches included, empty outcomes included), from
# accessibilityIdentifier arguments, identifier: arguments of
# known components only, the known *Identifier: labels, and
# navButton. Locale(identifier:) with any spacing or receiver
# is not a producer, and an identifier: string argument on any
# other component proves nothing and fails here.
_locale_spans = []
for _match in re.finditer(r'(?:\w+\.)*Locale\s*\(', _code):
    _locale_spans.append(_balanced_span(_code, _match.end() - 1))
def _in_spans(position, spans):
    return any(start <= position < end for start, end in spans)
_producers = []
_identifier_args = []
for _name in ('accessibilityIdentifier', 'messiAccessibilityIdentifier'):
    for _start, _end, _arg in _call_spans(_code, _name):
        # The helper definition itself is not a producer site.
        if re.search(r'func\s+$', _code[max(0, _start - 8):_start]):
            continue
        _identifier_args.append(_arg)
        _producers += [v for v in _resolve_literal_expr(_arg, _code_strings)
                       if v is not None]
_allowed_components = {'GamingLivePing', 'GamingStatsGrid',
                       'GamingSamplesChart', 'measureButton', 'chip',
                       'serviceRow', 'MessiGauge', 'aimStat', 'metricTile'}
_allowed_spans = []
def _argument_value(text, colon_end):
    depth = 0
    for index in range(colon_end, len(text)):
        char = text[index]
        if char in '([{':
            depth += 1
        elif char in ')]}':
            if depth == 0:
                return text[colon_end:index]
            depth -= 1
        elif char == ',' and depth == 0:
            return text[colon_end:index]
    return text[colon_end:]
for _component in sorted(_allowed_components):
    for _start, _end, _arg in _call_spans(_code, _component):
        _allowed_spans.append((_start, _end))
        for _match in re.finditer(r'(?<![\w])identifier\s*:', _arg):
            _value = _argument_value(_arg, _match.end())
            _producers += [v for v in
                           _resolve_literal_expr(_value, _code_strings)
                           if v is not None]
for _match in re.finditer(r'(?<![\w])identifier\s*:\s*\(?\s*"', _code):
    assert _in_spans(_match.start(), _allowed_spans) or \
        _in_spans(_match.start(), _locale_spans), \
        'identifier: string argument on unknown component'
_known_labels = {'titleIdentifier', 'lockedIdentifier',
                 'resetIdentifier', 'fastIdentifier'}
for _match in re.finditer(r'\b(\w+Identifier)\s*:\s*\(?\s*"', _code):
    assert _match.group(1) in _known_labels, \
        f'unknown identifier label: {_match.group(1)}'
    _value = _argument_value(_code, _match.end() - 1)
    _producers += [v for v in _resolve_literal_expr(_value, _code_strings)
                   if v is not None]
for _start, _end, _arg in _call_spans(_code, 'navButton'):
    _strings_in_call = re.findall(r'"(__STR\d+__)"', _arg)
    if _strings_in_call:
        _producers.append(_decoded(_code_strings, _strings_in_call[-1]))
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
# Dynamic-prefix evidence must sit inside an
# accessibilityIdentifier argument itself. The one current
# exception is a bare computed-property argument
# (headerIdentifier), traced to that property's own body; a
# prefix string anywhere else proves nothing.
_evidence = []
for _arg in _identifier_args:
    _evidence += [_decoded(_code_strings, token) for token in
                  re.findall(r'"(__STR\d+__)"', _arg)]
    _bare = re.fullmatch(r'\s*(\w+)\s*', _arg)
    if _bare:
        for _def in re.finditer(
                r'\b(?:var|let)\s+' + _bare.group(1) + r'\b[^={]*\{',
                _code):
            _d_start, _d_end = _balanced_span(_code, _def.end() - 1, '{', '}')
            _evidence += [_decoded(_code_strings, token) for token in
                          re.findall(r'"(__STR\d+__)"',
                                     _code[_d_start:_d_end])]
for _prefix in _dynamic:
    assert any(value.startswith(_prefix) for value in _evidence) or \
        any(p.startswith(_prefix) for p in _producers), \
        f'dynamic identifier prefix has no producer: {_prefix}'
def _resolves(identifier):
    if identifier in _producers:
        return True
    return any(identifier.startswith(p) and
               re.fullmatch(pat, identifier[len(p):])
               for p, pat in _dynamic.items())
missing = [i for i in sorted(queried) if not _resolves(i)]
assert not missing, f'UI test identifiers without producers: {missing}'
assert len(queried) == 95, f'queried identifier count changed: {len(queried)}'
print(f'PASS: {len(queried)} UI test identifiers have producers')

# FixtureClock must stay DEBUG-simulator-only: an unconditional
# freeze would stop production clocks and no other gate notices.
_profiles=(root/'ZTEControl/Profiles.swift').read_text(encoding='utf-8')
_clock_code, _clock_strings = _sanitize_swift(_profiles)
_clock_match = re.search(r'\benum FixtureClock\s*\{', _clock_code)
assert _clock_match, 'FixtureClock vanished'
_c_start, _c_end = _balanced_span(_clock_code, _clock_match.end() - 1, '{', '}')
_clock_body = _clock_code[_c_start + 1:_c_end - 1]
_clock_literals = [_decoded(_clock_strings, token) for token in
                   re.findall(r'"(__STR\d+__)"', _clock_body)]
assert _clock_literals == ['-offline-radio'], _clock_literals
_clock_normalized = re.sub(r'__STR\d+__', 'STR',
                           re.sub(r'\s+', '', _clock_body))
assert _clock_normalized == (
    'staticvarenabled:Bool{#ifDEBUG&&targetEnvironment(simulator)'
    'CommandLine.arguments.contains("STR")#elsefalse#endif}'
    'staticfuncdisplay(_date:Date)->Date{'
    'enabled?Date(timeIntervalSince1970:1_700_000_000):date}'), \
    f'FixtureClock body changed: {_clock_normalized}'
print('PASS: FixtureClock stays behind DEBUG simulator fixture')

# Concurrency guards from the deep audit must not regress silently.
for marker in ['refreshingOwners','advancedInFlight','guard api === current else { return }',
               'pendingAPI','func setInactive()']:
    assert marker in _profiles, marker
print('PASS: concurrency guards present')

# Capability-parser honesty: documented modes only from the forwarding
# wrapper, never from the word appearing anywhere in a source.
_advanced=(root/'ZTEControl/AdvancedModels.swift').read_text(encoding='utf-8')
assert 'SET_BEARER_PREFERENCE#forwarded' in _advanced
assert 'contains("strBearerPreference")' not in _advanced
print('PASS: documented modes require forwarding wrapper')

# Every verify* check defined in the Swift check files must be
# reachable by real calls from the @main entry point: a check
# mentioned in a comment/string, called only by itself, or called
# only from another uncalled check silently proves nothing.
# Comments and strings are sanitized away before this scan.
_checks = {name: _strip_dead_conditionals(
           _sanitize_swift((root/'Tests'/name).read_text(encoding='utf-8'))[0])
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
_expected_verify = {
    'verifyAdministrationAndRestart', 'verifyAdministrationRecovery',
    'verifyAdvancedModels', 'verifyAdvancedTransport', 'verifyB11',
    'verifyB11BindingAndSecondStep', 'verifyB11Entry',
    'verifyBandDiscoveryRegression', 'verifyGamingModels',
    'verifyIndependentRestore', 'verifyLoginResultCodes',
    'verifyNRConfirmation', 'verifyNeighborHistoryQuality',
    'verifyNeighborLockSchemaAndDisplayedReading',
    'verifyNeighborReadings', 'verifyNonIdempotentDispatch',
    'verifyPartialIdentity', 'verifyProfileSafety',
    'verifyRecoveryBoundary', 'verifyResetSessionContinuity',
    'verifyReview15', 'verifyStaleLTEConfirmation', 'verifyTransport',
    'verifyWiFiContinuity', 'verifyWriteEvidence'}
assert _defined == _expected_verify, \
    f'verify* check set changed: {sorted(_defined ^ _expected_verify)}'
_main_body = _function_body(_checks['ProtocolChecks.swift'],
                            _main_match.end())
assert not re.search(r'\breturn\b', _main_body), \
    'early return in check main() skips verify* calls'
assert not re.search(r'\b(?:if|guard|while)\s+false\b', _main_body), \
    'dead condition around verify* calls in main()'
assert not re.search(r'\bfalse\s*&&', _main_body), \
    'dead condition around verify* calls in main()'
_bodies = {name: _strip_dead_if_blocks(body)
           for name, body in _bodies.items()}
_reachable = set()
_frontier = [_strip_dead_if_blocks(_main_body)]
while _frontier:
    _body = _frontier.pop()
    for _called_name in re.findall(r'\b(verify\w+)\s*\(', _body):
        if _called_name in _defined and _called_name not in _reachable:
            _reachable.add(_called_name)
            _frontier.append(_bodies[_called_name])
_uncalled = sorted(_defined - _reachable)
assert not _uncalled, \
    f'verify* checks not reachable from @main: {_uncalled}'
print(f'PASS: {len(_defined)} verify* checks defined and reachable from @main')

# UI test and snapshot counts are pinned: dropping a test or a
# snapshot must be a deliberate, reviewed change to these numbers.
_ui_tests = re.findall(r'^\s*func (test\w+)\s*\(', _tests_code, re.M)
_expected_ui_tests = {
    'testAdvancedDiagnosticsReturnsToSettingsWhenDisconnected',
    'testAdvancedTabDoesNotWriteWithoutRouter',
    'testAimingAndDraftAreOfflineSafe',
    'testArabicRTLAndAccessibilitySizeBandGrid',
    'testBandGenerationSelectionWithoutRouter',
    'testBandSpeedTileOpensSpeedSection',
    'testCellsSeparatesNeighborReadingFromServingAndServingHistory',
    'testCompactBandSnapshotsAtFixedScrollPositions',
    'testConflictingNRQualityAndLTEOnlyHistory',
    'testConnectedRouterManagementStillOpensControls',
    'testDashboardWidePresentationAndAccessibilityAudit',
    'testDualCardKeepsBothBandsInENDC',
    'testDualCardShowsOnlyLTEInLTEPlus',
    'testDualCardShowsOnlyNRInStandalone',
    'testGamingSectionsKeepStateAndCardsAreTappable',
    'testHomeBoardShowsBothBandGridsAndApplyIsGatedOffline',
    'testLTEWithoutBandShowsMeasuredSignal',
    'testLiveAntennaPresentationWithOfflineSamples',
    'testNRPrefillWarnsAfterCellSwitch',
    'testNeighborScanShowsSeparateReadingsAfterTapping',
    'testOpenAndDismissRouterEditor',
    'testPartialReadingsOnSimulator',
    'testRouterManagementReturnsToDevicesFromSettings',
    'testServicesAndSettingsScreensExist',
    'testServicesSpeedAndGamingEntriesOpenTheirSections',
    'testWideBandsShowTheAppliedMaskSeparatelyFromDraft'}
assert set(_ui_tests) == _expected_ui_tests, \
    f'UI test set changed: {sorted(set(_ui_tests) ^ _expected_ui_tests)}'
assert len(set(_ui_tests)) == len(_ui_tests), 'duplicate UI test names'
assert 'XCTSkip' not in _tests_code, 'XCTSkip in UI tests'
assert not re.search(r'#if\s+false\b', _tests_code), '#if false in UI tests'
for _test_match in re.finditer(r'^\s*func (test\w+)\s*\(', _tests_code, re.M):
    _test_body = _function_body(_tests_code, _test_match.end())
    # Nested helper functions may return; the test itself may not
    # return early and skip its assertions.
    while True:
        _nested = re.search(r'\bfunc\s+\w+\s*\(', _test_body)
        if not _nested:
            break
        _depth, _brace = 1, None
        for _index in range(_nested.end(), len(_test_body)):
            if _test_body[_index] == '(':
                _depth += 1
            elif _test_body[_index] == ')':
                _depth -= 1
            elif _test_body[_index] == '{' and _depth == 0:
                _brace = _index; break
        assert _brace is not None, _test_match.group(1)
        _n_start, _n_end = _balanced_span(_test_body, _brace, '{', '}')
        _test_body = _test_body[:_nested.start()] + _test_body[_n_end:]
    assert not re.search(r'\breturn\b', _test_body), \
        f'early return in {_test_match.group(1)}'
_snapshots_py = (root/'Tests/ui_snapshots.py').read_text(encoding='utf-8')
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
assert '' not in _producers, \
    'empty accessibility identifier (direct, ternary, concat, or identifier:)'
# Known container identifiers must stay contained in the same
# modifier chain, specifically children:.contain immediately
# before the identifier; .combine/.ignore distribute or hide.
for _cid in ('band-audit', 'gaming-method-single'):
    _matches = [match for match in re.finditer(
        r'accessibilityIdentifier\("(__STR\d+__)"\)', _code)
        if _decoded(_code_strings, match.group(1)) == _cid]
    assert _matches, _cid
    for _match in _matches:
        assert re.search(
            r'accessibilityElement\(children:\s*\.contain\)\s*\.\s*$',
            _code[:_match.start()]), \
            f'{_cid} not contained with children:.contain in its chain'
# .ignore on an element carrying a queried identifier hides the
# very element the UI tests look for. (.combine is used on
# queried elements today, e.g. signal tiles, so it stays legal.)
_code_lines = _code.splitlines()
for _line_no, _line in enumerate(_code_lines):
    if not re.search(r'accessibilityElement\(children:\s*\.ignore\)', _line):
        continue
    _first = _line_no
    while _first > 0 and _code_lines[_first - 1].strip().startswith('.'):
        _first -= 1
    if _first > 0:
        _first -= 1
    _last = _line_no
    while (_last + 1 < len(_code_lines)
           and _code_lines[_last + 1].strip().startswith('.')):
        _last += 1
    _chain = '\n'.join(_code_lines[_first:_last + 1])
    for _token in re.findall(
            r'(?:messi)?[Aa]ccessibilityIdentifier\("(__STR\d+__)"\)',
            _chain):
        assert _decoded(_code_strings, _token) not in queried, \
            f'children:.ignore hides queried identifier ' \
            f'{_decoded(_code_strings, _token)}'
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
            and len(_node.values) in (2, 3)):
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
# The 255 denominator is part of the threshold meaning: mean and
# worst are fractions of full scale only while divided by 255.
def _single_assign(name):
    _found = [node.value for node in _ast.walk(_snap_tree)
              if isinstance(node, _ast.Assign) and len(node.targets) == 1
              and isinstance(node.targets[0], _ast.Name)
              and node.targets[0].id == name]
    assert len(_found) == 1, f'{name} assigned {len(_found)} times'
    return _found[0]
def _denominator_255(node, other):
    return (isinstance(node, _ast.BinOp)
            and isinstance(node.op, _ast.Mult)
            and ((isinstance(node.left, _ast.Constant)
                  and node.left.value == 255 and other(node.right))
                 or (isinstance(node.right, _ast.Constant)
                     and node.right.value == 255 and other(node.left))))
_mean_expr = _single_assign('mean')
assert isinstance(_mean_expr, _ast.BinOp) \
    and isinstance(_mean_expr.op, _ast.Div) \
    and isinstance(_mean_expr.left, _ast.Call) \
    and isinstance(_mean_expr.left.func, _ast.Name) \
    and _mean_expr.left.func.id == 'sum' \
    and _denominator_255(
        _mean_expr.right,
        lambda n: isinstance(n, _ast.Call)
        and isinstance(n.func, _ast.Name) and n.func.id == 'len'
        and len(n.args) == 1 and isinstance(n.args[0], _ast.Name)
        and n.args[0].id == 'differences'), \
    'mean denominator is not len(differences) * 255'
_worst_expr = _single_assign('worst')
assert isinstance(_worst_expr, _ast.Call) \
    and isinstance(_worst_expr.func, _ast.Name) \
    and _worst_expr.func.id == 'max' and len(_worst_expr.args) == 1 \
    and isinstance(_worst_expr.args[0], _ast.GeneratorExp), \
    'worst is not max(<band mean> for ...)'
_worst_elt = _worst_expr.args[0].elt
assert isinstance(_worst_elt, _ast.BinOp) \
    and isinstance(_worst_elt.op, _ast.Div) \
    and isinstance(_worst_elt.left, _ast.Call) \
    and isinstance(_worst_elt.left.func, _ast.Name) \
    and _worst_elt.left.func.id == 'sum' \
    and _denominator_255(
        _worst_elt.right,
        lambda n: isinstance(n, _ast.Name) and n.id == 'stripe'), \
    'worst denominator is not stripe * 255'
print('PASS: snapshot geometry 48x72x4 and thresholds mean 0.025 / band 0.060 pinned')

# --- Hardening: sanitized raw checks, query forms, substance ---
# The first checks in this file run on raw concatenated source;
# re-check them sanitized so a comment/string decoy proves
# nothing. Identifier-shaped names must be decoded string
# literals; type names must be code.
_decoded_strings = set(_code_strings)
for _identifier in ('home-aim', 'aim-empty', 'apply-draft',
                    'select-all', '-offline-radio'):
    assert _identifier in _decoded_strings, _identifier
for _prefix in ('aim-header-', 'aim-missing-'):
    assert any(value.startswith(_prefix)
               for value in _decoded_strings), _prefix
for _type_name in ('simulatorWidth', 'PreviousSettings', 'CellRow',
                   'GameRecord', 'CellLog'):
    assert re.search(r'\b' + _type_name + r'\b', _code), _type_name
_build_sh = (root/'Tests/build.sh').read_text(encoding='utf-8')
_swiftc_lines = [line for line in _build_sh.splitlines()
                 if line.startswith('swiftc ')]
assert len(_swiftc_lines) == 1
assert 'ZTEControl/Measurements.swift' in _swiftc_lines[0].split()
for _file in ('Measurements.swift', 'RadioViews.swift'):
    assert 'path = ' + _file + ';' in project
assert 'https://fast.com' in _decoded_strings
assert _code.count('requiredInterfaceType = .wifi') >= 1
# Concurrency/capability markers on sanitized code, not raw text.
_profiles_code, _profiles_strings = _sanitize_swift(_profiles)
for _marker in ('refreshingOwners', 'advancedInFlight',
                'guard api === current else { return }', 'pendingAPI',
                'func setInactive()'):
    assert _marker in _profiles_code, _marker
_advanced_code, _advanced_strings = _sanitize_swift(_advanced)
assert 'SET_BEARER_PREFERENCE#forwarded' in _advanced_strings
assert 'contains("strBearerPreference")' not in _advanced
print('PASS: review raw checks re-verified sanitized')

# Query forms that bypass identifier extraction: predicate
# formats are whitelisted as decoded literals, variable
# subscripts are limited to the reviewed tapSegment locals, and
# the picker/prefix literals those locals carry are resolved.
_predicate_whitelist = {
    'value == %@', 'value != %@', 'exists == true', 'exists == false',
    'exists == true AND isHittable == true',
    'identifier BEGINSWITH %@', 'label == %@', 'label CONTAINS %@',
    'NOT (label CONTAINS %@)',
    'isHittable == true AND isEnabled == true',
    'isSelected == true', 'isSelected == false',
    'identifier IN %@ OR identifier BEGINSWITH %@ OR '
    'identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR '
    'identifier BEGINSWITH %@ OR identifier BEGINSWITH %@'}
_predicate_like = {value for value in _tests_strings
                   if re.search(r'\b(?:exists|isHittable|isEnabled|'
                                r'isSelected|identifier|label|value)\b'
                                r'.*(?:==|!=|CONTAINS|BEGINSWITH)',
                                value)}
_state_predicate = re.compile(
    r'^(?:exists|isHittable|isEnabled|isSelected) == (?:true|false)'
    r'(?: AND (?:exists|isHittable|isEnabled|isSelected)'
    r' == (?:true|false))*$')
assert all(value in _predicate_whitelist
           or _state_predicate.match(value)
           for value in _predicate_like), \
    _predicate_like - _predicate_whitelist
assert _predicate_like, 'predicate queries vanished from UI tests'
# NSPredicate(format:) with a variable only in the two reviewed
# helpers (wait/waitLabel), whose callers pass whitelisted
# literals checked above.
assert len(re.findall(r'NSPredicate\(format:predicate\b',
                      _tests_code)) == 2
for _match in re.finditer(r'NSPredicate\(format:(?!"|predicate\b)',
                          _tests_code):
    raise AssertionError('NSPredicate format is not a literal')
assert 'element(boundBy:' not in _tests_code
assert not re.search(r'matching\(\s*identifier:\s*(?!")', _tests_code)
for _match in re.finditer(_query + r'\[([^\]]*)\]', _tests_code):
    _subscript = _match.group(1).strip()
    if re.fullmatch(r'"__STR\d+__"', _subscript):
        continue
    if re.fullmatch(r'\w+\s*\?\s*"__STR\d+__"\s*:\s*"__STR\d+__"',
                    _subscript):
        continue
    # tapSegment locals: identifier/label are its parameters
    # (identifier literals are extracted at call sites above),
    # pickerID is resolved just below.
    _concat = re.fullmatch(r'"(__STR\d+__)" \+ \$0', _subscript)
    if _concat:
        # ["B1",...].map { app.buttons["band-" + $0] }: the
        # prefix must be a reviewed dynamic prefix.
        assert _decoded(_tests_strings, _concat.group(1)) in _dynamic, \
            _subscript
        continue
    assert _subscript in ('identifier', 'pickerID', 'label', 'id', 'target'), \
        f'variable query subscript escapes identifier gate: {_subscript}'
# [id] subscripts are the `for id in [...]` loops; every such
# loop must iterate a literal list (extracted into queried).
assert len(re.findall(r'for id in \[', _tests_code)) == len(_ids), \
    'for id loop over a non-literal list'
# [target] is the capture tuple table; every target literal in
# it must resolve to a producer.
for _argument, _target in re.findall(
        r'\("(__STR\d+__)",\s*"(__STR\d+__)"', _tests_code):
    if _decoded(_tests_strings, _argument).startswith('-'):
        assert _resolves(_decoded(_tests_strings, _target)), \
            _decoded(_tests_strings, _target)
_picker_match = re.search(r'let pickerID =([^\n]*(?:\n[^\n]*)?)',
                          _tests_code)
assert _picker_match, 'pickerID derivation vanished'
for _token in re.findall(r'"(__STR\d+__)"', _picker_match.group(1)):
    _value = _decoded(_tests_strings, _token)
    assert _resolves(_value), f'pickerID literal without producer: {_value}'
for _token in re.findall(r'identifierPrefix:"(__STR\d+__)"',
                         _tests_code):
    _value = _decoded(_tests_strings, _token)
    assert _resolves(_value), \
        f'identifierPrefix without producer: {_value}'
print('PASS: predicate and variable query forms pinned')

# Substance of the checks themselves: dead conditions around
# calls, shadowing definitions, hollowed bodies, expectation
# failures, far-future availability, and the test class shape.
_checks_all = ''.join(_checks.values())
for _dead in (r'\bif\s+(?:1\s*==\s*0|0\s*==\s*1|1\s*>\s*2|0\s*>\s*1|'
              r'false|!true)\b',
              r'\bguard\s+false\b', r'\bwhile\s+false\b',
              r'&&\s*false\b(?!\s*[=!]=)'):
    assert not re.search(_dead, _checks_all), _dead
    assert not re.search(_dead, _tests_code), _dead
# `false &&` is dead unless it is a comparison result
# (`x == false && y`), which is a real assertion shape here.
for _source_code in (_checks_all, _tests_code):
    for _match in re.finditer(r'\bfalse\s*&&', _source_code):
        _before = _source_code[max(0, _match.start() - 12):_match.start()]
        assert re.search(r'[=!]=\s*$', _before), \
            f'dead false && at {_match.start()}'
assert not re.search(r'#if\s+false\b', _checks_all)
# No local redefinition of the assertion primitives, in the
# checks, the UI tests, or the app target.
_app_code_all = _code
for _source_name, _source_code in (('checks', _checks_all),
                                   ('ui tests', _tests_code),
                                   ('app', _app_code_all)):
    assert not re.search(
        r'\bfunc\s+(?:precondition|preconditionFailure|assert|'
        r'assertionFailure|fatalError|XCTAssert\w*|XCTFail)\b',
        _source_code), _source_name
    assert not re.search(
        r'\b(?:let|var|typealias)\s+(?:precondition|assert)\b',
        _source_code), _source_name
# Nested verify* definitions shadow the reachable set.
for _name, _body in _bodies.items():
    assert not re.search(r'\bfunc\s+verify\w+\s*\(', _body), \
        f'nested verify definition inside {_name}'
    assert len(re.findall(r'\bprecondition\s*\(', _body)) >= 2, \
        f'{_name} hollowed out'
# Assertion floors per check file: removing assertions is a
# deliberate edit here, not a silent weakening.
for _file, _floor in (('ProtocolChecks.swift', 54),
                      ('TransportChecks.swift', 206),
                      ('AdvancedChecks.swift', 462)):
    _count = len(re.findall(r'\bprecondition\s*\(', _checks[_file]))
    assert _count >= _floor, (_file, _count, _floor)
assert 'XCTExpectFailure' not in _tests_code
assert 'XCTSkip' not in _tests_code
_ui_assertions = len(re.findall(r'\bXCTAssert\w*\s*\(', _tests_code))
assert _ui_assertions >= 53, _ui_assertions
_helper_names = set(re.findall(r'\bfunc\s+(\w+)\s*\(', _tests_code))
for _test_match in re.finditer(r'^\s*func (test\w+)\s*\(',
                               _tests_code, re.M):
    _test_body = _function_body(_tests_code, _test_match.end())
    _called = set(re.findall(r'\b(\w+)\s*\(', _test_body))
    assert re.search(r'\bXCT(?:Assert\w*|Fail)\s*\(', _test_body) or \
        (_called & _helper_names), \
        f'{_test_match.group(1)} has no assertion or helper call'
# Availability: none in the Swift checks; the single reviewed
# iOS 17 audit branch in the UI tests, nothing further out.
assert '@available' not in _checks_all
assert '#available' not in _checks_all
assert '@available' not in _tests_code
assert re.findall(r'#available\(iOS ([0-9.]+)', _tests_code) == ['17.0']
# The UI test class declaration is pinned exactly.
assert len(re.findall(r'\bfinal class RouterUITests: XCTestCase \{',
                      _tests_code)) == 1
assert len(re.findall(r':\s*XCTestCase\b', _tests_code)) == 1
assert 'extension RouterUITests' not in _tests_code
# ForEach over zip(...) tuples with numeric keypaths (\\.0)
# defeats SwiftUI type inference (reported build #59 shape);
# enumerated rows must be typed locals with \\.offset/\\.element.
assert not re.search(r'ForEach\s*\(\s*(?:Array\s*\(\s*)?zip\s*\(',
                     _app_code_all), 'ForEach zip tuple'
assert not re.search(r'id\s*:\s*\\\\\.[01]\b', _app_code_all), \
    'ForEach numeric tuple id keypath'
print('PASS: ForEach zip/numeric-tuple-id inference guard')
print('PASS: check substance floors, no dead/shadowing escapes')
# Mutating-on-immutable guard (reported build #60 shape): the
# reported path ZTEControl/Gaming/GamingViews.swift does not
# exist and lines 187/194/1385 are read-only, so no such site
# was confirmed anywhere in the app. Pin the audited invariants
# so the class cannot return silently: the lock-reason and
# repeat-announce helpers stay @MainActor (they read
# @MainActor stores / post UIAccessibility), and the one plain
# stored View property that is never assigned or passed stays
# a let instead of a mutable var on an immutable View value.
assert '@MainActor private func gamingLockReason(' in _app_code_all, \
    'gamingLockReason lost @MainActor'
assert '@MainActor func messiAnnounceRepeat(' in _app_code_all, \
    'messiAnnounceRepeat lost @MainActor'
assert 'let showLockReason: Bool = true' in _app_code_all, \
    'showLockReason must stay let'
assert 'var showLockReason' not in _app_code_all, \
    'showLockReason mutable again'
print('PASS: mutating-on-immutable / MainActor helper guard')
# Missing-return guard (builds #59-#61 compile failure): a
# non-@ViewBuilder `-> some View` function whose body starts
# with a `let` is multi-statement, so the trailing view needs
# an explicit return; aimStat lost it when `let metric` was
# added. Pin the fixed shape so it cannot regress silently.
assert re.search(
    r'let metric: SignalMetric = title == \S+ \? \.sinr : \.rsrp\n'
    r'(?:\s*let (?:spoken|spokenValue|progress)[^\n]*\n'
    r'(?:\s*[^\n]*\n)*?)?'
    r'\s*return VStack\(alignment:\.leading,spacing:4\)',
    _app_code_all), 'aimStat missing explicit return'
print('PASS: aimStat explicit-return guard')
# Type-check timeout guard (build #62): the six reported sites
# (ZTEControlApp DualStatusCard, RadioViews diagnostic/cellCard/
# metricTile, MessiDesign confirm chip, GamingViews speedRow)
# were large single expressions. Pin the decomposition: shared
# card/announce/tile chains stay explicit ViewModifiers, and the
# reported bodies stay split into typed sub-expressions.
for _name in ('MessiSurfaceModifier', 'MessiGlowCardModifier',
              'MessiAnnounceModifier', 'MessiIdentifierModifier',
              'GamingTileModifier', 'ConfirmBandChip',
              'cellCardHeader', 'cellCardHistory', 'cellCardMetrics',
              'cellCardFooter', 'secondaryRow', 'speedRowLayout',
              'eventRow', 'historyDisclosure'):
    assert _name in _app_code_all, f'build62 decomposition lost: {_name}'
assert 'func surface() -> some View' not in _app_code_all, \
    'surface must stay an explicit modifier'
assert 'func glowCard(tint: Color = MessiDesign.accent) -> some View' \
    not in _app_code_all, 'glowCard must stay an explicit modifier'
print('PASS: build62 type-check decomposition guard')
# Type-check timeout guard (build #63): RadioViews:1169 was a
# LabeledContent whose inline accessibilityLabel chained nine
# string concatenations inside a dense @ViewBuilder body.
# Spoken labels must be typed String values computed before the
# view expression: no accessibilityLabel/Value/Hint argument in
# the app may chain three or more concatenations inline, and
# the history rows stay split into typed sub-expressions.
for _name in ('historyWarningRow', 'historyTimeRow', 'historyBestRow',
              'historyReadingRow', 'historyBestSpoken'):
    assert _name in _app_code_all, f'build63 decomposition lost: {_name}'
for _modifier in ('accessibilityLabel', 'accessibilityValue',
                  'accessibilityHint'):
    for _start, _end, _arg in _call_spans(_code, _modifier):
        assert _arg.count(' + ') < 3, \
            f'inline {_modifier} concatenation chain: {_arg[:80]}'
print('PASS: build63 inline spoken-label concatenation guard')
# Regression ratchet for the same class: no `some View` body may
# grow past the largest body that exists today (statusHeader,
# 76 lines / ~4.2k sanitized chars / 53 dotted calls), so a
# re-merged dense body fails here instead of in xcodebuild.
for _match in re.finditer(r'(?:->|:)\s*some View\s*\{', _code):
    _start, _end = _balanced_span(_code, _match.end() - 1, '{', '}')
    _body = _code[_start:_end]
    assert _body.count('\n') + 1 <= 80, \
        f'some View body over 80 lines: {_body.count(chr(10)) + 1}'
    assert len(_body) <= 4800, \
        f'some View body over 4800 chars: {len(_body)}'
    assert len(re.findall(r'\.\w+\(', _body)) <= 56, \
        'some View body over 56 dotted calls'
print('PASS: some View body size ratchet')
# Out-of-scope symbol guard (build #64): decomposition moved
# missingModesText out of modeCard while it still read the
# modeCard local missingModes, and the servers feedback read
# resultTitle, a private member of GamingPingView. Pin the
# fixed shapes: the text helper takes the list as a typed
# parameter, and the result title is a file-private free
# function both sections call with the measured method.
assert 'func missingModesText(_ missingModes:[String]) -> String' \
    in _app_code_all, 'missingModesText must take missingModes'
assert 'Text(missingModesText(missingModes))' in _app_code_all, \
    'modeCard must pass missingModes explicitly'
assert 'var missingModesText' not in _app_code_all, \
    'missingModesText property reads a modeCard local again'
assert 'private func gamingResultTitle(' in _app_code_all, \
    'gamingResultTitle must stay a shared free function'
assert _app_code_all.count(
    'gamingResultTitle(measured, gaming.resultMethod)') == 2, \
    'both result sections must call gamingResultTitle'
assert not re.search(r'(?<!gaming)\bresultTitle\(', _app_code_all), \
    'bare resultTitle call is out of scope in one section'
print('PASS: build64 out-of-scope symbol guard')
