#!/bin/bash
# Writes an image to an SD card.  usage: sudo ./write-sd.sh out/<image>.img /dev/sdX
# The root partition grows to fill the card at first boot.
set -euo pipefail

IMAGE=${1:-}
DEV=${2:-}
if [ -z "$IMAGE" ] || [ -z "$DEV" ]; then
  echo "usage: $0 <image.img> <device>" >&2
  echo "removable devices:" >&2
  lsblk -d -o NAME,SIZE,MODEL,TRAN,RM | awk 'NR==1 || $NF==1' >&2
  exit 1
fi
[ -f "$IMAGE" ] || { echo "$IMAGE not found" >&2; exit 1; }
[ -b "$DEV" ] || { echo "$DEV is not a block device" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }

if [ "$(lsblk -dno RM "$DEV")" != "1" ]; then
  echo "$DEV is not a removable device; refusing." >&2
  exit 1
fi
if lsblk -no MOUNTPOINT "$DEV" | grep -qE '^/(boot|home)?$'; then
  echo "$DEV holds a system mount; refusing." >&2
  exit 1
fi

lsblk -o NAME,SIZE,MODEL,MOUNTPOINT "$DEV"
read -r -p "Erase everything on $DEV and write $(basename "$IMAGE")? [y/N] " ans
[ "$ans" = y ] || [ "$ans" = Y ] || { echo "cancelled"; exit 1; }

for p in $(lsblk -lno NAME "$DEV" | tail -n +2); do
  umount "/dev/$p" 2>/dev/null || true
done
dd if="$IMAGE" of="$DEV" bs=4M status=progress conv=fsync
sync
echo "Done. You can remove the card."
