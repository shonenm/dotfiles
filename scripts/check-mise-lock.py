#!/usr/bin/env python3
"""mise.lock が、宣言済みの全ツールを必要な platform 分だけ含むことを確認する。

usage: check-mise-lock.py <repo root> <mise.lock>
"""
import pathlib
import sys
import tomllib

root, lock_path = map(pathlib.Path, sys.argv[1:])
lock = tomllib.loads(lock_path.read_text())
assert lock.get("tools"), "mise lockfile contains no tools"

configs = (
    (root / "common/mise/.config/mise/config.toml", {"linux-x64", "linux-arm64", "macos-x64", "macos-arm64"}),
    (root / "config/mise-linux.toml", {"linux-x64", "linux-arm64"}),
)
for path, required in configs:
    config = tomllib.loads(path.read_text())
    for name, spec in config["tools"].items():
        entries = lock["tools"].get(name.split("[", 1)[0], [])
        assert entries, f"mise lockfile is missing {name}"
        platforms = {key.removeprefix("platforms.") for entry in entries for key in entry if key.startswith("platforms.")}
        backends = {entry.get("backend", "") for entry in entries}
        if not platforms and all(backend.startswith(("cargo:", "npm:")) for backend in backends):
            continue
        # `os` で対象を絞ったツールは、該当する platform だけを要求する。
        targets = spec.get("os", ["linux", "macos"]) if isinstance(spec, dict) else ["linux", "macos"]
        missing = {platform for platform in required if platform.split("-")[0] in targets} - platforms
        assert not missing, f"mise lockfile is missing {name} platforms: {', '.join(sorted(missing))}"
# npm tools pin their dependency tree in a sidecar directory next to the lockfile.
for name, entries in lock["tools"].items():
    for entry in entries:
        sidecar = entry.get("aube", {}).get("path")
        assert not sidecar or (lock_path.parent / sidecar).is_dir(), f"mise lockfile is missing the {name} sidecar: {sidecar}"
