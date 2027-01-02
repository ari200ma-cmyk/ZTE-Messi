if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_ui_toolkit.py (no arguments)')
"""Check the fixed palette pairs and preview source isolation."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
design = (root / "ZTEControl/MessiDesign.swift").read_text(encoding='utf-8')
project = (root / "ZTEControl.xcodeproj/project.pbxproj").read_text(encoding='utf-8')
previews = (root / "ZTEControl/UIToolkitPreviews.swift").read_text(encoding='utf-8')
# Palette extraction is scoped to enum MessiDesign and its
# extensions only: a same-named Color elsewhere in the file is
# not the design token, a second definition inside the scope
# must not shadow the first, a modifier after Color(...)
# (e.g. .opacity) changes the rendered color, and components
# outside [0, 1] are not the sRGB values contrast assumes.

def _sanitize(text):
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
    while i < n:
        if text.startswith('//', i) or text.startswith('/*', i):
            end = comment_end(i)
            out.append(''.join(c if c == '\n' else ' '
                               for c in text[i:end]))
            i = end
        elif text[i] == '"':
            j = i + 1
            while j < n and text[j] not in '"\n':
                j += 2 if text[j] == '\\' else 1
            j = min(j + 1, n)
            out.append('"' + ' ' * max(0, j - i - 2) + '"')
            i = j
        else:
            out.append(text[i]); i += 1
    return ''.join(out)
design = _sanitize(design)
def _scoped_bodies(text):
    bodies = []
    for match in re.finditer(r"\b(?:enum|extension)\s+MessiDesign\b[^{]*\{",
                             text):
        depth, index = 0, match.end() - 1
        while index < len(text):
            if text[index] == "{":
                depth += 1
            elif text[index] == "}":
                depth -= 1
                if depth == 0:
                    bodies.append(text[match.end():index])
                    break
            index += 1
        else:
            raise AssertionError("unbalanced MessiDesign body")
    return bodies
_scopes = _scoped_bodies(design)
assert len(_scopes) >= 2, "MessiDesign enum/extension vanished"
_color_def = re.compile(
    r"\b(?:public\s+|private\s+|internal\s+|fileprivate\s+)?"
    r"static\s+(?:let|var)\s+(\w+)\s*(?::\s*Color\s*)?=\s*"
    r"Color\(\s*red:\s*(-?[\d.]+)\s*,\s*green:\s*(-?[\d.]+)\s*,"
    r"\s*blue:\s*(-?[\d.]+)\s*\)")
colors = {}
for _scope in _scopes:
    for _match in _color_def.finditer(_scope):
        _name = _match.group(1)
        assert _name not in colors, f"duplicate palette definition: {_name}"
        _rest = _scope[_match.end():].lstrip()
        assert not _rest.startswith("."), \
            f"modifier after Color(...) for {_name}"
        _values = tuple(map(float, _match.groups()[1:]))
        assert all(0 <= value <= 1 for value in _values), \
            f"palette component outside [0, 1]: {_name} {_values}"
        colors[_name] = _values
assert set(colors) == {
    "canvas", "panel", "accent", "nr", "lte", "warning", "danger",
    "selectedDeep", "selectedTeal", "violet", "orange", "pink",
    "blue", "tile"}, f"palette set changed: {sorted(colors)}"
colors["white"] = (1, 1, 1)
colors["black"] = (0, 0, 0)

def luminance(color):
    def linearize(value):
        if value <= 0.04045:
            return value / 12.92
        return ((value + 0.055) / 1.055) ** 2.4
    return sum(weight * linearize(value) for weight, value in zip((0.2126, 0.7152, 0.0722), color))

for foreground, background in [
    ("white", "panel"), ("accent", "panel"), ("nr", "panel"),
    ("lte", "panel"), ("warning", "panel"), ("danger", "panel"),
    ("canvas", "nr"), ("black", "accent"), ("black", "lte"),
    ("white", "selectedDeep"), ("white", "selectedTeal"),
    ("black", "warning"), ("black", "danger"),
    ("violet", "panel"), ("orange", "panel"), ("pink", "panel"),
    ("blue", "panel"), ("white", "tile"), ("accent", "tile"),
]:
    lower, upper = sorted((luminance(colors[foreground]), luminance(colors[background])))
    ratio = (upper + 0.05) / (lower + 0.05)
    assert ratio >= 4.5, (foreground, background, ratio)
    print(f"{foreground} on {background}: {ratio:.2f}:1")

import re as _re_dt
# Deployment target parsed from the pbx with quoting: a quoted
# "17.0" or a target-level override above the project level
# must not slip past an unquoted-only regex. Every occurrence
# of the key must parse, and every value must be exactly 16.0.
_target_occurrences = _re_dt.findall(r"IPHONEOS_DEPLOYMENT_TARGET\s*=", project)
_target_values = _re_dt.findall(
    r'IPHONEOS_DEPLOYMENT_TARGET\s*=\s*"?([0-9]+(?:\.[0-9]+)*)"?\s*;',
    project)
assert len(_target_values) == len(_target_occurrences) >= 2, \
    "unparsed IPHONEOS_DEPLOYMENT_TARGET occurrence"
assert set(_target_values) == {"16.0"}, _target_values
assert "XCRemoteSwiftPackageReference" not in project
# Exactly one balanced #if DEBUG / #endif pair wrapping the
# whole preview file: no code outside it, no inner #endif
# closing it early, no #else branch compiling in release.
_preview_lines = [line.strip() for line in previews.splitlines()
                  if line.strip()]
_directives = [line for line in _preview_lines if line.startswith("#")]
assert _directives == ["#if DEBUG", "#endif"], _directives
assert _preview_lines[0] == "#if DEBUG" and _preview_lines[-1] == "#endif"
assert all(word not in previews for word in ("RouterStore", "RouterAPI", "URLSession", "Keychain", "UserDefaults"))
for name in ("MessiDesign.swift", "UIToolkitPreviews.swift"):
    assert _re_dt.search(r'path = "?' + _re_dt.escape(name) + r'"?;', project), name
print("PASS: fixed palette contrast, iOS 16, preview isolation and project references")

# --- Hardening: color inventory, previews, packages, target ---
# A color defined through another constructor (Color.white,
# Color(.sRGB,...), Color("asset"), UIColor, a hex helper) never
# entered the palette set above. Inventory every static
# definition in the MessiDesign scopes and every Color form.
_static_defs = []
for _scope in _scopes:
    for _match in re.finditer(
            r"\bstatic\s+(?:let|var)\s+(\w+)([^\n]*)", _scope):
        _static_defs.append((_match.group(1), _match.group(2).strip()))
assert [name for name, _ in _static_defs] == [
    'canvas', 'panel', 'accent', 'nr', 'lte', 'warning', 'danger',
    'cardPadding', 'cardRadius', 'cardBorder', 'selectedDeep',
    'selectedTeal', 'selectedGradient', 'home', 'cells', 'settings',
    'bands', 'signal', 'router', 'antenna', 'violet', 'orange',
    'pink', 'blue', 'tile'], [name for name, _ in _static_defs]
_rhs = dict(_static_defs)
# The one non-palette static color is pinned exactly; it is a
# decorative border, not a text/background contrast pair.
assert _rhs['cardBorder'] == '= Color.white.opacity(0.24)', _rhs['cardBorder']
assert _rhs['cardPadding'] == ': CGFloat = 16'
assert _rhs['cardRadius'] == ': CGFloat = 22'
assert _rhs['selectedGradient'] == ': LinearGradient {'
_scope_text = ''.join(_scopes)
assert 'UIColor' not in _scope_text
assert len(re.findall(r"\bColor\(", _scope_text)) == 14, \
    'Color(...) constructor outside the palette'
assert sorted(re.findall(r"\bColor\.(\w+)", _scope_text)) == [
    'white'], \
    sorted(re.findall(r"\bColor\.(\w+)", _scope_text))
# Exactly one preview file: a second *Preview*.swift, #Preview
# macro, or PreviewProvider elsewhere would compile preview code
# (and its fixtures) outside the DEBUG isolation above.
_preview_files = [p.name for p in (root / "ZTEControl").glob("*.swift")
                  if 'Preview' in p.name]
assert _preview_files == ['UIToolkitPreviews.swift'], _preview_files
for _swift_path in sorted((root / "ZTEControl").glob("*.swift")):
    _text = _sanitize(_swift_path.read_text(encoding='utf-8'))
    if _swift_path.name == 'UIToolkitPreviews.swift':
        assert _text.count('PreviewProvider') == 1
    else:
        assert 'PreviewProvider' not in _text, _swift_path.name
        assert '#Preview' not in _text, _swift_path.name
# No package references of any kind, local or remote.
for _package_marker in ('XCRemoteSwiftPackageReference',
                        'XCLocalSwiftPackageReference',
                        'packageReferences', 'packageProductDependencies',
                        'XCSwiftPackageProductDependency'):
    assert _package_marker not in project, _package_marker
assert not list(root.glob('Package.swift'))
assert not list((root / "ZTEControl").rglob('Package.swift'))
# Conditional deployment-target keys (IPHONEOS_DEPLOYMENT_
# TARGET[sdk=...]) escape the plain-key regex above; forbid the
# conditional form and pin the occurrence count.
assert not re.search(r"IPHONEOS_DEPLOYMENT_TARGET\s*\[", project)
assert len(_target_occurrences) == 2, _target_occurrences
print("PASS: color inventory, single preview file, no packages, "
      "unconditional deployment target")
