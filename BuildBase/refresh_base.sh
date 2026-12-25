#!/bin/sh
#
# Update the tree's FreeBSD base copy (Programs/FreeBSD/<rel> and
# Programs/TemporaryTools/<rel>) from a newer extracted base, e.g. after
# build_freebsd.sh + create_scratch.sh extract-sets (15.1-RELEASE -> -p8).
#
# Only files that are already in the tree are updated: each one is matched to
# its source in the new base by the layout create_rootdir.sh made
#   bin/<n>        <- bin, sbin, usr/bin, usr/sbin (first regular file)
#   lib/clang/...  <- usr/lib/clang/...
#   lib/pkgconfig/ <- usr/libdata/pkgconfig
#   lib/<n>        <- lib, usr/lib
#   libexec/<n>    <- libexec
#   include/...    <- usr/include/...
#   Shared/<x>/... <- usr/share/<x>/...
# Unchanged files are left alone. Changed ones are replaced by rename (safe
# for running programs); hard-link groups stay one inode; file flags (schg
# on libc, ld-elf, su, ...) are cleared for the swap and set again from the
# new base. Symlinks, Resources/ and Settings are not touched. Afterwards:
# every symlink must resolve and every NEEDED library must be in lib/, and
# the new base's .gobobsd-sourceversion becomes
# Programs/FreeBSD/<rel>/Resources/SourceVersion (check_freebsd_updates.sh).
#
# Usage: refresh_base.sh [--from DIR] [--doit]
#   --from DIR  the new base (default ${DESTDIR}); must be under ${WORK}
#   (default: dry run, prints what would change; --doit needs root)
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

src=${DESTDIR:?}
doit=0
while [ $# -gt 0 ]; do
	case "$1" in
		--from) src=${2:?}; shift 2 ;;
		--doit) doit=1; shift ;;
		*) echo "usage: $0 [--from DIR] [--doit]" >&2; exit 2 ;;
	esac
done
src=$(realpath "${src}")
case "${src}" in "${WORK:?}"/?*) ;; *) echo "FATAL: --from ${src} is not under ${WORK}" >&2; exit 1 ;; esac
[ -f "${src}/.gobobsd-sourceversion" ] || { echo "FATAL: ${src}/.gobobsd-sourceversion missing (not a build_freebsd.sh base)" >&2; exit 1; }
[ -x "${src}/bin/sh" ] || { echo "FATAL: ${src} has no bin/sh" >&2; exit 1; }
B=${BASEDIR:?}/${BSDREL:?}
T=${TOOLDIR:?}/${BSDREL}
if [ "${doit}" = 1 ] && [ ! -w "${B}/lib" ]; then
	echo "FATAL: --doit needs write access to ${B} (root for the real tree)" >&2
	exit 1
fi
for d in "${B}" "${T}"; do gobobsd_assert_in_rootdir "${d}"; done
if mount -p | awk '{ print $2 }' | grep -q "^${ROOTDIR:?}/"; then
	echo "NOTE: something is mounted in ${ROOTDIR} (chroot in use?); replacing by rename is safe, but leave the chroot before --doit if you can."
fi

work=$(mktemp -d "${WORK}/test/refresh_base.XXXXXX")
trap 'rm -rf "${work}"' EXIT

# map <prog dir: base|tool> <relative path> -> source path or nothing
map() {
	_r=$2
	case "$1:${_r}" in
		base:bin/*) _c="bin sbin usr/bin usr/sbin" ;;
		tool:bin/*) _c="usr/bin usr/sbin bin sbin" ;;
		*:lib/clang/*) echo "${src}/usr/${_r}"; return ;;
		*:lib/pkgconfig/*) echo "${src}/usr/libdata/${_r#lib/}"; return ;;
		base:lib/*) _c="lib usr/lib" ;;
		tool:lib/*) _c="usr/lib lib" ;;
		*:libexec/*) echo "${src}/${_r}"; return ;;
		*:include/*) echo "${src}/usr/${_r}"; return ;;
		*:Shared/*) echo "${src}/usr/share/${_r#Shared/}"; return ;;
		*) return ;;
	esac
	_n=${_r#*/}
	for _d in ${_c}; do
		if [ -f "${src}/${_d}/${_n}" ] && [ ! -L "${src}/${_d}/${_n}" ]; then
			echo "${src}/${_d}/${_n}"
			return
		fi
	done
}

# 1. compare: changed.list = "inode<TAB>tree file<TAB>source"
: > "${work}/changed.list"; : > "${work}/nosource.list"
same=0
for spec in "base ${B}" "tool ${T}"; do
	set -- ${spec}
	kind=$1; dir=$2
	for sub in bin lib libexec include Shared; do
		[ -d "${dir}/${sub}" ] || continue
		find "${dir}/${sub}" -type f > "${work}/files"
		while IFS= read -r f; do
			r=${f#"${dir}/"}
			s=$(map "${kind}" "${r}")
			if [ -z "${s}" ] || [ ! -f "${s}" ]; then
				echo "${f}" >> "${work}/nosource.list"
			elif cmp -s "${f}" "${s}"; then
				same=$((same + 1))
			else
				printf '%s\t%s\t%s\n' "$(stat -f %i "${f}")" "${f}" "${s}" >> "${work}/changed.list"
			fi
		done < "${work}/files"
	done
done
nchanged=$(wc -l < "${work}/changed.list" | tr -d ' ')
nnosrc=$(wc -l < "${work}/nosource.list" | tr -d ' ')
echo "new base: $(sed -n 's/^level=//p' "${src}/.gobobsd-sourceversion") ($(sed -n 's/^commit=//p' "${src}/.gobobsd-sourceversion")) from ${src}"
echo "unchanged: ${same}  changed: ${nchanged}  no source in the new base: ${nnosrc}"
if [ "${nnosrc}" -gt 0 ]; then
	echo "files without a source (left as they are):"
	sed 's|^|   |' "${work}/nosource.list" | cat
fi
echo "changed by directory:"
cut -f2 "${work}/changed.list" | sed -e "s|^${ROOTDIR}/||" | awk -F/ '{ print "   " $1 "/" $2 "/" $3 "/" $4 }' | sort | uniq -c

# Hard-link groups: every name of one inode must get the same new content.
sort -n "${work}/changed.list" > "${work}/changed.sorted"
bad=0
prev=; first=
while IFS="$(printf '\t')" read -r ino f s; do
	if [ "${ino}" = "${prev}" ]; then
		cmp -s "${first}" "${s}" || { echo "   CONFLICT: ${f} is a hard link of another file, but their new sources differ"; bad=1; }
	else
		prev=${ino}; first=${s}
	fi
done < "${work}/changed.sorted"
[ "${bad}" = 0 ] || { echo "FATAL: hard-link conflicts, nothing changed" >&2; exit 1; }

if [ "${doit}" = 0 ]; then
	echo "[dry run] nothing changed; run again as root with --doit"
	exit 0
fi

# 2. replace, one inode group at a time
prev=; n0=; flags=
replaced=0
finish_group() {
	[ -n "${n0}" ] || return 0
	[ "${flags}" = "-" ] || chflags "${flags}" "${n0}"
}
while IFS="$(printf '\t')" read -r ino f s; do
	if [ "${ino}" != "${prev}" ]; then
		finish_group
		prev=${ino}; n0=${f}
		flags=$(stat -f %Sf "${s}")
		tmp=$(dirname "${f}")/.refresh_base.$$
		cp -p "${s}" "${tmp}"
		chflags 0 "${tmp}"
		chflags 0 "${f}"
		mv -f "${tmp}" "${f}"
	else
		chflags 0 "${f}"
		ln -f "${n0}" "${f}"
	fi
	replaced=$((replaced + 1))
done < "${work}/changed.sorted"
finish_group
echo "replaced ${replaced} files"

# 3. checks: symlinks resolve inside the tree, NEEDED libraries exist
broken=0
for l in $(find "${B}" "${T}" -type l); do
	t=$(readlink "${l}")
	case "${t}" in
		/*) [ -e "${ROOTDIR}${t}" ] || { echo "   dangling: ${l} -> ${t}"; broken=1; } ;;
		*) [ -e "${l}" ] || { echo "   dangling: ${l} -> ${t}"; broken=1; } ;;
	esac
done
for f in $(for d in "${B}/bin" "${B}/lib" "${B}/libexec"; do [ -d "${d}" ] && find "${d}" -type f; done); do
	for n in $(readelf -d "${f}" 2>/dev/null | awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }'); do
		[ -e "${B}/lib/${n}" ] || [ -e "${T}/lib/${n}" ] || [ -e "${ROOTDIR}/usr/lib/${n}" ] || { echo "   UNRESOLVED: ${f} needs ${n}"; broken=1; }
	done
done
[ "${broken}" = 0 ] || echo "WARNING: problems above; the tree is updated but check them (snapshot rollback restores it)"

mkdir -p "${B}/Resources"
cp "${src}/.gobobsd-sourceversion" "${B}/Resources/SourceVersion"
echo "stamp: ${B}/Resources/SourceVersion = $(sed -n 's/^level=//p' "${B}/Resources/SourceVersion")"
