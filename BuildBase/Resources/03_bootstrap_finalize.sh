#!/bin/sh
#
# Root-only fixes after bootstrap_build.sh (which runs unprivileged as fibo).
#
# The 2008 version also unpacked a Scripts 2.9.6 binary tarball, patched it,
# and installed Compile with InstallPackage. Those tarballs are gone and that
# Scripts expected the old /System/Links layout; installing current
# Scripts/Compile from git is Phase 2 (see docs/PROGRESS.md and git history).
set -eu
umask 022

export bootstrapScriptsDir=$(pwd)
if [ ! -f "${bootstrapScriptsDir}/03_bootstrap_finalize.sh" ]; then
	echo "Please execute $0 from its directory"
	exit 201
fi

. ./bootstrap_env.inc

# sudo was installed without root (INSTALL_OWNER=)
chown 0:0 "${bootstrapDest}/bin/sudo"
chmod 4111 "${bootstrapDest}/bin/sudo"
chown 0:0 "${bootstrapDest}/etc/sudoers"
chmod 0440 "${bootstrapDest}/etc/sudoers"

# Sources were built as fibo; hand them back to root
chown -R 0:0 "${ROOT}/Data/Compile"

echo "Bootstrap finalized. Scripts/Compile installation: Phase 2 (not ported yet)."
exit 0
