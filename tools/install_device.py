#!/usr/bin/env python3
"""Safely install the separate v2 app on a mounted Garmin watch.

Accepts the release (FITSOLO2.prg) or profile (FITSOLO2P.prg) build; the watch copy is always
GARMIN/APPS/FITSOLO2.PRG. FITSOLO.PRG is never touched and its SHA-256 is verified throughout.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAME = "FITSOLO2.PRG"
SOURCES = {NAME, "FITSOLO2P.PRG"}
# macOS AppleDouble leftovers make CIQ_LOG.YML report "Signature check failed".
JUNK = (("APPS", "._FITSOLO2.PRG"), ("LOGS", "._FITSOLO2.TXT"), ("APPS", "._FITPROBE.PRG"), ("LOGS", "._FITPROBE.TXT"))
PROBE = (("APPS", "FITPROBE.PRG"), ("LOGS", "FITPROBE.TXT"))


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def copy_synced(source, destination):
    with source.open("rb") as src, destination.open("xb") as dst:
        shutil.copyfileobj(src, dst)
        dst.flush()
        os.fsync(dst.fileno())


def remove_files(paths):
    for path in paths:
        if path.exists():
            path.unlink()
            print(f"Removed {path}")


def install(source, volume, yes, remove_probe=False, eject=False):
    if source.name.upper() not in SOURCES or not source.is_file():
        raise ValueError(f"Select an existing {' or '.join(sorted(SOURCES))} build")
    if not volume.is_mount() or volume.is_symlink():
        raise ValueError(f"Not a mounted volume: {volume}")
    garmin = volume / "GARMIN"
    apps = garmin / "APPS"
    logs = apps / "LOGS"
    old = apps / "FITSOLO.PRG"
    target = apps / NAME
    log = logs / "FITSOLO2.TXT"
    folders = {"APPS": apps, "LOGS": logs}
    junk = [folders[folder] / name for folder, name in JUNK]
    probe = [folders[folder] / name for folder, name in PROBE] if remove_probe else []
    removable = junk + probe
    if not apps.is_dir() or any(path.is_symlink() for path in (garmin, apps, logs, old, target, log, *removable)):
        raise ValueError("Expected Garmin directories and regular files")
    if not old.is_file():
        raise ValueError("Existing FITSOLO.PRG is required for the integrity check")
    if any(path.exists() and not path.is_file() for path in (target, log, *removable)):
        raise ValueError("Destination must be a regular file")
    baseline = sha256(old)
    digest = sha256(source)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    backup = ROOT / "backups" / stamp / NAME
    print(f"Install {source} → {target}")
    print(f"FITSOLO.PRG SHA-256 {baseline}")
    if target.exists():
        print(f"Backup {target} → {backup}")
    for path in removable:
        if path.exists():
            print(f"Remove {path}")
    if eject:
        print(f"Eject {volume} after verification")
    if not yes and input("Type INSTALL to confirm: ").strip() != "INSTALL":
        print("Cancelled.")
        return 1

    if sha256(old) != baseline:
        raise ValueError("FITSOLO.PRG changed during confirmation")
    if target.exists():
        backup.parent.mkdir(parents=True, exist_ok=False)
        copy_synced(target, backup)
        if sha256(target) != sha256(backup):
            raise ValueError("Backup verification failed")

    with tempfile.NamedTemporaryFile(dir=apps, prefix=".fitlog-", delete=False) as tmp:
        tmp_path = Path(tmp.name)
        try:
            with source.open("rb") as src:
                shutil.copyfileobj(src, tmp)
            tmp.flush()
            os.fsync(tmp.fileno())
            if sha256(tmp_path) != digest or sha256(old) != baseline:
                raise ValueError("Install integrity check failed before replacement")
            os.replace(tmp_path, target)
        finally:
            tmp_path.unlink(missing_ok=True)

    if sha256(target) != digest or sha256(old) != baseline:
        raise ValueError("Post-install integrity check failed")
    logs.mkdir(exist_ok=True)
    if not log.exists():
        with log.open("xb") as stream:
            os.fsync(stream.fileno())
    remove_files(removable)
    if sha256(target) != digest or sha256(old) != baseline:
        raise ValueError("Final integrity check failed")
    print(f"Installed {target} ({digest})")
    print(f"FITSOLO.PRG unchanged ({baseline})")
    if eject:
        subprocess.run(["diskutil", "eject", str(volume)], check=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", nargs="?", type=Path, default=ROOT / "bin/release/FITSOLO2.prg")
    parser.add_argument("--volume", type=Path, default=Path("/Volumes/GARMIN"))
    parser.add_argument("--yes", action="store_true", help="confirm the displayed installation without a prompt")
    parser.add_argument("--remove-probe", action="store_true", help="also delete APPS/FITPROBE.PRG and LOGS/FITPROBE.TXT")
    parser.add_argument("--eject", action="store_true", help="run diskutil eject after a verified install")
    args = parser.parse_args()
    try:
        return install(args.build, args.volume, args.yes, args.remove_probe, args.eject)
    except (OSError, EOFError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"install: {exc}\n")


if __name__ == "__main__":
    raise SystemExit(main())
