#!/bin/sh
#
# Install the GoboBSD-ported Scripts and Compile, INSIDE the chroot, as root
# (run by run_bootstrap.sh after the bootstrap toolset is built).
#
# Expects in ${archivesDir}: Scripts-git-<YYYYMMDD>.tar.gz and
# Compile-git-<YYYYMMDD>.tar.gz, made on the host by BuildBase/stage_toolkit.sh.
#
# Steps:
#  1. /usr/bin/{bash,python3,real_install} -> the Bootstrap copies (the Gobo
#     tools start with #!/bin/bash, /bin is a link to usr/bin; Scripts'
#     install wrapper calls real_install). Bootstrap's Python also gets a
#     .pth for /usr/lib/python<ver>/site-packages, where SymlinkProgram puts
#     Scripts' Python modules (on GoboLinux Python itself lives in /usr).
#     Login shells get Bootstrap's GNU tools (seq, sed, ...) through an
#     Environment file in /System/Environment; root's shell becomes bash.
#  2. Build Scripts, install it into /Programs/Scripts/<ver>, UpdateSettings
#     (copies Resources/Defaults/Settings into /Programs/Scripts/Settings,
#     e.g. bashrc), SymlinkProgram it.
#  3. Same for Compile.
#
# Safe to run again (rm done_04 first): it reinstalls the same versions.
set -eu
umask 022

export bootstrapScriptsDir=$(pwd)
if [ ! -f "${bootstrapScriptsDir}/04_install_toolkit.sh" ]; then
	echo "Please execute $0 from its directory"
	exit 201
fi
. ./bootstrap_env.inc

# The one tarball for $1 (Scripts/Compile) in archivesDir
toolkit_archive() {
	set -- "${archivesDir}/$1"-git-*.tar.gz
	if [ $# -ne 1 ] || [ ! -f "$1" ]; then
		echo "FATAL: need exactly one ${1##*/} in ${archivesDir} (run stage_toolkit.sh on the host)" >&2
		return 1
	fi
	echo "$1"
}

# Unpack $1 (archive) into sourcesDir afresh; print the source dir
fresh_source() {
	_dir=${sourcesDir}/$(basename "$1" .tar.gz)
	rm -rf "${_dir:?}"
	tar -xf "$1" -C "${sourcesDir}"
	echo "${_dir}"
}

# UpdateSettings --auto merges against the previous version's defaults. This
# script reinstalls the same version name, so those are already the new ones
# and changed defaults (e.g. bashrc) never reach /Programs/<app>/Settings.
# Fix: keep a copy of the defaults installed last time; a live file that
# still matches it (not edited) gets the new default, an edited one is kept.
savedDefaults=/Data/Variable/lib/gobobsd/defaults
sync_settings() {
	_def=/Programs/${1:?}/${2:?}/Resources/Defaults/Settings
	_live=/Programs/$1/Settings
	_saved=${savedDefaults:?}/$1
	[ -d "${_def}" ] || return 0
	mkdir -p "${_live}"
	(cd "${_def}" && find . -type f) | while IFS= read -r _f; do
		_f=${_f#./}
		if [ ! -e "${_live}/${_f}" ]; then
			_act=new
		elif cmp -s "${_def}/${_f}" "${_live}/${_f}"; then
			continue
		elif [ -f "${_saved}/${_f}" ] && cmp -s "${_saved}/${_f}" "${_live}/${_f}"; then
			_act=updated
		else
			echo "kept edited ${_live}/${_f} (new default: ${_def}/${_f})"
			continue
		fi
		mkdir -p "$(dirname "${_live}/${_f}")"
		cp -p "${_def}/${_f}" "${_live}/${_f}"
		echo "${_act}: ${_live}/${_f}"
	done
	rm -rf "${_saved:?}"
	mkdir -p "${savedDefaults}"
	cp -Rp "${_def}" "${_saved}"
}

echo "--- 1. interpreters at standard paths"
# A recipe may have replaced the Bootstrap copy already (Bash: /usr/bin/bash
# -> /Programs/Bash/..., and Bootstrap's bash moved to Bootstrap/<ver>/replaced
# so it no longer shadows it in PATH); then the link stays as it is.
for p in bash python3 real_install; do
	[ -e "/usr/bin/${p}" ] && continue
	[ -x "${bootstrapDest}/bin/${p}" ] || { echo "FATAL: ${bootstrapDest}/bin/${p} missing" >&2; exit 1; }
	if [ ! -e "/usr/bin/${p}" ]; then
		ln -s "../../Programs/Bootstrap/${bootstrapVersion}/bin/${p}" "/usr/bin/${p}"
		echo "linked /usr/bin/${p}"
	fi
done

pyver=$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')
pth=${bootstrapDest}/lib/python${pyver}/site-packages/gobobsd-index.pth
if [ ! -f "${pth}" ]; then
	echo "/usr/lib/python${pyver}/site-packages" > "${pth}"
	echo "wrote ${pth}"
fi

# Aliens (Alien --install PIP3:x / CPAN:x) live in /System/Aliens. On
# GoboLinux the Python and Perl recipes make them visible; here Python and
# Perl are Bootstrap's, so: a .pth that makes the PIP Aliens tree a site dir
# (its own .pth files are read too), and PERL5LIB in the Environment below.
mkdir -p /System/Aliens
aliensPip=/System/Aliens/PIP/${pyver}/lib/python${pyver}/site-packages
echo "import site; site.addsitedir('${aliensPip}')" \
	> "${bootstrapDest}/lib/python${pyver}/site-packages/gobobsd-aliens.pth"

# Gobo way to put a program's settings into every login shell: an
# Environment file, linked into /System/Environment; Scripts' bashrc
# concatenates those into /System/Environment/Cache and sources it.
mkdir -p "${bootstrapDest:?}/Resources"
{
	echo "# GoboBSD bootstrap tools LAST in PATH: recipes (/usr/bin, gnubin dirs)"
	echo "# win; Bootstrap only fills gaps (wget, autotools, libtool, help2man,"
	echo "# sudo) until those are recipes too. (It was first in PATH until"
	echo "# 2026-12-22 and shadowed recipe programs without a gnubin dir, e.g. bash.)"
	# single-quoted format: ${PATH...} stays literal for the login shell
	printf 'export PATH="${PATH:+$PATH:}%s/bin"\n' "${bootstrapDest}"
	echo "# Bootstrap's manual pages (GNU coreutils, make, ...) after the default"
	echo "# path (FreeBSD man: a leading ':' appends to it)."
	printf 'export MANPATH=":%s/share/man"\n' "${bootstrapDest}"
	echo "# CPAN Aliens (same paths as GoboLinux' Perl recipe)"
	c=/System/Aliens/CPAN
	printf 'export PERL5LIB="%s${PERL5LIB:+:$PERL5LIB}"\n' \
		"${c}/.cpan:${c}/lib/perl5:${c}/lib/perl5/site_perl"
} > "${bootstrapDest}/Resources/Environment"
ln -sfn "${bootstrapDest}/Resources/Environment" "/System/Environment/Bootstrap--${bootstrapVersion:?}"
rm -f /System/Environment/Cache

# The superuser uses bash on GoboLinux (and Scripts' bashrc needs it)
grep -qx /bin/bash /etc/shells || echo /bin/bash >> /etc/shells
pw usermod root -s /bin/bash

echo "--- 2. Scripts"
archive=$(toolkit_archive Scripts)
src=$(fresh_source "${archive}")
scriptsVersion=${src##*/Scripts-}
cd "${src}"
# The Python modules read goboTemp, goboSettings, ... from the environment
# (normally set by the login profile, which doesn't exist yet). GoboPath
# exports them; goboPrefix is empty (we are inside the GoboBSD root)
# and must be set, not unset: this script runs with set -u.
export goboPrefix=""
. "${src}/bin/GoboPath"
# 'make all' runs the Python modules, which need Scripts' own bin first in
# PATH; 'make install' uses the bin/install wrapper (-> real_install).
PATH="${src}/bin:${PATH}" make all
PATH="${src}/bin:${PATH}" make install goboPrograms=/Programs VERSION="${scriptsVersion}"
ln -sfn "${scriptsVersion}" /Programs/Scripts/Current
cd "${bootstrapScriptsDir}"

# From here on use the installed Scripts
export PATH="/Programs/Scripts/Current/bin:${PATH}"
hash -r
UpdateSettings --auto Scripts "${scriptsVersion}"
sync_settings Scripts "${scriptsVersion}"
# Scripts' which and install replace the TemporaryTools ones in /usr/bin
# (SymlinkProgram reports them as conflicts and keeps the old links)
for p in which install; do
	case "$(readlink "/usr/bin/${p}" || true)" in
		*/Programs/TemporaryTools/*) rm "/usr/bin/${p}" ;;
	esac
done
SymlinkProgram Scripts "${scriptsVersion}"

echo "--- 3. Compile"
archive=$(toolkit_archive Compile)
src=$(fresh_source "${archive}")
compileVersion=${src##*/Compile-}
cd "${src}"
make install goboPrograms=/Programs VERSION="${compileVersion}"
ln -sfn "${compileVersion}" /Programs/Compile/Current
cd "${bootstrapScriptsDir}"
UpdateSettings --auto Compile "${compileVersion}"
sync_settings Compile "${compileVersion}"
SymlinkProgram Compile "${compileVersion}"
# Once more for Scripts: its tree cleanup step calls Compile's PrepareProgram,
# which did not exist the first time.
SymlinkProgram Scripts "${scriptsVersion}"

echo "Scripts ${scriptsVersion} and Compile ${compileVersion} installed."
echo "Try: Compile --help"
exit 0
