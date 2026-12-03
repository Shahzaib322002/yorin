#!/bin/sh
# Sets CURRENT_PROJECT_VERSION (the build number releases are compared on) in project.yml, and
# MARKETING_VERSION too when a second argument is given. Keep the build in step with Android's versionCode.
#   scripts/bump-ios-build.sh 52            # build 52
#   scripts/bump-ios-build.sh 52 0.21.4     # build 52, version 0.21.4
set -eu

build="${1:-}"
version="${2:-}"
case "$build" in
    '' | *[!0-9]*)
        echo "usage: $0 <build> [marketing-version]" >&2
        exit 64
        ;;
esac

cd "$(dirname "$0")/.."
sed -i '' -E "s/^( *CURRENT_PROJECT_VERSION: ).*/\1$build/" project.yml
if [ -n "$version" ]; then
    sed -i '' -E "s/^( *MARKETING_VERSION: ).*/\1\"$version\"/" project.yml
fi
grep -E '^ *(CURRENT_PROJECT_VERSION|MARKETING_VERSION):' project.yml
xcodegen=$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)
if [ -x "$xcodegen" ]; then
    "$xcodegen" generate --quiet
fi
