# GoboBSD

Before doing ANY work in this repo, load the `gobobsd` skill
(`.opencode/skills/gobobsd/SKILL.md`) and follow its safety rules. The Claude
Code copy is `.claude/skills/gobobsd/SKILL.md`; both say the same thing, and
the stricter rule wins.

Short version:
- This host is the user's daily driver. Never write outside `/mnt/tank/GoboBSD`
  (build output goes in `work/`), never create `/System`, `/Programs` and similar dirs on the host root,
  and never touch boot environments, zpools or real disks.
- Guard every `$ROOTDIR`/`$DESTDIR` with `gobobsd_env_check` or `${VAR:?}`.
- Never run `doas`/`sudo` yourself. Give the user one short command per line.
- Test images and kmods in bhyve, not on the host.
- If the guard hook (`opencode.json` rules or `.opencode/plugins/gobobsd-guard`,
  which runs `.claude/hooks/gobobsd_guard.py`) denies something, explain why to
  the user. Don't work around it, including via Code Mode `execute`.
- Write code with the edit/write tools, never through a shell heredoc.
- Log progress in `docs/PROGRESS.md`; current state and next commands are in `Next.md`.

Roadmap: `.opencode/skills/gobobsd/roadmap.md`.
