# sagebrush-xylem
Code associated with the SageBRUSH project.

There is an associated [sagebrush-cellulose](https://github.com/conservationtechlab/sagebrush-cellulose)
repository that contains relevant hardware build information for SageBRUSH stations
that collect various data. 

This repo contains SageBase set-up and schema information, as well as the processes
we use to parse and transfer those data streams into SageBase. 

## SageBase 

![SageBase ERD](assets/SageBase.png)

The sagebase folder includes a dictionary folder to review data model information, a docker folder 
to run the database container, and a src folder to load the database schema.

## LoRa pipeline

The LoRa pipeline folder contains an example workflow for setting up
Chirpstack, Node-Red, and PostgreSQL for storing data from a Dragino LHT65N temperature
and humidity sensor. It contains example docker-compose files for each of the 
applications to host, and how to connect the services to each other if they
are on different networks.

## TBMQ Broker

For receiving custom (non-LoRa) sensor data, currently SageMic data. By hosting the TBMQ (ThingsBoard MQTT) Broker as a Docker
 we can receive larger data packets from almost any type of networked device using cellular, satelite, P2P radio, Wifi... 
Node-Red sits as a subscriber, and the python paho-mqtt client library handles sending device data to TBMQ.
For added security, we configured TLS for communication to and from the Broker. Instructions for modifications to the Docker
 and basic instructions to configure TLS and configuring publisher/subscriber keys are in the mqtt broker folder
in this repository.

## SageMic Hub

The sagemic_hub folder contains the scripts and instructions for the SageMic hub, the Raspberry Pi
that sits between a site's HaLow network and Starlink. It updates the SageMic stations' software and
model over the air and shows whether each station received and installed the update. It also
receives the stations' clips and uploads them to the TBMQ broker, and gives the stations their
addresses and time. Installation is in [sagemic_hub/README.md](sagemic_hub/README.md), and the
supporting documents are in [sagemic_hub/docs](sagemic_hub/docs/INDEX.md).

## Socket Handlers - Deprecated (Replaced by TBMQ adoption)

There are instructions for setting up persistent data transfer between servers that
manage IoT devices and the server where SageBase might be hosted. The current socket
example is for checking for newly created sound files on the remote IoT management server,
and using a secure tunnel to transfer that file in real time. This can be modified to
transfer other types of data. 

