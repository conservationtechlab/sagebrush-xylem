# SageMic hub

The hub sits between the HaLow network and Starlink.
It includes DHCP + time + Mosquitto + Node-RED.

How it all works, and using the hub after installation: the [supporting documents](docs/INDEX.md).

It runs:

| Part | Job | Where |
|---|---|---|
| dnsmasq | gives every station, dongle and the gate its address; stations get fixed addresses automatically | system service |
| chrony | gives the stations the correct time | system service |
| Mosquitto | MQTT broker: stations publish clips and status here | Docker (port 1883) |
| Node-RED | saves clips + confirms them to the stations, control page (stations with IP addresses, commands, software updates) | Docker (port 1880) |
| Tailscale | remote access from the office ([step 6](#6-setup-tailscale-for-remote-access)) | - |

### Cabling
- eth0 (built-in port) -> HaLow gate (stations)
- eth1 (USB-Ethernet adapter) -> Starlink router (internet), or to a computer for testing.

More about the network and the addresses the hub hands out:
[Network: cabling and addresses](docs/HUB_OPERATIONS.md#network-cabling-and-addresses).

## You need
- Raspberry Pi, 2 GB or more (4 GB recommended).
- microSD card 32 GB or more (high-endurance), or an SSD
- Internet for the setup (Wi-Fi or a USB Ethernet adapter).
- The HaLow gate dongle (HT-HD01, Mesh Gate, Bridge mode - see `docs/HALOW_DONGLES.txt`)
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
Raspberry Pi Imager -> your Raspberry Pi model -> Raspberry Pi OS (64-bit)
(Lite is enough) -> your card -> Edit settings:
 
| Setting | Value |
|---|---|
| Hostname | sagemic-hub |
| Locale | your time zone |
| Username | pi, with a new password selected by the user |
| Wi-Fi | a network with internet (office, phone hotspot or Starlink) - this is the local Wi-Fi information to connect to Wi-Fi during setup |
| SSH | Enable SSH, Use password authentication |
| Raspberry Pi Connect | Disable |

Write the SD Card.
Put the card in the Pi, power it up and wait 2 minutes.

## 2. Connect to the Raspberry Pi
Put the office computer on the same Wi-Fi network as the Pi (step 1), or cable it straight to
the hub's eth1. The hub is then at `sagemic-hub.local`. Use a terminal on the computer (such as
PowerShell).

**First, clear the old key** (on the office computer) - a new SD card has a new key, and `ssh`
refuses to connect while it remembers an old one
([why](docs/HUB_OPERATIONS.md#connecting-to-the-hub-from-the-pc)):
```
ssh-keygen -R sagemic-hub.local
```
If it says the host was not found, that is fine.

**Then connect:**
```
ssh pi@sagemic-hub.local
```
The first time it asks "Are you sure you want to continue connecting (yes/no)?" - type `yes`,
then the Pi's password.

## 3. Download the hub software
Once connected to the Pi as described in Step 2, install git, then clone the sagebrush-xylem
repository as `pi` (not with sudo), and link its `sagemic_hub` folder to `~/SageMicHub` - the
commands in this README use that folder:
```
sudo apt update && sudo apt install -y git
git clone -b main https://github.com/conservationtechlab/sagebrush-xylem.git ~/sagebrush-xylem
ln -s ~/sagebrush-xylem/sagemic_hub ~/SageMicHub
```
(There will now be the folder /home/pi/sagebrush-xylem, and /home/pi/SageMicHub leading to its
sagemic_hub folder.)

## 4. Copy the Certificates to the hub
The hub needs three certificate files to upload the clips to the cloud
([Cloud upload](docs/HUB_OPERATIONS.md#cloud-upload-clips-to-the-cloud-broker-1322492389)).
They are not part of the package (the key is secret), so copy them for every new hub. Without
them the setup still works but skips the cloud upload.

(SEE OTHER INSTRUCTIONS FOR CREATING THE CERTIFICATES)

Create the certificates and copy them to your computer:
- the hub's certificate `dd9ff520-....crt`
- its key `dd9ff520-....key`
- the CA `rootCA.pem`

**Copy the three files to /home/pi/SageMicHub/certs on the Pi.** Copy only these three
files - no other certificates, backups, zip files or folders. Two ways:
- *WinSCP* (a free drag-and-drop file copy program -
  [about WinSCP](docs/HUB_OPERATIONS.md#connecting-to-the-hub-from-the-pc)). New Site:
  - SFTP protocol
  - Host name: sagemic-hub.local
  - Username: pi (the username set up in Pi Imager)
  - Password: (enter password that was used in Pi Imager)
  - Port Number: 22 (or use default setting)

  Make a certs folder in /home/pi/SageMicHub (it will look like /home/pi/SageMicHub/certs)
  and drag the three files from the PC into it.
- *PowerShell* (`scp` comes with Windows 10 and 11). Run it on the PC, not in an SSH session
  on the Pi; it asks for the Pi's password. Make a new folder named certs on the PC with only
  the three files in it (not the folder where all the certificates are kept), then copy that
  folder (this creates /home/pi/SageMicHub/certs). Replace the path in the command with the
  location of that certs folder on your PC:
  ```
  scp -r C:/Users/<your folder>/Documents/certs pi@sagemic-hub.local:/home/pi/SageMicHub/certs
  ```

## 5. Install and set up the hub
These steps install the software onto the hub and start the cloud upload
([what the setup installs](docs/HUB_OPERATIONS.md#installed-on-the-pi)).

### 5a. Start the setup
From a terminal, SSH into the Pi and start the setup:
```
ssh pi@sagemic-hub.local
cd ~/SageMicHub
sudo bash setup_hub.sh
```
If the connection drops before the setup has finished, SSH in again and run
`sudo bash setup_hub.sh` again - it is safe to run again, and finished steps are quick.

### 5b. Enter the site number, keys and passwords
The setup asks, in this order:

| Question | Answer |
|---|---|
| Site number | 0 for the bench (lab testing), 1-99 for field sites |
| Update key | press Enter to make a new one. This is the update key that will be installed on the stations |
| Password for the Node-RED Editor | the editor can change hub functionality |
| Password for the Node-RED Control Page | for viewing the control page (the stations, their status and updates). Every change on it - installing software, sending a model, a setting or a command - asks for the editor password as well |

The two passwords are for the hub's web pages: user `admin` for the Node-RED editor, user
`viewer` for the control page
([the pages and their logins](docs/HUB_OPERATIONS.md#node-red-pages-and-logins)).
Keep both passwords with the project notes. To change them later, see
[Changing the passwords and the update key](docs/HUB_OPERATIONS.md#changing-the-passwords-and-the-update-key).

### 5c. Check the result
The setup's output is longer than the screen - scroll up in the terminal window to see all of it.
At the end ([what it shows](docs/HUB_OPERATIONS.md#setup-output)):
1. **Check** - one line per check: OK, WARN or FAIL. All OK means done; read any WARN line.
   A WARN about no cloud upload means the certificates were not found: add them with
   [Adding the certificates later](docs/HUB_OPERATIONS.md#adding-the-certificates-later-or-renewing-them).
   "WARN Tailscale installed but not connected" is expected here: the hub is signed in to
   Tailscale in step 6.
2. **For setting up a station** - the station MQTT password and the update key, and where they
   go on a station. Highlight these lines and copy them into a notepad file, to
   keep with the passwords and notes - they are used when setting up the stations. Shown again any time with
   `sudo bash ~/SageMicHub/setup_hub.sh show`.
3. **Hub installation complete.** Then continue with step 5d.

If a check fails, the setup ends instead with "Some checks failed - see FAIL above": fix what
the FAIL line says, then run `sudo bash setup_hub.sh` again.

### 5d. Delete the certificate copies
The certificates are now installed on the hub (and kept in the backup), so delete the copies
so they are not accessible (this deletes the whole certs folder, including anything else that
was copied into it):
```
rm -r ~/SageMicHub/certs
```

### 5e. Make a backup of password and keys
If the SD card fails, the new hub needs the same passwords and update key as the stations -
the backup holds them. Run:
```
sudo bash ~/SageMicHub/setup_hub.sh backup
```
It asks twice for a passphrase (8 or more characters - keep it with the project notes; without
it the backup is useless) and saves a file such as
`/home/pi/sagemic-backup-site0-20261029-1344.tgz.enc`.
Copy it to the PC - with WinSCP (drag it from /home/pi), or with PowerShell on the PC:
```
scp "pi@sagemic-hub.local:sagemic-backup-*.tgz.enc" C:/Users/<your folder>/Documents/
```
More about the backup and replacing a hub: [Backup, and replacing a hub](docs/HUB_OPERATIONS.md#backup-and-replacing-a-hub).

## 6. Setup Tailscale for remote access
Tailscale lets office computers reach the hub. The steps use the Tailscale admin console (a
website) and the Tailscale app on the office computer
([Tailscale Description](docs/HUB_OPERATIONS.md#tailscale-admin-console-app-and-addresses)).

1. **A Tailscale account.** Create an account at 
   [https://login.tailscale.com/start](https://login.tailscale.com/start)
   (free for personal use), or use the organization's account if there is one. Use the same
   account for the hub and for every office computer. (Sign in with github recommended)
2. **Connect the hub to the account.** On the hub (over SSH: `ssh pi@sagemic-hub.local`), run:
   ```
   sudo bash ~/SageMicHub/setup_hub.sh tailscale
   ```
   Tailscale was installed on the Pi in step 5; this signs the hub in. The above command prints a link. 
   Open that link in a browser on any computer, sign in with the Tailscale account from step 1, 
   and approve the hub. The hub then appears in the account as `sagemic-hub-site<N>` (site 0: `sagemic-hub-site0`).
3. **Disable key expiry.** With the link from Step 2 still connected, navigate to the
   [Tailscale admin console](https://login.tailscale.com/admin/machines) (the approval in step 2
   may already have taken you there). On the Machines page, open the "..." menu next to
   `sagemic-hub-site<N>` and choose **Disable key expiry**. Tailscale normally asks devices to
   sign in again every few months; a hub in the field must not.
4. **Set up on an office computer.** Download Tailscale from
   [https://tailscale.com/download](https://tailscale.com/download) install it and sign in 
   with the same tailscale account - without it the hub's addresses do not open. 

To test the installation, from the office computer, with Tailscale running: over Tailscale, the
hub can be reached through the control page or through SSH (site 0 shown - use your site number
in place of 0).
- **Control page:** open it in a browser. The username is viewer, and the password is the
  password setup during installation:
  `http://sagemic-hub-site0:1880/sagemic/control`
- **SSH:** SSH into the hub, and answer `yes` if it asks whether to continue connecting:
  ```
  ssh pi@sagemic-hub-site0
  ```
  If SSH gives the error "REMOTE HOST IDENTIFICATION HAS CHANGED" (the office computer has
  connected before to a hub with this name, for example before the SD card was written again),
  remove the old key on the office computer, then SSH into the hub again:
  ```
  ssh-keygen -R sagemic-hub-site0
  ```

The tailscale connection addresses can be found here:
[Tailscale: admin console, app and addresses](docs/HUB_OPERATIONS.md#tailscale-admin-console-app-and-addresses).

## 7. Connect the HaLow gate
After configuring the Heltec HD-01 gate using the instructions in `docs/HALOW_DONGLES.txt`,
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
   Pass: under "Devices", a `sagemic-gate` row at `192.168.(100+N).2` (site 0:
   `192.168.100.2`) with the note `fixed`.
   - "fixed ... after a power cycle": unplug the gate's power for 10 seconds, then check again.
   - No `sagemic-gate` row: the gate is not asking the hub for an address - check its
     settings in `docs/HALOW_DONGLES.txt` (hostname `sagemic-gate`, address from the Pi).
   - An `ht-hd01-...` dongle row at .200 instead: the gate was plugged in with its factory
     name, so the hub took it for a station dongle. Set its hostname to `sagemic-gate`, then
     power-cycle the gate **twice** (unplug its power for 10 seconds, wait a minute, again) -
     the first time it asks under the new name, the second time it moves to .2.
3. The gate answers (site 0 shown - use your site's address):
   ```
   ping -c 3 192.168.100.2
   ```
   Pass: 3 replies.
