"""Check the fixed palette pairs and preview source isolation."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
design = (root / "ZTEControl/MessiDesign.swift").read_text()
project = (root / "ZTEControl.xcodeproj/project.pbxproj").read_text()
previews = (root / "ZTEControl/UIToolkitPreviews.swift").read_text()
# Palette extraction is scoped to enum MessiDesign and its
# extensions only: a same-named Color elsewhere in the file is
# not the design token, a second definition inside the scope
# must not shadow the first, a modifier after Color(...)
# (e.g. .opacity) changes the rendered color, and components
# outside [0, 1] are not the sRGB values contrast assumes.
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
