#!/usr/bin/env bash
set -euo pipefail

mode=rebase
case $#:${1:-} in
    1:*)
        archive=$(realpath "$1")
        ;;
    2:--verify)
        mode=verify
        archive=$(realpath "$2")
        ;;
    *)
        echo 'usage: rebase-giuliac-prefix-pack.sh [--verify] <prefixPack.txz>' >&2
        exit 2
        ;;
esac

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lock_file=${GIULIAC_BUILD_LOCK:-$script_dir/../GIULIAC_NTSYNC_BUILD.lock}
test -f "$lock_file"
source "$lock_file"
expected_source_sha=$PREFIX_PACK_SOURCE_SHA256
expected_source_size=$PREFIX_PACK_SOURCE_SIZE
expected_rebased_sha=$PREFIX_PACK_REBASED_SHA256
expected_rebased_size=$PREFIX_PACK_REBASED_SIZE
source_date_epoch=$PREFIX_PACK_REBASE_SOURCE_DATE_EPOCH
old_app_id=com.winlator.cmod
target_app_id=$TARGET_APP_ID

audit_prefix() {
    local expected_app_id=$1
    local forbidden_app_id=$2
    local expected_z_target=$3
    local expected_e_target=$4

    python3 - "$archive" "$expected_app_id" "$forbidden_app_id" "$expected_z_target" "$expected_e_target" <<'PY'
import pathlib
import sys
import tarfile

archive = pathlib.Path(sys.argv[1])
expected_app_id = sys.argv[2].encode()
forbidden_app_id = sys.argv[3].encode()
expected_z_target = sys.argv[4]
expected_e_target = sys.argv[5]
expected_links = {
    ".wine/dosdevices/c:": "../drive_c",
    ".wine/dosdevices/d:": "/storage/emulated/0/Download",
    ".wine/dosdevices/e:": expected_e_target,
    ".wine/dosdevices/z:": expected_z_target,
}

with tarfile.open(archive, "r:xz") as tf:
    members = tf.getmembers()
    if len(members) != 576:
        raise SystemExit(f"unexpected prefix member count: {len(members)}")

    names = [member.name.rstrip("/") for member in members]
    if len(names) != len(set(names)):
        raise SystemExit("duplicate prefix archive member")

    links = {}
    app_id_count = 0
    forbidden_app_id_count = 0
    for member in members:
        path = pathlib.PurePosixPath(member.name)
        if path.is_absolute() or ".." in path.parts:
            raise SystemExit(f"unsafe prefix archive member: {member.name}")
        if not (member.isfile() or member.isdir() or member.issym()):
            raise SystemExit(f"unsupported prefix member type: {member.name}")
        if member.issym():
            links[member.name.rstrip("/")] = member.linkname
            app_id_count += member.linkname.encode().count(expected_app_id)
            forbidden_app_id_count += member.linkname.encode().count(forbidden_app_id)
        elif member.isfile():
            extracted = tf.extractfile(member)
            if extracted is None:
                raise SystemExit(f"failed to inspect prefix member: {member.name}")
            content = extracted.read()
            app_id_count += content.count(expected_app_id)
            forbidden_app_id_count += content.count(forbidden_app_id)

    if links != expected_links:
        raise SystemExit(f"unexpected prefix symlink set: {links!r}")
    for link_name in links:
        descendant_prefix = link_name + "/"
        if any(name.startswith(descendant_prefix) for name in names):
            raise SystemExit(f"archive member descends through symlink: {link_name}")
    if app_id_count != 2:
        raise SystemExit(f"unexpected target app-id occurrence count: {app_id_count}")
    if forbidden_app_id_count != 0:
        raise SystemExit(
            f"forbidden app-id occurrence count: {forbidden_app_id_count}"
        )
PY
}

old_z_target=/data/user/0/$old_app_id/files/imagefs/home/xuser-1/../..
old_e_target=/data/data/$old_app_id/storage
new_z_target=/data/user/0/$target_app_id/files/imagefs/home/xuser-1/../..
new_e_target=/data/data/$target_app_id/storage

require_size() {
    local expected=$1
    local label=$2
    local actual
    actual=$(stat -c '%s' "$archive")
    [[ "$actual" == "$expected" ]] || {
        echo "ERROR: unexpected $label prefixPack size: $actual" >&2
        exit 1
    }
}

test -f "$archive"
if [[ "$mode" == verify ]]; then
    require_size "$expected_rebased_size" rebased
    actual_rebased_sha=$(sha256sum "$archive")
    actual_rebased_sha=${actual_rebased_sha%% *}
    [[ "$actual_rebased_sha" == "$expected_rebased_sha" ]] || {
        echo "ERROR: unexpected rebased prefixPack SHA-256: $actual_rebased_sha" >&2
        exit 1
    }
    xz -t "$archive"
    audit_prefix "$target_app_id" "$old_app_id" "$new_z_target" "$new_e_target"
    echo "Verified rebased prefixPack SHA-256: $actual_rebased_sha"
    exit 0
fi

require_size "$expected_source_size" source
actual_source_sha=$(sha256sum "$archive")
actual_source_sha=${actual_source_sha%% *}
[[ "$actual_source_sha" == "$expected_source_sha" ]] || {
    echo "ERROR: unexpected source prefixPack SHA-256: $actual_source_sha" >&2
    exit 1
}
xz -t "$archive"
audit_prefix "$old_app_id" "$target_app_id" "$old_z_target" "$old_e_target"

work_parent=${RUNNER_TEMP:-${TMPDIR:-$PWD/tmp}}
mkdir -p "$work_parent"
work_dir=$(mktemp -d "$work_parent/giuliac-prefix-rebase.XXXXXX")
stage_dir=$work_dir/stage
new_archive=$work_dir/prefixPack.txz
mkdir -p "$stage_dir"
trap 'rm -rf "$work_dir"' EXIT

tar -xJf "$archive" -C "$stage_dir"
z_link=$stage_dir/.wine/dosdevices/z:
e_link=$stage_dir/.wine/dosdevices/e:
[[ "$(readlink "$z_link")" == "$old_z_target" ]]
[[ "$(readlink "$e_link")" == "$old_e_target" ]]
rm "$z_link" "$e_link"
ln -s "/data/user/0/$target_app_id/files/imagefs/home/xuser-1/../.." "$z_link"
ln -s "/data/data/$target_app_id/storage" "$e_link"

XZ_OPT='-9e --threads=1' tar \
    --sort=name \
    --format=gnu \
    --mtime="@$source_date_epoch" \
    --owner=0 \
    --group=0 \
    --numeric-owner \
    -cJf "$new_archive" \
    -C "$stage_dir" .wine
xz -t "$new_archive"

mv "$new_archive" "$archive"
audit_prefix "$target_app_id" "$old_app_id" "$new_z_target" "$new_e_target"

rebased_sha=$(sha256sum "$archive")
rebased_sha=${rebased_sha%% *}
[[ "$rebased_sha" == "$expected_rebased_sha" ]]
echo "Rebased prefixPack SHA-256: $rebased_sha"
