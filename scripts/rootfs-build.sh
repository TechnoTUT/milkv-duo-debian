#!/bin/bash
# Runs inside the rootfs container (needs --privileged for binfmt_misc and
# chroot). Builds a riscv64 Debian root filesystem and packs the SD card image.
set -euo pipefail

PROJECT=/project
source "$PROJECT/config.env"

SDK_OUT="$PROJECT/work/sdk-out"
BUILD="$PROJECT/work/image"
ROOTFS="$BUILD/rootfs"
OUT="$PROJECT/out"

log() { printf '\e[1;94m==> %s\e[0m\n' "$*"; }

# KERNEL=vendor: fip.bin + boot.sd from the SDK stage.
# KERNEL=mainline (default): fip.bin from the SDK stage, boot.sd and modules from
# the kernel stage (work/kernel-out).
KERNEL=${KERNEL:-mainline}
KERNEL_OUT="$PROJECT/work/kernel-out"
case "$KERNEL" in
  vendor)   BOOT_SD="$SDK_OUT/boot.sd" ;;
  mainline) BOOT_SD="$KERNEL_OUT/boot.sd" ;;
  *) echo "KERNEL must be vendor or mainline" >&2; exit 1 ;;
esac

[ -f "$SDK_OUT/fip.bin" ] || { echo "$SDK_OUT/fip.bin missing: run the SDK stage first" >&2; exit 1; }
[ -f "$BOOT_SD" ] || { echo "$BOOT_SD missing: run the $( [ "$KERNEL" = vendor ] && echo SDK || echo kernel ) stage first" >&2; exit 1; }

SDK_ION=$(sed -n 's/^ION_SIZE_MB=//p' "$SDK_OUT/build-info" 2>/dev/null || true)
if [ "$SDK_ION" != "$ION_SIZE_MB" ]; then
  echo "work/sdk-out was built with ION_SIZE_MB='${SDK_ION:-unknown}', but ION_SIZE_MB='$ION_SIZE_MB' is requested." >&2
  echo "Run './build.sh sdk' with the same value first." >&2
  exit 1
fi

# --- riscv64 emulation -----------------------------------------------------
# Linux 6.7+ gives each user namespace its own binfmt_misc, so this also works
# in rootless podman and does not change the host. The F flag makes the kernel
# keep the interpreter open, so it works inside the chroot too.
QEMU=$(command -v qemu-riscv64-static || command -v qemu-riscv64)
BINFMT=/proc/sys/fs/binfmt_misc
if [ ! -e "$BINFMT/qemu-riscv64" ]; then
  [ -e "$BINFMT/register" ] || mount -t binfmt_misc binfmt_misc "$BINFMT"
  # A host-wide registration may be visible but not usable; mount our own.
  if [ ! -w "$BINFMT/register" ]; then mount -t binfmt_misc binfmt_misc "$BINFMT"; fi
  if [ ! -e "$BINFMT/qemu-riscv64" ]; then
    log "Registering $QEMU for riscv64 binaries"
    printf '%s' ':qemu-riscv64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xf3\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:'"$QEMU"':OCPF' \
      > "$BINFMT/register"
  fi
fi

# --- root filesystem ---------------------------------------------------------
PACKAGES=(
  systemd-sysv kmod procps iproute2 iputils-ping
  dropbear-bin busybox ca-certificates less nano fastfetch
  e2fsprogs fdisk util-linux systemd-timesyncd
)
# shellcheck disable=SC2206
PACKAGES+=($EXTRA_PACKAGES)

rm -rf "$BUILD"
mkdir -p "$BUILD" "$OUT"

log "Building Debian $DEBIAN_SUITE riscv64 root filesystem"
mmdebstrap --mode=root --arch=riscv64 --variant=minbase \
  --components=main \
  --include="$(IFS=,; echo "${PACKAGES[*]}")" \
  --dpkgopt='path-exclude=/usr/share/man/*' \
  --dpkgopt='path-exclude=/usr/share/doc/*' \
  --dpkgopt='path-include=/usr/share/doc/*/copyright' \
  --dpkgopt='path-exclude=/usr/share/locale/*' \
  --dpkgopt='path-include=/usr/share/locale/locale.alias' \
  --dpkgopt='path-exclude=/usr/share/info/*' \
  "$DEBIAN_SUITE" "$ROOTFS" "$DEBIAN_MIRROR"

log "Copying overlay files"
cp -a "$PROJECT/files/overlay/." "$ROOTFS/"
chown -R root:root "$ROOTFS/etc/systemd" "$ROOTFS/usr/local" "$ROOTFS/usr/share/udhcpc" "$ROOTFS/etc/sysctl.d" "$ROOTFS/etc/modules-load.d"
chmod 755 "$ROOTFS"/usr/local/sbin/*

if [ "$KERNEL" = mainline ]; then
  # /lib is a symlink to /usr/lib on trixie.
  mkdir -p "$ROOTFS/usr/lib"
  cp -a "$KERNEL_OUT/modules/lib/modules" "$ROOTFS/usr/lib/modules"
elif [ -d "$SDK_OUT/ko" ]; then
  mkdir -p "$ROOTFS/mnt/system"
  cp -r "$SDK_OUT/ko" "$ROOTFS/mnt/system/ko"
fi

log "Configuring the root filesystem"
cp "$PROJECT/scripts/rootfs-setup.sh" "$ROOTFS/tmp/rootfs-setup.sh"
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin \
  DEBIAN_SUITE="$DEBIAN_SUITE" DEBIAN_MIRROR="$DEBIAN_MIRROR" \
  IMAGE_HOSTNAME="$IMAGE_HOSTNAME" ROOTPW="$ROOTPW" \
  USB_GADGET="$USB_GADGET" USB_NET_PREFIX="$USB_NET_PREFIX" \
  SWAPFILE_MB="$SWAPFILE_MB" LED_MODE="$LED_MODE" \
  chroot "$ROOTFS" /bin/bash /tmp/rootfs-setup.sh
rm -f "$ROOTFS/tmp/rootfs-setup.sh"
# Without a battery-backed clock, systemd starts from this file's time.
touch "$ROOTFS/usr/lib/clock-epoch"

{
  echo "Debian $DEBIAN_SUITE riscv64 for Milk-V Duo (64MB)"
  echo "built: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "duo-buildroot-sdk: $(cat "$SDK_OUT/sdk-commit" 2>/dev/null || echo unknown)"
  echo "ION_SIZE_MB: $SDK_ION"
  echo "kernel: $KERNEL $(cat "$KERNEL_OUT/kernel-release" 2>/dev/null || true)"
} > "$ROOTFS/etc/milkv-image-info"

# --- SD card image -----------------------------------------------------------
SUFFIX=; [ "$KERNEL" = vendor ] && SUFFIX=-vendor
[ -e "$KERNEL_OUT/debug-beacon" ] && [ "$KERNEL" = mainline ] && SUFFIX=-beacon
IMAGE_NAME="milkv-duo-debian-${DEBIAN_SUITE}${SUFFIX}-$(date +%Y%m%d).img"
mkdir -p "$BUILD/input"
cp "$SDK_OUT/fip.bin" "$BUILD/input/"
cp "$BOOT_SD" "$BUILD/input/boot.sd"

# The vendor 5.10 kernel cannot mount ext4 with orphan_file, which
# e2fsprogs 1.47 enables by default.
cat > "$BUILD/genimage.cfg" <<EOF
image boot.vfat {
  vfat {
    label = "boot"
    files = { "fip.bin", "boot.sd" }
  }
  size = 128M
}

image rootfs.ext4 {
  ext4 {
    label = "rootfs"
    use-mke2fs = true
    features = "^orphan_file"
  }
  size = ${ROOTFS_SIZE}
}

image ${IMAGE_NAME} {
  hdimage {
  }
  partition boot {
    partition-type = 0xC
    bootable = "true"
    image = "boot.vfat"
  }
  partition rootfs {
    partition-type = 0x83
    image = "rootfs.ext4"
  }
}
EOF

log "Packing $IMAGE_NAME"
rm -rf "$BUILD/genimage-tmp"
genimage --config "$BUILD/genimage.cfg" \
  --rootpath "$ROOTFS" \
  --tmppath "$BUILD/genimage-tmp" \
  --inputpath "$BUILD/input" \
  --outputpath "$BUILD/output"

mv "$BUILD/output/$IMAGE_NAME" "$OUT/$IMAGE_NAME"
log "Image: out/$IMAGE_NAME ($(du -h "$OUT/$IMAGE_NAME" | cut -f1))"
