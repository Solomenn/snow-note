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
clean
for t in "small 0" "small 0" "small 100" "small 100" "small 1000" "glass 0" "glass 0" "glass 100" "glass 1000"; do
  set -- $t; n=$((${n:-0} + 1))
  WHERE=$1 WAIT=$2 WORD="第${n}次写的" $APP --scenario8 "$PWD/shots/check" & PID=$!; wait_for 25
  { echo "== $t 毫秒 第${n}次"; cat "shots/check/quit_第${n}次写的.txt"; if grep -q "第${n}次写的" "$D/notes.json" 2>/dev/null; then echo 存下来了; else echo 没存下来; fi; } >> shots/check/quit.txt
done
cp "$D/notes.json" shots/check/ 2>/dev/null
exit 0
