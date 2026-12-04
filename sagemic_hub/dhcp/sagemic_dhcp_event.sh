#!/bin/bash
# Gives each new SageMic device on the hub's network a fixed address, so nobody
# has to copy MAC addresses by hand. dnsmasq runs this every time a device
# gets an address (installed to /usr/local/sbin/sagemic-dhcp-event by
# install_dhcp_server.sh, step 'dhcp').
#
#   sagemic-dhcp-event add|old|del MAC IP [HOSTNAME]   called by dnsmasq
#   sagemic-dhcp-event classify MAC [HOSTNAME]          prints gate|station|dongle|other
#
# Fixed addresses on the hub's network (first three numbers from the hub):
#   .2         the HaLow gate (hostname sagemic-gate)
#   .50-.99    SageMic station Pis (recognised by their Raspberry Pi MAC)
#   .200-.249  HaLow dongles at the stations (hostname HT-HD01-... or mp-...)
# A device moves to its fixed address after a power cycle (unplug it for 10 s;
# a software reboot keeps the old address) or when its lease runs out.
# Fixed addresses set by hand in dhcp_reservations.conf always win.
# A gate first plugged in under its factory name (HT-HD01-...) gets a dongle
# address; once renamed sagemic-gate it moves to .2 (two power cycles: one to
# ask under the new name, one to move).
set -uo pipefail

AUTO="${SAGEMIC_AUTO:-/etc/sagemic-hub/auto-reservations}"
MANUAL="${SAGEMIC_MANUAL:-/etc/dnsmasq.d/sagemic-dhcp-reservations.conf}"
PIDFILE="${SAGEMIC_DNSMASQ_PID:-/run/dnsmasq/dnsmasq.pid}"
# Raspberry Pi Foundation / Raspberry Pi Ltd MAC prefixes
PI_MACS="b8:27:eb dc:a6:32 e4:5f:01 d8:3a:dd 2c:cf:67 28:cd:c1 88:a2:9e"

classify() {   # mac, hostname
  local mac=${1,,} name=${2:-}
  if [[ "${name,,}" == sagemic-gate ]]; then echo gate
  elif [[ "${name,,}" =~ ^(ht-hd01|mp-) ]]; then echo dongle
  elif [[ " $PI_MACS " == *" ${mac:0:8} "* ]]; then echo station
  else echo other; fi
}

# All fixed addresses as "mac,ip,name" lines (hand-set ones first)
all_reservations() {
  { sed -n 's/^[[:space:]]*dhcp-host=\([^#[:space:]]*\).*/\1/p' "$MANUAL" 2>/dev/null
    grep -v '^[[:space:]]*\(#\|$\)' "$AUTO" 2>/dev/null; } | tr 'A-F' 'a-f' || true
}

# First free address in .first-.last that no device has as its fixed address
next_free() {   # net, first, last, list of used addresses
  local i
  for ((i = $2; i <= $3; i++)); do
    grep -qx "$1.$i" <<<"$4" || { echo "$1.$i"; return 0; }
  done
  return 1
}

case "${1:-}" in
  classify) classify "${2:-}" "${3:-}"; exit 0 ;;
  add|old) ;;
  *) exit 0 ;;
esac

# The name the device itself sent (dnsmasq sets it when a request triggered this
# call). $4 can be the name stored with an earlier fixed address instead, so a
# gate renamed from HT-HD01-... would still look like a station dongle.
mac=${2,,}; ip=${3:-}; name=${DNSMASQ_SUPPLIED_HOSTNAME:-${4:-}}
[[ -n "$ip" ]] || exit 0
net=${ip%.*}
kind="$(classify "$mac" "$name")"
list="$(all_reservations)"
manual_macs="$(sed -n 's/^[[:space:]]*dhcp-host=\([^,#[:space:]]*\),.*/\1/p' "$MANUAL" 2>/dev/null | tr 'A-F' 'a-f' || true)"
# already has a fixed address on this network? (one from another site's network doesn't count)
# Exception: a dongle renamed to sagemic-gate after it got a station dongle address
# (.200+) moves to the gate's .2 - unless that address was set by hand.
while IFS=, read -r m a _; do
  [[ "$m" == "$mac" && "${a%.*}" == "$net" ]] || continue
  if [[ "$kind" == gate && "$a" != "$net.2" ]] && ! grep -qx "$mac" <<<"$manual_macs"; then
    continue
  fi
  exit 0
done <<<"$list"
used="$(cut -d, -f2 <<<"$list")"

case "$kind" in
  gate)    new="$(next_free "$net" 2 2 "$used")" ;;
  station) new="$(next_free "$net" 50 99 "$used")" ;;
  dongle)  new="$(next_free "$net" 200 249 "$used")" ;;
  *)       exit 0 ;;
esac || { logger -t sagemic-dhcp "no free fixed address left for $mac ($name)"; exit 0; }

label="${name:-$mac}"; label="${label//[^A-Za-z0-9_-]/-}"
mkdir -p "$(dirname "$AUTO")"
sed -i "/^$mac,/d" "$AUTO" 2>/dev/null || true     # drop an old-site entry for this device
echo "$mac,$new,$label" >> "$AUTO"
logger -t sagemic-dhcp "fixed address $new for $label ($mac) - it moves there after a power cycle"
# dnsmasq re-reads its hosts file on SIGHUP (main process only, from its pid file)
pid="$(cat "$PIDFILE" 2>/dev/null || true)"
if [[ -z "$pid" ]] || ! kill -HUP "$pid" 2>/dev/null; then
  pkill -HUP -o -x dnsmasq 2>/dev/null \
    || logger -t sagemic-dhcp "could not signal dnsmasq - $new applies after: systemctl restart dnsmasq"
fi
exit 0
