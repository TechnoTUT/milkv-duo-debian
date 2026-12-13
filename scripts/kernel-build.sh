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

log "Configuring"
make defconfig
scripts/kconfig/merge_config.sh -m .config "$PROJECT/kernel/mainline.config" >/dev/null
make olddefconfig
for o in ARCH_SOPHGO CLK_SOPHGO_CV1800 PINCTRL_SOPHGO_CV1800B LEDS_TRIGGER_HEARTBEAT \
         LEDS_GPIO GPIO_DWAPB MMC_SDHCI_OF_DWCMSHC SERIAL_8250_DW RESET_SIMPLE CGROUPS; do
  grep -q "^CONFIG_$o=y" .config || { echo "CONFIG_$o is not enabled" >&2; exit 1; }
done

log "Building (-j$JOBS)"
make -j"$JOBS" Image dtbs modules

rm -rf "$OUT"; mkdir -p "$OUT/modules" "$OUT/fit"
make modules_install INSTALL_MOD_PATH="$OUT/modules" INSTALL_MOD_STRIP=1 >/dev/null
cp .config "$OUT/config"
KREL=$(make -s kernelrelease)

log "Packing boot.sd (kernel $KREL)"
gzip -9 -c arch/riscv/boot/Image > "$OUT/fit/Image.gz"
cp arch/riscv/boot/dts/sophgo/cv1800b-milkv-duo.dtb "$OUT/fit/duo.dtb"
# Names match what the SDK's U-Boot asks for: bootm boot.sd#config-<board>.
# arch stays "arm64" like the vendor image (its bootm accepts it on riscv).
# Load at 32MB: the 22MB Image must not overlap boot.sd itself, which U-Boot
# reads to 0x81400000 (CVIMMAP_UIMAG_ADDR) and decompresses from.
cat > "$OUT/fit/boot.its" <<ITS
/dts-v1/;
/ {
	description = "Mainline $KREL for Milk-V Duo";
	#address-cells = <2>;
	images {
		kernel-1 {
			description = "mainline kernel";
			data = /incbin/("./Image.gz");
			type = "kernel";
			arch = "arm64";
			os = "linux";
			compression = "gzip";
			load = <0x0 0x82000000>;
			entry = <0x0 0x82000000>;
			hash-2 { algo = "crc32"; };
		};
		fdt-cv1800b_milkv_duo_sd {
			description = "cv1800b_milkv_duo_sd";
			data = /incbin/("./duo.dtb");
			type = "flat_dt";
			arch = "arm64";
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
ls -l "$OUT/boot.sd"
log "Kernel $KREL done: work/kernel-out/boot.sd"
