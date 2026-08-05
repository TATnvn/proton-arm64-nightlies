#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 1 ]] || {
    echo 'usage: stage-giuliac-wine-launcher.sh <installed-runtime-dir>' >&2
    exit 2
}

root=$1
launcher=$root/lib/wine/aarch64-unix/wine
preloader=$root/lib/wine/aarch64-unix/wine-preloader
destination=$root/bin/wine

test -d "$root"
test -x "$launcher"
test -x "$preloader"
[[ "$(file -b "$launcher")" =~ ELF\ 64-bit.*ARM\ aarch64 ]]
[[ "$(file -b "$preloader")" =~ ELF\ 64-bit.*ARM\ aarch64 ]]
readelf -l "$launcher" | grep -F '/system/bin/linker64' >/dev/null

mkdir -p "$root/bin"
rm -f "$destination"
cp --preserve=mode,timestamps "$launcher" "$destination"
cmp "$launcher" "$destination"
test -x "$destination"

while IFS= read -r -d '' link; do
    if [[ ! -e "$link" ]]; then
        echo "ERROR: broken runtime symlink after launcher staging: $link" >&2
        exit 1
    fi
done < <(find "$root/bin" -maxdepth 1 -type l -print0)

echo "staged Android launcher: $launcher -> $destination"
sha256sum "$destination"
