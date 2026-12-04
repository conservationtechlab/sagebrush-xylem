#!/usr/bin/env python3
"""SageMic hub: keeps the SD card from filling up (systemd timer
sagemic-prune, hourly).

Deletes clips from /srv/sagemic/clips/<station>/<date>/ only when the cloud
broker has confirmed them (listed in
/var/lib/sagemic-upstream/upstream_sent.log by sagemic-upstream):
  - every uploaded clip older than KEEP_DAYS (default 30), and
  - when free space drops below LOW_FREE_GB (default 4), uploaded clips oldest
    first - whatever their age - until TARGET_FREE_GB (default 6) is free.
A clip that is not uploaded yet is never deleted: it may be the only copy.
If space is still short after that, the control page and the health check
warn (nothing else is deleted). Leftover temporary files of clip saves that
were cut off (<clip>.flac.<...>.tmp older than an hour - the station sent
that clip again) and empty date folders are removed, and the two CSV logs are
rotated at 50 MB (3 old copies kept).

Settings (optional): /etc/sagemic-hub/prune.conf with KEY=value lines.
    python3 sagemic_prune.py            run once
    python3 sagemic_prune.py --dry-run  show what would be deleted
"""
# pylint: disable=duplicate-code
# (uploaded_set reads the same log as sagemic_upstream.py; each tool is
# installed and run on its own, so neither imports the other)
import argparse
import json
import os
import re
import shutil
import time

CONF = os.environ.get("SAGEMIC_PRUNE_CONF", "/etc/sagemic-hub/prune.conf")
CLIPS = os.environ.get("SAGEMIC_CLIPS", "/srv/sagemic/clips")
# the uploader's logs
LOGS = os.environ.get("SAGEMIC_UPSTREAM_LOGS", "/var/lib/sagemic-upstream")
CLIP_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_.+_\d+\.\d+\.flac$")
# what Node-RED writes before renaming it to the clip:
# <clip>.flac.<ms>-<random>.tmp
TMP_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_.+_\d+\.\d+\.flac\.[^/]*\.tmp$")
TMP_AGE_S = 3600          # never a file that may still be being written
STATION_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")
DEFAULTS = {"KEEP_DAYS": 30.0, "LOW_FREE_GB": 4.0, "TARGET_FREE_GB": 6.0,
            "ROTATE_MB": 50.0}
ROTATED_LOGS = ("detections.csv", "status_log.csv")


def load_conf():
    """The settings: DEFAULTS, changed by prune.conf if it exists."""
    conf = dict(DEFAULTS)
    try:
        with open(CONF, encoding="utf-8") as f:
            for line in f:
                k, sep, v = line.strip().partition("=")
                if sep and k.strip() in conf:
                    conf[k.strip()] = float(v)
    except (FileNotFoundError, ValueError):
        pass
    return conf


def free_gb(path):
    """Free space on the disk holding path, in GB."""
    return shutil.disk_usage(path).free / 1e9


def uploaded_set():
    """Keys (<station>/<date>/<clip>) of every clip the cloud confirmed."""
    done = set()
    try:
        with open(os.path.join(LOGS, "upstream_sent.log"), encoding="utf-8",
                  errors="replace") as f:
            for line in f:
                key = line.split("\t", 1)[0].strip()
                if key:
                    done.add(key)
    except FileNotFoundError:
        pass
    return done


def day_dirs():
    """(station, day, folder) of every date folder of a station."""
    for st in sorted(os.listdir(CLIPS)):
        sdir = os.path.join(CLIPS, st)
        if (not STATION_RE.match(st) or not os.path.isdir(sdir)
                or os.path.islink(sdir)):
            continue
        for day in os.listdir(sdir):
            ddir = os.path.join(sdir, day)
            if not os.path.isdir(ddir) or os.path.islink(ddir):
                continue
            yield st, day, ddir


def clips():
    """(name, key, path, mtime) of every clip, oldest first by name
    (= date/time)."""
    out = []
    for st, day, ddir in day_dirs():
        for name in os.listdir(ddir):
            p = os.path.join(ddir, name)
            if (CLIP_RE.match(name) and os.path.isfile(p)
                    and not os.path.islink(p)):
                out.append((name, f"{st}/{day}/{name}", p,
                            os.path.getmtime(p)))
    out.sort()
    return out


def rotate(conf, dry):
    """Rotate the CSV logs over ROTATE_MB (3 old copies kept)."""
    for name in ROTATED_LOGS:
        p = os.path.join(CLIPS, name)
        if os.path.exists(p) and os.path.getsize(p) > conf["ROTATE_MB"] * 1e6:
            if dry:
                print(f"would rotate {name}")
                continue
            for i in (2, 1):
                if os.path.exists(f"{p}.{i}"):
                    os.replace(f"{p}.{i}", f"{p}.{i + 1}")
            with open(p, encoding="utf-8") as f:
                header = f.readline()
            os.replace(p, f"{p}.1")
            with open(p, "w", encoding="utf-8") as f:
                f.write(header)
            try:
                # stays writable by Node-RED
                os.chown(p, os.stat(f"{p}.1").st_uid,
                         os.stat(f"{p}.1").st_gid)
            # AttributeError: no chown (tests on Windows)
            except (OSError, AttributeError):
                pass
            print(f"rotated {name}")


def remove_leftovers(now, dry):
    """Remove leftovers of clip saves that were cut off, then empty date
    folders. Returns how many leftovers were (or would be) removed."""
    removed = 0
    for st, day, ddir in day_dirs():
        for name in os.listdir(ddir):
            p = os.path.join(ddir, name)
            if not (TMP_RE.match(name) and os.path.isfile(p)
                    and not os.path.islink(p)
                    and now - os.path.getmtime(p) > TMP_AGE_S):
                continue
            if dry:
                print(f"would delete {st}/{day}/{name} "
                      "(left over from a save that was cut off)")
            else:
                try:
                    os.remove(p)
                except FileNotFoundError:
                    continue
            removed += 1
        if not dry and not os.listdir(ddir):
            os.rmdir(ddir)
    return removed


def prune(conf, up, all_clips, now, dry):
    """Delete uploaded clips: older than KEEP_DAYS, then oldest first while
    the disk is low. Returns (clips deleted, bytes freed)."""
    deleted, freed = 0, 0

    def delete(key, path, why):
        nonlocal deleted, freed
        size = os.path.getsize(path)
        if dry:
            print(f"would delete {key} ({why})")
        else:
            os.remove(path)
        deleted += 1
        freed += size

    def free_now():
        # a dry run deletes nothing: count what it would have freed
        return free_gb(CLIPS) + (freed / 1e9 if dry else 0)

    # 1. uploaded and older than KEEP_DAYS
    for _, key, path, mtime in all_clips:
        if key in up and now - mtime > conf["KEEP_DAYS"] * 86400:
            delete(key, path,
                   f"uploaded, older than {conf['KEEP_DAYS']:g} days")
    # 2. low on space: uploaded clips oldest first, until the target is free
    if free_now() < conf["LOW_FREE_GB"]:
        for _, key, path, _ in all_clips:
            if free_now() >= conf["TARGET_FREE_GB"]:
                break
            if key in up and os.path.exists(path):
                delete(key, path, "uploaded, disk low")
    return deleted, freed


def main():
    """Run once (see the module docstring)."""
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    dry = ap.parse_args().dry_run
    conf = load_conf()
    if not os.path.isdir(CLIPS):
        return
    up = uploaded_set()
    all_clips = clips()
    now = time.time()
    deleted, freed = prune(conf, up, all_clips, now, dry)
    tmp_removed = remove_leftovers(now, dry)
    rotate(conf, dry)
    free = free_gb(CLIPS)
    waiting = sum(1 for _, k, _, _ in all_clips if k not in up)
    status = {"updated": int(now), "free_gb": round(free, 2),
              "deleted_last_run": deleted,
              "freed_mb_last_run": round(freed / 1e6, 1),
              "clips_on_hub": len(all_clips) - deleted,
              "not_uploaded": waiting, "low": free < conf["LOW_FREE_GB"],
              "tmp_removed_last_run": tmp_removed,
              "keep_days": conf["KEEP_DAYS"],
              "low_free_gb": conf["LOW_FREE_GB"]}
    if not dry:
        tmp = os.path.join(CLIPS, "prune_status.json.tmp")
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(status, f)
        os.replace(tmp, os.path.join(CLIPS, "prune_status.json"))
    print(f"{'(dry run) ' if dry else ''}deleted {deleted} uploaded clip(s), "
          f"{freed / 1e6:.1f} MB; {free:.1f} GB free; "
          f"{waiting} clip(s) not uploaded yet"
          + (f"; {tmp_removed} leftover .tmp file(s)" if tmp_removed else "")
          + ("  - LOW ON SPACE: only clips not yet uploaded are left to "
             "delete, none were" if status["low"] else ""))


if __name__ == "__main__":
    main()
