#!/usr/bin/env bash
# billing-check.sh — SessionStart hook.
# Tells you, before you begin, WHERE this session's usage is billed:
#   • Subscription      → one calm line, naming the plan you ACTUALLY have.
#   • Anthropic API key → a loud, prominent warning (per-token charges!).
# The password/key never passes through Claude; this only reads local config.
#
# The plan name is resolved from the server (via the zero-cost usage cache), not
# hardcoded and not from ~/.claude/.credentials.json — that file's
# `subscriptionType` goes stale on a plan change and will happily claim "max"
# long after a downgrade to Pro.
set -uo pipefail

FETCH="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/claude-usage-fetch.sh"
CACHE="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/cache/usage-poll.json"

# Session start is a fine moment to block briefly for fresh numbers.
[ -x "$FETCH" ] && timeout 10 "$FETCH" >/dev/null 2>&1

CACHE="$CACHE" python3 - <<'PY'
import json, os
from datetime import datetime, timezone

cfg = os.path.expanduser("~/.claude.json")
try:
    d = json.load(open(cfg))
except Exception:
    print("Billing check: could not read ~/.claude.json — verify with /usage before you begin.")
    raise SystemExit

email    = d.get("oauthAccount", {}).get("emailAddress", "(none)")
approved = d.get("customApiKeyResponses", {}).get("approved", [])
key      = os.environ.get("ANTHROPIC_API_KEY", "")

u = {}
try:
    u = json.load(open(os.environ.get("CACHE", "")))
except Exception:
    pass

plan = u.get("plan")
if not plan:
    org_type = (d.get("oauthAccount", {}) or {}).get("organizationType") or ""
    plan = {"claude_pro": "Pro", "claude_max": "Max",
            "claude_team": "Team", "claude_enterprise": "Enterprise"}.get(org_type)
plan = plan or "subscription"
if u.get("email"):
    email = u["email"]

def billing_is_api():
    if not key:
        return False
    frag = key[-20:]
    return any(frag in a or a in frag for a in approved)

def window(label, block):
    if not isinstance(block, dict) or block.get("percent") is None:
        return None
    txt = f"{label} {int(round(block['percent']))}%"
    iso = block.get("resets_at")
    if iso:
        try:
            t = datetime.fromisoformat(iso.replace("Z", "+00:00")).astimezone()
            secs = (t - datetime.now(timezone.utc)).total_seconds()
            h, m = divmod(max(0, int(secs)) // 60, 60)
            when = t.strftime("%a %H:%M")
            txt += f" (resets {when}, in {h}h{m:02d}m)" if h < 48 else f" (resets {when})"
        except Exception:
            pass
    return txt

lines = [w for w in (window("5-hour session:", u.get("five_hour")),
                     window("Weekly (all models):", u.get("seven_day")),
                     window("Weekly (Opus):", u.get("seven_day_opus"))) if w]

if billing_is_api():
    frag = key[-20:]
    print("█" * 64)
    print("⚠️  ⚠️  ⚠️   BILLING WARNING   ⚠️  ⚠️  ⚠️")
    print("█" * 64)
    print(f"  This session bills the ANTHROPIC API per-token (approved key …{frag}).")
    print(f"  It is NOT covered by your {plan} subscription. Real money, per token.")
    print("  To stop: run  /logout  then  /login  (use the subscription), or")
    print("  remove the approved key from ~/.claude.json and restart Claude Code.")
    print("█" * 64)
elif key:
    print(f"ℹ️  Billing: ANTHROPIC_API_KEY is set but NOT approved — Claude Code "
          f"will prompt; decline it to stay on your {plan} subscription ({email}).")
else:
    print(f"\U0001f4b3 Billing: {plan} subscription ({email}) — no API key in use. ✅")

for l in lines:
    print(f"   {l}")

if u.get("extra_usage_enabled"):
    spent = u.get("extra_spend_usd")
    print("   ⚠️  EXTRA USAGE IS ENABLED — usage past the plan limit bills per-token."
          + (f" Spent so far: ${spent:.2f}" if spent else ""))
PY
