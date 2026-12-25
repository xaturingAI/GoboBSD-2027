#!/bin/sh
#
# Put the whole FreeBSD base into the tree (user decision 2026-12-25, for a
# multi-user boot with FreeBSD's rc): everything from ${DESTDIR} that
# Programs/FreeBSD/<rel> doesn't have yet, plus /etc, /var and /boot, plus
# index links. Nothing that exists is overwritten (tar -k, link rules below).
#
#   Programs/FreeBSD/<rel>/bin      <- bin, sbin, usr/bin, usr/sbin (first wins)
#   Programs/FreeBSD/<rel>/lib      <- lib, usr/lib (incl. dirs: dtrace, i18n, ...)
#   Programs/FreeBSD/<rel>/libexec  <- usr/libexec (index: usr/libexec -> lib)
#   Programs/FreeBSD/<rel>/Shared   <- usr/share
#   Programs/FreeBSD/<rel>/Resources/Defaults/Settings <- etc (pristine copy)
#   System/Settings (= /etc)        <- etc; the 2008 placeholder rc is kept as
#                                      rc.gobobsd-2008 and FreeBSD's rc installed
#   Data/Variable (= /var)          <- BSD.var.dist dirs + var files
#   System/Kernel/Boot (= /boot)    <- boot (loader, lua, GOBOBSD kernel, modules)
#
# Index links (relative, so they resolve inside the tree and the chroot):
#   usr/bin <- bin, usr/lib <- lib + libexec, usr/share <- Shared
#   missing name            -> new link
#   link into TemporaryTools -> repointed to the FreeBSD copy
#   anything else (a recipe) -> kept, reported
# usr/share: a missing top dir gets one dir link; an existing real dir gets
# per-file links inside it; a top entry that is a recipe's link is reported.
#
# Usage: doas sh add_base_full.sh [--doit]     (default: dry run)
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

doit=0
[ "${1:-}" = "--doit" ] && doit=1

B=${BASEDIR:?}/${BSDREL:?}
R=${ROOTDIR:?}
S=${DESTDIR:?}
REL=${BASE:?}/${BSDREL}            # Programs/FreeBSD/15.1, for relative links
for d in "${B}/bin" "${B}/lib" "${B}/libexec" "${B}/Shared" "${R}/usr/bin" "${R}/usr/lib" "${R}/usr/share" "${R}/System/Settings" "${R}/Data/Variable" "${R}/System/Kernel/Boot"; do
	gobobsd_assert_in_rootdir "${d}"
done
[ -x "${S}/usr/libexec/getty" ] || { echo "FATAL: ${S} is not a full base (no usr/libexec/getty)" >&2; exit 1; }
if [ "${doit}" = 1 ] && [ ! -w "${B}/bin" ]; then
	echo "FATAL: --doit needs write access to the tree (root)" >&2
	exit 1
fi

say() { echo "$*"; }
run() { if [ "${doit}" = 1 ]; then "$@"; fi; }

# names in dir $1 that are missing in dir $2 (top level)
missing() {
	(cd "$1" && ls -A) | while IFS= read -r _n; do
		[ -e "$2/${_n}" ] || [ -L "$2/${_n}" ] || echo "${_n}"
	done
}
# copy dir $1's entries into $2 without overwriting (hard links inside $1
# kept). The archive goes to a file first: a read error stops the script
# (bsdtar stops at an unreadable file), while "already exists" on extract
# is the point of -k and is not shown.
merge() {
	if [ "${doit}" = 1 ]; then
		_a=${WORK:?}/test/add_base_full.$$.tar
		tar -cf "${_a}" -C "$1" . || { rm -f "${_a}"; echo "FATAL: reading $1 failed" >&2; exit 1; }
		tar -xpkf "${_a}" -C "$2" 2>&1 | grep -vE 'File exists|Already exists|Error exit delayed' || true
		rm -f "${_a}"
	fi
}

say "== 1. programs and libraries into ${REL}"
for spec in "bin bin" "sbin bin" "usr/bin bin" "usr/sbin bin" "lib lib" "usr/lib lib" "usr/libexec libexec" "usr/share Shared"; do
	set -- ${spec}
	n=$(missing "${S}/$1" "${B}/$2" | wc -l | tr -d ' ')
	say "   ${1} -> $2: ${n} new entries"
	merge "${S}/$1" "${B}/$2"
done
# Relative links copied from the base (../../lib/x, ../libexec/x) don't fit
# the flat dirs: point them at the name in the same dir when it exists there.
if [ "${doit}" = 1 ]; then
	for d in "${B}/bin" "${B}/lib" "${B}/libexec"; do
		find "${d}" -maxdepth 1 -type l | while IFS= read -r l; do
			t=$(readlink "${l}")
			case "${t}" in
				*/*) [ -e "${l}" ] && continue
				     _n=${t##*/}
				     # same dir, the other flat dirs, or a top dir of the base
				     # (lib/include -> ../../usr/include becomes ../include)
				     if [ -e "${d}/${_n}" ] && [ ! -L "${d}/${_n}" ]; then ln -sfh "${_n}" "${l}"
				     elif [ -e "${B}/bin/${_n}" ]; then ln -sfh "../bin/${_n}" "${l}"
				     elif [ -e "${B}/lib/${_n}" ] && [ ! -L "${B}/lib/${_n}" ]; then ln -sfh "../lib/${_n}" "${l}"
				     elif [ -d "${B}/${_n}" ]; then ln -sfh "../${_n}" "${l}"
				     else echo "   dangling in the base copy: ${l#"${R}"/} -> ${t}"
				     fi ;;
			esac
		done
	done
fi

say "== 2. /etc (System/Settings), defaults copy, /var, /boot"
mkdir_p() { run mkdir -p "$@"; }
mkdir_p "${B}/Resources/Defaults/Settings"
say "   etc -> Resources/Defaults/Settings: $(missing "${S}/etc" "${B}/Resources/Defaults/Settings" | wc -l | tr -d ' ') new"
merge "${S}/etc" "${B}/Resources/Defaults/Settings"
if [ -f "${R}/System/Settings/rc" ] && grep -q '^VERSION="0.1r1"' "${R}/System/Settings/rc"; then
	say "   System/Settings/rc is the 2008 placeholder: keep it as rc.gobobsd-2008"
	run mv "${R}/System/Settings/rc" "${R}/System/Settings/rc.gobobsd-2008"
fi
say "   etc -> System/Settings: $(missing "${S}/etc" "${R}/System/Settings" | wc -l | tr -d ' ') new top entries (existing GoboBSD files kept)"
merge "${S}/etc" "${R}/System/Settings"
say "   BSD.var.dist dirs + var files -> Data/Variable"
run mtree -deU -q -f "${S}/etc/mtree/BSD.var.dist" -p "${R}/Data/Variable" >/dev/null
merge "${S}/var" "${R}/Data/Variable"
say "   boot -> System/Kernel/Boot: $(missing "${S}/boot" "${R}/System/Kernel/Boot" | wc -l | tr -d ' ') new entries"
merge "${S}/boot" "${R}/System/Kernel/Boot"

say "== 3. index links"
new=0; repointed=0; kept=0
# index_link <index dir> <name> <target relative to the index dir>
index_link() {
	_l=$1/$2
	if [ -L "${_l}" ]; then
		case "$(readlink "${_l}")" in
			*/${TOOL:?}/*) run ln -sfh "$3" "${_l}"; repointed=$((repointed + 1)) ;;
			*/${REL}/*) ;;
			*) kept=$((kept + 1)); echo "      keep ${_l#"${R}"/} -> $(readlink "${_l}")" >> "${report}" ;;
		esac
	elif [ -e "${_l}" ]; then
		kept=$((kept + 1)); echo "      keep ${_l#"${R}"/} (real file/dir)" >> "${report}"
	else
		run ln -s "$3" "${_l}"; new=$((new + 1))
	fi
}
report=$(mktemp "${WORK:?}/test/add_base_full.XXXXXX")
trap 'rm -f "${report}"' EXIT
# In a dry run the new files aren't there yet: list from the source instead.
list() {   # list <prog subdir> <source dirs...>
	_sub=$1; shift
	if [ "${doit}" = 1 ]; then (cd "${B}/${_sub}" && ls -A); else for _d in "$@"; do (cd "${S}/${_d}" && ls -A); done | sort -u; fi
}
for n in $(list bin bin sbin usr/bin usr/sbin); do index_link "${R}/usr/bin" "${n}" "../../${REL}/bin/${n}"; done
for n in $(list lib lib usr/lib); do index_link "${R}/usr/lib" "${n}" "../../${REL}/lib/${n}"; done
for n in $(list libexec usr/libexec); do index_link "${R}/usr/lib" "${n}" "../../${REL}/libexec/${n}"; done
say "   usr/bin + usr/lib: ${new} new, ${repointed} repointed from TemporaryTools, ${kept} kept"
new=0; repointed=0; kept=0
for e in $(list Shared usr/share); do
	if [ -L "${R}/usr/share/${e}" ] || [ ! -d "${R}/usr/share/${e}" ]; then
		index_link "${R}/usr/share" "${e}" "../../${REL}/Shared/${e}"
	elif [ "${doit}" = 1 ]; then
		# real dir in the index (man, locale, misc, mk, doc, ...): per-file links
		(cd "${B}/Shared" && find "${e}" -mindepth 1 \( -type f -o -type l \)) | while IFS= read -r p; do
			dir=$(dirname "${p}")
			[ -L "${R}/usr/share/${dir}" ] && continue
			mkdir -p "${R}/usr/share/${dir}"
			[ -e "${R}/usr/share/${p}" ] || [ -L "${R}/usr/share/${p}" ] && continue
			up=$(echo "usr/share/${dir}" | sed 's|[^/][^/]*|..|g')
			ln -s "${up}/${REL}/Shared/${p}" "${R}/usr/share/${p}"
		done
	else
		say "      usr/share/${e} is a real dir: per-file links inside it"
	fi
done
say "   usr/share top level: ${new} new, ${repointed} repointed, ${kept} kept"
if [ -s "${report}" ]; then
	say "   kept (not linked, an existing entry wins):"
	sort -u "${report}" | head -n 40
	[ "$(sort -u "${report}" | wc -l)" -le 40 ] || say "      ... $(sort -u "${report}" | wc -l | tr -d ' ') in all"
fi

if [ "${doit}" = 0 ]; then
	say "[dry run] nothing changed; run again as root with --doit"
	exit 0
fi

say "== 4. checks"
bad=0
# absolute targets (recipes' links) are resolved inside the tree, not on the host
d=0
for l in $(find "${R}/usr/bin" "${R}/usr/lib" -maxdepth 1 -type l); do
	t=$(readlink "${l}")
	case "${t}" in
		/*) [ -e "${R}${t}" ] || [ -L "${R}${t}" ] || { d=$((d + 1)); echo "   dangling: ${l#"${R}"/} -> ${t}"; } ;;
		*) [ -e "${l}" ] || { d=$((d + 1)); echo "   dangling: ${l#"${R}"/} -> ${t}"; } ;;
	esac
done
say "   dangling index links in usr/bin + usr/lib: ${d}"
[ "${d}" = 0 ] || bad=1
for f in $(find "${B}/bin" "${B}/lib" "${B}/libexec" -maxdepth 1 -type f); do
	for n in $(readelf -d "${f}" 2>/dev/null | awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }'); do
		[ -e "${B}/lib/${n}" ] || [ -e "${R}/usr/lib/${n}" ] || { echo "   UNRESOLVED: ${f#"${R}"/} needs ${n}"; bad=1; }
	done
done
[ -x "${R}/usr/libexec/getty" ] && [ -x "${R}/usr/bin/login" ] && [ -f "${R}/System/Settings/rc.d/syslogd" ] && say "   getty, login, rc.d present" || { echo "   MISSING getty/login/rc.d"; bad=1; }
[ "${bad}" = 0 ] && say "== done" || say "== done, with problems above (snapshot rollback restores the tree)"
