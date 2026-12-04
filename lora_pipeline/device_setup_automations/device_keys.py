"""Device key records and reading/writing them as CSV.

This script was written with the assistance of Claude Opus 5.5.
"""

import csv
from dataclasses import asdict, dataclass, fields


@dataclass
class DeviceKeys:
    """One LoRaWAN device's identifiers and OTAA keys.

    Attributes:
        device_type (str): User-defined type name, e.g. ``"temp"``.
        serial_number (str): Serial number printed on the device.
        dev_eui (str): Device EUI.
        join_eui (str): Join EUI (AppEUI).
        app_key (str): Application key.
    """

    device_type: str
    serial_number: str
    dev_eui: str
    join_eui: str
    app_key: str


def write_csv(path, devices):
    """Write devices to a CSV file, one row per device.

    Args:
        path (str): File to write. Overwritten if it exists.
        devices (list[DeviceKeys]): Records to write.
    """
    columns = [f.name for f in fields(DeviceKeys)]
    with open(path, "w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for device in devices:
            writer.writerow(asdict(device))


def read_csv(path):
    """Read devices from a CSV file written by ``write_csv``.

    Args:
        path (str): CSV file to read.

    Returns:
        list[DeviceKeys]: One record per row.
    """
    with open(path, newline="", encoding="utf-8") as handle:
        return [DeviceKeys(**row) for row in csv.DictReader(handle)]
