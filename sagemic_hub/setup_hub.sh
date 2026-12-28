#!/bin/bash
# Set up a SageMic hub (Raspberry Pi, Raspberry Pi OS Trixie 64-bit) from a fresh SD card as the
# DHCP and time server for the HaLow network, with Starlink on the second Ethernet port.
# See README.md for the SD card preparation and docs/TESTING_HUB.md for the tests.
#
#   sudo bash setup_hub.sh            full setup - asks for the site number; safe to run again
#   sudo bash setup_hub.sh status     everything at a glance
#   sudo bash setup_hub.sh <step>     one step: site packages uplink dhcp check
#   sudo SITE=2 bash setup_hub.sh     full setup for site 2 without asking
#
# Needs internet for 'packages' (dnsmasq and chrony, a few MB to download).
set -euo pipefail

IFACE="${IFACE:-eth0}"                      # HaLow side
UPLINK="${UPLINK:-eth1}"                    # USB-Ethernet adapter: Starlink router, or the laptop for maintenance
HUB_DIR=/etc/sagemic-hub                    # site number (shared with the DHCP scripts)
SETTINGS_FILE=$HUB_DIR/hub.conf
DIR="$(cd "$(dirname "$0")" && pwd)"
DHCP="$DIR/dhcp/install_dhcp_server.sh"
SITE_GIVEN="${SITE:-}"                      # SITE=... on the command line skips the question

[[ $EUID -eq 0 ]] || { echo "Run with sudo:  sudo bash setup_hub.sh ${1:-}"; exit 1; }
umask 022

ok()   { echo "  OK    $*"; }
warn() { echo "  WARN  $*"; }
fail() { echo "  FAIL  $*"; }
title() { echo; echo "===== $*"; }
saved_site() { sed -n 's/^SITE=//p' "$SETTINGS_FILE" 2>/dev/null | tail -1 || true; }
valid_site() { [[ "${1:-}" =~ ^([1-9]|[1-9][0-9])$ ]]; }
need_site() {   # steps that use the addresses need a site number saved by the 'site' step
  valid_site "${SITE:-}" || { fail "no site number yet - run the full setup:  sudo bash setup_hub.sh"; exit 1; }
}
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

for f in dhcp/install_dhcp_server.sh dhcp/sagemic_dhcp_event.sh; do
  [[ -f "$DIR/$f" ]] || { echo "Missing $f in $DIR - clone sagebrush-xylem again (README step 3)"; exit 1; }
done

# ------------------------------------------------------------------ steps
step_site() {
  title "Site number"
  local saved; saved="$(saved_site)"
  SITE="$SITE_GIVEN"
  if [[ -z "$SITE" ]]; then
    echo "  Site 1-99: the hub hands out 192.168.(100+site).x"
    if valid_site "$saved"; then
      read -r -p "  Site number [$saved]: " SITE || true
      SITE="${SITE:-$saved}"
    else
      read -r -p "  Site number: " SITE || true
    fi
  fi
  valid_site "$SITE" || { fail "the site number must be 1-99 (got '${SITE:-nothing}')"; exit 1; }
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
  repair_dpkg
  SITE="$SITE" bash "$DHCP" install
  # only what is missing: a re-run on a hub without internet must not stop here
  local p need=()
  for p in curl tmux; do
    dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
  done
  if (( ${#need[@]} )); then
    apt-get install -y "${need[@]}" >/dev/null 2>&1 || { apt-get update >/dev/null && apt-get install -y "${need[@]}" >/dev/null; }
  fi
  ok "curl, tmux (remote setup)"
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
  local n t
  while IFS=: read -r n t; do
    [[ "$t" == 802-3-ethernet && "$n" != "$con" ]] || continue
    [[ "$(nmcli -g connection.interface-name con show "$n" 2>/dev/null)" == "" ]] && \
      nmcli con mod "$n" connection.interface-name "$IFACE" 2>/dev/null || true
  done < <(nmcli -t -f NAME,TYPE con show 2>/dev/null)
  if ip link show "$UPLINK" >/dev/null 2>&1; then
    # only when not already up: restarting it would drop a session over Starlink
    [[ "$(nmcli -g GENERAL.STATE con show "$con" 2>/dev/null)" == activated ]] || nmcli con up "$con" >/dev/null 2>&1 || true
    ok "$UPLINK present: $(ip -4 -br addr show "$UPLINK" | awk '{$1=$2=""; print $0}' | xargs || true)"
  fi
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

step_check() {   # [wait]: during the full setup, give the clock up to 2 minutes to synchronize
  title "Check"
  local bad=0 free uplink
  if systemctl is-active --quiet dnsmasq; then ok "DHCP running"; else fail "DHCP not running"; bad=1; fi
  if systemctl is-active --quiet chrony; then ok "time server running"; else fail "time server not running"; bad=1; fi
  # the address stays on eth0 with no gate connected, so the link (carrier) is checked as well
  local hub_ip="192.168.$((100 + SITE)).1" link
  link="$(cat "/sys/class/net/$IFACE/carrier" 2>/dev/null || echo 0)"
  if ! ip -4 -o addr show "$IFACE" 2>/dev/null | grep -qw "$hub_ip"; then
    warn "$IFACE does not have $hub_ip - run:  sudo bash setup_hub.sh dhcp"
  elif [[ "$link" == 1 ]]; then
    ok "$IFACE (HaLow side) has $hub_ip, link up"
  else
    warn "$IFACE has $hub_ip but no link - gate not connected or not powered"
  fi
  # Reference ID 7F7F0101 = serving its own clock, 00000000 = no source yet.
  # The time server was started moments ago by the full setup: chrony needs a minute or
  # two to reach the internet time servers, so wait for it (status and check do not wait).
  local ref i tries=1
  [[ "${1:-}" == wait ]] && tries=24
  for ((i = 1; i <= tries; i++)); do
    ref="$(chronyc -n tracking 2>/dev/null | awk -F': ' '/Reference ID/{print $2}' || true)"
    [[ -n "$ref" && "$ref" != 7F7F0101* && "$ref" != 00000000* ]] && break
    (( i == 1 && tries > 1 )) && echo "  ...   waiting for the hub clock to synchronize (up to 2 minutes)"
    (( i < tries )) && sleep 5
  done
  if [[ -n "$ref" && "$ref" != 7F7F0101* && "$ref" != 00000000* ]]; then ok "hub clock synchronized to the internet"
  else warn "hub clock not synchronized to the internet yet - check again in a few minutes:  sudo bash setup_hub.sh status"; fi
  uplink="$(ip route show default | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}' | head -1)"
  if [[ -z "$uplink" ]]; then warn "no internet route (Starlink not connected yet?)"
  elif [[ "$uplink" == "$IFACE" ]]; then fail "internet comes in on $IFACE - it must only go to the HaLow gate"; bad=1
  else ok "internet via $uplink"; fi
  free=$(df -Pm / | awk 'NR==2{print $4}')
  if (( free < 2048 )); then warn "only $free MB free on the SD card"
  else ok "$free MB free on the SD card"; fi
  return $bad
}

step_status() {
  SITE="$(saved_site)"; need_site
  title "Hub $(hostname), site $SITE"
  SITE="$SITE" bash "$DHCP" status || true
  step_check || true
}

run_all() {
  ensure_tmux
  step_site
  step_packages; step_uplink; step_dhcp
  if step_check wait; then
    echo; echo "Hub installation complete."
  else
    echo; echo "Some checks failed - see FAIL above. Fix, then run  sudo bash setup_hub.sh  again."
    exit 1
  fi
}

# ------------------------------------------------------------------ main
SITE="${SITE_GIVEN:-$(saved_site)}"
case "${1:-all}" in
  all)      run_all ;;
  site)     step_site ;;
  packages) need_site; step_packages ;;
  uplink)   step_uplink ;;
  dhcp)     need_site; step_dhcp ;;
  check)    need_site; step_check ;;
  status)   step_status ;;
  *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
