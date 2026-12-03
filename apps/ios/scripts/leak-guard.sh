#!/bin/bash
# Fails if the plain Yorin build (target Yorin) carries any social code or config.
#
#   scripts/leak-guard.sh path/to/Yorin.app       # or a .ipa
#
# Checks the built bundle for the League's Supabase host and tables, social type names, the Friends Info.plist keys and
# the Cards pack, checks its update asset and legacy name, and checks that Config/Friends-Info.plist
# is still App/Info.plist plus the Friends keys. Exit 0 when clean.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:?usage: leak-guard.sh path/to/Yorin.app|Yorin.ipa}"
failures=0
fail() {
  echo "LEAK: $*" >&2
  failures=$((failures + 1))
}

work=""
cleanup() { if [ -n "$work" ]; then rm -rf "$work"; fi; }
trap cleanup EXIT
if [[ "$target" == *.ipa ]]; then
  work="$(mktemp -d)"
  unzip -q "$target" -d "$work"
  target="$(ls -d "$work"/Payload/*.app | head -1)"
fi
[ -d "$target" ] || { echo "not an .app: $target" >&2; exit 2; }
plist="$target/Info.plist"

# 1. Info.plist: the plain build's identity, no Friends keys.
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || true; }
[ "$(value ShioriUpdateAsset)" = "Yorin.ipa" ] || fail "ShioriUpdateAsset is '$(value ShioriUpdateAsset)', want Yorin.ipa"
[ "$(value CFBundleIdentifier)" = "app.yorin.ios" ] || fail "CFBundleIdentifier is '$(value CFBundleIdentifier)', want app.yorin.ios"
[ "$(value ShioriLegacyName)" = "Shiori" ] || fail "ShioriLegacyName is '$(value ShioriLegacyName)', want Shiori"
[ "$(value CFBundleDisplayName)" = "Yorin" ] || fail "CFBundleDisplayName is '$(value CFBundleDisplayName)', want Yorin"
for key in FriendsSupabaseURL FriendsSupabaseKey UIAppFonts; do
  [ -z "$(value "$key")" ] || fail "Info.plist has $key"
done

# 2. Social resources.
for path in ShioriCards Inter-Medium.ttf; do
  if [ -e "$target/$path" ]; then fail "bundle contains $path"; fi
done

# 3. Hosts and symbols anywhere in the bundle (binary, frameworks, resources). The Yorin account backend
# (slbxukvxtlcyyhywrtjn.supabase.co, Config/Account.local.xcconfig) is in both builds and allowed; the Friends League's
# project (its ref, from Config/Friends.local.xcconfig), its keys and its tables are not.
# The League's project ref is read from this machine's git-ignored Friends.local.xcconfig, so it isn't in the repo.
league_ref="$(sed -nE 's#^FRIENDS_SUPABASE_URL *=.*/([a-z0-9]{20})\.supabase\.co.*#\1#p' \
  "$(dirname "$0")/../Config/Friends.local.xcconfig" 2>/dev/null | head -1 || true)"
patterns=(
  ${league_ref:+"$league_ref"}
  'FriendsSupabase' 'FRIENDS_SUPABASE'
  'feed_reactions' 'feed_comments' 'arena_races' 'profile_stats' 'player_feed' 'rest/v1/suggestions'
  'FriendsSocialFeatures' 'FriendsStore' 'FriendsClient' 'FriendsTransport'
  'ArenaView' 'ArenaSnapshot' 'LeagueMath'
  'CardStore' 'CardMakerSheet' 'CardClient'
  'SuggestionsStore' 'SuggestionsClient'
)
for pattern in "${patterns[@]}"; do
  hits="$(grep -rlai -- "$pattern" "$target" 2>/dev/null || true)"
  [ -z "$hits" ] || fail "'$pattern' in: $(echo "$hits" | sed "s#$target/##" | tr '\n' ' ')"
done

# Any other Supabase project in the plain build is a leak too.
other_hosts="$(grep -rhoai -- '[a-z0-9]\{20\}\.supabase\.co' "$target" 2>/dev/null | tr 'A-Z' 'a-z' | sort -u \
  | grep -v '^slbxukvxtlcyyhywrtjn\.supabase\.co$' || true)"
[ -z "$other_hosts" ] || fail "Supabase host(s) other than the Yorin account's: $(echo "$other_hosts" | tr '\n' ' ')"

# 4. Source: the Friends Info.plist is App/Info.plist plus the Friends keys, nothing else.
strip_friends() {
  plutil -convert json -o - "$1" | python3 -c '
import json, sys
d = json.load(sys.stdin)
for k in ("FriendsSupabaseURL", "FriendsSupabaseKey", "UIAppFonts"):
    d.pop(k, None)
print(json.dumps(d, sort_keys=True))'
}
if [ -f "$root/App/Info.plist" ] && [ -f "$root/Config/Friends-Info.plist" ]; then
  [ "$(strip_friends "$root/App/Info.plist")" = "$(strip_friends "$root/Config/Friends-Info.plist")" ] \
    || fail "Config/Friends-Info.plist drifted from App/Info.plist (beyond the Friends keys)"
fi

if [ "$failures" -gt 0 ]; then
  echo "leak guard: $failures problem(s) in $(basename "$target")" >&2
  exit 1
fi
echo "leak guard: $(basename "$target") is clean"
