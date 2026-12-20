# Ethernet on the Duo (64MB)

The CV1800B has a 100 Mbit/s Ethernet MAC and PHY on the chip. The Duo does not
carry a jack or transformer, but it brings the PHY out on five solder pads
(numbered 41 to 45, schematic reference J8). With an RJ45 jack that has a
transformer built in, the board gets a network port.

> Earlier versions of this repository said the 64MB Duo has no Ethernet. That
> was wrong: it has no *jack*. The pads are described in the Milk-V Duo datasheet
> v1.2, section 2.1.

**Status:** tested on hardware (2026-12-20) with the mainline kernel image. The
link came up at 100 Mbit/s full duplex, the board got an address by DHCP,
reached its gateway and the internet, and accepted SSH over the LAN.

## Pads

From the Milk-V Duo datasheet v1.2 (pin list) and schematic v1.2 (sheet 6):

| Pad | Signal |
|---|---|
| 41 | TX+ (EPHY_TXP) |
| 42 | TX- (EPHY_TXN) |
| 43 | GND |
| 44 | RX+ (EPHY_RXP) |
| 45 | RX- (EPHY_RXN) |

Pads 46 and 47 next to them are USB D- and D+ (host mode). Look for the pad
names on your board's silkscreen before you solder.

The board has no MAC address of its own, so the image derives one for `eth0`
from `/etc/machine-id` (`/usr/local/sbin/eth0-mac`). It stays the same across
reboots, so a DHCP reservation by MAC address works. Writing the image again
gives a new one. Read it with `ip link show eth0`.

## A build with Akizuki parts

![Wiring diagram](../hardware/ethernet-jack.svg)

| Qty | Part | Notes |
|---|---|---|
| 1 | [Akizuki 109374](https://akizukidenshi.com/catalog/g/g109374/), pulse-transformer jack DIP kit (AE-pulse-DIP_K) | Contains the DIP conversion board: the page of the board alone ([109375](https://akizukidenshi.com/catalog/g/g109375/)) calls it "the kit's board sold alone". The jack **RJLD-260YC1** ([129472](https://akizukidenshi.com/catalog/g/g129472/)) is probably in the kit too (the kit costs less than the board and the jack bought separately), but no page says so: check the package. |
| 1 | 1x40 pin header, [Akizuki 100167](https://akizukidenshi.com/catalog/g/g100167/) | Cut into two 6-pin pieces for CN1 and CN2. This is what the build used to buy; the board's page recommends thin pin headers ([104397](https://akizukidenshi.com/catalog/g/g104397/)). |
| 4 | 4.7 ohm resistor, 1/4 W, [125047](https://akizukidenshi.com/catalog/g/g125047/) (not in the kit) | One in each of TX+, TX-, RX+, RX-. The reference design in the Duo datasheet uses 5.1 ohm and the Duo IO board 2.2 ohm, so 4.7 ohm is in the same range. Akizuki does not list 5.1 ohm in its 1/4 W carbon or metal film resistors (other categories were not checked). |
| 2 | TVS diode (optional, not in the kit) | One across TX, one across RX. The reference designs use GBLC03C or UDD32C03L01 (NC in the Duo datasheet's version). |
| | Wire, perfboard | Keep TX and RX pairs short and of equal length. |

The jack is 10/100BASE-TX only, which matches the PHY. Its datasheet says it
integrates the common-mode termination of the used and unused pairs and a
high-voltage capacitor to chassis ground, so the 75 ohm and 1 nF/2 kV parts of
the IO board are not needed with it.

### Connections

| Duo pad | Through | Jack kit pin |
|---|---|---|
| 44 RX+ | 4.7 ohm | CN1 pin 6 RD+ |
| 45 RX- | 4.7 ohm | CN1 pin 5 RD- |
| 41 TX+ | 4.7 ohm | CN1 pin 4 TD+ |
| 42 TX- | 4.7 ohm | CN1 pin 3 TD- |
| 43 GND | | CN2 pins 4 and 3 GND |
| | | CN2 pins 6 and 5 (RD-TCT, TD-TCT): leave open |

The center taps are left open as in the Duo datasheet's reference design (its
optional 0.1 uF parts are not fitted) and in the Duo IO board.

### LEDs of the jack

| Duo header pin | Through | Jack kit pin | Shows |
|---|---|---|---|
| 10 (GP7, `PWR_GPIO22`) | 240 ohm | CN1 pin 2 GREEN-A | lit while the link is up |
| 9 (GP6, `PWR_GPIO23`) | 240 ohm | CN2 pin 2 YELLOW-A | blinks with traffic |
| GND | | CN1 pin 1 GREEN-C, CN2 pin 1 YELLOW-C | |

The kit has no resistors for the LEDs. The jack's datasheet gives 2.2 V (green)
and 2.1 V (yellow) typical at up to 20 mA; 240 ohm from 3.3 V is about 5 mA.

Linux drives the pins as GPIOs, with the `netdev` LED trigger
(`eth-led.service`). The chip's PHY can also drive LEDs on these two pads, but
the mainline `Generic PHY` driver does not set that up and their polarity has
not been checked, so it is not used.

Checked on a board (2026-12-20): both LEDs are registered with the `netdev`
trigger, and writing `brightness` drives GPIO 22 and 23. The LEDs of the jack
lighting up with a link has not been observed yet.

The datasheet gives 3V3(OUT) (pin 36) a maximum of 2 A; the transformer is
passive and needs no supply.

## Software

- The kernel builds the DesignWare MAC driver as modules (`stmmac`,
  `dwmac-generic`), and `/etc/modules-load.d/ethernet.conf` loads them at boot.
  Without a jack nothing is attached and no RAM is used beyond the modules.
- The device tree already enables the MAC (`gmac0`) with an RMII link to the
  internal PHY.
- `eth0-dhcp.service` runs busybox `udhcpc` on `eth0` when the interface exists.
  It sets the address, the default route (metric 100) and the resolvers.

After wiring, on the board:

```sh
dmesg | grep -i -E 'stmmac|dwmac|eth0'   # driver found the PHY, link up
cat /sys/class/net/eth0/carrier          # 1 when a cable is plugged in
ip addr show eth0                        # address from the DHCP server
journalctl -u eth0-dhcp
```

If `eth0` does not appear or the link stays down, check the TX and RX pairs
first (a swapped pair is the usual wiring mistake).
