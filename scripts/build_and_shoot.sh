#!/bin/bash
# 编译 + 截图 + 启动测试，一步做完。成功时返回 0；任何一步失败返回非 0。
# 产物：build/SnowNote.zip（应用）、shots/（截图）
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots
./build.sh || exit 1
./build/SnowNote.app/Contents/MacOS/SnowNote --snapshot shots || exit 2

# 测试机如果开着"减少透明度"，磨砂和玻璃都会变成实心色块：打印出来，并尝试关掉
echo "reduceTransparency(before)=$(defaults read com.apple.universalaccess reduceTransparency 2>&1)"
defaults write com.apple.universalaccess reduceTransparency -bool false 2>&1 || true
echo "reduceTransparency(after)=$(defaults read com.apple.universalaccess reduceTransparency 2>&1)"
# 测试机：点桌面空白处不要把所有窗口推到屏幕边上（系统的“点按墙纸显示桌面”）
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true

# 把测试机的桌面换成同色调的假雪松背景，再启动应用、连拍三张真截屏：
# 第 1 秒玻璃落下（后面是桌面），第 6 秒才打开主页
osascript -e "tell application \"System Events\" to tell every desktop to set picture to \"$PWD/shots/stripes.png\"" || true
sleep 1
./build/SnowNote.app/Contents/MacOS/SnowNote --demo &
PID=$!
sleep 4
screencapture -x shots/live_0.png || true
sleep 0.4; screencapture -x shots/live_1.png || true
sleep 4; screencapture -x shots/live_2.png || true
kill -0 $PID || exit 3
kill $PID
sleep 1

# DIAG 切桌面
D="$HOME/Library/Application Support/SnowNote"; rm -rf "$D" /tmp/spaces; mkdir -p "$D"
cp scripts/perf_notes.json "$D/notes.json"
defaults delete com.solomenn.snownote 2>/dev/null || true
defaults write com.solomenn.snownote pinned -bool true
defaults write com.solomenn.snownote pinnedX -float 200
defaults write com.solomenn.snownote pinnedY -float 600
screencapture -v -V 40 shots/film.mov & REC=$!
sleep 1.5
./build/SnowNote.app/Contents/MacOS/SnowNote --spaces & PID=$!
for i in $(seq 1 45); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true; wait $REC || true
cp -r /tmp/spaces shots/ || true

exit 0
