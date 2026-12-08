# shellcheck shell=sh
#
# GoboBSD build environment. Sourced by every BuildBase script.
#
# All build output lives under ${WORK} (ZFS dataset tank/gobobsd-work).
# gobobsd_env_check runs at the end of this file and aborts (exit 99) if any
# path variable is empty, escapes ${WORK}, or if ${WORK} is not the dataset.
# An empty $ROOTDIR would turn `mkdir $ROOTDIR/System` into `mkdir /System`
# on the host, so never remove that call.
#
# Set GOBOBSD_DRYRUN=1 to print the resolved environment and exit before the
# calling script does anything.

GOBOBSD_TOP=/mnt/tank/GoboBSD
WORK=${GOBOBSD_TOP}/work
WORK_DATASET=tank/gobobsd-work

export DESTDIR=${WORK}/scratch
export ROOTDIR=${WORK}/rootdir
export BOOTDIR=${WORK}/bootdir
export DISTDIR=${WORK}/distfiles
export SOURCESDIR=${DISTDIR}/sources
export ISODIR=${WORK}/iso

# Target release = the host's userland release, without the patch level
# (base.txz is only published for -RELEASE; e.g. 15.1-RELEASE-p8 -> 15.1-RELEASE).
export RELEASE="$(freebsd-version -u | sed -e 's/-p[0-9]*$//')"
export BSDREL="${RELEASE%%-*}"
export TARGET="$(uname -m)"
export TARGET_ARCH="$(uname -p)"
export GOBOBSD_MIRROR=https://download.freebsd.org

export BASE=Programs/FreeBSD
export BASEDIR=${ROOTDIR}/${BASE}
export TOOL=Programs/TemporaryTools
export TOOLDIR=${ROOTDIR}/${TOOL}

gobobsd_fatal() {
	echo "FATAL: $*" >&2
	exit 99
}

gobobsd_show_env() {
	echo "GoboBSD environment:"
	for v in WORK DESTDIR ROOTDIR BOOTDIR DISTDIR SOURCESDIR ISODIR BASEDIR TOOLDIR \
	    RELEASE BSDREL TARGET TARGET_ARCH; do
		eval "echo \"  $v=\${$v:-<unset>}\""
	done
}

gobobsd_env_check() {
	[ "${GOBOBSD_TOP:-}" = /mnt/tank/GoboBSD ] || gobobsd_fatal "GOBOBSD_TOP='${GOBOBSD_TOP:-}' was changed"
	[ "${WORK:-}" = "${GOBOBSD_TOP}/work" ] || gobobsd_fatal "WORK='${WORK:-}' must be ${GOBOBSD_TOP}/work"

	# Every output path must be strictly below ${WORK}/ (never ${WORK} itself).
	for v in DESTDIR ROOTDIR BOOTDIR DISTDIR SOURCESDIR ISODIR BASEDIR TOOLDIR; do
		eval "val=\${$v:-}"
		case "$val" in
			*/../*|*/..|*//*) gobobsd_fatal "$v='$val' contains '..' or '//'" ;;
			"${WORK}"/?*) ;;
			*) gobobsd_fatal "$v='$val' is not under ${WORK}/" ;;
		esac
	done

	case "${RELEASE:-}" in
		[0-9]*.[0-9]*-RELEASE) ;;
		*) gobobsd_fatal "RELEASE='${RELEASE:-}' is not an N.N-RELEASE string" ;;
	esac

	[ -d "${WORK}" ] || gobobsd_fatal "${WORK} missing (create the ZFS dataset ${WORK_DATASET})"
	[ "$(realpath "${WORK}")" = "${WORK}" ] || gobobsd_fatal "${WORK} is a symlink or resolves elsewhere"

	# ${WORK} must be the mountpoint of the work dataset, otherwise snapshots
	# and rollbacks of ${WORK_DATASET} do not cover what the scripts write.
	_fs=$(df "${WORK}" | awk 'NR == 2 { print $1 }')
	_mnt=$(df "${WORK}" | awk 'NR == 2 { print $NF }')
	if [ "${_fs}" != "${WORK_DATASET}" ] || [ "${_mnt}" != "${WORK}" ]; then
		gobobsd_fatal "${WORK} is on '${_fs}' (mounted at '${_mnt}'), not on ${WORK_DATASET}"
	fi
}

# Print the mountpoints at or below directory $1, deepest/most recent last.
gobobsd_mounts_under() {
	mount -p | awk -v d="${1:?}" '$2 == d || index($2, d "/") == 1 { print $2 }'
}

# True if $1 is itself a mountpoint.
gobobsd_is_mounted() {
	mount -p | awk -v d="${1:?}" '$2 == d { found = 1 } END { exit !found }'
}

# Abort unless $1 is a real directory (not a symlink) that resolves inside ${ROOTDIR}.
gobobsd_assert_in_rootdir() {
	[ -d "${1:?}" ] && [ ! -L "$1" ] || gobobsd_fatal "'$1' is not a real directory"
	case "$(realpath "$1")" in
		"${ROOTDIR:?}"|"${ROOTDIR}"/*) ;;
		*) gobobsd_fatal "'$1' resolves outside ${ROOTDIR}" ;;
	esac
}

if [ "${GOBOBSD_DRYRUN:-0}" = 1 ]; then
	echo "[dry run] $0"
	gobobsd_show_env
	gobobsd_env_check
	echo "[dry run] env check passed; stopping before any action."
	exit 0
fi

gobobsd_env_check
gobobsd_show_env
