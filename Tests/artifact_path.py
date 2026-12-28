"""Print the project-relative unsigned review artifact path, without building."""
import plistlib
import re
from pathlib import Path


def artifact_path():
    project = Path(__file__).resolve().parents[1]
    metadata = plistlib.loads((project/'ZTEControl/Info.plist').read_bytes())
    version = metadata['CFBundleShortVersionString']
    build = metadata['CFBundleVersion']
    if not re.fullmatch(r'[0-9]+(?:\.[0-9]+){2}', version) or not re.fullmatch(r'[0-9]+', build):
        raise ValueError('Invalid release version or build number in Info.plist')
    return f'build/zte-Messi-{version}-build{build}-review.ipa'


if __name__ == '__main__':
    print(artifact_path())
