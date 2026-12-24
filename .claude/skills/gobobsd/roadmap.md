# GoboBSD roadmap

Work roughly top to bottom. Each phase should end with something verifiable
recorded in `docs/PROGRESS.md`. Items marked **RESEARCH** need a written
decision note (in `docs/decisions/`) before implementation.

## Phase 0 – Safe foundation
- [ ] User creates dataset: `doas zfs create -o mountpoint=/mnt/tank/GoboBSD/work tank/gobobsd-work`
- [ ] User creates a host boot environment before any session that uses doas: `doas bectl create pre-gobobsd-$(date +%Y%m%d)`
- [ ] Fix #1: guarded `create_env.inc` (see SKILL.md §3). Target release = host release (`freebsd-version -u`).
- [ ] `set -eu` + env check in every BuildBase script. Add `exit_chroot.sh`. Make `remove_rootdir.sh` refuse while mounts exist.
- [ ] `docs/PROGRESS.md` started.

## Phase 1 – Modern bootstrap (FreeBSD 15.x base)
- Replace `create_scratch.sh` (cdrom install.sh) with fetch and extract of `base.txz` + `kernel.txz` into `work/scratch`.
- Update `create_rootdir.sh` for the modern base: clang/lld instead of gcc (`cc c++ cpp ld.lld ...`), `libexec/ld-elf.so.1`, `libc++`, current lib names. The old `BUILDLIBS` list is gcc-era.
- **RESEARCH:** pkgbase (FreeBSD 15 ships base as packages). Could base components become `/Programs/FreeBSD-<component>/<ver>` entries via `pkg -r`? That would be a natural fit for Gobo.
- Update `get_resources.sh`: current versions and https URLs, with checksums. The Bootstrap order from TODO.TXT still holds (OpenSSL → Python → NCurses → Bash), plus Python 3 instead of 2.6.
- Goal: `enter_chroot.sh` → `run_bootstrap.sh` succeeds on 15.x.

## Phase 2 – Gobo toolkit port
- Clone gobolinux/Scripts, Compile, GoboHide and Recipes into `work/upstream/`. Diff modern Scripts against the old 2.9.6 patches in `BuildBase/Resources/` and forward-port them (nullfs FiboSandbox, SupportedFilesystems, arch normalization amd64↔x86_64, bash completion).
- Linux-isms to audit: `/proc` usage (FreeBSD has procfs optional, prefer sysctl), GNU coreutils flags, `ldd` output format, `readlink -f`, `stat` syntax, `useradd` vs `pw`, `uname -m` values, `mount --bind` → `mount_nullfs`, unionfs for UnionSandbox.
- Get `Compile` working inside the chroot for a trivial recipe, then the bootstrap list.
- Recipe store: point Compile's recipe URL/GetRecipe at https://github.com/xaturingAI/GoboBSD_Reicpes. Recipes need a FreeBSD flavour: `MAKE=gmake`, `--prefix=/Programs/...`, BSD-specific patches.
- **GoboHide RESEARCH:** upstream is a Linux kernel patch/module that hides entries from `readdir`. FreeBSD needs its own kmod (VFS hook or a nullfs/unionfs-derived filter fs). Options: (a) write a kmod, (b) skip hiding initially and use legacy dirs only, (c) a jail/mount-based view. Write the decision note first.

## Phase 3 – Package updates and the pkg question
- Bump every recipe/bootstrap package to the current upstream version, one package per commit, built and run in the chroot.
- **pkg fallback RESEARCH (dig deep):** FreeBSD packages are built with `PREFIX=/usr/local` and hardcode it in binaries, rc scripts and pkg-config files. Candidate approaches:
  1. *Legacy tree:* allow `pkg` to manage `/usr/local` as a non-Gobo area (simple, but breaks the Gobo model).
  2. *Wrap-and-link:* `pkg -r` into a staging root, move each package into `/Programs/<Name>/<Version>`, symlink back into `/usr/local` paths and `System/Links`. Needs a wrapper (for example `PkgToGobo`) that reads `pkg info -l` manifests; risky for packages with absolute paths.
  3. *Rebuild from ports with PREFIX=/Programs/<Name>/<Version>* via poudriere: correct, but heavy. Many ports break with non-default PREFIX.
  4. *Hybrid:* Compile/recipes are the primary path, and pkg is a fallback installed into a dedicated `/Programs/PkgCompat` with links.
  Deliverable: a decision note with an experiment on about 5 real packages (one lib, one daemon with an rc script, one Qt/GTK app).

## Phase 4 – Custom kernel and modules
- Kernel config `GOBOBSD` (in repo `kernel/GOBOBSD`, `include GENERIC` + overrides). Build from `/home/nohearth/src/freebsd-src`: `make buildkernel KERNCONF=GOBOBSD` then `make installkernel KERNCONF=GOBOBSD DESTDIR=$ROOTDIR/...` (DESTDIR mandatory).
- Port user kmods into the build: `ntsync`, `winesud` (gaming), ath10k variants. Decide which ath10k variant (dupfix/reorder/rxstats/v2) ships, after reading `laptop-fixes/networking/docs.txt`.
- Test modules by booting the image in bhyve. Hardware-specific ones (ath10k) can only be truly tested on real hardware by the user, via the live ISO and never the installed host.

## Phase 5 – Live ISO with ramdisk boot
- Target: boot ISO, load the system into RAM, and come up to a desktop, the way GhostBSD's live media does.
- Approach to evaluate: compressed root image (`makefs` UFS → `mkuzip`, or a ZFS image) loaded by loader as an `md_image`/`mfs_root`, with `tmpfs` + `unionfs` overlay for writes. Alternative: copy the full root to tmpfs when RAM allows.
- Build with `makefs -t cd9660` + `efi` and `bios` boot. Look at FreeBSD's `release/amd64/mkisoimages.sh` in freebsd-src as the reference.
- Test: `bhyve` with UEFI firmware (`edk2-bhyve` pkg, user installs) booting `work/iso/*.iso`. Capture serial console logs into `work/vm/`.

## Phase 6 – Installer (ZFS)
- Custom installer (sh + `bsddialog`, or a small TUI). Layout: GPT with `efi` (FAT32, ~260M), `freebsd-boot` (BIOS, 512K), `freebsd-swap`, `freebsd-zfs`. Pool `zroot` with BE layout `zroot/ROOT/default`, plus datasets for `/Users`, `/Programs`?, `/System/Variable`. **RESEARCH:** which Gobo dirs get their own datasets (Programs per-BE vs shared).
- Must install loader + EFI correctly (`gpart bootcode`, copy `loader.efi` to ESP).
- **Test only against bhyve file-backed disks** in `work/vm/`. The installer code itself should refuse to operate on a disk that currently holds the running root pool.

## Phase 7 – Desktop profiles
- One conf file per profile (for example `profiles/kde.conf`, `xfce.conf`, `mate.conf`, `gnome.conf`, `hyprland.conf`) listing packages/recipes, services, display manager, default user session.
- Shared base profile: Xorg/Wayland, drm-kmod, seatd, dbus, audio, NetworkManager-equivalent (or `networkmgr` like GhostBSD).
- Start with XFCE (lightest), then KDE. Hyprland needs Wayland + seatd + drm, and is the most fragile on FreeBSD.
- Live ISO autologin into the chosen profile.

## Phase 8 – Dinit (experimental)
- Experimental image where Dinit is PID 1 and manages boot and all services. Config tree under `/System/Settings/dinit.d` (repo: `dinit/`).
- **Fallback to BSD init:** the FreeBSD kernel tries `init_path` entries in order (loader tunable, e.g. `init_path="/sbin/dinit:/sbin/init"`), but only falls back if exec *fails*, not if dinit later crashes. Add a loader menu entry / `boot -s` path to pick BSD init explicitly. The ISO should keep both.
- **RESEARCH:** current state of Dinit on FreeBSD (build, the shutdown/reboot path, how it replaces `/etc/rc` tasks: fsck, mount, devd, syscons, swap). Write the service set equivalent to the minimal rc.d list.
- Conf file: `profiles/dinit.conf` toggles it per build.
