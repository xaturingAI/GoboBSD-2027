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
