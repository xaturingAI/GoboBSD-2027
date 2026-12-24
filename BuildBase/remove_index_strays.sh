#!/bin/sh
#
# Remove files that a Compile install leaked into the index ($ROOTDIR/usr)
# instead of /Programs/<Name>/<Version> (without a sandbox nothing catches a
# package that ignores make's prefix=; Compile's SandboxInstall now reports
# them in /tmp/<Name>-<Version>.index-leaks inside the chroot).
#
# LIST: one path per line, relative to $ROOTDIR and starting with usr/
# (e.g. usr/include/ffi.h). Lines starting with / are accepted when they
# start with /usr/ (a .index-leaks file or a Perl .packlist written inside
# the chroot); text after the first space is ignored (packlist attributes).
#
# Only regular files and symlinks are removed, and only when their parent
# directory really is inside $ROOTDIR/usr (never through a link into
# /Programs). Links into /Programs or /System are managed: skipped. After
# that, directories that became empty are removed, except those that exist
# in the extracted FreeBSD base ($DESTDIR).
#
# Dry run (default):  doas sh remove_index_strays.sh LIST
# Remove:             doas sh remove_index_strays.sh --doit LIST
set -eu

doit=0
if [ "${1:-}" = "--doit" ]; then
	doit=1
	shift
fi
[ $# -eq 1 ] || { echo "usage: $0 [--doit] LIST" >&2; exit 2; }
list=$(realpath "$1")

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

usr=${ROOTDIR:?}/usr
gobobsd_assert_in_rootdir "${usr}"
[ -d "${DESTDIR:?}/usr" ] || gobobsd_fatal "${DESTDIR}/usr missing (needed to keep base directories)"
if [ "${doit}" = 1 ] && mount | grep -q " on ${ROOTDIR}/usr"; then
	gobobsd_fatal "something is mounted under ${ROOTDIR}/usr"
fi

dirs=$(mktemp "${WORK:?}/test/strays-dirs.XXXXXX")
trap 'rm -f "${dirs}"' EXIT

removed=0 skipped=0 absent=0
while IFS= read -r line || [ -n "${line}" ]; do
	rel=${line%% *}
	rel=${rel#/}
	[ -n "${rel}" ] || continue
	case "/${rel}/" in
		*/../*|*/./*) echo "REFUSE (dot component): ${line}" >&2; exit 1 ;;
	esac
	case "${rel}" in
		usr/?*) ;;
		*) echo "REFUSE (not under usr/): ${line}" >&2; exit 1 ;;
	esac
	p=${ROOTDIR}/${rel}
	parent=${p%/*}
	if [ ! -d "${parent}" ]; then
		absent=$((absent + 1))
		continue
	fi
	case "$(realpath "${parent}")/" in
		"${usr}"/*) ;;
		*) echo "SKIP (parent resolves outside ${usr}): ${rel}"
		   skipped=$((skipped + 1)); continue ;;
	esac
	if [ -L "${p}" ]; then
		case "$(readlink "${p}")" in
			/Programs/*|*/Programs/*|/System/*)
				echo "SKIP (managed link): ${rel}"
				skipped=$((skipped + 1)); continue ;;
		esac
	elif [ -d "${p}" ]; then
		echo "REFUSE (directory): ${rel}" >&2; exit 1
	elif [ ! -e "${p}" ]; then
		absent=$((absent + 1))
		continue
	fi
	if [ "${doit}" = 1 ]; then
		rm -f "${p}"
	else
		echo "would remove: ${rel}"
	fi
	removed=$((removed + 1))
	# remember every ancestor below usr/ for the empty-directory pass
	d=${rel%/*}
	while [ "${d}" != "usr" ]; do
		echo "${d}" >> "${dirs}"
		d=${d%/*}
	done
done < "${list}"

# deepest first; keep base directories
emptied=0
for d in $(sort -u "${dirs}" | awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2); do
	[ -e "${DESTDIR}/${d}" ] && continue
	p=${ROOTDIR}/${d}
	[ -d "${p}" ] && [ ! -L "${p}" ] || continue
	if [ "${doit}" = 1 ]; then
		rmdir "${p}" 2>/dev/null && emptied=$((emptied + 1)) || true
	elif [ -z "$(ls -A "${p}")" ] || [ "$(grep -c "^${d}/" "${dirs}" 2>/dev/null || true)" -gt 0 ]; then
		emptied=$((emptied + 1))
	fi
done

if [ "${doit}" = 1 ]; then
	echo "removed ${removed} files/links, ${emptied} empty dirs; skipped ${skipped}, absent ${absent}"
else
	echo "[dry run] would remove ${removed} files/links; skip ${skipped}, absent ${absent}; up to ${emptied} non-base dirs are rmdir candidates"
	echo "[dry run] run again with --doit to remove"
fi
