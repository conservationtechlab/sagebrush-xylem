"""Read Dragino LoRaWAN keys from photos of the key stickers.

Each Dragino sticker has a QR code containing ``SN;DevEUI;AppEUI;AppKey``.

This script was created with assistance from Claude Opus 5.5.
"""

from pathlib import Path

import zxingcpp
from PIL import Image, ImageOps
from pillow_heif import register_heif_opener

from device_keys import DeviceKeys

register_heif_opener()

# zxingcpp is a compiled extension that pylint can't inspect.
read_barcodes = zxingcpp.read_barcodes  # pylint: disable=no-member

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".heic"}


def device_type_for(serial_number, types):
    """Find the device type whose SN prefix matches a serial number.

    Args:
        serial_number (str): The device's serial number.
        types (dict[str, str]): Type name to SN prefix, e.g.
            ``{"temp": "T65N", "soil": "LA66"}``.

    Returns:
        str: The matching type name, or an empty string if none match.
    """
    for name, prefix in types.items():
        if serial_number.startswith(prefix):
            return name
    return ""


def read_photo(path, types):
    """Decode every Dragino QR code in one photo.

    Args:
        path (pathlib.Path): Photo file.
        types (dict[str, str]): Type name to SN prefix.

    Returns:
        list[DeviceKeys]: One record per QR code found.
    """
    image = ImageOps.exif_transpose(Image.open(path))
    devices = []
    for result in read_barcodes(image):
        serial_number, dev_eui, join_eui, app_key = result.text.split(";")
        devices.append(DeviceKeys(
            device_type=device_type_for(serial_number, types),
            serial_number=serial_number, dev_eui=dev_eui,
            join_eui=join_eui, app_key=app_key))
    return devices


def read_folder(folder, types):
    """Decode every photo in a folder.

    Prints one line per photo, with a warning for photos where no QR code
    was found.

    Args:
        folder (str): Folder of photos.
        types (dict[str, str]): Type name to SN prefix.

    Returns:
        list[DeviceKeys]: Records from all photos.
    """
    devices = []
    for path in sorted(Path(folder).expanduser().iterdir()):
        if path.suffix.lower() not in IMAGE_EXTS:
            continue
        found = read_photo(path, types)
        if found:
            print(f"{path.name}: " + ", ".join(
                f"{d.device_type or '?'} {d.serial_number}" for d in found))
        else:
            print(f"{path.name}: WARNING no QR codes found")
        devices.extend(found)
    return devices
