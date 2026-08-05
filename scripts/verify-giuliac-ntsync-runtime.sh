#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 2 ]] || {
    echo 'usage: verify-giuliac-ntsync-runtime.sh <wine-source> <output-dir>' >&2
    exit 2
}

wine_source=$1
output_dir=$2
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lock_file=${GIULIAC_BUILD_LOCK:-$script_dir/../GIULIAC_NTSYNC_BUILD.lock}
test -f "$lock_file"
source "$lock_file"
expected_wine=$VALVE_WINE_SHA
expected_target=/data/data/$TARGET_APP_ID/files/imagefs/opt/proton-$TARGET_PROFILE_VERSION
expected_uapi=$NTSYNC_UAPI_SHA256
ntdll_header=$wine_source/dlls/ntdll/unix/ntsync_tmp.h
server_header=$wine_source/server/ntsync_tmp.h
wineserver=$output_dir/bin/wineserver
prefix_pack=$output_dir/prefixPack.txz

[[ "$(git -C "$wine_source" rev-parse HEAD)" == "$expected_wine" ]]
for required_dir in bin lib share; do
    test -d "$output_dir/$required_dir"
done
test -s "$wineserver"
test -s "$prefix_pack"
for header in "$ntdll_header" "$server_header"; do
    test -s "$header"
    header_sha=$(sha256sum "$header")
    header_sha=${header_sha%% *}
    [[ "$header_sha" == "$expected_uapi" ]]
done
cmp "$ntdll_header" "$server_header"

strings_file=$(mktemp "$output_dir/.giuliac-wineserver-strings.XXXXXX")
trap 'rm -f "$strings_file"' EXIT
strings "$wineserver" > "$strings_file"
grep -qxF '/dev/ntsync' "$strings_file"
grep -qxF 'PROTON_NO_NTSYNC' "$strings_file"
grep -qxF 'ntsync: up and running.' "$strings_file"
grep -RaqF "$expected_target" "$output_dir/bin" "$output_dir/lib"
bash "$script_dir/rebase-giuliac-prefix-pack.sh" --verify "$prefix_pack"

if grep -RaiqF 'com.winlator.cmod' \
    "$output_dir/bin" "$output_dir/lib" "$output_dir/share"; then
    echo 'ERROR: stale CMOD app id found in packaged runtime' >&2
    exit 1
fi

if grep -RaiEq 'gpu_device|ntsync_fix_perms_worker|__vfs_setxattr_noperm' \
    "$wine_source/server" "$wine_source/dlls/ntdll"; then
    echo 'ERROR: forbidden NTSync permission-bypass content found' >&2
    exit 1
fi

echo 'giuliac NTSync runtime verification passed'
