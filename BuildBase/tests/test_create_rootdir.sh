#!/bin/sh
#
# Run the whole create_rootdir.sh as a normal user against a test tree and
# check the result. Never touches the real DESTDIR/ROOTDIR:
#   - extracts the needed parts of base.txz into work/test/destdir
#   - runs a copy of create_rootdir.sh with DESTDIR/ROOTDIR pointed at
#     work/test and the root-only `chown -R 0:0` removed
#   - every symlink in the tree must resolve inside it (absolute targets are
#     resolved against the tree, as inside the chroot)
#   - every NEEDED library of every copied ELF file must resolve
#   - key paths (/libexec/ld-elf.so.1, /bin/sh, /usr/bin/cc, ...) must resolve
set -eu

cd "$(dirname "$(realpath "$0")")/.."
. ./create_env.inc

T=${WORK:?}/test
SETS=${DISTDIR:?}/${RELEASE}
[ -f "${SETS}/base.txz" ] || { echo "run ./create_scratch.sh fetch first" >&2; exit 1; }

if [ ! -f "${T}/destdir/.extracted-v6" ]; then
	rm -rf -- "${T:?}/destdir"
	mkdir -p "${T}/destdir"
	tar -xf "${SETS}/base.txz" -C "${T}/destdir" \
		--exclude './usr/lib/debug' --exclude './usr/tests' --exclude './usr/lib32' \
		./bin ./sbin ./lib ./libexec ./usr/bin ./usr/sbin ./usr/lib \
		./usr/libexec ./usr/include ./etc ./boot/boot ./boot/mbr \
		./usr/share/misc ./usr/share/mk ./usr/share/locale/C.UTF-8 ./usr/share/locale/en_US.UTF-8 ./usr/share/certs ./usr/share/man ./usr/libdata/pkgconfig
	touch "${T}/destdir/.extracted-v6"
fi

if [ -e "${T}/rootdir" ]; then
	chmod -R u+w "${T:?}/rootdir"
	rm -rf -- "${T:?}/rootdir"
fi

SCRIPT=$(mktemp ./.test_create_rootdir.XXXXXX)
trap 'rm -f "${SCRIPT}"' EXIT
sed -e "s|^\. \./create_env\.inc\$|. ./create_env.inc; DESTDIR=${T}/destdir; ROOTDIR=${T}/rootdir; BASEDIR=${T}/rootdir/\${BASE}; TOOLDIR=${T}/rootdir/\${TOOL}; SOURCESDIR=${T}/no-sources|" \
	-e '/^chown -R 0:0 /d' create_rootdir.sh > "${SCRIPT}"
grep -q "ROOTDIR=${T}/rootdir" "${SCRIPT}" || { echo "FAIL: could not redirect ROOTDIR" >&2; exit 1; }
if grep -q '^chown -R 0:0' "${SCRIPT}"; then echo "FAIL: chown not removed" >&2; exit 1; fi

sh "${SCRIPT}" > "${T}/create_rootdir.log" 2>&1 || { tail -20 "${T}/create_rootdir.log"; echo FAIL; exit 1; }

R=${T}/rootdir
B=${R}/Programs/FreeBSD/${BSDREL}
TT=${R}/Programs/TemporaryTools/${BSDREL}
fail=0

# Resolve every symlink as the chroot would (python -I: no site/cwd imports).
/usr/local/bin/python3 -I - "${R}" <<'PYEOF' || fail=1
import os, sys
root = sys.argv[1]
def resolve(path, depth=0):
    # path is absolute inside the tree; returns real host path or None
    if depth > 40:
        return None
    cur = root
    parts = [p for p in path.split('/') if p]
    for i, p in enumerate(parts):
        if p == '.':
            continue
        if p == '..':
            if cur != root:
                cur = os.path.dirname(cur)
            continue
        nxt = os.path.join(cur, p)
        if os.path.islink(nxt):
            t = os.readlink(nxt)
            inner = t if t.startswith('/') else os.path.join('/' + os.path.relpath(cur, root), t)
            r = resolve(inner, depth + 1)
            if r is None:
                return None
            cur = r
        elif os.path.lexists(nxt):
            cur = nxt
        else:
            return None
    return cur
bad = 0
for d, dirs, files in os.walk(root):
    for n in dirs + files:
        full = os.path.join(d, n)
        if os.path.islink(full):
            inner = '/' + os.path.relpath(full, root)
            if resolve(inner) is None:
                print("DANGLING:", inner, "->", os.readlink(full))
                bad += 1
for p in ["/libexec/ld-elf.so.1", "/bin/sh", "/usr/bin/cc", "/usr/bin/make", "/usr/bin/vi", "/usr/bin/man", "/usr/bin/mandoc", "/usr/bin/apropos", "/usr/bin/locale",
          "/usr/lib/libc.so.7", "/usr/lib/libc.so", "/usr/lib/crt1.o", "/usr/include/stdio.h",
          "/usr/include/c++/v1/vector", "/usr/lib/clang", "/usr/share/misc/termcap.db",
          "/usr/share/mk/sys.mk", "/usr/share/locale/C.UTF-8/LC_CTYPE", "/usr/share/man/man1/ls.1.gz", "/usr/share/man/man2/open.2.gz", "/etc/login.conf.db", "/etc/ssl/cert.pem", "/etc/ssl/certs", "/usr/share/certs/trusted", "/etc/pam.d/su", "/etc/master.passwd", "/var/tmp/vi.recover",
          "/tmp", "/boot/boot", "/usr/src", "/sbin/pw", "/usr/sbin/pw",
          "/usr/bin/tput", "/usr/bin/infocmp", "/usr/bin/captoinfo", "/usr/bin/reset", "/usr/bin/clear", "/usr/bin/less", "/usr/bin/lesskey",
          "/usr/lib/libformw.so.6", "/usr/lib/libmenuw.so", "/usr/lib/libpanelw.so", "/usr/lib/libncurses.so", "/usr/lib/libtinfo.so", "/usr/lib/libform.so", "/usr/lib/libtermcap.so", "/usr/lib/librt.so", "/usr/lib/libkvm.so", "/usr/lib/libprocstat.so", "/usr/lib/libdevstat.so", "/usr/lib/libmemstat.so", "/usr/lib/libmemstat.so.3"]:
    if resolve(p) is None:
        print("MISSING:", p)
        bad += 1
for p in ["/dev", "/proc", "/Data/Compile/Archives", "/System/Tasks", "/System/Aliens", "/Mount"]:
    if not os.path.isdir(os.path.join(root, p.lstrip('/'))) or os.path.islink(os.path.join(root, p.lstrip('/'))):
        print("NOT A REAL DIR:", p)
        bad += 1
sys.exit(1 if bad else 0)
PYEOF

for f in $(find "${B}/bin" "${B}/lib" "${B}/libexec" "${TT}/bin" "${TT}/lib" -type f); do
	for n in $(readelf -d "$f" 2>/dev/null | awk '/\(NEEDED\)/ { gsub(/[][]/, "", $NF); print $NF }'); do
		if [ ! -e "${B}/lib/${n}" ] && [ ! -e "${TT}/lib/${n}" ]; then
			echo "UNRESOLVED: ${f} needs ${n}"
			fail=1
		fi
	done
done

# less and the archivers are permanent base tools now, not TemporaryTools
for n in bin/less bin/tar bin/bsdtar bin/gzip bin/xz bin/zstd bin/bzip2 bin/unzip bin/bsdunzip lib/libarchive.so.7 lib/liblzma.so.5; do
	case "$(readlink "${R}/usr/${n}")" in
		*/Programs/FreeBSD/*) ;;
		*) echo "usr/${n} -> $(readlink "${R}/usr/${n}"), expected Programs/FreeBSD"; fail=1 ;;
	esac
done

# base .pc files: usr/lib/pkgconfig is a real index dir with links to them
if [ -L "${R}/usr/lib/pkgconfig" ] || [ ! -d "${R}/usr/lib/pkgconfig" ]; then
	echo "usr/lib/pkgconfig is not a real dir"; fail=1
fi
for p in zlib openssl libssl libcrypto ncursesw liblzma bzip2; do
	case "$(readlink "${R}/usr/lib/pkgconfig/${p}.pc")" in
		*/Programs/FreeBSD/*/lib/pkgconfig/${p}.pc) [ -f "${R}/usr/lib/pkgconfig/${p}.pc" ] || { echo "usr/lib/pkgconfig/${p}.pc dangles"; fail=1; } ;;
		*) echo "usr/lib/pkgconfig/${p}.pc missing or not a base link"; fail=1 ;;
	esac
done
[ ! -e "${R}/usr/lib/pkgconfig/krb5.pc" ] || { echo "krb5.pc should not be in the tree"; fail=1; }

rd=$(LD_LIBRARY_PATH="${B}/lib" "${B}/bin/clang" -print-resource-dir)
[ "${rd}" = "${B}/lib/clang/${rd##*/}" ] || { echo "clang resource dir is ${rd}"; fail=1; }

echo "base bin: $(ls "${B}/bin" | wc -l)  base lib: $(ls "${B}/lib" | wc -l)  tool bin: $(ls "${TT}/bin" | wc -l)  tool lib: $(ls "${TT}/lib" | wc -l)  /usr/bin links: $(ls "${R}/usr/bin" | wc -l)"
[ "${fail}" = 0 ] && echo "PASS" || { echo "FAIL"; exit 1; }
