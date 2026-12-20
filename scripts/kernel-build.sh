#!/bin/bash
# Runs inside the kernel container. Applies kernel/patches to a stable 6.12
# tree, builds the Image, dtb and modules, and packs a boot.sd FIT image that
# the SDK's U-Boot loads the same way as the vendor one.
set -euo pipefail

PROJECT=/project
source "$PROJECT/config.env"

SRC="$PROJECT/work/linux"
OUT="$PROJECT/work/kernel-out"
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-
JOBS=$(nproc)

log() { printf '\e[1;94m==> %s\e[0m\n' "$*"; }

[ -d "$SRC/.git" ] || { echo "$SRC missing: clone linux-6.12.y there first" >&2; exit 1; }
git config --global --add safe.directory "$SRC"
cd "$SRC"

log "Applying patches"
git checkout -q . && git clean -fdq
for p in "$PROJECT"/kernel/patches/*.patch; do
  # -C1: the patches were made against 6.12.27, later stable releases moved context.
  git apply -C1 "$p" || { echo "patch failed: $p" >&2; exit 1; }
done

if [ "${DMX_CORE:-linux}" = small ]; then
  log "Leaving UART2 to the small core"
  for p in "$PROJECT"/kernel/patches-smallcore/*.patch; do
    git apply -C1 "$p" || { echo "patch failed: $p" >&2; exit 1; }
  done
fi

if [ "${DEBUG_BEACON:-0}" = 1 ]; then
  log "Applying debug patches (LED beacon)"
  for p in "$PROJECT"/kernel/debug/*.patch; do
    git apply -C1 "$p" || { echo "patch failed: $p" >&2; exit 1; }
  done
fi

log "Configuring"
make defconfig
scripts/kconfig/merge_config.sh -m .config "$PROJECT/kernel/mainline.config" >/dev/null
[ "${DEBUG_BEACON:-0}" = 1 ] && scripts/kconfig/merge_config.sh -m .config "$PROJECT/kernel/debug/debug.config" >/dev/null
make olddefconfig
for o in ARCH_SOPHGO CLK_SOPHGO_CV1800 PINCTRL_SOPHGO_CV1800B LEDS_TRIGGER_HEARTBEAT LEDS_TRIGGER_NETDEV \
         LEDS_GPIO GPIO_DWAPB MMC_SDHCI_OF_DWCMSHC SERIAL_8250_DW RESET_SIMPLE CGROUPS ZRAM_BACKEND_LZ4 PHY_SOPHGO_CV1800_USB2 USB_DWC2 USB_CONFIGFS_NCM; do
  grep -q "^CONFIG_$o=y" .config || { echo "CONFIG_$o is not enabled" >&2; exit 1; }
done
grep -q "^CONFIG_DWMAC_GENERIC=m" .config || { echo "CONFIG_DWMAC_GENERIC=m is not set" >&2; exit 1; }

log "Building (-j$JOBS)"
make -j"$JOBS" Image dtbs modules

rm -rf "$OUT"; mkdir -p "$OUT/modules" "$OUT/fit"
make modules_install INSTALL_MOD_PATH="$OUT/modules" INSTALL_MOD_STRIP=1 >/dev/null
cp .config "$OUT/config"
KREL=$(make -s kernelrelease)

SIZE=$(stat -c %s arch/riscv/boot/Image)
echo "Image: $SIZE bytes"
# 0x81400000 - 0x80200000: U-Boot would overwrite its own FIT.
[ "$SIZE" -lt 18874368 ] || { echo "Image is $SIZE bytes, must be below 18874368" >&2; exit 1; }

log "Packing boot.sd (kernel $KREL)"
# The SDK U-Boot has no gzip support (only lzma, like the vendor boot.sd).
xz --format=lzma -9 -c arch/riscv/boot/Image > "$OUT/fit/Image.lzma"
cp arch/riscv/boot/dts/sophgo/cv1800b-milkv-duo.dtb "$OUT/fit/duo.dtb"
# Names match what the SDK's U-Boot asks for: bootm boot.sd#config-<board>.
cat > "$OUT/fit/boot.its" <<ITS
/dts-v1/;
/ {
	description = "Mainline $KREL for Milk-V Duo";
	#address-cells = <2>;
	images {
		kernel-1 {
			description = "mainline kernel";
			data = /incbin/("./Image.lzma");
			type = "kernel";
			arch = "riscv";
			os = "linux";
			compression = "lzma";
			load = <0x0 0x80200000>;
			entry = <0x0 0x80200000>;
			hash-2 { algo = "crc32"; };
		};
		fdt-cv1800b_milkv_duo_sd {
			description = "cv1800b_milkv_duo_sd";
			data = /incbin/("./duo.dtb");
			type = "flat_dt";
			arch = "riscv";
			compression = "none";
			hash-1 { algo = "crc32"; };
		};
	};
	configurations {
		default = "config-cv1800b_milkv_duo_sd";
		config-cv1800b_milkv_duo_sd {
			description = "cv1800b_milkv_duo_sd";
			kernel = "kernel-1";
			fdt = "fdt-cv1800b_milkv_duo_sd";
		};
	};
};
ITS
(cd "$OUT/fit" && mkimage -f boot.its "$OUT/boot.sd" >/dev/null)
echo "$KREL" > "$OUT/kernel-release"
[ "${DEBUG_BEACON:-0}" = 1 ] && touch "$OUT/debug-beacon"
ls -l "$OUT/boot.sd"
log "Kernel $KREL done: work/kernel-out/boot.sd"
