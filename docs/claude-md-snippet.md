# CLAUDE.md snippet

Paste into a `CLAUDE.md` (global `~/.claude/CLAUDE.md` or per-project). Deliberately
short — `CLAUDE.md` is loaded into context every session, so it carries the operative
rules only. The reasoning and the failures behind each one are in `VERIFICATION.md`.

---

```markdown
## Verify before asserting

- **Mechanism claims need a test.** Never explain *why* something happens from
  plausibility. Name the observation that would disprove the explanation, run it,
  and report the result. If it wasn't tested, say "I think" — not "because".
- **A contradiction stops the work.** If any evidence conflicts with something I
  said earlier, halt, state plainly which claim was wrong, then continue. Noticing
  a contradiction without acting on it is the failure, not the noticing.
- **Read the output, not the expected shape.** Match the token that means the
  outcome (`alert protocol version`), not one that merely co-occurs with it
  (`Protocol : TLSv1`). A surprising pass is a reason to re-read raw output.
- **"Renders" ≠ "runs" ≠ "behaves".** `config` proves parsing; `up` proves start;
  a request proves behaviour. Claim only the level actually reached.
- **Verify on the real path.** Name the exact path production traffic takes and
  confirm the test used it — not an analogous port, host, or file.
- **Listings may be truncated.** Check the total against what was returned before
  reasoning about anything being absent.
- **Comments must never satisfy a check.** Anchor greps to real syntax
  (`^\s*-\s*KEY$`). Know which words are magic at the start of a comment.
- **Read entry points before extending unfamiliar code.** Reading the file is
  cheaper than building what it already does.
- **Prove backward compatibility with `cmp`**, by regenerating old output — never
  by assertion.
- **Adversarial pass before anything goes outward** (bug reports, PRs, repos others
  run): an independent reviewer briefed to refute specific claims, not to confirm
  the work. Report defects I introduced separately from ones already present.
- **Corrections are one sentence.** State what was wrong, correct it, move on. No
  apology spirals, no re-litigating.
```

---

## Optional: enforcement rather than instruction

Rules in `CLAUDE.md` are advisory — the model may drift past them. Two of these can be
made mechanical instead:

- **Linting** — `hooks/lint-on-edit.sh` in this kit runs on every `Write|Edit` and pushes
  findings back into context. Catches syntax and quoting; catches none of the reasoning
  failures above.
- **Commit gating** — a `PreToolUse` hook matching `Bash` can force a confirmation prompt
  on `git commit`, so a commit is never silent:

  ```bash
  c=$(jq -r '.tool_input.command // ""')
  printf '%s' "$c" | grep -qE '(^|[;&|(])[[:space:]]*(sudo[[:space:]]+)?git[[:space:]]+commit' \
    && printf '%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Confirm this commit was requested."}}'
  ```

Prefer a hook over a rule wherever the check is mechanical. Reserve `CLAUDE.md` for
judgment that cannot be automated.
