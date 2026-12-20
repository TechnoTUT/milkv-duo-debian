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

The MAC address of `eth0` changes at every boot (seen on hardware: the image
sets none), so the DHCP server may give the board a different address each
time, and a reservation by MAC address does not work.

## A build with Akizuki parts

![Wiring diagram](../hardware/ethernet-jack.svg)

| Qty | Part | Notes |
|---|---|---|
| 1 | [Akizuki 109374](https://akizukidenshi.com/catalog/g/g109374/), pulse-transformer jack DIP kit (AE-pulse-DIP_K) | Contains the DIP conversion board: the page of the board alone ([109375](https://akizukidenshi.com/catalog/g/g109375/)) calls it "the kit's board sold alone". The jack **RJLD-260YC1** ([129472](https://akizukidenshi.com/catalog/g/g129472/)) is probably in the kit too (the kit costs less than the board and the jack bought separately), but no page says so: check the package. |
| 1 | Thin pin header 1x14, [Akizuki 104397](https://akizukidenshi.com/catalog/g/g104397/) | The board's page recommends thin pin headers. They are listed on the kit page under "you might also like", so assume they are **not** in the kit. Cut it into two 6-pin pieces for CN1 and CN2. |
| 4 | 5.1 ohm resistor, 1/4 W (not in the kit) | One in each of TX+, TX-, RX+, RX-. The reference design in the Duo datasheet uses 5.1 ohm; the Duo IO board uses 2.2 ohm. Either is a normal series damping value. Each carries only a few milliwatts, so 1/4 W is plenty. Akizuki does not list 5.1 ohm in its 1/4 W carbon or metal film resistors (other categories were not checked); the nearest in stock are 4.7 ohm ([125047](https://akizukidenshi.com/catalog/g/g125047/), stock was very low) and 6.8 ohm ([114270](https://akizukidenshi.com/catalog/g/g114270/)). 4.7 ohm is the closest to the reference value; that substitution has not been tried on the board. |
| 2 | TVS diode (optional, not in the kit) | One across TX, one across RX. The reference designs use GBLC03C or UDD32C03L01 (NC in the Duo datasheet's version). |
| | Wire, perfboard | Keep TX and RX pairs short and of equal length. |

The jack is 10/100BASE-TX only, which matches the PHY. Its datasheet says it
integrates the common-mode termination of the used and unused pairs and a
high-voltage capacitor to chassis ground, so the 75 ohm and 1 nF/2 kV parts of
the IO board are not needed with it.

### Connections

| Duo pad | Through | Jack kit pin |
|---|---|---|
| 44 RX+ | 5.1 ohm | CN1 pin 6 RD+ |
| 45 RX- | 5.1 ohm | CN1 pin 5 RD- |
| 41 TX+ | 5.1 ohm | CN1 pin 4 TD+ |
| 42 TX- | 5.1 ohm | CN1 pin 3 TD- |
| 43 GND | | CN2 pins 4 and 3 GND |
| | | CN2 pins 6 and 5 (RD-TCT, TD-TCT): leave open |

The center taps are left open as in the Duo datasheet's reference design (its
optional 0.1 uF parts are not fitted) and in the Duo IO board.

The jack has a green and a yellow LED on separate pins (CN1 pins 2 and 1, CN2
pins 2 and 1). They are not needed for the link. The chip can drive link and
speed indicators on GPIO22 and GPIO23 (Duo pins 10 and 9); that has not been
looked at here.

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
