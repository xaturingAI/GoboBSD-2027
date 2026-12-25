#!/bin/sh
#
# Base tools that GoboBSD keeps for good (no recipe replaces them) into an
# existing tree. create_rootdir.sh does this for new trees (TERMPROGS,
# ARCHIVEPROGS and the ncurses names in BUILDLIBS; the libraries come with
# its closure step):
#   - ncurses terminal tools (tput, tic, ...), less/more
#   - archivers: bsdtar (tar), gzip, bzip2, xz, zstd and their aliases
#   - the rest of the ncurses libraries and their plain-name dev links
#     (libncurses.so, libtinfo.so, libtermcap.so, ...), and the libraries
#     the archivers need (libarchive, libbz2, liblzma)
# into Programs/FreeBSD/<rel>/{bin,lib}, plus relative links in usr/bin and
# usr/lib. Links that pointed into TemporaryTools (less, tar, gzip, ...,
# libarchive, ...) are moved to the base copy; the TemporaryTools copies
# stay but are unused. Other names that already exist are left alone.
#
# Run as root (safe to run again):  doas sh add_base_tools.sh
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

bin=${BASEDIR:?}/${BSDREL:?}/bin
lib=${BASEDIR}/${BSDREL}/lib
ubin=${ROOTDIR:?}/usr/bin
ulib=${ROOTDIR}/usr/lib
for d in "${bin}" "${lib}" "${ubin}" "${ulib}"; do
	gobobsd_assert_in_rootdir "${d}"
done
[ -x "${DESTDIR:?}/usr/bin/tput" ] || { echo "FATAL: ${DESTDIR}/usr/bin/tput missing (extract base.txz first)" >&2; exit 1; }

PROGS="tput tic captoinfo infotocap infocmp clear tset reset toe tabs
  less more lesskey lessecho
  bsdtar tar gzip gunzip gzcat zcat bzip2 bunzip2 bzcat
  xz unxz xzcat lzma unlzma lzcat zstd unzstd zstdcat bsdunzip unzip"
LIBS="libformw.so.6 libmenuw.so.6 libpanelw.so.6 libformw.so libmenuw.so libpanelw.so
  libncurses.so libtinfo.so libform.so libmenu.so libpanel.so
  libtermcap.so libtermcapw.so libtermlib.so libtermlibw.so
  libarchive.so.7 libbz2.so.4 liblzma.so.5
  librt.so libkvm.so libprocstat.so libdevstat.so libmemstat.so libmemstat.so.3"
# (Last line: Rust's FreeBSD std links -lrt -lkvm -lprocstat -ldevstat
# -lmemstat into every program; the .so.N files were in base lib already
# except libmemstat.)

# Print the names from $2... missing in directory $1
missing_in() {
	_d=$1; shift
	for _n in "$@"; do
		[ -e "${_d}/${_n}" ] || [ -L "${_d}/${_n}" ] || echo "${_n}"
	done
}

# One tar stream each, so hardlinks (tic/captoinfo/infotocap, tset/reset,
# less/more) stay hardlinks.
# shellcheck disable=SC2086
newbin=$(missing_in "${bin}" ${PROGS})
# shellcheck disable=SC2086
[ -z "${newbin}" ] || tar -cf - -C "${DESTDIR}/usr/bin" ${newbin} | tar -xpf - -C "${bin}"
# shellcheck disable=SC2086
newlib=$(missing_in "${lib}" ${LIBS})
# shellcheck disable=SC2086
[ -z "${newlib}" ] || tar -cf - -C "${DESTDIR}/usr/lib" ${newlib} | tar -xpf - -C "${lib}"
# usr/lib dev links point at ../../lib/<name>; lib and usr/lib are merged in
# the Gobo layout (as create_rootdir.sh does): point them at the same dir
for n in ${newlib}; do
	[ -L "${lib}/${n}" ] || continue
	t=$(readlink "${lib}/${n}")
	case "${t}" in
		*/*) [ -e "${lib}/${t##*/}" ] && ln -sf "${t##*/}" "${lib}/${n}" ;;
	esac
done

# Every link in lib must resolve (libtinfo.so -> libtinfow.so, ...)
for n in ${LIBS}; do
	[ -e "${lib}/${n}" ] || { echo "FATAL: ${lib}/${n} dangles -> $(readlink "${lib}/${n}")" >&2; exit 1; }
done

# index link $1 (usr/bin or usr/lib dir) / $2 (name) -> ../../<rel path>/$2
linked=0
index_link() {
	_l=$1/$2
	_t=../../${BASE:?}/${BSDREL}/$3/$2
	if [ -L "${_l}" ]; then
		case "$(readlink "${_l}")" in
			*/${TOOL:?}/*) rm "${_l}" ;;
			*) return 0 ;;
		esac
	elif [ -e "${_l}" ]; then
		return 0
	fi
	ln -s "${_t}" "${_l}"
	linked=$((linked + 1))
}
for n in ${PROGS}; do index_link "${ubin}" "${n}" bin; done
for n in ${LIBS}; do index_link "${ulib}" "${n}" lib; done

# pkg-config files of base libraries that are in the tree (zlib, OpenSSL,
# ncurses, bzip2, xz). Base keeps them in usr/libdata/pkgconfig; here they go
# to Programs/FreeBSD/<rel>/lib/pkgconfig with links in the usr/lib/pkgconfig
# index (Pkgconf's search path). Left out on purpose: krb5/gssrpc/kadm/kdb,
# libmagic and libusb, whose headers are in the tree but whose libraries are
# not; a .pc for them would make configure scripts think they are present.
PCS="zlib openssl libssl libcrypto bzip2 liblzma
  ncurses ncursesw tinfo tinfow form formw menu menuw panel panelw"
pcsrc=${DESTDIR}/usr/libdata/pkgconfig
pcdir=${lib}/pkgconfig
upc=${ulib}/pkgconfig
# (parents ${lib} and ${ulib} were checked above)
mkdir -p "${pcdir}" "${upc}"
gobobsd_assert_in_rootdir "${pcdir}"
gobobsd_assert_in_rootdir "${upc}"
for p in ${PCS}; do
	[ -f "${pcsrc}/${p}.pc" ] || { echo "FATAL: ${pcsrc}/${p}.pc missing" >&2; exit 1; }
	# every -lname must have its dev link in usr/lib
	for l in $(sed -n 's/^Libs:\(.*\)/\1/p' "${pcsrc}/${p}.pc" | tr ' ' '\n' | sed -n 's/^-l//p'); do
		[ -e "${ulib}/lib${l}.so" ] || { echo "FATAL: ${p}.pc needs ${ulib}/lib${l}.so" >&2; exit 1; }
	done
done
newpc=0
for p in ${PCS}; do
	[ -e "${pcdir}/${p}.pc" ] && continue
	cp -p "${pcsrc}/${p}.pc" "${pcdir}/${p}.pc"
	newpc=$((newpc + 1))
done
for p in ${PCS}; do
	_l=${upc}/${p}.pc
	[ -e "${_l}" ] || [ -L "${_l}" ] && continue
	ln -s "../../../${BASE}/${BSDREL}/lib/pkgconfig/${p}.pc" "${_l}"
	linked=$((linked + 1))
done

echo "Base tools and libraries: copied $(echo ${newbin} ${newlib} | wc -w | tr -d ' ') (+${newpc} .pc), ${linked} index links made"
