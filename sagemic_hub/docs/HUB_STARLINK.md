# SageMic hub - connecting Starlink at the site

At the site, the hub gets its internet from Starlink through its second Ethernet port, eth1:
a USB-Ethernet adapter plugged into the hub. The hub uses it to keep its own clock correct,
and passes the time on to the stations. Starlink is the hub's connection only: the stations
reach the hub, not the internet. Do this after the hub is installed
([README](../README.md) steps 1-5).

## 1. Cable the hub to Starlink
Plug the USB-Ethernet adapter into a blue USB 3 port on the hub, and cable it to the Starlink
router's Ethernet port. (Some Starlink kits need Starlink's own Ethernet adapter for this.)

## 2. Check the internet connection
Wait a minute, then on the hub:
```
sudo bash ~/SageMicHub/dhcp/install_dhcp_server.sh check
```
Pass: under "Internet (Starlink) connection":
```
OK    internet via eth1
OK    internet reachable
```

## 3. Check the hub's clock
On the hub:
```
sudo bash ~/SageMicHub/setup_hub.sh status
```
Pass: under "Check":
```
OK    hub clock synchronized to the internet
```
