#!/bin/bash
# Installs cracked to ~/.local/bin. Add "claude" or "codex" to install the agent skill too.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-none}" in
  claude) root="$HOME/.claude/skills";;
  codex) root="$HOME/.agents/skills";;
  none) root=;;
  *) echo 'Usage: bash install.sh [claude|codex]' >&2; exit 1;;
esac
[[ $(uname -s) == Darwin && $(sw_vers -productVersion | cut -d. -f1) -ge 14 ]] || { echo 'Needs macOS 14 or later.' >&2; exit 1; }
[[ -x ./cracked ]] || { echo 'Run make first, or use the release download.' >&2; exit 1; }
bin="$HOME/.local/bin"; dst="$bin/cracked"
if [[ -e "$dst" || -L "$dst" ]] && ! "$dst" --help 2>/dev/null | grep -q 'CRACKED OUT CONTROLLER'; then
  echo "Something else is already at $dst. Left it alone." >&2; exit 1
fi
mkdir -p "$bin"
tmp=$(mktemp "$bin/.cracked.XXXXXX"); trap 'rm -f "$tmp"' EXIT
install -m 755 cracked "$tmp"; mv -f "$tmp" "$dst"
"$dst" --version
if [[ -n $root ]]; then
  mkdir -p "$root/cracked-out-controller"
  install -m 644 skill/SKILL.md "$root/cracked-out-controller/SKILL.md"
  echo "Skill: $root/cracked-out-controller/SKILL.md"
fi
case ":$PATH:" in *":$bin:"*) ;; *) echo "Add $bin to your PATH to run cracked by name.";; esac
