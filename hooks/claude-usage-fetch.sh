#!/usr/bin/env bash
# claude-usage-fetch.sh — refresh the local plan/usage cache.
#
# WHAT THIS COSTS: nothing. It calls two Anthropic *metadata* endpoints
#   GET /api/oauth/profile   → which plan this account actually has
#   GET /api/oauth/usage     → 5-hour session + weekly limit utilisation
# These are the same endpoints Claude Code's own /usage command uses. They run
# NO model inference: zero input tokens, zero output tokens, zero dollars. This
# is a support script, not an API-billed call. It never touches ANTHROPIC_API_KEY.
#
# Auth is the OAuth access token Claude Code already stores in
# ~/.claude/.credentials.json (refreshed by Claude Code itself, never by us).
# The token is passed to curl via an env var and is never printed or logged.
#
# Writes ~/.claude/cache/usage-poll.json atomically. Safe to run from cron, a
# hook, or by hand. Concurrent runs are collapsed by a flock.
#
# Usage: claude-usage-fetch.sh [--force] [--print]
set -uo pipefail

CACHE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/cache"
CACHE="$CACHE_DIR/usage-poll.json"
LOCK="$CACHE_DIR/.usage-poll.lock"
CREDS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
TTL="${CLAUDE_USAGE_TTL:-60}"          # seconds; refresh no more often than this
FORCE=0; PRINT=0
for a in "$@"; do
  case "$a" in
    --force) FORCE=1 ;;
    --print) PRINT=1 ;;
  esac
done

mkdir -p "$CACHE_DIR"

# Fresh enough? Nothing to do. (Cheap short-circuit before we even take the lock.)
if [ "$FORCE" -eq 0 ] && [ -f "$CACHE" ]; then
  now=$(date +%s); mtime=$(stat -c %Y "$CACHE" 2>/dev/null || echo 0)
  if [ $((now - mtime)) -lt "$TTL" ]; then
    [ "$PRINT" -eq 1 ] && cat "$CACHE"
    exit 0
  fi
  # Backing off after a 429? The usage endpoint rate-limits independently of your
  # plan quota; polling through a 429 only prolongs it. --force overrides.
  if python3 -c "
import json,sys,time
try:
    sys.exit(0 if json.load(open('$CACHE')).get('cooldown_until',0) > time.time() else 1)
except Exception:
    sys.exit(1)" 2>/dev/null; then
    [ "$PRINT" -eq 1 ] && cat "$CACHE"
    exit 0
  fi
fi

# Collapse concurrent refreshes — a status line can fire many at once.
exec 9>"$LOCK" || exit 0
flock -n 9 || { [ "$PRINT" -eq 1 ] && cat "$CACHE" 2>/dev/null; exit 0; }

TOKEN=$(python3 -c "
import json,sys
try:
    print(json.load(open('$CREDS'))['claudeAiOauth']['accessToken'])
except Exception:
    sys.exit(1)
" 2>/dev/null) || TOKEN=""

if [ -z "$TOKEN" ]; then
  python3 -c "
import json,time,os
p='$CACHE'
json.dump({'fetched_at':time.time(),'error':'no-oauth-token'},open(p+'.tmp','w'))
os.replace(p+'.tmp',p)"
  [ "$PRINT" -eq 1 ] && cat "$CACHE"
  exit 0
fi

fetch() { # $1 = endpoint leaf → prints "HTTPCODE\n<body>"
  curl -sS --max-time 8 \
    -w '\n%{http_code}' \
    -H "Authorization: Bearer $TOKEN" \
    -H "anthropic-beta: oauth-2025-04-20" \
    "https://api.anthropic.com/api/oauth/$1" 2>/dev/null
}

PROFILE_RAW=$(fetch profile)
USAGE_RAW=$(fetch usage)

PROFILE_RAW="$PROFILE_RAW" USAGE_RAW="$USAGE_RAW" CACHE="$CACHE" python3 <<'PY'
import json, os, time

def split(raw):
    """curl -w appended the HTTP status on its own final line."""
    raw = (raw or "").rstrip("\n")
    if "\n" not in raw:
        return None, raw.strip()
    body, _, code = raw.rpartition("\n")
    return body, code.strip()

cache = os.environ["CACHE"]

# Last-known-good, so a failed fetch degrades to stale numbers instead of blanking
# them. Losing real data to a transient 429 is strictly worse than showing it late.
try:
    prev = json.load(open(cache))
except Exception:
    prev = {}

out = {"fetched_at": time.time()}

pbody, pcode = split(os.environ.get("PROFILE_RAW"))
ubody, ucode = split(os.environ.get("USAGE_RAW"))
out["profile_status"] = pcode
out["usage_status"] = ucode

# Carry the plan forward too — a failed profile call shouldn't reset us to
# "subscription" when we already know the real plan.
for k in ("plan", "email", "subscription_status"):
    if prev.get(k):
        out[k] = prev[k]

# ---- plan identity (authoritative: the server, not the stale local creds) ----
if pcode == "200" and pbody:
    try:
        p = json.loads(pbody)
        acct = p.get("account", {}) or {}
        org  = p.get("organization", {}) or {}
        tier = org.get("rate_limit_tier") or ""
        if acct.get("has_claude_max"):
            # default_claude_max_5x / _20x → "Max 5x" / "Max 20x"
            mult = "20x" if "20x" in tier else ("5x" if "5x" in tier else "")
            plan = f"Max {mult}".strip()
        elif acct.get("has_claude_pro"):
            plan = "Pro"
        elif (org.get("organization_type") or "").startswith("claude_team"):
            plan = "Team"
        elif (org.get("organization_type") or "").startswith("claude_enterprise"):
            plan = "Enterprise"
        else:
            plan = "subscription"
        out["plan"] = plan
        out["email"] = acct.get("email")
        out["subscription_status"] = org.get("subscription_status")
    except Exception as e:
        out["profile_error"] = str(e)[:120]

# ---- limits ----
if ucode == "200" and ubody:
    try:
        u = json.loads(ubody)

        def block(b):
            if not isinstance(b, dict):
                return None
            return {"percent": b.get("utilization"), "resets_at": b.get("resets_at"),
                    "locked": b.get("locked_reason")}

        out["five_hour"]  = block(u.get("five_hour"))
        out["seven_day"]  = block(u.get("seven_day"))
        out["seven_day_opus"] = block(u.get("seven_day_opus"))

        # Prefer the normalised `limits` array when present — it carries severity.
        for lim in (u.get("limits") or []):
            key = {"session": "five_hour", "weekly_all": "seven_day",
                   "weekly_opus": "seven_day_opus"}.get(lim.get("kind"))
            if key:
                cur = out.get(key) or {}
                cur.update({"percent": lim.get("percent"),
                            "resets_at": lim.get("resets_at") or cur.get("resets_at"),
                            "severity": lim.get("severity")})
                out[key] = cur

        # Extra usage = pay-per-token OVERAGE beyond the plan. Real money.
        eu = u.get("extra_usage") or {}
        out["extra_usage_enabled"] = bool(eu.get("is_enabled"))
        out["extra_usage_pct"] = eu.get("utilization")
        spend = (u.get("spend") or {}).get("used") or {}
        if spend.get("amount_minor"):
            out["extra_spend_usd"] = spend["amount_minor"] / (10 ** spend.get("exponent", 2))
        out["usage_fetched_at"] = out["fetched_at"]
    except Exception as e:
        out["usage_error"] = str(e)[:120]

if "usage_fetched_at" not in out:
    # Usage call failed. Keep the last good numbers and the timestamp they were
    # actually obtained at, so staleness is reported honestly rather than reset.
    for k in ("five_hour", "seven_day", "seven_day_opus",
              "extra_usage_enabled", "extra_usage_pct", "extra_spend_usd",
              "usage_fetched_at"):
        if k in prev:
            out[k] = prev[k]
    # 429 = the usage endpoint's own rate limit, unrelated to your plan quota.
    # Back off hard; hammering through it just keeps it lit.
    if ucode == "429":
        out["cooldown_until"] = time.time() + int(os.environ.get("COOLDOWN", "300"))

with open(cache + ".tmp", "w") as f:
    json.dump(out, f)
os.replace(cache + ".tmp", cache)
PY

[ "$PRINT" -eq 1 ] && cat "$CACHE"
exit 0
