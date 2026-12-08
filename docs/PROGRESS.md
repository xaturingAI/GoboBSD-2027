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

## 2026-12-08 — Phase 1, part 1: create_rootdir.sh for the 15.1 base

### State at start
User fixed the dataset mountpoint (`tank/gobobsd-work` now on
`/mnt/tank/GoboBSD/work`), made BE `pre-gobobsd-20261208` and snapshot
`tank/gobobsd-work@empty-20261208`. The env check now passes.

### Done
- `create_scratch.sh fetch` (as user): `base.txz` (156 MB) and `kernel.txz`
  (43 MB) in `work/distfiles/15.1-RELEASE/`, sha256 OK against MANIFEST.
  Not extracted yet (needs root).
- `create_rootdir.sh` file selection rewritten for 15.1 (clang 19 / lld):
  - Toolchain: `cc c++ cpp CC c89 c99 clang clang++ clang-cpp ld ld.lld` + the
    llvm binutils (`ar nm strip objcopy readelf ...`). No gcc/as/cc1.
  - Library selection is computed instead of hand-listed: the `NEEDED` closure
    (via `readelf -d`) of all copied programs, all of `/lib` and the listed
    usr/lib files, plus link-time files (crt*.o, `libc.so`/`libc++.so` linker
    scripts, `libcompiler_rt.a`/`libgcc*`, `libssp_nonshared.a`, dev `.so` links),
    PAM modules, and clang's resource dir (`lib/clang/19`).
  - Any glob that matches nothing, unresolved NEEDED lib, or dangling symlink
    aborts the script.
  - `usr/lib` dev links `../../lib/X` are rewritten to `X` (lib and usr/lib are
    merged in `/Programs/FreeBSD/15.1/lib`); `/sbin/nologin` (a link into
    usr/sbin) is replaced by the real file.
  - BSD make: `bmake` + `make -> bmake` (was `fmake`), so GNU make can take
    `make` later.
  - TemporaryTools gained what configure needs before coreutils exists
    (`head tail basename dirname env cut xargs mktemp stat readlink tee od m4 lex`
    ...) and `xz/lzma/zstd` for `.tar.lzma`/`.xz` sources. Names the base
    already has are skipped to avoid duplicate links in System/Links.
  - Copies `etc/pam.d` (needed by `su -l` in enter_chroot.sh and `su fibo` in
    the bootstrap). `etc/rc` uses `TERM=xterm`.
  - No longer calls `get_resources.sh` (dead 2008 URLs would abort the run
    after the tree is built). It copies `SOURCESDIR` if present, otherwise warns.
- New `BuildBase/tests/test_rootdir_select.sh`: runs the selection section as
  a normal user against a partial extract in `work/test/` and checks it.

### Verified
- `sh BuildBase/tests/test_rootdir_select.sh` → PASS: 242 base programs,
  189 base libs, 65 temp tools, 6 temp libs; every NEEDED of every copied ELF
  resolves inside the tree; no duplicate names between Base and
  TemporaryTools; `clang -print-resource-dir` resolves to
  `Programs/FreeBSD/15.1/lib/clang/19`; clang 19.1.7 runs from the tree.
- The first runs found real problems that are now fixed: `libdl.so -> libdl.so.1`
  missing, and PAM modules / `libdtrace` needing usr/lib libs outside the closure.
- Not yet verified: the full `create_rootdir.sh` as root, and anything inside
  the chroot.

### Next
1. User (root): `doas sh BuildBase/create_scratch.sh extract`, snapshot
   `@scratch-20261208`, then `doas sh BuildBase/create_rootdir.sh`, snapshot
   `@rootdir-20261208`, then `doas sh BuildBase/enter_chroot.sh` and check
   `cc` on a hello world plus `su -l`; leave and run `doas sh BuildBase/exit_chroot.sh`.
2. Rewrite `get_resources.sh` and `Resources/bootstrap_build.sh` together:
   current versions, https, checksums, Python 3, and drop the 2008 patches
   that no longer apply. Perl Configure still says `-Dcc=gcc`.
3. RESEARCH note on pkgbase (`docs/decisions/`).

## 2026-12-08 — Phase 1, part 2: current GoboLinux layout + new bootstrap

### Feedback from the user's first create_rootdir.sh run
- It worked (`cc` compiled a C file in the chroot), but there was no editor,
  and the tree still used the 2008 layout (`/Files`).

### Decision: current GoboLinux layout (user, 2026-12-08)
Taken from upstream Scripts `bin/GoboPath` and Compile's `Compile.conf`:

| 2008 BuildBase | Now |
|---|---|
| `/Files/Compile/...` | `/Data/Compile/{Archives,Sources,Recipes}` |
| `/System/Variable` | `/Data/Variable` (`/var`, `/tmp` link here) |
| `/Mounts` | `/Mount` |
| `/System/Links/{Executables,Libraries,Headers,Shared}` | real `/usr/{bin,lib,include,share}` as the index |
| `/System/Links/{Tasks,Environment}` | `/System/{Tasks,Environment}` |
| `/System/Kernel/{Devices,Status}` | real `/dev`, `/proc` |

`/bin /sbin -> usr/bin`, `/lib /libexec -> usr/lib` (so `/libexec/ld-elf.so.1`
resolves), `usr/sbin -> bin`, `usr/libexec -> lib`, `usr/local -> .`,
`/etc -> System/Settings`, `/boot -> System/Kernel/Boot`.

### Done
- `create_rootdir.sh`: new layout. Editors `vi/ex/view` (nvi) and `ee` added,
  plus `termcap.db` and `/var/tmp/vi.recover`. `/bin/sh` added to
  `/etc/shells` (01_setup_users.sh creates fibo with `-s sh`).
- **All symlinks created from the host are now relative** (safety rule 4).
  dirlink used to make `usr/bin/cc -> /Programs/...` and `root -> /Users/root`;
  these are now `../../Programs/...` and `Users/root`. The tree contains no
  absolute symlinks.
- `enter_chroot.sh`: devfs on the real `$ROOTDIR/dev`.
- `tests/test_create_rootdir.sh` (replaces test_rootdir_select.sh): runs the
  **whole** create_rootdir.sh as a normal user against `work/test/` (only
  `chown -R 0:0` removed), then resolves every symlink as the chroot would and
  checks key paths and NEEDED libraries.
- New `Resources/sources.list` (shared by get_resources.sh and
  bootstrap_build.sh) and `Resources/sources.sha256` pins. Versions checked
  upstream today: make 4.4.1, sed 4.10, coreutils 9.12, findutils 4.11.0,
  diffutils 3.12, gawk 5.4.2, pcre2 10.49, grep 3.12, m4 1.4.21, perl 5.44.0,
  autoconf 2.73, automake 1.20, libtool 2.6.2, bash 5.3, wget 1.25.0,
  sudo 1.9.17p2, libffi 3.8.3, Python 3.15.2 (3.16.0 is only alpha).
  Dropped: lzma, OpenSSL (base has xz and OpenSSL 3), Python 2.6.
- `get_resources.sh` rewritten: fetches into `work/distfiles/sources` and
  checks the pins. `--update-pins` re-verifies the downloads: GNU via
  `gpgv --keyring gnu-keyring.gpg` (14 packages), perl via CPAN's
  `.sha256.txt`, and pcre2/sudo/libffi/Python are trust-on-first-use over
  https. GNU URLs use `ftpmirror.gnu.org` (ftp.gnu.org timed out; the
  signatures make mirrors safe).
- `Resources/bootstrap_build.sh` rewritten: driven by sources.list, `set -eu`,
  per-package markers in `/Programs/Bootstrap/1.0/.built/` so a re-run
  resumes. GNU make is built first with `build.sh`, so everything after uses
  GNU make. rpath into the Bootstrap lib, pcre2 flags passed by hand (no
  pkg-config in base), perl `-Dcc=cc`, wget against base OpenSSL, sudo
  installed unprivileged (`INSTALL_OWNER=`), Python 3 with libffi.
- `03_bootstrap_finalize.sh` cut down to the root-only fixes (sudo
  setuid/sudoers, chown Data/Compile). The old Scripts 2.9.6 tarball
  install/patching is Phase 2 (from git). `run_bootstrap.sh` uses `/bin/sh`.
- Removed the 2008 sed/grep/wget patches.

### Verified
- `sh BuildBase/tests/test_create_rootdir.sh` → PASS (251 base programs,
  189 base libs, 65 temp tools, 6 temp libs, 316 `/usr/bin` links, all symlinks
  resolve, no absolute links). A planted dangling link and a missing `vi`
  were both caught (negative test).
- `get_resources.sh --update-pins`: 14 OK (gpg), 1 OK (cpan sha256), 4 TOFU.
  `get_resources.sh`: 18/18 OK, and a tampered pin is rejected.
- `sh -n` on every changed script.
- **Not verified:** bootstrap_build.sh has not been run (that has to happen
  in the chroot).

### Next
1. User (root) rebuilds the rootdir and runs the bootstrap:
   `doas sh BuildBase/exit_chroot.sh` → `doas sh BuildBase/remove_rootdir.sh`
   → `doas sh BuildBase/create_rootdir.sh` → snapshot
   `@rootdir-v2-20261208` → `doas sh BuildBase/enter_chroot.sh`, then in the
   chroot: `cd ~/bootstrap && sh run_bootstrap.sh`.
2. Fix whatever the bootstrap trips on (expected candidates: coreutils on
   FreeBSD, sudo install paths, Python modules).
3. Phase 2: install current Scripts/Compile from git into the new layout.
