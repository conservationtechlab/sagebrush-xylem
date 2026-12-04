#!/bin/bash
# Set up a SageMic hub (Raspberry Pi, Raspberry Pi OS 64-bit) from a fresh SD card:
#   DHCP + time server for the HaLow network, Mosquitto (MQTT broker) and Node-RED
#   (saves clips, confirms them to the stations, control page, commands, updates).
# See README.md for the SD card preparation and docs/TESTING_HUB.txt for the tests.
#
#   sudo bash setup_hub.sh            full setup - asks a few questions; safe to run again
#   sudo bash setup_hub.sh status     everything at a glance
#   sudo bash setup_hub.sh show       the station setup command, with password and key filled in
#   sudo bash setup_hub.sh password editor|page   change the Node-RED editor / control page password
#   sudo bash setup_hub.sh keys       change the update key
#   sudo bash setup_hub.sh wifi off   no Wi-Fi at power-up (use eth1: Starlink or the laptop); 'wifi on' undoes it
#   sudo bash setup_hub.sh upstream   upload clips to the cloud broker (certificates in ./certs first)
#   sudo bash setup_hub.sh tailscale  remote access from the office (add --stations to reach the stations too)
#   sudo bash setup_hub.sh backup     save this site's passwords, keys and certificates (encrypted file)
#   sudo bash setup_hub.sh restore FILE   new or replacement hub: same site, same passwords - stations need no visit
#   sudo bash setup_hub.sh <step>     one step: site packages images uplink firewall dhcp services care upstream tailscale check
#   sudo SITE=2 bash setup_hub.sh     full setup for site 2 without asking
#   sudo bash setup_hub.sh --answers FILE [restore BACKUP]   no questions: the answers come from FILE
#                                     (written by SageMic_Setup on the PC; read once, then deleted)
#   sudo bash setup_hub.sh show --plain          station details as KEY=value lines (for SageMic_Setup)
#   sudo bash setup_hub.sh station-config <station-name>   a station's settings as KEY=value lines
#
# Needs internet for 'packages' and 'images' (a few hundred MB to download).
set -euo pipefail

HUB_NAME="${HUB_NAME:-sagemic-hub}"
IFACE="${IFACE:-eth0}"                      # HaLow side
UPLINK="${UPLINK:-eth1}"                    # USB-Ethernet adapter: Starlink router, or the laptop for maintenance
HUB_DIR=/etc/sagemic-hub                    # site number, logins (shared with the DHCP scripts)
UP_CONF=$HUB_DIR/upstream.conf              # cloud broker settings (root only)
UP_CERTS=$HUB_DIR/certs                     # its certificates (root only)
SETTINGS_FILE=$HUB_DIR/hub.conf
USERS_FILE=$HUB_DIR/mqtt-users.json         # MQTT logins (root only)
APP=/opt/sagemic-hub                        # docker-compose.yml, hub.env, nodered/, mosquitto/
MQ_DIR=$APP/mosquitto                       # Mosquitto's config, passwd and acl (made from USERS_FILE)
MQ_UID=1883                                 # the user Mosquitto runs as inside its container
DATA=/srv/sagemic                           # clips, csv logs, update packages
UP_LOGS=/var/lib/sagemic-upstream           # the uploader's logs (root only; Node-RED cannot change them)
NR_UID=1000                                 # the user Node-RED runs as inside its container
BROKER_NODE=sm00000000broker                # the MQTT broker node's id in flows.json
DIR="$(cd "$(dirname "$0")" && pwd)"
DHCP="$DIR/dhcp/install_dhcp_server.sh"
SITE_GIVEN="${SITE:-}"                      # SITE=... on the command line skips the question

[[ $EUID -eq 0 ]] || { echo "Run with sudo:  sudo bash setup_hub.sh ${1:-}"; exit 1; }
umask 022

ok()   { echo "  OK    $*"; }
warn() { echo "  WARN  $*"; }
fail() { echo "  FAIL  $*"; }
title() { echo; echo "===== $*"; }
compose() { (cd "$APP" && docker compose "$@"); }
saved_site() { sed -n 's/^SITE=//p' "$SETTINGS_FILE" 2>/dev/null | tail -1 || true; }
env_value() { sed -n "s/^$1=//p" "$APP/hub.env" 2>/dev/null | tail -1 || true; }
randpw() { od -An -tx1 -N12 /dev/urandom | tr -d ' \n'; }
mqtt_pw() {   # login name -> password, from the logins file
  python3 -c "import json,sys; print(next(u['password'] for u in json.load(open(sys.argv[1])) if u['user']==sys.argv[2]))" \
    "$USERS_FILE" "$1" 2>/dev/null || true
}
# test login for mosquitto_pub/sub: from root's options files (written by write_logins), never
# on the command line where any user on the hub could read it with ps
MQ_OPTS=/root/.config
no_answer() { echo >&2; echo "  FAIL  no answer (session closed?) - stopped; nothing half-written." >&2; exit 1; }
# answers file (SageMic_Setup on the PC): every question is answered from it, none is asked
declare -A ANS=()
ANSWERS=0
load_answers() {   # FILE with KEY=value lines; read once, then deleted (it holds passwords)
  local f="$1" line k
  [[ -f "$f" ]] || { fail "answers file not found: $f"; exit 1; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    k="${line%%=*}"
    case "$k" in
      SITE|ADMIN_PASSWORD|VIEWER_PASSWORD|UPDATE_KEY|WIFI|TAILSCALE|BACKUP_PASSPHRASE|REPLACE_LOGINS)
        ANS[$k]="${line#*=}" ;;
      COMMAND_PASSWORD) ;;   # sent by SageMic_Setup, not used by the hub
      *) rm -f -- "$f"; fail "answers file: unknown line '$k'"; exit 1 ;;
    esac
  done < "$f"
  rm -f -- "$f"
  ANSWERS=1
}
answer() { printf '%s' "${ANS[$1]:-}"; }
repair_dpkg() {   # a setup cut off during a package install (e.g. a dropped SSH connection)
                  # leaves dpkg unfinished, and apt then refuses to go on: finish it first
  [[ -n "$(dpkg --audit 2>/dev/null)" ]] || [[ -n "$(ls -A /var/lib/dpkg/updates 2>/dev/null)" ]] || return 0
  echo "  finishing a package installation that was cut off (dpkg --configure -a) ..."
  if DEBIAN_FRONTEND=noninteractive dpkg --configure -a >/dev/null 2>&1 \
     && DEBIAN_FRONTEND=noninteractive apt-get install -y -f >/dev/null 2>&1; then
    ok "unfinished package installation completed"
  else
    warn "could not finish it - run  sudo dpkg --configure -a  and look at its messages, then run the setup again"
  fi
}
ensure_tmux() {   # first thing the setup installs: keeps a setup over SSH running when the connection drops
  repair_dpkg
  command -v tmux >/dev/null && return 0
  echo "  installing tmux (keeps the setup running if an SSH connection drops) ..."
  if apt-get install -y tmux >/dev/null 2>&1 || { apt-get update >/dev/null 2>&1 && apt-get install -y tmux >/dev/null 2>&1; }
  then ok "tmux installed"; else warn "tmux not installed yet (no internet?) - the 'packages' step tries again"; fi
}

for f in dhcp/install_dhcp_server.sh dhcp/sagemic_dhcp_event.sh docker/docker-compose.yml docker/mosquitto.conf \
         nodered/settings.js nodered/flows.json tools/sagemic-hub-firewall \
         tools/sagemic_upstream.py tools/sagemic_prune.py tools/sagemic-health; do
  [[ -f "$DIR/$f" ]] || { echo "Missing $f in $DIR - clone sagebrush-xylem again (README step 3)"; exit 1; }
done

# ------------------------------------------------------------------ steps
step_site() {
  title "Site number"
  local saved; saved="$(saved_site)"
  SITE="$SITE_GIVEN"
  if [[ -z "$SITE" ]]; then
    echo "  0 = bench / lab (192.168.100.x)   1-99 = field site N (192.168.(100+N).x)"
    read -r -p "  Site number [${saved:-0}]: " SITE || true
    SITE="${SITE:-${saved:-0}}"
  fi
  [[ "$SITE" =~ ^([0-9]|[1-9][0-9])$ ]] || { fail "the site number must be 0-99 (got '$SITE')"; exit 1; }
  [[ -n "$saved" && "$saved" != "$SITE" ]] && warn "site changes from $saved to $SITE: stations get new addresses after a power cycle (unplug 10 s)"
  mkdir -p "$HUB_DIR"; chmod 755 "$HUB_DIR"
  { echo "# Written by setup_hub.sh"; echo "SITE=$SITE"; } > "$SETTINGS_FILE"
  chmod 644 "$SETTINGS_FILE"
  local net="192.168.$((100 + SITE))"
  ok "site $SITE: hub $net.1, gate $net.2, stations $net.50+, station dongles $net.200+"
}

step_packages() {
  title "Packages (internet download)"
  [[ "$(uname -m)" == aarch64 ]] || { fail "needs 64-bit Raspberry Pi OS (this is $(uname -m))"; exit 1; }
  local mem; mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  if (( mem < 1500 )); then fail "only $mem MB memory - needs a Raspberry Pi with 2 GB or more"; exit 1; fi
  ok "$mem MB memory"
  repair_dpkg
  SITE="$SITE" bash "$DHCP" install
  # only what is missing: a re-run on a hub without internet must not stop here
  local p need=()
  for p in mosquitto-clients apache2-utils curl ca-certificates python3 tmux; do
    dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
  done
  if (( ${#need[@]} )); then
    apt-get install -y "${need[@]}" >/dev/null 2>&1 || { apt-get update >/dev/null && apt-get install -y "${need[@]}" >/dev/null; }
  fi
  ok "mosquitto-clients (test tools), apache2-utils (password hashing), tmux (remote setup)"
  if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    echo "  installing Docker from download.docker.com ..."
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
      > /etc/apt/sources.list.d/docker.list
    apt-get update >/dev/null
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
  fi
  systemctl enable --now docker >/dev/null 2>&1
  if [[ -n "${SUDO_USER:-}" ]]; then usermod -aG docker "$SUDO_USER" 2>/dev/null || true; fi
  ok "$(docker --version | cut -d, -f1), $(docker compose version | head -1)"
  ts_install
  ok "$(tailscale version | head -1 | sed 's/^/Tailscale /')"
}

ts_install() {   # Tailscale from pkgs.tailscale.com (signing the hub in is the 'tailscale' step)
  command -v tailscale >/dev/null && return 0
  echo "  installing Tailscale from pkgs.tailscale.com ..."
  local code; code="$(. /etc/os-release && echo "$VERSION_CODENAME")"
  install -m 0755 -d /usr/share/keyrings
  curl -fsSL "https://pkgs.tailscale.com/stable/debian/$code.noarmor.gpg" -o /usr/share/keyrings/tailscale-archive-keyring.gpg \
    && curl -fsSL "https://pkgs.tailscale.com/stable/debian/$code.tailscale-keyring.list" -o /etc/apt/sources.list.d/tailscale.list \
    && apt-get update >/dev/null && apt-get install -y tailscale >/dev/null \
    || { fail "Tailscale not installed - needs internet"; exit 1; }
}

install_app_files() {
  mkdir -p "$APP/nodered" "$MQ_DIR" "$DATA/clips" "$DATA/updates"
  cp "$DIR/docker/docker-compose.yml" "$APP/docker-compose.yml"
  install -m 644 "$DIR/docker/mosquitto.conf" "$MQ_DIR/mosquitto.conf"
  echo "TZ=$(timedatectl show -p Timezone --value 2>/dev/null || echo America/Los_Angeles)" > "$APP/.env"
  [[ -f "$DATA/clips/detections.csv" ]] || \
    echo "received_at,device,date,time,species,confidence,bytes,path" > "$DATA/clips/detections.csv"
  [[ -f "$DATA/clips/status_log.csv" ]] || \
    echo "received_at,device,ip,pi_time,cpu_temp_c,disk_free_gb,clips_today,unsent,undelivered,warnings" > "$DATA/clips/status_log.csv"
  ( umask 077; [[ -f "$APP/hub.env" ]] || : > "$APP/hub.env" )
  chown -R "$NR_UID:$NR_UID" "$DATA" "$APP/nodered"
}

step_images() {
  title "Container images (internet download)"
  command -v docker >/dev/null || { fail "Docker not installed - run the 'packages' step first"; exit 1; }
  install_app_files
  if compose pull; then ok "images downloaded"
  else
    # no internet: fine on a re-run, as long as every image is already on the hub
    local img missing=0
    for img in $(compose config --images 2>/dev/null); do
      docker image inspect "$img" >/dev/null 2>&1 || { fail "image $img is not on the hub and cannot be downloaded (no internet?)"; missing=1; }
    done
    (( missing )) && exit 1
    warn "images not downloaded (no internet?) - using the ones already on the hub"
  fi
}

# Wi-Fi chip on/off at power-up (dtoverlay=disable-wifi in the boot settings)
boot_config() { if [[ -f /boot/firmware/config.txt ]]; then echo /boot/firmware/config.txt; else echo /boot/config.txt; fi; }
ssh_iface() {   # interface of an SSH session into this Pi ("" if none)
  local a; a="$(ss -Htn state established '( sport = :22 )' 2>/dev/null | awk '{print $3}' \
                | sed -E 's/^\[(::ffff:)?//; s/\]?:22$//' | head -1)"
  [[ -n "$a" ]] && ip -4 -o addr show | awk -v a="$a" '$4 ~ "^"a"/" {print $2; exit}'
}
wifi_set() {   # off|on
  local cfg; cfg="$(boot_config)"
  if [[ "$1" == off ]]; then
    grep -q '^dtoverlay=disable-wifi' "$cfg" || printf '\n[all]\n# SageMic: no Wi-Fi (set by setup script; remove to turn it back on)\ndtoverlay=disable-wifi\n' >> "$cfg"
    if [[ "$(ssh_iface || true)" == wlan0 ]]; then
      echo "  OK    Wi-Fi is off from the next power-up (left on now: you are connected through it)"
    else
      nmcli radio wifi off 2>/dev/null || true
      echo "  OK    Wi-Fi off now and at every power-up"
    fi
  else
    sed -i '/^# SageMic: no Wi-Fi/d; /^dtoverlay=disable-wifi/d' "$cfg"
    nmcli radio wifi on 2>/dev/null || true
    echo "  OK    Wi-Fi allowed again - restart the Pi to switch the chip back on (sudo reboot)"
  fi
}

step_uplink() {
  title "Second Ethernet port $UPLINK"
  # One profile for both: asks for an address (Starlink router's DHCP) and
  # always also has a link-local 169.254.x.x address. A laptop cabled straight
  # in gives itself a 169.254 address too, so it reaches the hub as
  # sagemic-hub.local without any settings. The hub never hands out addresses here.
  # IPv6 only link-local: an internet IPv6 address from Starlink would make SSH
  # reachable from outside.
  local con=sagemic-uplink
  nmcli -t -f NAME con show | grep -qx "$con" || nmcli con add type ethernet ifname "$UPLINK" con-name "$con" >/dev/null
  nmcli con mod "$con" connection.interface-name "$UPLINK" connection.autoconnect yes \
    connection.autoconnect-priority 10 ipv4.method auto ipv4.dhcp-timeout infinity ipv6.method link-local
  nmcli con mod "$con" ipv4.link-local enabled 2>/dev/null || true
  ok "$UPLINK settings initialized"
  # other Ethernet profiles must not grab the adapter
  local n
  while IFS=: read -r n t; do
    [[ "$t" == 802-3-ethernet && "$n" != "$con" ]] || continue
    [[ "$(nmcli -g connection.interface-name con show "$n" 2>/dev/null)" == "" ]] && \
      nmcli con mod "$n" connection.interface-name "$IFACE" 2>/dev/null || true
  done < <(nmcli -t -f NAME,TYPE con show 2>/dev/null)
  if ip link show "$UPLINK" >/dev/null 2>&1; then
    # only when not already up: restarting it would drop a session over Starlink / Tailscale
    [[ "$(nmcli -g GENERAL.STATE con show "$con" 2>/dev/null)" == activated ]] || nmcli con up "$con" >/dev/null 2>&1 || true
    ok "$UPLINK present: $(ip -4 -br addr show "$UPLINK" | awk '{$1=$2=""; print $0}' | xargs || true)"
  fi
}

step_firewall() {
  title "MQTT firewall"
  install -m 755 "$DIR/tools/sagemic-hub-firewall" /usr/local/sbin/sagemic-hub-firewall
  # Before docker: the broker never starts unprotected (at setup or at boot)
  cat > /etc/systemd/system/sagemic-hub-firewall.service <<EOF
[Unit]
Description=SageMic hub firewall (MQTT only from $IFACE)
Before=docker.service
Wants=network-pre.target
After=network-pre.target

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=HALOW_IFACE=$IFACE
ExecStart=/usr/local/sbin/sagemic-hub-firewall
ExecStop=/usr/local/sbin/sagemic-hub-firewall --off

[Install]
WantedBy=multi-user.target docker.service
EOF
  systemctl daemon-reload
  systemctl enable sagemic-hub-firewall >/dev/null 2>&1
  systemctl restart sagemic-hub-firewall
  ok "the broker only accepts the stations (HaLow, $IFACE) and Node-RED on the hub"
}

step_dhcp() {
  title "DHCP and time server (site $SITE)"
  # dhcp/install_dhcp_server.sh explains every step when run by hand; here only
  # its problems (WARN/FAIL) are shown, then one line per result.
  local s out
  for s in ip dhcp time; do
    if ! out="$(SITE="$SITE" bash "$DHCP" "$s")"; then
      echo "$out"; fail "DHCP step '$s' failed - see above"; exit 1
    fi
    grep -E '^ *(WARN|FAIL) ' <<<"$out" || true
    if [[ $s == dhcp ]]; then grep -E '^ *OK +[1-9][0-9]* reservation' <<<"$out" || true; fi
  done
  ok "$IFACE (HaLow side) set to 192.168.$((100 + SITE)).1"
  ok "DHCP running"
  ok "time server running"
}

ask_password() {   # prompt ($1), answers key ($2) -> prints only the bcrypt hash; prompts go to stderr
  local p1 p2
  if (( ANSWERS )); then
    p1="${ANS[${2:-none}]:-}"
    (( ${#p1} >= 8 )) || { fail "answers file: ${2:-?} missing or shorter than 8 characters" >&2; exit 1; }
  else
  while true; do
    read -r -s -p "  $1 (8+ characters): " p1 || no_answer; echo >&2
    read -r -s -p "  Same password again: " p2 || no_answer; echo >&2
    [[ "$p1" == "$p2" ]] || { echo "  The two passwords differ - try again." >&2; continue; }
    (( ${#p1} >= 8 )) || { echo "  At least 8 characters - try again." >&2; continue; }
    break
  done
  fi
  # -i: password on stdin, not in the process list; $2y$ and $2b$ are the same bcrypt
  htpasswd -niBC 10 "" <<<"$p1" | tr -d ':\n' | sed 's/^\$2y\$/$2b$/'
}

current_hash() {   # admin | page -> the bcrypt hash in the installed settings.js ("" if none)
  local f="$APP/nodered/settings.js"
  [[ -f "$f" ]] || return 0
  if [[ "$1" == admin ]]; then sed -n 's/.*password: "\(\$2[aby]\$[^"]*\)".*/\1/p' "$f" | head -1
  else sed -n 's/.*httpNodeAuth:.*pass: "\(\$2[aby]\$[^"]*\)".*/\1/p' "$f" | head -1; fi
}

write_settings() {   # editor (admin) bcrypt hash, control page (viewer) bcrypt hash
  local cur="$APP/nodered/settings.js"
  sed -e "s|__ADMIN_HASH__|$1|g" -e "s|__PAGE_HASH__|$2|g" "$DIR/nodered/settings.js" > "$cur.tmp"
  mv "$cur.tmp" "$cur"
  chown "$NR_UID:$NR_UID" "$cur"; chmod 600 "$cur"
}

ask_keys() {   # Enter keeps the current value (a new key would cut every station off updates)
  local key cur_key
  cur_key="$(env_value SAGEMIC_UPDATE_KEY)"
  if (( ANSWERS )); then   # UPDATE_KEY: empty/keep = keep (or new on a new hub), new = new, else the key
    key="$(answer UPDATE_KEY)"
    if [[ ( -z "$key" || "$key" == keep ) && -n "$cur_key" ]]; then key="$cur_key"
    elif [[ -z "$key" || "$key" == keep || "$key" == new ]]; then key="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"; ok "new update key made"; fi
    [[ "$key" =~ ^[A-Za-z0-9_-]{16,}$ ]] || { fail "answers file: UPDATE_KEY must be 16+ letters, digits, - or _"; exit 1; }
  else
  echo "  Update key: the same secret as UPDATE: KEY in each station's config.yaml"
  echo "  (letters, digits, - and _, 16 or more)."
  if [[ -n "$cur_key" ]]; then
    echo "  Enter = keep the current one (...${cur_key: -4}); type  new  for a new one"
    echo "  (every station then needs the new key)."
  else
    echo "  Press Enter to make a new one."
  fi
  while true; do
    read -r -p "  Update key: " key || no_answer
    if [[ -z "$key" && -n "$cur_key" ]]; then key="$cur_key"
    elif [[ -z "$key" || "$key" == new ]]; then key="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"; echo "  New update key: $key"; fi
    [[ "$key" =~ ^[A-Za-z0-9_-]{16,}$ ]] && break
    echo "  Not valid - 16+ letters, digits, - or _."
  done
  fi
  ( umask 077; cat > "$APP/hub.env" <<EOF
# Written by setup_hub.sh - read by Node-RED
SAGEMIC_SITE=$SITE
SAGEMIC_HUB_NET=192.168.$((100 + SITE)).
SAGEMIC_UPDATE_KEY=$key
EOF
  )
  echo "  (sudo bash setup_hub.sh show  prints these again when you set up a station)"
}

write_logins() {   # MQTT logins: keep existing passwords, make missing ones
  local nr st ad
  # A logins file that exists but cannot be read (e.g. emptied when the card was
  # full) must not be replaced by new passwords: every station would be locked out.
  if [[ -e "$USERS_FILE" ]] && ! python3 -c "import json,sys; u=json.load(open(sys.argv[1])); assert isinstance(u, list) and u" "$USERS_FILE" 2>/dev/null; then
    fail "$USERS_FILE is damaged. Stopped so the station password is not replaced."
    fail "Restore it from a backup (or, to start over with NEW passwords for every station: sudo rm $USERS_FILE)"
    exit 1
  fi
  nr="$(mqtt_pw sagemic-hub-nodered)"; st="$(mqtt_pw sagemic-station)"; ad="$(mqtt_pw sagemic-hub-admin)"
  ( umask 077; python3 - "$USERS_FILE" "${nr:-$(randpw)}" "${st:-$(randpw)}" "${ad:-$(randpw)}" <<'PYEOF'
import json, sys
path, nr, st, ad = sys.argv[1:]
# Mosquitto topic rules (acl file): "write" = may publish, "read" = may subscribe.
# Stations cannot publish confirmations (ack), commands or update requests, so a
# station - or anyone holding the station password - cannot make another station
# delete clips or run commands.
ALL = ["readwrite #"]
station = [
    "write sagemic/+/+",                         # its clips: sagemic/<station>/<clip>.flac
    "write sagemic/_ctl/+/status",
    "write sagemic/_ctl/+/online",
    "write sagemic/_ctl/+/describe",             # what the control page shows for it
    "write sagemic/_ctl/+/reply",
    "write sagemic/_ctl/+/update/progress",
    "write sagemic/_ctl/+/update/state",
    "read sagemic/_ctl/receiver/#",              # hub presence
    "read sagemic/_ctl/+/cmd",
    "read sagemic/_ctl/+/ack",
    "read sagemic/_ctl/+/update/request",
    "read sagemic/_ctl/+/model/chunk",           # model parts (sent one station at a time)
    "read sagemic/_ctl/+/status",
]
users = [
    {"name": "SageMic hub Node-RED", "user": "sagemic-hub-nodered", "password": nr, "acl": ALL},
    {"name": "SageMic hub tests", "user": "sagemic-hub-admin", "password": ad, "acl": ALL},
    {"name": "SageMic stations", "user": "sagemic-station", "password": st, "acl": station},
]
import os
with open(path + ".tmp", "w") as f:                  # write fully, then swap in
    json.dump(users, f, indent=1)
    f.flush()
    os.fsync(f.fileno())
os.replace(path + ".tmp", path)
PYEOF
  )
  # Node-RED's MQTT login (plain JSON, readable only by Node-RED's user)
  ( umask 077; printf '{"%s": {"user": "sagemic-hub-nodered", "password": "%s"}}\n' "$BROKER_NODE" \
      "$(mqtt_pw sagemic-hub-nodered)" > "$APP/nodered/flows_cred.json" )
  chown "$NR_UID:$NR_UID" "$APP/nodered/flows_cred.json"
  # mosquitto_pub / mosquitto_sub defaults (the test login), handy for checks by hand
  local home cfg
  for home in /root "$(getent passwd "${SUDO_USER:-pi}" | cut -d: -f6)"; do
    [[ -d "$home" ]] || continue
    for cfg in mosquitto_pub mosquitto_sub; do
      mkdir -p "$home/.config"
      ( umask 077; printf -- '-h localhost\n-u sagemic-hub-admin\n-P %s\n' "$(mqtt_pw sagemic-hub-admin)" > "$home/.config/$cfg" )
      [[ "$home" == /root ]] || chown -R "${SUDO_USER:-pi}:" "$home/.config"
    done
  done
  write_mosquitto_logins
}

write_mosquitto_logins() {   # USERS_FILE -> Mosquitto's passwd (hashed) and acl
  mkdir -p "$MQ_DIR"
  ( umask 077; python3 - "$USERS_FILE" "$MQ_DIR" <<'PYEOF'
import json, os, sys
users, d = json.load(open(sys.argv[1])), sys.argv[2]
with open(os.path.join(d, "acl.new"), "w") as f:
    f.write("# Written by setup_hub.sh from /etc/sagemic-hub/mqtt-users.json\n")
    for u in users:
        f.write("\nuser %s\n" % u["user"])
        for rule in u.get("acl", []):
            f.write("topic %s\n" % rule)
# plain "user:password" lines, hashed in place below by mosquitto_passwd -U
with open(os.path.join(d, "passwd.new"), "w") as f:
    for u in users:
        f.write("%s:%s\n" % (u["user"], u["password"]))
PYEOF
  )
  # hashed with Mosquitto's own tool, from its image (passwords never on a command line)
  if ! compose run --rm --no-deps --entrypoint mosquitto_passwd mosquitto -U /mosquitto/config/passwd.new >/dev/null 2>&1 \
     || grep -q ':[^$]' "$MQ_DIR/passwd.new"; then
    rm -f "$MQ_DIR/passwd.new" "$MQ_DIR/acl.new"
    fail "could not hash the MQTT passwords for Mosquitto (image missing? run the 'images' step)"; exit 1
  fi
  chown "$MQ_UID:$MQ_UID" "$MQ_DIR/passwd.new" "$MQ_DIR/acl.new"
  chmod 600 "$MQ_DIR/passwd.new" "$MQ_DIR/acl.new"
  mv "$MQ_DIR/passwd.new" "$MQ_DIR/passwd"; mv "$MQ_DIR/acl.new" "$MQ_DIR/acl"
}

hub_software() {   # which commit of the hub folder is installed -> hub_version.json (control page)
  # the hub is a folder of the sagebrush-xylem repository: git runs as root on pi's copy, so
  # the copy's top folder (found from the real path, ~/SageMicHub is a link) is marked safe;
  # the commit and local changes are those of the hub folder only ("-- .")
  local top; top="$(cd "$DIR" && pwd -P)"
  while [[ "$top" != / && ! -e "$top/.git" ]]; do top="$(dirname "$top")"; done
  local g=(git -c safe.directory="$top" -C "$DIR") commit="" date="" tag="" changed=false
  if command -v git >/dev/null && "${g[@]}" rev-parse --git-dir >/dev/null 2>&1; then
    commit="$("${g[@]}" log -1 --format=%h -- . 2>/dev/null || true)"
    date="$("${g[@]}" log -1 --format=%cs -- . 2>/dev/null || true)"
    tag="$("${g[@]}" describe --tags --exact-match 2>/dev/null || true)"
    [[ -z "$("${g[@]}" status --porcelain --untracked-files=no -- . 2>/dev/null)" ]] || changed=true
  fi
  mkdir -p "$DATA"
  python3 - "$DATA/hub_version.json" "$commit" "$date" "$tag" "$changed" <<'PY'
import json, os, sys, time
path, commit, date, tag, changed = sys.argv[1:]
with open(path + ".tmp", "w") as f:
    json.dump({"commit": commit, "date": date, "tag": tag, "changed": changed == "true",
               "installed": int(time.time())}, f)
os.replace(path + ".tmp", path)
PY
  chmod 644 "$DATA/hub_version.json"
  local extra=""
  [[ "$changed" == true ]] && extra=" - with local changes (not on GitHub)"
  if [[ -z "$commit" ]]; then warn "hub software: not a git copy of sagebrush-xylem - version unknown"
  else ok "hub software: ${tag:+$tag, }commit $commit ($date)$extra"; fi
}

step_services() {
  title "MQTT broker (Mosquitto) and Node-RED"
  command -v docker >/dev/null || { fail "Docker not installed - run the 'packages' step first"; exit 1; }
  install_app_files
  # secrets: asked once, kept on re-runs
  if [[ -z "$(env_value SAGEMIC_UPDATE_KEY)" ]]; then ask_keys
  else sed -i "s/^SAGEMIC_SITE=.*/SAGEMIC_SITE=$SITE/; s/^SAGEMIC_HUB_NET=.*/SAGEMIC_HUB_NET=192.168.$((100 + SITE))./" "$APP/hub.env"; fi
  local hash
  local page
  hash="$(current_hash admin || true)"; page="$(current_hash page || true)"
  [[ -n "$hash" ]] || hash="$(ask_password "Password for the Node-RED Editor" ADMIN_PASSWORD)"
  if [[ -z "$page" || "$page" == "$hash" ]]; then     # new hub, or one from before the two logins
    page="$(ask_password "Password for the Node-RED Control Page" VIEWER_PASSWORD)"
  fi
  write_settings "$hash" "$page"
  ok "Node-RED settings (login: admin)"
  write_logins
  ok "MQTT logins prepared (Node-RED, stations, tests)"
  # flows: replace with this package's version, keeping a copy of the old one
  local flows="$APP/nodered/flows.json"
  if [[ -f "$flows" ]] && ! cmp -s "$flows" "$DIR/nodered/flows.json"; then
    cp "$flows" "$flows.bak-$(date +%Y%m%d-%H%M%S)"
    warn "flows.json replaced with this package's version (old one kept as flows.json.bak-...)"
  fi
  cp "$DIR/nodered/flows.json" "$flows"
  hub_software
  chown "$NR_UID:$NR_UID" "$flows"
  compose up -d --remove-orphans
  compose restart mosquitto >/dev/null 2>&1 || true   # load the logins just written
  local i ready=0
  for i in $(seq 36); do
    if XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_pub -h localhost -p 1883 -i sagemic-setup-check -t sagemic/_ctl/setup -m ok -q 1 2>/dev/null; then
      ready=1; break
    fi
    sleep 5
  done
  (( ready )) && ok "Mosquitto accepts MQTT logins on port 1883" \
    || { fail "Mosquitto refuses the test login on 1883 - see: cd $APP && sudo docker compose logs --tail 50 mosquitto"; exit 1; }
  compose restart nodered >/dev/null 2>&1 || true     # pick up the new flows and login
  ready=0
  for i in $(seq 24); do
    if curl -s -o /dev/null http://localhost:1880/; then ready=1; break; fi
    sleep 5
  done
  (( ready )) && ok "Node-RED running on port 1880" || warn "Node-RED not answering yet on port 1880"
}

up_value() { sed -n "s/^$1=//p" "$UP_CONF" 2>/dev/null | tail -1 || true; }

step_care() {
  title "Looking after itself: clean-up, self-check, watchdog"
  # 1. storage clean-up (deletes only clips the cloud broker has confirmed)
  install -m 755 "$DIR/tools/sagemic_prune.py" /usr/local/sbin/sagemic-prune
  [[ -f "$HUB_DIR/prune.conf" ]] || cat > "$HUB_DIR/prune.conf" <<'EOF'
# sagemic-prune: deletes only clips the cloud broker has confirmed (upstream_sent.log)
KEEP_DAYS=30         # uploaded clips are kept this long on the hub
LOW_FREE_GB=4        # below this, uploaded clips go oldest first, whatever their age...
TARGET_FREE_GB=6     # ...until this much is free
ROTATE_MB=50         # detections.csv / status_log.csv start a new file at this size
EOF
  # 2. self-check every 5 minutes, repairs a stuck broker / Node-RED
  install -m 755 "$DIR/tools/sagemic-health" /usr/local/sbin/sagemic-health
  local name desc cmd every limit
  while IFS='|' read -r name desc cmd every limit; do
    cat > "/etc/systemd/system/$name.service" <<EOF
[Unit]
Description=$desc

[Service]
Type=oneshot
ExecStart=$cmd
TimeoutStartSec=$limit
EOF
    cat > "/etc/systemd/system/$name.timer" <<EOF
[Unit]
Description=$desc (timer)

[Timer]
OnBootSec=10min
OnUnitActiveSec=$every
Persistent=true

[Install]
WantedBy=timers.target
EOF
  done <<'EOF'
sagemic-prune|SageMic hub: delete uploaded clips when old or space is low|/usr/bin/python3 /usr/local/sbin/sagemic-prune|1h|30min
sagemic-health|SageMic hub: self-check and repair|/usr/local/sbin/sagemic-health|5min|4min
EOF
  # 3. hardware watchdog: the Pi restarts itself if the system hangs
  #    (15 s: the Pi's watchdog accepts at most about 15 s - a longer value leaves it off)
  mkdir -p /etc/systemd/system.conf.d
  printf '[Manager]\nRuntimeWatchdogSec=15s\nRebootWatchdogSec=2min\n' > /etc/systemd/system.conf.d/sagemic-watchdog.conf
  systemctl daemon-reload
  systemctl daemon-reexec
  systemctl enable --now sagemic-prune.timer sagemic-health.timer >/dev/null 2>&1
  ok "clean-up installed"
  ok "self-check installed"
  ok "hardware watchdog installed"
  [[ -f "$UP_CONF" ]] || warn "no cloud upload set up: the clean-up deletes nothing (only uploaded clips are deleted)"
}

step_upstream() {
  title "Upload clips to the cloud broker"
  local src="$DIR/certs" crt key ca n host port topic fresh=""
  # certificates: from ./certs (copied there with WinSCP or scp) or the ones installed before
  if compgen -G "$src/*.key" >/dev/null; then
    fresh=1
    mapfile -t key < <(find "$src" -maxdepth 1 -type f -name '*.key')
    # the CA is the certificate that signed itself; the other one is the hub's
    crt=(); ca=()
    for n in "$src"/*.crt "$src"/*.pem; do
      [[ -f "$n" ]] && openssl x509 -in "$n" -noout >/dev/null 2>&1 || continue
      if [[ "$(openssl x509 -in "$n" -noout -subject | cut -d= -f2-)" == "$(openssl x509 -in "$n" -noout -issuer | cut -d= -f2-)" ]]
      then ca+=("$n"); else crt+=("$n"); fi
    done
    if (( ${#crt[@]} != 1 || ${#key[@]} != 1 || ${#ca[@]} != 1 )); then
      fail "$src needs exactly one client certificate (*.crt), its key (*.key) and the CA (e.g. rootCA.pem)"
      fail "found: ${#crt[@]} .crt, ${#key[@]} .key, ${#ca[@]} CA file(s)"; exit 1
    fi
    if [[ "$(openssl x509 -in "${crt[0]}" -noout -pubkey | sha256sum)" != "$(openssl pkey -in "${key[0]}" -pubout | sha256sum)" ]]; then
      fail "$(basename "${key[0]}") does not belong to $(basename "${crt[0]}")"; exit 1
    fi
    if ! openssl verify -CAfile "${ca[0]}" "${crt[0]}" >/dev/null 2>&1; then
      fail "$(basename "${crt[0]}") was not issued by $(basename "${ca[0]}")"; exit 1
    fi
    install -d -m 700 "$UP_CERTS"
    install -m 600 "${crt[0]}" "$UP_CERTS/client.crt"
    install -m 600 "${key[0]}" "$UP_CERTS/client.key"
    install -m 644 "${ca[0]}"  "$UP_CERTS/ca.pem"
  elif [[ ! -s "$UP_CERTS/client.crt" ]]; then
    fail "no certificates: copy the client .crt, its .key and the CA .pem to $src, then run this again"; exit 1
  fi
  ok "certificates installed (valid until $(openssl x509 -in "$UP_CERTS/client.crt" -noout -enddate | cut -d= -f2 | awk '{print $1" "$2" "$4}'))"
  openssl x509 -in "$UP_CERTS/client.crt" -noout -checkend $((60 * 86400)) >/dev/null \
    || warn "the certificate expires within 60 days - ask for a new one"
  # broker settings: command line, else the saved ones, else the defaults
  host="${UPSTREAM_HOST:-$(up_value HOST)}"; host="${host:-132.249.238.9}"
  port="${UPSTREAM_PORT:-$(up_value PORT)}"; port="${port:-8883}"
  topic="${UPSTREAM_TOPIC:-$(up_value BASE_TOPIC)}"; topic="${topic:-sagemic}"
  # site in front of the station name, so two sites' canyon_north do not mix on the NAS
  local prefix
  if [[ -n "${UPSTREAM_STATION_PREFIX+set}" ]]; then prefix="$UPSTREAM_STATION_PREFIX"
  elif grep -q '^STATION_PREFIX=' "$UP_CONF" 2>/dev/null && ! [[ "$(up_value STATION_PREFIX)" =~ ^site[0-9]+-$ ]]
  then prefix="$(up_value STATION_PREFIX)"          # chosen by hand: keep it
  else prefix="site${SITE:-0}-"; fi                 # the default follows the site number
  [[ "$prefix" =~ ^[A-Za-z0-9_.-]*$ ]] || { fail "UPSTREAM_STATION_PREFIX: only letters, digits and _ . -"; exit 1; }
  ( umask 077; cat > "$UP_CONF" <<EOF
# Written by setup_hub.sh - cloud broker for sagemic-upstream
HOST=$host
PORT=$port
BASE_TOPIC=$topic
# put in front of each station name in the cloud topic = its folder on the NAS
STATION_PREFIX=$prefix
CLIENT_ID=sagemic-hub-site${SITE:-0}-$(head -c 8 /etc/machine-id 2>/dev/null || hostname)
CA=$UP_CERTS/ca.pem
CERT=$UP_CERTS/client.crt
KEY=$UP_CERTS/client.key
EOF
  )
  apt-get install -y python3-paho-mqtt >/dev/null 2>&1 || true
  python3 -c 'import paho.mqtt.client' 2>/dev/null \
    || { fail "python3-paho-mqtt is not installed (needs internet once): sudo apt install python3-paho-mqtt"; exit 1; }
  install -m 755 "$DIR/tools/sagemic_upstream.py" /usr/local/sbin/sagemic-upstream
  cat > /etc/systemd/system/sagemic-upstream.service <<EOF
[Unit]
Description=SageMic hub: upload clips to the cloud broker
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/sbin/sagemic-upstream
Environment=PYTHONUNBUFFERED=1
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  if /usr/bin/python3 /usr/local/sbin/sagemic-upstream --check; then :; else
    warn "no connection to the cloud broker right now (no internet?) - clips wait and go up once it is reachable"
  fi
  systemctl enable sagemic-upstream >/dev/null 2>&1
  systemctl restart sagemic-upstream
  sleep 5
  if systemctl is-active --quiet sagemic-upstream; then ok "uploader running"
  else fail "uploader did not start:"; journalctl -u sagemic-upstream -n 15 --no-pager || true; exit 1; fi
  return 0
}

ts_name() { echo "sagemic-hub-site${SITE:-0}"; }

step_tailscale() {   # [--stations]
  title "Remote access from the office (Tailscale)"
  ts_install   # normally already done by the packages step
  systemctl enable --now tailscaled >/dev/null 2>&1
  ok "$(tailscale version | head -1 | sed 's/^/Tailscale /')"
  local args=(--hostname="$(ts_name)")
  if [[ "${1:-}" == --stations ]]; then
    # let office computers reach the stations' network through the hub
    printf 'net.ipv4.ip_forward = 1\n' > /etc/sysctl.d/90-sagemic-tailscale.conf
    sysctl -q -p /etc/sysctl.d/90-sagemic-tailscale.conf
    args+=(--advertise-routes="192.168.$((100 + ${SITE:-0})).0/24")
  fi
  if tailscale status >/dev/null 2>&1; then
    tailscale set "${args[@]}" || { fail "tailscale set failed"; exit 1; }
    ok "already signed in - settings updated"
  else
    # an auth key (TS_AUTHKEY=tskey-... from the admin console) signs in without the link
    [[ -n "${TS_AUTHKEY:-}" ]] && args+=(--authkey="$TS_AUTHKEY")
    echo "  Sign the hub in to your Tailscale account: open the link below on any"
    echo "  computer (your office one is fine) and approve it."
    tailscale up "${args[@]}" || { fail "tailscale up failed"; exit 1; }
  fi
  local ip; ip="$(tailscale ip -4 2>/dev/null | head -1 || true)"
  ok "hub on Tailscale: $(ts_name)  ${ip}"
  echo "        From the office computer (with Tailscale, same account):"
  echo "          http://$(ts_name):1880/sagemic/control   control page"
  echo "          http://$(ts_name):1880                   Node-RED editor"
  echo "          ssh pi@$(ts_name)"
  if [[ "${1:-}" == --stations ]]; then
    echo "        Stations directly (e.g. ssh pi@192.168.$((100 + ${SITE:-0})).50): approve the route"
    echo "        192.168.$((100 + ${SITE:-0})).0/24 for $(ts_name) in the Tailscale admin console (Machines -> Edit route settings)."
  fi
  echo "        In the admin console also choose 'Disable key expiry' for $(ts_name),"
  echo "        or the hub drops off Tailscale after 180 days."
}

step_check() {
  title "Check"
  local bad=0 s got code free
  for s in mosquitto nodered; do
    if compose ps --status running --services 2>/dev/null | grep -qx "$s"; then ok "$s running"
    else fail "$s not running"; bad=1; fi
  done
  got="$( (XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_sub -h localhost -i sagemic-check-sub -t sagemic/_ctl/check -C 1 -W 10 &
           sleep 2; XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_pub -h localhost -i sagemic-check-pub -t sagemic/_ctl/check -m hello -q 1) 2>/dev/null | head -1 || true)"
  if [[ "$got" == hello ]]; then ok "MQTT publish -> subscribe works"; else fail "MQTT test message did not come back"; bad=1; fi
  # no login: HOME/XDG point nowhere so mosquitto_pub skips its default options file
  if HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent \
       mosquitto_pub -h localhost -i sagemic-check-anon -t sagemic/_ctl/check -m anon 2>/dev/null; then
    fail "MQTT accepts clients without a login"; bad=1
  else ok "MQTT refuses clients without a login"; fi
  got="$(XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_sub -h localhost -i sagemic-check-presence -t 'sagemic/_ctl/receiver/hub' -C 1 -W 10 2>/dev/null || true)"
  if [[ "$got" == 1 ]]; then ok "Node-RED receiver online (stations will send clips)"
  else fail "Node-RED receiver presence not '1' (got '${got:-nothing}')"; bad=1; fi
  code="$(curl -s -o /dev/null -w '%{http_code}' http://localhost:1880/sagemic/control || true)"
  if [[ "$code" == 401 || "$code" == 200 ]]; then ok "control page answers (password protected)"
  else fail "control page: HTTP $code"; bad=1; fi
  ok "hub software: $(python3 -c "import json; s=json.load(open('$DATA/hub_version.json')); print((s['tag'] + ', ' if s.get('tag') else '') + 'commit ' + s['commit'] + ' (' + s['date'] + ')' + (' - with local changes' if s.get('changed') else '') if s.get('commit') else 'version unknown (not a git copy)')" 2>/dev/null || echo 'not recorded yet (run the full setup)')"
  if systemctl is-active --quiet dnsmasq; then ok "DHCP running"; else fail "DHCP not running"; bad=1; fi
  if systemctl is-active --quiet chrony; then ok "time server running"; else fail "time server not running"; bad=1; fi
  # Reference ID 7F7F0101 = serving its own clock, 00000000 = no source yet
  local ref; ref="$(chronyc -n tracking 2>/dev/null | awk -F': ' '/Reference ID/{print $2}' || true)"
  if [[ -n "$ref" && "$ref" != 7F7F0101* && "$ref" != 00000000* ]]; then ok "hub clock synchronized to the internet"
  else warn "hub clock not synchronized to the internet yet - check again in a few minutes:  sudo bash setup_hub.sh status"; fi
  local wd=/sys/class/watchdog/watchdog0
  if [[ -r "$wd/state" ]]; then
    if [[ "$(cat "$wd/state")" == active ]]; then ok "hardware watchdog active"
    else warn "hardware watchdog not active - see:  journalctl -b | grep -i watchdog"; fi
  fi
  if systemctl is-active --quiet sagemic-hub-firewall; then ok "firewall on"; else warn "firewall off"; fi
  if command -v tailscale >/dev/null; then
    if tailscale status >/dev/null 2>&1; then ok "Tailscale: $(ts_name) $(tailscale ip -4 2>/dev/null | head -1)"
    else warn "Tailscale installed but not connected (no internet, or not signed in: setup_hub.sh tailscale)"; fi
  fi
  if systemctl is-enabled --quiet sagemic-health.timer 2>/dev/null; then
    ok "self-check: $(python3 -c "import json; s=json.load(open('/srv/sagemic/clips/health.json')); print('no problems' if s.get('ok') else '; '.join(s.get('problems', [])))" 2>/dev/null || echo 'not run yet')"
  else warn "self-check not installed (setup_hub.sh care)"; fi
  if [[ -f "$UP_CONF" ]]; then
    if systemctl is-active --quiet sagemic-upstream; then
      ok "cloud upload running: $(python3 -c "import json,sys; s=json.load(open(sys.argv[1])); print(('connected' if s.get('connected') else 'not connected') + ', ' + str(s.get('waiting')) + ' clip(s) waiting, ' + str(s.get('sent_total')) + ' uploaded')" /srv/sagemic/clips/upstream_status.json 2>/dev/null || echo 'starting')"
    else fail "cloud upload (sagemic-upstream) not running"; bad=1; fi
  fi
  free=$(df -Pm / | awk 'NR==2{print $4}')
  if (( free < 2048 )); then warn "only $free MB free on the SD card - copy clips off (/srv/sagemic/clips)"
  else ok "$free MB free on the SD card"; fi
  echo "  Memory: $(free -m | awk '/Mem:/{print $7 " MB available of " $2}')"
  return $bad
}

step_show() {
  local pw key
  pw="$(mqtt_pw sagemic-station)"; key="$(env_value SAGEMIC_UPDATE_KEY)"
  title "For setting up a station"
  echo "  Station MQTT password:  ${pw:-(not made yet - run: sudo bash setup_hub.sh services)}"
  echo "  Update key:             ${key:-(none)}"
  if [[ -n "$pw" ]]; then
    echo "  The MQTT password and update key are installed in config.yaml when a station is"
    echo "  set up (see the SageMic README, \"With a SageMic hub\"). They can be added to an"
    echo "  existing station with these commands:"
    echo "    nano ~/sagemic/config/config.yaml    (set MQTT: PASSWORD and UPDATE: KEY to these)"
    echo "    cd ~/sagemic && sudo bash station/install_agent.sh"
  fi
}

step_status() {
  SITE="$(saved_site)"; SITE="${SITE:-0}"
  title "Hub $(hostname), site $SITE"
  SITE="$SITE" bash "$DHCP" status || true
  title "Containers"
  compose ps --format 'table {{.Service}}\t{{.Status}}' 2>/dev/null || echo "  not installed"
  step_check || true
  local ip; ip="$(hostname -I | tr ' ' '\n' | grep -v "^192\.168\.$((100 + SITE))\." | head -1 || true)"
  title "Web pages (from a laptop on the hub's Wi-Fi network)"
  echo "  Control page:  http://$HUB_NAME.local:1880/sagemic/control   (or http://${ip:-<hub Wi-Fi address>}:1880/sagemic/control)"
  echo "  Node-RED:      http://$HUB_NAME.local:1880           login admin"
  if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then
    echo "  From the office (Tailscale):  http://$(ts_name):1880/sagemic/control"
  fi
}

# ------------------------------------------------------------------ backup / restore
# What makes a hub "this site's hub": with these files a new hub takes over and the
# stations reconnect without a visit (same passwords, same key, same fixed addresses).
RES_INSTALLED=/etc/dnsmasq.d/sagemic-dhcp-reservations.conf   # installed by the dhcp step
BACKUP_FILES=(
  "$HUB_DIR"                                   # site number, MQTT logins,
                                               # cloud settings + certificates, fixed addresses, clean-up settings
  "$APP/hub.env"                               # site, update key
  "$APP/nodered/settings.js"                   # Node-RED editor / control page logins (hashes)
  "$APP/nodered/context"                       # stations the hub knows (control page)
  "$RES_INSTALLED"                             # fixed addresses entered by hand
  "$DATA/updates/versions.json"                # station software versions used (each number once)
  "$UP_LOGS/upstream_sent.log"                 # clips the cloud confirmed (clean-up deletes only these)
)

ask_passphrase() {   # $1 = again|once -> passphrase on stdout; prompts on stderr
  local p1 p2
  if (( ANSWERS )); then
    p1="$(answer BACKUP_PASSPHRASE)"
    (( ${#p1} >= 8 )) || { fail "answers file: BACKUP_PASSPHRASE missing or shorter than 8 characters" >&2; exit 1; }
    printf '%s' "$p1"; return
  fi
  while true; do
    read -r -s -p "  Backup passphrase (8+ characters): " p1 || no_answer; echo >&2
    [[ "$1" == once ]] && { printf '%s' "$p1"; return; }
    read -r -s -p "  Same passphrase again: " p2 || no_answer; echo >&2
    [[ "$p1" == "$p2" && ${#p1} -ge 8 ]] && break
    echo "  Passphrases differ or are shorter than 8 characters - try again." >&2
  done
  printf '%s' "$p1"
}

step_backup() {
  title "Backup of site ${SITE:-?}'s passwords, keys and certificates"
  [[ -s "$USERS_FILE" && -s "$APP/hub.env" ]] || { fail "nothing to back up yet - run the full setup first"; exit 1; }
  local owner home out f list=()
  owner="${SUDO_USER:-root}"; home="$(getent passwd "$owner" | cut -d: -f6)"
  out="${1:-$home/sagemic-backup-site${SITE:-0}-$(date +%Y%m%d-%H%M).tgz.enc}"
  for f in "${BACKUP_FILES[@]}"; do [[ -e "$f" ]] && list+=("${f#/}"); done
  local manifest="$HUB_DIR/backup-info.txt"
  { echo "SageMic hub backup"
    echo "made=$(date -Is)"; echo "hub=$(hostname)"; echo "site=${SITE:-0}"
    echo "station_mqtt_login=sagemic-station"
    echo "files=${list[*]}"; } > "$manifest"
  chmod 600 "$manifest"
  echo "  The file holds every password and the cloud key: the passphrase protects it."
  echo "  Keep the passphrase with the project notes - without it the backup is useless."
  local pass; pass="$(ask_passphrase again)"
  ( umask 077
    tar -C / -czf - "${list[@]}" \
      | SAGEMIC_BK_PW="$pass" openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:SAGEMIC_BK_PW -out "$out" ) \
    || { fail "backup failed"; rm -f "$out"; exit 1; }
  [[ "$owner" != root ]] && chown "$owner:" "$out"
  ok "saved $out ($(du -k "$out" | cut -f1) KB)"
  (( ANSWERS )) && echo "SAGEMIC_BACKUP=$out"      # for SageMic_Setup: the file to copy to the PC
  echo "        Copy it off the hub (WinSCP, or scp in PowerShell) to the project's secure folder - not only on this card."
  echo "        Make a new one after changing a password, the keys or the certificates."
}

step_restore() {   # FILE
  title "Restore a site's passwords, keys and certificates"
  local file="${1:-}"
  [[ -f "$file" ]] || { fail "use:  sudo bash setup_hub.sh restore /home/pi/sagemic-backup-site3-....tgz.enc"; exit 1; }
  if [[ -s "$USERS_FILE" ]]; then
    warn "this hub already has logins ($USERS_FILE). Restoring replaces them with the backup's."
    if (( ANSWERS )); then ans="$(answer REPLACE_LOGINS)"
      [[ "$ans" == yes ]] || { fail "not replaced: confirm replacing this hub's logins (SageMic_Setup asks for it)"; exit 1; }
    else read -r -p "  Type  yes  to replace them: " ans || true; fi
    [[ "$ans" == yes ]] || exit 1
  fi
  local pass site
  tmp="$(mktemp -d /root/sagemic-restore.XXXXXX)"   # global: the EXIT trap removes it (decrypted secrets)
  trap 'rm -rf -- "${tmp:?}"' EXIT
  pass="$(ask_passphrase once)"
  if ! SAGEMIC_BK_PW="$pass" openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass env:SAGEMIC_BK_PW -in "$file" 2>/dev/null \
       | tar -C "$tmp" --no-same-owner -xzf - 2>/dev/null; then
    fail "cannot open the backup: wrong passphrase, or not a SageMic backup"; exit 1
  fi
  [[ -f "$tmp/${HUB_DIR#/}/backup-info.txt" && -s "$tmp/${HUB_DIR#/}/mqtt-users.json" ]] \
    || { fail "not a SageMic hub backup"; exit 1; }
  site="$(sed -n 's/^SITE=//p' "$tmp/${HUB_DIR#/}/hub.conf" | tail -1)"
  [[ "$site" =~ ^([0-9]|[1-9][0-9])$ ]] || { fail "the backup has no valid site number"; exit 1; }
  sed -n 's/^made=/        made /p; s/^hub=/        from /p' "$tmp/${HUB_DIR#/}/backup-info.txt"
  ok "backup of site $site opened"
  # say what it holds: a backup made before the cloud setup has no certificates
  if [[ -s "$tmp/${UP_CERTS#/}/client.crt" && -s "$tmp/${UP_CONF#/}" ]]; then
    ok "it holds the cloud certificates and upload settings"
  else
    RESTORE_NO_CLOUD=1
    warn "this backup has NO cloud certificates (made before the cloud upload was set up)"
    warn "the restore goes on; afterwards set up the cloud upload again (see the end)"
  fi
  # put the files in place (root only, except what Node-RED reads)
  mkdir -p "$HUB_DIR" "$APP/nodered"
  cp -a "$tmp/${HUB_DIR#/}/." "$HUB_DIR/"
  chown -R root:root "$HUB_DIR"; chmod 755 "$HUB_DIR"; chmod 644 "$HUB_DIR/hub.conf"
  find "$HUB_DIR" -mindepth 1 -maxdepth 1 -type f ! -name hub.conf ! -name prune.conf ! -name auto-reservations -exec chmod 600 {} +
  [[ -d "$UP_CERTS" ]] && { chmod 700 "$UP_CERTS"; find "$UP_CERTS" -type f -exec chmod 600 {} +; chmod 644 "$UP_CERTS/ca.pem" 2>/dev/null || true; }
  [[ -f "$tmp/${APP#/}/hub.env" ]] && install -m 600 "$tmp/${APP#/}/hub.env" "$APP/hub.env"
  [[ -f "$tmp/${APP#/}/nodered/settings.js" ]] && install -m 600 -o "$NR_UID" -g "$NR_UID" "$tmp/${APP#/}/nodered/settings.js" "$APP/nodered/settings.js"
  if [[ -d "$tmp/${APP#/}/nodered/context" ]]; then
    cp -a "$tmp/${APP#/}/nodered/context" "$APP/nodered/"; chown -R "$NR_UID:$NR_UID" "$APP/nodered/context"
  fi
  # versions used and clips already uploaded: merged with anything this hub has already
  # (the hub's own entries win), so version numbers are not used twice and uploaded
  # clips are not sent again or kept for ever
  local vj="$tmp/${DATA#/}/updates/versions.json" sl="$tmp/${UP_LOGS#/}/upstream_sent.log"
  if [[ -f "$vj" ]]; then
    mkdir -p "$DATA/updates"
    python3 - "$vj" "$DATA/updates/versions.json" <<'PYEOF' && ok "version list restored (version numbers already used stay used)"
import json, os, sys
src, dst = sys.argv[1], sys.argv[2]
merged = json.load(open(src))
try:
    merged.update(json.load(open(dst)))
except (OSError, ValueError):
    pass
with open(dst + ".tmp", "w") as f:
    json.dump(merged, f, indent=1)
os.replace(dst + ".tmp", dst)
PYEOF
    chown "$NR_UID:$NR_UID" "$DATA/updates" "$DATA/updates/versions.json"; chmod 644 "$DATA/updates/versions.json"
  fi
  if [[ -f "$sl" ]]; then
    install -d -m 755 "$UP_LOGS"
    touch "$UP_LOGS/upstream_sent.log"
    grep -vxFf "$UP_LOGS/upstream_sent.log" "$sl" >> "$UP_LOGS/upstream_sent.log" || true
    chown root:root "$UP_LOGS/upstream_sent.log"; chmod 644 "$UP_LOGS/upstream_sent.log"
    ok "list of clips already uploaded restored"
  fi
  # hand-entered fixed addresses: the dhcp step installs them from this package's copy
  local res="$tmp/${RES_INSTALLED#/}"
  if [[ -f "$res" ]] && ! cmp -s "$res" "$DIR/dhcp/dhcp_reservations.conf"; then
    [[ -f "$DIR/dhcp/dhcp_reservations.conf" ]] && cp "$DIR/dhcp/dhcp_reservations.conf" "$DIR/dhcp/dhcp_reservations.conf.before-restore"
    cp "$res" "$DIR/dhcp/dhcp_reservations.conf"
    ok "hand-entered fixed addresses from the backup (dhcp/dhcp_reservations.conf)"
  fi
  if [[ -n "${RESTORE_NO_CLOUD:-}" ]]; then ok "passwords, keys and fixed addresses restored for site $site (no cloud certificates)"
  else ok "passwords, keys, certificates and fixed addresses restored for site $site"; fi
  rm -rf -- "${tmp:?}"; trap - EXIT
  SITE_GIVEN="$site"
}

answers_extras() {   # after a setup from SageMic_Setup: Wi-Fi, backup, Tailscale as chosen there
  case "$(answer WIFI)" in
    off) title "Wi-Fi off at power-up"; wifi_set off ;;
    on)  [[ -f "$(boot_config)" ]] && grep -q '^dtoverlay=disable-wifi' "$(boot_config)" && { title "Wi-Fi on"; wifi_set on; } ;;
  esac
  [[ -n "$(answer BACKUP_PASSPHRASE)" ]] && step_backup
  [[ "$(answer TAILSCALE)" == yes ]] && step_tailscale
  return 0
}

step_show_plain() {   # station details for SageMic_Setup (KEY=value lines)
  echo "SITE=${SITE:-0}"
  echo "HUB_NAME=$HUB_NAME"
  echo "TAILSCALE_NAME=$(ts_name)"
  echo "STATION_MQTT_PASSWORD=$(mqtt_pw sagemic-station)"
  echo "UPDATE_KEY=$(env_value SAGEMIC_UPDATE_KEY)"
  # stations the hub knows (control page) and the addresses it gave out
  python3 - "$APP/nodered/context/global/global.json" <<'PYEOF' 2>/dev/null || true
import json, sys
try:
    for name in sorted((json.load(open(sys.argv[1])).get("stations") or {})):
        print("STATION=" + name)
except Exception:
    pass
PYEOF
  [[ -f /var/lib/misc/dnsmasq.leases ]] && awk '{print "LEASE=" $3 " " $4 " " $2}' /var/lib/misc/dnsmasq.leases
  return 0
}

step_station_config() {   # NAME -> the station's settings as KEY=value (asks it over MQTT)
  local name="${1:-}" id reply
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { fail "use:  sudo bash setup_hub.sh station-config <station-name>"; exit 1; }
  id="setup$(od -An -tx1 -N6 /dev/urandom | tr -d ' \n')"
  reply="$( (XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_sub -h localhost -i "sagemic-cfg-$id" -t "sagemic/_ctl/$name/reply" -C 20 -W 20 &
             sleep 2
             XDG_CONFIG_HOME="$MQ_OPTS" mosquitto_pub -h localhost -i "sagemic-cfgp-$id" -t "sagemic/_ctl/$name/cmd" -q 1 \
               -m "{\"id\": \"$id\", \"cmd\": \"get_config\", \"args\": {}}"
             wait) 2>/dev/null | grep -F "\"$id\"" | head -1 || true)"
  [[ -n "$reply" ]] || { fail "no answer from station $name (is it online?)"; exit 1; }
  python3 -c '
import json, sys
r = json.loads(sys.argv[1])
if not r.get("ok"):
    print("FAILED " + str(r.get("message"))); sys.exit(1)
for s in (r.get("data") or {}).get("settings", []):
    print(s["key"] + "=" + ("" if s.get("value") is None else str(s["value"])))' "$reply"
}

run_all() {   # $1 = ask (normal) | noask (after a restore)
  ensure_tmux
  step_site
  step_packages; step_images; step_uplink; step_firewall; step_dhcp; step_services; step_care
  if compgen -G "$DIR/certs/*.key" >/dev/null || [[ -f "$UP_CONF" ]]; then step_upstream
  else echo; echo "  (cloud upload not set up: no certificates in $DIR/certs - see README.md)"; fi
  if step_check; then
    step_show
    echo; echo "Hub installation complete."
    (( ANSWERS )) && answers_extras
  else
    echo; echo "Some checks failed - see FAIL above. Fix, then run  sudo bash setup_hub.sh  again."
    exit 1
  fi
}

# ------------------------------------------------------------------ main
if [[ "${1:-}" == --answers ]]; then
  load_answers "${2:-}"; shift 2
  [[ -n "$(answer SITE)" ]] && SITE_GIVEN="$(answer SITE)"
fi
SITE="${SITE_GIVEN:-$(saved_site)}"
case "${1:-all}" in
  all)      run_all ask ;;
  backup)   SITE="${SITE:-0}"; step_backup "${2:-}" ;;
  restore)  ensure_tmux; step_restore "${2:-}"
            echo; echo "Now the full setup with the restored site (no questions about passwords or keys)."
            run_all noask
            echo; echo "Stations reconnect by themselves. If this replaces a hub that was on Tailscale:"
            echo "remove the old hub in the Tailscale admin console, then:  sudo bash setup_hub.sh tailscale"
            if [[ ! -f "$UP_CONF" ]]; then
              echo; warn "cloud upload NOT set up - the backup had no certificates. Copy the .crt, .key and"
              warn "rootCA.pem to $DIR/certs, run  sudo bash setup_hub.sh upstream , then make a new backup."
            fi ;;
  site)     step_site ;;
  packages) SITE="${SITE:-0}"; step_packages ;;
  images)   step_images ;;
  uplink)   step_uplink ;;
  firewall) step_firewall ;;
  wifi)     case "${2:-}" in off|on) title "Wi-Fi ${2}"; wifi_set "$2" ;;
              *) echo "Use:  sudo bash setup_hub.sh wifi off   (or: wifi on)"; exit 1 ;; esac ;;
  dhcp)     SITE="${SITE:-0}"; step_dhcp ;;
  services) SITE="${SITE:-0}"; step_services ;;
  care)     step_care ;;
  upstream) SITE="${SITE:-0}"; step_upstream ;;
  tailscale) SITE="${SITE:-0}"; step_tailscale "${2:-}" ;;
  check)    step_check ;;
  status)   step_status ;;
  show)     if [[ "${2:-}" == --plain ]]; then step_show_plain; else step_show; fi ;;
  station-config) step_station_config "${2:-}" ;;
  password) case "${2:-}" in
              # the hash goes into a variable first: an unanswered question then stops here
              editor) h="$(ask_password "New password for the Node-RED Editor")"; write_settings "$h" "$(current_hash page)" ;;
              page)   h="$(ask_password "New password for the Node-RED Control Page")"; write_settings "$(current_hash admin)" "$h" ;;
              *) echo "Use:  sudo bash setup_hub.sh password editor   (Node-RED editor, user admin)"
                 echo "  or: sudo bash setup_hub.sh password page     (control page, user viewer)"; exit 1 ;;
            esac
            compose restart nodered >/dev/null; ok "password changed - make a new backup: sudo bash setup_hub.sh backup" ;;
  keys)     SITE="${SITE:-0}"; ask_keys; compose up -d nodered >/dev/null; ok "keys saved, Node-RED restarted - make a new backup: sudo bash setup_hub.sh backup" ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
