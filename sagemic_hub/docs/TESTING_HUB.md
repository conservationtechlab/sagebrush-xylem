# SageMic hub - functional test

This is a functional test of the hub, with one station on the HaLow network. Do the parts in
order; each says what to do and what "pass" looks like.

Each command says where to type it:

| Label | Where |
|---|---|
| **[hub]** | in a terminal window on the PC, SSH into the hub: `ssh <hub username>@sagemic-hub.local` |
| **[station]** | in a terminal window on the PC, SSH into the station through the hub: `ssh -J <hub username>@sagemic-hub.local <station username>@<station IP>` (the station's IP address is in part 5) |
| **[PC]** | PowerShell on the PC |

`<hub username>` and `<station username>` are the usernames chosen in Raspberry Pi Imager for
each SD card.

The PC is on the same network as the hub's Wi-Fi, the Starlink router's Wi-Fi, or cabled to the
hub's eth1.

Addresses: site N = 192.168.(100+N).x (hub .1, gate .2, stations .50 and up, station dongles
.200 and up). Site 1 is shown below - use your site's numbers.

**You need:**
- The hub, installed ([README](../README.md) steps 1-5), with the gate connected.
- A station: any Raspberry Pi with Raspberry Pi OS and SSH enabled, cabled to a HaLow mesh
  point dongle ([HALOW_DONGLES.md](HALOW_DONGLES.md)). It is only used as a device on the HaLow
  network.
- Starlink (for part 3), another router with internet, or a Windows PC sharing its Wi-Fi
  internet (part 3, "Without Starlink").

## 1. Hub status
**[hub]**
```
sudo bash ~/SageMicHub/setup_hub.sh status
```
Pass: under "Check" every line is OK: DHCP running, time server running, eth0 has
192.168.101.1, hub clock synchronized, internet via eth1 (or via wlan0 before part 3), free
space.

## 2. eth1 port (USB-Ethernet adapter)
Checks the hub's second Ethernet port - the one Starlink is cabled to in the field - by
connecting the PC to the hub through it.

Plug the USB-Ethernet adapter into a blue USB 3 port on the hub and cable the PC's Ethernet port
straight to it (the PC's Ethernet set to automatic, the Windows default). Wait a minute.

**[hub]**
```
ip -br addr show eth1
```
Pass: eth1 is UP with a 169.254.x.x address.

**[PC]**
```
ipconfig
```
Pass: the PC's Ethernet adapter also has a 169.254.x.x address (expected).

**[PC]**
```
ssh <hub username>@<the hub's 169.254.x.x address from above>
```
Pass: you are logged in to the hub. (Use the address, not sagemic-hub.local, so the connection is
sure to go through eth1 and not Wi-Fi.)

Fail:
- eth1 has no 169.254 address: run `sudo bash ~/SageMicHub/setup_hub.sh uplink` and check again.
- eth1 is not listed at all: the adapter is not recognized; try another USB port or adapter.

Unplug the PC's cable afterwards.

## 3. Starlink
Tests that the hub gets an address and its internet through eth1, the way it does from Starlink
at the site (without Starlink, see below).

Cable eth1 to the Starlink router ([HUB_STARLINK.md](HUB_STARLINK.md) steps 1-2).

**[hub]**
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh check
```
Pass: under "Internet (Starlink) connection": "OK internet via eth1" and "OK internet reachable".
("via wlan0": the hub's Wi-Fi is used instead. Run `ip route show default` - the eth1 line must
come first.)

**[hub]**
```
ip -br addr show eth1
```
Pass: eth1 has an address from the Starlink router (not 192.168.101.x), or 192.168.137.x from the
PC.

### Without Starlink
A Windows PC shares its Wi-Fi internet with the hub (Internet Connection Sharing). Needs admin
rights on the PC.

1. On the PC, connected to the internet over Wi-Fi: Control Panel -> Network and Sharing Center
   -> Change adapter settings. Right-click Wi-Fi -> Properties -> Sharing: tick "Allow other
   network users to connect through this computer's Internet connection", and under "Home
   networking connection" choose the PC's Ethernet adapter. OK. (Windows sets the PC's Ethernet
   port to 192.168.137.1 and hands out 192.168.137.x addresses on it.)
2. Cable the PC's Ethernet port to the hub's USB-Ethernet adapter (eth1). Wait a minute, then run
   the checks above.
3. Afterwards untick the sharing box on the PC's Wi-Fi adapter: this puts the PC's Ethernet
   settings back.

This tests the hub side only. The Starlink connection itself is checked at the site
([HUB_STARLINK.md](HUB_STARLINK.md)).

## 4. Gate address (the hub's HaLow dongle (Mesh Gate), cabled to eth0)
**[hub]**
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status
```
Pass: under "Devices", sagemic-gate at 192.168.101.2, note "fixed".

**[hub]**
```
ping -c 3 192.168.101.2
```
Pass: 3 replies.

## 5. Station and station dongle addresses
Power up the station with its mesh point dongle. Wait 3 minutes.

**[hub]**
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status
```
Expected for a new station (example: station "sagemic", dongle "mp-lab1"):

| TYPE | NAME | ADDRESS | NOTE |
|---|---|---|---|
| gate | sagemic-gate | 192.168.101.2 | fixed |
| dongle | mp-lab1 | 192.168.101.102 | fixed 192.168.101.200 after a power cycle |
| station | sagemic | 192.168.101.155 | fixed 192.168.101.50 after a power cycle |

- ADDRESS = the address it has now: a first, automatic one (.100-.199).
- NOTE = the fixed address the hub has reserved for it; it moves there after a power cycle.

(The status also shows each device's MAC, left out here.)

Unplug the station's power for 10 s (`sudo reboot` keeps the old address); if the dongle has its
own power supply, unplug that too. Plug back in, wait 3 minutes.

**[hub]**
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status
```
Pass:

| TYPE | NAME | ADDRESS | NOTE |
|---|---|---|---|
| gate | sagemic-gate | 192.168.101.2 | fixed |
| dongle | mp-lab1 | 192.168.101.200 | fixed |
| station | sagemic | 192.168.101.50 | fixed |

The station at .50 or up and its dongle at .200 or up, NOTE "fixed". (A station that has been on
this hub before is already "fixed" the first time: no power cycle needed.)

**[hub]**
```
ping -c 3 <station IP>
```
Pass: 3 replies.

## 6. Reaching the station through the hub
**[PC]**
```
ssh -J <hub username>@sagemic-hub.local <station username>@<station IP>
```
Pass: it asks for the hub's password, then the station's, and the prompt shows the station's name
([Reaching a station](HUB_OPERATIONS.md#reaching-a-station-ssh-and-copying-files)).

Copy a file from the station, through the hub, to the PC. The file is placed in the folder
PowerShell is in, typically `C:\Users\<your folder>`.

**[PC]**
```
scp -J <hub username>@sagemic-hub.local <station username>@<station IP>:/etc/hostname .
```
Pass: a file named `hostname`, containing the station's name, is in that folder on the PC.

## 7. What the station got from the hub
**[station]**
```
nmcli -g DHCP4.OPTION device show eth0 | tr '|' '\n' | grep -E 'dhcp_server_identifier|ntp_servers|routers|domain_name_servers'
```
Pass: `dhcp_server_identifier = 192.168.101.1` and `ntp_servers = 192.168.101.1`; no routers or
domain_name_servers address (the hub hands out no gateway and no DNS).

Lines starting "requested_" (e.g. `requested_routers = 1`) are expected: they are what the station
asked for, not what the hub gave it.

**[station]**
```
ip route show default
```
Pass: no line with eth0 (a line with wlan0 is fine while the station still has Wi-Fi).

## 8. Hub restart: everything comes back by itself
Tests that after a power loss or restart the hub starts its DHCP and time server, and gives the
gate, the station and its dongle the same fixed addresses, with nobody touching them.

**[hub]**
```
sudo reboot
```
Wait 3 minutes.

**[hub]**
```
sudo bash ~/SageMicHub/setup_hub.sh status
```
Pass:
- Under "Check" every line is OK.
- Under "Devices": sagemic-gate at 192.168.101.2, the station and its dongle at the same addresses
  as at the end of part 5 (e.g. 192.168.101.50 and 192.168.101.200), note "fixed" for all three -
  without touching the gate or the station.

## 9. Station restart: it keeps its fixed address
Tests that the hub gives a station and its dongle the same fixed addresses every time they power
up, so the station can always be found at the same address. This is the station's second power
cycle (the first was in part 5).

Unplug the station's power for 10 s, plug it back in, wait 3 minutes.

**[hub]**
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status
```
Pass: the station and its dongle at the same addresses as at the end of part 5 (e.g.
192.168.101.50 and 192.168.101.200), note "fixed" for both.

**[PC]**
```
ssh -J <hub username>@sagemic-hub.local <station username>@<station IP>
```
Pass: after the hub's and the station's passwords, the prompt shows the station's name.
