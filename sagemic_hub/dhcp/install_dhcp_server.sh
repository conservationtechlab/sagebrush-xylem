#!/bin/bash
# Set up the hub Raspberry Pi (Raspberry Pi OS Bookworm or Trixie, 64-bit) as the DHCP
# and time server for the SageMic HaLow network, one step at a time.
# For a new hub, setup_hub.sh runs all the steps for you (test: docs/TESTING_HUB.txt).
#
#   sudo bash install_dhcp_server.sh check     1. show ports, routes, packages (changes nothing)
#   sudo bash install_dhcp_server.sh install   2. install dnsmasq + chrony (needs internet once)
#   sudo bash install_dhcp_server.sh ip        3. fixed address on the HaLow port
#   sudo bash install_dhcp_server.sh dhcp      4. start handing out addresses
#   sudo bash install_dhcp_server.sh time      5. serve the time to the stations
#   sudo bash install_dhcp_server.sh status    devices, services, time
#   sudo bash install_dhcp_server.sh remove    undo steps 3-5 (packages stay installed)
#
# The site number 1-99 (saved by setup_hub.sh) sets the addresses: site N = 192.168.(100+N).x
# Give one for a single run with e.g.  sudo SITE=2 bash install_dhcp_server.sh check
set -euo pipefail

HUB_DIR=/etc/sagemic-hub
SETTINGS_FILE=$HUB_DIR/hub.conf
if [[ -z "${SITE:-}" && -f "$SETTINGS_FILE" ]]; then SITE="$(sed -n 's/^SITE=//p' "$SETTINGS_FILE" | tail -1)"; fi
[[ -n "${SITE:-}" ]] || { echo "No site number: run  sudo bash setup_hub.sh  first, or give one, e.g.  sudo SITE=1 bash $(basename "$0") check"; exit 1; }
[[ "$SITE" =~ ^([1-9]|[1-9][0-9])$ ]] || { echo "SITE must be a number 1-99 (got '$SITE')"; exit 1; }
NET="192.168.$((100 + SITE))"

IFACE="${IFACE:-eth0}"                     # port the HaLow mesh gate is plugged into
SERVER_IP="${SERVER_IP:-$NET.1}"           # the Pi's own fixed address on that port
PREFIX="${PREFIX:-24}"                     # 24 = 255.255.255.0
RANGE_START="${RANGE_START:-$NET.100}"     # automatic addresses for anything else;
RANGE_END="${RANGE_END:-$NET.199}"         # fixed: .2 gate, .50-.99 stations, .200-.249 dongles
LEASE="${LEASE:-12h}"

DIR="$(cd "$(dirname "$0")" && pwd)"
CONF=/etc/dnsmasq.d/sagemic-dhcp.conf
NTP_OPT=/etc/dnsmasq.d/sagemic-dhcp-ntp.conf
RESERVATIONS_SRC="$DIR/dhcp_reservations.conf"
RESERVATIONS=/etc/dnsmasq.d/sagemic-dhcp-reservations.conf
CHRONY_CONF=/etc/chrony/conf.d/sagemic.conf
AUTO_RES=$HUB_DIR/auto-reservations        # fixed addresses the hub gave out by itself
EVENT_SRC="$DIR/sagemic_dhcp_event.sh"
EVENT=/usr/local/sbin/sagemic-dhcp-event
LEASES=/var/lib/misc/dnsmasq.leases
# How the Debian dnsmasq service reads /etc/dnsmasq.d (a plain "dnsmasq --test" skips that folder)
DNSMASQ_DIR=--conf-dir=/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new
# Backups live outside /etc/dnsmasq.d: dnsmasq on Raspberry Pi OS reads every file in that folder
BACKUP_DIR=/var/backups/sagemic-dhcp

[[ $EUID -eq 0 ]] || { echo "Run with sudo:  sudo bash $(basename "$0") ${1:-check}"; exit 1; }
command -v nmcli >/dev/null || { echo "NetworkManager (nmcli) not found - this needs Raspberry Pi OS Bookworm or later"; exit 1; }

ok()   { echo "  OK    $*"; }
warn() { echo "  WARN  $*"; }
fail() { echo "  FAIL  $*"; }
installed() { dpkg -s "$1" >/dev/null 2>&1; }
# NetworkManager connection for the port: the active one, or (no cable) the saved one tied to it
con_name() {
  local c n
  c="$(nmcli -g GENERAL.CONNECTION device show "$IFACE" 2>/dev/null || true)"
  if [[ -z "$c" ]]; then
    while IFS= read -r n; do
      if [[ "$(nmcli -g connection.interface-name con show "$n" 2>/dev/null)" == "$IFACE" ]]; then c="$n"; break; fi
    done < <(nmcli -g NAME con show 2>/dev/null)
  fi
  echo "$c"
}
has_ip() { ip -4 -o addr show "$IFACE" 2>/dev/null | grep -qw "$SERVER_IP"; }
net_of() { python3 -c "import ipaddress,sys; print(ipaddress.ip_interface(sys.argv[1]).network)" "$SERVER_IP/$PREFIX"; }
mask_of() { python3 -c "import ipaddress,sys; print(ipaddress.ip_interface(sys.argv[1]).netmask)" "$SERVER_IP/$PREFIX"; }
need_port() { ip link show "$IFACE" >/dev/null 2>&1 || { fail "no network port named $IFACE (see: ip -br link)"; exit 1; }; }

validate() {
  python3 - "$SERVER_IP" "$PREFIX" "$RANGE_START" "$RANGE_END" <<'PYEOF'
import ipaddress, sys
server, prefix, start, end = sys.argv[1:]
net = ipaddress.ip_interface(f"{server}/{prefix}").network
server, start, end = (ipaddress.ip_address(a) for a in (server, start, end))
problems = []
for name, a in (("RANGE_START", start), ("RANGE_END", end)):
    if a not in net:
        problems.append(f"{name} {a} is outside {net}")
if start > end:
    problems.append("RANGE_START is after RANGE_END")
if start <= server <= end:
    problems.append(f"SERVER_IP {server} is inside the range it hands out")
for p in problems:
    print("  FAIL  " + p)
sys.exit(1 if problems else 0)
PYEOF
}

# Keep a copy of a config file before changing it (no copy if it does not exist yet).
backup() {   # config file
  mkdir -p "$BACKUP_DIR"
  rm -f "$BACKUP_DIR/$(basename "$1")"
  [[ -f "$1" ]] && cp "$1" "$BACKUP_DIR/$(basename "$1")"
  return 0
}

# Put back the previous version of each config file (or remove it if there was none).
restore_files() {   # config file...
  local file
  for file in "$@"; do
    if [[ -f "$BACKUP_DIR/$(basename "$file")" ]]; then cp "$BACKUP_DIR/$(basename "$file")" "$file"; else rm -f "$file"; fi
  done
}

# Restart a service; if it does not come up, put back the previous config files.
restart_or_restore() {   # service, config file...
  local svc=$1; shift
  systemctl restart "$svc" || true
  sleep 1
  if systemctl is-active --quiet "$svc"; then ok "$svc running"; return 0; fi
  fail "$svc did not start with the new settings:"
  systemctl status "$svc" --no-pager -l -n 15 2>&1 | sed 's/^/    /' || true
  if [[ "$svc" == dnsmasq ]]; then
    echo "  dnsmasq's own message (started by hand for 3 s):"
    timeout 3 dnsmasq --no-daemon --log-facility=- "$DNSMASQ_DIR" 2>&1 | head -8 | sed 's/^/    /' || true
  fi
  restore_files "$@"
  echo "  previous settings restored"
  if [[ "$svc" == dnsmasq && ! -f "$CONF" ]]; then
    systemctl disable --now dnsmasq >/dev/null 2>&1 || true   # no settings of ours left: keep it off
  else
    systemctl restart "$svc" 2>/dev/null || true
  fi
  exit 1
}

step_check() {
  echo "== Pi"
  echo "  $(tr -d '\0' < /proc/device-tree/model 2>/dev/null || echo unknown model)"
  echo "  $(. /etc/os-release && echo "$PRETTY_NAME")"
  echo "== Network ports"
  ip -br link | grep -v '^lo' | sed 's/^/  /'
  echo "== Addresses"
  ip -4 -br addr | grep -v '^lo' | sed 's/^/  /' || echo "  none"

  echo "== HaLow port: $IFACE"
  if ! ip link show "$IFACE" >/dev/null 2>&1; then
    fail "no port named $IFACE - set IFACE to one of the ports above"
  else
    [[ "$(cat /sys/class/net/"$IFACE"/carrier 2>/dev/null)" == 1 ]] && ok "cable connected"
    local con; con="$(con_name)"
    [[ -n "$con" ]] && ok "NetworkManager connection: $con ($(nmcli -g ipv4.method con show "$con"))"
    if has_ip; then ok "has fixed address $SERVER_IP"; fi
  fi

  echo "== Internet (Starlink) connection"
  local uplink; uplink="$(ip route show default | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}' | head -1)"
  if [[ -z "$uplink" ]]; then
    warn "no internet route - fine for testing, but step 'install' needs internet once"
  elif [[ "$uplink" == "$IFACE" ]]; then
    warn "internet currently comes in on $IFACE. Run step 'install' NOW, before step 'ip':"
    warn "after 'ip', $IFACE serves the HaLow network and no longer reaches the internet."
  else
    ok "internet via $uplink"
    ping -c1 -W3 1.1.1.1 >/dev/null 2>&1 && ok "internet reachable" || warn "route exists but 1.1.1.1 not reachable"
  fi

  echo "== Packages"
  for p in dnsmasq chrony; do
    if installed "$p"; then ok "$p installed ($(systemctl is-active "$p" 2>/dev/null || true))"
    else warn "$p not installed (step 'install')"; fi
  done
  if systemctl is-active --quiet systemd-resolved 2>/dev/null; then ok "systemd-resolved running (no conflict: dnsmasq runs with DNS off)"; fi

  echo "== Settings that will be used (site $SITE)"
  echo "  Port $IFACE, Pi $SERVER_IP/$PREFIX, hands out $RANGE_START - $RANGE_END, lease $LEASE"
  validate && ok "settings consistent"
}

step_install() {
  echo "== Installing dnsmasq (DHCP) and chrony (time server)"
  # already installed (a re-run, perhaps without internet): nothing to download
  if ! dpkg -s dnsmasq >/dev/null 2>&1 || ! dpkg -s chrony >/dev/null 2>&1; then
    apt-get update && apt-get install -y dnsmasq chrony || {
      fail "install failed - check the Pi has internet (step 'check')"; exit 1; }
  fi
  # dnsmasq starts by itself after install; keep it off until step 'dhcp'
  if [[ ! -f "$CONF" ]]; then systemctl disable --now dnsmasq >/dev/null 2>&1 || true; fi
  ok "dnsmasq $(dpkg-query -W -f='${Version}' dnsmasq) installed"
  ok "chrony $(dpkg-query -W -f='${Version}' chrony) installed (replaces systemd-timesyncd)"
}

step_ip() {
  need_port
  validate || exit 1
  # eth0 must only go to the HaLow gate. If a network with internet is plugged into it
  # (e.g. an office network cable), giving it the fixed address would cut that internet
  # and the DHCP server would then hand out addresses on that network - stop instead.
  if ip route show default | grep -q "dev $IFACE"; then
    fail "$IFACE is connected to a network with internet - it must only go to the HaLow gate."
    echo "        Use Wi-Fi (or eth1) for the internet, unplug $IFACE, and run the setup again."
    exit 1
  fi
  # Changing the port to a fixed address drops an SSH session that came in over it.
  # (sudo hides SSH_CONNECTION, so look at the open SSH connections instead.)
  local ssh_ip ans
  for ssh_ip in $(ss -Htn state established '( sport = :22 )' 2>/dev/null | awk '{print $3}' | sed -E 's/^\[(::ffff:)?//; s/\]?:22$//' | sort -u); do
    if ip -4 -o addr show "$IFACE" | grep -qw "$ssh_ip" && [[ "$ssh_ip" != "$SERVER_IP" ]]; then
      echo "WARNING: an SSH session is connected through $IFACE ($ssh_ip)." >&2
      echo "That address changes to $SERVER_IP and the session will drop. Use Wi-Fi instead." >&2
      read -r -p "Continue anyway? [y/N] " ans || ans=""
      [[ "$ans" == [yY]* ]] || exit 1
    fi
  done

  echo "== Fixed address $SERVER_IP/$PREFIX on $IFACE"
  local con; con="$(con_name)"
  if [[ -z "$con" ]]; then
    [[ "$IFACE" == eth* ]] || { fail "no NetworkManager connection on $IFACE - connect it once first"; exit 1; }
    con="sagemic-halow-$IFACE"
    nmcli con add type ethernet ifname "$IFACE" con-name "$con" >/dev/null
  fi
  # never-default: this port never becomes the Pi's own route to the internet
  nmcli con mod "$con" ipv4.method manual ipv4.addresses "$SERVER_IP/$PREFIX" \
    ipv4.gateway "" ipv4.dns "" ipv4.never-default yes ipv6.method disabled connection.autoconnect yes
  nmcli con up "$con" >/dev/null 2>&1 || true   # no cable yet: the address is set when one is connected
  sleep 2
  has_ip && ok "$IFACE has $SERVER_IP"
  ip route show default | grep -q "dev $IFACE" && warn "$IFACE is still a default route - check 'ip route'" || ok "$IFACE is not the internet route"
}

step_dhcp() {
  need_port
  validate || exit 1
  installed dnsmasq || { fail "dnsmasq not installed - run step 'install' first"; exit 1; }
  [[ -f "$EVENT_SRC" ]] || { fail "$(basename "$EVENT_SRC") missing in $(dirname "$EVENT_SRC") - clone sagebrush-xylem again (README step 3)"; exit 1; }
  local con addr m
  con="$(con_name)"
  addr="$(nmcli -g ipv4.addresses con show "$con" 2>/dev/null || true)"
  [[ "$addr" == "$SERVER_IP/$PREFIX" ]] || {
    fail "$IFACE is not set to $SERVER_IP/$PREFIX (connection '${con:-none}', address '${addr:-none}') - run step 'ip' first"
    exit 1; }

  echo "== Writing $CONF"
  backup "$CONF"
  cat > "$CONF" <<EOF
# Written by install_dhcp_server.sh (previous version in $BACKUP_DIR)
port=0                 # DHCP only, no DNS server
interface=$IFACE
bind-dynamic           # keeps working when the cable is unplugged and replugged
dhcp-authoritative
dhcp-range=$RANGE_START,$RANGE_END,$(mask_of),$LEASE
dhcp-option=option:router        # no gateway: stations reach the Pi only, not the internet
dhcp-option=option:dns-server    # no DNS servers
log-dhcp
# Fixed addresses for new stations, dongles and the gate, given out by the hub itself
dhcp-script=$EVENT
script-on-renewal      # also when a device renews its address (e.g. the gate after it is renamed)
dhcp-hostsfile=$AUTO_RES
EOF
  backup "$RESERVATIONS"
  if [[ -f "$RESERVATIONS_SRC" ]]; then
    # tr: drop Windows line endings in case the file was edited on a PC
    tr -d '\r' < "$RESERVATIONS_SRC" > "$RESERVATIONS"
    chmod 644 "$RESERVATIONS"
    ok "$(grep -cE '^\s*dhcp-host=' "$RESERVATIONS" || true) reservation(s) from $(basename "$RESERVATIONS_SRC")"
  fi
  # Automatic fixed addresses: the helper dnsmasq runs, and its list
  tr -d '\r' < "$EVENT_SRC" > "$EVENT"
  chmod 755 "$EVENT"
  mkdir -p "$HUB_DIR"
  touch "$AUTO_RES"
  # After a site change, forget fixed addresses from the old site's network
  # (the devices then get new ones on this network at their next request)
  local stale
  stale="$(grep -vc "^[^,]*,${NET//./\\.}\.[0-9]*," "$AUTO_RES" || true)"
  if (( stale > 0 )); then
    sed -i "/^[^,]*,${NET//./\\.}\.[0-9]*,/!d" "$AUTO_RES"
    ok "removed $stale fixed address(es) from another site's network"
  fi
  # A device given a fixed address by hand in dhcp_reservations.conf keeps only that one
  while IFS= read -r m; do
    sed -i "/^${m,,},/d" "$AUTO_RES"
  done < <(sed -n 's/^[[:space:]]*dhcp-host=\([^,#[:space:]]*\),.*/\1/p' "$RESERVATIONS" 2>/dev/null)
  ok "automatic fixed addresses on ($(grep -c . "$AUTO_RES" || true) given out so far)"
  if ! dnsmasq --test "$DNSMASQ_DIR" >/dev/null 2>&1; then
    dnsmasq --test "$DNSMASQ_DIR" 2>&1 | sed "s|$RESERVATIONS|$(basename "$RESERVATIONS_SRC")|; s/^/  /" || true
    restore_files "$CONF" "$RESERVATIONS"
    fail "dnsmasq rejected the settings (see the line above) - previous settings restored"
    echo "  Fix the line in $RESERVATIONS_SRC and run this step again."
    exit 1
  fi
  ok "settings accepted by dnsmasq"
  systemctl enable dnsmasq >/dev/null 2>&1
  restart_or_restore dnsmasq "$CONF" "$RESERVATIONS"
  ss -lun | grep -q ':67 ' && ok "listening for DHCP requests (UDP 67)" || warn "not listening on UDP 67 yet"
  echo "  Hands out $RANGE_START - $RANGE_END on $IFACE. Watch requests:  sudo journalctl -u dnsmasq -f"
  echo "  New stations get $NET.50 and up, their dongles $NET.200 and up, the gate $NET.2"
}

step_time() {
  installed chrony || { fail "chrony not installed - run step 'install' first"; exit 1; }
  grep -qE '^\s*confdir\s+/etc/chrony/conf.d' /etc/chrony/chrony.conf || {
    fail "/etc/chrony/chrony.conf does not read /etc/chrony/conf.d - unexpected chrony layout"; exit 1; }
  echo "== Time server for $(net_of)"
  backup "$CHRONY_CONF"
  cat > "$CHRONY_CONF" <<EOF
# Written by install_dhcp_server.sh
# Stations on the HaLow network may ask this Pi for the time
allow $(net_of)
# Keep serving the Pi's own clock when Starlink is down (stations stay in step with the hub)
local stratum 10
EOF
  restart_or_restore chrony "$CHRONY_CONF"

  # Tell DHCP clients where the time server is (used by stations that read DHCP option 42)
  if [[ -f "$CONF" ]]; then
    echo "dhcp-option=option:ntp-server,$SERVER_IP" > "$NTP_OPT"
    if systemctl restart dnsmasq; then ok "DHCP now also hands out time server $SERVER_IP"
    else fail "dnsmasq did not restart - see: journalctl -u dnsmasq -n 20"; exit 1; fi
  else
    warn "step 'dhcp' not done yet - run it, then 'time' again, to hand out the time server"
  fi
  sleep 2
  # Reference ID 7F7F0101 = serving its own clock, 00000000 = no source yet
  local ref; ref="$(chronyc -n tracking 2>/dev/null | awk -F': ' '/Reference ID/{print $2}' || true)"
  # Just started, chrony needs about a minute to reach the internet time servers;
  # setup_hub.sh checks the clock again in its final Check.
  if [[ -n "$ref" && "$ref" != 7F7F0101* && "$ref" != 00000000* ]]; then
    ok "Pi clock synchronized to the internet ($ref)"
  fi
  echo "  Pi time now: $(date '+%Y-%m-%d %H:%M:%S %Z')"
}

step_status() {
  echo "== Hub: $(hostname), site $SITE, $SERVER_IP on $IFACE ($(ip -4 -br addr show "$IFACE" 2>/dev/null | awk '{print $3}' || true))"
  for s in dnsmasq chrony; do echo "  $s: $(systemctl is-active "$s" 2>/dev/null || true)"; done

  echo "== Devices"
  local classify=("$DIR/sagemic_dhcp_event.sh" classify) rows="" exp mac ip name type fixed note
  declare -A fixed_of=() seen=()
  # fixed addresses: hand-set (dhcp_reservations.conf) win over automatic ones
  while IFS=, read -r mac ip name; do
    [[ -n "$mac" && -z "${fixed_of[$mac]:-}" ]] && fixed_of[$mac]="$ip,$name"
  done < <({ sed -n 's/^[[:space:]]*dhcp-host=\([^#[:space:]]*\).*/\1/p' "$RESERVATIONS" 2>/dev/null
             cat "$AUTO_RES" 2>/dev/null; } | tr 'A-F' 'a-f')
  if [[ -s "$LEASES" ]]; then
    while read -r exp mac ip name _; do
      [[ "$name" == "*" ]] && name=""
      type="$(bash "${classify[@]}" "$mac" "$name")"
      fixed="${fixed_of[$mac]:-}"; fixed="${fixed%%,*}"
      if [[ -z "$fixed" ]]; then note="automatic"
      elif [[ "$fixed" == "$ip" ]]; then note="fixed"
      else note="fixed $fixed after a power cycle"; fi
      rows+="$(printf '%-8s %-22s %-15s %-17s %s' "$type" "${name:--}" "$ip" "$mac" "$note")"$'\n'
      seen[$mac]=1
    done < "$LEASES"
  fi
  for mac in "${!fixed_of[@]}"; do
    [[ -n "${seen[$mac]:-}" ]] && continue
    ip="${fixed_of[$mac]%%,*}"; name="${fixed_of[$mac]#*,}"; [[ "$name" == "$ip" ]] && name=""
    type="$(bash "${classify[@]}" "$mac" "$name")"
    rows+="$(printf '%-8s %-22s %-15s %-17s %s' "$type" "${name:--}" "$ip" "$mac" "fixed, not seen yet")"$'\n'
  done
  if [[ -n "$rows" ]]; then
    printf '  %-8s %-22s %-15s %-17s %s\n' TYPE NAME ADDRESS MAC NOTE
    printf '%s' "$rows" | sort -k3bV,3 | sed 's/^/  /'
  else
    echo "  none yet"
  fi

  if installed chrony && systemctl is-active --quiet chrony; then
    echo "== Time"
    echo "  Hub time: $(date '+%Y-%m-%d %H:%M:%S %Z')"
    chronyc -n tracking | grep -E 'Reference ID|Leap status' | sed 's/^/  /' || true
    echo "  Stations asking for the time:"
    chronyc -n clients 2>/dev/null | tail -n +3 | awk '{print "    " $1}' | grep . || echo "    none yet"
  fi
}

step_remove() {
  echo "== Removing DHCP and time server settings"
  rm -f "$CONF" "$NTP_OPT" "$RESERVATIONS" /etc/dnsmasq.d/sagemic-dhcp*.bak "$EVENT" "$AUTO_RES"
  rm -rf "$BACKUP_DIR"
  systemctl disable --now dnsmasq 2>/dev/null || true
  if [[ -f "$CHRONY_CONF" ]]; then rm -f "$CHRONY_CONF" "$CHRONY_CONF.bak"; systemctl restart chrony 2>/dev/null || true; fi
  local con; con="$(con_name)"
  if [[ -n "$con" ]]; then
    echo "== $IFACE ($con) back to automatic address"
    nmcli con mod "$con" ipv4.method auto ipv4.addresses "" ipv4.never-default no ipv6.method auto
    nmcli con up "$con" >/dev/null 2>&1 || true
  fi
  ok "done (dnsmasq and chrony stay installed; the site number stays in $SETTINGS_FILE)"
}

case "${1:-}" in
  check)   step_check ;;
  install) step_install ;;
  ip)      step_ip ;;
  dhcp)    step_dhcp ;;
  time)    step_time ;;
  status)  step_status ;;
  remove)  step_remove ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
