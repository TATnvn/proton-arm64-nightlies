#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 2 ]] || {
    echo 'usage: verify-giuliac-build-lock.sh <lock-file> <workflow-file>' >&2
    exit 2
}

lock_file=$(realpath "$1")
workflow_file=$(realpath "$2")
test -f "$lock_file"
test -f "$workflow_file"
source "$lock_file"

require_hex() {
    local variable=$1
    local length=$2
    local value=${!variable:-}
    [[ "$value" =~ ^[0-9a-f]{$length}$ ]] || {
        echo "ERROR: invalid $variable in build lock" >&2
        exit 1
    }
}

require_size() {
    local variable=$1
    local value=${!variable:-}
    [[ "$value" =~ ^[1-9][0-9]*$ ]] || {
        echo "ERROR: invalid $variable in build lock" >&2
        exit 1
    }
}

for variable in \
    PREFIX_PACK_SOURCE_SHA256 PREFIX_PACK_REBASED_SHA256 TERMUXFS_SHA256 \
    ANDROID_NDK_SHA256 LLVM_MINGW_SHA256 NTSYNC_UAPI_SHA256 \
    WINE_NTSYNC_HEADER_SHA256; do
    require_hex "$variable" 64
done
for variable in PEPELESPOODER_BASE_SHA VALVE_WINE_SHA \
    GAMENATIVE_PROTON_WINE_SHA PREFIX_PACK_COMMIT ACTIONS_CHECKOUT_SHA \
    ACTIONS_CACHE_SHA ACTIONS_UPLOAD_ARTIFACT_SHA ACTIONS_DOWNLOAD_ARTIFACT_SHA \
    ACTIONS_ATTEST_BUILD_PROVENANCE_SHA; do
    require_hex "$variable" 40
done
require_hex ANDROID_NDK_SHA1 40
for variable in PREFIX_PACK_SOURCE_SIZE PREFIX_PACK_REBASED_SIZE TERMUXFS_SIZE \
    ANDROID_NDK_SIZE LLVM_MINGW_SIZE PREFIX_PACK_REBASE_SOURCE_DATE_EPOCH; do
    require_size "$variable"
done

[[ "$TARGET_APP_ID" == com.winnative.cmod ]]
[[ "$TARGET_PROFILE_VERSION" == 11-arm64ec ]]
[[ "$NTSYNC_MODE" == wine-native ]]
[[ "$OPTIONAL_NTSYNC_BACKPORT" == false ]]
[[ "$DISABLE_GAMENATIVE_PATCHES" == false ]]
[[ "$EXTRA_WINEBUS_PATCHES" == false ]]
[[ "$GE_PERF_SECOND_PASS" == false ]]
[[ "$GE_COMPAT_PATCH_BUNDLE" == false ]]
[[ "$DINPUT_ANDROID_COMPAT_WORKAROUND" == false ]]
[[ "$INPUT_POLL_DEBUG" == false ]]

export ACTIONS_ATTEST_BUILD_PROVENANCE_SHA ACTIONS_CACHE_SHA \
    ACTIONS_CHECKOUT_SHA ACTIONS_DOWNLOAD_ARTIFACT_SHA ACTIONS_UPLOAD_ARTIFACT_SHA
python3 - "$workflow_file" <<'PY'
import os
import pathlib
import re
import sys

workflow = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
expected = {
    "actions/attest-build-provenance": os.environ["ACTIONS_ATTEST_BUILD_PROVENANCE_SHA"],
    "actions/cache": os.environ["ACTIONS_CACHE_SHA"],
    "actions/checkout": os.environ["ACTIONS_CHECKOUT_SHA"],
    "actions/download-artifact": os.environ["ACTIONS_DOWNLOAD_ARTIFACT_SHA"],
    "actions/upload-artifact": os.environ["ACTIONS_UPLOAD_ARTIFACT_SHA"],
}
seen = set()
uses = re.findall(r"^\s*uses:\s*([^\s#]+)", workflow, flags=re.MULTILINE)
if not uses:
    raise SystemExit("ERROR: workflow has no action references")
for reference in uses:
    if "@" not in reference:
        raise SystemExit(f"ERROR: unpinned action reference: {reference}")
    action, revision = reference.rsplit("@", 1)
    if action not in expected:
        raise SystemExit(f"ERROR: action missing from build lock: {action}")
    if revision != expected[action]:
        raise SystemExit(f"ERROR: action lock mismatch: {reference}")
    seen.add(action)
missing = set(expected) - seen
if missing:
    raise SystemExit(f"ERROR: locked action is unused: {sorted(missing)}")
print(f"Verified {len(uses)} action references against build lock")
PY

echo 'giuliac build lock verification passed'
