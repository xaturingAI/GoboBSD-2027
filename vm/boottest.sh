#!/bin/sh
#
# GoboBSD boot test (milestone M0). The VM image's loader.conf sets
#   init_path="/System/Kernel/Boot/gobobsd-boottest"
# so the kernel runs this script as PID 1 instead of /sbin/init: no rc, no
# login. It checks that the GoboBSD tree works as a root filesystem (the
# /usr index, /Programs, the interpreters, the compiler), prints one line
# per check to the serial console and powers the VM off.
# bhyve's serial log is read by BuildBase/vm_run.sh.

PATH=/usr/bin:/bin
export PATH
exec </dev/console >/dev/console 2>&1

fails=0
check() {
	_name=$1; shift
	if _out=$("$@" 2>&1); then
		echo "BOOTTEST ok   ${_name}: $(echo "${_out}" | head -n 1)"
	else
		echo "BOOTTEST FAIL ${_name}: $(echo "${_out}" | head -n 3 | tr '\n' ' ')"
		fails=$((fails + 1))
	fi
}

echo "=== GOBOBSD BOOTTEST BEGIN"
check kernel   sysctl -n kern.ident kern.osrelease
check userland freebsd-version -u
check rootfs   sh -c 'mount -p 2>/dev/null | head -n 1'
check programs sh -c 'ls /Programs | wc -l'
check index    sh -c 'n=$(find -L /usr/bin -type l | wc -l); echo "dangling links in /usr/bin: $n"; [ "$n" -eq 0 ]'
# writable /tmp for the compiler test (root is read-only, no rc ran)
check tmpfs    mount -t tmpfs tmpfs /Data/Variable/tmp
check bash     bash --version
check perl     perl -e 'print "perl $^V\n"'
check python   python3 -c 'import sys, ssl; print(sys.version.split()[0], ssl.OPENSSL_VERSION)'
check cc       sh -c 'printf "int main(void){return 0;}\n" > /tmp/t.c && cc -o /tmp/t /tmp/t.c && /tmp/t && echo "cc compiles and runs"'
check gnu      sh -c 'gls --version | head -n 1'
check scripts  sh -c 'test -x /usr/bin/Compile && echo "Compile present"'
check kmods    sh -c 'kldstat | wc -l'
echo "=== GOBOBSD BOOTTEST END fails=${fails}"

# We are PID 1: power off directly (reboot(2) with RB_POWEROFF), since the
# usual tools signal init, which is this script.
/sbin/reboot -q -p
sleep 30
