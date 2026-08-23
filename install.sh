#!/usr/bin/env bash
# install.sh — adopt claude-code-kit into ~/.claude.
# Idempotent and safe: backs up settings.json, symlinks hooks + skills, and MERGES
# the statusLine + SessionStart keys without clobbering your existing config.
# Never touches a secret. Re-run any time after `git pull`.
set -euo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"

# How to handle missing dependencies:
#   ask (default) — prompt; on a non-interactive shell, report and continue
#   yes           — install without prompting (for automation / CI)
#   no            — never install; just report and use fallbacks
# Env default, overridable by the flags below.
INSTALL_DEPS="${CCK_INSTALL_DEPS:-ask}"

usage() {
    cat <<'EOF'
install.sh — adopt claude-code-kit into ~/.claude

USAGE
  bash install.sh [options]

OPTIONS
  -y, --yes        Install missing dependencies without prompting.
                   Use for unattended installs; implies apt-get + sudo.
      --no-deps    Never install dependencies. Report what's missing and
                   continue; hooks fall back to weaker built-in checks.
  -h, --help       This text.

  Default is to prompt. On a non-interactive shell with no flag, nothing is
  installed and the command to run is printed instead.

ENVIRONMENT
  CCK_INSTALL_DEPS   ask (default) | yes | no — same meaning as the flags.
  CLAUDE_CONFIG_DIR  Target config dir (default: ~/.claude).

The kit works without any optional dependency; installing them only makes the
lint hook stronger. Nothing here is ever installed silently by default.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -y|--yes)   INSTALL_DEPS=yes; shift ;;
        --no-deps)  INSTALL_DEPS=no;  shift ;;
        -h|--help)  usage; exit 0 ;;
        *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
    esac
done

case "$INSTALL_DEPS" in
    ask|yes|no) ;;
    *) echo "Invalid CCK_INSTALL_DEPS='$INSTALL_DEPS' (want: ask|yes|no)" >&2; exit 2 ;;
esac

mkdir -p "$CLAUDE_DIR/hooks" "$CLAUDE_DIR/skills"

echo "==> claude-code-kit installer"
echo "    kit:    $KIT_DIR"
echo "    target: $CLAUDE_DIR"

# ── Dependencies ─────────────────────────────────────────────────────────────
# Nothing here is fatal. Every hook degrades to a weaker check rather than
# failing, so the kit works on a bare machine — the offer below just makes it
# work *better*. Installing is always opt-in: this never installs silently.
#
#   - jq          required by lint-on-edit.sh to parse the hook payload
#   - python3     JSON/YAML fallback checks + the settings merge below
#   - shellcheck  real shell analysis; without it, shell files get `bash -n` only
#   - yamllint    real YAML linting; without it, a plain parse check is used
#
# (The leading dashes matter. A comment whose first word is the tool's own name is
#  parsed as a lint *directive*, errors out, and silently disables checks for the
#  whole file — so never begin a comment line with that word.)
check_dependencies() {
    local missing=() name note
    for entry in \
        "jq|required — lint hook cannot read its payload without it" \
        "python3|required — settings merge and JSON/YAML checks" \
        "shellcheck|recommended — without it shell files get a syntax check only" \
        "yamllint|recommended — without it YAML gets a plain parse check only"
    do
        name="${entry%%|*}"; note="${entry#*|}"
        if command -v "$name" >/dev/null 2>&1; then
            printf '    dep %-11s ✓\n' "$name"
        else
            printf '    dep %-11s ✗  %s\n' "$name" "$note"
            missing+=("$name")
        fi
    done

    [ ${#missing[@]} -eq 0 ] && return 0

    echo
    echo "    Missing: ${missing[*]}"

    if [ "$INSTALL_DEPS" = "no" ]; then
        echo "    --no-deps set — not installing. Hooks will use fallback checks."
        return 0
    fi
    if ! command -v apt-get >/dev/null 2>&1; then
        echo "    No apt-get here. Install with your package manager, then re-run:"
        echo "      ${missing[*]}"
        return 0
    fi

    if [ "$INSTALL_DEPS" = "ask" ]; then
        if [ ! -t 0 ]; then
            echo "    Non-interactive shell and no --yes — not installing. To install:"
            echo "      sudo apt-get install -y ${missing[*]}"
            echo "      (or re-run this installer with --yes)"
            return 0
        fi
        local reply
        read -rp "    Install now with apt-get? [y/N]: " reply || true
        case "$reply" in
            [yY]*) ;;
            *) echo "    skipped — hooks will use their fallback checks"; return 0 ;;
        esac
    else
        echo "    --yes set — installing without prompting."
    fi

    if sudo apt-get install -y "${missing[@]}"; then
        echo "    installed: ${missing[*]}"
    else
        # Never fatal: a failed optional install must not block adopting the kit.
        echo "    install failed — continuing; hooks will use fallback checks"
    fi
}
check_dependencies

# 1. Symlink hooks (so future git pulls update them in place).
# Guard the glob: run from outside a complete checkout it would otherwise expand
# to a literal path and fail inside ln with an unhelpful message.
compgen -G "$KIT_DIR/hooks/*.sh" >/dev/null \
    || { echo "ERROR: no hooks found in $KIT_DIR/hooks — run this from a full checkout." >&2; exit 1; }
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

python3 - "$SETTINGS" "$CLAUDE_DIR" <<'PY'
import json, sys, os
path, claude_dir = sys.argv[1], sys.argv[2]
with open(path) as fh:
    cfg = json.load(fh)

# Build commands from the ACTUAL target dir, not a hardcoded ~/.claude — the kit
# honours CLAUDE_CONFIG_DIR, so assuming the default writes commands pointing at
# hooks that were never installed there.
hooks_dir = os.path.join(claude_dir, "hooks")
STATUSLINE_CMD = f"bash {os.path.join(hooks_dir, 'billing-statusline.sh')}"
HOOK_CMD       = f"bash {os.path.join(hooks_dir, 'billing-check.sh')}"
LINT_CMD       = f"bash {os.path.join(hooks_dir, 'lint-on-edit.sh')}"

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

# PostToolUse lint hook — append only if our command isn't already present.
pt = hooks.setdefault("PostToolUse", [])
lint_present = any(
    h.get("command", "").endswith("lint-on-edit.sh")
    for group in pt for h in group.get("hooks", [])
)
if not lint_present:
    pt.append({
        "matcher": "Write|Edit",
        "hooks": [{
            "type": "command",
            "command": LINT_CMD,
            "timeout": 20,
            "statusMessage": "linting edited file",
        }],
    })
    print("    added PostToolUse lint-on-edit hook")
else:
    print("    PostToolUse lint-on-edit hook already present — left as-is")

with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
PY

echo "==> done. The statusLine appears immediately; the hook fires on next session start."
