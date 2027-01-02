"""Check the fixed palette pairs and preview source isolation."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
design = (root / "ZTEControl/MessiDesign.swift").read_text()
project = (root / "ZTEControl.xcodeproj/project.pbxproj").read_text()
previews = (root / "ZTEControl/UIToolkitPreviews.swift").read_text()
colors = {
    name: tuple(map(float, (red, green, blue)))
    for name, red, green, blue in re.findall(
        r"static let (\w+) = Color\(red: ([\d.]+), green: ([\d.]+), blue: ([\d.]+)\)", design
    )
}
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
assert set(_re_dt.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+)", project)) == {"16.0"}
assert "XCRemoteSwiftPackageReference" not in project
assert previews.startswith("#if DEBUG\n") and previews.rstrip().endswith("#endif")
assert all(word not in previews for word in ("RouterStore", "RouterAPI", "URLSession", "Keychain", "UserDefaults"))
for name in ("MessiDesign.swift", "UIToolkitPreviews.swift"):
    assert f"path = {name};" in project
print("PASS: fixed palette contrast, iOS 16, preview isolation and project references")
