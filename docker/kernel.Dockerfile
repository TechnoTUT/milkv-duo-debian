# Cross-compiles the mainline kernel for riscv64 and builds the FIT image.
FROM docker.io/library/debian:trixie

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential gcc-riscv64-linux-gnu git ca-certificates \
       bc flex bison libssl-dev libelf-dev libncurses-dev \
       device-tree-compiler u-boot-tools kmod cpio xz-utils patch rsync \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
CMD ["bash"]
