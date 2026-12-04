#!/usr/bin/env python3
"""SageMic hub -> cloud broker: uploads every saved clip to the cloud MQTT
broker.

Runs on the hub as the systemd service sagemic-upstream (installed by
setup_hub.sh, step 'upstream'). Every minute it looks for clips in
/srv/sagemic/clips/<station>/<date>/ that are not yet uploaded and publishes
each one, oldest first, over MQTT with TLS client certificates
(raw FLAC, QoS 1) to the topic

    <BASE_TOPIC>/<STATION_PREFIX><station>/<clip>
      e.g. sagemic/site3-canyon_north/2026-12-03_13-25-07_species_0.87.flac

STATION_PREFIX is the site (e.g. "site3-"), so two sites that both have a
station called canyon_north end up in different folders on the NAS
(sagemic/site3-canyon_north, sagemic/site5-canyon_north). Changing it does
not upload anything again: the sent log lists clips by their name on the hub.

A clip counts as uploaded only once the broker has confirmed it (PUBACK); it
is then listed in /var/lib/sagemic-upstream/upstream_sent.log. Without a
connection (Starlink down) clips simply wait and are uploaded later. A clip
that fails MAX_TRIES rounds in a row while connected (e.g. refused by the
broker) is set aside in upstream_failed.log so it cannot hold up the others.
Set-aside clips are tried again once a day (the log moves to
upstream_failed.log.retried); the control page shows how many there are.
Status for the control page: /srv/sagemic/clips/upstream_status.json

Settings: /etc/sagemic-hub/upstream.conf (KEY=value lines, written by
setup_hub.sh)

    python3 sagemic_upstream.py              run (the service)
    python3 sagemic_upstream.py --check      connect once and report,
                                             upload nothing
"""
# pylint: disable=duplicate-code
# (read_log reads the same log as sagemic_prune.py; each tool is installed
# and run on its own, so neither imports the other)
import argparse
import json
import os
import re
import ssl
import stat
import sys
import time

import paho.mqtt.client as mqtt

CONF = os.environ.get("SAGEMIC_UPSTREAM_CONF",
                      "/etc/sagemic-hub/upstream.conf")
CLIPS = os.environ.get("SAGEMIC_CLIPS", "/srv/sagemic/clips")
# the upload logs, where only root can change them (not in CLIPS, which
# Node-RED writes: a changed upstream_sent.log would let the clean-up delete
# clips never uploaded)
LOGS = os.environ.get("SAGEMIC_UPSTREAM_LOGS", "/var/lib/sagemic-upstream")
CLIP_RE = re.compile(
    r"^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}_.+_\d+\.\d+\.flac$")
STATION_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")
INTERVAL_S = 60
MAX_PER_ROUND = 500           # keeps one round short; the next round continues
MAX_TRIES = 3                 # failed rounds in a row before set aside
RETRY_SET_ASIDE_S = 24 * 3600  # set-aside clips are tried again this often


def load_conf(path):
    """upstream.conf as a dict, with defaults; stops if a needed key is
    missing."""
    conf = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                conf[k.strip()] = v.strip()
    for k in ("HOST", "PORT", "CA", "CERT", "KEY"):
        if not conf.get(k):
            raise SystemExit(f"{path}: {k} missing")
    conf.setdefault("BASE_TOPIC", "sagemic")
    conf.setdefault("CLIENT_ID", "sagemic-hub")
    conf.setdefault("STATION_PREFIX", "")
    if not re.match(r"^[A-Za-z0-9_.-]*$", conf["STATION_PREFIX"]):
        raise SystemExit(f"{path}: STATION_PREFIX may hold only letters, "
                         "digits and _ . -")
    return conf


def make_client(conf):
    """An MQTT client with the hub's TLS certificates."""
    # paho-mqtt 2.x and 1.x (Raspberry Pi OS Bookworm ships 1.6)
    if hasattr(mqtt, "CallbackAPIVersion"):
        c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,
                        client_id=conf["CLIENT_ID"])
    else:
        c = mqtt.Client(client_id=conf["CLIENT_ID"])
    # checks the broker's certificate against the CA and its name/address
    c.tls_set(ca_certs=conf["CA"], certfile=conf["CERT"], keyfile=conf["KEY"],
              cert_reqs=ssl.CERT_REQUIRED)
    c.reconnect_delay_set(5, 120)
    return c


def connected_ok(rc):
    """Whether a CONNACK reason code (paho 2.x object or 1.x int) is OK."""
    return (not rc.is_failure) if hasattr(rc, "is_failure") else rc == 0


def logs_dir():
    """LOGS, made if needed."""
    os.makedirs(LOGS, mode=0o755, exist_ok=True)
    return LOGS


class Uploader:  # pylint: disable=too-many-instance-attributes
    """Uploads the clips, keeps the logs and the control page status."""

    def __init__(self, conf):
        self.conf = conf
        logs = logs_dir()
        self.sent_log = os.path.join(logs, "upstream_sent.log")
        self.failed_log = os.path.join(logs, "upstream_failed.log")
        self.status_path = os.path.join(CLIPS, "upstream_status.json")
        self.sent = self.read_log(self.sent_log)
        self.failed = self.read_log(self.failed_log)
        self.tries = {}               # clip -> failed rounds in a row
        self.status = {"connected": False,
                       "broker": f"{conf['HOST']}:{conf['PORT']}",
                       "sent_total": len(self.sent), "waiting": None,
                       "last_sent": None, "last_sent_at": None,
                       "last_error": None, "set_aside": len(self.failed),
                       "last_set_aside": None}
        self.client = None
        self.last_retry = time.time()
        self.new_client()

    def new_client(self):
        """A fresh MQTT client. After a failed publish the old one still holds
        the clip in its queue and would send it again on reconnect, so it is
        dropped."""
        if self.client is not None:
            try:
                self.client.loop_stop()
                self.client.disconnect()
            except Exception:  # pylint: disable=broad-except
                pass
        self.client = make_client(self.conf)
        self.client.on_connect = self.on_connect
        self.client.on_disconnect = self.on_disconnect
        self.client.on_connect_fail = self.on_connect_fail

    # sent log ----------------------------------------------------------------
    @staticmethod
    def read_log(path):
        """The clip keys listed in a log (first column)."""
        done = set()
        try:
            # a power cut can leave the last line unfinished
            with open(path, "rb+") as f:
                f.seek(0, os.SEEK_END)
                if (f.tell()
                        and (f.seek(-1, os.SEEK_END), f.read(1))[1] != b"\n"):
                    f.write(b"\n")
            with open(path, encoding="utf-8", errors="replace") as f:
                for line in f:
                    key = line.split("\t", 1)[0].strip()
                    if key:
                        done.add(key)
        except FileNotFoundError:
            pass
        return done

    @staticmethod
    def append_log(path, line):
        """Add a line to a log, written to the card before returning."""
        with open(path, "a", encoding="utf-8") as f:
            f.write(line + "\n")
            f.flush()
            os.fsync(f.fileno())

    def mark_sent(self, key):
        """Note a clip the broker confirmed."""
        self.append_log(self.sent_log, f"{key}\t{int(time.time())}")
        self.sent.add(key)
        self.tries.pop(key, None)

    def set_aside(self, key, why):
        """Set a clip aside after MAX_TRIES failed rounds."""
        self.append_log(self.failed_log, f"{key}\t{int(time.time())}\t{why}")
        self.failed.add(key)
        self.tries.pop(key, None)
        self.status.update(set_aside=len(self.failed),
                           last_set_aside=f"{key}: {why}")
        print(f"set aside {key} after {MAX_TRIES} failed tries ({why}) - "
              f"see {self.failed_log}", flush=True)

    def retry_set_aside(self):
        """Once a day, give set-aside clips another chance (the reason may be
        gone: a broker restart, a rule fixed on the cloud side, a clash with
        another hub)."""
        if (not self.failed
                or time.time() - self.last_retry < RETRY_SET_ASIDE_S):
            return
        self.last_retry = time.time()
        try:
            with open(self.failed_log, encoding="utf-8",
                      errors="replace") as src, \
                    open(self.failed_log + ".retried", "a",
                         encoding="utf-8") as dst:
                dst.write(src.read())
            os.remove(self.failed_log)
        except OSError as e:
            print(f"cannot move {self.failed_log}: {e}", flush=True)
            return
        print(f"trying {len(self.failed)} set-aside clip(s) again", flush=True)
        self.failed = set()
        self.status["set_aside"] = 0

    # status for the control page ---------------------------------------------
    def write_status(self):
        """Write upstream_status.json for the control page."""
        self.status["updated"] = int(time.time())
        self.status["connected"] = self.client.is_connected()
        tmp = self.status_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.status, f)
        os.replace(tmp, self.status_path)

    # MQTT --------------------------------------------------------------------
    # (paho calls these with positional arguments; unused ones start with _)
    def on_connect(self, _client, _userdata, _flags, rc, _properties=None):
        """Connected, or refused, by the cloud broker."""
        ok = connected_ok(rc)
        print(f"cloud broker {self.status['broker']}: "
              f"{'connected' if ok else 'refused: ' + str(rc)}", flush=True)
        if not ok:
            self.status["last_error"] = f"connection refused: {rc}"
        else:
            # a fresh connection: failures before it do not count
            self.tries.clear()

    def on_disconnect(self, _client, _userdata, *_args):
        """Connection lost (paho reconnects by itself)."""
        print("cloud broker: disconnected - will reconnect", flush=True)

    def on_connect_fail(self, _client, _userdata, *_args):
        """No connection: no network, or TLS failed (certificate expired,
        clock wrong, ...)."""
        self.status["last_error"] = ("cannot connect (no internet, or "
                                     "TLS/certificate/clock problem)")

    # clips -------------------------------------------------------------------
    def waiting_clips(self):
        """(key, path) of every saved clip not yet uploaded, oldest first."""
        out = []
        try:
            stations = sorted(os.listdir(CLIPS))
        except FileNotFoundError:
            return out
        for st in stations:
            sdir = os.path.join(CLIPS, st)
            if not STATION_RE.match(st) or not os.path.isdir(sdir):
                continue
            for day in sorted(os.listdir(sdir)):
                ddir = os.path.join(sdir, day)
                if not os.path.isdir(ddir):
                    continue
                for name in os.listdir(ddir):
                    key = f"{st}/{day}/{name}"
                    if (CLIP_RE.match(name) and key not in self.sent
                            and key not in self.failed):
                        out.append((name, key, os.path.join(ddir, name)))
        out.sort()                     # by clip name = date and time
        return [(k, p) for _, k, p in out]

    def publish_clip(self, topic, path):
        """Publish one clip and wait for the broker's confirmation. Returns
        its size; raises if it was not confirmed."""
        # regular files only, never through a symlink (this runs as root)
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                raise OSError("not a regular file")
            data = f.read()
        info = self.client.publish(topic, data, qos=1)
        info.wait_for_publish(timeout=60)
        if not info.is_published():
            raise RuntimeError(
                "no confirmation from the cloud broker within 60 s")
        return len(data)

    def upload_round(self):
        """Upload the waiting clips, oldest first (up to MAX_PER_ROUND)."""
        todo = self.waiting_clips()
        self.status["waiting"] = len(todo)
        if not todo or not self.client.is_connected():
            return
        for key, path in todo[:MAX_PER_ROUND]:
            station, _, name = key.split("/", 2)
            topic = (f"{self.conf['BASE_TOPIC']}/"
                     f"{self.conf['STATION_PREFIX']}{station}/{name}")
            try:
                size = self.publish_clip(topic, path)
            except Exception as e:  # pylint: disable=broad-except
                n = self.tries[key] = self.tries.get(key, 0) + 1
                self.status["last_error"] = (f"{name}: {e} "
                                             f"(try {n} of {MAX_TRIES})")
                print(f"upload of {key} failed: {e} - try {n} of {MAX_TRIES}",
                      flush=True)
                if n >= MAX_TRIES:
                    self.set_aside(key, str(e)[:200])
                self.new_client()     # drop the clip from the client's queue
                self.client.connect_async(self.conf["HOST"],
                                          int(self.conf["PORT"]),
                                          keepalive=60)
                self.client.loop_start()
                return
            self.mark_sent(key)
            self.status.update(last_sent=key, last_sent_at=int(time.time()),
                               sent_total=len(self.sent), last_error=None)
            self.status["waiting"] -= 1
            print(f"uploaded {key} ({size} B)", flush=True)
            self.write_status()

    def run(self):
        """The service: an upload round every INTERVAL_S, for ever."""
        self.client.connect_async(self.conf["HOST"], int(self.conf["PORT"]),
                                  keepalive=60)
        self.client.loop_start()
        print(f"uploading clips from {CLIPS} to {self.status['broker']} as "
              f"{self.conf['BASE_TOPIC']}/{self.conf['STATION_PREFIX']}"
              "<station>/<clip>", flush=True)
        while True:
            try:
                self.retry_set_aside()
                self.upload_round()
            except Exception as e:  # pylint: disable=broad-except
                self.status["last_error"] = str(e)
                print(f"round failed: {e}", flush=True)
            try:
                self.write_status()
            except OSError as e:
                print(f"cannot write status: {e}", flush=True)
            time.sleep(INTERVAL_S)


def check(conf):
    """Connect, wait for the broker's answer, disconnect. Publishes
    nothing."""
    result = {}
    # own client id: the same id as the running service would push it off
    # the broker
    c = make_client(dict(conf, CLIENT_ID=conf["CLIENT_ID"] + "-check"))

    def on_connect(_client, _userdata, _flags, rc, _properties=None):
        result["rc"] = rc
    c.on_connect = on_connect
    try:
        c.connect(conf["HOST"], int(conf["PORT"]), keepalive=30)
    except (OSError, ssl.SSLError) as e:
        print(f"  FAIL  cannot reach {conf['HOST']}:{conf['PORT']}: {e}")
        return 1
    c.loop_start()
    end = time.time() + 15
    while "rc" not in result and time.time() < end:
        time.sleep(0.2)
    c.loop_stop()
    c.disconnect()
    rc = result.get("rc")
    ok = rc is not None and connected_ok(rc)
    answer = ("accepted the hub's certificates" if ok
              else f"refused ({rc})")
    print(f"  {'OK  ' if ok else 'FAIL'}  cloud broker "
          f"{conf['HOST']}:{conf['PORT']}: {answer}")
    return 0 if ok else 1


def main():
    """Run the service, or --check."""
    p = argparse.ArgumentParser()
    p.add_argument("--check", action="store_true",
                   help="connect once and report, upload nothing")
    a = p.parse_args()
    conf = load_conf(CONF)
    if a.check:
        sys.exit(check(conf))
    Uploader(conf).run()


if __name__ == "__main__":
    main()
