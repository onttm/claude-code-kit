#!/usr/bin/env bash
# billing-statusline.sh — Claude Code statusLine command.
#
# Renders a persistent line at the bottom of the terminal showing:
#   1. WHERE this session bills   — subscription (calm) vs Anthropic API key (loud red).
#   2. WHICH plan you actually have — read from the server, never hardcoded.
#   3. Live limit usage — 5-hour session window + weekly, each with a reset countdown.
#
# COST: zero. Usage numbers come from a cache refreshed by claude-usage-fetch.sh,
# which calls Anthropic's /api/oauth/{profile,usage} metadata endpoints. Those run
# no model inference — no tokens, no dollars. See that script's header.
#
# NON-BLOCKING: this never waits on the network. It prints whatever is in the
# cache and, if the cache is stale, kicks off a detached background refresh that
# lands in time for the next repaint. A dead network degrades to "usage n/a",
# never to a hung status line.
#
# The API key / OAuth token never passes through Claude; this only reads local files.
# statusLine receives session JSON on stdin and prints ONE line.

CACHE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/cache"
FETCH="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/claude-usage-fetch.sh"
TTL="${CLAUDE_USAGE_TTL:-60}"

# Kick a background refresh if the cache is missing or older than TTL.
# Detached (setsid) + fully redirected so it can never block or pollute the line.
CACHE="$CACHE_DIR/usage-poll.json"
if [ -x "$FETCH" ]; then
  refresh=1
  if [ -f "$CACHE" ]; then
    now=$(date +%s); mtime=$(stat -c %Y "$CACHE" 2>/dev/null || echo 0)
    [ $((now - mtime)) -lt "$TTL" ] && refresh=0
  fi
  if [ "$refresh" -eq 1 ]; then
    setsid "$FETCH" >/dev/null 2>&1 < /dev/null &
    disown 2>/dev/null
  fi
fi

CACHE="$CACHE" python3 - <<'PY'
import json, os, sys, time
from datetime import datetime, timezone

cfg   = os.path.expanduser("~/.claude.json")
cache = os.environ.get("CACHE", "")

RED    = "\033[1;31m"
GREEN  = "\033[0;32m"
YELLOW = "\033[0;33m"
DIM    = "\033[2m"
RESET  = "\033[0m"

# Claude Code hands the status line a JSON blob on stdin. Read it so we never
# leave a full pipe behind, but treat every field as optional.
session = {}
try:
    if not sys.stdin.isatty():
        session = json.loads(sys.stdin.read() or "{}")
except Exception:
    session = {}

try:
    d = json.load(open(cfg))
except Exception:
    d = {}

email    = d.get("oauthAccount", {}).get("emailAddress", "(none)")
approved = d.get("customApiKeyResponses", {}).get("approved", [])
key      = os.environ.get("ANTHROPIC_API_KEY", "")

def billing_is_api():
    if not key:
        return False
    frag = key[-20:]
    return any(frag in a or a in frag for a in approved)

# ---------------------------------------------------------------- usage cache
u = {}
try:
    u = json.load(open(cache))
except Exception:
    pass

# Age from when the usage numbers were actually obtained, NOT the last attempt —
# a failed refresh carries old values forward, and calling those fresh would lie.
age = time.time() - u.get("usage_fetched_at", u.get("fetched_at", 0)) if u else None
stale = age is not None and age > 600          # 10 min → numbers no longer trustworthy

# Plan: server truth first. Fall back to ~/.claude.json's organizationType, which
# tracks the server. NEVER fall back to .credentials.json's subscriptionType —
# that field goes stale on a plan change (it still read "max" months after a
# downgrade to Pro) and was the original source of the wrong "Max" label.
plan = u.get("plan")
if not plan:
    org_type = (d.get("oauthAccount", {}) or {}).get("organizationType") or ""
    plan = {"claude_pro": "Pro", "claude_max": "Max",
            "claude_team": "Team", "claude_enterprise": "Enterprise"}.get(org_type)
if not plan:
    plan = "subscription"          # honest fallback rather than a confident lie
if u.get("email"):
    email = u["email"]

def countdown(iso):
    """'2h11m' until the window resets, or None."""
    if not iso:
        return None
    try:
        t = datetime.fromisoformat(iso.replace("Z", "+00:00"))
    except Exception:
        return None
    secs = (t - datetime.now(timezone.utc)).total_seconds()
    if secs <= 0:
        return "due"
    d_, rem = divmod(int(secs), 86400)
    h, rem = divmod(rem, 3600)
    m = rem // 60
    if d_:
        return f"{d_}d{h}h"
    if h:
        return f"{h}h{m:02d}m"
    return f"{m}m"

def colour(pct):
    if pct is None:
        return DIM
    if pct >= 90:
        return RED
    if pct >= 70:
        return YELLOW
    return GREEN

def seg(label, block):
    """'5h 26% ↻2h11m' coloured by how close the limit is."""
    if not isinstance(block, dict):
        return None
    pct = block.get("percent")
    if pct is None:
        return None
    if block.get("locked"):
        return f"{RED}{label} LIMIT REACHED{RESET}"
    c = colour(pct)
    txt = f"{c}{label} {int(round(pct))}%{RESET}"
    cd = countdown(block.get("resets_at"))
    if cd:
        txt += f" {DIM}↻{cd}{RESET}"
    return txt

parts = []
for label, k in (("5h", "five_hour"), ("wk", "seven_day"), ("opus", "seven_day_opus")):
    s = seg(label, u.get(k))
    if s:
        parts.append(s)

if parts:
    usage = " · ".join(parts)
    if stale:
        mins = int(age // 60)
        usage += f" {DIM}(stale {mins}m){RESET}"
elif u.get("error") == "no-oauth-token":
    usage = f"{DIM}usage n/a (no oauth token){RESET}"
elif u.get("usage_status") and u.get("usage_status") != "200":
    usage = f"{DIM}usage n/a (http {u['usage_status']}){RESET}"
else:
    usage = f"{DIM}usage …{RESET}"

# Extra usage = per-token OVERAGE charges past the plan. Surface it loudly.
overage = ""
if u.get("extra_usage_enabled"):
    spent = u.get("extra_spend_usd")
    overage = f" {RED}⚠ extra-usage ON" + (f" ${spent:.2f}" if spent else "") + f"{RESET}"

# ------------------------------------------------------------------- render
if billing_is_api():
    print(f"session billed to: {RED}⚠ API BILLING — per-token · NOT your subscription{RESET} │ {usage}")
elif key:
    print(f"session billed to: {RED}⚠ ANTHROPIC_API_KEY set (unapproved) · decline prompt to stay on sub{RESET} │ {usage}")
else:
    print(f"session billed to: {GREEN}\U0001f4b3 {plan} · {email}{RESET} │ {usage}{overage}")
PY
