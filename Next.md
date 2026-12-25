# Next steps — GoboBSD

Last updated: 2026-12-25. Full history: `docs/PROGRESS.md`.

> **Status 2026-12-25:** the chroot toolchain is complete and built from
> recipes, and `/Programs/Bootstrap` is retired (05_retire_bootstrap.sh).
> Both repos are pushed (GoboBSD-2027 3308a52, GoboBSD_Reicpes ea697da).
> Next: section 2, a patched base and the GOBOBSD kernel built from source.
> After a reboot or crash, first: `doas zfs mount tank/gobobsd-work`
> (mountpoint `/mnt/tank/GoboBSD/work`), then `mount | grep rootdir` to see
> whether devfs/fdescfs are back.

## Prompt for the AI (read this first)

You are helping build **GoboBSD**: the GoboLinux filesystem layout and tools
(`/Programs/<Name>/<Version>`, `/System/{Settings,Environment,Tasks,Aliens}`,
`/Data`, `/usr` as the symlink index, Scripts + Compile) ported to
**FreeBSD 15.1**. Everything you make is for **FreeBSD / GoboBSD, not Linux**:
use FreeBSD tools and APIs (sysctl, jails, nullfs, rtld, `pkg -r`), never
`/proc`, Linux namespaces, overlayfs or GNU-only assumptions, unless the GNU
tool is a GoboBSD recipe.

**Rules:**
- Load the `gobobsd` skill and follow its safety rules. This host is the
  user's daily driver: never write outside `/mnt/tank/GoboBSD`, never create
  `/System`, `/Programs` etc. on the host, never touch boot environments,
  zpools or real disks. Test images and kmods in bhyve only.
- Don't run `doas` yourself. Give the user short commands, one file per line.
- Put code into files with the edit tools, never through a shell heredoc.
- Ported GoboLinux tools: commit on the `gobobsd` branch in
  `BuildBase/GoBotoolkit/<Repo>`, export patches to
  `BuildBase/Resources/patches/<Repo>/`, restage with `BuildBase/stage_toolkit.sh`.
- Recipes: write them in `work/recipes-seed/`, test in the chroot, then
  commit to `work/upstream/GoboBSD_Reicpes` (github xaturingAI/GoboBSD_Reicpes).
  The main repo pushes only to https://github.com/xaturingAI/GoboBSD-2027.git.
  The host has no GitHub credentials for the AI: the user pushes.
- Verify every tarball (gpgv / published sha256, or a second source such as
  NetBSD pkgsrc distinfo) and use `file_sha` (sha256) in recipes.
- A recipe revision (`2.56.1-r1`) installs into the SAME `/Programs/X/2.56.1`.
  Never `RemoveProgram` the "old" version after compiling a revision, and
  never rebuild CoreUtils in place (see 3.2).
- Big trial builds go in `work/test/`, never `/tmp` (8G RAM tmpfs).
- Log every step in `docs/PROGRESS.md`.

**Design decisions (user):**
- Current GoboLinux layout (`/Data`, `/Mount`, `/usr` as index).
- **FreeBSD tools keep the plain names in `/usr/bin`** (rc scripts expect BSD
  `sed`, `stat`, `date`). GNU recipes install g-prefixed names (`gls`, `gsed`)
  plus `libexec/gnubin` with the plain names, put first in PATH by the
  recipe's `Resources/Environment`. Name clashes with base get renamed like
  FreeBSD ports do (`stat` -> `gnustat`, because base has `gstat(8)`).
- No unionfs: Compile installs without the union sandbox, with an index-leak
  check (Compile patch 0005); the real sandbox will be a jail/nullfs Runner
  (`docs/PLAN-runner-recipes.md`).
- Desktop: KDE Plasma 6 default on a ramdisk live ISO; Sway, Hyprland, niri,
  i3 in the installer; one build profile per variant (`docs/PLAN-desktop.md`).
- Kernel: built from source with the user's ath10k linuxkpi fixes, plus
  ntsync, winesud and an ath10k module; tuned for desktop and gaming.

---

## 1. Done so far

| Area | State |
|---|---|
| Base | FreeBSD 15.1-RELEASE (unpatched base.txz) in `/Programs/FreeBSD/15.1`, base tools/libs/man pages/locale/.pc files kept for good |
| Toolkit | Scripts git-20261224 (patches 0001-0014), Compile git-20261224 (0001-0005, index-leak check) |
| GNU userland | CoreUtils, Sed, Grep, FindUtils, Gawk, DiffUtils, Make, Bash, Readline, M4, Autoconf, Automake, LibTool, Help2Man, Pkgconf, Wget |
| Admin | Sudo 1.9.17p2, Doas 6.4 |
| Languages + Aliens | Perl (CPAN), Python 3.15 (PIP), Lua + LuaRocks, Rust (Cargo), Node (NPM), Ruby (RubyGems), Golang (Go), Nim (Nimble) |
| Other recipes | Curl, Git, PCRE2, LibFFI, SQLite, YAML, Mandoc, Hello |
| Bootstrap | Retired; disable with `DisableProgram Bootstrap 1.0`, remove once nothing misses it |

## 2. Now: patched base + GOBOBSD kernel from source

Source: our own clone in `work/upstream/freebsd-src` (`releng/15.1` plus the
user's 2 ath10k linuxkpi commits from `/home/nohearth/src/freebsd-src`
branch `ath10k-lkpi-fixes`, fetched read-only). The user's tree is never
built in or checked out. Objects go to `work/obj` (MAKEOBJDIRPREFIX), never
`/usr/obj`; host `/etc/src.conf` and `/etc/make.conf` are not read.

1. `buildworld` (keep lib32: 32-bit Wine/Steam) -> `installworld` +
   `distribution` with `DESTDIR=work/scratch-<patchlevel>` (user, doas).
2. Refresh the tree's `/Programs/FreeBSD/15.1` from the patched base
   (script to write; today only create_rootdir/add_base_* copy from DESTDIR).
3. `kernel/GOBOBSD` (include GENERIC + desktop/gaming options) ->
   `buildkernel` -> `installkernel DESTDIR=...`.
4. Kmods: ntsync, winesud (`/home/nohearth/Projects/Hearth/kmod`), ath10k
   (pick the variant from `/home/nohearth/laptop-fixes/networking/docs.txt`).
   Load-tested only in bhyve (ath10k needs real hardware: live ISO only).
5. Desktop/gaming tuning: loader.conf/sysctl.conf defaults for the ISO
   (scheduler, HZ, audio latency, shm, mac_priority/realtime, drm, etc.),
   written as a decision note with sources first.

Long-term: `BuildBase/check_freebsd_updates.sh` reports when releng/15.1 has
a new patch level (or a new release branch appears) compared with the
version the tree was built from, so base and kernel get rebuilt.

## 3. After that

### 3.1 Console live ISO in bhyve (Phase 5, minimal)
First proof that the tree boots: loader, ramdisk root, BSD init + rc,
`/usr` index at boot. `makefs -t cd9660` + EFI/BIOS. Needs `edk2-bhyve`
on the host (user installs).

### 3.2 Compile / Scripts follow-ups
- A same-version CoreUtils rebuild breaks: Compile moves the version dir to
  `-safelinking`, configure's MKDIR_P/INSTALL point into it, and the restore in
  Scripts `Functions/GoboLinux` calls mkdir/cp/rm that resolve to the
  missing gnubin. Fix: restore with `/bin` tools; pin MKDIR_P in the recipe.
- Chroot `Data/Compile/Recipes` has an outdated Node recipe (the repo is right).
- krb5, libmagic, libusb: headers in the tree, libraries not (no .pc on purpose).
- `exit_chroot.sh` / `remove_rootdir.sh`: verify they catch a leftover
  SandboxInstall nullfs mount.
- SymlinkProgram makes absolute links; check the relative option before the ISO.
- Aliens still untested: Cabal, CTAN (need GHC, TeX).

### 3.3 Package source decision before KDE (Phase 3)
Qt6/Mesa/Wayland/drm-kmod/KDE are hundreds of programs. Decision note +
experiment with ~5 real packages: recipes only vs pkg fallback
(`docs/PLAN-runner-recipes.md`, roadmap Phase 3). The user decides.

### 3.4 Later
Desktop profiles (KDE first), ZFS installer (bhyve only), jail/nullfs
Runner, GoboHide, Dinit.

---

## 4. Useful facts

- Snapshots: `zfs list -t snapshot tank/gobobsd-work`. Roll back with
  `doas zfs rollback tank/gobobsd-work@<name>` (only with the chroot left and
  nothing mounted: `mount | grep rootdir` must print nothing).
- Always enter with `BuildBase/enter_chroot.sh` (mounts devfs + fdescfs; bash
  process substitution needs /dev/fd). Leave with `exit`, then
  `doas sh exit_chroot.sh`.
- Toolkit update cycle: commit on `gobobsd` branch -> `git format-patch` into
  `Resources/patches/<Repo>/` -> `sh BuildBase/stage_toolkit.sh` -> user copies
  the tarball to `rootdir/Data/Compile/Archives/` -> in the chroot
  `cd /Users/root/bootstrap; rm done_04; sh run_bootstrap.sh`.
- Recipe store in the chroot: `/Data/Compile/Recipes` (a copy; the user copies
  new recipes in with `doas cp -R`).
- Verified tarballs: `work/distfiles/recipes/`, keys in `work/distfiles/keys/`
  and `work/distfiles/gnu-keyring.gpg`.
- The guard hook flags shell text that mentions host paths (even in commit
  messages or log lines): write such text with the edit tools and use
  `git commit -F <file>`.
