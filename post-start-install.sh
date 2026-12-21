#!/usr/bin/env bash
set -eu

# Ona runs this after mounting EFS. Never populate an unmounted directory.
if [[ -z "${EFS_MOUNT_POINT:-}" ]] || ! mountpoint -q -- "$EFS_MOUNT_POINT"; then
  echo "Skipping Codex auth setup because EFS is not mounted." >&2
  exit 0
fi

umask 077
python3 - <<'PY'
import os
import sys
from pathlib import Path


def skip(reason):
    print(f"Skipping Codex auth setup because {reason}.", file=sys.stderr)
    sys.exit(0)


mount = Path(os.environ["EFS_MOUNT_POINT"]).absolute()
home = Path(os.getenv("CODEX_HOME") or Path.home() / ".codex").absolute()
shared = mount / ".codex"
target = shared / "auth.json"
auth = home / "auth.json"

# Check ancestors too, so mkdir cannot follow an old whole-home link.
for directory in (shared, home):
    if ".." in directory.parts or any(p.is_symlink() for p in (*directory.parents, directory)):
        skip("a directory path contains a symlink or '..'")

# A second mount or bind mount can also expose EFS outside this path.
local_parent = next(p for p in (home, *home.parents) if p.exists())
device = mount.stat().st_dev
if mount == home or mount in home.parents or (
    device != mount.parent.stat().st_dev and local_parent.stat().st_dev == device
):
    skip("CODEX_HOME is on EFS")
if target.is_symlink() or (target.exists() and not target.is_file()):
    skip("the EFS auth path is a symlink or special file")
if auth.is_symlink():
    if os.readlink(auth) == str(target):
        sys.exit(0)
    skip("local auth.json points elsewhere")
if auth.exists():
    skip("local auth.json already exists")

shared.mkdir(mode=0o700, exist_ok=True)
home.mkdir(mode=0o700, parents=True, exist_ok=True)
# A dangling link is intentional until the first login. Never replace a file.
auth.symlink_to(target)
PY
