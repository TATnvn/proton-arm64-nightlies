#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 2 ]] || {
    echo 'usage: verify-giuliac-ntsync-runtime.sh <wine-source> <output-dir>' >&2
    exit 2
}

wine_source=$1
output_dir=$2
expected_wine=79604fd6795ba6c774c4a3cc2044cab8fb22772e
expected_target=/data/data/com.winnative.cmod/files/imagefs/opt/proton-11-arm64ec
header=$wine_source/include/wine/ntsync.h
wineserver=$output_dir/bin/wineserver

[[ "$(git -C "$wine_source" rev-parse HEAD)" == "$expected_wine" ]]
test -s "$header"
test -s "$wineserver"
[[ "$(sha256sum "$header" | cut -d' ' -f1)" == \
    459c56f684296ee6eaa04ede00b98185abb2369857820393d420f871b7bd8edc ]]

strings "$wineserver" | grep -qxF '/dev/ntsync'
strings "$wineserver" | grep -qxF 'WINENTSYNC'
strings "$wineserver" | grep -qxF 'wineserver: NTSync up and running!'
grep -RaqF "$expected_target" "$output_dir/bin" "$output_dir/lib"

if grep -RaiEq 'gpu_device|ntsync_fix_perms_worker|__vfs_setxattr_noperm' \
    "$wine_source/server" "$wine_source/dlls/ntdll"; then
    echo 'ERROR: forbidden NTSync permission-bypass content found' >&2
    exit 1
fi

echo 'giuliac NTSync runtime verification passed'
