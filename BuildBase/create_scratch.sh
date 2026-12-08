#!/bin/sh
#
# Populate ${DESTDIR} (work/scratch) with the FreeBSD base system matching
# the host release: fetch base.txz + kernel.txz into ${DISTDIR}, check them
# against the release MANIFEST, and extract them into ${DESTDIR}.
#
# Usage: create_scratch.sh [fetch|extract|all]   (default: all)
#   fetch   - download and verify only (no root needed)
#   extract - extract already-fetched sets (needs root: tar -p keeps owners/flags)
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

ACTION=${1:-all}
SETS="base.txz kernel.txz"
URL="${GOBOBSD_MIRROR}/releases/${TARGET}/${TARGET_ARCH}/${RELEASE}"
SETDIR="${DISTDIR:?}/${RELEASE}"

do_fetch() {
	mkdir -p "${SETDIR:?}"
	cd "${SETDIR}"
	for f in MANIFEST ${SETS}; do
		if [ ! -f "$f" ]; then
			echo "Fetching ${URL}/$f"
			fetch -o "$f.part" "${URL}/$f"
			mv "$f.part" "$f"
		fi
	done
	for f in ${SETS}; do
		expected=$(awk -v f="$f" '$1 == f { print $2 }' MANIFEST)
		[ -n "${expected}" ] || { echo "FATAL: $f not listed in MANIFEST" >&2; exit 1; }
		actual=$(sha256 -q "$f")
		if [ "${actual}" != "${expected}" ]; then
			echo "FATAL: checksum mismatch for $f (MANIFEST ${expected}, got ${actual})" >&2
			exit 1
		fi
		echo "OK: $f sha256 matches MANIFEST"
	done
	cd - >/dev/null
}

do_extract() {
	if [ -d "${DESTDIR:?}" ] && [ -n "$(ls -A "${DESTDIR:?}")" ]; then
		echo "REFUSING: ${DESTDIR} is not empty. Roll back or remove it first." >&2
		exit 1
	fi
	mkdir -p "${DESTDIR:?}"
	for f in ${SETS}; do
		[ -f "${SETDIR}/$f" ] || { echo "FATAL: ${SETDIR}/$f missing, run '$0 fetch'" >&2; exit 1; }
		echo "Extracting $f into ${DESTDIR}"
		tar -xpf "${SETDIR}/$f" -C "${DESTDIR:?}"
	done
}

case "${ACTION}" in
	fetch) do_fetch ;;
	extract) do_extract ;;
	all) do_fetch; do_extract ;;
	*) echo "usage: $0 [fetch|extract|all]" >&2; exit 2 ;;
esac
