#!/bin/sh
#
# Boot a GoboBSD disk image in bhyve (UEFI, serial console on stdio).
#
#   doas sh vm_run.sh <image> [--interactive] [--timeout SECONDS]
#
# Default: unattended. The serial console goes to
# ${WORK}/vm/logs/<image>-<date>.log, bhyve is stopped after the timeout
# (default 300 s), and the BOOTTEST lines are printed (see vm/boottest.sh).
# --interactive: console on this terminal (leave with ~. or power off).
#
# The image must be under ${WORK}/vm. Needs root and vmm.ko (bhyve);
# kldload vmm is left to the user. No host disks or networks are attached:
# one virtio-blk disk (the image file), no NIC.
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

IMG=
interactive=0
tmo=300
while [ $# -gt 0 ]; do
	case "$1" in
		--interactive) interactive=1; shift ;;
		--timeout) tmo=${2:?}; shift 2 ;;
		-*) echo "usage: $0 <image> [--interactive] [--timeout S]" >&2; exit 2 ;;
		*) IMG=$1; shift ;;
	esac
done
[ -n "${IMG}" ] || { echo "usage: $0 <image> [--interactive] [--timeout S]" >&2; exit 2; }
IMG=$(realpath "${IMG}")
case "${IMG}" in "${WORK:?}"/vm/*.img) ;; *) echo "FATAL: ${IMG} is not a .img under ${WORK}/vm" >&2; exit 1 ;; esac
[ "$(id -u)" = 0 ] || { echo "FATAL: bhyve needs root" >&2; exit 1; }
kldstat -q -m vmm || { echo "FATAL: vmm.ko is not loaded (run: doas kldload vmm)" >&2; exit 1; }
FW=/usr/local/share/uefi-firmware/BHYVE_UEFI.fd
[ -f "${FW}" ] || { echo "FATAL: ${FW} missing (pkg edk2-bhyve)" >&2; exit 1; }

VMNAME=gobobsd-test
LOGS=${WORK}/vm/logs
mkdir -p "${LOGS}"
LOG=${LOGS}/$(basename "${IMG}" .img)-$(date +%Y%m%d-%H%M%S).log

bhyvectl --vm="${VMNAME}" --destroy >/dev/null 2>&1 || true
set -- bhyve -c 2 -m 2G -A -H -P -D \
	-s 0:0,hostbridge \
	-s 3:0,virtio-blk,"${IMG}" \
	-s 31:0,lpc \
	-l com1,stdio \
	-l bootrom,"${FW}" \
	"${VMNAME}"
echo "== $*"
rc=0
if [ "${interactive}" = 1 ]; then
	"$@" || rc=$?
else
	echo "   serial log: ${LOG} (timeout ${tmo}s)"
	timeout "${tmo}" "$@" < /dev/null > "${LOG}" 2>&1 || rc=$?
fi
bhyvectl --vm="${VMNAME}" --destroy >/dev/null 2>&1 || true

# bhyve(8): 0 reset, 1 powered off, 2 halted, 3 triple fault, 4 error; 124 = timeout
case "${rc}" in
	0) what="reset" ;; 1) what="powered off" ;; 2) what="halted" ;;
	3) what="triple fault" ;; 4) what="bhyve error" ;; 124) what="TIMEOUT (stopped)" ;;
	*) what="exit ${rc}" ;;
esac
echo "== bhyve: ${what}"
if [ "${interactive}" = 0 ]; then
	if grep -q "BOOTTEST" "${LOG}"; then
		tr -d '\r' < "${LOG}" | grep -aE "BOOTTEST|=== GOBOBSD"
		# multi-user test: getty's prompt and the shutdown after it
		if tr -d '\r' < "${LOG}" | grep -aq "login:"; then echo "== login prompt: yes"; fi
		if tr -d '\r' < "${LOG}" | grep -aqE "Uptime:|The operating system has halted|Powering off"; then echo "== clean shutdown: yes"; fi
	else
		echo "   no BOOTTEST lines; last lines of the log:"
		tr -d '\r' < "${LOG}" | tail -n 25
	fi
	chmod 644 "${LOG}"
fi
