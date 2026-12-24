#!/bin/sh
#
# Switch the GoboBSD tree from the temporary Bootstrap toolset to recipes,
# INSIDE the chroot, as root. Run after these recipes are compiled:
# M4, Autoconf, Automake, LibTool, Help2Man, Pkgconf, Wget, Doas, Sudo and
# CoreUtils 9.12-r1 (bin/real_install). Bash, Python, Perl, Make, the GNU text
# tools etc. already replaced Bootstrap earlier.
#
# Steps (each prints what it does):
#  1. Check that every tool Bootstrap provided now resolves to a recipe.
#  2. /usr/bin/real_install -> CoreUtils (Scripts' install wrapper calls it).
#  3. PIP Aliens installed with Bootstrap's Python (pipx, meson, ...): shebang
#     #!/Programs/Bootstrap/1.0/bin/python3.X -> #!/usr/bin/python3.X (same
#     Python version, so the installed packages stay valid).
#  4. CPAN's MyConfig.pm: Bootstrap's gmake/wget/... -> /usr/bin/<tool>.
#  5. Drop Bootstrap's Environment entry (it appended Bootstrap/bin to PATH)
#     and the Environment Cache (rebuilt by the next login shell).
#  6. Rescan /Programs, /System and the /usr index for anything still
#     pointing into Bootstrap.
# Bootstrap itself is NOT removed: afterwards, with a fresh login shell, run
#   DisableProgram Bootstrap 1.0     (removes its links, keeps the files)
# and only later, once everything still works:  RemoveProgram Bootstrap
#
# Dry run (default):  sh 05_retire_bootstrap.sh
# Apply:              sh 05_retire_bootstrap.sh --doit
set -eu

doit=0
[ "${1:-}" = "--doit" ] && doit=1

B=/Programs/Bootstrap/1.0
[ -d "${B}" ] || { echo "No ${B}: nothing to retire."; exit 0; }
[ "$(id -u)" = 0 ] || { echo "FATAL: run as root inside the chroot" >&2; exit 1; }
[ -d /System/Aliens ] && [ -d /Programs/Scripts ] || { echo "FATAL: not a GoboBSD tree (run inside the chroot)" >&2; exit 1; }

run() {
	if [ "${doit}" = 1 ]; then
		echo "+ $*"
		"$@"
	else
		echo "would: $*"
	fi
}

echo "== 1. tools that must come from recipes now"
missing=0
for t in gm4 autoconf autom4te automake aclocal libtool libtoolize help2man pkgconf pkg-config wget doas sudo visudo ginstall perl python3 bash gmake; do
	p=$(readlink -f "/usr/bin/${t}" 2>/dev/null || true)
	case "${p}" in
		/Programs/Bootstrap/*|"") echo "   MISSING ${t} (${p:-not in /usr/bin})"; missing=1 ;;
		/Programs/*) echo "   ok ${t} -> ${p}" ;;
		*) echo "   MISSING ${t}: ${p} is not a recipe"; missing=1 ;;
	esac
done
[ -e /Programs/CoreUtils/Current/bin/real_install ] || { echo "   MISSING CoreUtils bin/real_install (compile CoreUtils 9.12-r1)"; missing=1; }
if [ "${missing}" = 1 ]; then
	echo "FATAL: compile the missing recipes first (nothing was changed)." >&2
	exit 1
fi

echo "== 2. real_install"
run ln -sfn /Programs/CoreUtils/Current/bin/real_install /usr/bin/real_install

echo "== 3. PIP Alien shebangs"
for f in /System/Aliens/PIP/*/bin/*; do
	[ -f "${f}" ] && [ ! -L "${f}" ] || continue
	first=$(head -n 1 "${f}")
	case "${first}" in
		"#!${B}/bin/python3"*) ;;
		*) continue ;;
	esac
	py=${first#"#!${B}/bin/"}
	case "${py}" in
		*[!a-z0-9.]*) echo "   skip ${f}: unexpected interpreter '${py}'"; continue ;;
	esac
	if [ ! -x "/usr/bin/${py}" ]; then
		echo "   skip ${f}: /usr/bin/${py} missing"
		continue
	fi
	run sed -i.bootstrap "1s|^#!${B}/bin/${py}\$|#!/usr/bin/${py}|" "${f}"
	[ "${doit}" = 1 ] && rm -f "${f}.bootstrap"
done

echo "== 4. CPAN MyConfig.pm"
cfg=/System/Aliens/CPAN/.cpan/CPAN/MyConfig.pm
if [ -f "${cfg}" ] && grep -q "q\[${B}/bin/" "${cfg}"; then
	for t in $(sed -n "s|.*q\[${B}/bin/\([A-Za-z0-9_.-]*\)\].*|\1|p" "${cfg}" | sort -u); do
		if [ -x "/usr/bin/${t}" ]; then
			run sed -i.bootstrap "s|q\[${B}/bin/${t}\]|q[/usr/bin/${t}]|" "${cfg}"
		else
			echo "   leave ${t}: no /usr/bin/${t}"
		fi
	done
	[ "${doit}" = 1 ] && rm -f "${cfg}.bootstrap"
else
	echo "   nothing to change"
fi

echo "== 5. Environment"
for e in /System/Environment/Bootstrap--*; do
	[ -e "${e}" ] || [ -L "${e}" ] || continue
	run rm -f "${e}"
done
run rm -f /System/Environment/Cache

echo "== 6. remaining references to ${B}"
if [ "${doit}" = 1 ]; then
	find /usr -type l -lname '*Programs/Bootstrap*' 2>/dev/null | sed 's/^/   link: /'
	grep -rIl "/Programs/Bootstrap" /Programs /System 2>/dev/null | grep -v "^/Programs/Bootstrap/" \
		| grep -v "^/System/Aliens/CPAN/.cpan/build/" | sed 's/^/   file: /'
	echo "Done. Start a fresh login shell (exec su -l), check that the tools work, then: DisableProgram Bootstrap 1.0"
else
	echo "   (scanned after --doit)"
	echo "[dry run] nothing changed; run again with --doit"
fi
