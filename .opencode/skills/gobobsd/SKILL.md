---
name: GoboBSD
description: Safety rules, workspace layout and roadmap for reviving GoboBSD (GoboLinux-style FreeBSD distro) in /mnt/tank/GoboBSD. Load BEFORE any GoboBSD work: build scripts, chroot/bootstrap, Scripts/Compile/GoboHide porting, recipes, kernel config, live ISO, ZFS installer, desktop profiles, Dinit, or pkg integration. Also load when a command touches doas, zfs, bhyve, md devices, mount/umount, or /Programs, /System, /Users.
---

# Skill: gobobsd

# GoboBSD revival

GoboBSD ports the GoboLinux filesystem layout (`/Programs/<Name>/<Version>`,
`/System/Links/*`, `/System/Settings`, Scripts + Compile tooling) to FreeBSD.
The original project stopped around FreeBSD 7.0 (2008). The goal is to bring
it up to the host's FreeBSD release (currently 15.x) and build a bootable live ISO.

**The host machine is the user's daily driver.** Root pool `nvbsd` with boot
environments under `nvbsd/ROOT`. Breaking it means a boot loop. A previous AI
created dirs and symlinks on the host root while working on this project.
That must never happen again.

This is the OpenCode copy of the skill. Claude Code reads
`.claude/skills/gobobsd/SKILL.md`; both describe the same rules. If they ever
disagree, the stricter rule wins. `AGENTS.md` in the repo root points here.

## 0. How the rules are enforced in OpenCode

Three layers, all of them real (not just prose):

1. **`AGENTS.md`** (repo root) loads this skill's short form into every session.
2. **`opencode.json`** holds `permissions` rules: hard `deny` for host-breaking
   commands and host system paths, `ask` for privileged or destructive ones.
3. **`.opencode/plugins/gobobsd-guard/index.js`** runs the *same* Python guard
   as Claude Code (`.claude/hooks/gobobsd_guard.py`) before every shell command
   and every file write outside `/mnt/tank/GoboBSD`. Its `deny` is final.
   `ask` shows the reason in the permission prompt.

Consequences for you:

- If the guard or a permission rule denies something, **do not work around it**
  (no `sh -c`, no base64, no writing a script and running it, no Code Mode
  `execute` trick, no "it's just a dry run"). Explain to the user why the action
  is needed and let them run it themselves (they can prefix a chat line with
  `!`).
- Never run `doas`/`sudo` yourself. Give the user one short command per line,
  one file per line, and say what it does.
- The guard is a regex backstop, not a sandbox. It catches honest mistakes such
  as an empty `$ROOTDIR` turning `mkdir $ROOTDIR/System` into `mkdir /System`.
  It can miss deliberately obfuscated commands, so the rules below still apply
  even when nothing blocks you.
- `work/` is a ZFS dataset (`tank/gobobsd-work`). Rewriting the dataset
  mountpoint, snapshotting it, or rolling it back is the user's job.

## 1. Hard safety rules (no exceptions without the user saying so in this session)

1. **Never write to the host system.** Nothing under `/`, `/boot`, `/etc`, `/usr`,
   `/bin`, `/sbin`, `/lib`, `/libexec`, `/var`, `/root`. GoboBSD dirs
   (`/System`, `/Programs`, `/Users`, `/Files`, `/Mounts`) exist **only inside
   `$ROOTDIR`**, never at the host's `/`.
2. **All build output lives in `/mnt/tank/GoboBSD/work/`** (ZFS dataset
   `tank/gobobsd-work`). Downloads, chroots, ISOs and VM disks go there.
   Scratch files go in `/tmp/opencode/` (the OpenCode scratch area).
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
   winesud, ath10k) are never `kldload`ed on the host by an agent.
8. **Privileged commands are the user's.** Print the exact command and the
   resolved `ROOTDIR/DESTDIR/BOOTDIR` values, then wait. Before anything that
   mounts, chroots or runs a BuildBase script, show those values first.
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

## 2. Workspace layout

```
/mnt/tank/GoboBSD/              git repo (code, configs, docs only)
  AGENTS.md                     OpenCode instructions (points here)
  opencode.json                 OpenCode permissions (deny/ask backstop)
  .opencode/skills/gobobsd/     this skill (+ roadmap.md)
  .opencode/plugins/gobobsd-guard/  permission hook, calls the Python guard
  .claude/skills/gobobsd/       Claude Code copy of this skill
  .claude/hooks/gobobsd_guard.py    shared guard (the single source of truth)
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
  The guard refuses to run BuildBase scripts until the string
  `gobobsd_env_check` appears in that file.
- `create_scratch.sh` runs the release `install.sh` from `/cdrom`. If
  `DESTDIR` were empty, it would **install FreeBSD 7 over the host**. Replace it with
  fetching `base.txz`/`kernel.txz` for the host release into `work/distfiles`
  and `tar -xpf ... -C "${DESTDIR:?}"`.
- `create_rootdir.sh` does ~80 `mkdir/ln -s ${ROOTDIR}/...` with no `set -e`
  and no guard, plus `ln -s /Users/root ${ROOTDIR}` and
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

1. Read `docs/PROGRESS.md` and `Next.md`, and run `git status`. Confirm what's
   mounted: `mount | grep /mnt/tank/GoboBSD/work`.
2. State the plan: which files change, which privileged commands the *user*
   will run, and what the rollback point is.
3. Ask the user to snapshot `tank/gobobsd-work` if the step mutates the rootdir.
4. Make small, reviewable changes with the `edit`/`write` tools (never a shell
   heredoc; a pasted heredoc already ran half a script on the host once).
   Shell scripts get `set -eu` and `sh -n`; run `shellcheck` if installed.
5. Test in this order of preference: syntax check, then dry run (`echo` the
   commands), then chroot, then a bhyve VM boot. Never test on the host.
6. Append to `docs/PROGRESS.md`: date, what changed, what was verified (with
   the command), what failed, and the next step. Commit only when the user asks.

## 5. Roadmap and design notes

See [roadmap.md](roadmap.md) (symlinked to the Claude Code copy, so there is
one roadmap) for the workstreams (toolchain modernization,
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

## 7. Checking that you are still safe

Before a destructive step, these should hold:

```sh
mount | grep /mnt/tank/GoboBSD/work     # must print nothing before rm -rf
zfs list tank/gobobsd-work              # mountpoint must be /mnt/tank/GoboBSD/work
freebsd-version -u                      # the RELEASE the tree is built from
```

Quick guard self-test (should print a `deny` decision and exit 0):

```sh
/usr/local/bin/python3 -I /mnt/tank/GoboBSD/.claude/hooks/gobobsd_guard.py <<'JSON'
{"tool_name":"Bash","tool_input":{"command":"mkdir /System/Links"}}
JSON
```

If the guard plugin ever fails to start, shell and file writes are escalated to
`ask` instead of silently allowed, and the reason is written to
`~/.local/share/opencode/log/opencode.log`. Tell the user, fix the plugin, and
do not continue with host-touching work until it passes the self-test.
