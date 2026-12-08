#!/bin/sh
#
# Delete ${ROOTDIR}. Refuses while anything is mounted at or below it,
# because rm -rf through a devfs/nullfs mount deletes host files.
# Run ./exit_chroot.sh first. Prefer `zfs rollback` of tank/gobobsd-work.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

if [ ! -e "${ROOTDIR:?}" ]; then
	echo "${ROOTDIR} does not exist, nothing to do."
	exit 0
fi

MOUNTS=$(gobobsd_mounts_under "${ROOTDIR:?}")
if [ -n "${MOUNTS}" ]; then
	echo "REFUSING to remove ${ROOTDIR}: still mounted:" >&2
	echo "${MOUNTS}" | sed 's/^/  /' >&2
	echo "Run ./exit_chroot.sh first." >&2
	exit 1
fi

chflags -R noschg "${ROOTDIR:?}"
rm -rf "${ROOTDIR:?}"
echo "Removed ${ROOTDIR}"
