# SageMic hub - install

How to install a SageMic hub.

The hub sits between the HaLow network and Starlink. It is the DHCP and time server for the
HaLow network: it gives every station, station dongle and the HaLow gate its address, and
gives the stations the correct time. Starlink is the hub's own internet connection (backhaul).

How it all works, and using the hub after installation: the [supporting documents](docs/README.md).

It runs:

| Part | Job | Where |
|---|---|---|
| dnsmasq | gives every station, dongle and the gate its address; stations get fixed addresses automatically | system service |
| chrony | gives the stations the correct time (the hub's clock comes from the internet over Starlink) | system service |

The stations reach the hub only, not the internet: the hub hands out no gateway and no DNS.

### Cabling
- eth0 (built-in port) -> HaLow gate (stations)
- eth1 (USB-Ethernet adapter) -> Starlink router (internet), or to a computer for testing.

More about the network and the addresses the hub hands out:
[Network: cabling and addresses](docs/HUB_OPERATIONS.md#network-cabling-and-addresses).

## You need
- Raspberry Pi 4 or 5.
- microSD card 32 GB or more (high-endurance), or an SSD
- Internet for the setup (Wi-Fi or a USB Ethernet adapter).
- The HaLow gate dongle (HT-HD01, Mesh Gate, Bridge mode - see [HALOW_DONGLES.md](docs/HALOW_DONGLES.md))
- A power supply that can feed the Pi and everything on its USB ports:
  - **Raspberry Pi 5:** the Raspberry Pi 27 W USB-C Power Supply, or another USB-PD supply
    that delivers 5 A at 5 V. Only then does the Pi 5 give its USB ports 1.6 A in total. With
    any other supply (for example a 3 A one) it limits all USB ports together to 600 mA,
    which is not enough when the HaLow gate and the USB-Ethernet adapter are powered from
    the Pi's USB ports: the gate browns out and every station loses its link. The Pi warns
    about this on first boot. If the gate has its own power supply, a 3 A supply is enough.
  - **Raspberry Pi 4:** the 3 A USB-C supply; its USB ports get 1.2 A in total.

  To check on a Pi 5: `vcgencmd get_config usb_max_current_enable` shows `=1` when the USB
  ports have the full 1.6 A.
  (Source: Raspberry Pi documentation, "Power supply" and "Universal Serial Bus (USB)".)

## 1. Write the SD card (on your office computer)
Use **Raspberry Pi OS Trixie (Debian 13), 64-bit** (Lite is enough). This is the version the hub
is tested with: test a newer version before using it on a hub.

Raspberry Pi Imager -> your Raspberry Pi model -> Raspberry Pi OS (64-bit), Trixie -> your card ->
Edit settings:

| Setting | Value |
|---|---|
| Hostname | sagemic-hub |
| Locale | your time zone |
| Username | choose a username and a new password. Use this username wherever these documents show `<hub username>` |
| Wi-Fi | a network with internet (office, phone hotspot or Starlink) - this is the local Wi-Fi information to connect to Wi-Fi during setup |
| SSH | Enable SSH, Use password authentication |
| Raspberry Pi Connect | Disable |

Write the SD Card.
Put the card in the Pi, power it up and wait 2 minutes.

## 2. Connect to the Raspberry Pi
Put the office computer on the same Wi-Fi network as the Pi (step 1). The hub is then at
`sagemic-hub.local`. Use a terminal on the computer (such as PowerShell).

**First, clear the old key** (on the office computer) - a new SD card has a new key, and `ssh`
refuses to connect while it remembers an old one
([why](docs/HUB_OPERATIONS.md#connecting-to-the-hub-from-the-pc)):
```
ssh-keygen -R sagemic-hub.local
```
If it says the host was not found, that is fine.

**Then connect:**
```
ssh <hub username>@sagemic-hub.local
```
The first time it asks "Are you sure you want to continue connecting (yes/no)?" - type `yes`,
then the Pi's password.

To close the SSH session, type `exit`.

## 3. Download the hub software
Once connected to the Pi as described in Step 2, install git, then clone the sagebrush-xylem
repository as your own user (not with sudo), and link its `sagemic_hub` folder to `~/SageMicHub` - the
commands in this README use that folder:
```
sudo apt update && sudo apt install -y git
git clone -b main https://github.com/conservationtechlab/sagebrush-xylem.git ~/sagebrush-xylem
ln -s ~/sagebrush-xylem/sagemic_hub ~/SageMicHub
```
(Your home folder now has the folder `sagebrush-xylem`, and `SageMicHub` leading to its
`sagemic_hub` folder.)

## 4. Install and set up the hub
Leave eth0 unplugged until step 5: eth0 must only connect to the HaLow gate dongle.

If you are no longer connected to the Pi from step 3, SSH into it again from a terminal:
```
ssh <hub username>@sagemic-hub.local
```
Then start the setup:
```
cd ~/SageMicHub
sudo bash setup_hub.sh
```
It asks for the **site number**, 1-99. Each site has its own number; the hub then hands out
192.168.(100+site).x - for site 1, 192.168.101.x.

If the connection drops before the setup has finished, SSH in again and run
`sudo bash setup_hub.sh` again - it is safe to run again, and finished steps are quick.

At the end, under **Check**, there is one line per check: OK, WARN or FAIL. All OK means done;
read any WARN line. This WARN is expected here, because the gate is connected in step 5
(site 1 shown):
```
WARN  eth0 has 192.168.101.1 but no link - gate not connected or not powered
```
Then **Hub installation complete.**

If a check fails, the setup ends instead with "Some checks failed - see FAIL above": fix what
the FAIL line says, then run `sudo bash setup_hub.sh` again.

## 5. Connect the HaLow gate
After configuring the Heltec HD-01 gate using the instructions in [HALOW_DONGLES.md](docs/HALOW_DONGLES.md),
plug it into the Pi's Ethernet port (eth0). The gate can take its power from one of the Pi's USB
ports only if the Pi 5 has a 5A power supply; otherwise use a separate power supply for the gate.

**Check that the gate is connected** - wait a minute, then on the hub (over SSH):
1. The cable link is up:
   ```
   ip -br link show eth0
   ```
   Pass: `eth0` shows `UP`. `DOWN` or `NO-CARRIER`: check the cable and that the gate is powered.
2. The hub gave the gate its address:
   ```
   sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh status
   ```
   Pass: under "Devices", a `sagemic-gate` row at `192.168.(100+site).2` (site 1:
   `192.168.101.2`) with the note `fixed`.
   - "fixed ... after a power cycle": unplug the gate's power for 10 seconds, then check again.
   - No `sagemic-gate` row: the gate is not asking the hub for an address - check its
     settings in [HALOW_DONGLES.md](docs/HALOW_DONGLES.md) (hostname `sagemic-gate`, address from the Pi).
   - An `ht-hd01-...` dongle row at .200 instead: the gate was plugged in with its factory
     name, so the hub took it for a station dongle. Set its hostname to `sagemic-gate`, then
     power-cycle the gate **twice** (unplug its power for 10 seconds, wait a minute, again) -
     the first time it asks under the new name, the second time it moves to .2.
3. The gate answers (site 1 shown - use your site's address):
   ```
   ping -c 3 192.168.101.2
   ```
   Pass: 3 replies.

## 6. Connect Starlink
At the site: [HUB_STARLINK.md](docs/HUB_STARLINK.md).
