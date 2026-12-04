"""Create applications and devices in ChirpStack v4.

Calls the ChirpStack API using gRPC-web over HTTPS.

This script was written with assistance of Claude Opus 5.5.
"""

# The protobuf message classes in chirpstack_api are generated at runtime,
# so pylint can't see their members.
# pylint: disable=no-member

import struct

import requests
from chirpstack_api import api
from google.protobuf import empty_pb2


class ChirpStack:
    """A connection to one ChirpStack server and tenant."""

    def __init__(self, server, api_key, tenant_id):
        """Set up the connection.

        Args:
            server (str): ChirpStack host name, e.g. ``example.org``.
            api_key (str): A ChirpStack API key.
            tenant_id (str): The tenant to work in.
        """
        self.base_url = f"https://{server}"
        self.tenant_id = tenant_id
        self.session = requests.Session()
        self.session.headers.update({
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/grpc-web+proto",
            "X-Grpc-Web": "1",
        })

    def call(self, method, request, response_type):
        """Make one gRPC-web API call.

        Args:
            method (str): Service and method, e.g.
                ``"api.DeviceService/Get"``.
            request (google.protobuf.message.Message): The request.
            response_type (type): The protobuf class of the response.

        Returns:
            google.protobuf.message.Message or None: The response, or None
            if ChirpStack says the object was not found.

        Raises:
            RuntimeError: If the call fails.
        """
        body = request.SerializeToString()
        reply = self.session.post(
            f"{self.base_url}/{method}",
            data=b"\x00" + struct.pack(">I", len(body)) + body,
            timeout=15)
        reply.raise_for_status()

        # The reply body is frames of [flag byte][4-byte length][payload].
        # Flag 0x00 holds the message; flag 0x80 holds "grpc-status: N".
        message, status = b"", reply.headers.get("grpc-status", "0")
        data = reply.content
        while data:
            flag, length = data[0], struct.unpack(">I", data[1:5])[0]
            payload, data = data[5:5 + length], data[5 + length:]
            if flag & 0x80:
                for line in payload.decode().split("\r\n"):
                    if line.startswith("grpc-status:"):
                        status = line.split(":", 1)[1].strip()
            else:
                message = payload

        if status == "5":  # NOT_FOUND
            return None
        if status != "0":
            raise RuntimeError(f"{method} failed with gRPC status {status}")
        return response_type.FromString(message)

    def get_or_create_application(self, name):
        """Find an application by name, creating it if it doesn't exist.

        Args:
            name (str): The application's name.

        Returns:
            str: The application id.
        """
        apps = self.call(
            "api.ApplicationService/List",
            api.ListApplicationsRequest(limit=1000, tenant_id=self.tenant_id),
            api.ListApplicationsResponse)
        for app in apps.result:
            if app.name == name:
                return app.id
        created = self.call(
            "api.ApplicationService/Create",
            api.CreateApplicationRequest(application=api.Application(
                name=name, tenant_id=self.tenant_id)),
            api.CreateApplicationResponse)
        print(f"Created application '{name}'")
        return created.id

    def get_profile_id(self, name):
        """Find a device profile's id by name.

        Args:
            name (str): The device profile's name.

        Returns:
            str: The device profile id.

        Raises:
            ValueError: If no profile has that name.
        """
        profiles = self.call(
            "api.DeviceProfileService/List",
            api.ListDeviceProfilesRequest(limit=1000,
                                          tenant_id=self.tenant_id),
            api.ListDeviceProfilesResponse)
        for profile in profiles.result:
            if profile.name == name:
                return profile.id
        raise ValueError(f"No device profile named '{name}'")

    def device_exists(self, dev_eui):
        """Check whether a device is already registered.

        Args:
            dev_eui (str): The device's DevEUI.

        Returns:
            bool: True if ChirpStack has a device with this DevEUI.
        """
        reply = self.call("api.DeviceService/Get",
                          api.GetDeviceRequest(dev_eui=dev_eui),
                          api.GetDeviceResponse)
        return reply is not None

    def create_device(self, device, application_id, profile_id):
        """Create a device, named by its DevEUI, and set its OTAA key.

        Args:
            device (DeviceKeys): The device to create.
            application_id (str): Application to put it in.
            profile_id (str): Device profile to give it.
        """
        self.call(
            "api.DeviceService/Create",
            api.CreateDeviceRequest(device=api.Device(
                dev_eui=device.dev_eui, name=device.dev_eui,
                description=f"SN {device.serial_number}",
                application_id=application_id, device_profile_id=profile_id,
                join_eui=device.join_eui)),
            empty_pb2.Empty)
        # For LoRaWAN 1.0.x, ChirpStack v4 stores the AppKey in nwk_key.
        self.call(
            "api.DeviceService/CreateKeys",
            api.CreateDeviceKeysRequest(device_keys=api.DeviceKeys(
                dev_eui=device.dev_eui, nwk_key=device.app_key)),
            empty_pb2.Empty)
