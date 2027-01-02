#!/bin/bash
set -euo pipefail
if [[ -n ${PYTHONOPTIMIZE:-} && ${PYTHONOPTIMIZE} != 0 ]]; then echo "PYTHONOPTIMIZE must not be set: it strips the verify gates' asserts" >&2; exit 2; fi
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then echo "Unknown option" >&2; exit 2; fi
case "${1:-}" in
    --artifact-path) exec python3 Tests/artifact_path.py ;;
    --static-only|--verify-only|"")
        python3 -c "import pathlib; [compile(p.read_text(),str(p),'exec') for p in sorted(pathlib.Path('Tests').glob('*.py'))]"
        python3 -c "import pathlib,re; listed=pathlib.Path('Tests/build.sh').read_text(); missing=[p.name for p in pathlib.Path('Tests').glob('verify_*.py') if not re.search(r'^\\s*python3 Tests/'+re.escape(p.name)+r'(\\s|$)',listed,re.M)]; assert not missing, f'verify scripts not run by build.sh: {missing}'"
        python3 -c "import pathlib,re; lines=pathlib.Path('Tests/build.sh').read_text().splitlines(); swiftc=[l for l in lines if l.startswith('swiftc ')]; assert len(swiftc)==1, f'swiftc lines: {len(swiftc)}'; tokens=swiftc[0].split(); checks=sorted(str(p) for p in pathlib.Path('Tests').glob('*Checks.swift')); ui_only={'AdvancedView.swift','DashboardView.swift','GamingViews.swift','MessiDesign.swift','RadioViews.swift','UIToolkitPreviews.swift','ZTEControlApp.swift'}; app=sorted('ZTEControl/'+p.name for p in pathlib.Path('ZTEControl').glob('*.swift') if p.name not in ui_only); missing=[f for f in checks+app if tokens.count(f)!=1]; assert not missing, f'files not compiled exactly once by the swiftc line: {missing}'; named=[t for t in tokens if t.endswith('.swift')]; assert sorted(named)==sorted(checks+app), f'swiftc line names unexpected sources: {sorted(set(named)^set(checks+app))}'; ui=sorted(p.name for p in pathlib.Path('UITests').glob('*.swift')); assert ui==['RouterUITests.swift'], f'UI test files changed: {ui}'; nested=[str(p) for p in pathlib.Path('ZTEControl').rglob('*.swift') if p.parent!=pathlib.Path('ZTEControl')]; assert not nested, f'nested app sources escape gates: {nested}'"
        python3 -c "import pathlib,re; lines=pathlib.Path('Tests/build.sh').read_text().splitlines(); expected=['        python3 Tests/verify_'+n+'.py' for n in ('quality_tools','project','review','ui_toolkit','advanced','snapshots')]; starts=[i for i,l in enumerate(lines) if l==expected[0]]; assert len(starts)==1 and lines[starts[0]:starts[0]+len(expected)]==expected, 'verify-lines-whitelist: static verify lines are not the exact whitelist block (||, &, or edits)'; assert 'verify-lines-whitelist' in lines[starts[0]-1] and lines[starts[0]+len(expected)]=='        node Tests/diagnostic_mock_test.cjs', 'verify-lines-whitelist: verify block is conditionally wrapped or moved'; ipa='python3 Tests/verify_ipa.py \"\$stage/\${ipa##*/}\"'; assert lines.count(ipa)==1, 'verify-lines-whitelist: verify_ipa line is not exact'; j=lines.index(ipa); assert lines[j-1]=='(cd \"\$stage\" && zip -qr \"\${ipa##*/}\" Payload)' and lines[j+1]=='mv \"\$stage/\${ipa##*/}\" \"\$ipa\"', 'verify-lines-whitelist: verify_ipa is conditionally wrapped or moved'; stray=[l for l in lines if re.search(r'python3\s+Tests/verify_\w+\.py',l) and l not in expected and l!=ipa and 'verify-lines-whitelist' not in l]; assert not stray, f'verify-lines-whitelist: stray verify lines: {stray}'"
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
