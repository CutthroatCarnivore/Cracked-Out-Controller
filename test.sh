#!/bin/bash
# Never opens an app, touches the screen or calls a brain.
set -euo pipefail
cd "$(dirname "$0")"
box=$(mktemp -d); trap 'rm -rf "$box"' EXIT
export CRACKED_STATE_DIR="$box/state"
xcrun swiftc Sources/Rules.swift Sources/Hearing.swift Tests/main.swift -o "$box/tests"
"$box/tests"
want() { local code=$1 text=$2 out rc=0; shift 2; out=$(./cracked "$@" </dev/null) || rc=$?
  [[ $rc == "$code" && $out == *"$text"* ]] || { echo "FAIL: cracked $* -> $rc $out" >&2; exit 1; }; }
want 0 '"version":"1.0.0-beta.3"' --version
want 0 'CRACKED OUT CONTROLLER' --help
want 1 'Unknown command' nope
want 1 'No app is locked' go 'Press 1'
want 1 'No app is locked' look
want 1 'find an app' lock ../app --expect x
want 0 'com.apple.calculator' lock calculator --expect x
want 0 'unlocked' unlock
want 1 'off limits' lock Terminal --expect x
want 1 'Usage' lock com.apple.calculator
want 1 'off limits' lock com.apple.Terminal --expect x
want 0 '"locked"' lock com.apple.calculator --expect 383
want 1 'Do that part yourself' go 'Type my password'
want 1 'Usage' go $'one\ntwo'
want 1 'Unknown option' go --yolo 'Press 1'
want 1 'only works when a person' talk Calculator
want 1 "isn't a Whisper model" voice-model test.sh
want 0 '"steps":[]' log
[[ $(stat -f %Lp "$CRACKED_STATE_DIR/lock-v2.json") == 600 ]]
want 0 'unlocked' unlock
want 1 'No app is locked' go 'Press 1'
echo 'All checks passed'
