#!/bin/bash
# Builds a Debian SD card image for the Milk-V Duo (64MB, CV1800B).
#
#   ./build.sh          SDK stage + rootfs stage
#   ./build.sh sdk      only the SDK stage (bootloader + kernel)
#   ./build.sh rootfs   only the rootfs stage (reuses work/sdk-out)
#   ./build.sh kernel   mainline 6.12 kernel (work/linux) -> work/kernel-out
#   KERNEL=mainline ./build.sh rootfs   pack an image with that kernel
#
# Works with rootless podman (Linux 6.7+) or Docker.
set -euo pipefail

cd "$(dirname "$(realpath "$0")")"
PROJECT=$PWD
source ./config.env

if [ -n "${CONTAINER_ENGINE:-}" ]; then
  ENGINE=$CONTAINER_ENGINE
elif command -v podman >/dev/null; then
  ENGINE=podman
elif command -v docker >/dev/null; then
  ENGINE=docker
else
  echo "podman or docker is required" >&2
  exit 1
fi

# :Z relabels the bind mount for SELinux hosts; ignored elsewhere.
VOLUME=(-v "$PROJECT:/project:Z")
# Pass config.env overrides from the environment into the containers.
ENV_ARGS=(-e "KERNEL=${KERNEL:-vendor}")
for v in $(grep -oE '^[A-Z_]+=' config.env | tr -d =); do
  ENV_ARGS+=(-e "$v=${!v}")
done

mkdir -p work out

stage_sdk() {
  echo "==> SDK stage (first run downloads ~3GB and takes a while)"
  "$ENGINE" build -t milkv-duo-sdk -f docker/sdk.Dockerfile docker
  "$ENGINE" run --rm "${VOLUME[@]}" "${ENV_ARGS[@]}" milkv-duo-sdk \
    bash /project/scripts/sdk-build.sh
}

stage_rootfs() {
  echo "==> rootfs stage"
  "$ENGINE" build -t milkv-duo-rootfs -f docker/rootfs.Dockerfile docker
  # --privileged: binfmt_misc for riscv64 emulation, chroot.
  "$ENGINE" run --rm --privileged "${VOLUME[@]}" "${ENV_ARGS[@]}" milkv-duo-rootfs \
    bash /project/scripts/rootfs-build.sh
}

stage_kernel() {
  echo "==> kernel stage"
  "$ENGINE" build -t milkv-duo-kernel -f docker/kernel.Dockerfile docker
  "$ENGINE" run --rm "${VOLUME[@]}" "${ENV_ARGS[@]}" milkv-duo-kernel \
    bash /project/scripts/kernel-build.sh
}

case "${1:-all}" in
  sdk)    stage_sdk ;;
  kernel) stage_kernel ;;
  rootfs) stage_rootfs ;;
  all)    stage_sdk; stage_rootfs ;;
  *)      echo "usage: $0 [all|sdk|kernel|rootfs]" >&2; exit 1 ;;
esac

ls -lh out/
