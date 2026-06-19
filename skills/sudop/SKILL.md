---
name: sudop
description: Sudo passthrough — run privileged commands without the password ever passing through Claude.
---

# sudop — Sudo Passthrough Skill

Use this skill whenever you need to run a command with elevated (sudo) privileges.

## Security Model

The user's password MUST NEVER be passed through Claude, stored in any variable,
written to any file, or appear in any tool call argument or output. All authentication
happens directly between the user's terminal and the local sudo daemon.

## How to Use Sudo

### Step 1 — Check if credentials are cached

Before any sudo command, run:

```bash
sudo -n true 2>/dev/null
```

- Exit code 0 → credentials cached, proceed with `sudo -n <command>`
- Exit code non-zero → credentials not cached, go to Step 2

### Step 2 — If not cached, ask the user to authenticate

Tell the user:

> Your sudo credentials aren't cached. Please run the following in your terminal,
> then let me know when done:
> ```
> ! sudo -v
> ```
> Your password goes directly to the local sudo daemon — it never passes through Claude.

Wait for the user to confirm before proceeding.

### Step 3 — Run the command with sudo -n

Once credentials are confirmed cached, use:

```bash
sudo -n <command>
```

The `-n` flag (non-interactive) ensures sudo never prompts for a password and
will fail cleanly if the cache has expired, rather than blocking or logging anything.

## Summary

| Scenario | Action |
|---|---|
| Credentials cached | `sudo -n <command>` |
| Credentials not cached | Ask user to run `! sudo -v`, then wait |
| NEVER | Pass, store, echo, or log the password in any form |
