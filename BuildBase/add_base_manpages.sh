#!/bin/sh
#
# FreeBSD base manual pages into the GoboBSD tree:
#   ${DESTDIR}/usr/share/man/man*  ->  Programs/FreeBSD/<rel>/Shared/man/man*
# and one relative link per page in usr/share/man/man<sect>/, like
# SymlinkProgram does for compiled programs. Names that already exist there
# (pages linked by other programs) are left alone.
#
# create_rootdir.sh runs it for new trees; run it as root for an existing
# one (safe to run again):  doas sh add_base_manpages.sh
#
# Not copied: DESTDIR's mandoc.db (makewhatis builds databases in the tree).
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

src=${DESTDIR:?}/usr/share/man
dst=${BASEDIR:?}/${BSDREL:?}/Shared/man
index=${ROOTDIR:?}/usr/share/man
[ -d "${src}/man1" ] || { echo "FATAL: ${src}/man1 missing (extract base.txz first)" >&2; exit 1; }

# The parents must already be real dirs inside ROOTDIR; check them before
# mkdir, then check the created dirs themselves.
gobobsd_assert_in_rootdir "${dst%/*}"
gobobsd_assert_in_rootdir "${index%/*}"
mkdir -p "${dst}" "${index}"
gobobsd_assert_in_rootdir "${dst}"
gobobsd_assert_in_rootdir "${index}"
sections=$(cd "${src}" && ls -d man[0-9]*)
# shellcheck disable=SC2086
tar -cf - -C "${src}" ${sections} | tar -xpf - -C "${dst}"

# usr/share/man/manX/page -> ../../../../Programs/FreeBSD/<rel>/Shared/man/manX/page
rel=../../../../${BASE:?}/${BSDREL}/Shared/man
linked=0
skipped=0
for sec in ${sections}; do
	mkdir -p "${index}/${sec}"
	for f in "${dst}/${sec}"/*; do
		[ -e "${f}" ] || continue
		n=${f##*/}
		if [ -e "${index}/${sec}/${n}" ] || [ -L "${index}/${sec}/${n}" ]; then
			skipped=$((skipped + 1))
			continue
		fi
		ln -s "${rel}/${sec}/${n}" "${index}/${sec}/${n}"
		linked=$((linked + 1))
	done
done
echo "Base manual pages: ${linked} linked, ${skipped} already present, in ${index}"
