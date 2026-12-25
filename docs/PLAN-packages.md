# GoboBSD plan: where the desktop software comes from

Status: **decided 2026-12-25 (user): option E** (recipes for the base,
FreeBSD packages converted into /Programs by PkgToGobo for the desktop).
Next: the 5-package experiment below. Roadmap phase 3; feeds the KDE profile
(`docs/PLAN-desktop.md`).

## The problem

GoboBSD builds its own software with Compile recipes into
`/Programs/<Name>/<Version>`, with `/usr` as a symlink index. That works for the
base and toolchain (about 40 recipes so far). A Plasma 6 desktop is a different
size:

- Plasma 6.8.4, KDE Frameworks 6.32.0, Qt 6.11, Mesa 26.2, PipeWire 1.6,
  Wayland/XWayland, drm-kmod, fonts, icon themes, D-Bus, ConsoleKit2, SDDM, and
  KDE Gear apps: several hundred programs.
- The user's host already runs this stack from FreeBSD packages (1498 packages
  installed: qt6-base 6.11.3, plasma6-kwin 6.8.3, kf6 6.32.0, mesa-dri 26.2.2,
  pipewire, sddm 0.21, hyprland 0.57.2, drm-latest-kmod, wine-proton,
  linux-steam-utils).
- Writing, verifying and maintaining recipes for all of it is months of work,
  and keeping up with KDE's monthly releases is permanent work.

FreeBSD packages are built for `PREFIX=/usr/local` and the path is compiled in.
`pkg -r <root>` only changes the root, not the prefix; FreeBSD's pkg author
called relocatable packages "broken by design" because builds hard-code paths
([freebsd-pkg 2014](https://lists.freebsd.org/pipermail/freebsd-pkg/2014-January/000211.html),
[pkg -c vs -r, 2023](https://lists.freebsd.org/archives/freebsd-hackers/2023-February/001870.html)).
Many ports' install scripts aren't `PKG_ROOTDIR`-aware either
([bug 209823](https://bugs.freebsd.org/bugzilla/show_bug.cgi?id=209823),
[bug 280458](https://lists.freebsd.org/archives/freebsd-perl/2024-July/002937.html)).

Measured on the host (read-only, files of each installed package that contain
the string `/usr/local`):

| Package | Files | Files containing `/usr/local` | Direct deps |
|---|---|---|---|
| qt6-base 6.11.3 | 4494 | 61 | 54 |
| kf6-kio 6.32.0 | 804 | 33 | 27 |
| mesa-dri 26.2.2 | 74 | 7 | 18 |
| pipewire 1.6.12 | 419 | 48 | 15 |
| sddm 0.21.0 | 208 | 10 | 12 |
| hyprland 0.57.2 | 648 | 5 | 32 |
| wine-proton 11.0.3 | 2567 | 88 | 31 |

Few files carry the path, but they are the important ones (the main
libraries, plugin loaders, config readers: e.g. Mesa's driver search path,
Qt's plugin path), so the packages can't simply be moved without the
`/usr/local` path still resolving. Hence option C's `/usr/local` index link.

## Options

### A. Recipes only
Every desktop program gets a Compile recipe.
- + Pure GoboLinux model; every program versioned in /Programs.
- − Months before a first desktop; Qt/KDE/Mesa need FreeBSD patches that the
  ports tree already carries (we would copy them by hand); permanent upkeep.

### B. pkg owns /usr/local (a non-Gobo area)
The installed system runs plain `pkg` into `/usr/local`, as on FreeBSD.
- + Works today, binary updates from FreeBSD, all ports patches included.
- − Two worlds: /Programs for the base, a classic /usr/local for the desktop.
  No versioned dirs, no SymlinkProgram, no side-by-side versions for most of
  what the user sees. GoboBSD becomes "FreeBSD with a Gobo base".

### C. Convert packages into /Programs (PkgToGobo)
A tool takes a FreeBSD package (`.pkg` = tar + manifest), unpacks it into
`/Programs/<Name>/<Version>/` with the `/usr/local` prefix stripped, and links
it into the index like any recipe. Because the paths inside the binaries say
`/usr/local`, **`/usr/local` becomes part of the index**: `/usr/local` is a
symlink to `/usr` (or a second index that mirrors it), so
`/usr/local/lib/qt6/plugins/x` resolves to `/usr/lib/qt6/plugins/x`, a link into
`/Programs/Qt6-Base/6.11.3/lib/qt6/plugins/x`. This is the same trick GoboLinux
uses for `/usr`.
- + Gobo layout for everything; FreeBSD's binaries and patches; fast.
- + A program can later be replaced by a recipe of the same name without
  anything else noticing.
- − Needs a converter that does what pkg does at install time:
  - dependencies: read the repo catalog (`pkg rquery`) and convert the closure;
  - `@sample` config files -> `Resources/Defaults/Settings` (as recipes do);
  - users/groups from the manifest (`pw` in the target);
  - pkg's Lua/shell scripts and **triggers** (ldconfig, fc-cache,
    glib-compile-schemas, gtk-update-icon-cache, update-mime-database,
    kbuildsycoca) run after linking;
  - `/usr/local/etc` -> must resolve to `/System/Settings` (one more index link);
  - rc.d scripts in `/usr/local/etc/rc.d` keep working through the same link.
- − Kernel modules (drm-kmod, nvidia-driver, our kmods) must stay in
  `/boot/modules`: the loader reads `/boot` before any index exists. They are
  the exception, installed there and recorded.
- − Updates: the converter must know which pkg version is installed (its own
  small database in `/Programs/<Name>/<Version>/Resources/PkgOrigin`).

### D. Build ports with PREFIX=/Programs/<Name>/<Version> (poudriere)
- + Correct paths in every binary.
- − One poudriere jail per package version; many ports break with a
  non-default PREFIX; full rebuilds of the Qt/KDE stack locally (hours each
  time). The heaviest option.

### E. Hybrid: C for the desktop, recipes for the base (recommended)
Recipes stay the primary path (base, toolchain, languages, admin tools, the
user's own software). The desktop stack (Xorg/Wayland, Mesa, Qt, KDE, PipeWire,
fonts, browsers, Wine/Steam) comes from FreeBSD packages through PkgToGobo.
Anything can move to a recipe later, one package at a time.

## Experiment before deciding (about 1 day of work)

Build a first `PkgToGobo` prototype (sh, in Scripts' style) and convert into
a **copy** of the chroot (`work/test/pkgtest-root`, never the real tree):

| Package | Why it is in the test |
|---|---|
| `libpng` (or `jpeg-turbo`) | plain library + .pc file: index links, pkg-config |
| `dbus` | daemon with an rc.d script, a user/group, `@sample` config, post-install script |
| `qt6-base` | big library with plugins found through compiled-in /usr/local paths |
| `konsole` | Qt/KDE app with a deep dependency closure, desktop file, icons, triggers |
| `drm-latest-kmod` | kernel module: the /boot/modules exception |

Pass criteria: every converted package lands in `/Programs`, nothing outside
`/Programs`, `/System` and `/boot/modules` is written; `pkg-config` finds the
library; `ldd` resolves every NEEDED through the index; dbus starts from its
rc.d script in the chroot; konsole starts under Xvfb or in the bhyve X11 test
(once the console ISO boots); the kmod loads in bhyve.

## Decisions and open questions

1. ~~A, B, C/E or D?~~ **E** (user, 2026-12-25).
2. Open: should plain `pkg` still be usable on an installed GoboBSD for
   one-off programs (into a separate `/Programs/PkgCompat`), or only through
   PkgToGobo? Can wait until the experiment works.
3. Repository: proposed **`latest`** + `kmods_latest_1`, the same as the
   user's host (which runs KDE, SDDM and Wayland from it today). `quarterly`
   remains the alternative if churn becomes a problem. The host also uses
   pkgbase (`base_release_1`) and its own HyprBSD repo; GoboBSD builds its base
   from source (build_freebsd.sh), so it takes only the ports repos.
