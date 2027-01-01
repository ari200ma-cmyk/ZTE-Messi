#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    --artifact-path) exec python3 Tests/artifact_path.py ;;
    --static-only|--verify-only|"")
        python3 -c "import pathlib; [compile(p.read_text(),str(p),'exec') for p in sorted(pathlib.Path('Tests').glob('*.py'))]"
        python3 -c "import pathlib; listed=pathlib.Path('Tests/build.sh').read_text(); missing=[p.name for p in pathlib.Path('Tests').glob('verify_*.py') if p.name not in listed]; assert not missing, f'verify scripts not run by build.sh: {missing}'"
        python3 Tests/verify_quality_tools.py
        python3 Tests/verify_project.py
        python3 Tests/verify_review.py
        python3 Tests/verify_ui_toolkit.py
        python3 Tests/verify_advanced.py
        node Tests/diagnostic_mock_test.cjs
        if [[ ${1:-} == --static-only ]]; then echo "NOT TYPECHECKED: static gates only; Swift compilation not run."; exit 0; fi
        ;;
    --after-static) ;; # Only used after the workflow's Linux checks succeed.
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
