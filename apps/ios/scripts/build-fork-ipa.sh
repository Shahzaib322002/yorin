#!/bin/bash
# Fork build #27+: mirror upstream's original IPA build (apps/ios/scripts/build-ipas.sh
# Yorin) so the extension runtime VM is fetched and linked, then stage the IPA where
# the workflow/Codemagic artifact paths expect it. Run from apps/ios.
set -euo pipefail
ios="$(pwd)"
root="$(cd "$ios/../.." && pwd)"
chmod +x "$root/tools/ios-runtime/"*.sh scripts/*.sh 2>/dev/null || true
bash "$root/tools/ios-runtime/fetch.sh" device
mkdir -p artifacts build
OUT="$ios/build/build-out" bash scripts/build-ipas.sh Yorin 2>&1 | tee build/xcodebuild.log
cp "$ios/build/build-out/Yorin.ipa" artifacts/Yorin-unsigned.ipa
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ios/build/build-out/Yorin.ipa" 2>/dev/null || echo "0.22.31")
{
  echo "Yorin version: 0.22.31"
  echo "Bundle: app.yorin.ios"
  echo "Source commit: ${GITHUB_SHA:-${CM_COMMIT:-unknown}}"
  echo "Includes: upstream original IPA build (extension runtime linked) + fork features (bulk downloader, quality picker, 20 simultaneous, Real-Debrid/TorBox, HLS remux, per-catalog search+sort, local videos)."
} > artifacts/build-info.txt
ls -l artifacts/Yorin-unsigned.ipa
