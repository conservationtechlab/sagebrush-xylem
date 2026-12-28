# Heltec HT-HD01 HaLow dongles - settings for the hub Pi network

- One dongle at the hub is the **Mesh Gate** (cabled to the hub Pi's eth0).
- One dongle at each SageMic station is a **Mesh Point** (cabled to the station Pi's eth0).
- All of them are in Bridge mode, so the hub Pi hands out every address.

Menu names are from Heltec's Mesh Mode guide; they may differ slightly with the firmware
version.

For setup, the dongle just requires power through the USB-C connector. In the setup mode, the
office computer connects to the dongle over a Wi-Fi connection.

## Opening a dongle's settings page
The dongle takes about 1 minute to power up. While it powers up, the LED is blinking quickly.
When the LED stops blinking, or blinks at a slower rate, perform the steps below.

1. Hold the button 3 s until the light is orange/yellow, then release (configuration mode:
   orange alternating with green or blue). Unplug the Ethernet cable first if you want to
   change Wi-Fi settings.
2. From the office computer, select the dongle from the Wi-Fi list: `HT-HD01-xxxx`, password
   `heltec.org`.
3. Browser: `http://10.42.0.1` (or `http://192.168.100.1`) - the dongle's own addresses in
   configuration mode, not the hub's. Login: username `root`, password `heltec.org`.

Leaving configuration mode without Apply keeps the old settings.

If you need to reset to default settings, hold the button 7 s (white light).

## Hub settings (the gate; the dongle is labeled access point)
Cabling: Ethernet to the Pi's eth0, USB-C for power.

| Menu | Setting | Value |
|---|---|---|
| | Country | US |
| System Configuration | Hostname | `sagemic-gate` |
| 802.11s Mesh Wizard -> Mesh Gate | Mesh ID | `sagemic-mesh` (this is an example). All the stations and the gate must have the same Mesh ID. |
| | Mesh Passphrase | one strong password (12+ characters), kept with the project notes |
| | Bandwidth | needs to match the stations (lower value = longer range, slower data) |
| | Channel | needs to match the stations |
| | Upstream Network | Ethernet |
| | Traffic Mode | Bridge |
| | Enable Access Point | Disabled |
| | 2.4GHz WiFi AP | Off (saves power, nothing to attack; use configuration mode above if you need the settings page without a cable) |

Address assigned: from the Pi. With hostname `sagemic-gate` the hub gives it
192.168.(100+site).2 (e.g. 192.168.101.2 for site 1) by itself (power-cycle it once after the
first start).

## Mesh Point settings (each station)

| Menu | Setting | Value |
|---|---|---|
| | Country | US |
| System Configuration | Hostname | `mp-<station name>`, e.g. `mp-canyon-north` |
| 802.11s Mesh Wizard -> Mesh Point | Mesh ID | `sagemic-mesh` (this is an example). All the stations and the gate must have the same Mesh ID. |
| | Mesh Passphrase | one strong password (12+ characters), kept with the project notes |
| | Bandwidth | needs to match the hub (gate) (lower value = longer range, slower data) |
| | Traffic Mode | Bridge |
| | 2.4GHz WiFi AP | Off (saves power, nothing to attack; use configuration mode above if you need the settings page without a cable) |

Address assigned: the station Pi gets its address from the hub Pi; the mesh point may take one
too - reserve .200 and up.
