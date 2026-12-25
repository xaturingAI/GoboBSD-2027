#!/bin/sh
#
# Build a bootable GPT disk image of the GoboBSD tree for bhyve, without
# changing the tree: ${WORK}/vm/<name>.img
#
#   - root UFS: every file of ${ROOTDIR} except Compile's build/download dirs,
#     made with makefs from an mtree manifest (hard links stay hard links),
#     plus an overlay with the boot files the tree doesn't have yet:
#     /boot (= System/Kernel/Boot) from ${DESTDIR}/boot (loader, lua,
#     GOBOBSD kernel + modules), vm/loader.conf.boottest as loader.conf and
#     vm/boottest.sh as System/Kernel/Boot/gobobsd-boottest (init_path)
#   - ESP: FAT32 with EFI/BOOT/BOOTX64.efi = loader.efi
#   - mkimg: GPT labels gobobsd-efi and gobobsd-root
# Only files are written (makefs, mkimg); no md devices, no mounts.
#
# Test modes (VM-only files, never written to the tree):
#   m0  vm/boottest.sh as init (init_path), no rc
#   m1  multi-user with FreeBSD rc: vm/loader.conf.vm, vm/fstab.vm,
#       vm/rc.conf.vm (if the tree has no rc.conf), vm/rc.local.boottest
#       (needs add_base_full.sh; /boot then comes from the tree)
#
# Run as root (the tree has root-only files):
#   doas sh make_vm_image.sh [--test m0|m1] [name]   (default name: gobobsd-<mode>)
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

[ "$(id -u)" = 0 ] || { echo "FATAL: run as root (the tree has 0600 files such as master.passwd)" >&2; exit 1; }
MODE=m0
NAME=
while [ $# -gt 0 ]; do
	case "$1" in
		--test) MODE=${2:?}; shift 2 ;;
		-*) echo "usage: $0 [--test m0|m1] [name]" >&2; exit 2 ;;
		*) NAME=$1; shift ;;
	esac
done
case "${MODE}" in m0|m1) ;; *) echo "FATAL: --test must be m0 or m1" >&2; exit 2 ;; esac
NAME=${NAME:-gobobsd-${MODE}}
case "${NAME}" in *[!A-Za-z0-9._-]*|"") echo "FATAL: bad image name '${NAME}'" >&2; exit 2 ;; esac

VM=${WORK:?}/vm
OUT=${VM}/${NAME}.img
TMP=${VM}/${NAME}.build
case "${TMP}" in "${WORK}"/vm/?*) ;; *) echo "FATAL: bad TMP ${TMP}" >&2; exit 1 ;; esac
SRCBOOT=${DESTDIR:?}/boot
[ -f "${SRCBOOT}/loader.efi" ] && [ -f "${SRCBOOT}/kernel/kernel" ] || { echo "FATAL: ${SRCBOOT} has no loader.efi or kernel/kernel" >&2; exit 1; }
[ -f "${DESTDIR}/.gobobsd-sourceversion" ] || echo "NOTE: ${DESTDIR} is not a build_freebsd.sh base (kernel is not GOBOBSD?)"
if mount -p | awk '{ print $2 }' | grep -q "^${ROOTDIR:?}/"; then
	echo "FATAL: something is mounted in ${ROOTDIR}; run exit_chroot.sh first" >&2
	exit 1
fi

echo "== image ${OUT}"
echo "   tree   ${ROOTDIR}"
echo "   boot   ${SRCBOOT} ($(sed -n 's/^level=//p' "${DESTDIR}/.gobobsd-sourceversion" 2>/dev/null))"
mkdir -p "${VM}"
rm -rf -- "${TMP:?}"
mkdir -p "${TMP}/overlay/System/Kernel/Boot" "${TMP}/esp/EFI/BOOT"

# 1. overlay. /boot: from the tree once add_base_full.sh put it there,
# else from ${DESTDIR}/boot (except the old boot blocks the tree has).
KB=${ROOTDIR}/System/Kernel/Boot
if [ -f "${KB}/kernel/kernel" ]; then
	echo "   /boot  from the tree ($(strings "${KB}/kernel/kernel" | grep -m1 '^@(#)FreeBSD' | sed 's/^@(#)//'))"
else
	tar -cf - -C "${SRCBOOT}" --exclude ./boot --exclude ./mbr . | tar -xpf - -C "${TMP}/overlay/System/Kernel/Boot"
fi
[ ! -e "${KB}/loader.conf" ] || { echo "FATAL: the tree has its own /boot/loader.conf; the VM overlay would replace it" >&2; exit 1; }
# VM-only files that the tree must not have already (checked again below)
ovl() {   # ovl <mode> <repo file> <path in the tree>
	mkdir -p "$(dirname "${TMP}/overlay/$3")"
	install -m "$1" "../vm/$2" "${TMP}/overlay/$3"
}
case "${MODE}" in
	m0)
		ovl 444 loader.conf.boottest System/Kernel/Boot/loader.conf
		ovl 555 boottest.sh System/Kernel/Boot/gobobsd-boottest
		;;
	m1)
		[ -f "${ROOTDIR}/System/Settings/rc.d/syslogd" ] || { echo "FATAL: the tree has no FreeBSD rc.d (run add_base_full.sh)" >&2; exit 1; }
		ovl 444 loader.conf.vm System/Kernel/Boot/loader.conf
		ovl 644 fstab.vm System/Settings/fstab
		[ -e "${ROOTDIR}/System/Settings/rc.conf" ] || ovl 644 rc.conf.vm System/Settings/rc.conf
		ovl 755 rc.local.boottest System/Settings/rc.local
		;;
esac

# 2. manifest: tree (minus build dirs) + overlay (files read via contents=)
cat > "${TMP}/exclude" <<'EOF'
./Data/Compile/Sources
./Data/Compile/Archives
./Data/Compile/Archive
./Data/Variable/tmp/*
./dev/*
./Users/root/.cache
EOF
KEYS=type,uname,gname,mode,link,size
(cd "${ROOTDIR}" && mtree -c -n -k "${KEYS}" -X "${TMP}/exclude" -p .) > "${TMP}/tree.spec"
mtree -C -f "${TMP}/tree.spec" > "${TMP}/tree.flat"
(cd "${TMP}/overlay" && mtree -c -n -k "${KEYS}" -p .) > "${TMP}/overlay.spec"
mtree -C -f "${TMP}/overlay.spec" > "${TMP}/overlay.flat"
# Overlay dirs that the tree has (./System, ./System/Kernel, ...) are
# dropped; an overlay file or link over a tree entry is an error.
awk -v ov="${TMP}/overlay" '
	NR == FNR { tree[$1] = 1; next }
	{
		isdir = ($0 ~ / type=dir/)
		if ($1 in tree) {
			if (isdir) next
			print "FATAL: overlay " $1 " would replace a file of the tree" > "/dev/stderr"
			bad = 1; next
		}
		if ($0 ~ / type=file/) print $0 " contents=" ov "/" substr($1, 3)
		else print
	}
	END { exit bad }' "${TMP}/tree.flat" "${TMP}/overlay.flat" > "${TMP}/overlay.add"
cat "${TMP}/tree.flat" "${TMP}/overlay.add" | env -i LC_COLLATE=C sort -u > "${TMP}/manifest"
echo "   manifest: $(wc -l < "${TMP}/tree.flat" | tr -d ' ') tree entries + $(wc -l < "${TMP}/overlay.add" | tr -d ' ') boot entries"

# 3. root UFS (UFS2, soft updates, room to write), ESP, GPT image
(cd "${ROOTDIR}" && makefs -t ffs -o version=2 -o softupdates=1 -b 20% -f 20% "${TMP}/root.ufs" "${TMP}/manifest")
cp "${SRCBOOT}/loader.efi" "${TMP}/esp/EFI/BOOT/BOOTX64.efi"
makefs -t msdos -o fat_type=32 -o sectors_per_cluster=1 -o volume_label=EFISYS -s 33292k "${TMP}/esp.img" "${TMP}/esp"
rm -f "${OUT}"
mkimg -s gpt -f raw -p "efi/gobobsd-efi:=${TMP}/esp.img" -p "freebsd-ufs/gobobsd-root:=${TMP}/root.ufs" -o "${OUT}"
rm -rf -- "${TMP:?}"
echo "== done: ${OUT} ($(du -h "${OUT}" | cut -f1) on disk, $(ls -lh "${OUT}" | awk '{ print $5 }') size)"
echo "   boot it: doas sh $(dirname "$(realpath "$0")")/vm_run.sh ${OUT}"
