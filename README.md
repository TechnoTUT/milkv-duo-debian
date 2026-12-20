# Debian for Milk-V Duo (64MB)

Build scripts for a Debian (trixie, riscv64) SD card image for the
[Milk-V Duo](https://milkv.io/duo) with 64MB of RAM (CV1800B).

The bootloader (FSBL, OpenSBI, U-Boot) comes from the vendor
[duo-buildroot-sdk](https://github.com/milkv-duo/duo-buildroot-sdk); the kernel
is mainline Linux 6.12 LTS with the OpenWrt CV18xx patches plus a few of our own
(`KERNEL=vendor ./build.sh` builds the vendor 5.10 kernel instead); the root filesystem is
Debian built with `mmdebstrap`. The approach follows
[logicethos/Milk-V_Duo_Linux2SD](https://github.com/logicethos/Milk-V_Duo_Linux2SD),
which targets the Duo 256M, adapted for the 64MB board.

## What is different on the 64MB board

| Topic | What this image does |
|---|---|
| Memory | The vendor SDK reserves ~26.8MB for the camera (ION), which leaves ~35MB for Linux. This build sets ION to 0 (`ION_SIZE_MB`), so Linux gets almost all of the 64MB. The camera does not work with ION at 0. |
| Swap | zram swap (lz4, size = RAM) plus an optional 256MB swap file on the SD card, created at first boot (`SWAPFILE_MB`). |
| Footprint | About 20MB used after boot. systemd stays, but there is no udev, networkd, resolved, D-Bus or OpenSSH; timesyncd runs only while it sets the clock; the journal is kept in RAM (2MB); man pages and translations are left out; apt timers are masked. |
| Clock | The board has no battery-backed clock. A timer starts `systemd-timesyncd` after boot and once a day and stops it once the clock is set; without a network it retries every 5 minutes. Before the first synchronisation the clock is at the image build time or later. |
| SSH | Dropbear, started per connection by a socket unit (nothing stays in RAM while idle). The host key is ed25519 only: RSA generation takes minutes on this CPU. |
| Login | The root password is stored as SHA-512. The Debian default (yescrypt) needs tens of MB and over a minute per check here, which made login time out. |
| Network | `usb0` has a fixed address and busybox `udhcpd` hands out addresses, instead of systemd-networkd. |
| Kernel | Mainline 6.12 with FLATMEM (SPARSEMEM reserves 16MB that is never returned), no relocation, no VT or netfilter, and the Image kept under 18MB so the FIT does not overwrite itself. `kernel/mainline.config` lists the options. |
| USB | dwc2 in peripheral mode with the controller's internal DMA (slave mode stalls the IN endpoints and floods interrupts), and the CV1800 USB PHY driver backported from 6.18. |
| Network | The Duo has no Ethernet jack, so the USB-C port works as a USB network adapter (NCM by default). The board is `192.168.42.1` and gives the host an address by DHCP. The chip's Ethernet PHY is on solder pads: with a jack attached, `eth0` gets an address by DHCP (see [docs/ethernet.md](docs/ethernet.md)). |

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

The build has three stages, which can be run separately:

| Command | What it does | Output |
|---|---|---|
| `./build.sh sdk` | Builds FSBL, OpenSBI and U-Boot (and the vendor kernel, used for `KERNEL=vendor`) with the vendor SDK (Ubuntu 22.04 container). The first run downloads about 3GB. | `work/sdk-out/` |
| `./build.sh kernel` | Builds mainline Linux 6.12 with the patches in `kernel/patches/` and packs `boot.sd`. The first run clones the kernel source. | `work/kernel-out/` |
| `./build.sh rootfs` | Builds the Debian root filesystem and packs the image (Debian trixie container). Reuses `work/sdk-out/` and `work/kernel-out/`. | `out/*.img` |

`./build.sh` with no argument runs all three. After changing only Debian
settings, `./build.sh rootfs` is enough. `KERNEL=vendor` uses the vendor 5.10
kernel from the SDK stage and skips the kernel stage.

## Settings

Edit `config.env` or set the variables in the environment.

| Variable | Default | Description |
|---|---|---|
| `ROOTPW` | `milkv` | root password |
| `IMAGE_HOSTNAME` | `milkv-duo` | host name |
| `DEBIAN_SUITE` | `trixie` | Debian release |
| `DEBIAN_MIRROR` | `http://deb.debian.org/debian` | Debian mirror |
| `EXTRA_PACKAGES` | (empty) | extra Debian packages, space separated |
| `USB_GADGET` | `ncm` | `ncm` (Linux, macOS, Windows 11), `rndis` (Windows 10) or `none` |
| `USB_NET_PREFIX` | `192.168.42` | USB network; the board is `.1` |
| `LED_MODE` | `boot` | user LED: `boot`, `blink`, `on` or `off` (see below) |
| `SWAPFILE_MB` | `256` | swap file created at first boot, `0` for none |
| `ION_SIZE_MB` | `0` | memory reserved for the camera; the vendor default is about `27` |
| `KERNEL` | `mainline` | `mainline` packs the kernel from `./build.sh kernel`; `vendor` the SDK kernel |
| `DEBUG_BEACON` | `0` | `1` adds an LED beacon and `memblock=debug` to the mainline kernel, for early boot debugging |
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
2. The first boot takes about two minutes: it grows the root partition to the
   full card, creates the swap file and generates the SSH host key. Later boots
   reach SSH in under a minute.
3. A new network interface appears on the host and gets an address from the board.
4. Log in:

   ```sh
   ssh root@192.168.42.1
   ```

   The serial console (UART0, 115200 baud) gives a login prompt as well. The
   prompt appears before the system has finished starting; wait for the
   `Password:` prompt and type the password then.

5. Change the root password. Internet access needs a network connection:
   Ethernet (a jack on the Duo's Ethernet pads, see [docs/ethernet.md](docs/ethernet.md)), or sharing the host's connection to the USB
   interface (`sudo ./scripts/share-internet.sh on`, undo with `off`). Then set
   up apt (the clock is set over NTP by itself; after turning on USB sharing this
   can take a few minutes, or run `systemctl start clock-sync`):

   ```sh
   apt update
   ```

## Status LED

The user LED (GPIOC24) is a `gpio-leds` device. The mainline kernel starts it
with a heartbeat pattern as soon as the LED driver loads, and `duo-led.service`
switches it to the pattern from `LED_MODE` once systemd is up (the vendor kernel
uses GPIO 440 through sysfs instead):

| LED | Meaning |
|---|---|
| Off, from power-on | The board has no power, or U-Boot or the kernel did not start. Check the SD card and the serial console. |
| Heartbeat (two short pulses) | The mainline kernel is running, systemd has not started `duo-led.service` yet. |
| Blinking (0.5s on, 0.5s off) | The kernel and systemd are up and still booting. If it does not stop, a unit failed or is stuck: see `systemctl --failed` and `systemctl list-jobs`. |
| Off, after blinking | Booted: every unit has started. |

`LED_MODE=boot` is the default. `blink` keeps blinking after boot, `on` and
`off` hold the LED. Set `LED_MODE` at build time, or edit `/etc/default/duo-led`
on the board and run `systemctl restart duo-led`.

## Troubleshooting

- **No USB network device appears on the host**: connect UART0 (pin 16 TX,
  pin 17 RX, pin 18 GND, 3.3V, 115200 baud) and read the boot log. The first
  boot can take a few minutes.
- **`login: timed out after 60 seconds` on the serial console**: the system
  was still starting. Wait about two minutes after power on, then log in.
- **The device shows up on Windows 10 with a warning icon**: Windows 10 has no
  built-in NCM driver. Build with `USB_GADGET=rndis`, or edit
  `/etc/default/usb-gadget` on the SD card and set `USB_GADGET=rndis`.

## Repository layout

```
build.sh                 host entry point
config.env               settings
write-sd.sh              writes an image to an SD card
docker/                  build containers (SDK: Ubuntu 22.04, kernel, rootfs: Debian trixie)
scripts/sdk-build.sh     builds bootloader and kernel with duo-buildroot-sdk
scripts/kernel-build.sh  builds mainline Linux and packs the FIT `boot.sd`
scripts/rootfs-build.sh  builds the Debian rootfs and the SD card image
kernel/mainline.config   mainline kernel options
kernel/patches/          OpenWrt CV18xx patches, USB PHY, dwc2 DMA, LED
kernel/debug/            optional debug patches (`DEBUG_BEACON=1`)
scripts/rootfs-setup.sh  configures Debian inside the riscv64 chroot
files/kernel.conf        kernel options appended to the vendor defconfig
files/overlay/           files copied into the root filesystem
```

## Limitations

- 64MB is tight for Debian. About 33MB is available after boot; `apt` is
  slow and relies on swap.
- The camera, TPU and other multimedia blocks are not set up. Their vendor
  kernel modules are copied to `/mnt/system/ko` for manual use, and need
  `ION_SIZE_MB` above 0.
- The mainline kernel has no driver for the camera, TPU or other multimedia
  blocks, and does not use the small core (it runs the vendor RTOS in its
  own reserved memory). Debian kernel packages do not boot on this board.
- The mainline kernel is built for one CPU (`# SMP`). Ethernet is built as
  modules for a jack on the Duo's Ethernet pads.
- The rootfs is formatted without the ext4 `orphan_file` feature, which the
  vendor 5.10 kernel does not support.
- The slimmed-down root filesystem (no udev, dropbear, udhcpd) was tested with
  the mainline kernel only, not with `KERNEL=vendor`.

## UART2 for the small core

`DMX_CORE=small ./build.sh kernel` builds a kernel that does not use UART2 and
keeps its clocks on, for a program on the C906L that drives it (DMX512 with
TOPPERS/ASP3). The default, `linux`, gives `/dev/ttyS2` to Linux.
