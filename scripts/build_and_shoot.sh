#!/bin/bash
# preview 分支专用：只跑这一轮检查。10 带动画，11 按系统的"减弱动态效果"
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots; mkdir -p shots/a shots/b
./build.sh || exit 1
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true
for t in "10 a" "11 b"; do
  set -- $t
  pkill -x SnowNote 2>/dev/null; sleep 1
  rm -rf "$HOME/Library/Application Support/SnowNote"; defaults delete com.solomenn.snownote 2>/dev/null
  ./build/SnowNote.app/Contents/MacOS/SnowNote --scenario$1 "$PWD/shots/$2" 2> shots/$2/err.txt & PID=$!
  for i in $(seq 1 110); do kill -0 $PID 2>/dev/null || break; sleep 1; done
  kill $PID 2>/dev/null; wait $PID; echo "退出码 $?" >> shots/$2/err.txt
done
exit 0
