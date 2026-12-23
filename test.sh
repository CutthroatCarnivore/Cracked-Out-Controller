#!/bin/bash
# Never submits a task, captures the screen or touches Skydive.
set -euo pipefail
cd "$(dirname "$0")"
box=$(mktemp -d); trap 'rm -rf "$box"' EXIT
export CRACKED_STATE_DIR="$box/state"
xcrun swiftc -D CRACKED_TESTS Sources/*.swift Tests/*.swift -o "$box/tests"
"$box/tests"
c=./cracked
want() { local code=$1 text=$2 out rc=0; shift 2; out=$("$c" "$@" </dev/null) || rc=$?
  [[ $rc == "$code" && $out == *"$text"* ]] || { echo "FAIL: cracked $* -> $rc $out" >&2; exit 1; }; }
want 0 '"version":"1.0.0-beta.1"' --version
want 0 'CRACKED OUT CONTROLLER' --help
want 1 'Unknown command' nope
want 1 'No app is locked' go 'Press 1'
want 1 'Usage' lock ../app --expect x
want 1 'Usage' lock com.apple.calculator
want 0 '"locked"' lock com.apple.calculator --expect '383'
want 0 '"needs_approval":false' go --dry-run 'Calculate 246 + 137'
want 0 '"needs_approval":true' go --dry-run 'Send it'
want 1 'needs a yes' go 'Send it'
want 1 'Type those yourself' go --approved 'Type my password'
want 1 'Usage' go $'one\ntwo'
want 1 'too long' go --dry-run "$(printf '%0800d' 0)"
want 1 'Unknown option' go --yolo 'Press 1'
want 1 'Usage' check ../secret
want 0 '"steps":[]' log
[[ $(stat -f %Lp "$CRACKED_STATE_DIR/lock.json") == 600 ]]
want 0 'unlocked' unlock
want 1 'No app is locked' go 'Press 1'
echo 'All checks passed'
