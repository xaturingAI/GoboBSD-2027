#!/bin/sh
#
# Build the bootstrap toolset into /Programs/Bootstrap/<ver> (bootstrapDest).
# Runs INSIDE the chroot as the fibo user (started by 02_bootstrap.sh).
#
# Sources and versions come from sources.list; archives are expected in
# ${archivesDir} (copied there by create_rootdir.sh from work/distfiles/sources,
# where get_resources.sh checked them against sources.sha256).
#
# Each package leaves a marker ${bootstrapDest}/.built/<name>; re-running the
# script skips finished packages. Remove a marker to rebuild one package.
set -eu
umask 022

if [ ! -f "${bootstrapScriptsDir:-}/bootstrap_build.sh" ]; then
	echo "Please execute $0 from its directory (via 02_bootstrap.sh)"
	exit 201
fi
cd "${bootstrapScriptsDir}"
. ./bootstrap_env.inc

LIST=${bootstrapScriptsDir}/sources.list
MARKERS=${bootstrapDest}/.built
JOBS=$(sysctl -n hw.ncpu)

# Base clang; find the bootstrap's own headers/libs and run against them
# without LD_LIBRARY_PATH (rpath).
export CC=cc CXX=c++
export CPPFLAGS="-I${bootstrapDest}/include"
export LDFLAGS="-L${bootstrapDest}/lib -Wl,-rpath,${bootstrapDest}/lib"

echo ---------------------------------------------------
echo "PATH is ${PATH}"
echo "bootstrapDest is ${bootstrapDest}"
echo "USER is ${USER:-?}  jobs: ${JOBS}"
echo ---------------------------------------------------

[ -d "${sourcesDir}" ] || { echo "No sources directory ${sourcesDir}"; exit 201; }
[ -d "${archivesDir}" ] || { echo "No archives directory ${archivesDir}"; exit 201; }
mkdir -p "${MARKERS}"
[ -L "${bootstrapBase}/Current" ] || ln -s "${bootstrapVersion}" "${bootstrapBase}/Current"

archive_of() {
	_a=$(awk -v n="$1" '$1 == n { print $3 }' "${LIST}")
	[ -n "${_a}" ] || { echo "FATAL: '$1' not in ${LIST}" >&2; return 1; }
	echo "${_a##*/}"
}

# Unpack package $1 (if not yet unpacked) and cd into its source dir.
enter_source() {
	_archive=$(archive_of "$1")
	_dir=${_archive%.tar.*}
	[ -f "${archivesDir}/${_archive}" ] || { echo "FATAL: ${archivesDir}/${_archive} missing" >&2; exit 200; }
	if [ ! -d "${sourcesDir}/${_dir}" ]; then
		tar -xf "${archivesDir}/${_archive}" -C "${sourcesDir}"
	fi
	cd "${sourcesDir}/${_dir}"
}

built() { [ -e "${MARKERS}/$1" ]; }
mark_built() { touch "${MARKERS}/$1"; echo "=== $1 done"; }
banner() {
	echo ---------------------------------------------------
	echo "$1"
	echo ---------------------------------------------------
}

# Standard autoconf package: configure, make, make install.
gnu_build() {
	_name=$1; shift
	built "${_name}" && return 0
	banner "${_name}"
	enter_source "${_name}"
	./configure --prefix="${bootstrapDest}" --disable-nls "$@"
	make -j"${JOBS}"
	make install
	mark_built "${_name}"
}

# --- GNU make first, built with its own build.sh, so that every later
#     package builds with GNU make instead of base bmake.
if ! built make; then
	banner make
	enter_source make
	./configure --prefix="${bootstrapDest}" --disable-nls --program-prefix=g
	sh ./build.sh
	./make install
	ln -sf gmake "${bootstrapDest}/bin/make"
	mark_built make
fi
hash -r

gnu_build sed

# --- coreutils with a g prefix; link the plain names, except those where the
#     FreeBSD tool must stay (system info, users, df/du) and install, which
#     Scripts provides as a wrapper (ginstall is kept as real_install).
if ! built coreutils; then
	banner coreutils
	enter_source coreutils
	before=$(ls "${bootstrapDest}/bin")
	./configure --prefix="${bootstrapDest}" --disable-nls --program-prefix=g
	make -j"${JOBS}"
	make install
	after=$(ls "${bootstrapDest}/bin")
	new=$(printf '%s\n' ${after} | grep -vxF "$(printf '%s\n' ${before})" || true)
	for g in ${new}; do
		plain=${g#g}
		case "${plain}" in
			uname|df|du|id|users|groups|who|whoami|sync|su|pinky|chroot|install) continue ;;
		esac
		ln -sf "${g}" "${bootstrapDest}/bin/${plain}"
	done
	[ -e "${bootstrapDest}/bin/ginstall" ] && mv "${bootstrapDest}/bin/ginstall" "${bootstrapDest}/bin/real_install"
	mark_built coreutils
fi
hash -r

gnu_build findutils
gnu_build diffutils

if ! built gawk; then
	gnu_build gawk
	[ -e "${bootstrapDest}/bin/awk" ] || ln -s gawk "${bootstrapDest}/bin/awk"
fi

gnu_build pcre2 --disable-static

# The base has no pkg-config, so hand grep the pcre2 flags.
export PCRE_CFLAGS="-I${bootstrapDest}/include"
export PCRE_LIBS="-L${bootstrapDest}/lib -Wl,-rpath,${bootstrapDest}/lib -lpcre2-8"
gnu_build grep --enable-perl-regexp
unset PCRE_CFLAGS PCRE_LIBS

gnu_build m4

if ! built perl; then
	banner perl
	enter_source perl
	sh Configure -des -Dcc=cc -Dprefix="${bootstrapDest}" -Dinstallusrbinperl=n \
		-Duseshrplib -Dlibpth="/usr/lib ${bootstrapDest}/lib" -Dcf_by=GoboBSD
	make -j"${JOBS}"
	make install
	mark_built perl
fi
hash -r

gnu_build autoconf
gnu_build automake
gnu_build libtool
gnu_build bash --without-bash-malloc
# wget: TLS from the base system's OpenSSL (headers in /usr/include). No
# pkg-config in the base, so give configure the flags directly.
# Must be non-empty: pkg.m4 treats an empty *_CFLAGS as unset.
export OPENSSL_CFLAGS="-I/usr/include" OPENSSL_LIBS="-lssl -lcrypto"
gnu_build wget --with-ssl=openssl --without-libpsl
unset OPENSSL_CFLAGS OPENSSL_LIBS

# sudo: installed unprivileged (INSTALL_OWNER=); 03_bootstrap_finalize.sh
# fixes ownership/setuid as root. State dirs stay inside the Bootstrap
# program, which is temporary. So does sysconfdir: the default /etc is root's
# (install creates /etc/sudoers.d), and 03_bootstrap_finalize.sh expects
# ${bootstrapDest}/etc/sudoers.
if ! built sudo; then
	banner sudo
	enter_source sudo
	./configure --prefix="${bootstrapDest}" --disable-nls \
		--sysconfdir="${bootstrapDest}/etc" \
		--with-runas-default="#0" --without-sendmail --with-env-editor \
		--with-rundir="${bootstrapDest}/var/run/sudo" \
		--with-vardir="${bootstrapDest}/var/db/sudo"
	make -j"${JOBS}"
	make install INSTALL_OWNER=
	mark_built sudo
fi

gnu_build libffi --disable-static

if ! built python; then
	banner python
	enter_source python
	LIBFFI_CFLAGS="-I${bootstrapDest}/include" \
	LIBFFI_LIBS="-L${bootstrapDest}/lib -Wl,-rpath,${bootstrapDest}/lib -lffi" \
	./configure --prefix="${bootstrapDest}" --enable-shared --with-system-ffi \
		--with-openssl=/usr
	make -j"${JOBS}"
	make install
	[ -e "${bootstrapDest}/bin/python" ] || ln -s python3 "${bootstrapDest}/bin/python"
	mark_built python
fi

# help2man (perl): Scripts' "make" generates its man pages with it
gnu_build help2man

echo "Bootstrap toolset complete in ${bootstrapDest}"
exit 0
