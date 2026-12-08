#!/bin/sh
#
# Mount devfs/fdescfs (and the boot dir via nullfs) into ${ROOTDIR} and
# start a login shell in the chroot. The mounts stay after you leave the
# shell: run ./exit_chroot.sh to remove them.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

DEVPLACE="${ROOTDIR:?}/System/Kernel/Devices"
BOOTPLACE="${ROOTDIR:?}/System/Kernel/Boot"

gobobsd_assert_in_rootdir "${DEVPLACE}"
gobobsd_is_mounted "${DEVPLACE}" || mount -t devfs dev "${DEVPLACE}"
gobobsd_assert_in_rootdir "${DEVPLACE}/fd"
gobobsd_is_mounted "${DEVPLACE}/fd" || mount -t fdescfs fdesc "${DEVPLACE}/fd"

# Compile/FiboSandbox needs nullfs
kldstat -q -m nullfs || kldload nullfs

if [ -d "${BOOTDIR:?}/boot" ]; then
	gobobsd_assert_in_rootdir "${BOOTPLACE}"
	gobobsd_is_mounted "${BOOTPLACE}" || mount -t nullfs "${BOOTDIR:?}/boot" "${BOOTPLACE}"
fi

env -i TERM="${TERM:-vt100}" /usr/sbin/chroot "${ROOTDIR:?}" su -l || true

echo "Left the chroot. Mounts are still active; run ./exit_chroot.sh to remove them."
