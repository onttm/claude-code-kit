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

# Print a per-setting change log, and verify nothing else in settings.json moved.
SHOW_CHANGES="${CCK_SHOW_CHANGES:-no}"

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
  -l, --show-changes, --log
                   Print every setting this script writes, with its value, and
                   independently diff settings.json before/after to confirm
                   nothing else moved. Use it to audit what the installer did.
  -h, --help       This text.

  Default is to prompt. On a non-interactive shell with no flag, nothing is
  installed and the command to run is printed instead.

ENVIRONMENT
  CCK_INSTALL_DEPS   ask (default) | yes | no — same meaning as the flags.
  CCK_SHOW_CHANGES   yes | no (default) — same as --show-changes.
  CLAUDE_CONFIG_DIR  Target config dir (default: ~/.claude).

The kit works without any optional dependency; installing them only makes the
lint hook stronger. Nothing here is ever installed silently by default.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -y|--yes)   INSTALL_DEPS=yes; shift ;;
        --no-deps)  INSTALL_DEPS=no;  shift ;;
        -l|--show-changes|--log) SHOW_CHANGES=yes; shift ;;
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

python3 - "$SETTINGS" "$CLAUDE_DIR" "$SHOW_CHANGES" <<'PY'
import copy, json, sys, os
path, claude_dir = sys.argv[1], sys.argv[2]
verbose = sys.argv[3] == "yes"
with open(path) as fh:
    cfg = json.load(fh)

# Snapshot before any mutation, so every change can be reported — and so the
# script can PROVE it touched nothing it did not intend to.
before = copy.deepcopy(cfg)
CHANGES = []   # (op, dotted-path, detail) — op is "+" added, "~" changed, "=" left as-is

def note(op, path_, detail=""):
    CHANGES.append((op, path_, detail))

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
    note("+", "statusLine", STATUSLINE_CMD)
    print("    set statusLine")
else:
    note("=", "statusLine", "already ours")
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
    note("+", f"hooks.SessionStart[{len(ss)-1}]", HOOK_CMD)
    print("    added SessionStart billing-check hook")
else:
    note("=", "hooks.SessionStart", "billing-check already present")
    print("    SessionStart billing-check hook already present — left as-is")

# Auto-mode classifier: block commits the user did not ask for.
#
# In auto mode tool calls are approved without prompting, so an unrequested
# `git commit` would simply happen. soft_deny is the right category — the schema
# defines it as "destructive/irreversible actions that user intent can clear",
# so a commit you actually asked for still proceeds without friction.
#
# This belongs in the installer rather than being applied by an assistant: the
# assistant editing its own permission config is precisely what the classifier
# blocks, and rightly so — it would be both proposing the change and vouching
# for consent. A human running this script is a different trust chain.
#
# "$defaults" MUST stay first: it inherits the built-in rules. Dropping it
# replaces them wholesale.
COMMIT_RULE = (
    "Creating a git commit — `git commit`, or any command that produces one "
    "(including `git -C …`, `sh -c '…'`, env-prefixed, or aliased forms) — "
    "unless the user has explicitly asked for a commit."
)
am = cfg.setdefault("autoMode", {})
sd = am.setdefault("soft_deny", [])
if not any("git commit" in r for r in sd if isinstance(r, str)):
    if "$defaults" not in sd:
        sd.insert(0, "$defaults")
    sd.append(COMMIT_RULE)
    note("+", "autoMode.soft_deny", " | ".join(sd))
    print("    added autoMode.soft_deny rule for unrequested commits")
else:
    note("=", "autoMode.soft_deny", "commit rule already present")
    print("    autoMode commit rule already present — left as-is")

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
    note("+", f"hooks.PostToolUse[{len(pt)-1}]", f"matcher=Write|Edit -> {LINT_CMD}")
    print("    added PostToolUse lint-on-edit hook")
else:
    note("=", "hooks.PostToolUse", "lint-on-edit already present")
    print("    PostToolUse lint-on-edit hook already present — left as-is")

# ── Change log ───────────────────────────────────────────────────────────────
# Two separate jobs:
#   1. report what the installer intended to do (CHANGES), and
#   2. INDEPENDENTLY diff before/after, so anything altered that was not
#      recorded is surfaced loudly. A summary the script writes about itself is
#      not evidence; the diff is.
def walk(node, prefix=""):
    """Flatten a JSON structure to {dotted.path: leaf-value}."""
    out = {}
    if isinstance(node, dict):
        for k, v in node.items():
            out.update(walk(v, f"{prefix}.{k}" if prefix else k))
    elif isinstance(node, list):
        for i, v in enumerate(node):
            out.update(walk(v, f"{prefix}[{i}]"))
    else:
        out[prefix] = node
    return out

flat_before, flat_after = walk(before), walk(cfg)
touched_roots = {p.split(".")[0].split("[")[0] for op, p, _ in CHANGES if op != "="}
unexpected = []
for key in sorted(set(flat_before) | set(flat_after)):
    b, a = flat_before.get(key, "<absent>"), flat_after.get(key, "<absent>")
    if b == a:
        continue
    if key.split(".")[0].split("[")[0] in touched_roots:
        continue
    unexpected.append((key, b, a))

if verbose:
    print()
    print("    ── settings change log ─────────────────────────────────────")
    if not CHANGES:
        print("    (nothing to change)")
    for op, p, detail in CHANGES:
        label = {"+": "added  ", "~": "changed", "=": "kept   "}[op]
        print(f"    {op} {label} {p}")
        if detail:
            d = detail if len(detail) <= 160 else detail[:157] + "..."
            print(f"        {d}")
    print(f"    backup: {path}.bak.* (previous contents)")
    print("    ────────────────────────────────────────────────────────────")

if unexpected:
    print()
    print("    !! keys changed that the installer did not intend:")
    for key, b, a in unexpected:
        print(f"       {key}: {b!r} -> {a!r}")
    print("    !! restore from the .bak file and report this.")
elif verbose:
    print("    verified: no other keys were modified.")

with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
PY

echo "==> done. The statusLine appears immediately; the hook fires on next session start."
