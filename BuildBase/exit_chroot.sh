#!/bin/sh
#
# Undo enter_chroot.sh: unmount everything mounted at or below ${ROOTDIR}
# (Boot nullfs, Devices/fd fdescfs, Devices devfs), in reverse mount order.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

MOUNTS=$(gobobsd_mounts_under "${ROOTDIR:?}" | tail -r)
if [ -z "${MOUNTS}" ]; then
	echo "Nothing mounted under ${ROOTDIR}."
	exit 0
fi

for m in ${MOUNTS}; do
	echo "umount ${m}"
	umount "${m}"
done

LEFT=$(gobobsd_mounts_under "${ROOTDIR:?}")
if [ -n "${LEFT}" ]; then
	echo "WARNING: still mounted under ${ROOTDIR}:" >&2
	echo "${LEFT}" | sed 's/^/  /' >&2
	exit 1
fi
echo "All mounts under ${ROOTDIR} removed."
