# SageMic hub - operations

Using and looking after a hub once it is installed. Installing a hub: the
[README](../README.md). Functional test of a hub: [TESTING_HUB.txt](TESTING_HUB.txt).
All the supporting documents: [INDEX.md](INDEX.md).

- [Procedures](#procedures): using the control page, adding or renewing the certificates,
  updating the hub from the office, changing the passwords and the update key, reaching a
  station, direct station access, backup and replacing a hub
- [Reference](#reference): network and addresses, connecting from the PC, the setup's output,
  Node-RED pages and logins, Tailscale, cloud upload, looking after itself, everyday use,
  files, what is installed where, security notes

## Procedures
This document is for reference - it is not part of installing the hub.

### Login to Tailscale
Tailescale was installed in Step 6 of README.md for the hub. If your using a different 
computer it will need to be installed on the new computer.
Set up Tailscale first - see [README step 6](../README.md#6-setup-tailscale-for-remote-access).


### Using the Control Page
The control page is the everyday way to look after the stations, without opening the Node-RED
editor:
- on site (possible connections include a computer on the Starlink router's Wi-Fi, or cabled to the hub's eth1):
  `http://sagemic-hub.local:1880/sagemic/control`
- from the office (Tailscale): `http://sagemic-hub-site0:1880/sagemic/control` (your site number
  in place of 0)

**Logging in.** The browser asks for a username and password: `viewer` and the control page
password. Every change - saving settings, sending a command, uploading or installing software, sending a model
- opens a box that asks for the **admin password** (the Node-RED editor login). 
Tick **Allow changes for 15 minutes** in that box to not be asked
again for 15 minutes; the header then shows "Changes allowed until ..." and **Lock** ends it
early. Reloading the page asks again. After five wrong admin passwords in a row, changes are
paused for 1 minute.

At the top: the hub's self-check, the clips on the hub and the free space, the cloud upload
state, the hub's own software version, and **Refresh**. The version line reads e.g.
"Hub software: commit 6e44dc9 (2026-11-23)" - the commit of the hub folder (sagemic_hub) that
`setup_hub.sh` last installed, to compare with GitHub; "with local
changes" means files on the hub differ from that commit. The page refreshes itself every 15 seconds (every 2 seconds while a
software update runs or a model is being sent).

#### Stations
One row per station: Address (its IP address), State, Version, Model (the model it uses - see
[Model on the Stations](#model-on-the-stations)), Clips today (on the station /
received by the hub), Waiting (clips not yet sent), Last detection, Detector (running or
paused, and "clock not synced" if the station's clock is off) and Warnings.
The Version column has a mark that compares the station's version with the station software
ready to install (see Update software below):
- **up to date** - the same version;
- **older** - an older version;
- **different** - anything else (for example a newer version after a roll back).

Click a station to open its settings and commands below.

#### Settings
The settings of the selected station, read from the station itself (the station must be
online). Change the values, then **Save** (asks for the admin password). A value out of range,
or anything but true or false where that is asked for, is refused, with the reason in a pop-up.
 **Read again** reloads them from the station, **Discard changes** undoes edits not
yet saved. 

**Active hours** must add up to at least 2 hours a day. Write one period as `05:00-10:00`; for
several periods, separate them with a comma: `05:00-10:00,16:00-20:00` (listening 05:00 to 10:00
and 16:00 to 20:00). Under the field, the page says what the
hours mean while you type, e.g. "Listening 23 h a day (08:00 to 07:00, past midnight). Not listening
1 h a day (07:00 to 08:00)." - a period whose end is earlier than its start runs past midnight.
Saving new active hours always asks to confirm that summary first.

**USB power off outside active hours** (right below **Active hours**) switches the station's HaLow
dongle off outside its active hours to save power; the station is then offline. Turning it on, or
changing the active hours while it is on, first shows a warning with the summary and the hours the
station will be offline; **Yes, switch it off** (or **Yes, save**) goes on, **Cancel** saves nothing.
The station comes back online when the active hours start. Note that it takes about 2 minutes for the 
HaLow dongle to re-connect.

#### Commands
Buttons for the selected station: **Send waiting clips**, **Set clock from hub**, **Restart
detector**, **Pause detection** / **Resume detection**, **Clean up now**, **Resend unconfirmed
clips** and **Reboot**. The station's answer shows under the buttons.

**Forget this station** (shown only for a station that is offline or has not reported for 15
minutes) removes it from the station list. This is for a station that was renamed or retired. It asks
to confirm, then for the admin password. A station that is still running comes back with its next report.

#### Update software on the Stations
1. **Select a file to upload:** choose the station software zip on the PC and press **Upload**.
   The file name is the version. The format for the name of the zip file must be
   `SageMicStation_Version_nnn` where `nnn` is the next numbered version, e.g.
   `SageMicStation_Version_004.zip` (the page shows the next one under "Select a file to
   upload"). A wrong name is shown in red under **Choose File** as soon as the file is chosen,
   with the number to use. The hub also refuses a number already used for different files;
   uploading the same zip again is fine. How to make the zip from GitHub (tag the commit, then
   `git archive`): [STATION_UPDATES.txt](STATION_UPDATES.txt), step 1.
2. **Station software ready to install:** shows the uploaded version, its size and when it was
   uploaded. The hub keeps the newest 5.
3. **Install on:** choose one station, or all of them.
4. **Installed on the station:** shows the version the chosen station is currently running
   and when it was installed, or "no package installed yet (bench install, software …)" for a station 
   that has not been updated in the field.   After a rollback or a failed update it also shows that update's
   result. Then:
   - **Install** - install the ready version;
   - **Reinstall same version** - install it again (for example after a failed install);
   - **Roll back** - go back to the station's previous version.

   Try one station first, then all. The progress of each station shows below the buttons,
   stage by stage. If a station fails its health check after installing, it rolls back to its
   previous version automatically, and the progress shows that ("rollback ✓").

#### Model on the Stations
All stations use the same model: the standard BirdNET model, a species list (only the listed
species are reported), or a custom classifier trained with BirdNET-Analyzer.
1. **Select a model to upload:** choose the model zip, named `SageMicModel_nnn.zip` with the next
   number (shown under "Select a model to upload"), and press **Upload**.
2. **Model to send:** choose it, then **Send to all stations**. The hub sends it to one station at
   a time; the progress of each station shows below the buttons. Each station tests the model
   before using it, and goes back to its previous model if its detector does not start with it.
   Stations that are offline, or drop out during the transfer, get the model by themselves once
   they are back online (within 24 hours), continuing from the parts they already have.
3. The **Model** column in the Stations table shows the model each station uses. A model that did
   not work shows only in the progress below the buttons.

**Use standard BirdNET on all stations** goes back to the standard model; choosing an earlier
model and **Send to all stations** goes back to it. What goes in the zip, and what each message
means: [MODEL_UPDATES.txt](MODEL_UPDATES.txt).

### Adding the certificates later, or renewing them
The certificate is valid for 1 year. The control page shows how many days are left, and the
hub's self-check warns there from 30 days before it runs out (setup warns from 60 days).
To install renewed certificates - from the office, over Tailscale
(with the hub online for example through Starlink, the Tailscale app signed in on the PC;
 `<N>` is the site number):

1. Put only the three files (the hub's certificate `....crt`, its key `....key` and the CA
   `rootCA.pem`) in a new folder named certs on the PC, then copy that folder to the hub, in
   PowerShell on the PC:
   ```
   scp -r C:/Users/<your folder>/Documents/certs pi@sagemic-hub-site<N>:/home/pi/SageMicHub/certs
   ```
2. From a terminal on the PC, SSH into the hub, then install them:
   ```
   ssh pi@sagemic-hub-site<N>
   sudo bash ~/SageMicHub/setup_hub.sh upstream
   ```
   It checks that the key belongs to the certificate and the CA signed it, installs them in
   /etc/sagemic-hub/certs (root only), shows the new expiry date, tests the login and restarts the
   uploader. Nothing else is touched: Tailscale, Starlink and the stations keep running. If a file
   is wrong it says why and keeps the old certificate.
   Other broker: `sudo UPSTREAM_HOST=... UPSTREAM_PORT=... bash ~/SageMicHub/setup_hub.sh upstream`
3. Delete the copies (the whole certs folder): `rm -r ~/SageMicHub/certs`
4. Make a new backup (it holds the certificates):
   ```
   sudo bash ~/SageMicHub/setup_hub.sh backup
   ```
   and copy it to the PC, in PowerShell on the PC:
   ```
   scp "pi@sagemic-hub-site<N>:sagemic-backup-*.tgz.enc" C:/Users/<your folder>/Documents/
   ```

Check: the control page shows "Cloud upload (...): connected"; clips that waited upload by
themselves.

### Updating the hub from the office
(Not through Node-RED: that would give the editor login full control of the hub.)
1. Connect to the hub: `ssh pi@sagemic-hub-site<N>`
2. Backup first: `sudo bash ~/SageMicHub/setup_hub.sh backup`
3. Check that the hub gets its software from GitHub (~/SageMicHub is the sagemic_hub folder
   of the sagebrush-xylem copy, so git works from there):
   ```
   cd ~/SageMicHub
   git remote -v
   ```
   It should show `https://github.com/conservationtechlab/sagebrush-xylem.git`. A hub installed from a bundle shows a `.bundle` path instead; point
   it at GitHub once:
   ```
   git remote set-url origin https://github.com/conservationtechlab/sagebrush-xylem.git
   ```
4. Get the new version from GitHub (the hub needs internet):
   ```
   git pull
   ```
   Refused with "divergent branches" (the first time after a bundle install, when the bundle's
   commit is not the one on GitHub): take GitHub's version as it is. The hub's certificates,
   keys and passwords are not in git, so they stay:
   ```
   git fetch origin
   git reset --hard origin/main
   ```
5. Run the setup INSIDE tmux, so a dropped connection does not stop it halfway:
   ```
   tmux new -s setup
   sudo bash ~/SageMicHub/setup_hub.sh
   ```
   Connection dropped? ssh in again and `tmux attach -t setup`
   (tmux is installed on every hub by the setup.)
6. Check the version: the setup's output and the control page (top, "Hub software: ...") show
   the commit now installed: the newest commit that changed the sagemic_hub folder. It should
   match that commit on GitHub (or the tag you pulled). On the hub:
   `git -C ~/SageMicHub log --oneline -1 -- .`

To keep track of which hubs run which version, tag hub releases on GitHub like the station
software (e.g. `git tag -a SageMicHub_v001 -m "what changed"`, then
`git push origin SageMicHub_v001`). The control page then shows the tag, and a hub can be set to
exactly that version with `git checkout SageMicHub_v001` instead of `git pull` (step 4).

The setup keeps eth1 and Tailscale as they are, so the connection you are
using stays up. Avoid changing the uplink or the firewall from afar: a
mistake there needs a site visit.

### Changing the passwords and the update key
1. From a terminal on the PC, SSH into the hub:
   - on site: `ssh pi@sagemic-hub.local`
   - from the office (Tailscale): `ssh pi@sagemic-hub-site<N>`
2. Run the command for what you want to change. Each asks for the new value.

   | To change | Command |
   |---|---|
   | Node-RED editor password (user admin) | `sudo bash ~/SageMicHub/setup_hub.sh password editor` |
   | Control page password (user viewer) | `sudo bash ~/SageMicHub/setup_hub.sh password page` |
   | Update key | `sudo bash ~/SageMicHub/setup_hub.sh keys` |

   - A password is asked twice, to catch typing mistakes. Use a different password for
     the editor and for the control page. Node-RED restarts automatically; anyone logged in
     to its pages logs in again with the new password.
   - Update key: press Enter to keep the current one, or type `new` for a new one.
     A new key is only needed if the old one was given out by mistake: every station
     must then get the same new key (`UPDATE: KEY` in its config.yaml), or it no
     longer accepts software updates.
3. Keep the new password or key with the project notes.
4. Make a new backup and copy it off the hub:
   ```
   sudo bash ~/SageMicHub/setup_hub.sh backup
   ```
   Copy the new backup file to the PC - see [Backup, and replacing a hub](#backup-and-replacing-a-hub).

### Reaching a station (SSH, and copying files)
A station on HaLow is reached **through the hub**: the PC connects to the hub, and the hub passes
the connection on to the station. Everything below is typed in a terminal on the PC (for example
Windows PowerShell), not on the hub.

**1. What you need**
- The **station's IP address**: on the control page, column Address (e.g. `192.168.100.50`).
- The **hub's address**:
  - on site or on the bench (the PC on the same network as the hub - the Starlink router's Wi-Fi,
    the Wi-Fi network the hub is on, or a cable to the hub's eth1): `sagemic-hub.local`;
  - from the office (the Tailscale app signed in on the PC): `sagemic-hub-site<N>`, e.g.
    `sagemic-hub-site0` for site 0.
- Two passwords: the **hub's** `pi` password and the **station's** `pi` password (the ones set in
  Raspberry Pi Imager for each card).

On the bench, while the station still has its own Wi-Fi, it is simpler to connect to it directly
(one key, one password): `ssh pi@<station name>.local`. Going through the hub is for stations on
HaLow only.

**2. Log in to the station**
```
ssh -J pi@sagemic-hub.local pi@192.168.100.50
```
(from the office: `ssh -J pi@sagemic-hub-site0 pi@192.168.100.50`). It asks, in this order:
1. The first time only - the **hub's** key:
   `The authenticity of host 'sagemic-hub.local (...)' can't be established ... (yes/no/[fingerprint])?`
   Type `yes`.
2. The **hub's** password: `pi@sagemic-hub.local's password:`
3. The first time only - the **station's** key: `The authenticity of host '192.168.100.50' ...`
   Type `yes`.
4. The **station's** password: `pi@192.168.100.50's password:`

Each password prompt names the computer it belongs to. The prompt then shows the station's name
(e.g. `pi@canyon-north:~ $`). `exit` ends the session.

**3. Copy files to or from the station**
To the station (lands in `/home/pi`):
```
scp -J pi@sagemic-hub.local C:\Users\<your folder>\Documents\<file> pi@192.168.100.50:
```
From the station to the PC:
```
scp -J pi@sagemic-hub.local pi@192.168.100.50:<path on the station> C:\Users\<your folder>\Documents\
```
The questions and passwords come in the same order as in step 2.

**4. If it says "REMOTE HOST IDENTIFICATION HAS CHANGED!"**
The PC remembers the key of every computer it has connected to. A rewritten SD card, or a
different Pi now at that address, has a new key, and `ssh`/`scp` then stops with this warning.
1. Find which computer it means: the line `Host key for <address> has changed` (the hub's name, or
   the station's IP address).
2. If that hub or station was rewritten, or the Pi was swapped, remove the old key:
   ```
   ssh-keygen -R 192.168.100.50
   ```
   (or `ssh-keygen -R sagemic-hub.local` for the hub).
   If **neither** was rewritten or swapped, do not go on: check on the control page which station
   has that address first.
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
| `Could not resolve hostname sagemic-hub.local` | the PC is not on the hub's network | connect the PC to the hub's network (step 1), or from the office use `sagemic-hub-site<N>` |
| `Could not resolve hostname sagemic-hub-site<N>` | the Tailscale app is not signed in on the PC | open the Tailscale app and sign in (the same account as the hub) |
| `Connection timed out` after the hub's password | the station is offline | check the station's State on the control page; with USB power off outside the active hours it is offline until they start |
| `Permission denied, please try again.` | wrong password | the prompt before it names the computer (hub or station) - type that one's password |

**6. Shorter commands (optional, once per PC)**
A short name per station saves typing the hub and the address each time. Open the PC's SSH
settings file in Notepad:
```
notepad $HOME\.ssh\config
```
(Notepad asks to create it the first time - Yes.) Add one block per station, with its name, its
IP address and the hub's address, and save:
```
Host canyon_north
    HostName 192.168.100.50
    User pi
    ProxyJump pi@sagemic-hub.local
```
Then `ssh canyon_north` logs in, and `scp <file> canyon_north:` copies to it - the same questions
and passwords as in step 2. From the office, use `ProxyJump pi@sagemic-hub-site<N>` instead
(a second block with another name, e.g. `canyon_north_office`, keeps both).

**7. No passwords (optional, once per PC)**
An SSH key lets the PC log in to the hub and the stations without passwords. On the PC, make a key
once (press Enter at each question):
```
ssh-keygen -t ed25519
```
Give it to the hub (asks for the hub's password one last time):
```
type $HOME\.ssh\id_ed25519.pub | ssh pi@sagemic-hub.local "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```
and to each station (asks for the hub's and the station's password one last time):
```
type $HOME\.ssh\id_ed25519.pub | ssh -J pi@sagemic-hub.local pi@192.168.100.50 "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
```
A rewritten SD card forgets the key: give it to that hub or station again.

### Turning on direct station access
Normally an office computer reaches a station by going through the hub:
`ssh -J pi@sagemic-hub-site<N> pi@<station IP>`. Direct station access lets it use
`ssh pi@<station IP>` instead. It also lets every computer on the Tailscale account reach the
whole station network, so turn it on only if it is needed.
1. In a terminal window on the computer, SSH into the hub - on site (laptop on the Starlink
   router's Wi-Fi, or cabled to the hub's eth1):
   ```
   ssh pi@sagemic-hub.local
   ```
   or from the office (Tailscale; site 0 shown):
   ```
   ssh pi@sagemic-hub-site0
   ```
   Enter the Pi's password, then run:
   ```
   sudo bash ~/SageMicHub/setup_hub.sh tailscale --stations
   ```
2. In the [Tailscale admin console](https://login.tailscale.com/admin/machines), open the "..." menu next
   to the hub, choose **Edit route settings** and approve the route.

### Backup, and replacing a hub
Each site's hub holds the passwords and key every station uses. A new hub
with NEW passwords would mean visiting every station - so keep a backup.
Make one after setup, and again after changing a password, the keys or the
certificates:
```
sudo bash ~/SageMicHub/setup_hub.sh backup
```
It asks for a passphrase (keep it with the project notes) and writes an
encrypted file such as `/home/pi/sagemic-backup-site3-20261027-1400.tgz.enc`. The screen shows:
```
=== Backup of site 0's passwords, keys and certificates
  The file holds every password and the cloud key: the passphrase protects it.
  Keep the passphrase with the project notes - without it the backup is useless.
  Backup passphrase (8+ characters):
  Same passphrase again:
  OK    saved /home/pi/sagemic-backup-site0-20261029-1344.tgz.enc (8 KB)
        Copy it off the hub (WinSCP, or scp in PowerShell) to the project's secure folder - not only on this card.
        Make a new one after changing a password, the keys or the certificates.
```
Copy that off the hub to the PC - with WinSCP (drag it from /home/pi), or with PowerShell on the PC:
```
scp "pi@sagemic-hub.local:sagemic-backup-*.tgz.enc" C:/Users/<your folder>/Documents/
```
It holds the site number, MQTT logins,
update key, Node-RED logins, cloud
settings and certificate, the fixed addresses, and the stations the hub knows.
Not in it: the clips (they are on the NAS) and the Tailscale connection - a replacement hub is
connected to Tailscale again with `setup_hub.sh tailscale` (step 7 below).

Replacing a hub (dead card or dead Pi):
1. Switch the old hub off for good (two hubs with one site's settings
   fight over the cloud connection and the addresses).
2. Write a new SD card on the office computer: Raspberry Pi Imager -> your Raspberry Pi model ->
   Raspberry Pi OS (64-bit) (Lite is enough) -> the card -> Edit settings:
   hostname `sagemic-hub`, your time zone, username `pi` with a password, a Wi-Fi network
   with internet, SSH enabled with password authentication, Raspberry Pi Connect disabled.
   Write it, put it in the Pi, power it up and wait 2 minutes.
3. Connect from the PC. The new card has a new SSH key, so clear the old one first
   (WinSCP asks once to accept the new key):
   ```
   ssh-keygen -R sagemic-hub.local
   ssh pi@sagemic-hub.local
   ```
4. On the hub, install git and tmux, clone sagebrush-xylem and link its sagemic_hub folder to
   ~/SageMicHub (as `pi`, not with sudo):
   ```
   sudo apt update && sudo apt install -y git tmux
   git clone -b main https://github.com/conservationtechlab/sagebrush-xylem.git ~/sagebrush-xylem
   ln -s ~/sagebrush-xylem/sagemic_hub ~/SageMicHub
   ```
5. Copy the backup file from the PC to /home/pi on the hub - with WinSCP (drag it into
   /home/pi), or with PowerShell on the PC:
   ```
   scp C:/Users/<your folder>/Documents/sagemic-backup-site3-....tgz.enc pi@sagemic-hub.local:/home/pi/
   ```
6. Restore, inside tmux so a dropped connection does not stop it:
   ```
   tmux new -s setup
   sudo bash ~/SageMicHub/setup_hub.sh restore ~/sagemic-backup-site3-....tgz.enc
   ```
   Asks for the passphrase, puts everything back, then runs the full setup
   for that site without asking for passwords or keys (needs internet).
7. Tailscale:
   - In the [Tailscale admin console](https://login.tailscale.com/admin/machines) (a website -
     sign in with the Tailscale account), on the Machines page open the "..." menu next to the
     old `sagemic-hub-site<N>` and choose **Remove**.
   - On the hub run `sudo bash ~/SageMicHub/setup_hub.sh tailscale` (add `--stations` if the old
     hub had direct station access). It prints a link: open it in a browser, sign in with the
     Tailscale account and approve the hub.
   - Back in the Tailscale admin console, open the "..." menu next to the new hub and choose
     **Disable key expiry** (and, with `--stations`, **Edit route settings** to approve the route).
8. Plug in the gate. Stations reconnect by themselves with their old
   passwords and addresses - no station visit. The clean-up (step 'care')
   and uploader continue; clips the old hub had not uploaded are lost with
   its card, but the stations keep their sent clips 7 days.

## Reference
How the hub works and where things are - nothing to do here.

### Network: cabling and addresses
- eth0 (built-in port) -> HaLow gate (stations).
- eth1 (USB-Ethernet adapter) -> Starlink router (internet), or a computer for testing.
  The hub never hands out addresses on eth1, so it is safe on the Starlink router's network.
- No Wi-Fi in the field: [HUB_STARLINK.txt](HUB_STARLINK.txt) step 5 turns it off.

Site N = 192.168.(100+N).x, site 0 = bench 192.168.100.x:

| Device | x |
|---|---|
| hub | .1 |
| HaLow gate | .2 |
| stations | .50-.99 |
| station dongles | .200-.249 |
| others | .100-.199 |

Example for site 0:

| Device | Address | |
|---|---|---|
| Hub | 192.168.100.1 | fixed (eth0, HaLow side) |
| HaLow gate | 192.168.100.2 | automatic fixed address (hostname sagemic-gate) |
| Station Pis | 192.168.100.50+ | automatic fixed address (Raspberry Pi MAC) |
| Station dongles | 192.168.100.200+ | automatic fixed address (hostname HT-HD01-... or mp-...) |
| Anything else | 192.168.100.100 - .199 | changes |

No gateway or DNS is handed out. A device moves to its fixed address at its
power cycle (unplug 10 s; `sudo reboot` keeps the old address).
Addresses set by hand in `dhcp_reservations.conf` always win.
Dongle settings: [HALOW_DONGLES.txt](HALOW_DONGLES.txt) (gate and mesh points in Bridge mode;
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

### Setup output
The end of `setup_hub.sh`'s output shows, in this order:
1. **Check** - one line per check: OK, WARN or FAIL, including "hub software: commit ... (date)"
   - the version of the hub folder just installed (also shown on the control page).
2. **For setting up a station** - the station MQTT password and the update key, and where they
   go on a station: `MQTT: PASSWORD` and `UPDATE: KEY` in its `config/config.yaml`, then
   `sudo bash station/install_agent.sh` (SageMic README, "With a SageMic hub").
3. **Hub installation complete.**

If a check fails, the setup ends instead with "Some checks failed - see FAIL above".

Without the certificates in ~/SageMicHub/certs the Check shows:
```
WARN  no cloud upload set up: the clean-up deletes nothing (only uploaded clips are deleted)
(cloud upload not set up: no certificates in /home/pi/SageMicHub/certs - see README.md)
```
Add them with [Adding the certificates later, or renewing them](#adding-the-certificates-later-or-renewing-them).

Show the results again at any time:
- the checks: `sudo bash ~/SageMicHub/setup_hub.sh status`
- the station details: `sudo bash ~/SageMicHub/setup_hub.sh show`

### Node-RED pages and logins
Node-RED is a flow-based, low-code visual programming tool built on Node.js that wires
together hardware devices, APIs and online services. On the hub it is the part that talks to
the stations: it saves every clip a station sends and confirms it back to the station, keeps
the list of stations, and has two web pages:

| | **Control page** | **Node-RED editor** |
|---|---|---|
| Address | `:1880/sagemic/control` (`:1880/sagemic` opens it too) | `:1880` |
| What it's for | **Watching and managing the stations:** an overview of all stations, everyday changes and software updates | **Changing the hub itself:** how Node-RED handles clips, messages and pages |
| What you see | one row per station: name, IP address, state, version, clips, last detection, detector, warnings; refreshes itself - plus each station's **settings**, **commands** (pause, restart, reboot...) and **software updates** | the "flow": boxes and wires that make up the hub's logic |
| Can it change anything? | looking needs only the viewer login; each change (settings, commands, installs) asks for the admin password | yes, anything about the hub's behavior |
| Login | `viewer` (+ admin password for changes) | `admin` |
| Who uses it | anyone who checks on or runs the stations | only whoever maintains the hub's software |

The [Control Page](#using-the-control-page) lets a user monitor the stations and send software
updates to them without being able to modify Node-RED settings. The passwords for the two logins
(`viewer`, `admin`) are set during the setup. To change them: [Changing the passwords and the update key](#changing-the-passwords-and-the-update-key).
What each part of the flow does: [NODE_RED.md](NODE_RED.md).

### Tailscale: admin console, app and addresses
The hub keeps an outgoing connection to Tailscale; office computers signed in to the same
Tailscale account can then reach the hub. Tailscale has two parts:
- the **Tailscale admin console** - a website,
  [https://login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines),
  opened in any web browser and signed in with the Tailscale account. It manages the account and
  its devices: approving the hub, disabling key expiry, approving station routes, removing an old
  hub. No app is needed for it.
- the **Tailscale app** - installed on each office computer that needs to reach the hub. It
  connects that computer to the hub, so the hub's pages and SSH open from the office. (With the
  app installed, right-click its icon in the taskbar and choose **Admin console...** to open the
  website.)

From an office computer with the Tailscale app signed in (site 0 shown - use your site number
in place of 0). Web pages open in a browser; for SSH type the command in a terminal (for
example Windows PowerShell), then the Pi's password. If the hub's name does not work, use its
100.x.y.z address, shown next to it in the Tailscale admin console.

| Address | Open in | What |
|---|---|---|
| `http://sagemic-hub-site0:1880/sagemic/control` | web browser | control page: the stations, settings, commands, updates |
| `http://sagemic-hub-site0:1880` | web browser | Node-RED editor - use only to modify the code |
| `ssh pi@sagemic-hub-site0` | terminal window | SSH into the hub |
| `ssh -J pi@sagemic-hub-site0 pi@<station IP>` | terminal window | SSH into a station, through the hub - the station's IP address is on the control page, e.g. 192.168.100.50 ([step by step](#reaching-a-station-ssh-and-copying-files)) |
| `ssh pi@<station IP>` | terminal window | SSH into a station directly - only if [direct station access](#turning-on-direct-station-access) is turned on |

### Cloud upload (clips to the cloud broker 132.249.238.9)
The hub uploads every saved clip (.flac file), oldest first, to the cloud TBMQ broker
over MQTT with TLS certificates, as `sagemic/site<N>-<station>/<clip>.flac`
(N = the site number), so on the NAS each station's folder carries its site:
for example, `Saguaro/sagebase/sagemic/site3-canyon_north`, or `Saguaro/sagebase/sagemic/site3-canyon_south`.
Two sites can then both have a canyon_north without their clips mixing.
A clip counts as uploaded only once the broker confirms it; without internet the clips wait on the hub and are sent
once internet is connected.
A clip that fails 3 times in a row while connected is set aside so it cannot hold up the others; the
control page shows how many are set aside, and they are tried again once a day.

The upload's state is shown on the control page. To watch it live on the hub SSH pi@sagemic-hub.local, then:
`journalctl -u sagemic-upstream -f` (Ctrl+C to stop).
Uploaded clips are listed in /var/lib/sagemic-upstream/upstream_sent.log (only root can change it).

### Self maintenance
- **Clean-up (hourly):** clips the cloud broker has confirmed are deleted from the
  hub after 30 days, or sooner (oldest first) when less than 4 GB is free.
  A clip not yet uploaded is never deleted. If there is no cloud connection, the
  files are not deleted. To manually delete files, use: `sudo python3 /usr/local/sbin/sagemic-prune --dry-run`
- **Self-check (every 5 min):** containers, MQTT through Mosquitto, Node-RED online,
  control page, DHCP, time server, disk, days left on the cloud certificate. 
  If the broker or Node-RED keeps failing, the containers are restarted after
  3 failed checks and the hub after 6 (at most once per 6 hours). This will not occur in the
  first 5 minutes after a restart.
  The log can be checked at: `journalctl -t sagemic-health` 
- **Hardware watchdog:** the Pi's built-in watchdog restarts the Pi if the system hangs.
### Status and Monitoring

| | |
|---|---|
| Control page | `http://sagemic-hub.local:1880/sagemic/control` - see [Using the Control Page](#using-the-control-page) |
| Node-RED editor | `http://sagemic-hub.local:1880` - see [Node-RED pages and logins](#node-red-pages-and-logins) |
| Clips on the hub | `/srv/sagemic/clips/<station>/<date>/` + detections.csv, status_log.csv (copy off with WinSCP, or `scp -r pi@sagemic-hub.local:/srv/sagemic/clips/<station> .` in PowerShell) |
| Reach a station | `ssh -J pi@sagemic-hub.local pi@<station IP>` (from the office: `ssh -J pi@sagemic-hub-site<N> pi@<station IP>`) - the station's IP address is on the control page. Step by step, copying files, and what to do about warnings: [Reaching a station](#reaching-a-station-ssh-and-copying-files) |
| Overview | `sudo bash setup_hub.sh status` |
| Devices | `sudo bash dhcp/install_dhcp_server.sh status` |
| Watch DHCP requests live (troubleshooting) | `sudo journalctl -u dnsmasq -f` (Ctrl+C to stop) |
| Logs | `cd /opt/sagemic-hub && sudo docker compose logs --tail 50 nodered` (or mosquitto) |
| Restart | `cd /opt/sagemic-hub && sudo docker compose restart` |

| To | Run |
|---|---|
| Change a password or the update key | see [Changing the passwords and the update key](#changing-the-passwords-and-the-update-key) |
| Station MQTT password, update key | `sudo bash setup_hub.sh show` |
| Wi-Fi off at every power-up / back on | `sudo bash setup_hub.sh wifi off` (`wifi on`) |
| Different site number | `sudo bash setup_hub.sh` (asks again) |

Updating station software: on the control page - see
[Update software on the Stations](#update-software-on-the-stations). Making the zip, step by step:
[STATION_UPDATES.txt](STATION_UPDATES.txt). The zip name pattern is set in docker-compose.yml
(`SAGEMIC_VERSION_PREFIX`, `SAGEMIC_VERSION_DIGITS`).

Changing the stations' model: on the control page - see
[Model on the Stations](#model-on-the-stations), and [MODEL_UPDATES.txt](MODEL_UPDATES.txt).

### Files in the hub folder (sagemic_hub)

| File | What |
|---|---|
| `setup_hub.sh` | the whole setup, also status / password / keys |
| `dhcp/` | DHCP + time server (install_dhcp_server.sh, used by setup_hub.sh), automatic fixed addresses |
| `docs/HALOW_DONGLES.txt` | HaLow dongle settings (the gate and the stations' mesh points) |
| `docker/docker-compose.yml` | Mosquitto (MQTT broker) and Node-RED |
| `docker/mosquitto.conf` | Mosquitto's settings (logins and topic rules: written by setup) |
| `nodered/flows.json` | the hub's Node-RED flow |
| `nodered/settings.js` | Node-RED settings (password filled in by setup) |
| `tools/sagemic-hub-firewall` | MQTT only from the HaLow side |
| `docs/HUB_STARLINK.txt` | connecting the hub to Starlink at the site, and checking it |
| `docs/STATION_UPDATES.txt` | updating the station software from the hub, step by step, and how it works |
| `docs/MODEL_UPDATES.txt` | changing the stations' model from the hub, step by step, and how it works |
| `docs/TESTING_HUB.txt` | functional test of an installed hub and its stations |
| `docs/HUB_OPERATIONS.md` | this file: using and looking after the hub |
| `docs/INDEX.md` | list of all the supporting documents |
| `docs/NODE_RED.md` | what Node-RED on the hub does, section by section, and how to use its editor |

### Installed on the Pi
The setup installs the packages and containers, the DHCP and time server, the firewall,
Mosquitto (with the MQTT logins - Mosquitto refuses clients without one), Node-RED and the
self-maintenance. With the certificates in ~/SageMicHub/certs it also starts the cloud upload.

| Folder | What |
|---|---|
| `/opt/sagemic-hub` | docker-compose.yml, hub.env (keys), nodered/ (flows, settings), mosquitto/ (mosquitto.conf, passwd, acl) |
| `/srv/sagemic` | clips, csv logs, updates |
| `/etc/sagemic-hub` | site number, automatic fixed addresses, MQTT logins (root only) |

### Security notes
- MQTT needs a login. Stations share one login that can only send their
  clips and reports and read their commands - not confirm clips, send
  commands or updates (only Node-RED can). The firewall lets only the HaLow
  side reach MQTT, and WPA3 on the HaLow dongles protects the link.
- Node-RED and the control page need passwords.
- Docker's ports are IPv4 only, and eth1 takes no internet IPv6 address (only
  link-local), so nothing is reachable over IPv6 from outside. The Starlink
  router lets nothing in from the internet unless you set up port forwarding (don't).
- Every station can read the other stations' commands (one shared station
  login), but cannot send any: only the hub can. Signed updates are not affected.
