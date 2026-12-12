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
echo "root:${ROOTPW}" | chpasswd

echo 'LANG=C.UTF-8' > /etc/default/locale

# --- filesystems ---
cat > /etc/fstab <<'EOF'
# <file system>	<mount point>	<type>	<options>		<dump>	<pass>
/dev/mmcblk0p2	/		ext4	defaults,noatime	0	1
/dev/mmcblk0p1	/boot		vfat	defaults,noauto,nofail	0	0
tmpfs		/tmp		tmpfs	mode=1777,size=16M	0	0
EOF
mkdir -p /boot

# --- network ---
# No systemd-resolved (saves memory): use fixed resolvers.
rm -f /etc/resolv.conf
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf

cat > /etc/systemd/network/10-usb0.network <<EOF
[Match]
Name=usb0

[Link]
RequiredForOnline=no

[Network]
Address=${USB_NET_PREFIX}.1/24
DHCPServer=yes
ConfigureWithoutCarrier=yes

[DHCPServer]
PoolOffset=100
PoolSize=50
EmitDNS=no
EmitRouter=no
EOF

cat > /etc/default/usb-gadget <<EOF
# Function on the USB-C port: ncm, rndis or none
USB_GADGET=${USB_GADGET}
EOF

cat > /etc/default/duo-led <<EOF
# User LED (GPIO 440): blink, on or off
LED_MODE=${LED_MODE}
EOF

# --- first boot: grow the root partition and create the swap file ---
cat > /etc/default/firstboot <<EOF
SWAPFILE_MB=${SWAPFILE_MB}
EOF

# --- services ---
systemctl enable systemd-networkd.service systemd-timesyncd.service \
  ssh.service ssh-hostkeys.service usb-gadget.service firstboot.service duo-led.service
# Not useful on a 64MB board, or need units this image does not have.
for unit in apt-daily.timer apt-daily-upgrade.timer e2scrub_all.timer \
            e2scrub_reap.service fstrim.timer dpkg-db-backup.timer \
            systemd-networkd-wait-online.service; do
  systemctl disable "$unit" 2>/dev/null || true
  systemctl mask "$unit" 2>/dev/null || true
done
# One getty on the serial console is enough (systemd starts it from console=).
systemctl mask getty@tty1.service 2>/dev/null || true

# Every image must get its own SSH host keys and machine-id at first boot.
rm -f /etc/ssh/ssh_host_*
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id

# --- trim ---
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin /var/log/*.log /var/log/apt/*
