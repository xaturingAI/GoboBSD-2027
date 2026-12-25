#!/bin/sh
#
# Build FreeBSD world + the GOBOBSD kernel from our source clone and package
# them as release-style sets (base.txz, lib32.txz, kernel.txz), all as a
# normal user. Only extracting the sets (create_scratch.sh) needs root.
#
#   source:  ${WORK}/upstream/freebsd-src, branch gobobsd/<rel>
#            (releng/<rel> + the user's ath10k-lkpi-fixes commits)
#   objects: ${WORK}/obj              (MAKEOBJDIRPREFIX; never /usr/obj)
#   config:  kernel/src.conf, kernel/GOBOBSD (KERNCONFDIR); the host's
#            /etc/src.conf, /etc/make.conf and /etc/src-env.conf are not read
#   sets:    ${DISTDIR}/<level>-GOBOBSD/{base,lib32,kernel}.txz, MANIFEST
#            (sha256) and SourceVersion (level=, commit=, branch=, kernconf=)
#   logs:    ${WORK}/obj/logs/<step>-<date>.log
#
# Usage: sh build_freebsd.sh world|kernel|sets|all [-j N]
# Packaging uses the same targets as release(7): distributeworld,
# distributekernel, packageworld, packagekernel with -DNO_ROOT -DDB_FROM_SRC,
# so ownership, modes and flags come from the METALOG, not from this user.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

[ "$(id -u)" != 0 ] || { echo "FATAL: run as a normal user (sets are packaged with -DNO_ROOT)" >&2; exit 1; }

step=${1:-}
jobs=$(sysctl -n hw.ncpu)
[ "${2:-}" = "-j" ] && [ -n "${3:-}" ] && jobs=$3

SRC=${WORK:?}/upstream/freebsd-src
OBJ=${WORK}/obj
LOGS=${OBJ}/logs
CONFDIR=${GOBOBSD_TOP:?}/kernel
KERNCONF=GOBOBSD
BRANCH=gobobsd/${BSDREL:?}

[ -d "${SRC}/.git" ] || { echo "FATAL: no source clone in ${SRC}" >&2; exit 1; }
[ -f "${CONFDIR}/${KERNCONF}" ] && [ -f "${CONFDIR}/src.conf" ] || { echo "FATAL: ${CONFDIR}/{${KERNCONF},src.conf} missing" >&2; exit 1; }
cur=$(git -C "${SRC}" rev-parse --abbrev-ref HEAD)
[ "${cur}" = "${BRANCH}" ] || { echo "FATAL: ${SRC} is on ${cur}, expected ${BRANCH}" >&2; exit 1; }
[ -z "$(git -C "${SRC}" status --porcelain --untracked-files=no)" ] || { echo "FATAL: ${SRC} has local changes; commit them first" >&2; exit 1; }

level=$(awk -F'"' '/^REVISION=/ { r = $2 } /^BRANCH=/ { b = $2 } END { print r "-" b }' "${SRC}/sys/conf/newvers.sh")
commit=$(git -C "${SRC}" rev-parse --short=12 HEAD)
OUT=${DISTDIR:?}/${level}-${KERNCONF}
STAGE=${OBJ}/stage

case "${OUT}" in "${WORK}"/?*) ;; *) echo "FATAL: ${OUT} not under ${WORK}" >&2; exit 1 ;; esac
case "${STAGE}" in "${WORK}"/obj/stage) ;; *) echo "FATAL: bad STAGE ${STAGE}" >&2; exit 1 ;; esac
mkdir -p "${OBJ}" "${LOGS}"

# make with a clean environment: no /usr/local in PATH, no host configs
bmake() {
	env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin HOME="${HOME}" TERM="${TERM:-dumb}" \
	    MAKEOBJDIRPREFIX="${OBJ}" SRCCONF="${CONFDIR}/src.conf" \
	    __MAKE_CONF=/dev/null SRC_ENV_CONF=/dev/null \
	    make -C "${SRC}" "$@"
}

# run_logged <name> <make args...>: full log to a file, short status here
run_logged() {
	_name=$1; shift
	_log=${LOGS}/${_name}-$(date +%Y%m%d-%H%M).log
	echo "== ${_name}: ${level} ${commit} (-j${jobs}), log ${_log}"
	_t0=$(date +%s)
	if bmake "$@" > "${_log}" 2>&1; then
		echo "   ok in $(( ($(date +%s) - _t0) / 60 )) min"
	else
		echo "   FAILED after $(( ($(date +%s) - _t0) / 60 )) min; last lines:" >&2
		tail -n 30 "${_log}" >&2
		exit 1
	fi
}

do_world() {
	run_logged buildworld -j"${jobs}" buildworld
}

do_kernel() {
	run_logged buildkernel -j"${jobs}" buildkernel KERNCONF="${KERNCONF}" KERNCONFDIR="${CONFDIR}"
}

do_sets() {
	# A fresh stage: distributeworld appends to METALOG.
	if [ -e "${STAGE}" ]; then
		chmod -R u+w "${STAGE}"
		rm -rf -- "${STAGE:?}"
	fi
	mkdir -p "${STAGE}" "${OUT}.new"
	# As release/Makefile does: an absolute DISTDIR and no DESTDIR
	# (distributeworld installs each set with DESTDIR=${DISTDIR}/<set>).
	run_logged sets \
	    distributeworld distributekernel packageworld packagekernel \
	    -DNO_ROOT -DDB_FROM_SRC KERNCONF="${KERNCONF}" KERNCONFDIR="${CONFDIR}" \
	    DISTDIR="${STAGE}/dist" PACKAGEDIR="${OUT}.new"
	[ -s "${OUT}.new/base.txz" ] && [ -s "${OUT}.new/kernel.txz" ] || { echo "FATAL: sets missing in ${OUT}.new" >&2; exit 1; }
	(cd "${OUT}.new" && sha256 -r ./*.txz | sed 's| \./| |' > MANIFEST)
	printf 'level=%s\ncommit=%s\nbranch=%s\nkernconf=%s\n' "${level}" "${commit}" "${BRANCH}" "${KERNCONF}" > "${OUT}.new/SourceVersion"
	if [ -e "${OUT}" ]; then
		rm -rf -- "${OUT:?}.old"
		mv "${OUT}" "${OUT}.old"
	fi
	mv "${OUT}.new" "${OUT}"
	echo "   sets in ${OUT}:"
	ls -l "${OUT}" | sed 's/^/   /'
}

case "${step}" in
	world) do_world ;;
	kernel) do_kernel ;;
	sets) do_sets ;;
	all) do_world; do_kernel; do_sets ;;
	*) echo "usage: sh build_freebsd.sh world|kernel|sets|all [-j N]" >&2; exit 1 ;;
esac
