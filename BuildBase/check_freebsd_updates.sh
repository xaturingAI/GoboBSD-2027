#!/bin/sh
#
# Does the GoboBSD base/kernel need a rebuild? Compares the FreeBSD source
# the tree was built from with what is upstream now:
#   1. patch level of releng/<rel> (newvers.sh BRANCH, e.g. RELEASE-p8 -> p9)
#      and the commits since the build (security advisories, errata)
#   2. newer release branches (releng/15.2, releng/16.0, ...)
#   3. the user's ath10k-lkpi-fixes branch: commits not yet in our gobobsd branch
#
# Only reads the network and writes only to our own clone
# (work/upstream/freebsd-src, `git fetch`). Runs as a normal user, no doas.
#
# Build stamp: ${BASEDIR}/${BSDREL}/Resources/SourceVersion, written when the
# tree's base is refreshed from a source build (lines: level=, commit=).
# Without it the tree is assumed to be the unpatched <rel>-RELEASE base.txz.
#
# Exit: 0 up to date, 2 an update is available, 1 error.
# Usage: sh check_freebsd_updates.sh [--no-fetch]
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

SRC=${WORK:?}/upstream/freebsd-src
USERSRC=/home/nohearth/src/freebsd-src
USERBRANCH=ath10k-lkpi-fixes
OURBRANCH=gobobsd/${BSDREL:?}
RELENG=releng/${BSDREL}
STAMP=${BASEDIR:?}/${BSDREL}/Resources/SourceVersion

[ -d "${SRC}/.git" ] || { echo "FATAL: no clone in ${SRC}" >&2; exit 1; }
g() { git -C "${SRC}" "$@"; }

fetch=1
[ "${1:-}" = "--no-fetch" ] && fetch=0
if [ "${fetch}" = 1 ]; then
	g fetch --quiet origin "${RELENG}:refs/remotes/origin/${RELENG}"
	if [ -d "${USERSRC}/.git" ]; then
		# read-only for the user's tree: git only reads from a fetch source
		g fetch --quiet "${USERSRC}" "${USERBRANCH}:refs/remotes/user/${USERBRANCH}" || \
			echo "warning: could not fetch ${USERBRANCH} from ${USERSRC}"
	fi
fi

# <rev> -> 15.1-RELEASE-p8
level_of() {
	g show "$1:sys/conf/newvers.sh" | awk -F'"' '
		/^REVISION=/ { r = $2 } /^BRANCH=/ { b = $2 }
		END { print r "-" b }'
}
# 15.1-RELEASE-p8 -> 8 (no -p: 0)
plevel() {
	case "$1" in
		*-p[0-9]*) echo "${1##*-p}" ;;
		*) echo 0 ;;
	esac
}

update=0
upstream=$(level_of "origin/${RELENG}")
uphead=$(g rev-parse --short "origin/${RELENG}")

if [ -f "${STAMP}" ]; then
	built=$(sed -n 's/^level=//p' "${STAMP}")
	bcommit=$(sed -n 's/^commit=//p' "${STAMP}")
else
	built=${RELEASE}
	bcommit=
fi
if [ -n "${bcommit}" ]; then
	echo "tree built from:  ${built} (${bcommit})"
else
	echo "tree built from:  ${built} (base.txz, no stamp)"
fi
echo "upstream ${RELENG}: ${upstream} (${uphead})"

if [ "$(plevel "${upstream}")" -gt "$(plevel "${built}")" ]; then
	update=1
	echo "== UPDATE: ${built} -> ${upstream}"
	if [ -n "${bcommit}" ]; then
		echo "   commits since the build:"
		g log --format='   %h %as %s' "${bcommit}..origin/${RELENG}"
	else
		echo "   security/errata commits on ${RELENG} (newest first):"
		g log --format='   %h %as %s' --grep='FreeBSD-SA-' --grep='FreeBSD-EN-' "origin/${RELENG}" | head -n 30
	fi
elif [ -n "${bcommit}" ] && [ -n "$(g rev-list -n 1 "${bcommit}..origin/${RELENG}")" ]; then
	echo "== same patch level, but newer commits on ${RELENG}:"
	g log --format='   %h %as %s' "${bcommit}..origin/${RELENG}"
else
	echo "   patch level up to date"
fi

echo "release branches newer than ${BSDREL}:"
newer=$(git ls-remote --heads https://git.FreeBSD.org/src.git 'refs/heads/releng/*' |
	sed -n 's|.*refs/heads/releng/||p' |
	awk -v cur="${BSDREL}" -F. '
		{ split(cur, c, ".") }
		($1 > c[1]) || ($1 == c[1] && $2 > c[2]) { print }' | sort -t. -k1,1n -k2,2n)
if [ -n "${newer}" ]; then
	update=1
	echo "${newer}" | sed 's/^/   releng\//'
else
	echo "   none"
fi

if g rev-parse --verify --quiet "refs/remotes/user/${USERBRANCH}" >/dev/null; then
	if g rev-parse --verify --quiet "${OURBRANCH}" >/dev/null; then
		# '+' = a user commit whose change is not in our branch yet
		missing=$(g cherry "${OURBRANCH}" "user/${USERBRANCH}" | grep '^+' || true)
		if [ -n "${missing}" ]; then
			update=1
			echo "== ${USERBRANCH} commits not in ${OURBRANCH}:"
			for c in $(echo "${missing}" | awk '{ print $2 }'); do
				g log -1 --format='   %h %s' "${c}"
			done
		else
			echo "${USERBRANCH}: all commits are in ${OURBRANCH}"
		fi
	else
		echo "(no ${OURBRANCH} branch yet)"
	fi
fi

[ "${update}" = 1 ] && exit 2
exit 0
