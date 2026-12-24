#!/bin/bash
# preview 分支专用：只跑第二轮检查
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots; mkdir -p shots/check
./build.sh || exit 1
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true
pkill -x SnowNote 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/SnowNote"
defaults delete com.solomenn.snownote 2>/dev/null || true
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario6 "$PWD/shots/check" &
PID=$!
for i in $(seq 1 180); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
cp "$HOME/Library/Application Support/SnowNote/notes.json" shots/check/ 2>/dev/null || true
exit 0
