#!/bin/bash
# Runs inside the SDK container. Builds FSBL/OpenSBI/U-Boot (fip.bin) and the
# kernel (boot.sd) for the Milk-V Duo and copies them to work/sdk-out.
set -euo pipefail

PROJECT=/project
source "$PROJECT/config.env"

SDK="$PROJECT/work/duo-buildroot-sdk"
SDK_OUT="$PROJECT/work/sdk-out"

log() { printf '\e[1;94m==> %s\e[0m\n' "$*"; }

fetch_ref() { # dir repo ref
  local dir=$1 repo=$2 ref=$3
  if [ ! -d "$dir/.git" ]; then
    git init -q "$dir"
    git -C "$dir" remote add origin "$repo"
  fi
  if ! git -C "$dir" cat-file -e "$ref^{commit}" 2>/dev/null; then
    log "Fetching $repo ($ref)"
    git -C "$dir" fetch --depth 1 origin "$ref"
  fi
  git -C "$dir" checkout -q --force "$ref"
}

fetch_ref "$SDK" "$SDK_REPO" "$SDK_REF"
fetch_ref "$SDK/host-tools" "$HOST_TOOLS_REPO" "$HOST_TOOLS_REF"

cd "$SDK"
source "device/$SDK_BOARD/boardconfig.sh"
BOARD_DIR=$(echo build/boards/*/"$MV_BOARD_LINK")
[ -d "$BOARD_DIR" ] || { echo "board dir for $MV_BOARD_LINK not found" >&2; exit 1; }
DEFCONFIG=$(echo "$BOARD_DIR"/linux/*_defconfig)
MEMMAP="$BOARD_DIR/memmap.py"

# Start every build from pristine vendor files, then apply our changes.
git checkout -q -- "$DEFCONFIG" "$MEMMAP"

log "Appending files/kernel.conf to $DEFCONFIG"
{ echo; cat "$PROJECT/files/kernel.conf"; } >> "$DEFCONFIG"

log "Setting ION_SIZE to ${ION_SIZE_MB}MB in $MEMMAP"
sed -i -E "s/^( *ION_SIZE = ).*/\1${ION_SIZE_MB} * SIZE_1M/" "$MEMMAP"
grep -q "^ *ION_SIZE = ${ION_SIZE_MB} \* SIZE_1M" "$MEMMAP"

# envsetup_milkv.sh is not written for "set -u".
set +eu
source build/envsetup_milkv.sh "$SDK_BOARD" || exit 1
clean_all
build_all || { echo "build_all failed" >&2; exit 1; }
set -eu

log "Collecting artifacts from $OUTPUT_DIR"
rm -rf "$SDK_OUT"
mkdir -p "$SDK_OUT"
cp "$OUTPUT_DIR/fip.bin" "$OUTPUT_DIR/rawimages/boot.sd" "$SDK_OUT/"
# Vendor kernel modules (camera, TPU, ...). Not loaded by default.
if [ -d "$OUTPUT_DIR/rootfs/mnt/system/ko" ]; then
  cp -r "$OUTPUT_DIR/rootfs/mnt/system/ko" "$SDK_OUT/ko"
fi
git -C "$SDK" rev-parse HEAD > "$SDK_OUT/sdk-commit"
# The rootfs stage reads this, so a stale or mismatched SDK build is caught.
echo "ION_SIZE_MB=$ION_SIZE_MB" > "$SDK_OUT/build-info"
ls -l "$SDK_OUT"
