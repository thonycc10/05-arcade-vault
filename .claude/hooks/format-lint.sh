#!/usr/bin/env bash
# PostToolUse(Write): Prettier + ESLint sobre el archivo creado. Solo Arcade Vault.
f=$(jq -r '.tool_input.file_path // empty')
root="${CLAUDE_PROJECT_DIR:-$(pwd)}"
[ -n "$f" ] && [ -f "$f" ] || exit 0
case "$f" in "$root"/*) ;; *) exit 0 ;; esac
case "$f" in */node_modules/*|*/.next/*|*/.git/*) exit 0 ;; esac
cd "$root" || exit 0

npx --no-install prettier --write --ignore-unknown "$f" >/dev/null 2>&1

case "$f" in
  *.js|*.jsx|*.ts|*.tsx|*.mjs|*.cjs)
    out=$(npx --no-install eslint --fix "$f" 2>&1) || {
      echo "ESLint errors en $f:" >&2
      echo "$out" >&2
      exit 2
    }
    ;;
esac
exit 0
