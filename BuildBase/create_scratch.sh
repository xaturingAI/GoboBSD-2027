#!/bin/sh
#
# Populate ${DESTDIR} (work/scratch) with the FreeBSD base system matching
# the host release: fetch base.txz + kernel.txz into ${DISTDIR}, check them
# against the release MANIFEST, and extract them into ${DESTDIR}.
#
# Usage: create_scratch.sh [fetch|extract|all]   (default: all)
#   fetch   - download and verify only (no root needed)
#   extract - extract already-fetched sets (needs root: tar -p keeps owners/flags)
#   extract-sets <dir> - our build_freebsd.sh sets into work/scratch.new (root)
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

# Our own sets from build_freebsd.sh (${DISTDIR}/<name>, e.g.
# 15.1-RELEASE-p8-GOBOBSD) into ${WORK}/scratch.new, so the current scratch
# stays usable until the new one is checked. MANIFEST there is `sha256 file`.
# The SourceVersion stamp is copied to scratch.new/.gobobsd-sourceversion.
# Then swap by hand: scratch -> scratch.<old level>, scratch.new -> scratch.
do_extract_sets() {
	name=${1:?usage: $0 extract-sets <dir under ${DISTDIR}>}
	case "${name}" in */*|.*) echo "FATAL: bad set dir name '${name}'" >&2; exit 2 ;; esac
	sd=${DISTDIR:?}/${name}
	new=${WORK:?}/scratch.new
	[ -f "${sd}/MANIFEST" ] && [ -f "${sd}/SourceVersion" ] || { echo "FATAL: ${sd} has no MANIFEST/SourceVersion" >&2; exit 1; }
	if [ -e "${new}" ] && [ -n "$(ls -A "${new}")" ]; then
		echo "REFUSING: ${new} is not empty. Remove it first." >&2
		exit 1
	fi
	while read -r sum f; do
		case "${f}" in *[!a-z0-9.]*|"") echo "FATAL: bad MANIFEST entry '${f}'" >&2; exit 1 ;; esac
		[ "$(sha256 -q "${sd}/${f}")" = "${sum}" ] || { echo "FATAL: checksum mismatch for ${f}" >&2; exit 1; }
		echo "OK: ${f} sha256 matches MANIFEST"
	done < "${sd}/MANIFEST"
	mkdir -p "${new}"
	for f in base.txz lib32.txz kernel.txz; do
		[ -f "${sd}/${f}" ] || { [ "${f}" = lib32.txz ] && continue; echo "FATAL: ${sd}/${f} missing" >&2; exit 1; }
		echo "Extracting ${f} into ${new}"
		tar -xpf "${sd}/${f}" -C "${new:?}"
	done
	cp "${sd}/SourceVersion" "${new}/.gobobsd-sourceversion"
	echo "Done: $(grep level= "${new}/.gobobsd-sourceversion") in ${new}"
	echo "Check: ${new}/bin/freebsd-version -u ; then swap scratch and scratch.new"
}

case "${ACTION}" in
	fetch) do_fetch ;;
	extract) do_extract ;;
	all) do_fetch; do_extract ;;
	extract-sets) do_extract_sets "${2:-}" ;;
	*) echo "usage: $0 [fetch|extract|all|extract-sets <dir>]" >&2; exit 2 ;;
esac
