# Next steps — GoboBSD

Last updated: 2026-12-10. Full history: `docs/PROGRESS.md`.

> **2026-12-22 status:** section 2 is DONE (base man pages, locale,
> CoreUtils 9.12, Mandoc 1.14.6, apropos; 04 now updates unedited
> settings). Section 3.1 step 1 DONE: PCRE2, Sed, Grep, FindUtils, Gawk,
> DiffUtils compiled. 3.1 steps 2-3 DONE: Make 4.4.1, Readline 8.3,
> Bash 5.3.20 (base ncurses and base less kept: add_base_terminal.sh).
> Bootstrap's bash moved to Bootstrap/1.0/replaced. GoboBSD_Reicpes at
> 202676c, **2 commits not pushed**. Next: 3.1 step 4 (tar decision).
> After a reboot, first: `doas zfs mount tank/gobobsd-work`
> (mountpoint is `/mnt/tank/GoboBSD/work`; the pool has no altroot now).

## Prompt for the AI (read this first)

You are helping build **GoboBSD**: the GoboLinux filesystem layout and tools
(`/Programs/<Name>/<Version>`, `/System/{Settings,Environment,Tasks,Aliens}`,
`/Data`, `/usr` as the symlink index, Scripts + Compile) ported to
**FreeBSD 15.1**. Everything you make is for **FreeBSD / GoboBSD, not Linux**:
use FreeBSD tools and APIs (sysctl, jails, nullfs, rtld, `pkg -r`), never
`/proc`, Linux namespaces, overlayfs or GNU-only assumptions, unless the GNU
tool is a GoboBSD recipe or part of the bootstrap.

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
  Never `RemoveProgram` the "old" version after compiling a revision.
- Log every step in `docs/PROGRESS.md`.

**Design decisions (user):**
- Current GoboLinux layout (`/Data`, `/Mount`, `/usr` as index).
- **FreeBSD tools keep the plain names in `/usr/bin`** (rc scripts expect BSD
  `sed`, `stat`, `date`). GNU recipes install g-prefixed names (`gls`, `gsed`)
  plus `libexec/gnubin` with the plain names, put first in PATH by the
  recipe's `Resources/Environment`. Name clashes with base get renamed like
  FreeBSD ports do (`stat` -> `gnustat`, because base has `gstat(8)`).
- No unionfs: Compile installs without the union sandbox for now; the real
  sandbox will be a jail/nullfs Runner (`docs/PLAN-runner-recipes.md`).
- apropos/whatis via a Mandoc recipe built with `READ_ALLOWED_PATH=/Programs`.

---

## 1. Done so far

| Area | State |
|---|---|
| Base | FreeBSD 15.1 base in `/Programs/FreeBSD/15.1`, GoboLinux layout, Bootstrap toolset `/Programs/Bootstrap/1.0` (GNU tools, perl 5.44, python 3.15, pip) |
| Toolkit | Scripts + Compile `git-20261209` installed (Scripts patches 0001-0008, Compile 0001-0004). Old `git-20261208` removed |
| Compile | Works end to end: download, verify, build, install (no sandbox), SymlinkProgram, dependencies (Curl built as Git's dependency) |
| Recipes in chroot | Hello 2.12.3, Curl 8.24.0, Git 2.56.1-r1 (with man pages) |
| git | `git clone https://...` works; Compile's GenBuildInformation no longer says `git: command not found` |
| Aliens | PIP3 and CPAN work (`PIP3:tabulate`, `CPAN:Try::Tiny`, meson via PIP3), `/System/Aliens`, `--met` checks |
| man | FreeBSD `man` + `mandoc` in the tree; `man git`, `git help log` work; bashrc no longer aliases `man` to the missing pinfo |
| GoboBSD_Reicpes | Commits a4ede2c (Hello, Curl, Git) and 7f53d18 (Git r1) — **not pushed yet** |

Ready but not run yet (section 2):
- `create_rootdir.sh`: base man pages, `login.conf.db`, man tools (test PASS).
- `BuildBase/add_base_manpages.sh`: base man pages for the existing chroot.
- Recipes in `work/recipes-seed`: **CoreUtils 9.12**, **Mandoc 1.14.6**.

Known problems these commands fix:
- `man ls`, `man cat` ...: "No manual entry" (no base man pages in the tree).
- Garbled `’` in man pages: no `/etc/login.conf.db`, so `su -l` never sets
  `LANG=C.UTF-8`.
- `apropos` finds nothing: FreeBSD's makewhatis skips the `/usr/share/man`
  links into `/Programs` ("outside base directory").

---

## 2. Commands to run now (in this order)

### 2.1 Push the recipes (host)
```
doas zfs snapshot tank/gobobsd-work@before-coreutils-20261210
cd /mnt/tank/GoboBSD/work
doas cp -p scratch/etc/login.conf.db rootdir/etc/
cd /mnt/tank/GoboBSD/BuildBase
doas sh add_base_manpages.sh
cd /mnt/tank/GoboBSD/work
doas cp -R recipes-seed/CoreUtils rootdir/Data/Compile/Recipes/
doas cp -R recipes-seed/Mandoc rootdir/Data/Compile/Recipes/
doas cp distfiles/recipes/mandoc-1.14.6.tar.gz rootdir/Data/Compile/Archives/
add_base_manpages.sh prints the ROOTDIR it uses first; it should be /mnt/tank/GoboBSD/work/rootdir. It should end with about 11,184 pages linked.


! git -C /mnt/tank/GoboBSD/work/upstream/GoboBSD_Reicpes push origin master
```
(Or in a normal terminal without the `! `.)

### 2.2 Snapshot (host)
```
doas zfs snapshot tank/gobobsd-work@before-coreutils-20261210
```

### 2.3 Locale and base man pages (host)
```
cd /mnt/tank/GoboBSD/work
doas cp -p scratch/etc/login.conf.db rootdir/etc/
cd /mnt/tank/GoboBSD/BuildBase
doas sh add_base_manpages.sh

locale | head -2
echo 'export MANPATH=":/Programs/Bootstrap/1.0/share/man"' >> /Programs/Bootstrap/1.0/Resources/Environment
rm -f /System/Environment/Cache
Compile --batch CoreUtils 2>&1 | tee /Data/Variable/tmp/coreutils.log
Compile --batch Mandoc 2>&1 | tee /Data/Variable/tmp/mandoc.log
exec bash -l
type ls stat makewhatis
man ls | head -5
man gmake | head -3
makewhatis /usr/share/man
apropos git | head -3
```
`add_base_manpages.sh` prints the paths it uses first: ROOTDIR must be
`/mnt/tank/GoboBSD/work/rootdir`. It should end with
"Base manual pages: ~11184 linked".

### 2.4 Copy the new recipes and the mandoc tarball (host)
```
cd /mnt/tank/GoboBSD/work
doas cp -R recipes-seed/CoreUtils rootdir/Data/Compile/Recipes/
doas cp -R recipes-seed/Mandoc rootdir/Data/Compile/Recipes/
doas cp distfiles/recipes/mandoc-1.14.6.tar.gz rootdir/Data/Compile/Archives/
```
(coreutils-9.12.tar.xz is already in Archives from the bootstrap.)

### 2.5 Re-enter the chroot (host)
Leave the chroot shell first (`exit`), so `su -l` reads login.conf.db:
```
cd /mnt/tank/GoboBSD/BuildBase
doas sh enter_chroot.sh
```

### 2.6 In the chroot
Check the locale (must show `LANG=C.UTF-8`):
```
locale | head -2
```
Bootstrap's man pages (GNU tools) in the man path:
```
echo 'export MANPATH=":/Programs/Bootstrap/1.0/share/man"' >> /Programs/Bootstrap/1.0/Resources/Environment
rm -f /System/Environment/Cache
```
Build the two recipes:
```
Compile --batch CoreUtils 2>&1 | tee /Data/Variable/tmp/coreutils.log
Compile --batch Mandoc 2>&1 | tee /Data/Variable/tmp/mandoc.log
exec bash -l
```
SymlinkProgram will report conflicts for Mandoc's apropos/whatis/makewhatis/
mandoc in /usr/bin and keep FreeBSD's links: expected (PATH picks Mandoc's).

### 2.7 Check (in the chroot)
```
type ls stat makewhatis
ls --version | head -1
/usr/bin/ls -d /
man ls | head -5
man gmake | head -3
makewhatis /usr/share/man
apropos git | head -3
```
Expected:
- `ls`, `stat` -> `/Programs/CoreUtils/Current/libexec/gnubin/...`
- `makewhatis` -> `/Programs/Mandoc/Current/bin/makewhatis`
- `ls --version` says GNU coreutils 9.12; `/usr/bin/ls` is still FreeBSD's.
- `man ls` shows FreeBSD's ls(1) page, no garbled characters.
- `apropos git` lists git pages.

If anything fails: say "check the log" (logs in `/Data/Variable/tmp/`).

### 2.8 After it works (AI)
- Commit CoreUtils/9.12 and Mandoc/1.14.6 to GoboBSD_Reicpes; user pushes.
- Make step 04 replace the live `/Programs/Scripts/Settings/bashrc` when its
  default changes (`UpdateSettings --auto` kept the old one).
- Move the Bootstrap MANPATH into 04 for good (already in
  `04_install_toolkit.sh`; the `echo >>` above is only for this chroot).

---

## 3. Next steps after CoreUtils

### 3.1 Replace Bootstrap with real recipes (gnubin pattern)
In this order, each verified and compiled in the chroot:
1. Sed, Grep, FindUtils, Gawk, DiffUtils (the GNU text tools Scripts need)
2. Make (GNU make as `gmake` + gnubin `make`; BSD `make` stays bmake)
3. Bash, Readline, NCurses (check base libncursesw first), Less
4. Tar/Gzip/Xz (decide: base bsdtar vs GNU tar for Compile's unpacking)
5. Perl and Python as real recipes (then the Alien wiring moves from step 04
   into their recipes, as on GoboLinux: site.py patch, PERL5LIB, MyConfig.pm)
6. Autotools, Libtool, M4, Pkgconf (build tools)
Then point `/usr/bin/{bash,python3,real_install}` at the recipes and retire
`/Programs/Bootstrap`.

### 3.2 Compile / Scripts follow-ups
- No sandbox yet: files a `make install` writes outside `/Programs/<Name>`
  aren't caught. Add a before/after check (file list or `find -newer`) until
  the jail Runner exists.
- `exit_chroot.sh` / `remove_rootdir.sh`: verify they catch a leftover
  SandboxInstall nullfs mount (`gobobsd_mounts_under`).
- SymlinkProgram makes absolute links inside the chroot; check the
  relative-links option before building the ISO.
- Periodic `makewhatis` (FreeBSD's weekly 320.whatis uses base makewhatis):
  point it at Mandoc's later.
- Aliens still untested: RubyGems, LuaRocks, Cabal, CTAN (need Ruby, Lua,
  GHC, TeX recipes first).

### 3.3 Later (only once the base system is complete)
- jail + nullfs Runner (sandboxed installs), binary packages, pkg fallback.
- Boot it: kernel config, live ISO (`makefs -t cd9660`, EFI + BIOS), test in bhyve.
- ZFS installer (bhyve only).
- Desktop: KDE Plasma 6, Nvidia 580, Wine / proton-cachyos, Lib32.
- The user's kmods (ntsync, winesud, Wi-Fi ath10k), tested in bhyve.
See `docs/PLAN-runner-recipes.md` and the gobobsd skill's roadmap.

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
