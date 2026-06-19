# Conventions

Generally-reusable working conventions developed across projects. These are not
project-specific — they're the patterns worth carrying everywhere.

---

## Billing safety — know where a session bills

**The trap:** an approved `ANTHROPIC_API_KEY` in `~/.claude.json`
(`customApiKeyResponses.approved`) makes interactive Claude Code sessions bill the
**Anthropic API per-token** instead of your Max/Pro subscription. This can turn a
day's work into a real, surprising bill.

**On a subscription, the `/usage` dollar figure is informational** — it's the API-rate
*equivalent* of the tokens used, not a charge. You're being billed the flat subscription.

**Defenses:**
- Keep `customApiKeyResponses.approved` empty (`[]`) unless you *intend* API billing.
- Install both billing scripts in this kit: the `statusLine` shows the state continuously;
  the `SessionStart` hook informs the model.
- Check manually any time: `bash ~/.claude/hooks/billing-check.sh`.
- To switch a session back to subscription: `/logout` then `/login`, or remove the
  approved key from `~/.claude.json` and restart.

**Mechanism note:** `SessionStart` hook stdout goes to the *model's* context and is not
reliably shown in your terminal (swallowed on `/compact`). For a *user-visible* indicator,
use a `statusLine` — Claude Code renders its one line at the terminal bottom every session.

---

## Audit-first for cross-cutting refactors

Before a refactor that spans many files (theming, shared components, helper
consolidation, rename sweeps), do a **read-only audit first** to map the full
requirements — instead of discovering snags one at a time mid-edit.

An up-front pass (search agents + grep + a dead-code check) inventories: drifted
duplicate helpers, dead code (defined-but-never-rendered), and where shared values
actually live (e.g. tokens in HTML shells vs. JS). Then you wire it in verified
increments and make one correct pass instead of many corrective ones.

---

## Memory-file format

One fact per file, with frontmatter, in a flat memory directory plus a one-line
pointer in an index (`MEMORY.md`):

```markdown
---
name: <short-kebab-case-slug>
description: <one-line summary — used to decide relevance during recall>
metadata:
  type: user | feedback | project | reference
---

<the fact. For feedback/project, follow with **Why:** and **How to apply:** lines.
Link related memories with [[their-name]].>
```

- `user` — who the user is (role, expertise, preferences).
- `feedback` — guidance on how to work; include the *why*.
- `project` — ongoing work/goals/constraints not derivable from code or git history.
- `reference` — pointers to external resources (URLs, dashboards, tickets, keys).

Check for an existing file before creating a duplicate; update in place. Don't store
what the repo already records (code structure, past fixes, git history).

---

## Secrets discipline

- A password or API key **never** passes through the model — not in a variable, a file,
  a tool argument, or any output. See the `sudop` skill for the sudo pattern.
- Scripts that need to *report* on a secret's presence should read config and print
  *state* (set / not set / approved), never the value or more than a short fragment.
- Never commit API keys, passwords, server IPs, or database dumps. Run `git status`
  and read it before every commit.
- Write secrets to files with `echo -n` (no trailing newline, which breaks auth) and
  quote carefully; never a bare `echo`.

---

## Git hygiene

- New repos live in a predictable location (e.g. `~/repos/<name>/`), not scattered.
- Batch changes — commit once per session's worth of related work, not after every edit.
- Commit messages: a concise one-line summary, then bullets for detail. Include a
  timestamp/timezone if the project standardizes on it.
- Reserve a `Co-Authored-By` trailer for the initial repo commit, not every routine commit
  (project-dependent — follow the repo's own standard).
- Confirm with a human before committing; never auto-commit.

---

## esbuild / CSP for browser apps behind a strict CSP

If a host (e.g. Cloudflare Bot Management) injects a Content-Security-Policy for real
browser requests — invisible to `curl` — runtime code generation is blocked:
`eval()`, `new Function()`, Babel-standalone, CDN UMD bundles that use eval, and
`new Worker(URL.createObjectURL(blob))` all fail in the browser while passing every
server-side test.

**Rule:** pre-compile everything at build time (esbuild IIFE bundle, all deps bundled,
no CDN script tags, static imports only). For heavy computation that would block the main
thread, use `requestAnimationFrame` chunking with a per-frame time budget — not Web Workers.
