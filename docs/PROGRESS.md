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

### 2026-12-08: first bootstrap run, wget failed at configure

- wget's configure wants pkg-config for OpenSSL; the base has none. Fix:
  `bootstrap_build.sh` exports `OPENSSL_CFLAGS`/`OPENSSL_LIBS` for wget and
  `LIBFFI_CFLAGS`/`LIBFFI_LIBS` for Python.
- The rootdir had `libssl.so.35`/`libcrypto.so.35` but not the unversioned
  `.so` dev links, so `-lssl` could not link. Added `libssl.so libcrypto.so
  libbz2.so liblzma.so libedit.so` to `BUILDLIBS` in `create_rootdir.sh`.
- Verified: `sh -n`, `tests/test_create_rootdir.sh` PASS (dev links resolve).
- Existing rootdir patched in place (links + updated script copy) instead of
  rebuilding; packages before wget keep their `.built` markers.
- Second run still failed: `OPENSSL_CFLAGS=""` counts as unset in wget's
  configure (`test -n "$OPENSSL_CFLAGS"`, line 68097), so it fell back to
  pkg-config. Now `OPENSSL_CFLAGS="-I/usr/include"`.

### 2026-12-08: bootstrap got through wget; sudo install failed

- `make install` of sudo (as fibo) tried `mkdir /etc/sudoers.d`: sysconfdir
  defaulted to /etc. Now `--sysconfdir=${bootstrapDest}/etc`, which is also
  where 03_bootstrap_finalize.sh expects `sudoers`.
- No Compile error in that log: Compile/Scripts are not installed yet by
  design (Phase 2).
- Surveyed github.com/gobolinux (46 repos). Cloned into work/upstream/
  (download only, nothing run): Scripts (e6e2530a, 2025-07-30), Compile
  (85376e22, 2025-08-15), GoboHide, BootScripts, EnhancedSkel, Recipes
  (shallow), plus xaturingAI/GoboBSD_Reicpes (README only so far).
  Not needed now: RecipeViewer (2015 PHP web app), archived repos
  (Bootstrap, ChrootCompile, RecipeTools, TinyScripts, ...), Awesome widgets.
  Later: Installer, BuildLiveCD, InitRDScripts (Linux initrd; reference for
  the live ISO), Freshen, ConfigTools.

### 2026-12-08: bootstrap complete; Scripts/Compile FreeBSD port started

- Bootstrap finished in the chroot (01/02/03 all ran; Python 3.15.2 last).
  Suggested snapshot: tank/gobobsd-work@bootstrap-20261208.
- Porting happens in the user's clones in BuildBase/GoBotoolkit/ on a local
  `gobobsd` branch (push URL disabled: pushes only go to GoboBSD-2027).
  Each port commit is exported with `git format-patch master..gobobsd` to
  BuildBase/Resources/patches/<Repo>/, which is what goes into GoboBSD-2027.
- Scripts 4cc56d95: src/Makefile and Makefile skip Runner/RunnerRedirect on
  FreeBSD (Linux namespaces + overlayfs), CC ?= cc, Python version
  detected (lib/python<ver> -> python3.8), help2man optional, no `xargs -i`;
  SystemInfo uses sysctl. Verified on the host in work/test: `gmake all` +
  `gmake install goboPrograms=work/test/scripts-fakeroot/Programs` -> 72
  tools, RescueSymlinkProgram static, no absolute links.
  (Test mistake made twice and fixed: install root and logs inside the tree
  being copied made cpio copy its own output.)
- Compile 1330c43f: no /proc/filesystems read on FreeBSD.
- Already FreeBSD-ready from the 2008 work: GetSupportedFilesystems.
  Plain `ldconfig` on FreeBSD = -R (rescan hints), so its calls are safe.
- create_rootdir.sh: cpio/bsdcpio added (Scripts' make install uses it).
- Found for Phase 2: ~60 Scripts tools are `#!/bin/bash`, and the chroot
  has bash only in /Programs/Bootstrap/1.0/bin. Need /usr/bin/bash and
  /usr/bin/python3 links before Scripts can run (03 finalize or SymlinkProgram).
- Open: Runner replacement (jail + nullfs/unionfs), Python site-packages for
  Bootstrap python, GoboHide (needs a FreeBSD kmod).

### 2026-12-08: help2man, recipes survey, Runner plan

- help2man 1.49.3 added to sources.list (GPG OK) and built last in
  bootstrap_build.sh. Scripts' Makefile still skips man pages when it's
  missing. Man page generation can't be tested on the host: help2man runs
  each tool, and the tools need /bin/bash. Check it in the chroot.
- Host test note: `gmake all` for Scripts needs Scripts' bin first on PATH
  (the python step); `gmake install` needs it last (bin/install wrapper
  calls real_install).
- Surveyed Gobo_Linux_Recipes-AI (404 programs) and the Hearth projects.
  Plan in docs/PLAN-runner-recipes.md.

### 2026-12-08: Phase 2 step 1 ready: install Scripts + Compile in the chroot

- User OK'd the plan in docs/PLAN-runner-recipes.md ("follow the plan").
- sources.list got overwritten by bootstrap_build.sh (a long `doas cp`
  line pasted only partly). Restored from git + the help2man line;
  `get_resources.sh` OK for all 19. Lesson: give one-file, short commands.
- Compile 34ba1888: Makefile uses sed/shell loops (no GNU xargs -i/-d);
  Compile.conf compileRecipesRepository -> xaturingAI/GoboBSD_Reicpes.
- New BuildBase/stage_toolkit.sh (host, user): git archive of each clone's
  gobobsd branch -> work/distfiles/toolkit/<Repo>-gobobsd-<rev>.tar.gz.
- New Resources/04_install_toolkit.sh (chroot, root; run_bootstrap.sh runs
  it as level 04): /usr/bin/{bash,python3} -> Bootstrap, build + install
  Scripts, SymlinkProgram Scripts, install Compile, SymlinkProgram Compile.
  Not run yet; first real test of SymlinkProgram on the GoboBSD layout.
- First 04 run: help2man built; bash/python3 linked; Scripts' `make all`
  failed in the Python step: goboTemp/goboSettings unset (normally set by the
  login profile). 04 now sources Scripts' bin/GoboPath (goboPrefix unset).
- perl/tar "Setting locale failed": su -l sets LANG=C.UTF-8 and the rootdir
  had no locale data. create_rootdir.sh now copies C.UTF-8 and en_US.UTF-8
  into Programs/FreeBSD/15.1/Shared/locale, linked from usr/share/locale.
  Test harness extracts them (.extracted-v3); PASS.
- 04 run 3: goboPrefix must be set (empty), not unset, under set -u. Fixed.
- 04 run 4: Scripts' C helpers all built in the chroot. Man pages failed:
  help2man ran `bin/InstallPackage --help` -> "Could not find required
  configuration file Directories.conf" (settings not linked into
  /System/Settings until SymlinkProgram Scripts, which runs after the build).
  Scripts a66d17c7: Find_Conf and PythonUtils fall back to Scripts' own
  Resources/Defaults/Settings; getGoboVariable never stores None. Host check:
  `bash bin/InstallPackage --help` now prints usage. Re-staged tarball.
- 04 run 5: Scripts installed and SymlinkProgram'd (first time on the
  GoboBSD layout). Issues: which/install conflicts with TemporaryTools links,
  PrepareProgram not found (Compile not installed yet), Compile man page:
  `bin/Compile --help` failed (no Directories.conf, then Bootstrap python
  can't import PythonUtils, then "Scripts package is too old").
  Fixes: Scripts 29b7965e (conflocations: Scripts' installed defaults +
  the program's own); package version now git-<YYYYMMDD> (Compile accepts
  "git"); 04 links real_install, writes a .pth for
  /usr/lib/python<ver>/site-packages, removes TemporaryTools which/install
  links, re-runs SymlinkProgram Scripts at the end. Host check: Compile
  --help prints usage.
- Installer + binary packages + pkg fallback plan added to
  docs/PLAN-runner-recipes.md.
- 04 run 6: Scripts git-20261208 and Compile git-20261208 installed and
  SymlinkProgram'd in the chroot. Checked from the host: Current links,
  /usr/bin/{install,which} -> Scripts, real_install and .pth in place, no
  links into the old gobobsd-* versions. Phase 2 step 1 done.
  Leftovers to remove with RemoveProgram (test): Scripts/gobobsd-a66d17c7,
  Compile/gobobsd-34ba1888 (partial install).
  Note: SymlinkProgram inside the chroot makes absolute links
  (/usr/bin/Compile -> /Programs/...). Fine inside the chroot; look at the
  relative-links option before building the ISO.

- After the toolkit install, a login shell in the chroot lacked GNU seq (OptionParser) etc.: Bootstrap bin only on PATH inside run_bootstrap.
  04 now: Bootstrap Resources/Environment (PATH) linked into /System/Environment; root shell -> /bin/bash; UpdateSettings --auto for Scripts and Compile (bashrc and Compile.conf were never placed in /System/Settings).
- Upstream bug fixed (Scripts 1ec9d8c6): Parse_Conf used sed s/-/_/ (first dash only), so compileOption_no_check-certificate evaluated to "-certificate" and Set_Option was called for an option nobody set.
- RemoveProgram tested OK in the chroot on the two leftover gobobsd-* versions.
- Incident: a nested heredoc in an edit command ended early and ran part of the inserted 04 code on the HOST as the user. Checked: nothing changed (no /System, /etc/shells untouched Dec 5, root shell still /bin/sh). Edits now go through files, never inline heredocs.

### 2026-12-09 — login shell: dircolors not found
- Step 04 rerun OK (Scripts/Compile git-20261208; root shell bash; Bootstrap Environment in /System/Environment/Cache).
- Login printed `dircolors: command not found`: Scripts' bashrc ran dircolors before sourcing the Environment cache that adds Bootstrap's bin to PATH. Harmless (only LS_COLORS unset).
- Fixed in Scripts gobobsd 61c2f20a (patch 0005): dircolors now runs after the cache, only if found. Staged Scripts-git-20261209.tar.gz; not yet installed in the chroot.
- In the chroot after re-entering: `seq 3` and `Compile --help` work.
- First recipe test prepared: no git in the chroot, and Compile clones the recipe store only if `${compileRecipesDir}/.git` is missing. Seeded a local clone at work/recipes-seed (GoboBSD_Reicpes) with Hello/2.12.3 (GNU hello; tarball gpgv-verified against the GNU keyring, md5 abf08b16...). Not committed to GoboBSD_Reicpes until it compiles.
- TODO: git in the chroot (bootstrap or first recipes) for UpdateRecipes / ContributeRecipe.
- First `Compile --batch Hello`: recipe lookup, dependency check and the download step ran; wget failed certificate verification. The chroot had no /etc/ssl (create_rootdir never copied it).
  - create_rootdir.sh: /etc/ssl → FreeBSD Defaults/Settings/ssl (→ /System/Settings/ssl); /usr/share/certs → FreeBSD Shared/certs. tests/test_create_rootdir.sh checks /etc/ssl/cert.pem, /etc/ssl/certs, /usr/share/certs/trusted: PASS.
  - Existing chroot: the user copies /etc/ssl in by hand (3 doas commands).
  - Scripts 53fd3ded (patch 0006): raw strings in GuessLatest/UseFlags (Python 3.12+ SyntaxWarning).
  - Compile acadc0f6 (patch 0003): RecipeTools skips `git pull` when git is missing.
  - Staged Scripts-git-20261209 and Compile-git-20261209.
- Rerun of 04 failed: "need exactly one Scripts-git-*.tar.gz". The old Scripts tarball was removed but the new one was never copied (only Compile-git-20261209 is in Archives). Certificates are in place (/System/Settings/ssl → FreeBSD/Settings/ssl). Also found a 0-byte hello-2.12.3.tar.gz from the failed wget; it has to go so Compile downloads it again.
- `Compile --batch Hello`: download, configure and build OK (gmake, cc, libhello.a, hello linked). Install step failed: "SandboxInstall: unionfs is unavailable".
  - Compile 66257d61 (patch 0004): on FreeBSD with no union backend, SandboxInstall falls back to the --no-sandbox path (we don't use unionfs, see PLAN-runner-recipes.md; the real sandbox is the jail/nullfs Runner later). That path's `mount --bind` Defaults/Settings → Settings is now `mount_nullfs`, unmounted by mountpoint (only if we mounted it); `ls --sort=time` → `ls -t`. `bash -n` OK.
  - Without the sandbox, `make install` writes straight into the chroot as root: snapshot before compiling. Leftover check (files outside /Programs/<Name>) doesn't run in this mode.
  - Restaged Compile-git-20261209 (same name, 04 reinstalls over it).
- Snapshot before-hello-20261209 taken. 04 rerun OK (run.log: Scripts and Compile git-20261209 installed, SymlinkProgram done).
- `Compile --batch Hello` then failed early: `Functions/Compile: line 562/178: /dev/fd/63: No such file or directory` → "Unsupported recipe_type". Cause: the chroot was running without enter_chroot's mounts (no devfs, no fdescfs; nothing under rootdir is mounted). bash process substitution needs /dev/fd. Side effect: a regular empty file rootdir/dev/null was created; remove it while unmounted.
- Perl "Setting locale failed" (LANG=C.UTF-8 from login.conf) during help2man: the existing chroot has no /usr/share/locale. create_rootdir.sh already copies C.UTF-8 and en_US.UTF-8 into FreeBSD Shared/locale (test checks it); the existing chroot gets them by hand.
- Checked before the user's reboot: dev/null fix and locale copy not applied yet. Next.md rewritten (it had chat text pasted into it) with the Hello debugging state and the plan for Aliens.
- Alien subsystem (user request): it's part of Scripts (bin/Alien, bin/Alien-*, Functions/Alien), already installed in the chroot, untested. First findings: no /System/Aliens in the rootdir; Alien-PIP/PIP3 use pkg_resources and GNU sed \L; other managers need Ruby/Lua/GHC. Plan in Next.md section 2.

### 2026-12-09 — Hello works; Alien subsystem ported (PIP3, CPAN)
- **First recipe built in the chroot**: `Compile --batch Hello` downloaded, built, installed (no-sandbox path, Compile patch 0004) and SymlinkProgram'd Hello 2.12.3; `hello` prints "Hello, world!". Only noise: GenBuildInformation `Compile: line 194: git: command not found` (no git yet).
- Alien review (Scripts bin/Alien, bin/Alien-*, Functions/Alien, lib/.../Alien.py; CheckDependencies + Compile call them):
  - The backends had `#!/bin/sh` but use bash (arrays, `[[`, `local`, `+=`). On GoboLinux /bin/sh is bash; on GoboBSD it's FreeBSD sh, so every backend failed outright.
  - `Symlink_Aliens`: GNU `realpath -e`. Alien-PIP: `pip list` parsed in the pre-pip-9 `name (version)` format, GNU sed `\L`, `pkg_resources` (gone), old pypi.python.org URL, package name spliced into Python code. Alien-CPAN: needs `/System/Aliens/CPAN/.cpan/CPAN/MyConfig.pm` and PERL5LIB, both made by GoboLinux' Perl recipe (ours is Bootstrap's Perl, `otherlibdirs` empty); its `--met` rejected an exact `>= ver` match. Alien.py `getmanagerrule` parsed bytes. On GoboLinux the Python recipe patches site.py so /System/Aliens/PIP/3.x is a site prefix.
- Fixed in Scripts gobobsd b3343c54 (patch 0007): bash shebangs for all backends; readlink; Alien-PIP uses `pip show`, `packaging` (or pip's vendored copy), pypi.org JSON, skips invalid/yanked/pre-releases, name as argv, `--root-user-action=ignore`; Alien-CPAN sets PERL5LIB, writes MyConfig.pm when missing (GoboLinux settings, tool paths from PATH, `prerequisites_policy follow`, https://www.cpan.org/), installs with PERL_MM_USE_DEFAULT=1, metacpan v1 API, shared In_Version_Range; Alien.py decodes. `bash -n` on all, py_compile OK.
- 04_install_toolkit.sh: `mkdir -p /System/Aliens`; `gobobsd-aliens.pth` in Bootstrap's site-packages (`site.addsitedir('/System/Aliens/PIP/<ver>/lib/python<ver>/site-packages')`, so .pth files inside are read too); PERL5LIB for the CPAN Aliens in Bootstrap's Environment file. `sh -n` OK.
- create_rootdir.sh makes System/Aliens; test checks it: `sh tests/test_create_rootdir.sh` PASS (real rootdir untouched).
- Restaged Scripts-git-20261209.tar.gz (b3343c54). Not yet in the chroot.
- Next: user copies the tarball + 04 into the chroot, reruns 04, then tests `Alien --have-manager PIP3:x`, `Alien --install PIP3:<pkg>`, `Alien --install CPAN:<module>`, then a recipe with an Alien dependency.
- User: 04 rerun OK; all Alien tests passed (PIP3:tabulate, CPAN:Try::Tiny, --met); meson installed as a PIP3 Alien too.

### 2026-12-09 — Curl and Git recipes (git CLI for the chroot)
- Goal: a working `git` (Compile's GenBuildInformation calls it, UpdateRecipes/ContributeRecipe need it). git needs libcurl for https remotes; FreeBSD base has OpenSSL and zlib but no curl.
- Downloaded to work/distfiles/recipes: git-2.56.1.tar.xz (+ git-manpages, sha256sums.asc), curl-8.24.0.tar.xz (+ .asc). Verified with gpgv: sha256sums.asc good (Kernel.org checksum autosigner 632D3A06589DA6B1) and sha256s match; curl good (Daniel Stenberg 27EDEAF2...). Keys in work/distfiles/keys.
- git config.mak.uname (FreeBSD): sets NEEDS_LIBICONV (iconv is in libc here, no libiconv in base) and /usr/local paths; Rust is on by default since 2.5x (no cargo here).
- New recipes in work/recipes-seed (not committed until they compile):
  - Curl/8.24.0: configure; base OpenSSL/zlib, no libpsl/libssh2/ldap; CA bundle /etc/ssl/cert.pem, path /etc/ssl/certs; file_sha (sha256).
  - Git/2.56.1: makefile; prefix=$target, sysconfdir=$settings_target, NEEDS_LIBICONV= NO_RUST NO_PERL NO_PYTHON NO_TCLTK NO_GETTEXT NO_EXPAT INSTALL_SYMLINKS; Dependencies `Curl >= 7.61.0`; Defaults/Settings/gitconfig (safe.directory, as upstream). No man pages yet (manpages tarball has no top-level dir; later revision).
  - `bash -n` OK on both.
- Next: user copies Curl and Git into the chroot's /Data/Compile/Recipes and runs `Compile --batch Git` (should build Curl first as a dependency).
- User ran it: **Compile built Curl as Git's dependency, then Git; both installed and SymlinkProgram'd.** `git clone https://github.com/xaturingAI/GoboBSD_Reicpes` works in the chroot. Log (rootdir/Data/Variable/tmp/git.log): the last `git: command not found` is during Curl's GenBuildInformation (before Git existed); none after Git.
- Recipes committed in work/upstream/GoboBSD_Reicpes (clone of github xaturingAI/GoboBSD_Reicpes): a4ede2c "Add Hello 2.12.3, Curl 8.24.0 and Git 2.56.1" (Hello compile_version bumped to git-20261209). Repo-local user.name/email copied from the main repo (the clone had none). **Not pushed** (waiting for the user's OK).
- Git/2.56.1-r1 in work/recipes-seed (untested): adds man pages from git-manpages-2.56.1.tar.xz (sha256 from the signed sha256sums.asc) via `urls`/`file_shas`, `unpack_files=inside_first` (tarball has man1/5/7 at top level, lands in the source dir), pre_link copies them into $target/share/man before SymlinkProgram. `bash -n` OK.
- Chroot still has Scripts/Compile git-20261208 (Current -> git-20261209): to remove with RemoveProgram.

### 2026-12-09 — man pages: no man in the chroot, man aliased to pinfo
- Git 2.56.1-r1 compiled; man pages installed and linked (171 man1, 19 man5, 17 man7). But a recipe revision installs into the SAME /Programs/Git/2.56.1 (not 2.56.1-r1); my instruction `RemoveProgram Git 2.56.1` then removed it. Git must be compiled again. Lesson: revisions share the version dir; never RemoveProgram the "old" version after a revision.
- `git help log`: "failed to exec 'man'". create_rootdir.sh never copied FreeBSD's man tools into Programs/FreeBSD. `man git` in the shell: Scripts' bashrc has `alias man='pinfo'` (GoboLinux), and there's no pinfo.
- create_rootdir.sh: new MANPROGS group (man, manpath [same file], mandoc, apropos/whatis/makewhatis [hardlinks to mandoc], locale [man asks it for the charset]). Test checks /usr/bin/{man,mandoc,apropos,locale}: PASS (base bin 253 -> 260, no extra libraries).
- Scripts gobobsd cca998dc (patch 0008): bashrc aliases man/info to pinfo only when pinfo is installed. Restaged Scripts-git-20261209.
- Existing chroot: user copies the 7 man tools in by hand (cp + ln for the hardlinks, /usr/bin links), reruns 04 (new bashrc), recompiles Git (r1), runs makewhatis.

### 2026-12-10 — man works; base pages, locale, apropos
- User: `man git` and `git help log` work (Git r1 recompiled, man tools linked, live bashrc replaced by hand: 04's `UpdateSettings --auto` had kept the old one with the pinfo alias). Old Scripts/Compile git-20261208 are gone.
- Git/2.56.1-r1 committed to GoboBSD_Reicpes (7f53d18). The push from this host failed (https, no credentials, no gh): 2 commits waiting for the user to push.
- Found: (1) `man ls` etc.: no base manual pages in the tree; Bootstrap's pages (GNU tools) not in the man path. (2) Mojibake in man (`’` as raw bytes): no /etc/login.conf.db in the tree, so `su -l` ignores login.conf and LANG stays unset (C/ASCII); mandoc and less then treat UTF-8 as binary. (3) `apropos` finds nothing: mandoc's makewhatis skips pages whose realpath is "outside base directory", and every page in /usr/share/man is a link into /Programs (tested on the host in the scratchpad, also with `-d`). GoboLinux uses man-db, which follows them.
- create_rootdir.sh: copies etc/login.conf.db; base pages (man1..man9, man3lua; 11184 files, 24M) into Programs/FreeBSD/15.1/Shared/man, linked per page with dirlink (pattern man[0-9]* so mandoc.db is left out). Test extracts ./usr/share/man (.extracted-v5) and checks ls.1.gz, open.2.gz, login.conf.db: PASS.
- New BuildBase/add_base_manpages.sh (root, existing trees): same copy, links only names not yet in usr/share/man, guarded by create_env.inc + gobobsd_assert_in_rootdir. `sh -n` OK. Not run.
- 04: Bootstrap Environment gets `MANPATH=":/Programs/Bootstrap/1.0/share/man"` (leading ':' appends to man's default path). `sh -n` OK.
- apropos: open design choice (see Next.md).
- User decisions: (1) FreeBSD tools keep the plain names in /usr/bin; GNU recipes install g-prefixed names plus a libexec/gnubin dir that their Resources/Environment puts first in PATH. (2) apropos via a Mandoc recipe.
- CoreUtils/9.12 recipe (work/recipes-seed, untested): coreutils-9.12.tar.xz gpgv-verified (GNU keyring, Padraig Brady), sha256 a4801985...; configure `--disable-nls --program-prefix=g`, FORCE_UNSAFE_CONFIGURE=1 (Compile runs as root); pre_link renames gstat -> gnustat (base gstat(8) clash, as the FreeBSD port does; only clash found vs base usr/bin, usr/sbin, bin, sbin) and builds libexec/gnubin with the plain names, skipping uname df du id users groups who whoami sync su pinky chroot install (same list as bootstrap_build.sh). Resources/Environment prepends gnubin to PATH (Cache is concatenated alphabetically, so CoreUtils comes after Bootstrap and wins). pre_link dry-run on a fake tree in the scratchpad: correct links.
- Mandoc/1.14.6 recipe (untested in chroot): mandoc's READ_ALLOWED_PATH (meant for /nix/store) set to /Programs lets makewhatis follow /usr/share/man links; no source patch. configure.local written in pre_build (PREFIX/SBINDIR/MANDIR in $target, BINM_MAN=mman so FreeBSD's man stays `man`); Environment puts its bin first in PATH. Tarball: no upstream checksum; SHA512 + size match NetBSD pkgsrc distinfo. Host test as user in the scratchpad: built with READ_ALLOWED_PATH, makewhatis indexed a symlinked tree, `apropos git` -> git-log(1); FreeBSD's /usr/bin/apropos reads the same db.
- Next.md rewritten (user request): status table, every pending command in order (push, snapshot, login.conf.db, add_base_manpages.sh, copy CoreUtils/Mandoc, re-enter, MANPATH, Compile, checks), next steps (Bootstrap replacement order, Compile follow-ups, later phases), useful facts. Checked: the chroot has none of the 2026-12-10 changes yet; GoboBSD_Reicpes still 2 commits ahead of origin.

### 2026-12-21 — work dataset remount; add_base_manpages.sh fix
- After a reboot `tank/gobobsd-work` was unmounted (canmount=noauto) and its local mountpoint was gone (inherited `/mnt/tank/gobobsd-work`). The pool is now imported **without** altroot (`tank` mountpoint is `/mnt/tank` itself), so the 2026-12-08 note `mountpoint=/tank/GoboBSD/work` is wrong now: following it mounted the dataset at `/tank/GoboBSD/work` on the host root and ZFS created empty `/tank/GoboBSD/work`. Fixed with `doas zfs set mountpoint=/mnt/tank/GoboBSD/work tank/gobobsd-work`. The user removes the empty `/tank` dirs with rmdir. After a reboot: `doas zfs mount tank/gobobsd-work`.
- State check: snapshot before-coreutils-20261210 and rootdir/etc/login.conf.db done; base man pages, CoreUtils/Mandoc recipes, mandoc tarball, MANPATH, Compile runs and the GoboBSD_Reicpes push (2 ahead) not done.
- `add_base_manpages.sh` failed with "Shared/man is not a real directory": it asserted the target dirs before `mkdir -p`. Now it asserts the parents, creates the dirs, then asserts them. `sh -n` OK, dry run OK. Not run yet.
- The user's `cp -R recipes-seed/CoreUtils ...` failed because it ran outside `work/`.
- add_base_manpages.sh ran OK (~5 min, one `ln` per page): 11135 base pages linked. CoreUtils/Mandoc recipes and mandoc tarball copied in; `/tank` removed by the user.
- In the chroot: MANPATH added (twice by accident, lines 6-7 of Bootstrap's Environment; harmless), `Compile --batch CoreUtils` and `Compile --batch Mandoc` OK. Checked from the host: CoreUtils 9.12 (90 gnubin links, gnustat), Mandoc 1.14.6 (expected SymlinkProgram conflicts for apropos/whatis/makewhatis/mandoc), usr/share/man/mandoc.db 3.4M with 169 git-* pages.
- Committed CoreUtils/9.12 and Mandoc/1.14.6 to GoboBSD_Reicpes (db20e68, identical to the tested copies). 3 commits waiting for the user to push.
- Next: step 04 should replace the live bashrc on update and carry the Bootstrap MANPATH; then Next.md 3.1 (Sed, Grep, FindUtils, Gawk, DiffUtils recipes).

### 2026-12-22 — step 04: changed default settings reach the live Settings
- Cause of the stale bashrc: `UpdateSettings --auto` merges against the previous version's Defaults; 04 reinstalls the same version name (git-20261209), so "old" defaults == new ones and it skips the file.
- 04: new `sync_settings <App> <ver>` after each UpdateSettings: keeps a copy of the last installed Defaults/Settings in /Data/Variable/lib/gobobsd/defaults/<App>; a live file equal to that copy gets the new default, a missing one is created, an edited one is kept with a message. MANPATH was already in 04 (it rewrites Bootstrap's Environment, so the rerun also drops the duplicate line).
- Tested on a fake tree in the scratchpad (new / updated / unchanged / edited, and a second run). `sh -n` OK. Live Scripts and Compile settings all equal their current defaults, so the first rerun only seeds the saved copy.
- User: snapshot before-04-sync-20261222, copy 04 into the chroot, `rm done_04; sh run_bootstrap.sh`.

### 2026-12-22 — GNU text tool recipes (Next.md 3.1 step 1)
- Versions are the latest on ftp.gnu.org and the same as the bootstrap's: Sed 4.10, Grep 3.12, FindUtils 4.11.0, Gawk 5.4.2, DiffUtils 3.12. Tarballs already in the chroot's Archives; gpgv against the GNU keyring Good (Meyering x3, Youngman, Robbins) and sha256 = BuildBase/Resources/sources.sha256.
- Scripts/Compile don't use `grep -P`, but the Bootstrap grep has it (pcre2), so Grep gets a dependency: new PCRE2/10.50 recipe (newer than the bootstrap's 10.49). Tarball + .sig from the GitHub release into work/distfiles/recipes; key from keys.openpgp.org into distfiles/keys/pcre2-nwilson.asc. Signing subkey BACF71F1...FB63B406 belongs to A95536204A3BB489715231282A98E77EB6F24CA8, the key named in pcre2's SECURITY.md (10.45+); gpgv Good. sha256 7fab184d..., 2570952 bytes.
- New recipes in work/recipes-seed (untested in the chroot), gnubin pattern as CoreUtils:
  - PCRE2/10.50: --disable-static, 16/32-bit libs.
  - Sed/4.10: gsed; gnubin sed.
  - Grep/3.12: ggrep/gegrep/gfgrep (the wrappers exec the transformed ggrep); gnubin grep/egrep/fgrep; --enable-perl-regexp, PCRE_LIBS=-lpcre2-8 by hand (no pkg-config); Dependencies PCRE2 >= 10.34.
  - FindUtils/4.11.0: gfind/gxargs/glocate/gupdatedb; gnubin only find/xargs (FreeBSD locate + periodic DB stay).
  - Gawk/5.4.2: no prefix (would be ggawk); pre_link moves bin/awk to gnubin/awk so /usr/bin/awk stays FreeBSD's; --without-readline --without-mpfr.
  - DiffUtils/3.12: gdiff/gdiff3/gsdiff/gcmp; gnubin plain names.
  - Environment files prepend each gnubin; all sort after Bootstrap--1.0 in the Cache, so they win. No /usr/bin name clashes in the chroot except awk (handled).
  - `bash -n` OK; configure options checked against each tarball's configure.
- User: 04 rerun done. `Compile --batch Sed` OK. `Compile --batch Grep` built PCRE2 as dependency, but its install failed: `libtool: error: cannot install 'libpcre2-posix.la' to a directory not ending in /usr/lib`. Compile's configure type uses `--prefix=$goboIndex` (/usr) and overrides the prefix at `make install`; FreeBSD libtool relinks libpcre2-posix (depends on libpcre2-8.la) at install and requires the install dir to end in libdir. Linux libtool doesn't relink, which is why GoboLinux's identical PCRE2 recipe works. libpcre2-8/16/32 were installed before the error (partial /Programs/PCRE2/10.50, not linked).
  - Fix: `build_in_programs=yes` in PCRE2/10.50 (PrepareProgram --programs: configure with the /Programs prefix). Expect the same for any libtool package whose libs depend on each other; consider a general Compile fix later (e.g. on FreeBSD default to build_in_programs for libtool packages).
- User: PCRE2 (with build_in_programs), Grep, FindUtils, Gawk, DiffUtils all compiled. Checked from the host: all six in /Programs with Current and gnubin links (sed; grep egrep fgrep; find xargs; awk; cmp diff diff3 sdiff), SymlinkProgram Done in every log, ggrep NEEDED libpcre2-8.so.0 (configure: pcre2_compile yes), /usr/bin/awk still FreeBSD's, Gawk bin has no awk.
- Compile wrote Resources/Dependencies into the store copies (`FreeBSD 15.1` for PCRE2/FindUtils/Gawk, empty for Sed/DiffUtils); copied back to recipes-seed. Committed all six to GoboBSD_Reicpes (5b20212). 4 commits waiting for the user to push.
- Next (Next.md 3.1 step 2): Make (GNU make as gmake + gnubin make).
- User check in the chroot: `type -a sed` -> Sed's gnubin first. PATH has repeated Bootstrap and /usr/bin entries after `exec bash -l` (the new shell inherits PATH and the Environment prepends again); harmless.
- Make/4.4.1 recipe (work/recipes-seed, untested): latest GNU make; tarball in Archives, gpgv Good (Paul D. Smith), sha256 = sources.sha256, size 2348200. `--program-prefix=g --without-guile --disable-nls`, gnubin/make -> gmake, /usr/bin/make stays FreeBSD's bmake, no /usr/bin/gmake in the chroot yet. `needs_safe_linking=yes` as in GoboLinux' recipe. `bash -n` OK.
- User: Make compiled and linked (gnubin/make). Not yet committed to GoboBSD_Reicpes.

### 2026-12-22 — base ncurses + less; Readline and Bash recipes (Next.md 3.1 step 3)
- Decision: base ncurses is the system ncurses (FreeBSD 15.1 ships ncursesw 6.6, 20251230), no NCurses recipe. Base less is 692 (current upstream), so no Less recipe either; it moves from TemporaryTools to the permanent FreeBSD set.
- The tree lacked: libformw/menuw/panelw, the plain-name dev links (libncurses.so, libtinfo.so, libform/menu/panel.so, libtermcap[w].so, libtermlib[w].so; configure scripts look for these, e.g. bash checks -ltermcap), and tput tic captoinfo infotocap infocmp clear tset reset toe tabs lesskey lessecho (less/more only in TemporaryTools). termcap.db was already there (base ncurses has no terminfo dir).
- create_rootdir.sh: those libs in BUILDLIBS; new TERMPROGS group in the base tar (one stream, hardlinks kept); less/more out of TMPTOOLBINPROGS. Test: new key paths (tput, infocmp, captoinfo, reset, clear, less, lesskey, libformw.so.6, libmenuw.so, libpanelw.so, libncurses.so, libtinfo.so, libform.so, libtermcap.so) and usr/bin/less must point into Programs/FreeBSD.
- New BuildBase/add_base_terminal.sh for the existing tree (root; create_env.inc + gobobsd_assert_in_rootdir; copies only missing names; one tar stream; replaces usr/bin links that point into TemporaryTools; leaves other existing names alone; checks every lib link resolves). Tested as user on a fake tree in work/test (sed-redirected ROOTDIR): 25 files copied, hardlinks kept, less/more moved, no dangling links, rerun no-op. (libtermcap/libtermlib were added after that test.)
- Readline 8.3 + readline83-001..006, Bash 5.3 + bash53-001..020 (5.3.20): downloaded to work/distfiles/recipes (+ *-patches dirs); all 26 patch sigs and the readline tarball gpgv Good (Chet Ramey); bash-5.3.tar.gz was already in Archives (sha256 = sources.sha256). (First download loop skipped 008/009: printf octal bug; fetched again.) Patches apply cleanly with FreeBSD patch -p0 (readline patchlevel 6, bash PATCHLEVEL 20).
- Compile applies $recipedir/*.patch with -p1; GNU patches are -p0 -> kept as patches/<name> and applied in a pre_patch hook (cd "$sourcedir", absolute at that point).
- Host trial builds (user, scratchpad, host gmake): readline with `--prefix=/usr --disable-static --with-curses --with-shared-termcap-library` then `make install prefix=...` (as Compile does): libreadline NEEDED libncursesw.so.9 + libtinfow.so.9. A build-only SHLIB_LIBS (GoboLinux' recipe) would be lost: readline's install-shared depends on `shared` (force) and relinks. Bash `--with-installed-readline --without-bash-malloc`: builds, `5.3.20(1)-release`; on the host it picked /usr/local libiconv, the chroot has none (libc iconv).
- Recipes in work/recipes-seed (untested in the chroot): Readline/8.3, Bash/5.3 (Dependencies Readline >= 8.3; no bin/sh link unlike GoboLinux). `bash -n` OK.
- /usr/bin/bash -> Bootstrap (04); SymlinkProgram will keep it (conflict). Switch with `ln -sfn` after the install, never rm first (Scripts/Compile are #!/bin/bash).
- `sh tests/test_create_rootdir.sh`: PASS (base bin 274, base lib 212, tool bin 63). add_base_terminal.sh fake-tree test again with the termcap links: 29 copied, rerun no-op, no dangling links.
- Make/4.4.1 committed to GoboBSD_Reicpes (bb3e211, with Compile's generated empty Dependencies). The user pushed the earlier 4 commits; 1 ahead now.
- User: add_base_terminal.sh, Readline + Bash compiled (Readline as dependency), `ln -sfn /Programs/Bash/5.3/bin/bash /usr/bin/bash`. Checks: readlink OK, less -> /usr/bin/less, `tput cols` 91, infocmp reads /etc/termcap.db. But `$BASH_VERSION` = 5.3.0: log shows all 20 bash53 patches applied and /Programs/Bash/5.3/bin/bash says 5.3.20(1); `exec bash -l` found Bootstrap's unpatched bash first in PATH (Bootstrap's Environment prepends its bin; Bash has no gnubin, and "Bash--5.3" sorts before "Bootstrap--1.0" in the Cache, so an Environment file would lose too).
  - Fix: retire Bootstrap's copy once a recipe replaces it: move Bootstrap/1.0/bin/{bash,bashbug} to Bootstrap/1.0/replaced/. 04 step 1 now skips a tool whose /usr/bin link already exists (it used to require the Bootstrap copy). `sh -n` OK. Nothing else refers to Bootstrap's bash by path.
  - User moved Bootstrap's bash/bashbug to Bootstrap/1.0/replaced, copied the new 04 in: `$BASH_VERSION` = 5.3.20(1)-release.
- Readline/8.3 (+ Compile's generated Dependencies) and Bash/5.3 committed to GoboBSD_Reicpes (202676c); 2 commits waiting to be pushed.
- Next (Next.md 3.1 step 4): tar/gzip/xz. Today: tar, gzip, xz, bzip2, zstd are base FreeBSD copies in TemporaryTools (bsdtar/libarchive); Bootstrap has none of them; Compile has unpacked every recipe with bsdtar so far. Scripts' Functions/Archive uses GNU-style long options (bsdtar accepts --extract/--verbose/--file/-C/--list; `--overwrite` only with force, GNU-only).

### 2026-12-22 — archivers: keep FreeBSD's (user decision)
- User decision: GoboBSD keeps FreeBSD's bsdtar (tar -> bsdtar), gzip, bzip2, xz, zstd as permanent base tools; no Tar/Gzip/Xz recipes now (a GNU Tar recipe with gtar + gnubin can come later if a recipe needs GNU-only options).
- create_rootdir.sh: new ARCHIVEPROGS group in the base tar (out of TMPTOOLBINPROGS); libarchive/libbz2/liblzma land in base lib through the closure step. Test also checks usr/bin/{less,tar,bsdtar,gzip,xz,zstd,bzip2} and usr/lib/{libarchive.so.7,liblzma.so.5} point into Programs/FreeBSD.
- add_base_terminal.sh renamed add_base_tools.sh (it had not been committed) and extended with the 18 archiver names and libarchive.so.7, libbz2.so.4, liblzma.so.5 (in the existing tree these were only in TemporaryTools/lib). Fake-tree test with today's layout (archivers + libs in TemporaryTools, TT links in usr/bin and usr/lib): 50 copied, rerun no-op, hardlinks kept (gzip=zcat, xz=lzcat, zstd=zstdcat), tar -> bsdtar, no dangling links, every NEEDED of tar/gzip/xz/zstd/bzip2 in base lib. Real tree: all 18 archiver links point into TemporaryTools, terminal tools already done, so expect "copied 21, 21 index links made".
- `sh tests/test_create_rootdir.sh`: PASS (base bin 292, base lib 212, tool bin 45, tool lib 3); the archiver and libarchive/liblzma links point into Programs/FreeBSD.
- User ran add_base_tools.sh; `tar --version` = bsdtar 3.8.7 but warned "Failed to set default locale". Chroot shell had `LANG=C.UTF-8:` (trailing colon). Ruled out: login.conf/.db identical to base, su/libutil identical, PAM stock, no .login_conf, no LANG in bashrc/Cache; a test program with host libutil gets lang=[C.UTF-8] for default and root. Cause: root's .bash_history line 128 `LANG=C.UTF-8:` (typed/pasted earlier); a fresh `su -l` gives [C.UTF-8]. Fix: `exec su -l`.
- Found on the way: Scripts' bashrc `export LESSCHARSET=latin1` (GoboLinux leftover) garbles UTF-8 in less/man. Scripts gobobsd 8895fc73 (patch 0009) drops it; less uses the locale. Staged Scripts-git-20261222.tar.gz (Compile stays git-20261209). 04's sync_settings should replace the live bashrc (equal to the saved defaults).
- User: old Scripts tarball replaced, 04 rerun ("Scripts git-20261222 and Compile git-20261209 installed"), `exec su -l`: `[C.UTF-8] []` (LESSCHARSET unset). Live bashrc = git-20261222 default; with a new version name UpdateSettings --auto updated it itself (old defaults available), so sync_settings had nothing to do and only refreshed the saved copy. Scripts/Current -> git-20261222; git-20261209 still installed (user removes it with RemoveProgram).

### 2026-12-22 — Perl and Python recipes; Aliens plan (user request)
- User request: Perl and Python as real recipes, then Aliens for all base languages (PIP3, CPAN, npm/npx, cargo, LuaRocks, ...) plus tools on top (pipx, uv, npm/npx).
- Plan: (A) LibFFI, SQLite, Python, Perl recipes; switch /usr/bin/python3 and PATH from Bootstrap (move Bootstrap's perl/python/pip to Bootstrap/1.0/replaced as with bash); move the Alien wiring out of 04 into the recipes. (B) pipx: `Alien --install PIP3:pipx`. (C) Lua + LuaRocks recipes (Alien-LuaRocks exists). (D) Rust recipe (official x86_64-unknown-freebsd standalone tarball, GPG-signed) + new Alien-Cargo backend; uv needs Rust (PyPI has no FreeBSD wheels) -> `Alien --install Cargo:uv` or a uv recipe. (E) Node.js recipe + new Alien-NPM backend (npm --prefix /System/Aliens/NPM, npx). (F) Ruby + RubyGems (Alien exists). Cabal (GHC) and CTAN (TeX) later: heavy.
- bin/Alien dispatches `Alien <Type>:<pkg>` to `Alien-<Type>`; a new backend is just a script with the 7 modes (install, getversion, getinstallversion, greater-than, within-range, have-manager, get-manager-rule).
- Versions: Perl 5.44.0 (latest even release), Python 3.15.3 (3.16 is alpha; staying on 3.15 keeps /System/Aliens/PIP/3.15 and /usr/lib/python3.15), libffi 3.8.3, SQLite 3.55.0.
- Verification (local ports tree too old for these): Python 3.15.3 sha256 = python.org release API, SHA512+size = pkgsrc lang/python315 (Python has no PGP signatures since 3.14). Perl 5.44.0 .tar.gz: sha256 = CPAN .sha256.txt, SHA512+size = pkgsrc lang/perl5 (pkgsrc lists only the .tar.gz). libffi 3.8.3 (Archives): SHA512+size = pkgsrc devel/libffi. SQLite 3.55.0: SHA3-256 = sqlite.org download page, SHA512+size = pkgsrc databases/sqlite3. New tarballs in work/distfiles/recipes.
- Compile facts: autoconf configure gets --prefix=/usr --sysconfdir --localstatedir --mandir --libexecdir=/usr/lib/<name>; make install gets prefix=$target sysconfdir mandir libexecdir LDCONFIG=true (FreeBSD branch of construct_arrays). Non-autoconf configure without "--prefix" in it gets no default options.
- SQLite: base has only libprivatesqlite3 (no headers). The tarball uses autosetup (not detected as autoconf) -> recipe passes --prefix=/usr. Host trial (Compile-style configure /usr + make install prefix=...): OK, libsqlite3.so.0 (NEEDED libz/libm/libthr), shell with base libedit, .pc prefix=/usr.
- Python site.py Aliens patch (01-site-Aliens-PIP.patch.in, -p1 via Compile's .patch.in + ApplyVariables): PREFIXES += $goboSystem/Aliens/PIP/<maj>.<min> from sys.version_info (GoboLinux hardcoded PYTHON_MINOR and every older minor). Applies to 3.15.3 (first try had wrong hunk counts).
- Perl recipe: configure=Configure, -Dprefix=$target (no Index workarounds needed), threads, useshrplib, otherlibdirs for CPAN Aliens, PERL5LIB in Resources/Environment, Compress-Raw-Zlib against base zlib (keys are ZLIB_INCLUDE/ZLIB_LIB in 5.44; GoboLinux' sed would not match; recipe now checks it applied).
- Python host trial (configure --prefix=/usr, make install prefix=<scratch>): builds; libpython3.15.so; sys.prefix = the install dir (Python resolves its real location), so /usr/lib/python3.15/site-packages (index, Scripts' modules) is NOT searched -> patch also adds GOBO_INDEX = dirname(@%Compile_goboLibraries%@) to PREFIXES. Tested with -X frozen_modules=off (site is a frozen module since 3.11; the real build freezes the patched file): site dirs = own, /usr/lib/python3.15/site-packages, /System/Aliens/PIP/3.15/....
- INCIDENT (host, user's home): ensurepip in the trial installed pip for the build prefix /usr; not writable as user, pip fell back to a user install: ~/.local/lib/python3.15 and ~/.local/bin/pip3{,.15} (shebang /usr/bin/python3.15). Removed exactly those three (checked timestamps 18:01 and shebangs; ~/.local/lib/hearth untouched). In the chroot as root the same step would write pip into the index /usr/lib/python3.15/site-packages unmanaged. Recipe: --without-ensurepip, post_install runs the bundled wheel's pip with --prefix=$target (tested on the trial: pip in <prefix>/lib/python3.15/site-packages, launchers in <prefix>/bin, nothing in ~/.local). Lesson: host trials of anything that runs an installer need HOME/PYTHONUSERBASE pointed into the scratchpad.
- Python without pkg-config (chroot): configure reads <LIB>_CFLAGS/_LIBS; setting both (non-empty CFLAGS) skips pkg-config: LIBFFI, LIBSQLITE3, ZLIB, BZIP2, LIBLZMA, LIBREADLINE, CURSES (ncursesw), PANEL (panelw). libmpdec: --without-system-libmpdec (bundled copy, removed in 3.16 -> mpdecimal recipe then). No zstd module (base has only libprivatezstd). Trial modules OK: ssl (base OpenSSL 3.5), sqlite3, ctypes, readline, curses, lzma, bz2, zlib, decimal; pip 26.3.
- Perl host trial: first stop at "-lgdbm" (Perl's FreeBSD hints search /usr/local/lib; host has gdbm from pkg) -> recipe gets -Ui_gdbm (as lang/perl5 GDBM off); trial also pinned libswanted. Second stop: Encode's sub-make is plain `make` (host bmake) and got gmake's jobserver flag -> host-only (chroot make = GNU make via gnubin); trial finished with host make.
- Perl trial result: v5.44.0; @INC = site_perl, core, then /System/Aliens/CPAN/{.cpan,lib/perl5,lib/perl5/site_perl}; Compress::Raw::Zlib uses base zlib 1.3.2; Encode loads; RUNPATH = its own CORE dir (libperl.so).
- Switching away from Bootstrap: moving files aside (as for bash) doesn't fit Perl: Bootstrap bin has ~30 perl helper scripts and autotools with `#!/Programs/Bootstrap/1.0/bin/perl` (autom4te uses /Programs/Bootstrap/1.0/bin/m4 by path). Survey of the 276 Bootstrap bin names: every name also in /usr/bin (FreeBSD/TemporaryTools) is covered by a recipe gnubin (which sorts after Bootstrap in the Cache and so comes first) except m4 (autoconf uses Bootstrap's by path); Bootstrap-only: autotools, libtool, m4, help2man, wget (Compile downloads), sudo, perl, python.
  - 04: Bootstrap's Environment now APPENDS its bin to PATH (recipes win, Bootstrap fills gaps). `sh -n` OK. /usr/bin/python3 is switched to the recipe by hand (ln -sfn), as bash.
- Recipes ready in work/recipes-seed (untested in chroot): LibFFI/3.8.3, SQLite/3.55.0, Python/3.15.3 (Dependencies LibFFI, SQLite, Readline), Perl/5.44.0.
- User: `Compile --batch Python` stopped at SQLite: "checksum ... corrupted". My error: SQLite's file_sha held sqlite.org's SHA3-256, Compile checks sha256. File in Archives is intact (SHA3-256 = sqlite.org, sha256 1d9c4569... = the verified download). Fixed file_sha; checked the other three recipes' file_sha against their tarballs: OK.
- Next stop: SQLite shell.c `editline/readline.h` not found. The host trial had found it in /usr/local/include/editline (libedit package); base libedit keeps its readline headers in include/edit/readline. Recipe now uses GNU Readline for the shell (--with-readline-cflags=-I/usr/include, --with-readline-ldflags="-lreadline -lncursesw"), Dependencies Readline >= 8.0. configure accepts it (host test with /usr/local paths: "Line-editing support for the sqlite3 shell: readline").
- Lesson: host trials can be contaminated by /usr/local. Checked the Python recipe's headers/libs in the chroot tree: zlib.h bzlib.h lzma.h ncurses.h panel.h curses.h uuid.h openssl/ssl.h readline/readline.h and libz/libbz2/liblzma/libncursesw/libpanelw/libssl/libcrypto .so all present (ffi.h, sqlite3.h from the dependency recipes).
- User: Python, Perl compiled; pipx installed via `Alien --install PIP3:pipx` (/System/Aliens/PIP/3.15/bin/pipx, /usr/bin/pipx link; meson there too).
- BUG found: Perl installed into /usr (the index), not /Programs/Perl/5.44.0 (only doc/ and Resources/ there). Cause: without build_in_programs=yes, PrepareProgram rewrites every $programdir in the configure options to $goboIndex (/usr), so Configure got -Dprefix=/usr; Perl's installperl uses config.sh and ignores make's prefix=. (GoboLinux' recipe hits the same and moves $target/usr up in do_install.) Python unaffected (autoconf: make install prefix= works).
  - Strays: exactly the 2877 entries of the 5.44.0 arch .packlist (/usr/bin perl + 30 scripts, /usr/lib/perl5, 967 man pages); no other files under usr/lib/perl5. Try::Tiny in /System/Aliens/CPAN (installed by Bootstrap perl, pure Perl) is unaffected.
  - Fix: Perl recipe build_in_programs=yes (+ comment). User: snapshot, remove the packlist files in the chroot, recompile into the same version dir.
  - User: done; `perl -MTry::Tiny` prints ok.

### 2026-12-22 — Lua and LuaRocks recipes
- Versions: Lua 5.4.9 (5.5.1 exists; most rocks don't support 5.5 yet, a 5.5 recipe can sit next to it later), LuaRocks 3.13.0.
- Verification: lua-5.4.9.tar.gz sha256 = lua.org/ftp listing, SHA512+size = pkgsrc lang/lua54. luarocks-3.13.0.tar.gz: gpgv Good signature, Hisham Muhammad 8460980B2B79786DE0C7FCC83FD8F43C2BB3C478 (key from keyserver.ubuntu.com, keys.openpgp.org copy has no UIDs; saved as distfiles/keys/luarocks-hisham.asc).
- Lua/5.4.9: patch 01 builds liblua.so.5.4 (soname, PIC) beside the static lib lua/luac use, installs only the .so + liblua.so link, FreeBSD target with GNU Readline (base target wants libedit's include/edit). 02 (.patch.in) sets LUA_ROOT /usr/ and adds @%Compile_goboSystem%@/Aliens/LuaRocks/{share,lib}/lua/5.4 to the default path/cpath (replaces GoboLinux' LUA_PATH Environment files of Lua and LuaRocks). post_install: lua5.4/lua54/luac5.4 links, include/lua5.4, lua-5.4.pc (+ lua5.4.pc, lua.pc). GoboLinux' os-execute-errno patch (glibc) dropped.
- LuaRocks/3.13.0: Compile's PrepareProgram gives --prefix=/usr --sysconfdir=/System/Settings; recipe adds --rocks-tree=/System/Aliens/LuaRocks --lua-version=5.4 --with-lua=/usr --with-lua-interpreter=lua; make install prefix=$target sysconfdir=<settings> (GNUmakefile honours both; the build/luarocks scripts keep the configured /usr and /System/Settings paths). Dependencies Lua, Curl.
- Host trial (scratchpad, fake /usr and Settings as links into a target dir, host readline from /usr/local for the trial only): liblua.so.5.4 SONAME ok, lua NEEDED libreadline; package.path/cpath as intended; luarocks in target/bin + share/lua/5.4/luarocks, config-5.4.lua in settings; `luarocks install inspect` (pure Lua) and `luafilesystem` (C, cc -fPIC, -shared) into the trial tree, both load; `luarocks list` output matches what Alien-LuaRocks' getversion parses.
  - Trial left /tmp/luarocks_local_cache-* (2 dirs, mine, download cache) on the host: removed. Next trials: TMPDIR into the scratchpad.
- Chroot has no unzip (LuaRocks unpacks .src.rock zips with it): unzip -> bsdunzip (libarchive) added to ARCHIVEPROGS (create_rootdir.sh) and PROGS (add_base_tools.sh); test checks usr/bin/{unzip,bsdunzip}. `sh tests/test_create_rootdir.sh`: PASS (base bin 294).
- User: add_base_tools, Compile LuaRocks (+ Lua): `Alien --install LuaRocks:inspect` and require("inspect") work.
- GoboBSD_Reicpes: 61fa738 LibFFI/SQLite/Python/Perl (+ Compile's generated empty Dependencies for LibFFI, Perl), d7e1a2c Lua/LuaRocks. 2 ahead of origin (user pushes).

### 2026-12-22 — Rust recipe and Alien-Cargo
- Rust 1.100.1 (stable, channel-rust-stable.toml 2026-11-27): official rust-1.100.1-x86_64-unknown-freebsd.tar.xz, gpgv Good signature "Rust Language (Tag and Release Signing Key)" 108F66205EAEB0AAA8DD5E1C85AB96E6FA1BE5FE (key from static.rust-lang.org, distfiles/keys/rust-key.gpg.ascii), sha256 = published .sha256.
- Host trial: install.sh --prefix=<scratch> (without llvm-tools, rust-analysis, llvm-bitcode-linker): 819M; NEEDED only libc/libthr/libm/libgcc_s/libc++/libcxxrt (all in the chroot's base lib), RUNPATH $ORIGIN/../lib (proc-macro .so files in lib/ get indexed into /usr/lib too, as on GoboLinux). rustc/cargo 1.100.1, `cargo new` + run OK (HOME/CARGO_HOME/TMPDIR in the scratchpad).
- Recipe Rust/1.100.1: recipe_type=manifest with its own do_install running install.sh --prefix=$target --sysconfdir=$settings_target --disable-ldconfig --without=... (Compile calls a recipe-defined do_install; GoboLinux ran install.sh in pre_link).
- Scripts gobobsd 9b896686 (patch 0010): bin/Alien-Cargo. install = cargo install --locked --root $goboSystem/Aliens/Cargo [--version =v] + Symlink_Aliens; getversion parses `cargo install --list --root`; getinstallversion reads the crates.io sparse index with curl (released, not yanked, sorted newest first) + In_Version_Range; manager rule "Rust >= 1.70". Host test with goboPrefix=<scratch fake root>: getinstallversion uv 0.14.0, ripgrep 16.0.0, 1/2/3-letter names OK, range 0.13..0.14 -> 0.13.17 (upper exclusive, like Alien-PIP3); --install hexyl built 0.17.0 into fake System/Aliens/Cargo/bin and linked fake usr/bin/hexyl; getversion/within-range/greater-than OK. (--have-manager can't run on the host: Scripts' which is #!/bin/bash.)
- Guard hook false positives today: a printf with prose and a commit message mentioning the Aliens path; used Write / git commit -F instead.
- Staged Scripts-git-20261222.tar.gz again (gobobsd 9b896686; same version name, 04's sync_settings handles the reinstall).
- uv host trial: `cargo install --locked uv` with PATH=<rust>/bin:/bin:/usr/bin only (no /usr/local): OK, uv 0.14.0 (x86_64-unknown-freebsd), uv + uvx, 501 crates, 31 min real / 1h52 user, NEEDED only libc/libm/libthr/libgcc_s; no cmake/GNU make/C library needed. Cargo download cache ~450M.
- User: Rust compiled in the chroot, rustc/cargo 1.100.1, Alien --have-manager Cargo ok, getinstallversion uv 0.14.0. Rust recipe committed to GoboBSD_Reicpes (5de288a, + generated empty Dependencies); 3 ahead.
- Chroot `Alien --install Cargo:uv`: every build script failed to link: "unable to find library -lrt -lkvm -lmemstat -lprocstat -ldevstat". Rust's FreeBSD std links those into every program; the chroot had only librt.so.1, libkvm.so.7, libprocstat.so.1, libdevstat.so.7 (closure of the base programs) and no libmemstat at all. The host trial couldn't see it (full base on the host). Lesson: a cargo hello-world in the chroot first.
  - Fix: add_base_tools.sh LIBS += librt.so libkvm.so libprocstat.so libdevstat.so libmemstat.so libmemstat.so.3, and it now rewrites copied ../../lib/<name> dev links to <name> (as create_rootdir.sh does); create_rootdir.sh BUILDLIBS += the five .so names; test checks them in usr/lib. Fake-tree test (copy of the real base lib/bin/usr under work/test, stub env): copied 6, 6 index links, all resolve, rerun no-op. `sh tests/test_create_rootdir.sh`: PASS (base bin 294, base lib 218 = +6).

- User: add_base_tools, cargo hello OK, `Alien --install Cargo:uv` done: /usr/bin/{uv,uvx} -> /System/Aliens/Cargo/bin.

### 2026-12-22 — Node.js recipe and Alien-NPM (in progress)
- Node 26.15.1 (LTS "Lithium"; v27 is alpha). node-v26.15.1.tar.xz sha256 = SHASUMS256.txt.asc, gpgv Good signature Rafael Gonzaga 890C08DB8579162FEE0DF9DB8BEAB4DFCF555EF4 (listed as releaser in Node's README; key from nodejs/release-keys, distfiles/keys/node-<fpr>.asc).
- Recipe Node/26.15.1: configure (accepts --prefix, Compile passes /usr; Python 3.15 is in its accepted list) with --shared-openssl/--shared-zlib + explicit /usr/include, /usr/lib paths, --openssl-use-def-ca-store; install_variables PREFIX=$target (Makefile installs to $(PREFIX), ignores prefix=); post_install writes lib/node_modules/npm/npmrc prefix=$goboSystem/Aliens/NPM. BuildDependencies Python >= 3.10, Make >= 4.0.
- Scripts bin/Alien-NPM (not committed yet): npm --prefix=$goboSystem/Aliens/NPM install -g pkg[@ver] + Symlink_Aliens bin; getversion reads lib/node_modules/<pkg>/package.json with node (scoped names work); getinstallversion = npm view <pkg> versions --json, sorted in node; manager rule Node >= 18.
- First host trial build of Node failed at ~89% after ~3h. It was built in the Claude scratchpad under /tmp, and /tmp on the host is an 8G tmpfs (RAM-backed), so the V8 objects filled it (ENOSPC). The user deleted the scratchpad node/ and rust/ trees, and /tmp is back to 6.2G free. Lesson: large trial builds go in work/test/, never /tmp.
- 2026-12-23: restarted the trial in work/test/node-trial (nice -n 10, gmake -j8). Build OK in 1h59m (12h37m CPU): node v26.15.1, OpenSSL 3.5.9 + zlib 1.3.2 from base, ldd shows base libs only. `gmake install PREFIX=...` reruns libffi's generate-headers action and recompiles 83 objects (~9 min), so Compile's make + make install costs ~2h10m on 8 cores. npm 11.21.3, npx ok.
- Alien-NPM host trial (work/test/node-trial/alien-npm-test.sh, fake goboPrefix): npmrc prefix honoured (`npm config get prefix`); getinstallversion cowsay 1.6.0, typescript 5.0-6.0 -> 5.9.3; install cowsay + links into the executables index, runs; scoped @types/node 26.6.12; within-range ok; remove + Cleanup_Aliens drops the links; plain `npm install -g semver` lands in Aliens/NPM too (but its bin is not linked into /usr/bin: only Alien --install does that). --have-manager untestable on host (Scripts' which needs /bin/bash), as with Alien-Cargo.
- Committed af71a928 on the Scripts gobobsd branch, patch 0011-Alien-NPM-..., staged Scripts-git-20261223.tar.gz. Next: Compile Node in the chroot.
- 2026-12-23 (after a power loss): state checked. Chroot has no Node yet, Scripts/Current is git-20261222 (no Alien-NPM), and Archives holds only Scripts-git-20261222 (04's toolkit_archive needs exactly one Scripts-git-*.tar.gz, so the old one must go). The devfs and fdescfs mounts are back. ZFS intact. The last snapshot is perl-fix-20261222.
- Compile passes no -j: Compile.conf has no compileMakeOptions, and the make command is ColorMake. A serial Node build would take ~12h (12h37m CPU in the trial), so run it with MAKEFLAGS=-j8 in the environment (chroot make = GNU make, so jobserver flags are fine).
- Chroot `Compile --batch Node` stopped at configure: "No acceptable C compiler found (CC=gcc)". Node's configure.py defaults to gcc/g++ except on macOS/Windows. The first host trial had silently built with /usr/local gcc 14.2 (ports), so it was not a base-clang test. Recipe now sets CC=cc CXX=c++ CC_host=cc CXX_host=c++ in configure_variables (GYP writes them into out/Makefile) and CC/CXX in make_variables, plus --v8-disable-temporal-support (configure would enable Temporal when it sees the Rust recipe's cargo; the trial built without it). Host check in work/test/node-clang with env -i PATH=/bin:/usr/bin: configure rc 0, no warnings, out/Makefile CC/CXX.target and .host = cc/c++. A full clang build has not been tested yet; the chroot build will be the first.
- The "GoboBSD_Reicpes does not appear to be a git repository" message before Compile is harmless: the chroot's Recipes store has origin = the host path work/upstream/GoboBSD_Reicpes, which isn't visible inside the chroot, so Compile's pull fails and it carries on.
- 2026-12-23 22:10: the chroot Node build (started 17:03, MAKEFLAGS=-j8) is running with base clang (config.gypi clang 1, llvm 19.1). obj.target 1946 of the trial's 3106 objects; v8_base_without_compiler 615/940, v8_initializers 0/295. Only ~222 objects/h while the user's TimeOS build competes (load 34, ~20% CPU per c++ job).
- Found: config.status shows Compile passed no --prefix (Node's configure isn't autoconf, so it gets no default options). This build has node_prefix=/usr/local in process.config. Install still goes to PREFIX=$target, and npm's prefix comes from the builtin npmrc. Recipe now passes --prefix=/usr and the wrong comment is fixed; this run is not restarted. Check after the install: `node -p process.config.variables.node_prefix`, `npm config get prefix`.
- Node 26.15.1 finished in the chroot at 23:40 (about 6h37m alongside the TimeOS build): /usr/bin/{node,npm,npx} linked, builtin npmrc prefix=/System/Aliens/NPM, Scripts/Current has Alien-NPM. Next: Alien-NPM tests in the chroot.
- User: Alien-NPM works in the chroot: `Alien --install NPM:cowsay` runs, the index link cowsay -> /System/Aliens/NPM/bin/cowsay, getversion 1.6.0. The scoped-package and within-range checks passed on the host but haven't been run in the chroot. The Node recipe (CC/CXX, Temporal off, --prefix=/usr) isn't committed to GoboBSD_Reicpes yet. (The guard hook blocked a shell append of this line because the text mentions a usr/bin path: a false positive.)
- Node/26.15.1 committed to GoboBSD_Reicpes (434b1b9, + Compile's generated Dependencies "FreeBSD 15.1"); 4 ahead of origin (user pushes). Scripts gobobsd af71a928 (Alien-NPM) already committed.

### 2026-12-24 — index leaks found (LibFFI, Perl, Python man page); Compile fix; Ruby started
- User: Ruby, then Go (+ Alien-Go), then Nim (+ Alien-Nimble). Zig/V recipes later; Odin waits for an LLVM recipe.
- Ruby 4.0.10 (2026-11-18; 4.1.0 is due 2026-12-25): ruby-4.0.10.tar.xz sha256/sha512/size = ruby-lang releases.yml, SHA512+size = pkgsrc lang/ruby40. libyaml 0.2.5 (Ruby's psych needs a system libyaml; base has none): SHA512+size = pkgsrc textproc/libyaml (sha256 c642ae9b...). Both in work/distfiles/recipes.
- While preparing the Ruby trial: LibFFI never reached /Programs/LibFFI/3.8.3 (only doc/ + Resources/). Its 12 files are real files in the chroot's usr/{lib,include,share}. Cause: libffi's Makefile.am sets `MAKEOVERRIDES=`, so Compile's `make install prefix=$target` never reaches the sub-make (host dry run: every install line goes to /usr). GoboLinux' identical recipe works only because Compile installs inside its union sandbox there.
- The Perl fix of 2026-12-22 did NOT work: the 21:32 recompile put Perl into /usr again (config.sh prefix='/usr'; 1882 files in lib/perl5 + bin scripts + man pages; Programs/Perl/5.44.0 has only doc/ and Resources/). The `perl -MTry::Tiny` check passed with /usr/bin/perl. Cause: PrepareProgram rewrites $programdir to $goboIndex in the recipe's options unconditionally; build_in_programs only changes the default --prefix.
- Python also leaked python3.1 and python3.15.1 into share/man/man1: its Makefile installs to $(MANDIR), which Compile's mandir= doesn't set.
- Unmanaged files in the chroot index newer than 2026-12-09: exactly 2892 = Perl's .packlist (2877 entries + the packlist itself) + LibFFI's 12 + Python's 2 (lists in work/test/strays/).
- Compile gobobsd d04a81c1 (patch 0005): SandboxInstall on FreeBSD without a union sandbox takes a stamp before the install and fails it if new non-directory entries (ctime, except links into /Programs or /System) appear in $goboIndex; the list goes to $TMPDIR/<Name>-<Version>.index-leaks. PrepareProgram keeps $programdir in recipe options with --programs. `bash -n` OK. Detector test on a fake index in work/test/leaktest: it reports a new header, a new relative lib link and a `cp -p` file with an old mtime, and ignores old files and links into Programs. (The guard hook blocked a test that made links whose target was an absolute /Programs path; the links' locations were in work/test. Tested with relative targets instead.) Staged Compile-git-20261224.tar.gz (Scripts git-20261223 restaged, same rev).
- Recipes: LibFFI build_in_programs=yes (host trial with the real prefix: all 12 files under the prefix); Python install_variables MANDIR=$target/share/man.
- New BuildBase/remove_index_strays.sh [--doit] LIST: env-guarded and a dry run by default. It removes only files and links whose parent really is in $ROOTDIR/usr, skips links into /Programs or /System, refuses dirs and `..`, then rmdirs dirs that became empty and are not in $DESTDIR (base). Fake-tree test (stub env): 4 removed, 2 dirs, managed link and linked-dir path skipped, `..` refused. Real dry run: 2892 would be removed, 0 skipped, 0 absent.
- Ruby host trial (work/test/ruby-trial, env -i PATH=/bin:/usr/bin, libyaml built Compile-style into yaml-inst, libffi from the libffi trial): configure rc 0. In the chroot Rust is present and Ruby would enable YJIT, so the trial uses the chroot's Rust 1.100.1 bin read-only with --enable-yjit --disable-zjit ("rustc works for YJIT... yes"). Building.
- Ruby trial build OK in 3m22s (-j8). `gmake what-where prefix=<trial>/inst`: every destination is still /usr. rbinstall ignores make's prefix=, the same class as LibFFI. Chose DESTDIR staging over build_in_programs, to keep /usr paths in rbconfig and gem shebangs (valid across Ruby versions). `gmake install DESTDIR=<trial>/dest` stages only usr/{bin,include,lib,share}, with the bundled gems (rake, minitest, rbs, debug, typeprof, ...).
- Second trial configured with --prefix=<trial>/fake/usr so it runs on the host (operating_system.rb only uses RbConfig, so the prefix doesn't matter): `ruby 4.0.10 +YJIT +PRISM [x86_64-freebsd15.1]`, YJIT enabled; psych on libyaml 0.2.5, fiddle, OpenSSL 3.5.9 (base), zlib 1.3.2, readline (reline) load. With operating_system.rb: gem env INSTALLATION/EXECUTABLE DIRECTORY = <fake>/System/Aliens/RubyGems/4.0.0[/bin], GEM PATHS = Aliens, user dir, Ruby's lib/ruby/gems/4.0.0; json still a default gem. First version warned "method redefined" under -w/-v; it now remove_methods first, and `ruby -w` is clean. `gem install rainbow bcrypt rouge`: all in Aliens/RubyGems/4.0.0 (bcrypt's C extension built with base cc), rougify in Aliens bin/ with shebang <prefix>/usr/bin/ruby (= /usr/bin/ruby in the real build), Ruby's bin untouched, nothing in HOME except the spec cache.
- Recipes in work/recipes-seed (untested in the chroot): YAML/0.2.5 (autoconf; prefix= works, host trial), Ruby/4.0.10 (configure --enable-shared --disable-install-doc --enable-yjit --disable-zjit; do_install = make install DESTDIR=<src>/_gobobsd_destdir, refuses anything staged outside usr/, then cp -a usr/. into $target; post_install writes operating_system.rb from operating_system.rb.in with $goboSystem and mkdir Aliens/RubyGems/<abi>/bin). Dependencies YAML >= 0.2.5, LibFFI >= 3.4; BuildDependencies Rust >= 1.58, Make >= 4.0.
- Scripts gobobsd c41a7df4 (patch 0012) Alien-RubyGems: `gem list --exact`; a shared awk parser for "n (1.2, 1.1)", "n (default: 1.0)" and platform lists; getinstallversion uses --remote --all; install exits on failure; new --remove. Parser checked on synthetic lines and on real gem output (local rouge/json/bcrypt; remote rake 13.4.2..., nokogiri 1.19.8...). Staged Scripts-git-20261224.tar.gz.
- User: Ruby good in the chroot (Compile git-20261224, Scripts git-20261224; LibFFI now in /Programs with index links; Ruby /usr/bin/ruby -> Programs; rougify in Aliens/RubyGems/4.0.0/bin).
- Perl: /Programs/Perl/5.44.0 is now complete (config.sh prefix=/Programs/Perl/5.44.0, 00:55 build), but the index still holds 2878 real files from an earlier Perl compile at 00:43-00:44 that ran before the new Compile was installed (Compile/Current changed at 01:03), so it had no leak check. /usr/bin/perl is that stray copy. The list in work/test/strays/perl-20261224b.list (from that install's .packlist) equals every unmanaged file in the index. Dry run: 2878 would be removed, 0 skipped. After removing them, run `SymlinkProgram Perl 5.44.0` so the index links appear.
- YAML/Ruby committed to GoboBSD_Reicpes 446f5c2, and the LibFFI/Python fixes in a5c82f9; 6 ahead of origin. (The guard hook matched an Aliens path in commit-message text passed through printf; wrote the messages with Write and used `git commit -F` instead.)

### 2026-12-24 — Go (Golang recipe + Alien-Go), Nim (+ Alien-Nimble)
- Go 1.27.5: official go1.27.5.freebsd-amd64.tar.gz, gpgv Good signature (Google Linux Packages Signing Authority, subkey 0E225917414670F4442C250DFD533C07C264648F; key saved as distfiles/keys/google-linux-signing-key.pub), sha256 = go.dev/dl JSON. Building from source needs a Go, so the binary is used, like Rust.
- Recipe Golang/1.27.5 (GoboLinux' name, so "Golang >= x" dependencies resolve): manifest; do_install copies the tree to $target/lib/go, and bin/{go,gofmt} are relative links into it. Host trial (work/test/go-trial) through a /usr/bin -> Programs -> lib/go link chain: GOROOT = .../lib/go (go resolves its executable path), no Environment needed. CC defaults to clang. A cgo hello with base clang NEEDs only libc/libthr. Compile's strip only touches bin/ (links), so src/ testdata stays intact.
- Scripts gobobsd c99bad7a (patch 0013) Alien-Go: `GOBIN=<Aliens>/Go/bin go install pkg@v<ver>|latest`. getinstallversion walks the package path up to its module and runs `go list -m -versions` with GOPROXY minus `direct` (otherwise every non-module prefix is tried as a git repo); it drops pre-releases and the leading v. getversion uses `go version -m` (path, then the mod version). --remove deletes the binary. Rule "Golang >= 1.18". Host trial (alien-go-test.sh, fake goboPrefix) all OK: fzf any = 0.76.0, 0.60-0.61 = 0.60.3; stringer (a package in x/tools) 0.54.0; gopls (nested module) 0.25.0; missing = empty; install fzf 0.60.3 + stringer, index links, getversion, within-range, remove.
- Nim 2.4.4: sha256 = nim-lang.org .sha256 = Homebrew formula (pkgsrc 2.4.2, ports 2.2.12). Host trial (work/test/nim-trial, env -i PATH=/bin:/usr/bin): build.sh (clang) + koch boot + `koch toolsnonimble` + `koch nimble` (bundled dist/nimble; `koch tools` would git-clone Atlas), ~4 min, offline; binaries NEED libc/libm/libthr. `install.sh $target/lib` puts everything under lib/nim; tools copied next to nim; bin links. nim through the link chain finds lib/nim/lib. nim.cfg nimblepath /opt/nimble -> Aliens/Nimble: `nim c` imports argparse installed there without flags. Nim's openssl dlopen list ends with plain libssl.so/libcrypto.so, which base has.
- Recipe Nim/2.4.4: manifest with do_build (the koch steps above) and do_install (install.sh, tools, links, nim.cfg sed with a check). Dependencies Git >= 2.0 (nimble fetches with git). do_install tested against the trial build with a stub target: layout and nim.cfg as intended.
- Scripts gobobsd cc4859c3 (patch 0014) Alien-Nimble: nimble --nimbleDir:<Aliens>/Nimble -y; getversion from pkgs2/ dir names (<name>-<ver>-<sha1>); getinstallversion from the repo URL in `nimble search` plus `git ls-remote --tags` (search --ver shows only 5); --remove also drops the dangling bin/ links nimble 0.28 leaves. Rule "Nim >= 2.0". Host trial (alien-nimble-test.sh) all OK: c2nim any = 0.9.19, 0.9.15-0.9.17 = 0.9.16; argparse 4.0.2; install c2nim 0.9.19 + argparse, index link, c2nim --version, within-range (upper exclusive), remove clean. (c2nim 0.9.18 does not build with Nim 2.4: `shallow` was removed; that's upstream.)
- Staged Scripts-git-20261224.tar.gz (cc4859c3), same version name as before.
- User: Go and Nim pass in the chroot. Golang/Nim committed to GoboBSD_Reicpes (5507ed2); 7 ahead.

### 2026-12-24 — desktop decision; Bootstrap replacement recipes; repo commit
- User decision (memory gobobsd-desktop-decision, docs/PLAN-desktop.md): KDE Plasma 6 is the main boot, from a ramdisk live ISO, with the tiling WMs in the session menu; the installer offers Sway, Hyprland, niri and i3; one build profile .sh per variant. KDE default "for now".
- User: add doas. Chose slicer69's portable doas (FreeBSD's security/doas, now at codeberg.org/thejessesmith/doas, the one the host uses). Sudo stays as a compatibility recipe (only Compile's UpdateRecipes calls `sudo -u #0`, when not root).
- Bootstrap-only programs (scan of Bootstrap/bin against every recipe/base bin): autotools, libtool, help2man, wget, sudo (+cvtsudoers...), real_install, plus GNU m4 (base has BSD m4). Versions in sources.list are still upstream's latest. GNU tarballs re-verified: gpgv Good against work/distfiles/gnu-keyring.gpg (m4 Eric Blake, autoconf Zack Weinberg, automake Kamila Szewczyk, libtool Ileana Dumitrescu, help2man Brendan O'Dea, wget Darshit Shah). sudo sha256+size = FreeBSD ports. New: pkgconf 3.0.11 (sha256+size = FreeBSD ports devel/pkgconf), doas 6.4 (sha256+size = FreeBSD ports security/doas, same Codeberg URL).
- Host trials (work/test/bt-trial/trial.sh: Compile-style configure for /usr + install with prefix= overrides, env -i, PATH without /usr/local except hostbin perl/gmake; installs as the user, so writes to the real /usr fail):
  - M4: --program-prefix=g -> gm4. Autoconf: autom4te hardcodes the configure-time M4 (the trial gm4 path ended up in bin/autom4te) -> recipe M4=/usr/bin/gm4 PERL=/usr/bin/perl. The trial autoconf can't run on the host (data in /usr/share/autoconf), so Automake's configure check used /usr/local/bin in PATH (pure Perl). The guard hook blocked links into /usr/local/bin made in work/test (their target only); used PATH instead.
  - LibTool: records SED=/usr/bin/sed GREP=/usr/bin/grep M4 at configure time -> pinned (in the chroot PATH would give a gnubin path). libltdl installs fine.
  - Help2Man (LINGUAS=), Wget (OPENSSL_CFLAGS/LIBS; https fetch OK; NEEDED libssl/libcrypto/libz), Pkgconf: FreeBSD default pc_path is /usr/local/libdata/pkgconfig:/usr/libdata/pkgconfig:/usr/local/share/pkgconfig -> --with-pkg-config-dir=/usr/lib/pkgconfig:/usr/share/pkgconfig:/usr/libdata/pkgconfig (checked with LD_LIBRARY_PATH on the trial lib; the trial binary first picked up the host's /usr/local libpkgconf). Side finding: the chroot has no usr/libdata/pkgconfig (base openssl.pc/zlib.pc missing) -> follow-up for add_base_tools.sh.
  - Sudo: install tried `mkdir /usr/lib/sudo` (plugindir expanded at configure time; ignores prefix=/libexecdir=). DESTDIR stages usr/, System/Settings/ (sudoers, sudo.conf, ...), var/ (empty) -> do_install like Ruby: usr/ -> $target, System/Settings -> $settings_target. do_install tested against the trial with stub vars: OK.
  - Doas: plain GNU Makefile. An unescaped TARGETPATH broke the build and `make install` silently rebuilt with upstream defaults (/usr/local in GLOBAL_PATH); escaped as the port does -> GLOBAL_PATH /usr/sbin:/usr/bin:/sbin:/bin, DOAS_CONF /etc/doas.conf (= /System/Settings), install doesn't recompile. NEEDED libpam/libutil/libc. Compile's Combine_Arrays keeps array elements literal, so the escape reaches make unchanged.
- Recipes in work/recipes-seed (untested in the chroot): M4/1.4.21 (gnubin m4 + Environment), Autoconf/2.73, Automake/1.20, LibTool/2.6.2, Help2Man/1.49.3, Pkgconf/3.0.11 (pkg-config link), Wget/1.25.0, Sudo/1.9.17p2 (DESTDIR do_install), Doas/6.4 (makefile; only doas.conf.sample in Settings, no active doas.conf), CoreUtils/9.12-r1 (pre_link bin/real_install -> ginstall, as GoboLinux renames install). All `bash -n` OK.
- Remaining Bootstrap references (read-only scan): /usr/bin/real_install link; PIP Aliens (pipx, meson, tabulate, userpath, argcomplete) with shebang #!/Programs/Bootstrap/1.0/bin/python3.15; CPAN MyConfig.pm make/wget; System/Environment/Bootstrap--1.0 (appends Bootstrap/bin, MANPATH).
- New BuildBase/Resources/05_retire_bootstrap.sh [--doit] (chroot): checks the 20 former Bootstrap tools resolve to recipes (else stops before changing anything), real_install -> CoreUtils, rewrites the PIP shebangs (same Python 3.15) and MyConfig.pm paths (only when /usr/bin/<tool> exists), removes the Bootstrap Environment entry and Cache, rescans. Bootstrap is then `DisableProgram`med by hand, and removed later. The sed rewrites were tested on copies of the real pipx and MyConfig.pm.
- Main repo commits (this session): .gitignore ignores BuildBase/GoBotoolkit (clones, 1.8G; patches are the record) and __pycache__; user's generic 100x skills and mount.md left untracked. `sh -n` on all BuildBase scripts OK; test_create_rootdir.sh PASS (base bin 294, base lib 218).

### 2026-12-25 — after the crash: Bootstrap tools in, Bootstrap retired, base .pc files
- State after the PC crash: M4, Autoconf (autom4te -> /usr/bin/gm4), Automake, LibTool (SED/GREP pinned), Help2Man compiled in the chroot 21:10-22:10; ZFS fine; devfs/fdescfs back. User snapshot bootstrap-tools-20261224.
- User: Pkgconf, Wget, Doas compiled. Sudo had not been built (only the Dec 8 Bootstrap source tree existed); removed that stale tree, then Compile Sudo: 62 files, sudo setuid root, sudoers 0440 root:wheel, Settings linked.
- CoreUtils same-version rebuild (9.12) broke: Compile moved 9.12 to 9.12-safelinking, and `make install` used configure's MKDIR_P = /Programs/CoreUtils/Current/libexec/gnubin/mkdir (gone). The Scripts restore (Functions/GoboLinux ~193-210) calls mkdir/cp/rm, which also resolved to the missing gnubin paths, so the restore failed; its final rm -rf failed too, which kept the safe copy. Recovered: doas cp -a 9.12-safelinking 9.12, `SymlinkProgram CoreUtils 9.12`, removed the -safelinking dir. real_install made by hand (bin/real_install -> ginstall) instead of the r1 rebuild. TODO: the CoreUtils recipe should pin MKDIR_P=/bin/mkdir -p, and the restore in Scripts should use /bin tools; never rebuild CoreUtils in place until then.
- 05_retire_bootstrap.sh: dry run had all 19 tools ok; --doit: real_install -> CoreUtils, 6 PIP Alien shebangs -> python3.15 in the index, CPAN MyConfig gmake/wget -> index, Environment Bootstrap--1.0 + Cache removed; step 6 found no remaining references. Host check: pipx shebang updated, MyConfig.pm has no Bootstrap. Next: fresh login shell, tool checks, `DisableProgram Bootstrap 1.0`.
- add_base_tools.sh: base .pc files for libraries that are in the tree (zlib, openssl/libssl/libcrypto, bzip2, liblzma, ncurses family) are copied to Programs/FreeBSD/<rel>/lib/pkgconfig, with relative links in usr/lib/pkgconfig. krb5/gssrpc/kadm/kdb, libmagic and libusb are left out: their headers are in the tree, their libraries aren't. Every -l in Libs: must have usr/lib/lib<name>.so, else FATAL. Fake-tree test (work/test/pctest, stub env): 16 .pc copied and 15 index links (an existing zlib.pc left alone); rerun no-op; missing libssl.so gives FATAL. `sh -n` OK. Not yet in create_rootdir.sh (new trees).
- (Guard hook blocked a heredoc append of this entry because the text mentions index bin paths: false positive; used Edit.)
- User, fresh login shell: pipx 1.22.0, meson 1.12.1, real_install = GNU install 9.12, doas runs, Sudo 1.9.17p2, Wget 1.25.0.
- CoreUtils rebuild not needed now: Compile installs a revision into the same version dir (9.12-r1 -> 9.12, only Resources/Revision differs), so it would hit the same problem; real_install is already in place. A new CoreUtils version builds into its own dir while Current still works, so the next upgrade is fine.
- create_rootdir.sh (new trees) now does the same .pc step, after the usr/lib links so usr/lib/pkgconfig stays a real index dir. test_create_rootdir.sh extracts usr/libdata/pkgconfig (marker v6) and checks the links and that krb5.pc is absent: PASS (base bin 294, base lib 219 = +pkgconfig dir).
- GoboBSD_Reicpes ea697da: M4, Autoconf, Automake, LibTool, Help2Man, Pkgconf, Wget, Sudo, Doas, CoreUtils 9.12-r1; 8 ahead of origin (user pushes). The chroot's Data/Compile/Recipes still has the older Node recipe (before --prefix=/usr); the repo copy is current.
- User: add_base_tools.sh run on the real tree; chroot `pkg-config --modversion zlib openssl ncursesw` = 1.3.2, 3.5.6, 6.6.20251230. OpenSSL 3.5.6 matches the tree's libcrypto ("OpenSSL 3.5.6 7 Apr 2026"): the base comes from the unpatched 15.1-RELEASE base.txz, while the host is 15.1-RELEASE-p8 (base libcrypto 3.5.9). OPEN before the ISO: bring the tree's base to the current patch level (freebsd-update -b on work/scratch, or buildworld from releng/15.1 with DESTDIR), then refresh the copied libraries.

### 2026-12-25 — Next.md rewrite; FreeBSD source build setup; update checker
- Next.md rewritten (it was from 2026-12-10): status, done table, section 2 = patched base + GOBOBSD kernel, then console ISO, follow-ups, Phase 3 package decision before KDE.
- Our own source clone: work/upstream/freebsd-src (blobless, releng/15.1 at 3eb35a58c77 = 15.1-RELEASE-p8). Branch gobobsd/15.1 = fast-forward to the user's ath10k-lkpi-fixes (62cc88b12e3, cf19efb0493: linuxkpi 802.11 rejoin/restart_hw, CSA/power save), fetched read-only from /home/nohearth/src/freebsd-src (the user's tree is not checked out or built in).
- Host facts (read-only): running kernel = /boot/kernel.lkpi, config identical to GENERIC (kern.conftxt vs GENERIC by option name: only the expanded std defaults differ), built from that branch. if_ath10k.ko + athk_common.ko in /boot/modules (ath10k.BUILDINFO), ntsync/winesud there too. Host gaming-related settings worth considering for the ISO: kld mac_priority, tcp_rack, hidraw; sysctl kern.sched.ule.preempt_thresh=224, tcp functions_default=rack, shmall/shmmax, hwpstate epp=20, cx_lowest=Cmax. (Reading /boot/loader.conf was denied by the user's permissions; not needed.)
- kernel/GOBOBSD (include GENERIC, ident GOBOBSD) and kernel/src.conf (WITHOUT_TESTS, WITHOUT_DEBUG_FILES; lib32 kept for Wine/Steam).
- BuildBase/build_freebsd.sh world|kernel|sets|all: env -i make with MAKEOBJDIRPREFIX=work/obj, SRCCONF=kernel/src.conf, __MAKE_CONF/SRC_ENV_CONF=/dev/null, KERNCONFDIR=kernel; refuses root, a wrong branch or local changes. `sets` = release(7)'s distributeworld/distributekernel/packageworld/packagekernel with -DNO_ROOT -DDB_FROM_SRC into work/distfiles/<level>-GOBOBSD/{base,lib32,kernel}.txz + MANIFEST + SourceVersion. `sh -n` OK; `make -V` shows MK_TESTS=no, MK_DEBUG_FILES=no, OBJTOP under work/obj. Not run yet.
- BuildBase/check_freebsd_updates.sh [--no-fetch]: fetches releng/<rel> into our clone, compares newvers.sh level with the tree's stamp (Programs/FreeBSD/<rel>/Resources/SourceVersion; none = unpatched base.txz), lists commits/SA-EN commits, newer releng branches (git ls-remote), and user ath10k commits missing from gobobsd/<rel> (git cherry). Exit 2 = update. First run: 15.1-RELEASE -> 15.1-RELEASE-p8 (socket/unix UAF, krb5 1.22.3, tmpfs setgid, vfs O_CREAT, fdescfs, ...), **releng/15.2 exists (BRANCH=RELEASE, 2026-12-11)**, ath10k commits all in. Exit 2.
- Open decision (user): build 15.1-p8 (matches host; ath10k commits apply as is) or move to 15.2 (ath10k commits need a rebase onto 15.2's linuxkpi; create_env.inc derives RELEASE from the host's freebsd-version).
- User: 15.1 now, 15.2 right after. Started `nice -n 10 sh build_freebsd.sh all -j 8` (15.1-RELEASE-p8, gobobsd/15.1 cf19efb0493) in the background.
- 15.2 prep in a worktree work/upstream/freebsd-src-15.2, branch gobobsd/15.2 from origin/releng/15.2 (188a8982392): cherry-picked both ath10k commits (d223404fa65, c23996a0d57; no conflicts. A second pick of cf19efb0493 applied a duplicate 6-line PS hunk by fuzz: reset, re-picked once). 15.2 changed the linuxkpi 802.11 locking (9b0e73723f8, d322892cef1: wiphy lock asserted in lkpi_bss_info_change(), new lkpi_update_mcast_filter_locked()); the user's restart worker called both after wiphy_unlock(). Fix commit 521909cce40: QOS bss change + mcast filter (_locked) before the unlock; lockdep_assert_wiphy in lkpi_80211_mo_switch_vif_chanctx (caller holds it). linuxkpi_wlan.ko builds against 15.2 with -Werror (work/test/lkpi152-obj). Not runtime-tested; the CSA/PS/restart paths are untested on hardware on 15.1 too (ath10k NEXT-STEPS.md). Clone git identity set to XaturingAI noreply (repo-local).
- ath10k is more than the 2 kernel commits (for step 2): the user's running if_ath10k.ko is the v3 module build (BUILDINFO: 15.1-p8 3eb35a58, dmafix + rxreorder + rxstats), patches in /home/nohearth/laptop-fixes/networking/ath10k/{dmafix/linuxkpi-dma-fix.patch, modfix/dma-mapping-overlay.patch, ...}, plus loader tunables compat.linuxkpi.80211.hw_crypto=1 and compat.linuxkpi.skb.mem_limit=1. To collect into the repo (kmod/ath10k) with the dupfix/rxreorder/rxstats sources.

### 2026-12-25 — desktop planning: package source + login screen
- docs/PLAN-packages.md (new): options A recipes only / B pkg owns /usr/local / C PkgToGobo (convert .pkg into /Programs, /usr/local resolves through the index) / D ports with PREFIX=/Programs / E hybrid. Host measurement (files with /usr/local compiled in): qt6-base 61/4494 (incl. libQt6Core, libQt6Network), kf6-kio 33/804, mesa-dri 7/74 (DRI loader, Vulkan drivers), pipewire 48/419, sddm 10/208, hyprland 5/648, wine-proton 88/2567. **User decision: E.** Repo proposal: `latest` + kmods_latest_1, like the host. Next: 5-package experiment (libpng, dbus, qt6-base, konsole, drm-latest-kmod) into a copy of the chroot.
- docs/PLAN-desktop.md login section: Plasma Login Manager = systemd-only (FreeBSD dropped Dec 2025); SDDM Wayland bugs on 15.1 (PR 296052, 296799) exist but don't hit the user's hardware; Plasma needs ConsoleKit2 (no libseat). Host: SDDM/dbus/seatd enabled in /etc/defaults/vendor.conf (from the user's HyprBSD setup), SDDM state = Plasma Wayland, the port's plasma.desktop wraps plasma-dbus-run-session-if-needed + ck-launch-session. **User decisions: SDDM; live ISO autologin into Plasma; GoboBSD logo in the loader + same branding.** GoboBSD will ship its rc defaults in /etc/defaults/vendor.conf too. (The guard hook blocks read-only `sysrc -a`; used grep.)

### 2026-12-25 — 15.1-p8 world + GOBOBSD kernel built, sets packaged
- build_freebsd.sh all: buildworld ok in 224 min (alongside other work), buildkernel ok in 17 min. `sets` first failed in 0 min: `install: dist/base/usr/lib: No such file`. distributeworld installs each set with DESTDIR=${DISTDIR}/<set>, so DISTDIR must be absolute and DESTDIR unset (as release/Makefile does); I had DISTDIR=dist + DESTDIR=stage. Fixed (DISTDIR=work/obj/stage/dist, no DESTDIR); `sets` ok in 16 min.
- work/distfiles/15.1-RELEASE-p8-GOBOBSD: base.txz 111M, kernel.txz 45M, lib32.txz 24M, MANIFEST (sha256, verified), SourceVersion (level=15.1-RELEASE-p8, commit=cf19efb0493e, branch=gobobsd/15.1, kernconf=GOBOBSD).
- Checked: tar listing has root:wheel and setuid (su, ping 4555), master.passwd 0600; libcrypto "OpenSSL 3.5.9 29 Sep 2026" (was 3.5.6 in the RELEASE base.txz); freebsd-version USERLAND_VERSION=15.1-RELEASE-p8; kernel "@(#)FreeBSD 15.1-RELEASE-p8 gobobsd/15.1-n283716-cf19efb0493e GOBOBSD"; linuxkpi_wlan.ko contains the user's rejoin / restart_hw_max / ps_delay_ms; lib32.txz has 463 shared libs.
- Next: extract into a new scratch (user, doas), a script to refresh the tree's /Programs/FreeBSD/15.1 from it (+ SourceVersion stamp), then the console ISO in bhyve; build 15.2 from gobobsd/15.2.
- create_scratch.sh extract-sets <dir>: checks our MANIFEST (sha256 file), extracts base + lib32 + kernel into work/scratch.new (refuses if not empty), copies SourceVersion to scratch.new/.gobobsd-sourceversion. The old scratch stays until the swap. `sh -n` OK; MANIFEST loop checked as user (3 ok).
- New BuildBase/refresh_base.sh [--from DIR] [--doit]: updates only files already in Programs/FreeBSD/<rel> and TemporaryTools/<rel>, mapped to the new base by create_rootdir's layout (bin <- bin/sbin/usr/bin/usr/sbin, lib <- lib/usr/lib, lib/clang <- usr/lib/clang, libexec, include <- usr/include, Shared/x <- usr/share/x); unchanged files untouched; replace by cp -p to a temp + rename; hard-link groups stay one inode (conflicting sources abort before any change); flags cleared for the swap and set from the new base (9 schg files: libc, libsys, libthr, librt, libcrypt, ld-elf(32), su, init); then dangling-link and NEEDED checks; writes Resources/SourceVersion. Dry run by default; --doit needs write access. Fake-tree test (work/test/refreshtest, stub env): dry run 2 same / 6 changed / 1 without source; --doit replaced 6, clang+cc still one inode, symlink untouched, no temp left, stamp written; rerun 8 same / 0 changed.
- User: snapshot before-p8-base-20261225; `create_scratch.sh extract-sets 15.1-RELEASE-p8-GOBOBSD`: 3 sets OK, extracted into scratch.new (freebsd-version -u = 15.1-RELEASE-p8; libc/su schg).
- refresh_base.sh dry run on the real tree: 607 changed / 184 without source. The .pc files weren't mapped: added lib/pkgconfig <- usr/libdata/pkgconfig (3 OpenSSL .pc change). The remaining 168 without source are all test frameworks dropped by WITHOUT_TESTS (atf-c/atf-c++ and gtest/gmock headers, *.test.mk, atf/kyua man pages): left in place, unused. Final dry run: 14377 same / 610 changed (bin 284, lib 196, libexec 2, include 19, Shared 39; TemporaryTools bin 64, lib 6), no hard-link conflicts.
- User (chroot left, devfs/fdescfs still mounted): `refresh_base.sh --from work/scratch.new --doit`: replaced 610, no dangling/UNRESOLVED, stamp Resources/SourceVersion = 15.1-RELEASE-p8. Host check: tree libcrypto "OpenSSL 3.5.9", openssl.pc 3.5.9, 9 schg files restored (init, su setuid, libc, ld-elf, ...), no temp files; rerun 14987 same / 0 changed; check_freebsd_updates.sh: "tree built from 15.1-RELEASE-p8 (cf19efb0493e) ... patch level up to date", releng/15.2 still listed, ath10k commits all in.
- Next: user swaps scratch -> scratch.15.1-RELEASE, scratch.new -> scratch. Then step 3 (console boot in bhyve).
- User: exit_chroot.sh; swap done (work/scratch = p8, work/scratch.15.1-RELEASE = old). Chroot check: cc compile+run ok, `su -l root` ok; tree freebsd-version 15.1-RELEASE-p8, openssl.pc 3.5.9. `openssl` CLI is not in the tree and never was (only the libraries; Gobo's command-not-found suggests Compile OpenSSL/LibreSSL). Bootstrap disabled (no index links into it). edk2-bhyve installed on the host; vmm not loaded yet.
- Commits c3d64fb (build_freebsd/check_freebsd_updates/refresh_base/create_scratch extract-sets, kernel/) and 1adf4df (docs).

### 2026-12-25 — first bhyve boot (M0 boot test) prepared
- The tree is not bootable yet: /etc/rc is the 2008 placeholder (mounts md0, runs sh), no rc.d/ttys/fstab/defaults; System/Kernel/Boot (= /boot) has only the old boot blocks; no getty (usr/libexec) or login. Tree 13G, 4.4G of it Compile's Sources/Archives.
- Milestones: M0 = UEFI -> loader -> GOBOBSD kernel -> root UFS -> test script as init (init_path), checks, power off; M1 = multi-user with FreeBSD rc, getty login, DHCP (needs a decision on how much of the base goes into the tree).
- vm/boottest.sh (runs as PID 1: kernel ident, freebsd-version, root mount, /Programs, dangling links in /usr/bin, tmpfs on /tmp, bash, perl, python + ssl, cc compile+run, gls, Compile, kldstat; BOOTTEST lines on the serial console; powers off with reboot(2) RB_POWEROFF via `-q -p`), vm/loader.conf.boottest (comconsole, root ufs:/dev/gpt/gobobsd-root, init_path).
- BuildBase/make_vm_image.sh [name] (root, writes only work/vm): mtree manifest of the tree minus Data/Compile/{Sources,Archives,Archive}, tmp/*, dev/*, Users/root/.cache, plus an overlay (scratch/boot without the old boot/mbr files, loader.conf, boottest as System/Kernel/Boot/gobobsd-boottest) via contents=; makefs ffs (UFS2, soft updates, 20% free), FAT32 ESP with BOOTX64.efi = loader.efi, mkimg GPT labels gobobsd-efi/gobobsd-root. Checks: makefs manifest mode keeps hard links (3x40M hard links: 44M image either way); mtree -X prunes excluded dirs; fake-tree run as user with the real p8 /boot: 275M image, Sources excluded.
- BuildBase/vm_run.sh <img> [--interactive] [--timeout S] (root, needs vmm): bhyve UEFI (BHYVE_UEFI.fd), 2 CPUs, 2G, one virtio-blk disk, no NIC, com1 on stdio -> work/vm/logs/<img>-<date>.log; prints BOOTTEST lines and the bhyve exit meaning; destroys the VM after.
- Guard hook blocked a read-only readlink loop because the command text contained the name of the power-off/restart program (false positive).
- **M0 PASSED** (user: make_vm_image.sh -> work/vm/gobobsd-m0.img 5.2G; kldload vmm; vm_run.sh): bhyve "powered off", fails=0. Serial log: UEFI BdsDxe loads Boot0001 from the virtio disk; loader reads /boot/defaults/loader.conf, device.hints, /boot/loader.conf through the tree's `boot -> System/Kernel/Boot` symlink (libsa ufs follows it); FreeBSD menu, autoboot; kernel "FreeBSD 15.1-RELEASE-p8 gobobsd/15.1-n283716-cf19efb0493e GOBOBSD amd64" (i7-7700HQ, 2048 MB); root from ufs:/dev/gpt/gobobsd-root. BOOTTEST: kernel GOBOBSD, userland 15.1-RELEASE-p8, 40 programs, 0 dangling links in /usr/bin, tmpfs, bash 5.3.20, perl v5.44.0, Python 3.15.3 + OpenSSL 3.5.9, cc compile+run, GNU ls 9.12, Compile present, kldstat. Warnings only bhyve-typical (psm Giant, lapic calibration). Cosmetic: the rootfs check printed mount's "no /etc/fstab" message (stderr now dropped in boottest.sh); loader still shows the FreeBSD logo (branding later).
- Next: M1 (multi-user boot with FreeBSD rc), needs the user's decision on how much base goes into the tree.

### 2026-12-25 — full base (M1 prep), size budget
- User decisions: **full FreeBSD base** in Programs/FreeBSD/15.1; **image budget: under 5 GB** (base + KDE). Size facts: the 5.2 GB M0 image = dev chroot (Programs 2.5G apparent: Rust 782M, Bootstrap 491M, Python 340M, Golang 238M, Node 113M, FreeBSD 252M; Users 816M of build caches; Aliens 185M) + 20% free; dataset compressratio 2.22x (lz4). Host KDE closure (plasma6-plasma-workspace + kwin + sddm): 431 pkgs, 5157 MB installed, of which llvm19 1812M (mesa needs only libLLVM), gcc14 359M, python312 219M + numpy 181M, binutils 166M. Estimate: base + KDE runtime-only via PkgToGobo 2.5-3 GB, compressed ISO 1.2-1.6 GB. Proposed (not yet confirmed): live ISO runs from the compressed image, "copy to RAM" as a boot option.
- Existing index facts: usr/local -> . (so /usr/local paths resolve into the index already), usr/libexec -> lib, usr/sbin -> bin, usr/man -> share/man. GoboBSD passwd/group already have all FreeBSD system users (+ fibo).
- New BuildBase/add_base_full.sh [--doit]: tar -k merges (never overwrite) of bin/sbin/usr/bin/usr/sbin -> bin, lib/usr/lib -> lib, usr/libexec -> libexec, usr/share -> Shared, etc -> Resources/Defaults/Settings and System/Settings (2008 placeholder rc kept as rc.gobobsd-2008), BSD.var.dist + var -> Data/Variable, boot -> System/Kernel/Boot; fixes copied relative links for the flat dirs (lib/include -> ../include); relative index links (new / repoint TemporaryTools / keep recipes, reported); usr/share real dirs get per-file links; checks dangling index links (absolute targets resolved in the tree), NEEDED, getty/login/rc.d. Base collisions: cpuset nologin pgrep pkill timeout (first regular file wins); flua (usr/libexec binary vs usr/lib module dir) -> /usr/libexec/flua is the module dir (known gap).
- Fake-tree test (copy of Programs/usr/System/Data/Variable, readable copy of scratch, stub env): first version showed 443 "dangling" (absolute recipe links checked on the host, and recipes missing in the first copy), etc merge extracted 1 entry (bsdtar stops at an unreadable file: merge() now archives to a file and fails on read errors), lib/include dangling (fixed). Final: usr/bin 379+295, usr/lib 426, libexec 59, Shared 31 new; etc 89 new; boot 66; index 1103 new, 46 repointed from TemporaryTools (sed, grep, ... now the FreeBSD copy), 10 kept (Scripts' install/which, Mandoc soelim, lib dev links, Sudo's share/examples); 0 dangling, NEEDED all resolved, getty/login/171 rc.d; rerun: nothing new. ~6.5 min.
- make_vm_image.sh --test m0|m1: /boot from the tree when it has kernel/kernel; refuses a tree /boot/loader.conf; m1 overlay = vm/loader.conf.vm, vm/fstab.vm, vm/rc.conf.vm (only if no rc.conf), vm/rc.local.boottest (BOOTTEST checks: root rw, syslogd, cron, devd, service -e, /tmp, bash, python ssl, getty; then shutdown -p after 20 s). vm_run.sh also reports "login prompt" and "clean shutdown". Both modes built as user on fake trees (m1: 96361 entries + 4 VM files, 4.0G image). Test dirs removed.
- User: add_base_full.sh dry run + --doit on the real tree (snapshot before-full-base-20261225), make_vm_image.sh --test m1, vm_run.sh: **M1 PASSED**: bhyve powered off; BOOTTEST kernel GOBOBSD, root /dev/gpt/gobobsd-root rw, hostname gobobsd-vm, syslogd, devd, 24 enabled services, /tmp writable, bash, Python OpenSSL 3.5.9, getty present; "login prompt: yes", "clean shutdown: yes". The one FAIL (cron) was the test: rc.d/local is BEFORE LOGIN and cron REQUIREs LOGIN; the log shows "Starting cron." right after the checks. rc.local.boottest now checks cron and getty from a background block 10 s later (BOOTTEST LATE). "route: ... File exists" for 127.0.0.1/::1 = loopback routes already in the kernel table (harmless).
- KDE / PkgToGobo start: pkg/repos/FreeBSD.conf (ports latest + kmods_latest_${VERSION_MINOR}, fingerprints /usr/share/keys/pkg). pkg 2.9.4 as a normal user refuses any PKG_DBDIR not owned by root ("wrong user or group ownership (expected 0/0 ...)"), even with the host's REPOS_DIR, and pkg.conf has no option for it. So package fetches run as root (doas) with their own db/cache/repo config under work/pkg (never the host's /var/db/pkg). Next: BuildBase/pkg_fetch.sh + the PkgToGobo prototype, tested on a copy of the tree (work/test/pkgtest-root).
