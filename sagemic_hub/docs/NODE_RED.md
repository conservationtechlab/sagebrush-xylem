# SageMic hub - what Node-RED does, and how to use it

Node-RED runs on the hub (in Docker, next to the Mosquitto MQTT broker). It is the
part that talks to the stations: it saves and confirms every clip, keeps the
station list, shows the control page, sends commands
and sends software updates and models. Everything goes through Mosquitto on the hub over MQTT.

For status and monitoring you do not need the editor: the control page
(`/sagemic/control`, [section 6](#6-control-page-sagemiccontrol)) shows the stations and
changes their settings, sends commands, installs software updates and sends models. The editor is for
looking behind the scenes and for maintaining the flow.

The cloud upload, the clean-up and the hub self-check are NOT in Node-RED:
they are separate services on the hub (`sagemic-upstream`, `sagemic-prune`,
`sagemic-health` - see [HUB_OPERATIONS.md](HUB_OPERATIONS.md#reference)). Node-RED only
shows their state on the control page.

## Opening it

| Page | On site (laptop) | From the office (Tailscale) |
|---|---|---|
| Control page | `http://sagemic-hub.local:1880/sagemic/control` | `http://sagemic-hub-site0:1880/sagemic/control` |
| Editor | `http://sagemic-hub.local:1880` | `http://sagemic-hub-site0:1880` |

Other sites: `sagemic-hub-site<N>`.

Two logins:

| Login | Opens |
|---|---|
| `admin` | the editor - can do everything below (commands, updates). Its password also confirms every change on the control page. |
| `viewer` | the control page. Looking needs nothing more; a change on the control page also asks for the admin password. |

To change the passwords on the hub, SSH into the hub:
```
sudo bash ~/SageMicHub/setup_hub.sh password editor
sudo bash ~/SageMicHub/setup_hub.sh password page
```
The browsers remember a login: to switch user, use a private browser window.

## Using the editor - the basics
- There is one flow tab, "SageMic hub", in sections numbered 1 to 6. Each
  section starts with a grey comment node; click it and open the
  information panel (the "i" icon, top right) to read its notes.
- Buttons are the "inject" nodes with a small square on their left side.
  Clicking the square sends that node's message.
- To change what a button sends (e.g. the station name): double-click the
  node, edit the JSON in "msg.payload", press Done, then press Deploy (top
  right). Until you Deploy, the old text is still what is sent.
- Answers from the stations appear in the Debug sidebar (the bug icon, top
  right). Clear it with the bin icon.
- The small text under a node (its status) shows the last operation.
- Do not delete or rewire nodes. If the flow gets broken, re-running
  `sudo bash ~/SageMicHub/setup_hub.sh` puts the original flow back.
  Note: that also undoes your own edits (station names in buttons, buttons
  you added); the old flow is kept as `/opt/sagemic-hub/nodered/flows.json.bak-...`

## 1. Clips: save, confirm, log
What it does for every clip a station sends:

| Node | What it does |
|---|---|
| clips from stations | receives MQTT topic `sagemic/<station>/<clip>.flac` |
| check clip | ignores anything that is not a proper clip name (`YYYY-MM-DD_HH-MM-SS_species_0.87.flac`) or is empty |
| save clip safely | writes it to `/srv/sagemic/clips/<station>/<date>/`, making sure it is really on the SD card first |
| confirm + csv row | tells the station "saved" (`sagemic/_ctl/<station>/ack`) and adds a row to `/srv/sagemic/clips/detections.csv` |

The station deletes a clip only after this confirmation. If saving fails
(e.g. the disk is full), nothing is confirmed, so the station keeps the
clip and sends it again later.

## 2. Station list (name, IP address, last status)
Every station sends a status report every 5 minutes (its sagemic_agent).

| Node | What it does |
|---|---|
| status reports | `sagemic/_ctl/<station>/status` |
| update station list | keeps the latest report per station: address, version, clips today, clips waiting, last detection, mic level, disk, CPU temperature, warnings; and adds a row to `/srv/sagemic/clips/status_log.csv` |
| online / offline | `sagemic/_ctl/<station>/online` - marks a station online or offline straight away |
| installed versions | `sagemic/_ctl/<station>/update/state` - notes each station's software version |
| station descriptions | `sagemic/_ctl/<station>/describe` - what the control page shows for the station (see section 6) |

Button:
- **Forget a station** - removes a station from the list (e.g. one that was renamed or
  retired). Edit the name first: `{"station": "old-station-name"}`. A station that is still
  running comes back with its next report. The control page has the same thing as a button,
  **Forget this station** (control: forget station, `POST /sagemic/api/forget`), which also
  clears the station's retained messages so it does not come back when Node-RED restarts.

## 3. /sagemic and the station list as data
`/sagemic` (the old station page) opens the control page ([section 6](#6-control-page-sagemiccontrol)),
so old links and bookmarks keep working.

`/sagemic/stations.json` - the station list as data, for other tools (login viewer).

## 4. Commands
Each button sends a command to one station, or to "all". The station's
answer appears in the Debug sidebar as `<station>: <command> -> OK/FAILED`.

Buttons:

| Button | What it does |
|---|---|
| Status now (all) | every station sends its status at once (the control page updates) |
| Send waiting clips now (all) | stations send their waiting clips now instead of at the next timer run |
| Set clocks from the hub (all) | sets each station's clock to the hub's (normally automatic; for a station whose clock is wrong) |
| Restart detector (one station) | restarts BirdNET on one station - edit the station name first |

Other actions a button can send - copy "Restart detector", Deploy, and
change `restart_detector` to one of:

| Action | What it does |
|---|---|
| `pause_detection` | stop saving clips (stays paused after a reboot) |
| `resume_detection` | start again |
| `restart_sender` | restart the send timer |
| `cleanup_now` | delete old confirmed clips on the station now |
| `resend_undelivered` | send again the clips the hub never confirmed |
| `reboot` | restart the station |
| `shutdown` | turn the station off - it needs a power cycle to come back, so only when someone is on site |

Changing a station setting - copy a button and use, for example:
```
{"station": "pi01", "cmd": "set", "args": {"SETTINGS.CONFIDENCE_THRESHOLD": 0.6}}
```
Settings that can be changed this way:

| Setting | What it is |
|---|---|
| `SETTINGS.CONFIDENCE_THRESHOLD` | minimum BirdNET confidence to save a clip (0.01-0.99) |
| `SETTINGS.ANALYZE_INTERVAL_S` | seconds between analysed blocks (0 = continuous) |
| `SETTINGS.ACTIVE_HOURS` | when to listen, e.g. "05:00-10:00,16:00-20:00" |
| `SETTINGS.LATITUDE` / `LONGITUDE` | station position (BirdNET species filter) |
| `SETTINGS.LOCAL_TZ` | time zone, e.g. "America/Los_Angeles" |
| `SETTINGS.MIN_FREE_MB` | stop saving clips below this free space |
| `TIMERS.SEND_INTERVAL_S` | how often clips are sent (seconds) |
| `TIMERS.CLEANUP_INTERVAL_S` | how often old sent clips are deleted |
| `TIMERS.RESEND_AFTER_S` | resend unconfirmed clips after this long |
| `CLEANUP.KEEP_SENT_DAYS` | days a station keeps clips after sending |
| `CLEANUP.MIN_FREE_GB` | clean-up deletes oldest sent clips below this |
| `AGENT.STATUS_INTERVAL_S` | how often the station reports (seconds) |

The station checks each value, saves it in its config.yaml and restarts
what needs it. A wrong value is refused and nothing changes.
To see a station's current settings: `{"station": "pi01", "cmd": "get_config"}`

## 5. Updates (new station software)
Step by step on the control page:
[HUB_OPERATIONS.md - Update software on the Stations](HUB_OPERATIONS.md#update-software-on-the-stations).
The editor's buttons:

| Button | What it does |
|---|---|
| Load package | loads a zip copied to `/srv/sagemic/updates`, e.g. `{"file": "SageMicStation_Version_004.zip"}` - the file name is the version |
| Installed versions? (all) | every station reports its version |
| Update station | installs the loaded package on one station |
| Reinstall same version | installs it even if the station already has it |
| Roll back station | puts back the version from before the last update |
| Update ALL stations | installs it on every station - only after one station has been updated and checked |

Every request is signed with the update key; a station with a different
key refuses it. Progress (verify, check, backup, install, health, done)
appears in the Debug sidebar. If an install fails, the station puts its
old files back automatically.

The control page ([section 6](#6-control-page-sagemiccontrol)) does all of this with buttons.

## 6. Control page /sagemic/control
A web page for monitoring and updating the stations.  Login with user 'viewer', and
the viewer password.  Every change requires the admin password.  
"Allow changes for 15 minutes" keeps it for 15 minutes (the "Lock"
button ends that sooner). 5 wrong passwords in a row pause it for 1 minute.

| Part | What it does |
|---|---|
| Top | **Hub self-check** (OK, or the problems found - from sagemic-health), the clips on the hub and the free space, **Cloud upload** (connected or not, clips waiting, last problem - from sagemic-upstream), and **Hub software** (the hub repository's commit and tag that setup_hub.sh last installed, from /srv/sagemic/hub_version.json). |
| Stations | the station list: Address (its IP), state (online/offline, last report), version (marked up to date / older / different against the software ready to install), clips today (on the station / received), clips waiting, last detection, detector (running / paused / stopped; "clock not synced"), warnings. Click a station to open it. |
| Settings | the station's settings as a form, read from the station itself (labels, ranges and descriptions come from it). Change values, Save: the station checks them and answers "saved" or says what is wrong. Turning on USB power off outside active hours (the HaLow dongle goes off), or changing the active hours while it is on, first asks "are you sure". |
| Commands | send waiting clips, set clock from hub, restart detector, pause / resume detection, clean up now, resend unconfirmed clips, reboot, forget this station. The station's answer shows below. For a station that is offline or not reporting: **Forget this station** (removes it from the list). |
| Update software on the Stations | upload a zip (the file name is its version; a wrong name shows in red under Choose File), see the station software ready to install and what the chosen station has installed (version and time), install it on one station or all stations (an offline station gets it once it is back online, within 24 h, unless the version failed on another station meanwhile), reinstall, roll back - with live progress right below the message: a sentence that is green while it works, red if it failed (FAILED and the reason as FAILURE MODE), amber with ROLLED BACK if the install failed but the station went back to the previous version, and amber while the hub waits for an offline station, and the steps verify, check, backup, install, health, done (a failed install shows red X's). **Versions on the hub** shows the newest version uploaded, and the earlier ones under **Earlier versions** (click to open); a version whose install failed shows "failed:" and the reason in red (kept in /srv/sagemic/updates/versions.json). Which station has which version is in the Stations table. Each number can be used only once - a failed version keeps its number, as its tag on GitHub does. |
| Model on the Stations | upload a model zip (SageMicModel_nnn.zip: a species list, or a custom classifier from BirdNET-Analyzer), send it to all stations one station at a time (stations that are offline or drop out get it once they are back), go back to an earlier model or the standard BirdNET model, stop sending - with progress per station. The Model column in the Stations table shows each station's model. Step by step: [MODEL_UPDATES.txt](MODEL_UPDATES.txt). |

How to use it, step by step: [HUB_OPERATIONS.md - Using the Control Page](HUB_OPERATIONS.md#using-the-control-page).

**What each station shows comes from the station.** A station's agent sends a description
(retained, `sagemic/_ctl/<station>/describe`; the `describe` part of its
`station/manifest.json`):

```
{"app": "SageMic Station",
 "columns": [{"label": "Detector", "path": "services.sagemic_local", "unit": ""}],
 "settings": false,
 "actions": {"send_now": "Send waiting clips"},
 "data": {"label": "BirdNET model", "standard": "standard BirdNET", "help": "..."}}
```

- **columns** - the station's columns in the Stations table: a label, and where the value is
  in the station's status report (`path`, e.g. `disk_free_gb` or `detector.rms_dbfs`).
- **settings** - false: no Settings card for it.
- **actions** - its command buttons; the hub sends only these to it.
- **data** - its data packages (models): the name of the Model section and column, the name of
  its standard model and the help text. Missing (null): the station is left out when a model is
  sent.

A station without a description (the full SageMic Station) gets SageMic's own columns,
commands, settings and model section. So the same hub can serve other applications: their
stations describe themselves. In `docker/docker-compose.yml`, `SAGEMIC_APP_NAME` (default
SageMic) and `SAGEMIC_DEVICE_WORD` (default station) name the page, and
`SAGEMIC_DATA_CHECK` (default birdnet) checks uploaded model zips as BirdNET models - any other
value accepts any zip and leaves the check to the station's own test.

Behind it: "control: ..." nodes in section 6. Settings and commands go to
the station agent and wait up to 20-30 s for its answer; installs go
through "build + sign request" (section 5), so they are signed as usual.
Models go through the "model: ..." nodes at the bottom of the flow: "model:
queue" starts one station at a time (signed with the update key), and "model:
progress" sends each part of the model when the station asks for it
([MODEL_UPDATES.txt](MODEL_UPDATES.txt), "HOW IT WORKS").

## Where things are on the hub

| Path | What |
|---|---|
| `/srv/sagemic/clips/<station>/<date>/` | the clips |
| `/srv/sagemic/clips/detections.csv` | one row per clip |
| `/srv/sagemic/clips/status_log.csv` | one row per station status report |
| `/srv/sagemic/updates/` | update packages (newest 5) and versions.json, the checksum of every version uploaded |
| `/srv/sagemic/models/` | model zips (newest 3) and models.json (checksum and kind of each) |
| `/opt/sagemic-hub/nodered/` | Node-RED's settings and flow |

Logs: `cd /opt/sagemic-hub && sudo docker compose logs --tail 50 nodered`
Restart Node-RED: `cd /opt/sagemic-hub && sudo docker compose restart nodered`

## MQTT topics (for reference)

| Topic | Direction | What |
|---|---|---|
| `sagemic/<station>/<clip>.flac` | station -> hub | a clip |
| `sagemic/_ctl/<station>/ack` | hub -> station | clip saved |
| `sagemic/_ctl/<station>/status` | station -> hub | status report |
| `sagemic/_ctl/<station>/online` | station -> hub | online / offline |
| `sagemic/_ctl/<station>/describe` | station -> hub | what the control page shows for it (retained) |
| `sagemic/_ctl/<station>/cmd` | hub -> station | a command |
| `sagemic/_ctl/<station>/reply` | station -> hub | its answer |
| `sagemic/_ctl/<station>/update/...` | both ways | updates and progress (models too) |
| `sagemic/_ctl/<station>/model/chunk` | hub -> station | a part of a model, when the station asks for it |
