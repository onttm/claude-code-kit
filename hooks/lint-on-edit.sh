#!/usr/bin/env bash
# lint-on-edit.sh — PostToolUse hook. Lints a file the moment Claude writes it and
# feeds any problem back into the model's context, so a syntax or quoting bug is
# caught in the same turn that introduced it rather than by a human later.
#
# Reads the PostToolUse JSON payload on stdin, picks the edited file, and runs the
# checker matching its extension:
#
#   .sh .bash        shellcheck -S warning   (falls back to `bash -n`)
#   .yml .yaml       yamllint                (falls back to Python yaml.safe_load)
#   .json            Python json.load
#
# Design rules:
#   - ALWAYS exits 0. A linting hook must never break the workflow it observes.
#   - Silent when clean. Output only on a real finding.
#   - Degrades gracefully: a missing linter drops to a weaker built-in check and
#     says so once, rather than failing or going quiet.
#   - Skips Go-templated YAML ({{ ... }}), which is not valid YAML until rendered.
#     Traefik dynamic-config files look broken to a strict parser; flagging them
#     would train the reader to ignore this hook.
set -uo pipefail

payload="$(cat)"

file="$(printf '%s' "$payload" | jq -r '
  .tool_response.filePath // .tool_input.file_path // empty' 2>/dev/null || true)"

[ -n "$file" ] || exit 0
[ -f "$file" ] || exit 0

emit() {  # $1 = message for the model
  jq -nc --arg ctx "$1" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: $ctx
    }
  }'
  exit 0
}

trim() { head -c 4000; }   # keep the injected context small

case "$file" in
  *.sh|*.bash)
    if command -v shellcheck >/dev/null 2>&1; then
      out="$(shellcheck -S warning -f gcc "$file" 2>&1 | trim || true)"
      [ -n "$out" ] && emit "shellcheck found issues in $file:

$out

Fix these before continuing, or explain why each is a deliberate false positive."
    else
      # Fallback: syntax-only. Catches unbalanced quotes/blocks, not quoting bugs.
      interp="bash"; head -1 "$file" | grep -q '^#!.*\bsh\b' && interp="sh"
      if ! out="$($interp -n "$file" 2>&1 | trim)"; then
        emit "$interp -n reports a syntax error in $file:

$out"
      fi
      emit "NOTE: shellcheck is not installed, so $file got only a syntax check.
Quoting and word-splitting bugs will not be caught. Install it:
  sudo apt install shellcheck
(This note appears whenever a shell script is edited without shellcheck present.)"
    fi
    ;;

  *.yml|*.yaml)
    if grep -q '{{' "$file" 2>/dev/null; then
      exit 0   # Go-templated: not valid YAML until rendered. Not an error.
    fi
    if command -v yamllint >/dev/null 2>&1; then
      # comments-indentation is disabled deliberately. Tooling-contract markers
      # such as Deployrr's `# DOCKER-LABELS-PLACEHOLDER` must sit at a fixed
      # indentation for label injection to work, which this stylistic rule
      # flags. A linter that cries wolf on a required pattern teaches the reader
      # to ignore it, so the rule costs more signal than it adds.
      out="$(yamllint -f parsable -d '{extends: default, rules: {line-length: disable, document-start: disable, comments-indentation: disable, comments: {min-spaces-from-content: 1}}}' "$file" 2>&1 | trim || true)"
      [ -n "$out" ] && emit "yamllint found issues in $file:

$out"
    else
      out="$(python3 -c '
import sys, yaml
try:
    yaml.safe_load(open(sys.argv[1]))
except Exception as e:
    print(f"{type(e).__name__}: {e}")
    sys.exit(1)
' "$file" 2>&1 | trim || true)"
      [ -n "$out" ] && emit "$file is not valid YAML:

$out"
    fi
    ;;

  *.json)
    out="$(python3 -c '
import sys, json
try:
    json.load(open(sys.argv[1]))
except Exception as e:
    print(f"{type(e).__name__}: {e}")
    sys.exit(1)
' "$file" 2>&1 | trim || true)"
    [ -n "$out" ] && emit "$file is not valid JSON:

$out

A malformed settings/manifest JSON is silently ignored by its consumer — fix before continuing."
    ;;
esac

exit 0
