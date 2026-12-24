# GoboBSD plan: Runner, recipes, the user's own packages

Written 2026-12-08. Decisions marked (proposed) still need the user's OK.

## Runner on FreeBSD

What Runner does on GoboLinux: give one process (or one Compile run) a view
of /System/Index (our /usr) that contains exactly the versions listed in the
program's Resources/Dependencies. Linux implementation: unshare(CLONE_NEWNS)
plus an overlayfs mount per index dir. FreeBSD has neither.

Compile does not need Runner: it checks `which Runner` and otherwise builds
without the per-dependency view (bin/Compile around line 288). So Phase 2
runs Compile without Runner; nothing is blocked on this.

Why GoboBSD can do it without a union filesystem: our /usr index is only
symlinks into /Programs. A "view" is just a different symlink tree.

Proposed Runner for FreeBSD (Phase 3), as its own C program:
1. Resolve Dependencies (reuse FindDependencies.c, which already builds on
   FreeBSD) to one /Programs/<Name>/<Version> per entry.
2. Build a private index: a symlink tree in a tmpfs under
   /Data/Variable/run/Runner/<id>/usr (cheap, no file copies).
3. Make a per-run root: nullfs-mount / read-only (or read-write for
   Compile's install step) at .../<id>/root, then nullfs-mount the private
   index over .../<id>/root/usr.
4. Start the program in a jail (jail(2), path=.../<id>/root, inherits the
   network, same uid) or a plain chroot. On exit, unmount in reverse order and
   remove the tree.
Needs root, like Runner on Linux (setuid 4755). FreeBSD mounts are global, not
per-process, so every mount stays under the per-run directory.

Lighter alternative for running programs (not for builds): rtld's
/etc/libmap.conf supports per-executable sections ([/Programs/Foo/1.0/bin/foo]),
which pins library versions without any mounts. That handles library
conflicts only; headers and build tools still need the jail view.

Not chosen: unionfs (works again in 14/15 but has a long history of bugs,
and isn't needed because the index is only symlinks), FUSE union (slow, and
an extra dependency).

## Recipes (proposed)

- github.com/gobolinux/Recipes (3,783 programs): read-only reference in
  work/upstream/Recipes. Not ported in bulk.
- xaturingAI/Gobo_Linux_Recipes-AI (404 programs, the user's own recipes for
  their GoboLinux system: KDE Plasma 6.7.4 / Frameworks 6.26.0, Nvidia
  580/615, Wine 11.14, Steam, DXVK, vkd3d-proton, 80 Lib32-*): the starting
  point. Port them into xaturingAI/GoboBSD_Reicpes when needed.
- A recipe goes into GoboBSD_Reicpes only after it compiles on GoboBSD.
- When porting, use the matching FreeBSD port (Makefile options,
  files/patch-*) as the reference for FreeBSD fixes.
- Typical changes: drop Glibc/Eudev/Elogind/systemd/ALSA dependencies
  (FreeBSD has libc, devd, seatd/ConsoleKit2, OSS/sndio); Linux-only build
  options off; FreeBSD patches added.
- Lib32-*: most are not needed. Wine's new WoW64 runs 32-bit Windows code
  without 32-bit Unix libs, and FreeBSD has /usr/lib32 for the rest. Steam
  needs the Linuxulator plus Linux 32-bit libs, which is a separate track.

## The user's own packages (later phases)

- ntsync, winesud kmods (/home/nohearth/Projects/Hearth/kmod): build against
  the GoboBSD kernel sources; load and test only in bhyve.
- Wi-Fi: ath10k work in Hearth/networking and ~/laptop-fixes/networking;
  same rule, VM or the user loads it themselves.
- proton-cachyos (/home/nohearth/src/wine-cachyos, cachyos_11.0, cd14106)
  plus Hearth/Pronton-cachyos-Freebsd.md: a GoboBSD recipe once the
  toolchain (mingw-w64 cross compiler for DXVK/vkd3d) is in place.
- nvidia-settings 580: needs the FreeBSD nvidia driver 580.x
  (x11/nvidia-driver in ports) as its runtime; the recipe itself is a
  plain Makefile, so it should port with little change.

## Installer and binary packages (proposed 2026-12-08)

Problem (from the user's GoboLinux work): an ISO carrying everything was
about 9 GB, and compiling everything at install time can take hours.

Plan:
- Small ISO: base system + Scripts/Compile + installer only.
- Binary packages, built once: Compile on a build machine, then Scripts'
  `CreatePackage` packs /Programs/<Name>/<Version> into a tarball.
  `InstallPackage` (also Scripts) unpacks it and runs SymlinkProgram. This is
  how GoboLinux already does binary packages; nothing new to invent.
- A package store (GitHub releases on a GoboBSD repo, or our own server)
  plus an index file that the installer and `InstallPackage` read.
- Installer: the user picks groups (base, KDE desktop, gaming/Wine, Nvidia,
  dev tools) and single packages; it shows the download size and installs
  binaries. Compiling from source is an option per package, with a warning
  that it can take hours depending on the hardware.
- Optional offline bundles (e.g. a "desktop" ISO), as separate downloads.
- Base it on bsdinstall (FreeBSD's dialog installer, ZFS partitioning) and
  add a Gobo package-selection step; GoboLinux's Installer (Python + AbsTK)
  is a reference for the selection UI. Tested only in bhyve.

pkg fallback ("PkgToProgram"), for things without a GoboBSD recipe yet:
- FreeBSD packages are built for /usr/local. In GoboBSD, usr/local is a link
  to usr (create_rootdir.sh), and usr is the index.
- So: `pkg fetch` the package, unpack it, move its usr/local/* into
  /Programs/<Name>/<Version>/, its etc into Resources/Defaults/Settings, then
  SymlinkProgram. Paths compiled into the binaries (/usr/local/lib/...)
  still resolve through the index.
- To handle: pkg's install scripts (users/groups, services), dependencies
  (map pkg origins to Gobo program names), and keeping pkg's own database
  out of the way. Scripts' Alien framework (Alien-PIP, Alien-CPAN, ...) is
  the model for this.
