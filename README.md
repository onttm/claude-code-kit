# claude-code-kit

Reusable [Claude Code](https://claude.com/claude-code) hooks, skills, and conventions —
the bits worth carrying from machine to machine and project to project.

Everything here is **read-only and secret-free**: the scripts inspect local config to
*report* state, they never print, store, or transmit a password or API key.

## What's inside

| Path | What it is |
|------|-----------|
| `hooks/billing-check.sh` | `SessionStart` hook — tells the *model* where this session's usage bills (subscription vs. Anthropic API), with a loud warning when an API key is active. |
| `hooks/billing-statusline.sh` | `statusLine` command — a persistent, always-visible line at the bottom of your terminal: green `💳 Max · you@email` normally, red `⚠ API BILLING` when an approved API key is in use. |
| `skills/sudop/` | The **sudop** skill — a sudo-passthrough convention: the password goes straight to the local sudo daemon and **never** passes through Claude. |
| `hooks/lint-on-edit.sh` | `PostToolUse` hook — lints every file Claude writes (`shellcheck` / `yamllint` / JSON) and feeds findings straight back into the model's context, so a syntax or quoting bug is caught in the turn that introduced it. Silent when clean; degrades to built-in checks when a linter is absent; skips Go-templated YAML. |
| `docs/CONVENTIONS.md` | Hard-won, generally-reusable working conventions (billing safety, audit-first refactors, memory-file format, git hygiene, terminal/TUI settings, esbuild/CSP). |
| `docs/VERIFICATION.md` | **How to avoid shipping confident wrongness** — eleven rules derived from real, expensive failures. The counterpart to linting: it targets wrong *reasoning*, which no linter catches. |

## Why the two billing scripts both exist

They answer the same question — *"is this session quietly billing the API per-token instead
of my subscription?"* — for two different audiences:

- **The hook** feeds its output into the **model's** context. Useful, but Claude Code does
  **not** reliably render hook stdout to *your* terminal — and on a `/compact` it's swallowed
  entirely. So the hook informs Claude, not you.
- **The statusLine** is the tool for a **user-visible** indicator. Claude Code runs the
  command continuously and renders its one line at the bottom of the terminal, every session.

Run them together: the hook keeps Claude honest, the statusLine keeps *you* informed.

This pair exists because an approved `ANTHROPIC_API_KEY` once turned interactive sessions
into per-token API charges — a real, surprising bill. See `docs/CONVENTIONS.md` →
*Billing safety*.

## Install

```bash
git clone https://github.com/onttm/claude-code-kit.git
cd claude-code-kit
bash install.sh
```

`install.sh` is **idempotent and safe**:

1. Backs up your current `~/.claude/settings.json` to `settings.json.bak.<timestamp>`.
2. Symlinks `hooks/*.sh` into `~/.claude/hooks/` (so future `git pull`s update them in place).
3. Symlinks `skills/*` into `~/.claude/skills/`.
4. Merges the `statusLine`, `SessionStart`, and `PostToolUse` keys into `settings.json`
   **without clobbering** your existing keys. If a key already points at this kit, it's
   left alone.

### Dependencies

The installer checks the recommended dependencies and, by default, **asks** before installing
any that are missing. Nothing is ever installed silently unless you ask for it:

```bash
bash install.sh              # prompt before installing (default)
bash install.sh --yes        # install without prompting — for unattended installs
bash install.sh --no-deps    # never install; report and use fallbacks
```

`CCK_INSTALL_DEPS=ask|yes|no` does the same thing via the environment. With no flag on a
non-interactive shell, nothing is installed and the exact command to run is printed instead.

A failed or declined install is never fatal — every hook degrades to a weaker built-in check:

| Dependency | Needed for | Without it |
|---|---|---|
| `jq` | required — the lint hook parses its payload with it | lint hook does nothing |
| `python3` | required — settings merge, JSON/YAML checks | installer cannot run |
| `shellcheck` | real shell analysis | shell files get `bash -n` syntax check only |
| `yamllint` | real YAML linting | YAML gets a plain parse check only |

It changes nothing else and never touches a secret. Re-run it any time after a `git pull`.

## Uninstall

Delete the symlinks in `~/.claude/hooks/` and `~/.claude/skills/`, then restore the most
recent `~/.claude/settings.json.bak.*`.

## License

MIT — see `LICENSE`.
