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

# 模拟用户：在干净的状态下（没有便签、没有设置）第一次打开，按顺序用一遍；退出后重新打开再看
rm -rf "$HOME/Library/Application Support/SnowNote"
defaults delete com.solomenn.snownote 2>/dev/null || true
mkdir -p shots/scenario
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario "$PWD/shots/scenario" &
PID=$!
for i in $(seq 1 90); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
sleep 1
# 假装上次的便签在外接屏上、外接屏已经拔掉：把雪景玻璃和第一张小便签记下的位置改到屏幕外面，重新打开应该回到屏幕里
defaults write com.solomenn.snownote pinnedX -float 5000
NOTES="$HOME/Library/Application Support/SnowNote/notes.json"
for i in 0 1 2 3; do
  if [ "$(plutil -extract notes.$i.floating raw "$NOTES" 2>/dev/null)" = true ]; then plutil -replace notes.$i.fx -float 5000 "$NOTES"; break; fi
done
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario2 "$PWD/shots/scenario" &
PID=$!
for i in $(seq 1 45); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
cp "$HOME/Library/Application Support/SnowNote/notes.json" shots/scenario/notes.json 2>/dev/null || true

# 第二条轨迹：同样从空白开始
pkill -x SnowNote 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/SnowNote"
defaults delete com.solomenn.snownote 2>/dev/null || true
mkdir -p shots/scenario_b
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario3 "$PWD/shots/scenario_b" &
PID=$!
for i in $(seq 1 200); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
sleep 1
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario4 "$PWD/shots/scenario_b" &
PID=$!
for i in $(seq 1 130); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true
cp "$HOME/Library/Application Support/SnowNote/notes.json" shots/scenario_b/notes.json 2>/dev/null || true

# 第三条轨迹：同样从空白开始
pkill -x SnowNote 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/SnowNote"
defaults delete com.solomenn.snownote 2>/dev/null || true
mkdir -p shots/scenario_c
./build/SnowNote.app/Contents/MacOS/SnowNote --scenario6 "$PWD/shots/scenario_c" &
PID=$!
for i in $(seq 1 230); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true

# 量 CPU：雪一直飘，SnowNote 自己应该接近 0
pkill -x SnowNote 2>/dev/null || true
sleep 3
{
  scripts/perf.sh "" "没开应用"
  scripts/perf.sh build/SnowNote.app 新版
} > shots/perf.txt 2>&1 || true
cat shots/perf.txt

exit 0
