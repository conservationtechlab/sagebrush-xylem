#!/usr/bin/env python3
"""Register Dragino sensors in ChirpStack from photos of their key stickers.

Step 1, photos to CSV::

    python dragino_photos_to_chirpstack.py extract PHOTO_FOLDER devices.csv \\
        --type temp=T65N --type soil=LA66

Step 2, CSV to ChirpStack::

    python dragino_photos_to_chirpstack.py register devices.csv \\
        --server HOST --tenant-id TENANT_ID \\
        --app temp="Temp Sensors" --profile temp="LHT65N" \\
        --app soil="Soil Sensors" --profile soil="LSE01"

The API key is read from the CHIRPSTACK_API_KEY environment variable.

This script was written with assistance of Claude Opus 5.5.
"""

import argparse
import os

from chirpstack_register import ChirpStack
from device_keys import read_csv, write_csv
from photo_keys import read_folder


def to_dict(pairs):
    """Turn ``["name=value", ...]`` into ``{"name": "value", ...}``.

    Args:
        pairs (list[str]): Values of a repeated ``NAME=VALUE`` option.

    Returns:
        dict[str, str]: Name to value.
    """
    return dict(pair.split("=", 1) for pair in pairs)


def extract(args):
    """Read the photos and write the keys to a CSV file.

    Args:
        args (argparse.Namespace): Parsed ``extract`` options.
    """
    devices = read_folder(args.photos, to_dict(args.type))
    write_csv(args.csv, devices)
    print(f"Wrote {len(devices)} devices to {args.csv}")


def register(args):
    """Create every device in the CSV in ChirpStack.

    Devices that already exist are skipped.

    Args:
        args (argparse.Namespace): Parsed ``register`` options.
    """
    chirpstack = ChirpStack(args.server, os.environ["CHIRPSTACK_API_KEY"],
                            args.tenant_id)
    apps = to_dict(args.app)
    profiles = to_dict(args.profile)
    profile_ids = {t: chirpstack.get_profile_id(name)
                   for t, name in profiles.items()}
    app_ids = {t: chirpstack.get_or_create_application(name)
               for t, name in apps.items()}

    for device in read_csv(args.csv):
        if chirpstack.device_exists(device.dev_eui):
            print(f"{device.dev_eui}: already exists, skipped")
            continue
        chirpstack.create_device(device, app_ids[device.device_type],
                                 profile_ids[device.device_type])
        print(f"{device.dev_eui}: created ({device.device_type})")


def main():
    """Parse the command line and run ``extract`` or ``register``."""
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    ext = sub.add_parser("extract", help="read sticker photos into a CSV")
    ext.add_argument("photos", help="folder of photos")
    ext.add_argument("csv", help="CSV file to write")
    ext.add_argument("--type", action="append", required=True,
                     metavar="TYPE=SN_PREFIX",
                     help="device type and its serial number prefix")
    ext.set_defaults(func=extract)

    reg = sub.add_parser("register", help="create the devices in ChirpStack")
    reg.add_argument("csv", help="CSV file from extract")
    reg.add_argument("--server", required=True, help="ChirpStack host name")
    reg.add_argument("--tenant-id", required=True)
    reg.add_argument("--app", action="append", required=True,
                     metavar="TYPE=APPLICATION",
                     help="application name for a device type "
                          "(created if it doesn't exist)")
    reg.add_argument("--profile", action="append", required=True,
                     metavar="TYPE=PROFILE",
                     help="device profile name for a device type")
    reg.set_defaults(func=register)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
