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
expected_uapi=006437ee52a3e04f921df77081eb5c21c44c71f598b10ac534c6ef9e78296262
ntdll_header=$wine_source/dlls/ntdll/unix/ntsync_tmp.h
server_header=$wine_source/server/ntsync_tmp.h
wineserver=$output_dir/bin/wineserver

[[ "$(git -C "$wine_source" rev-parse HEAD)" == "$expected_wine" ]]
test -s "$wineserver"
for header in "$ntdll_header" "$server_header"; do
    test -s "$header"
    [[ "$(sha256sum "$header" | cut -d' ' -f1)" == "$expected_uapi" ]]
done
cmp "$ntdll_header" "$server_header"

strings "$wineserver" | grep -qxF '/dev/ntsync'
strings "$wineserver" | grep -qxF 'PROTON_NO_NTSYNC'
strings "$wineserver" | grep -qxF 'ntsync: up and running.'
grep -RaqF "$expected_target" "$output_dir/bin" "$output_dir/lib"

if grep -RaiEq 'gpu_device|ntsync_fix_perms_worker|__vfs_setxattr_noperm' \
    "$wine_source/server" "$wine_source/dlls/ntdll"; then
    echo 'ERROR: forbidden NTSync permission-bypass content found' >&2
    exit 1
fi

echo 'giuliac NTSync runtime verification passed'
