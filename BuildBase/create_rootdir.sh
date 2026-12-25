#!/bin/sh
#
# Build the GoboBSD tree in ${ROOTDIR} from the FreeBSD base in ${DESTDIR}.
#
# Layout follows current GoboLinux (Scripts bin/GoboPath, Compile.conf):
#   /Programs /Users /System/{Settings,Tasks,Environment,Aliens,Kernel/Boot}
#   /Data/{Compile,Variable} /Mount, and /usr/{bin,lib,include,share} as the
#   symlink index. Legacy paths (/bin /lib /etc /var /tmp /boot ...) are links.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

umask 022

if [ -e "${ROOTDIR:?}" ]; then
	echo "REFUSING: ${ROOTDIR:?} already exists." >&2
	echo "Snapshot/rollback tank/gobobsd-work, or run ./exit_chroot.sh and ./remove_rootdir.sh first." >&2
	exit 1
fi

mkdir ${ROOTDIR:?}
for d in \
  Programs Users Users/root Mount Mount/CD-ROM Mount/Media \
  Data Data/Compile Data/Compile/Archives Data/Compile/Sources Data/Compile/Recipes \
  Data/Variable Data/Variable/backups Data/Variable/crash Data/Variable/db \
  Data/Variable/db/entropy Data/Variable/empty Data/Variable/lib Data/Variable/log \
  Data/Variable/mail Data/Variable/run Data/Variable/spool Data/Variable/tmp \
  System System/Settings System/Tasks System/Environment System/Aliens System/Kernel System/Kernel/Boot \
  usr usr/bin usr/lib usr/include usr/share usr/share/man usr/share/mk usr/share/misc \
  dev proc
do
  mkdir ${ROOTDIR:?}/${d}
done
for n in 1 2 3 4 5 6 7 8 9; do
  mkdir ${ROOTDIR:?}/usr/share/man/man${n}
done

chmod 555 ${ROOTDIR:?}/Data/Variable/empty
chmod 1777 ${ROOTDIR:?}/Data/Variable/tmp
# nvi keeps recovery files in /var/tmp/vi.recover
mkdir ${ROOTDIR:?}/Data/Variable/tmp/vi.recover
chmod 1777 ${ROOTDIR:?}/Data/Variable/tmp/vi.recover

# Legacy paths. All relative, so they never point into the host from outside
# the chroot. /libexec must resolve for the run-time linker /libexec/ld-elf.so.1.
ln -s usr/bin ${ROOTDIR:?}/bin
ln -s usr/bin ${ROOTDIR:?}/sbin
ln -s usr/lib ${ROOTDIR:?}/lib
ln -s usr/lib ${ROOTDIR:?}/libexec
ln -s bin ${ROOTDIR:?}/usr/sbin
ln -s lib ${ROOTDIR:?}/usr/libexec
ln -s . ${ROOTDIR:?}/usr/local
ln -s . ${ROOTDIR:?}/usr/X11R6
ln -s share/man ${ROOTDIR:?}/usr/man
ln -s ../Data/Compile/Sources ${ROOTDIR:?}/usr/src
ln -s System/Kernel/Boot ${ROOTDIR:?}/boot
ln -s System/Settings ${ROOTDIR:?}/etc
ln -s Data/Variable ${ROOTDIR:?}/var
ln -s Data/Variable/tmp ${ROOTDIR:?}/tmp

mkdir ${BASEDIR:?}
mkdir ${BASEDIR:?}/${BSDREL}
ln -s ${BSDREL} ${BASEDIR:?}/Current
mkdir ${BASEDIR:?}/Settings
mkdir ${BASEDIR:?}/${BSDREL}/bin
mkdir ${BASEDIR:?}/${BSDREL}/lib
mkdir ${BASEDIR:?}/${BSDREL}/libexec
mkdir ${BASEDIR:?}/${BSDREL}/Shared
mkdir ${BASEDIR:?}/${BSDREL}/Shared/misc
mkdir ${BASEDIR:?}/${BSDREL}/Shared/mk
mkdir ${BASEDIR:?}/${BSDREL}/Resources
mkdir ${BASEDIR:?}/${BSDREL}/Resources/Defaults
mkdir ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings
mkdir ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/skel
mkdir ${TOOLDIR:?}
mkdir ${TOOLDIR:?}/${BSDREL}
ln -s ${BSDREL} ${TOOLDIR:?}/Current
mkdir ${TOOLDIR:?}/${BSDREL}/bin
mkdir ${TOOLDIR:?}/${BSDREL}/lib
mkdir ${TOOLDIR:?}/${BSDREL}/Shared
mkdir ${TOOLDIR:?}/${BSDREL}/Shared/misc

chown -R 0:0 ${ROOTDIR:?}

BASEBIN=${BASEDIR:?}/${BSDREL}/bin
BASELIB=${BASEDIR:?}/${BSDREL}/lib
TOOLBIN=${TOOLDIR:?}/${BSDREL}/bin
TOOLLIB=${TOOLDIR:?}/${BSDREL}/lib

# NOTE: the helpers below print lists and are used as VAR=$(helper ...).
# Always assign first and use the variable afterwards: a failure inside
# $(...) only aborts the script (set -e) in a plain assignment, not inside a
# pipeline or a command's arguments.

# Expand the glob patterns $2... inside directory $1 and print the matching
# names. Fails if a pattern matches nothing, so a list that is stale for this
# release fails loudly instead of silently producing a broken tree.
expand_in() {
  _dir=$1; shift
  _all=""
  for _pat in "$@"; do
    _hits=$(cd "${_dir}" && for _m in ${_pat}; do if [ -e "${_m}" ] || [ -L "${_m}" ]; then echo "${_m}"; fi; done)
    if [ -z "${_hits}" ]; then
      echo "FATAL: '${_pat}' matches nothing in ${_dir}" >&2
      return 1
    fi
    _all="${_all} ${_hits}"
  done
  echo ${_all}
}

# Print the names $2... plus, for each that is a symlink in directory $1 to a
# file in that same directory (libdl.so -> libdl.so.1), the link target.
with_link_targets() {
  _dir=$1; shift
  for _n in "$@"; do
    echo "${_n}"
    if [ -L "${_dir}/${_n}" ]; then
      _t=$(readlink "${_dir}/${_n}")
      case "${_t}" in */*) ;; *) echo "${_t}" ;; esac
    fi
  done
}

# Print the unique words of $@, one per line.
uniq_words() {
  printf '%s\n' "$@" | sort -u
}

# Print the names from $2... that do NOT exist in directory $1.
not_in() {
  _dir=$1; shift
  for _n in "$@"; do
    if [ -e "${_dir}/${_n}" ] || [ -L "${_dir}/${_n}" ]; then
      echo "note: ${_n} already in ${_dir}, skipping" >&2
    else
      echo "${_n}"
    fi
  done
}

# Print the sonames from ${DESTDIR}/usr/lib that the ELF files $@ need,
# directly or indirectly. Everything in ${DESTDIR}/lib is copied anyway.
usrlib_closure() {
  _todo="$*"
  _seen=" "
  while [ -n "${_todo}" ]; do
    _next=""
    for _f in ${_todo}; do
      for _n in $(readelf -d "${_f}" 2>/dev/null | awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }'); do
        case "${_seen}" in *" ${_n} "*) continue ;; esac
        _seen="${_seen}${_n} "
        if [ -e "${DESTDIR:?}/lib/${_n}" ]; then
          _next="${_next} ${DESTDIR}/lib/${_n}"
        elif [ -e "${DESTDIR:?}/usr/lib/${_n}" ]; then
          _next="${_next} ${DESTDIR}/usr/lib/${_n}"
          echo "${_n}"
        else
          echo "FATAL: ${_f} needs ${_n}, not found in ${DESTDIR}/lib or /usr/lib" >&2
          return 1
        fi
      done
    done
    _todo=${_next}
  done
}

# Run-time linker (/libexec/ld-elf.so.1 inside the tree via the /usr/lib index)
DYNLINKER=$(expand_in ${DESTDIR:?}/libexec 'ld-elf*.so.*')
tar -cf - -C ${DESTDIR:?}/libexec ${DYNLINKER} \
  | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/libexec

# All system headers, including libc++ (include/c++/v1)
tar -cf - -C ${DESTDIR:?}/usr include/ | tar -xpf - -C ${BASEDIR:?}/${BSDREL}

# Toolchain: clang/lld/llvm binutils. Most names are hardlinks to one binary
# that picks its behaviour from argv[0]; they stay hardlinks within one tar stream.
BUILDPROGS="cc c++ cpp CC c89 c99 clang clang++ clang-cpp ld ld.lld
  ar ranlib nm size strip objcopy objdump readelf addr2line strings
  llvm-ar llvm-ranlib llvm-nm llvm-size llvm-strip llvm-objcopy llvm-objdump
  llvm-readelf llvm-addr2line llvm-strings"
# Link-time files: crt*.o, libc.so/libc++.so linker scripts, compiler runtime
# (libgcc.a -> libcompiler_rt.a), and dev symlinks for common libraries.
# There is no pkg-config in the base, so bootstrap_build.sh passes the
# OpenSSL/libffi flags by hand; the .so dev links still have to exist.
BUILDLIBS='*.o libc.so libc.a libc_nonshared.a libc++.so libc++.a libcxxrt.so libcxxrt.a
  libgcc.a libgcc_eh.a libgcc_s.so libcompiler_rt.a libssp.so libssp_nonshared.a
  libm.so libm.a libthr.so libthr.a libpthread.so libpthread.a libcrypt.so libdl.so
  libz.so libexecinfo.so libutil.so libelf.so libmd.so
  libncursesw.so libtinfow.so libssl.so libcrypto.so libbz2.so liblzma.so libedit.so
  libformw.so libmenuw.so libpanelw.so
  libncurses.so libtinfo.so libform.so libmenu.so libpanel.so
  libtermcap.so libtermcapw.so libtermlib.so libtermlibw.so
  librt.so libkvm.so libprocstat.so libdevstat.so libmemstat.so'
# (ncurses lines: base ncurses is the system ncurses, no NCurses recipe;
# configure scripts look for -lncurses/-ltinfo/-lform... by these names.
# Last line: Rust's FreeBSD std links -lrt -lkvm -lprocstat -ldevstat -lmemstat.)

# User management (su needs PAM modules from usr/lib and etc/pam.d)
USERMANAGEMENTBINPROGS="cap_mkdb users w whoami id who su groups"

# Editors: nvi (vi/ex/view) and ee. They use termcap.db from Shared/misc.
EDITORPROGS="vi ex view nvi nex nview ee edit ree"
USERMANAGEMENTSBINPROGS="pw pwd_mkdb"

# Manual pages: FreeBSD's man (sh script; manpath is the same file) renders
# with mandoc (apropos/whatis/makewhatis are hardlinks to it) and asks
# locale for the charset. git help, Scripts and recipes rely on man.
MANPROGS="man manpath mandoc apropos whatis makewhatis locale"
USERMANAGEMENTLIBS='libpam.so* pam_*.so* libbsm.so*'

# Terminal tools from base ncurses (tic = captoinfo = infotocap, tset =
# reset, hardlinks) and base less (less = more; version is current upstream,
# so no Less recipe).
TERMPROGS="tput tic captoinfo infotocap infocmp clear tset reset toe tabs
  less more lesskey lessecho"

# Archivers: GoboBSD keeps FreeBSD's (user decision 2026-12-22): bsdtar
# (libarchive, every format; tar -> bsdtar; unzip -> bsdunzip for LuaRocks), gzip, bzip2, xz, zstd and their
# hardlinked aliases. Compile unpacks with them. A GNU Tar recipe (gtar +
# gnubin) can come later if a recipe needs GNU-only options.
ARCHIVEPROGS="bsdtar tar gzip gunzip gzcat zcat bzip2 bunzip2 bzcat
  xz unxz xzcat lzma unlzma lzcat zstd unzstd zstdcat bsdunzip unzip"

# Basic tools. BSD make is installed as bmake with make -> bmake, so the
# bootstrap's GNU make can take over the 'make' name later.
# cpio: Scripts' "make install" copies with cpio --pass-through.
TOOLBINPROGS="ipcs ipcrm uname bmake ldd uptime bsdcpio cpio"
TOOLSBINPROGS=""

# Useful (temporary) tools, replaced by GNU versions during the bootstrap.
# configure scripts need head/tail/basename/... before coreutils is built.
TMPTOOLBINPROGS="false true
  patch find sort wc uniq install printf tr awk touch sed byacc yacc lex flex m4
  grep egrep fgrep cmp diff file
  head tail basename dirname env cut xargs mktemp stat readlink tee od hd hexdump
  join comm paste which getconf fetch"
TMPTOOLSBINPROGS="chown"

# Base: /bin, /sbin and the selected usr/bin, usr/sbin programs
tar -cf - -C ${DESTDIR:?}/usr/bin \
  ${BUILDPROGS} \
  ${USERMANAGEMENTBINPROGS} \
  ${EDITORPROGS} \
  ${MANPROGS} \
  ${TERMPROGS} \
  ${ARCHIVEPROGS} \
  ${TOOLBINPROGS} \
  -C ${DESTDIR:?}/usr/sbin \
  ${USERMANAGEMENTSBINPROGS} \
  ${TOOLSBINPROGS} \
  -C ${DESTDIR:?}/bin . \
  -C ${DESTDIR:?}/sbin . \
  | tar -xpf - -C ${BASEBIN}
ln -s bmake ${BASEBIN}/make

# /sbin/nologin is a link to ../usr/sbin/nologin, which would dangle in the
# flat bin dir: replace it with the real program.
rm ${BASEBIN}/nologin
tar -cf - -C ${DESTDIR:?}/usr/sbin nologin | tar -xpf - -C ${BASEBIN}

# TemporaryTools: whatever the base does not already provide
# (a name in both would make dirlink fail on the duplicate symlink)
TMPBIN=$(not_in ${BASEBIN} ${TMPTOOLBINPROGS})
TMPSBIN=$(not_in ${BASEBIN} ${TMPTOOLSBINPROGS})
tar -cf - -C ${DESTDIR:?}/usr/bin ${TMPBIN} \
  -C ${DESTDIR:?}/usr/sbin ${TMPSBIN} \
  | tar -xpf - -C ${TOOLBIN}

# Base libraries: all of /lib, the build/user-management lists, everything
# from usr/lib that those and the base programs need at run time, and clang's resource dir
# (headers + runtime, found relative to the clang binary as ../lib/clang/<ver>).
BASEFILES=$(find ${BASEBIN} -type f)
LISTED=$(expand_in ${DESTDIR:?}/usr/lib ${BUILDLIBS} ${USERMANAGEMENTLIBS})
LISTED=$(with_link_targets ${DESTDIR:?}/usr/lib ${LISTED})
# Closure over the programs, all of /lib and the listed usr/lib files
# (e.g. PAM modules need libkrb5/libypclnt, /lib/libdtrace needs libproc).
LISTEDFILES=$(for _n in ${LISTED}; do echo ${DESTDIR:?}/usr/lib/${_n}; done)
LIBFILES=$(find ${DESTDIR:?}/lib -type f)
NEEDED=$(usrlib_closure ${BASEFILES} ${LIBFILES} ${LISTEDFILES})
BASEUSRLIBS=$(uniq_words ${LISTED} ${NEEDED})
tar -cf - -C ${DESTDIR:?}/usr/lib ${BASEUSRLIBS} clang \
  -C ${DESTDIR:?}/lib . \
  | tar -xpf - -C ${BASELIB}

# TemporaryTools libraries: what the temporary programs need beyond the base
TOOLFILES=$(find ${TOOLBIN} -type f)
TMPLIBS=$(usrlib_closure ${TOOLFILES})
TMPLIBS=$(not_in ${BASELIB} ${TMPLIBS})
if [ -n "${TMPLIBS}" ]; then
  tar -cf - -C ${DESTDIR:?}/usr/lib ${TMPLIBS} | tar -xpf - -C ${TOOLLIB}
fi

# usr/lib dev links point at ../../lib/<name>. lib and usr/lib are merged in
# the Gobo layout, so make such links point at the file in the same directory.
for _d in ${BASELIB} ${TOOLLIB}; do
  for _l in $(find ${_d} -maxdepth 1 -type l); do
    _t=$(readlink ${_l})
    case "${_t}" in
      */*)
        if [ -e "${_d}/${_t##*/}" ]; then
          ln -sf "${_t##*/}" ${_l}
        fi
        ;;
    esac
  done
done
# Any dangling link left in bin/lib is a bug in the lists above.
_dangling=$(find ${BASEBIN} ${BASELIB} ${TOOLBIN} ${TOOLLIB} -type l ! -exec test -e {} \; -print)
if [ -n "${_dangling}" ]; then
  echo "FATAL: dangling symlinks:" >&2
  echo "${_dangling}" >&2
  exit 1
fi

cat > ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/shells << "EOF"
/bin/sh
/bin/bash
/bin/zsh
/bin/csh
/bin/tcsh
/bin/ksh
/bin/rc
/bin/es
/bin/tclsh
/bin/ash
/bin/sash
EOF

cat > ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/skel/.bash_profile << "EOF"
#!/bin/bash
# When bash is a login shell, this file (.bash_profile) gets sourced.
# When it is not a login shell, .bashrc gets sourced instead.
# To ensure a consistent behavior in all interactive shell instances,
# all this file does is to call .bashrc (which is the file that is executed
# for non-login bash instances).

. ~/.bashrc

# Do not add commands here unless you want them loaded only in login shells
# (ie, those invoked by gettys, not X terminals).
EOF

cat > ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/skel/.bashrc << "EOF"
#!/bin/bash

. /System/Settings/bashrc

export PATH=$PATH:.
EOF

cat > ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/skel/.zshrc << "EOF"

alias pico="nano -p"
alias rm="rm -i"
alias cp="cp -i"

prompt lode cyan
EOF

cat > ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings/skel/.toprc << "EOF"
RCfile for "top with windows"           # shameless braggin'
Id:a, Mode_altscr=0, Mode_irixps=1, Delay_time=3.000, Curwin=0
Def	fieldscur=AEHIOQTWKNMbcdfgjplrsuvyzX
	winflags=65337, sortindx=10, maxtasks=0
	summclr=6, msgsclr=6, headclr=2, taskclr=6
Job	fieldscur=ABcefgjlrstuvyzMKNHIWOPQDX
	winflags=64824, sortindx=0, maxtasks=0
	summclr=2, msgsclr=2, headclr=2, taskclr=2
Mem	fieldscur=ANOPQRSTUVbcdefgjlmyzWHIKX
	winflags=64824, sortindx=13, maxtasks=0
	summclr=5, msgsclr=5, headclr=4, taskclr=5
Usr	fieldscur=ABDECGfhijlopqrstuvyzMKNWX
	winflags=64824, sortindx=4, maxtasks=0
	summclr=3, msgsclr=3, headclr=1, taskclr=3
EOF

# CA certificates (wget, git, Python's ssl use OpenSSL's /etc/ssl: cert.pem
# and the certs/ hash dir). A FreeBSD setting, so it lives in Settings.
tar -cf - -C ${DESTDIR:?}/etc ssl | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings

# Copy default settings
tar -cf - -C ${BASEDIR:?}/${BSDREL}/Resources/Defaults/Settings . | \
  tar -xpf - -C ${BASEDIR:?}/Settings

# Copy skeleton directory to superuser's homedir
tar -cf - -C ${BASEDIR:?}/Settings/skel . | tar -xpf - -C ${ROOTDIR:?}/Users/root

dirlink()
{
  local fromdir;
  local todir;
  local f;
  
  fromdir="$1";
  todir="$2";

  if [ "x${fromdir}" = "x" ]; then
    return 1
  fi

  if [ "x${todir}" = "x" ]; then
    return 1
  fi

  # Relative targets (usr/bin -> ../../Programs/...): links created from
  # the host must never point at host paths like /Programs.
  local up
  up=$(echo "${todir}" | sed 's|[^/][^/]*|..|g')

  echo Linking ${fromdir} to ${todir}
  for f in ${ROOTDIR:?}/${fromdir}/*; do
    ln -s ${up}/${fromdir}/$(basename $f) ${ROOTDIR:?}/${todir}
  done
}

dirlink ${BASE}/${BSDREL}/bin usr/bin
dirlink ${TOOL}/${BSDREL}/bin usr/bin

dirlink ${BASE}/${BSDREL}/lib usr/lib
dirlink ${TOOL}/${BSDREL}/lib usr/lib
dirlink ${BASE}/${BSDREL}/libexec usr/lib

dirlink ${BASE}/${BSDREL}/include usr/include

dirlink ${BASE}/Settings System/Settings

# pkg-config files of base libraries that are in the tree (base keeps them in
# usr/libdata/pkgconfig). Made after the usr/lib links above, so
# usr/lib/pkgconfig is a real index dir (recipes link their .pc files into
# it), not a link to the base's dir. Same list as add_base_tools.sh; krb5,
# libmagic and libusb are left out (headers in the tree, libraries not).
PCS="zlib openssl libssl libcrypto bzip2 liblzma
  ncurses ncursesw tinfo tinfow form formw menu menuw panel panelw"
mkdir -p ${BASEDIR:?}/${BSDREL}/lib/pkgconfig ${ROOTDIR:?}/usr/lib/pkgconfig
for p in ${PCS}; do
  pc=${DESTDIR:?}/usr/libdata/pkgconfig/${p}.pc
  [ -f "${pc}" ] || { echo "FATAL: ${pc} missing" >&2; exit 1; }
  for l in $(sed -n 's/^Libs:\(.*\)/\1/p' "${pc}" | tr ' ' '\n' | sed -n 's/^-l//p'); do
    [ -e "${ROOTDIR:?}/usr/lib/lib${l}.so" ] || { echo "FATAL: ${p}.pc needs usr/lib/lib${l}.so" >&2; exit 1; }
  done
  cp -p "${pc}" ${BASEDIR:?}/${BSDREL}/lib/pkgconfig/
done
dirlink ${BASE}/${BSDREL}/lib/pkgconfig usr/lib/pkgconfig

tar -cf - -C ${DESTDIR:?}/boot ./boot ./mbr | tar -xpf - -C ${ROOTDIR:?}/boot/

# Add termcap for Ncurses and magic files for file

MISCFILES='termcap termcap.db'
MISCFILES=$(cd ${DESTDIR:?}/usr/share/misc; echo ${MISCFILES})
tar -cf - -C ${DESTDIR:?}/usr/share/misc ${MISCFILES} | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Shared/misc

MISCFILES='magic*'
MISCFILES=$(cd ${DESTDIR:?}/usr/share/misc; echo ${MISCFILES})
tar -cf - -C ${DESTDIR:?}/usr/share/misc ${MISCFILES} | tar -xpf - -C ${TOOLDIR:?}/${BSDREL}/Shared/misc

# Add system include files for freebsd make to work
tar -cf - -C ${DESTDIR:?}/usr/share/mk . | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Shared/mk

# Shared/mk links
dirlink ${BASE}/${BSDREL}/Shared/mk usr/share/mk

# Shared/misc links
dirlink ${BASE}/${BSDREL}/Shared/misc usr/share/misc
dirlink ${TOOL}/${BSDREL}/Shared/misc usr/share/misc

# Locales: su -l sets LANG=C.UTF-8 (login.conf); without the data perl, tar
# and others warn "Setting locale failed". Only the UTF-8 C and en_US ones.
mkdir -p ${BASEDIR:?}/${BSDREL}/Shared/locale ${ROOTDIR:?}/usr/share/locale
tar -cf - -C ${DESTDIR:?}/usr/share/locale C.UTF-8 en_US.UTF-8 | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Shared/locale
dirlink ${BASE}/${BSDREL}/Shared/locale usr/share/locale

# Manual pages of the base (man ls, man 2 open, ...), one link per page
# like SymlinkProgram. add_base_manpages.sh does the same for existing trees
# (not called from here: it would read the real create_env.inc paths).
mkdir -p ${BASEDIR:?}/${BSDREL}/Shared/man
MANSECTIONS=$(cd ${DESTDIR:?}/usr/share/man && ls -d man[0-9]*)
tar -cf - -C ${DESTDIR:?}/usr/share/man ${MANSECTIONS} | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Shared/man
for _s in ${MANSECTIONS}; do
  mkdir -p ${ROOTDIR:?}/usr/share/man/${_s}
  dirlink ${BASE}/${BSDREL}/Shared/man/${_s} usr/share/man/${_s} > /dev/null
done

# Trust store that certctl(8) rebuilds /etc/ssl/certs from
mkdir -p ${BASEDIR:?}/${BSDREL}/Shared/certs ${ROOTDIR:?}/usr/share/certs
tar -cf - -C ${DESTDIR:?}/usr/share/certs . | tar -xpf - -C ${BASEDIR:?}/${BSDREL}/Shared/certs
dirlink ${BASE}/${BSDREL}/Shared/certs usr/share/certs

# Add system's default user/group files
tar -cf - -C ${DESTDIR:?}/etc ./master.passwd ./passwd ./group ./spwd.db ./pwd.db ./login.conf ./login.conf.db ./pam.d | tar -xpf - -C ${ROOTDIR:?}/etc

# Need to add this symlink temporarily, until superuser has changed the homedirectory
ln -s Users/root ${ROOTDIR:?}/root

# Copy /etc/resolv.conf from main system
cp /etc/resolv.conf ${ROOTDIR:?}/etc

cat > ${ROOTDIR:?}/etc/rc << "EOFRC"
#!/bin/sh -v
VERSION="0.1r1"
trap : 2
trap "echo 'Boot Interrupted'" 3
export PATH=/bin
export TERM=xterm
#mdmfs -s 512k md /Data/Variable
#mkdir /Data/Variable/db/freebsd-update
#mkdir /Data/Variable/db/ipf
#mkdir /Data/Variable/db/pkg
#mkdir /Data/Variable/db/ports
#mkdir /Data/Variable/db/portsnap
mount -o rw /dev/md0 /

/bin/sh
halt
EOFRC

echo "014.01" > ${ROOTDIR:?}/System/Settings/GoboLinuxVersion

mkdir ${ROOTDIR:?}/Users/root/bootstrap
tar -cf - -C ./Resources . | tar -xpf - -C ${ROOTDIR:?}/Users/root/bootstrap
chmod u+x ${ROOTDIR:?}/Users/root/bootstrap/run_bootstrap.sh

# Bootstrap sources are fetched separately by ./get_resources.sh (as a normal
# user, before running this script as root).
if [ -d "${SOURCESDIR:?}" ]; then
  tar -cf - -C "${SOURCESDIR:?}" . | tar -xpf - -C ${ROOTDIR:?}/Data/Compile/Archives
else
  echo "WARNING: ${SOURCESDIR} missing; run ./get_resources.sh and copy the sources into Data/Compile/Archives" >&2
fi

exit 0
