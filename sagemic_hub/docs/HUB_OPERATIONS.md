# SageMic hub - operations

Using the hub once it is installed. Installing a hub: the [README](../README.md).
Functional test of a hub: [TESTING_HUB.md](TESTING_HUB.md).
All the supporting documents: [README.md](README.md).

- [Procedures](#procedures): reaching a station
- [Reference](#reference): network and addresses, connecting from the PC, what is installed

## Procedures
This document is for reference - it is not part of installing the hub.

### Reaching a station (SSH, and copying files)
A station on HaLow is reached **through the hub**: the PC connects to the hub, and the hub passes
the connection on to the station. Everything below is typed in a terminal on the PC (for example
Windows PowerShell), not on the hub.

**1. What you need**
- The **station's IP address**: on the hub, `sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status`
  lists it under "Devices", type `station` (e.g. `192.168.101.50`).
- The **hub's address**: `sagemic-hub.local`, with the PC on the same network as the hub - the
  Starlink router's Wi-Fi, the Wi-Fi network the hub is on, or a cable to the hub's eth1. (The
  hub is not reachable from the office.)
- Two usernames and passwords: the **hub's** and the **station's** (the ones set in Raspberry Pi
  Imager for each card). They are shown below as `<hub username>` and `<station username>`.

On the bench, while the station still has its own Wi-Fi, it is simpler to connect to it directly
(one key, one password): `ssh <station username>@<station name>.local`. Going through the hub is for stations on
HaLow only.

**2. Log in to the station**
```
ssh -J <hub username>@sagemic-hub.local <station username>@192.168.101.50
```
It asks, in this order:
1. The first time only - the **hub's** key:
   `The authenticity of host 'sagemic-hub.local (...)' can't be established ... (yes/no/[fingerprint])?`
   Type `yes`.
2. The **hub's** password: `<hub username>@sagemic-hub.local's password:`
3. The first time only - the **station's** key: `The authenticity of host '192.168.101.50' ...`
   Type `yes`.
4. The **station's** password: `<station username>@192.168.101.50's password:`

Each password prompt names the computer it belongs to. The prompt then shows the station's name
(e.g. `<station username>@canyon-north:~ $`). `exit` ends the session.

**3. Copy files to or from the station**
To the station (lands in your home folder there):
```
scp -J <hub username>@sagemic-hub.local C:\Users\<your folder>\Documents\<file> <station username>@192.168.101.50:
```
From the station to the PC:
```
scp -J <hub username>@sagemic-hub.local <station username>@192.168.101.50:<path on the station> C:\Users\<your folder>\Documents\
```
The questions and passwords come in the same order as in step 2.

**4. If it says "REMOTE HOST IDENTIFICATION HAS CHANGED!"**
The PC remembers the key of every computer it has connected to. A rewritten SD card, or a
different Pi now at that address, has a new key, and `ssh`/`scp` then stops with this warning.
1. Find which computer it means: the line `Host key for <address> has changed` (the hub's name, or
   the station's IP address).
2. If that hub or station was rewritten, or the Pi was swapped, remove the old key:
   ```
   ssh-keygen -R 192.168.101.50
   ```
   (or `ssh-keygen -R sagemic-hub.local` for the hub).
   If **neither** was rewritten or swapped, do not go on: check on the hub which station has that
   address first (`install_dhcp_server.sh status`).
3. If `ssh-keygen -R` answers `Host ... not found`, remove the line by its number instead. The
   warning shows it as `Offending ... key in ...known_hosts:18` - here 18. In PowerShell, with
   that number in place of 18:
   ```
   (Get-Content $HOME\.ssh\known_hosts)[17]
   ```
   (shows the line - PowerShell counts from 0, so line 18 is `[17]`). If it is the old key for
   that address, remove it (a copy of the file is kept as `known_hosts.bak`):
   ```
   Copy-Item $HOME\.ssh\known_hosts $HOME\.ssh\known_hosts.bak; $k = Get-Content $HOME\.ssh\known_hosts; $k[0..16] + $k[18..($k.Count-1)] | Set-Content $HOME\.ssh\known_hosts -Encoding ascii
   ```
   (`0..16` and `18..` are the lines before and after line 18: with another number, use one less
   and one more.)
4. Run the `ssh` or `scp` command again and type `yes` for the new key.

**5. Other messages**

| Message | Meaning | What to do |
|---|---|---|
| `Could not resolve hostname sagemic-hub.local` | the PC is not on the hub's network | connect the PC to the hub's network (step 1) |
| `Connection timed out` after the hub's password | the station is offline | check the station is listed in `install_dhcp_server.sh status` on the hub; with USB power off outside the active hours it is offline until they start |
| `Permission denied, please try again.` | wrong password | the prompt before it names the computer (hub or station) - type that one's password |

**6. Shorter commands (optional, once per PC)**
A short name per station saves typing the hub and the address each time. Open the PC's SSH
settings file in Notepad:
```
notepad $HOME\.ssh\config
```
(Notepad asks to create it the first time - Yes.) Add one block per station, with its name, its
IP address, the usernames and the hub's address, and save:
```
Host canyon_north
    HostName 192.168.101.50
    User <station username>
    ProxyJump <hub username>@sagemic-hub.local
```
Then `ssh canyon_north` logs in, and `scp <file> canyon_north:` copies to it - the same questions
and passwords as in step 2.

**7. No passwords (optional, once per PC)**
An SSH key lets the PC log in to the hub and the stations without passwords. On the PC, make a key
once (press Enter at each question):
```
ssh-keygen -t ed25519
```
Give it to the hub (asks for the hub's password one last time):
```
type $HOME\.ssh\id_ed25519.pub | ssh <hub username>@sagemic-hub.local "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```
and to each station (asks for the hub's and the station's password one last time):
```
type $HOME\.ssh\id_ed25519.pub | ssh -J <hub username>@sagemic-hub.local <station username>@192.168.101.50 "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```
A rewritten SD card forgets the key: give it to that hub or station again.

## Reference
How the hub works and where things are - nothing to do here.

### Network: cabling and addresses
- eth0 (built-in port) -> HaLow gate (stations).
- eth1 (USB-Ethernet adapter) -> Starlink router (internet), or a computer for testing.
  The hub never hands out addresses on eth1, so it is safe on the Starlink router's network.
- Starlink is the hub's own internet connection: the stations reach the hub only, not the internet.

Site N (1-99) = 192.168.(100+N).x:

| Device | x |
|---|---|
| hub | .1 |
| HaLow gate | .2 |
| stations | .50-.99 |
| station dongles | .200-.249 |
| others | .100-.199 |

Example for site 1:

| Device | Address | |
|---|---|---|
| Hub | 192.168.101.1 | fixed (eth0, HaLow side) |
| HaLow gate | 192.168.101.2 | automatic fixed address (hostname sagemic-gate) |
| Station Pis | 192.168.101.50+ | automatic fixed address (Raspberry Pi MAC) |
| Station dongles | 192.168.101.200+ | automatic fixed address (hostname HT-HD01-... or mp-...) |
| Anything else | 192.168.101.100 - .199 | changes |

No gateway or DNS is handed out. A device moves to its fixed address at its
power cycle (unplug 10 s; `sudo reboot` keeps the old address).
Addresses set by hand in `dhcp_reservations.conf` always win.
Dongle settings: [HALOW_DONGLES.md](HALOW_DONGLES.md) (gate and mesh points in Bridge mode;
use a different Mesh ID per site).

### Connecting to the hub from the PC
- **Cable or Wi-Fi.** With the PC cabled straight to the hub's eth1 nothing needs setting:
  both sides give themselves a 169.254.x.x address, and the hub is at `sagemic-hub.local`
  (sagemic-hub is the hostname typed into Raspberry Pi Imager). The PC and the hub can also
  both be on the same Wi-Fi network.
  On a newly written card eth1 has no 169.254 address until setup has run (its `uplink`
  step sets it up), so for the first login use Wi-Fi. If eth1 still has no 169.254 address
  later: `sudo bash ~/SageMicHub/setup_hub.sh uplink`.
- **Why `ssh-keygen -R` first.** The PC remembers the security key of every Pi it has
  connected to under a name. A freshly written SD card makes a NEW key, so if the PC connected
  to an earlier `sagemic-hub.local` (an older card, or another hub), `ssh` refuses to connect
  and shows
  ```
  @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
  ```
  `ssh-keygen -R sagemic-hub.local` deletes the remembered key for that name. If there is none
  (first time), it just says the host was not found - no harm done. For a Pi reached by its IP
  address: `ssh-keygen -R <the Pi's IP address>`.
- **WinSCP** (Windows Secure Copy) is a free, open-source program for copying files between
  the PC and the Pi by drag and drop: [download](https://winscp.net/eng/download.php). It keeps
  its own list of keys and may ask once to accept a new hub's key.

### Installed on the Pi
The setup installs dnsmasq (DHCP) and chrony (time server), sets eth0 to the hub's fixed
address 192.168.(100+site).1, and sets up eth1 for Starlink (the `sagemic-uplink` connection).

| Where | What |
|---|---|
| `/etc/sagemic-hub` | site number (hub.conf), automatic fixed addresses (auto-reservations) |
| `/etc/dnsmasq.d/sagemic-dhcp*.conf` | DHCP settings, time server option, fixed addresses set by hand |
| `/etc/chrony/conf.d/sagemic.conf` | time server settings |
| `/usr/local/sbin/sagemic-dhcp-event` | gives new stations, dongles and the gate their fixed addresses |
| `/var/backups/sagemic-dhcp` | the previous version of each settings file |
