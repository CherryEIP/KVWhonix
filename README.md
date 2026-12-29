# KVWhonix

Run Whonix in KVM virtual machines and manage it using Docker. KVM isolates Whonix from the host while Docker allows fast deployment and easy management.

## Requirements

- Debian/Ubuntu, Arch or Fedora
- An Intel or AMD x64 CPU with virtualization and nested virtualization enabled
- At least 10 GB of free disk space and 1 GB of RAM available as per Whonix documentation ([requirements](https://www.whonix.org/wiki/System_Requirements))

## Display

The Whonix Gateway and Workstation are displayed on the desktop with virt-manager.

<img width="1897" height="738" alt="kvwhonix" src="kvwhonix.png" />


## Dependencies

The project will install the following dependencies if they are not already installed:

- docker
- docker-buildx
- curl
- tar
- xz
- gpg

QEMU, libvirt and virt-manager are installed inside the Docker image, not on the host.

## Setup

Download the project:

```shell
git clone https://github.com/CherryEIP/KVWhonix.git
cd KVWhonix
```

Mark the shell script as executable, then run it:

```shell
chmod +x ./setup.sh && ./setup.sh
```

The script will:

1. Check your access, the KVM kernel module and nested virtualization
2. Install the missing dependencies
3. Download the latest stable version of Whonix from the official website
4. Verify the signing key and the OpenPGP signature of the download
5. Build the Docker image and start Whonix

By downloading Whonix, you accept its [Terms of Service](https://www.whonix.org/wiki/Terms_of_Service) and [License Agreement](https://www.whonix.org/wiki/License_Agreement).

## Usage

If the image was already created, `setup.sh` will stop. Launch Whonix using the following command instead:

```shell
sudo docker start kvwhonix
```

To stop Whonix, quit virt-manager with File > Quit. The virtual machines are shut down automatically.

To see the logs:

```shell
sudo docker logs kvwhonix
```

## Rebuild

Remove the container and the image, then run the setup again:

```shell
sudo docker rm kvwhonix
sudo docker rmi kvwhonix
./setup.sh
```

The virtual machines and their data are kept in `whonix/images`.

A rebuild is needed when:

- `DockerFile` or `setup.sh` was modified
- `docker start` fails after a reboot on Debian or Ubuntu, because `setup.sh` loads the AppArmor profile
- The window does not open after a new login on GNOME or KDE with Wayland, because the display cookie has changed

## Update Whonix

`setup.sh` only downloads Whonix once. Update the existing virtual machines from inside Whonix, as described in the [Whonix documentation](https://www.whonix.org/wiki/Operating_System_Software_and_Updates).
