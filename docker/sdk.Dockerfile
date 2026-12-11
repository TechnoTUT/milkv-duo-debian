# Build environment for duo-buildroot-sdk. The SDK supports Ubuntu 22.04 only.
FROM docker.io/library/ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       pkg-config build-essential ninja-build automake autoconf libtool wget curl \
       git gcc libssl-dev bc slib squashfs-tools android-sdk-libsparse-utils jq \
       python3-distutils scons parallel tree python3-dev python3-pip \
       device-tree-compiler ssh cpio fakeroot libncurses5 flex bison \
       libncurses5-dev genext2fs rsync unzip dosfstools mtools tcl \
       openssh-client cmake expect libconfuse2 file ca-certificates xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Buildroot refuses to run with "." in PATH and warns about root;
# both are fine inside this throwaway container.
ENV FORCE_UNSAFE_CONFIGURE=1

WORKDIR /work
CMD ["bash"]
