#!/bin/sh
#
# Pack the ported GoboLinux tools (the `gobobsd` branch of each clone in
# GoBotoolkit/) into ${DISTDIR}/toolkit/<Repo>-git-<YYYYMMDD>.tar.gz, for
# Resources/04_install_toolkit.sh to install inside the chroot.
# Runs as a normal user; writes only under work/distfiles.
#
# Then copy the tarballs into the chroot (as root):
#   doas cp work/distfiles/toolkit/*.tar.gz work/rootdir/Data/Compile/Archives/
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

OUT=${DISTDIR:?}/toolkit
mkdir -p "${OUT}"

for repo in Scripts Compile; do
	src=./GoBotoolkit/${repo}
	[ -d "${src}/.git" ] || { echo "FATAL: ${src} is not a git clone" >&2; exit 1; }
	git -C "${src}" rev-parse -q --verify gobobsd >/dev/null ||
		{ echo "FATAL: ${src} has no gobobsd branch" >&2; exit 1; }
	if [ -n "$(git -C "${src}" status --porcelain --untracked-files=no)" ]; then
		echo "WARNING: ${src} has uncommitted changes; they are NOT included" >&2
	fi
	rev=$(git -C "${src}" rev-parse --short=8 gobobsd)
	# GoboLinux names git snapshots git-<YYYYMMDD>; Compile accepts any Scripts
	# version containing "git". The commit date makes it reproducible; the
	# commit id goes into Resources/GoboBSD-commit inside the package.
	date=$(git -C "${src}" log -1 --format=%cd --date=format:%Y%m%d gobobsd)
	name=${repo}-git-${date}
	# One tarball per repo: drop older ones
	rm -f "${OUT:?}/${repo}"-gobobsd-*.tar.gz "${OUT:?}/${repo}"-git-*.tar.gz
	git -C "${src}" archive --format=tar.gz --prefix="${name}/" \
		--add-virtual-file="${name}/Resources/GoboBSD-commit:$(git -C "${src}" rev-parse gobobsd)
" \
		-o "${OUT}/${name}.tar.gz" gobobsd
	echo "Staged ${OUT}/${name}.tar.gz (gobobsd ${rev})"
done
