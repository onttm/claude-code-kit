#!/usr/bin/env bash
# billing-check.sh — SessionStart hook.
# Tells you, before you begin, WHERE this session's usage is billed:
#   • Max subscription  → one calm line.
#   • Anthropic API key → a loud, prominent warning (per-token charges!).
# The password/key never passes through Claude; this only reads local config.
python3 - <<'PY'
import json, os
cfg = os.path.expanduser("~/.claude.json")
try:
    d = json.load(open(cfg))
except Exception:
    print("Billing check: could not read ~/.claude.json — verify with /usage before you begin.")
    raise SystemExit

email    = d.get("oauthAccount", {}).get("emailAddress", "(none)")
approved = d.get("customApiKeyResponses", {}).get("approved", [])
key      = os.environ.get("ANTHROPIC_API_KEY", "")

def billing_is_api():
    if not key:
        return False
    frag = key[-20:]
    return any(frag in a or a in frag for a in approved)

if billing_is_api():
    frag = key[-20:]
    print("█" * 64)
    print("⚠️  ⚠️  ⚠️   BILLING WARNING   ⚠️  ⚠️  ⚠️")
    print("█" * 64)
    print(f"  This session bills the ANTHROPIC API per-token (approved key …{frag}).")
    print("  It is NOT covered by your Max subscription. Real money, per token.")
    print("  To stop: run  /logout  then  /login  (use the subscription), or")
    print("  remove the approved key from ~/.claude.json and restart Claude Code.")
    print("█" * 64)
elif key:
    print(f"ℹ️  Billing: ANTHROPIC_API_KEY is set but NOT approved — Claude Code "
          f"will prompt; decline it to stay on your Max subscription ({email}).")
else:
    print(f"\U0001f4b3 Billing: Max subscription ({email}) — no API key in use. ✅")
PY
