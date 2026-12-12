# Debian for Milk-V Duo (64MB)

Build scripts for a Debian (trixie, riscv64) SD card image for the
[Milk-V Duo](https://milkv.io/duo) with 64MB of RAM (CV1800B).

The bootloader and kernel come from the vendor
[duo-buildroot-sdk](https://github.com/milkv-duo/duo-buildroot-sdk); the root
filesystem is plain Debian built with `mmdebstrap`. The approach follows
[logicethos/Milk-V_Duo_Linux2SD](https://github.com/logicethos/Milk-V_Duo_Linux2SD),
which targets the Duo 256M, adapted for the 64MB board.

## What is different on the 64MB board

| Topic | What this image does |
|---|---|
| Memory | The vendor SDK reserves ~26.8MB for the camera (ION), which leaves ~35MB for Linux. This build sets ION to 0 (`ION_SIZE_MB`), so Linux gets almost all of the 64MB. The camera does not work with ION at 0. |
| Swap | zram swap (lz4, size = RAM) plus an optional 256MB swap file on the SD card, created at first boot (`SWAPFILE_MB`). |
| Footprint | No D-Bus, no systemd-resolved, journal kept in RAM (2MB), man pages and translations left out, apt timers masked. |
| Kernel | The vendor 5.10 defconfig lacks options systemd needs (cgroups, namespaces, `FHANDLE`, `SIGNALFD`, autofs, ...). They are added from `files/kernel.conf`. |
| Network | The Duo has no Ethernet jack, so the USB-C port works as a USB network adapter (NCM by default). The board is `192.168.42.1` and gives the host an address by DHCP. |

## Requirements

- Linux x86_64 host
- Rootless podman on Linux 6.7 or later, or Docker
  (riscv64 emulation is registered inside the container; the host needs no
  `qemu-user-static` and stays unchanged on 6.7+)
- About 15GB of free disk space

## Build

```sh
git clone https://github.com/dodolia907/milkv-duo-debian.git
cd milkv-duo-debian
ROOTPW='choose-a-password' ./build.sh
```

The image is written to `out/milkv-duo-debian-trixie-YYYYMMDD.img`.

The build has two stages, which can be run separately:

| Command | What it does | Output |
|---|---|---|
| `./build.sh sdk` | Builds FSBL, OpenSBI, U-Boot and the kernel with the vendor SDK (Ubuntu 22.04 container). The first run downloads about 3GB. | `work/sdk-out/` |
| `./build.sh rootfs` | Builds the Debian root filesystem and packs the image (Debian trixie container). Reuses `work/sdk-out/`. | `out/*.img` |

After changing only Debian settings, `./build.sh rootfs` is enough.

## Settings

Edit `config.env` or set the variables in the environment.

| Variable | Default | Description |
|---|---|---|
| `ROOTPW` | `milkv` | root password |
| `IMAGE_HOSTNAME` | `milkv-duo` | host name |
| `DEBIAN_SUITE` | `trixie` | Debian release |
| `DEBIAN_MIRROR` | `http://deb.debian.org/debian` | Debian mirror |
| `EXTRA_PACKAGES` | (empty) | extra Debian packages, space separated |
| `USB_GADGET` | `ncm` | `ncm`, `rndis` (older Windows) or `none` |
| `USB_NET_PREFIX` | `192.168.42` | USB network; the board is `.1` |
| `LED_MODE` | `blink` | user LED: `blink`, `on` or `off` (see below) |
| `SWAPFILE_MB` | `256` | swap file created at first boot, `0` for none |
| `ION_SIZE_MB` | `0` | memory reserved for the camera; the vendor default is about `27` |
| `ROOTFS_SIZE` | `1G` | root partition size in the image (grows at first boot) |
| `SDK_REF` | pinned commit | duo-buildroot-sdk commit to build |

## Write to an SD card

```sh
sudo ./write-sd.sh out/milkv-duo-debian-trixie-*.img /dev/sdX
```

The script only writes to removable devices and asks before erasing.
Any other tool that writes raw images (`dd`, balenaEtcher, Raspberry Pi Imager)
works as well.

## First boot

1. Insert the card and connect the Duo to your computer with USB-C.
2. The first boot takes a few minutes: it grows the root partition to the full
   card, creates the swap file and generates the SSH host keys.
3. A new network interface appears on the host and gets an address from the board.
4. Log in:

   ```sh
   ssh root@192.168.42.1
   ```

   The serial console (UART0, 115200 baud) gives a login prompt as well.

5. Change the root password. Internet access needs a network connection:
   Ethernet through the IO board, or sharing the host's connection to the USB
   interface. Then set up apt:

   ```sh
   apt update
   ```

## Status LED

The blue user LED (GPIO 440, the same pin as the vendor image) is driven by
`duo-led.service`. It starts very early, right after the kernel hands over to
systemd, so it tells you how far the boot got:

| LED | Meaning |
|---|---|
| Off | The board has no power, or U-Boot, the kernel or systemd did not start. Check the SD card and the serial console. |
| Blinking (0.5s on, 0.5s off) | The kernel and systemd are up. If SSH or USB networking does not work, the problem is in a later service. |

Set `LED_MODE` (`blink`, `on`, `off`) at build time, or edit `/etc/default/duo-led`
on the board and run `systemctl restart duo-led`.

## Troubleshooting

- **No USB network device appears on the host**: connect UART0 (pin 16 TX,
  pin 17 RX, pin 18 GND, 3.3V, 115200 baud) and read the boot log. The first
  boot can take a few minutes.
- **The board does not boot at all**: the default `ION_SIZE_MB=0` removes the
  camera memory pool, which the vendor never tested. If the LED never blinks,
  rebuild with the vendor value (`ION_SIZE_MB=26.8 ./build.sh sdk && ./build.sh rootfs`)
  to rule this out.

## Repository layout

```
build.sh                 host entry point
config.env               settings
write-sd.sh              writes an image to an SD card
docker/                  build containers (SDK: Ubuntu 22.04, rootfs: Debian trixie)
scripts/sdk-build.sh     builds bootloader and kernel with duo-buildroot-sdk
scripts/rootfs-build.sh  builds the Debian rootfs and the SD card image
scripts/rootfs-setup.sh  configures Debian inside the riscv64 chroot
files/kernel.conf        kernel options appended to the vendor defconfig
files/overlay/           files copied into the root filesystem
```

## Limitations

- 64MB is tight for Debian. Expect about 20–30MB free after boot; `apt` is
  slow and relies on swap.
- The camera, TPU and other multimedia blocks are not set up. Their vendor
  kernel modules are copied to `/mnt/system/ko` for manual use, and need
  `ION_SIZE_MB` above 0.
- The kernel is the vendor 5.10 kernel. Debian kernel packages do not boot on
  this board.
- The rootfs is formatted without the ext4 `orphan_file` feature, which the
  5.10 kernel does not support.
