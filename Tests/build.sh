#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then echo "Unknown option" >&2; exit 2; fi
case "${1:-}" in
    --artifact-path) exec python3 Tests/artifact_path.py ;;
    --static-only|--verify-only|"")
        python3 -c "import pathlib; [compile(p.read_text(),str(p),'exec') for p in sorted(pathlib.Path('Tests').glob('*.py'))]"
        python3 -c "import pathlib,re; listed=pathlib.Path('Tests/build.sh').read_text(); missing=[p.name for p in pathlib.Path('Tests').glob('verify_*.py') if not re.search(r'^\\s*python3 Tests/'+re.escape(p.name)+r'(\\s|$)',listed,re.M)]; assert not missing, f'verify scripts not run by build.sh: {missing}'"
        python3 -c "import pathlib; listed=pathlib.Path('Tests/build.sh').read_text(); missing=[str(p) for p in pathlib.Path('Tests').glob('*Checks.swift') if str(p) not in listed]; assert not missing, f'check files not compiled by build.sh: {missing}'; ui=sorted(p.name for p in pathlib.Path('UITests').glob('*.swift')); assert ui==['RouterUITests.swift'], f'UI test files changed: {ui}'; nested=[str(p) for p in pathlib.Path('ZTEControl').rglob('*.swift') if p.parent!=pathlib.Path('ZTEControl')]; assert not nested, f'nested app sources escape gates: {nested}'"
        python3 Tests/verify_quality_tools.py
        python3 Tests/verify_project.py
        python3 Tests/verify_review.py
        python3 Tests/verify_ui_toolkit.py
        python3 Tests/verify_advanced.py
        python3 Tests/verify_snapshots.py
        node Tests/diagnostic_mock_test.cjs
        if [[ ${1:-} == --static-only ]]; then echo "NOT TYPECHECKED: static gates only; Swift compilation not run."; exit 0; fi
        ;;
    --after-static) echo "WARNING: --after-static SKIPS the static gates (verify_*.py and diagnostic mock); only use it after the workflow's Linux static checks have succeeded." >&2 ;; # Only used after the workflow's Linux checks succeed.
    *) echo "Unknown option" >&2; exit 2 ;;
esac
checks="$(mktemp -d)/router-protocol-checks"
swiftc -swift-version 5 -parse-as-library ZTEControl/DashboardEvidence.swift ZTEControl/Measurements.swift ZTEControl/AdvancedModels.swift ZTEControl/NetworkProbe.swift ZTEControl/GamingModels.swift ZTEControl/GamingEngine.swift ZTEControl/RouterAPI.swift ZTEControl/Profiles.swift Tests/ProtocolChecks.swift Tests/TransportChecks.swift Tests/AdvancedChecks.swift -o "$checks"
"$checks"
if [[ ${1:-} == --verify-only ]]; then exit 0; fi
xcodebuild -quiet -project ZTEControl.xcodeproj -scheme ZTEControl -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
ipa="$(python3 Tests/artifact_path.py)"
stage="$(mktemp -d build/review.XXXXXXXX)"
mkdir "$stage/Payload"
cp -R build/Build/Products/Release-iphoneos/ZTEControl.app "$stage/Payload/"
(cd "$stage" && zip -qr "${ipa##*/}" Payload)
python3 Tests/verify_ipa.py "$stage/${ipa##*/}"
mv "$stage/${ipa##*/}" "$ipa"
if [[ -n ${GITHUB_OUTPUT:-} ]]; then printf 'ipa=%s\n' "$ipa" >> "$GITHUB_OUTPUT"; fi
