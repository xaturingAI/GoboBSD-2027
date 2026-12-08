#!/bin/sh
#
# Usage: create_cdrom.sh <name>   -> ${ISODIR}/<name>.iso
#
# NOTE: still the FreeBSD 7-era mfsroot + mkisofs layout. To be replaced by
# makefs -t cd9660 with EFI + BIOS boot (roadmap, live ISO phase).
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

NAME=${1:?usage: $0 <iso-name>}

mkdir -p "${ISODIR:?}"
makefs "${BOOTDIR:?}/boot/root.fs" "${ROOTDIR:?}"
gzip -9 "${BOOTDIR:?}/boot/root.fs"

cat > "${BOOTDIR:?}/boot/loader.conf" << "EOF"
mfsroot_load="YES"
mfsroot_type="mfs_root"
mfsroot_name="/boot/root.fs"
vfs.root.mountfrom="ufs:md0"
kernel="GENERIC"
EOF

mkisofs -b boot/cdboot -no-emul-boot -r -J -V "GoboBSD" -publisher "littlefox" \
	-o "${ISODIR:?}/${NAME}.iso" "${BOOTDIR:?}"
