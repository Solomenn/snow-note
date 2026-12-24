#!/bin/bash
# preview 分支专用：录下每个动画
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots; mkdir -p shots/check
./build.sh || exit 1
./build/SnowNote.app/Contents/MacOS/SnowNote --snapshot shots || exit 2
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true
[ -f shots/stripes.png ] && osascript -e "tell application \"System Events\" to tell every desktop to set picture to \"$PWD/shots/stripes.png\"" || true
pkill -x SnowNote 2>/dev/null; sleep 1
rm -rf "$HOME/Library/Application Support/SnowNote"; defaults delete com.solomenn.snownote 2>/dev/null
defaults write com.solomenn.snownote openedBefore -bool true
python3 -c "import time;print('录屏',time.time())" > shots/check/rec.txt
screencapture -v -V 75 shots/film.mov & REC=$!
sleep 2
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario9 "$PWD/shots/check" & PID=$!
for i in $(seq 1 90); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null; wait $REC
exit 0
