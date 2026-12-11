# Builds the riscv64 Debian root filesystem and packs the SD card image.
FROM docker.io/library/debian:trixie

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       mmdebstrap arch-test qemu-user-static ca-certificates \
       genimage dosfstools mtools e2fsprogs fdisk xz-utils \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
CMD ["bash"]
