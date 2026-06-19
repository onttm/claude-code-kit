#!/usr/bin/env bash
# billing-statusline.sh — Claude Code statusLine command.
# Renders a persistent, always-visible line at the bottom of the terminal showing
# WHERE this session's usage is billed:
#   • Max subscription  → calm green line.
#   • Anthropic API key → loud red warning (per-token charges!).
# The password/key never passes through Claude; this only reads local config.
# statusLine receives session JSON on stdin (ignored here) and prints ONE line.
python3 - <<'PY'
import json, os
cfg = os.path.expanduser("~/.claude.json")

# ANSI: red bold for the warning, dim green for the calm case.
RED   = "\033[1;31m"
GREEN = "\033[0;32m"
RESET = "\033[0m"

try:
    d = json.load(open(cfg))
except Exception:
    print(f"{RED}⚠ billing unknown — check /usage{RESET}")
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
    print(f"session billed to: {RED}⚠ API BILLING — per-token · NOT your subscription{RESET}")
elif key:
    print(f"session billed to: {RED}⚠ ANTHROPIC_API_KEY set (unapproved) · decline prompt to stay on sub{RESET}")
else:
    print(f"session billed to: {GREEN}\U0001f4b3 Max · {email}{RESET}")
PY
