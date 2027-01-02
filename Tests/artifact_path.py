"""Print the project-relative unsigned review artifact path, without building."""
if not __debug__:
    raise SystemExit('artifact_path must not run under PYTHONOPTIMIZE/-O')
import plistlib
import re
from pathlib import Path


def artifact_path():
    project = Path(__file__).resolve().parents[1]
    raw = (project/'ZTEControl/Info.plist').read_bytes()
    # plistlib silently keeps the last of duplicate keys; a second
    # CFBundleVersion would make the artifact name ambiguous.
    keys = re.findall(rb'<key>([^<]+)</key>', raw)
    if len(keys) != len(set(keys)):
        raise ValueError('Duplicate keys in Info.plist')
    metadata = plistlib.loads(raw)
    version = metadata['CFBundleShortVersionString']
    build = metadata['CFBundleVersion']
    # No leading zeros and no build 0: "0.08.8"/"033" would name a
    # different artifact than the version the app reports.
    component = r'(?:0|[1-9][0-9]*)'
    if not isinstance(version, str) or not isinstance(build, str) \
            or not re.fullmatch(component + r'(?:\.' + component + r'){2}', version) \
            or not re.fullmatch(r'[1-9][0-9]*', build):
        raise ValueError('Invalid release version or build number in Info.plist')
    return f'build/zte-Messi-{version}-build{build}-review.ipa'


if __name__ == '__main__':
    print(artifact_path())
