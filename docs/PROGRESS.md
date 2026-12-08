# GoboBSD progress log

## 2026-12-08 — Phase 0: make BuildBase safe

### Done
- `BuildBase/create_env.inc` rewritten (SKILL.md Fix #1):
  - Paths derived from `/mnt/tank/GoboBSD/work`: `DESTDIR=work/scratch`,
    `ROOTDIR=work/rootdir`, `BOOTDIR=work/bootdir`, `DISTDIR=work/distfiles`,
    `SOURCESDIR=work/distfiles/sources`, `ISODIR=work/iso`.
  - Target release from the host: `freebsd-version -u` with the patch level
    stripped (`15.1-RELEASE-p8` → `RELEASE=15.1-RELEASE`, `BSDREL=15.1`).
  - `gobobsd_env_check` (exit 99): every path variable must be strictly under
    `work/` (no `..`, no `//`, not `work` itself), `RELEASE` must look like
    `N.N-RELEASE`, `work/` must not be a symlink, and **`work/` must be the
    mountpoint of `tank/gobobsd-work`**.
  - Helpers: `gobobsd_show_env`, `gobobsd_mounts_under`, `gobobsd_is_mounted`,
    `gobobsd_assert_in_rootdir`.
  - `GOBOBSD_DRYRUN=1` prints the resolved environment, runs the check and
    exits before the calling script does anything.
- Every BuildBase script: `set -eu`, `cd "$(dirname "$(realpath "$0")")"`,
  sources `./create_env.inc`, and uses `${VAR:?}` for path variables.
- `create_scratch.sh`: no more `/cdrom` `install.sh`. Fetches `MANIFEST`,
  `base.txz` and `kernel.txz` from
  `https://download.freebsd.org/releases/amd64/amd64/15.1-RELEASE/` into
  `work/distfiles/15.1-RELEASE/`, verifies their sha256 against `MANIFEST`, and
  extracts them with `tar -xpf ... -C "${DESTDIR:?}"`. It refuses to extract into a
  non-empty `DESTDIR`. Subcommands: `fetch` (no root), `extract` (root), `all`.
- New `exit_chroot.sh`: unmounts everything under `ROOTDIR` in reverse mount
  order and fails if anything is left.
- `enter_chroot.sh`: checks that each mount target is a real directory
  (not a symlink) inside `ROOTDIR`, uses exact mountpoint checks, and reminds
  you to run `exit_chroot.sh`.
- `remove_rootdir.sh`: refuses while anything is mounted under `ROOTDIR` and
  no longer runs umounts whose errors were ignored.
- `create_rootdir.sh`: refuses if `ROOTDIR` exists instead of auto-deleting it.
  Defined `TOOLLIBS` (it was unset, which is fatal under `set -u`). Copies
  sources from `SOURCESDIR`.
- `get_resources.sh`: downloads go to `work/distfiles/sources` (was
  `BuildBase/Sources` in the git tree).
- `create_cdrom.sh`: requires an ISO name and writes to `work/iso/`.

### Verified
- `sh -n` passes for `create_env.inc` and all 8 scripts. (`shellcheck` is
  not installed.)
- `GOBOBSD_DRYRUN=1 sh ./<script>` for all 8 scripts prints the resolved paths
  above and then **stops with exit 99**, because of the issue below.
- Negative tests (functions sourced in a subshell): empty/unset `ROOTDIR` or
  `DESTDIR`, `DESTDIR=/`, `BOOTDIR=work`, `ROOTDIR=work/../..`,
  `TOOLDIR=/usr/local`, `RELEASE=garbage` and `WORK=/` are all rejected.
- `fetch -s` confirms that `.../15.1-RELEASE/MANIFEST` and `base.txz` exist.

### Blocker: work dataset is mounted in the wrong place
Pool `tank` is imported with `altroot=/mnt`, and `tank/gobobsd-work` has
`mountpoint=/mnt/tank/GoboBSD/work`, so it is actually mounted at
`/mnt/mnt/tank/GoboBSD/work`. `/mnt/tank/GoboBSD/work` is a plain empty
directory on the `tank` dataset. Snapshots of `tank/gobobsd-work` would not
cover anything the scripts write, so the env check refuses to run until this
is fixed. Fix (user runs it):

    doas zfs set mountpoint=/tank/GoboBSD/work tank/gobobsd-work

(With altroot `/mnt` this mounts at `/mnt/tank/GoboBSD/work`. This matches how
`tank` itself is set up: `mountpoint=/tank`, shown as `/mnt/tank`.)

### Known limitations (Phase 1)
- `create_rootdir.sh` file lists are FreeBSD 7 / gcc-era (`gcc`, `fmake`,
  `cc1`, `libgcc*`...). Under `set -e` it will abort against a 15.1 base.
- `base.txz` is 15.1-RELEASE (p0). The host is at p8, so consider
  `freebsd-update -b "$DESTDIR"` later, or pkgbase.
- `get_resources.sh` URLs and versions are still from 2008.
- `create_cdrom.sh` is still mkisofs + mfsroot.
- `BuildBase/Resources/*` (runs inside the chroot) has not been reviewed yet.

### Next
1. User: fix the dataset mountpoint (above), then re-run the dry run.
2. User: `doas bectl create pre-gobobsd-20261208` and
   `doas zfs snapshot tank/gobobsd-work@empty-20261208`.
3. `sh BuildBase/create_scratch.sh fetch` (no root), then
   `doas sh BuildBase/create_scratch.sh extract`.
4. Phase 1: modernize the `create_rootdir.sh` lists for clang/lld and the 15.x libs.
