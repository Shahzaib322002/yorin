#!/bin/bash
# Builds the release IPAs (unsigned; SideStore re-signs on install) from this one commit:
#
#   apps/ios/scripts/build-ipas.sh                 # both
#   apps/ios/scripts/build-ipas.sh Yorin           # one or more schemes
#
# Yorin -> Yorin.ipa, YorinFriends -> Yorin-Friends.ipa, each with the copy SideStore installs
# from a URL, named after the bundle ID (app.yorin.ios.ipa, app.yorin.ios.friends.ipa),
# into build-out/ios/ at the repo root (OUT= to override). Every file there goes into one release.
# Derived data is /tmp/dd-release-<scheme> (DD_PREFIX= to override). Yorin.ipa then has to pass
# scripts/leak-guard.sh. The torrent library (TorrentCore, Rust) is built first, device slice only
# (scripts/build-torrent-core.sh; needs cargo and the aarch64-apple-ios target).
#
# Every scheme links the extension runtime's VM (Extensions on this iPhone, beta; tools/ios-runtime/): the settings from
# tools/ios-runtime/dev-build-settings.sh device --release, libraries from $YORIN_IOS_RUNTIME_DIR (tools/ios-runtime/
# fetch.sh). java.home and the host jars are not in the IPA: the app downloads them (signed with the release key, whose
# public half is in project.yml). Without the libraries the build fails, so a release can't silently lose the feature;
# YORIN_IOS_RUNTIME=off builds without.
set -euo pipefail

ios="$(cd "$(dirname "$0")/.." && pwd)"
out="${OUT:-$ios/../../build-out/ios}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
schemes=("$@")
[ ${#schemes[@]} -gt 0 ] || schemes=(YorinFriends Yorin)

"$ios/scripts/build-torrent-core.sh" ios

runtime=()
if [ "${YORIN_IOS_RUNTIME:-on}" != off ]; then
  while IFS= read -r line; do
    [ -z "$line" ] || runtime+=("$line")
  done < <("$ios/../../tools/ios-runtime/dev-build-settings.sh" device --release)
  if [ ${#runtime[@]} -eq 0 ]; then
    echo "extension runtime missing: run tools/ios-runtime/fetch.sh device (or YORIN_IOS_RUNTIME=off to build without it)" >&2
    exit 1
  fi
fi

cd "$ios"
xcodegen=$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)
"$xcodegen" generate --quiet

for scheme in "${schemes[@]}"; do
  overrides=()
  case "$scheme" in
    Yorin) asset=Yorin.ipa product=Yorin.app bundle=app.yorin.ios ;;
    YorinFriends) asset=Yorin-Friends.ipa product=YorinFriends.app bundle=app.yorin.ios.friends ;;
    YorinNightly)
      : "${YORIN_NIGHTLY_VERSION:?set YORIN_NIGHTLY_VERSION (marketing version)}"
      : "${YORIN_NIGHTLY_BUILD:?set YORIN_NIGHTLY_BUILD (build number, yyMMddNN)}"
      : "${YORIN_NIGHTLY_LABEL:?set YORIN_NIGHTLY_LABEL (full nightly version)}"
      asset=YorinNightly.ipa product=YorinNightly.app bundle=app.yorin.ios.nightly
      overrides=("MARKETING_VERSION=$YORIN_NIGHTLY_VERSION" "CURRENT_PROJECT_VERSION=$YORIN_NIGHTLY_BUILD"
        "YORIN_NIGHTLY_LABEL=$YORIN_NIGHTLY_LABEL") ;;
    *) echo "unknown scheme $scheme" >&2; exit 2 ;;
  esac
  dd="${DD_PREFIX:-/tmp/dd-release}-$scheme"
  echo "== $scheme -> $asset, $bundle.ipa"
  xcodebuild -project Tachiyomi.xcodeproj -scheme "$scheme" -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$dd" \
    CODE_SIGNING_ALLOWED=NO ${runtime[@]+"${runtime[@]}"} ${overrides[@]+"${overrides[@]}"} build -quiet
  stage="$(mktemp -d)"
  mkdir -p "$stage/Payload"
  cp -R "$dd/Build/Products/Release-iphoneos/$product" "$stage/Payload/"
  rm -f "$out/$asset" "$out/$bundle.ipa"
  (cd "$stage" && zip -qry "$out/$asset" Payload)
  rm -rf "$stage"
  cp "$out/$asset" "$out/$bundle.ipa"
  if [ "$scheme" = Yorin ] || [ "$scheme" = YorinNightly ]; then
    scripts/leak-guard.sh "$out/$asset"
  fi
done
ls -l "$out"
