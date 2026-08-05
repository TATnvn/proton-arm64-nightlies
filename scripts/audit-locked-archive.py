#!/usr/bin/env python3
import json
import pathlib
import posixpath
import stat
import sys
import tarfile
import zipfile


def fail(message: str) -> None:
    raise SystemExit(f"ERROR: {message}")


def normalize_member_name(raw_name: str) -> str | None:
    if "\0" in raw_name or "\\" in raw_name:
        fail(f"unsafe archive member name: {raw_name!r}")
    if raw_name.startswith("/"):
        fail(f"absolute archive member name: {raw_name!r}")

    name = raw_name.rstrip("/")
    while name.startswith("./"):
        name = name[2:]
    if name in ("", "."):
        return None
    if "//" in name:
        fail(f"non-canonical archive member name: {raw_name!r}")

    normalized = posixpath.normpath(name)
    parts = pathlib.PurePosixPath(normalized).parts
    if normalized == ".." or normalized.startswith("../") or ".." in parts:
        fail(f"traversing archive member name: {raw_name!r}")
    return normalized


def require_unique(names: list[str]) -> None:
    if len(names) != len(set(names)):
        fail("duplicate normalized archive member name")


def reject_link_descendants(names: list[str], links: set[str]) -> None:
    for link_name in links:
        prefix = link_name + "/"
        if any(name.startswith(prefix) for name in names):
            fail(f"archive member descends through link: {link_name}")


def audit_tar(archive: pathlib.Path) -> dict[str, object]:
    names: list[str] = []
    regulars: set[str] = set()
    symlinks: set[str] = set()
    hardlinks: dict[str, str] = {}
    counts = {"directories": 0, "files": 0, "symlinks": 0, "hardlinks": 0}

    with tarfile.open(archive, "r:*") as tf:
        for member in tf:
            name = normalize_member_name(member.name)
            if name is None:
                continue
            names.append(name)
            if member.isdir():
                counts["directories"] += 1
            elif member.isfile():
                counts["files"] += 1
                regulars.add(name)
            elif member.issym():
                if "\0" in member.linkname:
                    fail(f"NUL in symlink target: {name}")
                counts["symlinks"] += 1
                symlinks.add(name)
            elif member.islnk():
                target = normalize_member_name(member.linkname)
                if target is None:
                    fail(f"empty hardlink target: {name}")
                counts["hardlinks"] += 1
                hardlinks[name] = target
            else:
                fail(f"unsupported tar member type: {member.name}")

    require_unique(names)
    reject_link_descendants(names, symlinks | set(hardlinks))
    for name, target in hardlinks.items():
        if target not in regulars:
            fail(f"hardlink target is not an archived regular file: {name} -> {target}")
    counts["members"] = len(names)
    return {"counts": counts, "names": names}


def audit_zip(archive: pathlib.Path) -> dict[str, object]:
    names: list[str] = []
    symlinks: set[str] = set()
    counts = {"directories": 0, "files": 0, "symlinks": 0, "hardlinks": 0}

    with zipfile.ZipFile(archive) as zf:
        for info in zf.infolist():
            if info.flag_bits & 0x1:
                fail(f"encrypted zip member: {info.filename}")
            name = normalize_member_name(info.filename)
            if name is None:
                continue
            names.append(name)
            mode = info.external_attr >> 16
            file_type = stat.S_IFMT(mode)
            if info.is_dir() or file_type == stat.S_IFDIR:
                counts["directories"] += 1
            elif file_type == stat.S_IFLNK:
                target = zf.read(info)
                if b"\0" in target:
                    fail(f"NUL in zip symlink target: {name}")
                counts["symlinks"] += 1
                symlinks.add(name)
            elif file_type in (0, stat.S_IFREG):
                counts["files"] += 1
            else:
                fail(f"unsupported zip member type: {info.filename}")

    require_unique(names)
    reject_link_descendants(names, symlinks)
    counts["members"] = len(names)
    return {"counts": counts, "names": names}


def main() -> None:
    if len(sys.argv) != 3:
        fail("usage: audit-locked-archive.py <archive> <required-member-prefix>")

    archive = pathlib.Path(sys.argv[1])
    required_prefix = normalize_member_name(sys.argv[2])
    if required_prefix is None:
        fail("required member prefix cannot be empty")
    if not archive.is_file():
        fail(f"archive does not exist: {archive}")

    if zipfile.is_zipfile(archive):
        archive_type = "zip"
        result = audit_zip(archive)
    elif tarfile.is_tarfile(archive):
        archive_type = "tar"
        result = audit_tar(archive)
    else:
        fail(f"unsupported archive format: {archive}")

    names = result.pop("names")
    if not any(
        name == required_prefix or name.startswith(required_prefix + "/")
        for name in names
    ):
        fail(f"required member prefix is absent: {required_prefix}")

    print(
        json.dumps(
            {
                "archive": str(archive),
                "type": archive_type,
                "requiredPrefix": required_prefix,
                **result,
            },
            sort_keys=True,
        )
    )


if __name__ == "__main__":
    main()
