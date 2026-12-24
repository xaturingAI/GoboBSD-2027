#!/usr/local/bin/python3 -I
"""GoboBSD host-protection guard (Claude Code PreToolUse hook).

Backstop for the rules in .claude/skills/gobobsd/SKILL.md. Prose rules alone
did not stop a previous AI from creating dirs/symlinks on the host root, so
this hook enforces the important ones mechanically.

Decisions:
  deny -> the tool call is refused, Claude sees the reason.
  ask  -> you get a permission prompt, even in auto mode.
  (no output) -> normal permission handling.

It is a regex backstop, not a sandbox: it can be fooled by deliberately
obfuscated commands. Its job is to catch honest mistakes such as an empty
$ROOTDIR turning `mkdir $ROOTDIR/System` into `mkdir /System`.
"""
import json
import os
import re
import sys

PROJECT = "/mnt/tank/GoboBSD"
HOME = os.path.expanduser("~")

# Paths Claude may write freely.
WRITE_OK = (
    PROJECT + "/",
    "/tmp/claude-%d/" % os.getuid(),
    HOME + "/.claude/",
)

# Host paths that must never be written by Claude (the running system).
HOST_SYSTEM = (
    "/boot", "/etc", "/bin", "/sbin", "/lib", "/libexec", "/usr", "/var",
    "/root", "/rescue", "/compat", "/dev", "/proc",
    # GoboBSD-style dirs must only ever exist inside a ROOTDIR, never on the host
    "/System", "/Programs", "/Users", "/Files", "/Mounts", "/Data", "/Depot",
)

ZFS_WORK = "tank/gobobsd-work"  # the only dataset Claude may snapshot/rollback/destroy


def out(decision, reason):
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": decision,
            "permissionDecisionReason": "[gobobsd-guard] " + reason,
        }
    }))
    sys.exit(0)


def norm(p):
    return os.path.normpath(p) if p else p


def is_host_system(p):
    p = norm(p)
    if p == "/":
        return True
    return any(p == d or p.startswith(d + "/") for d in HOST_SYSTEM)


def is_write_ok(p):
    p = norm(p) + "/"
    return any(p.startswith(r) for r in WRITE_OK)


def check_file_tool(ti):
    p = ti.get("file_path") or ti.get("notebook_path") or ""
    if not p:
        return
    if is_host_system(p):
        out("deny", "Refusing to write host system path %s. GoboBSD files belong "
            "under $ROOTDIR inside %s/work." % (p, PROJECT))
    if not is_write_ok(p):
        out("ask", "Write outside the GoboBSD project: %s" % p)


# (regex, decision, reason). Checked against each command segment.
BASH_RULES = [
    # --- things that can make the host unbootable -------------------------
    (r"\b(reboot|halt|poweroff)\b|\bshutdown\s+-[rhp]|\binit\s+[06]\b",
     "deny", "Never reboot/halt the host."),
    (r"\bbectl\s+(activate|destroy|rename|umount|unmount)\b",
     "deny", "Boot environment changes are the user's job."),
    (r"\bzpool\s+(create|destroy|labelclear|set|attach|detach|replace|"
     r"import|export|upgrade|split|reguid|online|offline|remove|add|clear)\b",
     "deny", "zpool changes on the host are forbidden. Use file-backed pools in work/ only via the user."),
    (r"\b(boot0cfg|efibootmgr|gptzfsboot|fdisk|bsdlabel|zpool-features)\b",
     "deny", "Bootloader / partition-table tools must not touch host disks."),
    (r"\b(swapon|swapoff)\b", "deny", "Do not change host swap."),
    (r"\b(installworld|installkernel|distribution|delete-old(-libs)?)\b(?!.*\bDESTDIR=\S)",
     "deny", "installworld/installkernel without DESTDIR= would overwrite the host OS."),
    (r"\bsysrc\b(?!.*\s-[fR]\s)", "deny",
     "sysrc without -f/-R edits the host rc.conf. Use sysrc -R $ROOTDIR or -f <file>."),
    (r"\bchflags\s+-R\s+noschg\s+/(\s|$)", "deny", "chflags -R on /"),
    (r"\brm\s+(-\S+\s+)*/(boot|etc|bin|sbin|lib|libexec|usr|var|root|home|mnt|mnt/tank)?/?(\s|\*|$)",
     "deny", "rm on a host top-level directory."),
    (r"\brm\s+(-\S+\s+)*[\"']?\$\{?\w+\}?/?[\"']?(\s|$)",
     "ask", "rm of a bare $VARIABLE: if it is empty this hits the wrong place. Use ${VAR:?}."),
    # --- writes into host system dirs via shell ---------------------------
    (r"(>|>>|\btee\b(\s+-a)?)\s*/(boot|etc|bin|sbin|lib|libexec|usr|var|root|System|Programs|Users|Files|Mounts)\b",
     "deny", "Redirecting output into a host system path."),
    (r"\b(mkdir|ln|install|cp|mv|touch|chown|chmod|chflags)\b[^;&|]*\s/(System|Programs|Users|Files|Mounts|Depot|Data)\b",
     "deny", "Creating/modifying GoboBSD dirs at the HOST root (/System, /Programs...). They belong in $ROOTDIR."),
    (r"\b(mkdir|ln|cp|mv|install)\b[^;&|]*\s/(boot|etc|bin|sbin|lib|libexec|usr|var|root)(/|\s|$)(?!.*\b(DESTDIR|ROOTDIR)\b)",
     "deny", "Writing into a host system directory."),
    (r"\b(mkdir|ln|cp|mv|rm|tar)\b[^;&|]*[\"']?\$\{?(ROOTDIR|DESTDIR|BOOTDIR|BASEDIR|TOOLDIR|ROOT|WORK)\}?[/\"']",
     "ask", "Command uses $ROOTDIR-style variables unguarded; an empty value means the host root. Prefer ${VAR:?}."),
    # --- devices / disks -------------------------------------------------
    (r"\bdd\b[^;&|]*\bof=/dev/(?!md\d|null|zero)", "deny", "dd to a real device."),
    (r"(\bgpart\s+(create|destroy|add|delete|bootcode|modify|resize|set|unset|recover|commit)\b|"
     r"\b(newfs|newfs_msdos|tunefs)\b)(?![^;&|]*\b/?(dev/)?md\d)", "deny",
     "Partitioning/formatting a non-md device. Use mdconfig-backed images or bhyve disk files."),
    (r"\bgpart\s+(create|destroy|add|delete|bootcode|modify|resize|set|unset|recover|commit)\b|\b(newfs|newfs_msdos|mdconfig|tunefs)\b", "ask", "Disk image operation (md device)."),
    # --- privileged / host-state actions: always show the user ------------
    (r"\b(doas|sudo|su)\b", "ask", "Privileged command."),
    (r"\bchroot\b", "ask", "Entering a chroot."),
    (r"(^|[;&|(]\s*|\b(doas|sudo|env)\s+(-\S+\s+)*)u?mount(_\w+)?\s+\S", "ask", "mount/umount changes host mount state."),
    (r"\bkld(load|unload)\b", "ask", "Loading/unloading kernel modules on the host."),
    (r"\bjail\b|\bjexec\b|\bbhyve(ctl|load)?\b", "ask", "Jail/VM operation."),
    (r"\bpkg(-static)?\s+(install|add|delete|remove|autoremove|upgrade|clean|lock)\b(?![^;&|]*(\s-r\s|\s-c\s|\s-j\s|--rootdir|--chroot|--jail))",
     "ask", "pkg change on the HOST. For GoboBSD use pkg -r $ROOTDIR or -c."),
    (r"\bservice\s+\S+\s+(start|stop|restart|enable|disable)\b", "ask", "Host service change."),
    (r"\bgit\s+(push\s+.*(-f|--force)|reset\s+--hard|clean\s+-\S*[fdx])", "ask", "Destructive git operation."),
]


def check_zfs(cmd):
    for m in re.finditer(r"\bzfs\s+(destroy|rollback|rename|promote|set|create|inherit|receive|recv|mount|umount|unmount)\b([^;&|]*)", cmd):
        args = m.group(2)
        if ZFS_WORK not in args:
            out("deny", "zfs %s outside %s is forbidden (host datasets like nvbsd/ROOT must not be touched)."
                % (m.group(1), ZFS_WORK))
        if m.group(1) in ("destroy", "rollback"):
            out("ask", "zfs %s on the work dataset (data loss)." % m.group(1))


def check_bash(cmd):
    if not cmd:
        return
    check_zfs(cmd)
    asks = []
    for rx, decision, reason in BASH_RULES:
        if re.search(rx, cmd):
            if decision == "deny":
                out("deny", reason)
            asks.append(reason)
    # BuildBase scripts: refuse to run them unless create_env.inc is guarded.
    if re.search(r"\b(create_\w+|remove_rootdir|enter_chroot|run_bootstrap|get_resources)\.sh\b", cmd):
        env = os.path.join(PROJECT, "BuildBase", "create_env.inc")
        try:
            text = open(env).read()
        except OSError:
            text = ""
        if "gobobsd_env_check" not in text:
            out("deny", "BuildBase/create_env.inc has no safety check (gobobsd_env_check). "
                "Fix it first, see the gobobsd skill, 'Fix #1'.")
        asks.append("Running a BuildBase build script.")
    if asks:
        out("ask", " / ".join(dict.fromkeys(asks)))


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return
    tool = data.get("tool_name", "")
    ti = data.get("tool_input") or {}
    if tool in ("Write", "Edit", "NotebookEdit", "MultiEdit"):
        check_file_tool(ti)
    elif tool == "Bash":
        check_bash(ti.get("command", ""))


if __name__ == "__main__":
    main()
