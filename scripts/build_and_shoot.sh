#!/bin/bash
# preview 分支专用：只跑这一轮检查
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots; mkdir -p shots/check
./build.sh || exit 1
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true
APP=./build/SnowNote.app/Contents/MacOS/SnowNote
D="$HOME/Library/Application Support/SnowNote"
clean() { pkill -x SnowNote 2>/dev/null; sleep 1; rm -rf "$D"; defaults delete com.solomenn.snownote 2>/dev/null; }
wait_for() { for i in $(seq 1 "$1"); do kill -0 $PID 2>/dev/null || return; sleep 1; done; kill $PID 2>/dev/null; }
clean
$APP --scenario7 "$PWD/shots/check" & PID=$!; wait_for 120
exit 0
