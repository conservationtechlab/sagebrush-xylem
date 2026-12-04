# Bulk-register Dragino sensors in ChirpStack

Reads the QR codes on photos of Dragino key stickers, writes the keys to a CSV, then registers each device in ChirpStack, named by its DevEUI.

| File | What it does |
|---|---|
| `dragino_photos_to_chirpstack.py` | The script you run |
| `photo_keys.py` | Reads the keys from the photos |
| `chirpstack_register.py` | Creates applications and devices in ChirpStack |
| `device_keys.py` | The device record and its CSV format |

## 1. Install

```bash
python3 -m venv .chirpstack-bulk
source .chirpstack-bulk/bin/activate
pip install -r requirements.txt
```

## 2. Read the photos

Take photos of each of the Dragino device keys and place them in a folder. Multiple device key stickers can be in one photo, it will parse them all.

Determine the prefix of the unique device type (SN) for different Dragino sensors. For example, the LHTN65 Temp sensors have T65N as the SN prefix, and the LSE01 Soil sensors have LA66 as the SN prefix. Change the `--type` arg to define a shorthand for the sensor and the SN prefix you need. This allows the script to decide what Chirpstack "Application" to file a sensor under.

```bash
python dragino_photos_to_chirpstack.py extract ~/path/to/photos devices.csv \
  --type temp=T65N --type soil=LA66
```

Double check `devices.csv` before registering in step 4.

## 3. Make a ChirpStack API key

1. In the ChirpStack web UI, select your tenant, go to **API keys**, then **Add API key**, and copy the token.
2. Copy the tenant ID from the address bar. It's the part after `#/tenants/`, usually seen when you navigate to the "Applications" page.

```bash
read -s CHIRPSTACK_API_KEY && export CHIRPSTACK_API_KEY
```

Copy the key into the terminal after running that command and press enter.

## 4. Register

Ensure that the Device Profiles for each device you are registering already exist in Chirpstack, and use their exact name in the `--profile` arg. 

```bash
python dragino_photos_to_chirpstack.py register devices.csv \
  --server <your-chirpstack-host> --tenant-id <tenant-id> \
  --app temp="Temp Sensors" --profile temp="<temp device profile name>" \
  --app soil="Soil Sensors" --profile soil="<soil device profile name>"
```

Each application is created if it doesn't exist yet. Devices that are already registered are skipped.

### This documentation was written with assistance from Claude Opus 5.5, and validated and edited by @kgarwoodsdzwa
