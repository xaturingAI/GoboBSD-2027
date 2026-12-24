// GoboBSD host-protection guard (OpenCode permission hook).
//
// Backstop for the rules in .opencode/skills/gobobsd/SKILL.md. It runs the
// SAME Python guard that Claude Code uses (.claude/hooks/gobobsd_guard.py),
// so there is one rule table, not two. `deny` is final; `ask` shows the
// reason in the permission prompt.
//
// This is not a sandbox: it is a regex backstop for honest mistakes such as an
// empty $ROOTDIR turning `mkdir $ROOTDIR/System` into `mkdir /System`.
//
// If the Python guard cannot run, shell commands and outside writes are
// escalated to `ask` (never silently allowed).

import { spawnSync } from "node:child_process"
import path from "node:path"

const PROJECT = "/mnt/tank/GoboBSD"
const GUARD = PROJECT + "/.claude/hooks/gobobsd_guard.py"
const PYTHON = "/usr/local/bin/python3"
const HOME = process.env.HOME || ""

// Places this agent may write without asking. Everything else is passed to the
// Python guard. (Claude's copy also allows ~/.claude/ and /tmp/claude-<uid>/;
// these are the OpenCode equivalents plus the project itself.)
const WRITE_OK = [
  PROJECT + "/",
  "/tmp/opencode/",
  HOME + "/.config/opencode/",
  HOME + "/.local/share/opencode/",
]

function norm(p) {
  if (!p) return p
  const abs = p.startsWith("/")
  const out = []
  for (const seg of p.split("/")) {
    if (seg === "" || seg === ".") continue
    if (seg === "..") {
      if (out.length) out.pop()
      else if (!abs) out.push("..")
    } else {
      out.push(seg)
    }
  }
  return (abs ? "/" : "") + out.join("/")
}

function writeOk(p) {
  const withSlash = norm(p).replace(/\/+$/, "") + "/"
  return WRITE_OK.some((root) => withSlash.startsWith(root))
}

function runGuard(toolName, toolInput) {
  let res
  try {
    res = spawnSync(PYTHON, ["-I", GUARD], {
      input: JSON.stringify({ tool_name: toolName, tool_input: toolInput }),
      encoding: "utf8",
      timeout: 8000,
    })
  } catch (err) {
    return { effect: "ask", reason: "[gobobsd-guard] cannot run the guard: " + err }
  }
  if (res.error || typeof res.stdout !== "string") {
    return {
      effect: "ask",
      reason: "[gobobsd-guard] cannot run " + GUARD + ": " + (res.error ? res.error.message : "no output"),
    }
  }
  const text = res.stdout.trim()
  if (!text) return null
  let payload
  try {
    payload = JSON.parse(text)
  } catch {
    return { effect: "ask", reason: "[gobobsd-guard] unreadable guard output" }
  }
  const hs = payload && payload.hookSpecificOutput ? payload.hookSpecificOutput : {}
  if (hs.permissionDecision === "deny") {
    return { effect: "deny", reason: hs.permissionDecisionReason || "denied by gobobsd guard" }
  }
  if (hs.permissionDecision === "ask") {
    return { effect: "ask", reason: hs.permissionDecisionReason || "gobobsd guard wants confirmation" }
  }
  return null
}

export default {
  id: "gobobsd-guard",
  async setup(ctx) {
    // Loud self-test at load: the canary must be denied.
    const canary = runGuard("Bash", { command: "mkdir /System/Links" })
    if (!canary || canary.effect !== "deny") {
      console.error(
        "[gobobsd-guard] NOT ARMED: canary command was not denied. Check " + GUARD + " and " + PYTHON,
      )
    } else {
      console.log("[gobobsd-guard] armed (shared rules: " + GUARD + ")")
    }

    await ctx.permission.hook("evaluate", (event) => {
      const action = event.action
      const resources = Array.isArray(event.resources) ? event.resources : []

      // Prefer "ask" over "allow" when the guard cannot decide.
      let ask = null

      if (action === "shell" || action === "bash") {
        for (const cmd of resources) {
          const d = runGuard("Bash", { command: cmd })
          if (!d) continue
          if (d.effect === "deny") {
            event.effect = "deny"
            event.message = d.reason
            return
          }
          if (d.effect === "ask" && !ask) ask = d.reason
        }
      } else if (action === "edit") {
        for (const p of resources) {
          const abs = norm(p.startsWith("/") ? p : path.join(PROJECT, p))
          if (writeOk(abs)) continue
          const d = runGuard("Write", { file_path: abs })
          if (!d) continue
          if (d.effect === "deny") {
            event.effect = "deny"
            event.message = d.reason
            return
          }
          if (d.effect === "ask" && !ask) ask = d.reason
        }
      }

      if (ask) {
        event.effect = "ask"
        event.message = ask
      }
    })
  },
}
