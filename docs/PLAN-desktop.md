# GoboBSD desktop plan

Status: decided 2026-12-24 (user), not started. Roadmap phases 5 (live ISO),
6 (installer) and 7 (desktop profiles).

## Decisions

- **Main boot = KDE Plasma 6.** The live ISO boots into Plasma; the display
  manager's session menu also offers the tiling WMs.
- **Live ISO runs from a ramdisk** (GhostBSD-style: the root image is loaded
  into RAM, writes go to tmpfs).
- **Installer offers all four tiling WMs:** Sway, Hyprland, niri, i3, next to
  the desktops. KDE is the default "for now".
- **Build profiles:** one `.sh` file per variant, so anyone compiling their own
  GoboBSD picks a profile and gets that image (KDE, Sway, Hyprland, niri, i3,
  later XFCE/MATE/...).

## Profiles (proposal)

```
profiles/
  base.sh          # shared: Xorg + Wayland stack, drm-kmod, seatd, dbus,
                   # audio, fonts, network, display manager
  kde.sh           # default image: Plasma 6 + SDDM, Wayland and X11 sessions
  sway.sh          # Sway + foot/fuzzel/waybar/swaylock/swayidle
  hyprland.sh      # Hyprland + hyprpaper/hyprlock/waybar
  niri.sh          # niri + fuzzel/waybar/swaylock
  i3.sh            # i3 (X11) + i3status/dmenu/rofi
```

Each profile is plain sh setting variables that the image builder and the
installer both read (no logic beyond variables), for example:

```sh
PROFILE_NAME="KDE Plasma 6"
PROFILE_INCLUDES="base"
PROFILE_PROGRAMS="Plasma Konsole Dolphin SDDM ..."   # recipes / packages
PROFILE_SERVICES="dbus sddm seatd"                   # rc.conf (or Dinit later)
PROFILE_DM="sddm"
PROFILE_SESSION_DEFAULT="plasma"                     # wayland session name
PROFILE_SESSION_FALLBACK="plasmax11"                 # VMs without DRM
```

The image builder (`BuildBase/create_image.sh <profile>`, to write) installs
`base` and the chosen profile into a fresh ROOTDIR copy. The installer offers
the same profile list (several can be ticked; the first is the default
session). The live ISO = kde.sh + the four tiling profiles' sessions.

## Login screen (research 2026-12-25, proposal)

### What exists for FreeBSD

| Login manager | FreeBSD | Notes |
|---|---|---|
| **Plasma Login Manager** (KDE's SDDM fork, default since Plasma 6.6) | **No** | Needs systemd-logind; FreeBSD support was dropped in Dec 2025 ([The Register](https://www.theregister.com/2026/01/26/plasma_6_6_systemd_login/), [Fedora change](https://fedoraproject.org/wiki/Changes/PlasmaLoginManager)). Not an option. |
| **SDDM** 0.21 (x11/sddm) | Yes, the usual KDE choice | QML themes (a GoboBSD theme is possible). Uses ConsoleKit2. X11 sessions work. **Wayland sessions started by SDDM are buggy on 15.1**: login bounces with exit 125 ([PR 296052](https://lists.freebsd.org/archives/freebsd-ports-bugs/2026-June/099398.html)); a July report says the Plasma Wayland session never becomes the active ConsoleKit session after consolekit2 2.0.0 ([kde-freebsd, PR 296799](https://mail.kde.org/pipermail/kde-freebsd/2026-July/046641.html)). Some fixes landed in the port ([FreshPorts](https://www.freshports.org/x11/sddm)); others still report it working, results vary. |
| **LightDM** 1.33.1 + lightdm-kde-greeter 6.0.4 | Yes | GhostBSD uses LightDM. Fewer Plasma integration points. |
| **ly** (x11/ly) | Yes | Console (TUI) login with FreeBSD PAM files and autologin; Wayland-friendly, no X server for the greeter; plain look. |
| greetd/tuigreet/regreet | Not in ports | Would need recipes. |

Plasma doesn't support libseat/seatd, so a Plasma session needs ConsoleKit2
(`ck-launch-session`), whatever starts it
([freebsd-desktop 2024](https://lists.freebsd.org/archives/freebsd-desktop/2024-June/004463.html)).
Sway, niri and Hyprland can use seatd. The common workaround for the SDDM
Wayland bugs is starting Plasma from the console login:
`ck-launch-session dbus-run-session startplasma-wayland`
([blog](https://blog.cabroneria.com/post/0009_freebsd15.1_wayland_no_sddm/)).

On the user's host (Intel + Nvidia laptop, FreeBSD 15.1-p8, pkg `latest`):
SDDM **does** start Plasma Wayland. sddm/dbus/seatd are enabled in
`/etc/defaults/vendor.conf` (FreeBSD's hook for distribution defaults, set up
by the user's earlier HyprBSD project), and SDDM's state.conf shows the last
session as `wayland-sessions/plasma.desktop`. The port's Plasma Wayland
session already wraps the start:
`plasma-dbus-run-session-if-needed ck-launch-session startplasma-wayland`.
sddm.conf adds a second Wayland session dir (HyprBSD's). Plasma's env sets
`KWIN_DRM_DEVICES` and a software cursor (Nvidia). The custom "Hearth
(console)" session uses the same ck-launch-session + dbus-run-session wrap.
So the SDDM Wayland bugs above don't hit this hardware; other machines may
differ, hence the fallbacks below.

**GoboBSD defaults via vendor.conf:** the same mechanism fits GoboBSD: ship
`/etc/defaults/vendor.conf` (dbus, seatd, sddm, ...) from the profile, so the
user's own `/etc/rc.conf` stays empty and overrides win.

### Proposal

1. **SDDM stays the login screen** (best Plasma integration, themeable,
   lists every session), with a GoboBSD QML theme.
2. **Guard against the Wayland bug**: the session list uses our own session
   files that wrap every Wayland session in `ck-launch-session
   dbus-run-session` (as the user's Hearth session does), and we test the
   Plasma Wayland login from SDDM on the user's hardware before release. If it
   still bounces, the default becomes Plasma X11 from SDDM, plus a
   "Plasma (Wayland, console)" path documented, until the port is fixed. We
   carry any port fix as a patch and send it upstream.
3. **ly as the fallback DM** in the profile (`PROFILE_DM="ly"`): no X server,
   so it also suits the tiling-WM-only installs.
4. **Live ISO: autologin**, no password screen (as GhostBSD does). SDDM's
   `[Autologin] User=live Session=...`; a boot script picks the session:
   `plasma` (Wayland) when `/dev/dri/card*` exists, else `plasmax11` (bhyve,
   VMs without DRM). Logging out lands in SDDM, which shows all sessions.
5. **Installed system**: no autologin by default; the installer's profile
   picker sets SDDM's default session (`[General] DefaultSession=` /
   last-used session).
6. **One look from power-on to desktop**: loader logo/brand (FreeBSD's Lua
   loader supports custom `loader_logo`/`loader_brand`), SDDM theme, Plasma
   splash (KSplash look-and-feel package), wallpaper. All shipped as one
   `GoboBSD-Artwork` recipe.

### Decided (user, 2026-12-25)

- Login screen: **SDDM**, as on the user's host (boot -> SDDM -> Plasma Wayland).
- Live ISO: **autologin** straight into Plasma (point 4 above).
- **GoboBSD logo** in the boot loader (not beastie), and the same branding in
  SDDM, splash and wallpaper.
- Still open: who designs the logo/artwork (placeholder artwork until then).

## Open questions / constraints

1. **Where the desktop software comes from.** Plasma 6 means Qt 6, KF6, Mesa,
   Wayland, wlroots (Sway/Hyprland need different wlroots versions), PipeWire,
   ... hundreds of packages. Building all of that from recipes first is months.
   This is roadmap phase 3's pkg question: the realistic path is the hybrid
   (recipes for the base, FreeBSD packages for the desktop, wrapped into
   /Programs). Decide that before the desktop work starts.
2. **VMs and Wayland.** Wayland compositors need a DRM device. bhyve's
   framebuffer (and VirtualBox without 3D) only gives scfb/X11, so in a VM
   Sway/Hyprland/niri won't start; KDE's X11 session and i3 will. The live ISO
   needs that fallback, and testing in bhyve covers only the X11 path; real
   Wayland testing is on the user's hardware (live USB, never the installed
   host).
3. **Hyprland** is the most fragile on FreeBSD (tracks aquamarine/wlroots
   closely). Keep it, but pin versions that are known to work.
4. **Nvidia 580** (Next.md): nvidia-drm for Wayland on FreeBSD; KDE Wayland
   on Nvidia needs checking on the user's hardware.
5. **Init:** rc.conf services first; Dinit (phase 8) later, so profiles list
   services by name, not rc-specific lines.

## Order

1. Finish the base (Bootstrap retired), first boot in bhyve (kernel + disk
   image, no desktop).
2. pkg-fallback decision note + experiment (phase 3).
3. base.sh (Xorg + scfb in bhyve, drm-kmod on hardware) and i3.sh first: the
   cheapest profile that is testable in bhyve end to end.
4. kde.sh (X11 session in bhyve, Wayland on hardware), then sway/niri/hyprland.
5. Ramdisk live ISO with kde.sh as default; installer profile picker.
