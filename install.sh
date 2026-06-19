#!/usr/bin/env bash
# install.sh — adopt claude-code-kit into ~/.claude.
# Idempotent and safe: backs up settings.json, symlinks hooks + skills, and MERGES
# the statusLine + SessionStart keys without clobbering your existing config.
# Never touches a secret. Re-run any time after `git pull`.
set -euo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"

mkdir -p "$CLAUDE_DIR/hooks" "$CLAUDE_DIR/skills"

echo "==> claude-code-kit installer"
echo "    kit:    $KIT_DIR"
echo "    target: $CLAUDE_DIR"

# 1. Symlink hooks (so future git pulls update them in place).
for f in "$KIT_DIR"/hooks/*.sh; do
    name="$(basename "$f")"
    ln -sfn "$f" "$CLAUDE_DIR/hooks/$name"
    chmod +x "$f"
    echo "    linked hook: $name"
done

# 2. Symlink skills.
for d in "$KIT_DIR"/skills/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    ln -sfn "${d%/}" "$CLAUDE_DIR/skills/$name"
    echo "    linked skill: $name"
done

# 3. Merge settings.json (back up first, then a key-preserving merge).
TS="$(date +%Y%m%d_%H%M%S)"
if [ -f "$SETTINGS" ]; then
    cp "$SETTINGS" "$SETTINGS.bak.$TS"
    echo "    backed up settings.json -> settings.json.bak.$TS"
else
    echo '{}' > "$SETTINGS"
    echo "    created a new settings.json"
fi

python3 - "$SETTINGS" <<'PY'
import json, sys
path = sys.argv[1]
with open(path) as fh:
    cfg = json.load(fh)

STATUSLINE_CMD = "bash $HOME/.claude/hooks/billing-statusline.sh".replace(
    "$HOME", __import__("os").path.expanduser("~"))
HOOK_CMD = "bash $HOME/.claude/hooks/billing-check.sh".replace(
    "$HOME", __import__("os").path.expanduser("~"))

# statusLine — set only if absent or not already ours.
sl = cfg.get("statusLine")
if not (isinstance(sl, dict) and sl.get("command", "").endswith("billing-statusline.sh")):
    cfg["statusLine"] = {"type": "command", "command": STATUSLINE_CMD}
    print("    set statusLine")
else:
    print("    statusLine already ours — left as-is")

# SessionStart hook — append only if our command isn't already present anywhere.
hooks = cfg.setdefault("hooks", {})
ss = hooks.setdefault("SessionStart", [])
present = any(
    h.get("command", "").endswith("billing-check.sh")
    for group in ss for h in group.get("hooks", [])
)
if not present:
    ss.append({"hooks": [{"type": "command", "command": HOOK_CMD}]})
    print("    added SessionStart billing-check hook")
else:
    print("    SessionStart billing-check hook already present — left as-is")

with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
PY

echo "==> done. The statusLine appears immediately; the hook fires on next session start."
