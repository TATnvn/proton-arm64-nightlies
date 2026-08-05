#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 1 ]] || {
    echo 'usage: verify-giuliac-native-ntsync-source.sh <wine-source>' >&2
    exit 2
}

wine_source=$1
expected_wine=79604fd6795ba6c774c4a3cc2044cab8fb22772e
expected_uapi=006437ee52a3e04f921df77081eb5c21c44c71f598b10ac534c6ef9e78296262
ntdll_header=$wine_source/dlls/ntdll/unix/ntsync_tmp.h
server_header=$wine_source/server/ntsync_tmp.h
ntdll_sync=$wine_source/dlls/ntdll/unix/sync.c
server_sync=$wine_source/server/inproc_sync.c

[[ "$(git -C "$wine_source" rev-parse HEAD)" == "$expected_wine" ]]
for header in "$ntdll_header" "$server_header"; do
    test -s "$header"
    [[ "$(sha256sum "$header" | cut -d' ' -f1)" == "$expected_uapi" ]]
done
cmp "$ntdll_header" "$server_header"

grep -qF 'open( "/dev/ntsync", O_CLOEXEC | O_RDONLY )' "$server_sync"
grep -qF 'getenv( "PROTON_NO_NTSYNC" )' "$server_sync"
grep -qF 'fprintf( stderr, "ntsync: up and running.\n" )' "$server_sync"
grep -qF 'inproc_wait( count, handles, type, alertable, timeout )' "$ntdll_sync"

for ioctl_name in \
    NTSYNC_IOC_CREATE_SEM NTSYNC_IOC_SEM_RELEASE \
    NTSYNC_IOC_WAIT_ANY NTSYNC_IOC_WAIT_ALL \
    NTSYNC_IOC_CREATE_MUTEX NTSYNC_IOC_MUTEX_UNLOCK NTSYNC_IOC_MUTEX_KILL \
    NTSYNC_IOC_CREATE_EVENT NTSYNC_IOC_EVENT_SET NTSYNC_IOC_EVENT_RESET \
    NTSYNC_IOC_EVENT_PULSE NTSYNC_IOC_SEM_READ NTSYNC_IOC_MUTEX_READ \
    NTSYNC_IOC_EVENT_READ; do
    grep -RqF "$ioctl_name" "$server_sync" "$ntdll_sync"
done

for build_script in \
    "$wine_source/build-scripts/build-step-arm64ec.sh" \
    "$wine_source/build-scripts/build-step-x86_64.sh"; do
    test -s "$build_script"
    if grep -Eq '016[2-6].*ntsync|0172-ntdll-ntsync' "$build_script"; then
        echo "ERROR: obsolete NTSync backport is still injected in $build_script" >&2
        exit 1
    fi
done

if grep -RaiEq 'gpu_device|ntsync_fix_perms_worker|__vfs_setxattr_noperm' \
    "$wine_source/server" "$wine_source/dlls/ntdll"; then
    echo 'ERROR: forbidden NTSync permission-bypass content found' >&2
    exit 1
fi

echo 'giuliac native Wine NTSync source verification passed'
