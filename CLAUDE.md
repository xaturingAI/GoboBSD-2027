# GoboBSD

Before doing ANY work in this repo, load the `gobobsd` skill
(`.claude/skills/gobobsd/SKILL.md`) and follow its safety rules.

Short version:
- This host is the user's daily driver. Never write outside `/mnt/tank/GoboBSD`
  (build output goes in `work/`), never create `/System`, `/Programs` and similar dirs on the host root,
  and never touch boot environments, zpools or real disks.
- Guard every `$ROOTDIR`/`$DESTDIR` with `gobobsd_env_check` or `${VAR:?}`.
- Test images in bhyve, not on the host.
- If the guard hook denies something, explain why to the user. Don't work around it.
- Log progress in `docs/PROGRESS.md`.
