---
name: gobobsd
description: Safety rules, workspace layout and roadmap for reviving GoboBSD (GoboLinux-style FreeBSD distro) in /mnt/tank/GoboBSD. Load BEFORE any GoboBSD work: build scripts, chroot/bootstrap, Scripts/Compile/GoboHide porting, recipes, kernel config, live ISO, ZFS installer, desktop profiles, Dinit, or pkg integration.
---

# GoboBSD revival

GoboBSD ports the GoboLinux filesystem layout (`/Programs/<Name>/<Version>`,
`/System/Links/*`, `/System/Settings`, Scripts + Compile tooling) to FreeBSD.
The original project stopped around FreeBSD 7.0 (2008). The goal is to bring
it up to the host's FreeBSD release (currently 15.x) and build a bootable live ISO.

**The host machine is the user's daily driver.** Root pool `nvbsd` with boot
environments under `nvbsd/ROOT`. Breaking it means a boot loop. A previous AI
created dirs and symlinks on the host root while working on this project.
That must never happen again.

## 1. Hard safety rules (no exceptions without the user saying so in this session)

1. **Never write to the host system.** Nothing under `/`, `/boot`, `/etc`, `/usr`,
   `/bin`, `/sbin`, `/lib`, `/libexec`, `/var`, `/root`. GoboBSD dirs
   (`/System`, `/Programs`, `/Users`, `/Files`, `/Mounts`) exist **only inside
   `$ROOTDIR`**, never at the host's `/`.
2. **All build output lives in `/mnt/tank/GoboBSD/work/`** (ZFS dataset
   `tank/gobobsd-work`). Downloads, chroots, ISOs and VM disks go there.
   Scratch files go in the session scratchpad.
3. **Every path variable is guarded.** Shell code that uses `$ROOTDIR`,
   `$DESTDIR`, `$BOOTDIR` etc. must source an env file that calls
   `gobobsd_env_check` (Fix #1 below). In new code write `"${ROOTDIR:?}"`.
   An empty variable turns `mkdir $ROOTDIR/System` into `mkdir /System`, and
   `ln -s ... $ROOTDIR/bin` into a symlink on the host.
4. **Symlinks inside the target tree are relative, or absolute only when the
   command runs inside the chroot.** Before creating links from the host,
   check that the *link location* starts with `$ROOTDIR/`.
5. **FreeBSD install targets always carry `DESTDIR=`.** Use
   `make installworld|installkernel|distribution DESTDIR=$ROOTDIR...`. Same
   for `make install` of anything. Never run `pkg install` on the host for
   GoboBSD purposes. Use `pkg -r $ROOTDIR` or `pkg -c $ROOTDIR`.
6. **Never touch host boot or disks.** No `bectl activate/destroy`, no `zpool`
   changes, no `gpart/newfs/dd/boot0cfg/efibootmgr` on real disks (`nda*`,
   `ada*`, `da*`). Disk work uses `mdconfig` file-backed images or bhyve disk
   files under `work/vm/`. The installer is tested **only in bhyve**.
7. **Kernel modules are tested in a VM first.** The user's kmods (ntsync,
   winesud, ath10k) are never `kldload`ed on the host by Claude.
8. **Privileged commands are run one at a time, shown to the user, and
   explained.** Use `doas`. Never chain `doas` with `rm -rf`. Before anything
   that mounts, chroots or runs a BuildBase script, print the resolved
   `ROOTDIR/DESTDIR/BOOTDIR` values first.
9. **Snapshot before every risky stage:**
   `doas zfs snapshot tank/gobobsd-work@<stage>-<date>`. Recovery is
   `zfs rollback`, not hand cleanup.
10. **Unmount before delete.** Never `rm -rf` a rootdir with devfs/nullfs/fdescfs
    still mounted inside it, because that deletes through into the host. Check with
    `mount | grep "$ROOTDIR"` and make sure it prints nothing first.
11. **Downloads are untrusted.** Clone or fetch into `work/upstream/` or
    `work/distfiles/`, verify checksums when published, and don't run their
    build scripts from inside their own directory without reading them.
12. **If unsure, stop and ask.** Admitting "I don't know if this touches the
    host" is fine. Guessing is not.

A PreToolUse hook (`.claude/hooks/gobobsd_guard.py`) enforces most of these.
If it denies something, **do not work around it** (no `sh -c`, no
encoding tricks, no writing a script to run it). Explain to the user why the
action is needed and let them run it via `! <command>` if they agree.

## 2. Workspace layout

```
/mnt/tank/GoboBSD/              git repo (code, configs, docs only)
  BuildBase/                    original 2008 build scripts (being modernized)
  BuildBase/Resources/          bootstrap scripts + Scripts patches copied into chroot
  docs/PROGRESS.md              session log: what was done, what's next
  work/                         ZFS dataset tank/gobobsd-work, gitignored
    distfiles/                  base.txz, kernel.txz, source tarballs
    scratch/                    = DESTDIR (extracted FreeBSD base)
    rootdir/                    = ROOTDIR (the GoboBSD tree)
    bootdir/                    = BOOTDIR
    upstream/                   clones: gobolinux Scripts/Compile/GoboHide/Recipes, GoboBSD_Reicpes
    iso/                        built ISOs
    vm/                         bhyve disk images and test logs
```

Read-only reference inputs (never modify without asking):
- FreeBSD source: `/home/nohearth/src/freebsd-src` (ports: `/home/nohearth/src/freebsd-ports`)
- User kmods: `/home/nohearth/Projects/Hearth/kmod/` (`ntsync`, `winesud`)
- Wi-Fi fixes: `/home/nohearth/laptop-fixes/networking/` (ath10k variants, docs.txt)

Copy what's needed into the repo (for example `kernel/` and `kmod/`) instead of building in place.

## 3. Known hazards in the existing scripts (fix before running anything)

- **Fix #1 – `BuildBase/create_env.inc`** points at `/usr/home/vger/...` and
  `RELEASE=7.0`. Rewrite it to derive paths from the repo and add a check that
  every build script inherits:
  ```sh
  GOBOBSD_TOP=/mnt/tank/GoboBSD
  WORK=${GOBOBSD_TOP}/work
  export DESTDIR=${WORK}/scratch ROOTDIR=${WORK}/rootdir BOOTDIR=${WORK}/bootdir
  gobobsd_env_check() {
    for v in WORK DESTDIR ROOTDIR BOOTDIR; do
      eval "val=\${$v}"
      case "$val" in
        "${WORK}"|"${WORK}"/*) ;;
        *) echo "FATAL: $v='$val' is not under ${WORK}" >&2; exit 99 ;;
      esac
    done
    [ -d "${WORK}" ] || { echo "FATAL: ${WORK} missing (create the ZFS dataset)" >&2; exit 99; }
  }
  gobobsd_env_check
  ```
  The guard hook refuses to run BuildBase scripts until the string
  `gobobsd_env_check` appears in that file.
- `create_scratch.sh` runs the release `install.sh` from `/cdrom`. If
  `DESTDIR` were empty, it would **install FreeBSD 7 over the host**. Replace it with
  fetching `base.txz`/`kernel.txz` for the host release into `work/distfiles`
  and `tar -xpf ... -C "${DESTDIR:?}"`.
- `create_rootdir.sh` does ~80 `mkdir/ln -s ${ROOTDIR}/...` with no
  `set -e` and no guard, plus `ln -s /Users/root ${ROOTDIR}` and
  `cp /etc/resolv.conf ${ROOTDIR}/etc`. Add `set -eu` and the env check.
- `remove_rootdir.sh` runs `chflags -R noschg` + `rm -rf ${ROOTDIR}` **after**
  umounts whose failures are ignored. It must abort if anything under
  `$ROOTDIR` is still mounted.
- `enter_chroot.sh` mounts devfs/fdescfs/nullfs into ROOTDIR. Pair it with an
  `exit_chroot.sh` that unmounts them, in reverse order.
- `create_cdrom.sh` uses `mkisofs` + `mfsroot` (FreeBSD 7 era). Replace it with
  `makefs -t cd9660` + EFI and BIOS boot (see the roadmap).
- `get_resources.sh` fetches 2008 tarballs from dead FTP URLs.

## 4. Working method for every task

1. Read `docs/PROGRESS.md` and `git status`. Confirm what's mounted:
   `mount | grep /mnt/tank/GoboBSD/work`.
2. State the plan: which files change, which privileged commands run, and
   what the rollback point is.
3. Snapshot `tank/gobobsd-work` if the step mutates the rootdir.
4. Make small, reviewable changes in git. Shell scripts get `set -eu` and run
   `sh -n` for syntax. Run `shellcheck` too if it is installed.
5. Test in this order of preference: syntax check, then dry run (`echo` the
   commands), then chroot, then a bhyve VM boot. Never test on the host.
6. Append to `docs/PROGRESS.md`: date, what changed, what was verified (with
   the command), what failed, and the next step. Commit only when the user asks.

## 5. Roadmap and design notes

See [roadmap.md](roadmap.md) for the workstreams (toolchain modernization,
Scripts/Compile/GoboHide port, recipes, pkg fallback, custom kernel, live
ramdisk ISO, ZFS installer, desktop profiles, Dinit with BSD-init fallback),
along with the open research questions for each.

## 6. Upstream sources

- GoboBSD recipes (primary recipe store): https://github.com/xaturingAI/GoboBSD_Reicpes
- GoboLinux Scripts: https://github.com/gobolinux/Scripts
- GoboLinux Compile: https://github.com/gobolinux/Compile
- GoboHide: https://github.com/gobolinux/GoboHide
- GoboLinux Recipes (reference for porting): https://github.com/gobolinux/Recipes
- FreeBSD release images: https://download.freebsd.org/releases/amd64/
