#!/bin/bash
# Runs inside the riscv64 chroot (through qemu-user) to configure Debian.
set -euo pipefail

# --- apt sources ---
rm -f /etc/apt/sources.list
cat > /etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: ${DEBIAN_MIRROR}
Suites: ${DEBIAN_SUITE} ${DEBIAN_SUITE}-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: ${DEBIAN_SUITE}-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
# Do not reinstall the documentation excluded at build time.
cat > /etc/dpkg/dpkg.cfg.d/01-nodoc <<'EOF'
path-exclude=/usr/share/man/*
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/locale.alias
path-exclude=/usr/share/info/*
EOF

# --- identity ---
echo "$IMAGE_HOSTNAME" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1	localhost
127.0.1.1	${IMAGE_HOSTNAME}
::1		localhost ip6-localhost ip6-loopback
EOF
# yescrypt (the Debian default) needs seconds of CPU and tens of MB of RAM per check
# on this board and makes login time out; SHA-512 is cheap.
echo "root:${ROOTPW}" | chpasswd -c SHA512
sed -i "s/^ENCRYPT_METHOD.*/ENCRYPT_METHOD SHA512/" /etc/login.defs

echo 'LANG=C.UTF-8' > /etc/default/locale

# --- filesystems ---
# /run defaults to 20% of RAM (11MB here), and systemd refuses daemon-reload
# with less than 16MB free there. The size is a limit, not an allocation.
cat > /etc/fstab <<'EOF'
# <file system>	<mount point>	<type>	<options>		<dump>	<pass>
/dev/mmcblk0p2	/		ext4	defaults,noatime	0	1
/dev/mmcblk0p1	/boot		vfat	defaults,noauto,nofail	0	0
tmpfs		/tmp		tmpfs	mode=1777,size=16M	0	0
tmpfs		/run		tmpfs	mode=755,nosuid,nodev,size=24M	0	0
EOF
mkdir -p /boot

# --- network ---
# No systemd-resolved (saves memory): use fixed resolvers.
rm -f /etc/resolv.conf
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf

# usb0: static address and a small DHCP server (busybox udhcpd) for the host.
# systemd-networkd would hold ~9MB of RAM for the same job.
cat > /etc/udhcpd.conf <<EOF
start ${USB_NET_PREFIX}.100
end ${USB_NET_PREFIX}.149
interface usb0
max_leases 50
lease_file /run/udhcpd.leases
option subnet 255.255.255.0
option lease 3600
EOF
cat > /etc/systemd/system/usb0-net.service <<EOF
[Unit]
Description=Address and DHCP server for the USB gadget network
After=usb-gadget.service
Requires=usb-gadget.service

[Service]
ExecStartPre=/bin/sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do [ -d /sys/class/net/usb0 ] && break; sleep 1; done'
ExecStartPre=/sbin/ip addr replace ${USB_NET_PREFIX}.1/24 dev usb0
ExecStartPre=/sbin/ip link set usb0 up
ExecStart=/usr/bin/busybox udhcpd -f /etc/udhcpd.conf

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/default/usb-gadget <<EOF
# Function on the USB-C port: ncm, rndis or none
USB_GADGET=${USB_GADGET}
EOF

cat > /etc/default/duo-led <<EOF
# User LED (GPIO 440): boot, blink, on or off
LED_MODE=${LED_MODE}
EOF

# --- first boot: grow the root partition and create the swap file ---
cat > /etc/default/firstboot <<EOF
SWAPFILE_MB=${SWAPFILE_MB}
EOF

# --- services ---
systemctl enable dropbear.socket ssh-hostkeys.service usb-gadget.service \
  usb0-net.service firstboot.service duo-led.service zram-swap.service \
  console-getty.service eth0-dhcp.service clock-sync.timer eth-led.service
# clock-sync starts timesyncd only for as long as one synchronisation takes.
systemctl disable systemd-timesyncd.service
# Not useful on a 64MB board, or need units this image does not have.
for unit in apt-daily.timer apt-daily-upgrade.timer e2scrub_all.timer \
            e2scrub_reap.service fstrim.timer dpkg-db-backup.timer \
            systemd-networkd-wait-online.service; do
  systemctl disable "$unit" 2>/dev/null || true
  systemctl mask "$unit" 2>/dev/null || true
done
# There is no udev (it would keep ~4MB of RAM), so device units never appear
# and serial-getty@ttyS0 would wait for dev-ttyS0.device forever. Use the
# console getty, which has no device dependency.
mkdir -p /etc/systemd/system/console-getty.service.d
printf '[Service]\nEnvironment=TERM=vt220\n' > /etc/systemd/system/console-getty.service.d/term.conf
systemctl mask serial-getty@ttyS0.service 2>/dev/null || true
# One getty on the serial console is enough (systemd starts it from console=).
# Without logind, getty-static would start agetty on tty2..tty6 as well.
systemctl mask getty-static.service getty@tty1.service 2>/dev/null || true
# Headless: nothing to start for graphical.target.
systemctl set-default multi-user.target

# Every image must get its own SSH host keys and machine-id at first boot.
rm -f /etc/dropbear/dropbear_*_host_key
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id

# --- trim ---
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin /var/log/*.log /var/log/apt/*
