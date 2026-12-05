#!/bin/zsh
# Builds the release APKs (R8, signed with ~/.android/debug.keystore as before), each build as an arm64 and an
# armeabi-v7a APK, into the monorepo's build-out/android/ (or $YORIN_APK_OUT); see RELEASING-SHIORI.md.
#   scripts/build-shiori.sh [all|friends|plain]
# One Gradle run at a time; never stops the Gradle daemon (other builds share it). Gradle also builds the torrent
# engine (torrent-core, Rust) for both ABIs: it needs the Rust Android targets and the NDK (README, "Building the engine").
set -euo pipefail
flavor=${1:-all}
case $flavor in all|friends|plain) ;; *) echo "usage: $0 [all|friends|plain]" >&2; exit 2 ;; esac
here=${0:A:h}   # resolve before cd: $0 may be relative
cd "$here/.."
out_dir=${YORIN_APK_OUT:-$here/../../../build-out/android}
out_dir=${out_dir:A}
export JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 21)} ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
mkdir -p $out_dir
log=$out_dir/build-shiori.log
apks=app/build/outputs/apk/release
[[ -f account.local.properties ]] || echo "warning: no apps/android/account.local.properties: the Yorin account feature is hidden in these APKs"

aapt2s=($ANDROID_HOME/build-tools/*/aapt2(Nn))
aapt2=${aapt2s[-1]:-}

# $1 = shiori.social, $2 = asset prefix, $3 = expected applicationId
build() {
  rm -f $apks/app-*-release.apk(N)
  ./gradlew -q -Pshiori.social=$1 :app:assembleRelease > $log 2>&1 || { echo "$2 FAILED"; tail -20 $log; exit 1; }
  for abi in arm64 armeabi-v7a; do
    src=$apks/app-${abi/arm64/arm64-v8a}-release.apk
    cp $src $out_dir/$2-$abi.apk
    # The plain build must never go out under the Friends ID or the reverse (the updaters pick by asset name).
    if [[ -n $aapt2 ]]; then
      id=$($aapt2 dump packagename $out_dir/$2-$abi.apk)
      [[ $id == $3 ]] || { echo "$2-$abi.apk has applicationId $id, expected $3"; exit 1; }
    fi
  done
  echo "$2 ok ($3)"
}

[[ $flavor == plain ]] || build true Yorin-Friends app.yorin.friends
[[ $flavor == friends ]] || build false Yorin app.yorin
[[ -n $aapt2 ]] || echo "warning: aapt2 not found, applicationIds not checked"
ls -1 $out_dir/*.apk
