#!/bin/bash
# 编译 + 截图 + 启动测试，一步做完。成功时返回 0；任何一步失败返回非 0。
# 产物：build/SnowNote.zip（应用）、shots/（截图）
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots
# 小便签的自动隐藏、图片
edge_test() {   # 后面跟要跑的编号：7 8 是自动隐藏，9 是图片，14 是两块屏幕
  pkill -x SnowNote 2>/dev/null || true
  mkdir -p shots/edge
  for part in "$@"; do
    # 14 要两块屏幕：开一块虚拟的
    if [ "$part" = 14 ]; then clang -fobjc-arc -framework Cocoa scripts/second_screen.m -o build/second_screen && { build/second_screen > shots/edge/second_screen.txt 2>&1 & } ; sleep 6; fi
    # 8 接着 7 的便签往下测，别的都从空白开始
    if [ "$part" != 8 ]; then rm -rf "$HOME/Library/Application Support/SnowNote"; defaults delete com.solomenn.snownote 2>/dev/null || true; fi
    ./build/SnowNote.app/Contents/MacOS/SnowNote --scenario$part "$PWD/shots/edge" &
    PID=$!
    for i in $(seq 1 120); do kill -0 $PID 2>/dev/null || break; sleep 1; done
    kill $PID 2>/dev/null || true
    pkill -x second_screen 2>/dev/null || true
    sleep 1
  done
}

./build.sh || exit 1
# 提交说明里写了 [快测 9] 这样的编号：只测这几项，一两分钟；不写就全部测一遍，十几分钟
QUICK=$(git log -1 --format=%s | sed -n 's/.*\[快测 \([0-9 ]*\)\].*/\1/p')
if [ -n "$QUICK" ]; then
  edge_test $QUICK
  exit 0
fi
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
for i in $(seq 1 250); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null || true

edge_test 7 8 9 14

# 便签文件坏了、同时打开两份：便签不能丢。结果写进 shots/files.txt
{
  BIN="$PWD/build/SnowNote.app/Contents/MacOS/SnowNote"; D="$HOME/Library/Application Support/SnowNote"
  clean() { pkill -x SnowNote; sleep 1; rm -rf "$D"; mkdir -p "$D"; defaults delete com.solomenn.snownote; defaults write com.solomenn.snownote openedBefore -bool true
    python3 -c "
import json,sys,uuid
json.dump({'notes':[{'id':str(uuid.uuid4()).upper(),'seq':i,'text':'第%d张'%i} for i in range(30,0,-1)]},open(sys.argv[1],'w'))" "$D/notes.json"; }
  count() { echo "== $1"; python3 -c "
import json,sys
n=json.load(open(sys.argv[1]))['notes']; print(len(n),'张',[x['text'] for x in n][:4])" "$D/notes.json"; ls "$D"; pgrep -x SnowNote | wc -l; }
  wait_for() { for i in $(seq 1 25); do kill -0 $1 || return; sleep 1; done; kill $1; }
  spoil() { python3 -c "
import sys;p=sys.argv[1];s=open(p).read();open(p,'w').write(s[:-40])" "$D/notes.json"; }
  mkdir -p shots/files
  clean
  WORD=好的时候写的 "$BIN" --scenario13 "$PWD/shots/files" & P=$!; wait_for $P; count "30 张，写 1 张：应该 31 张"
  spoil; WORD=坏了以后写的 "$BIN" --scenario13 "$PWD/shots/files" & P=$!; wait_for $P; count "文件坏了，用备份（30 张）再写 1 张：应该 31 张"
  clean; spoil; WORD=没有备份 "$BIN" --scenario13 "$PWD/shots/files" & P=$!; wait_for $P; count "文件坏了又没有备份：1 张，坏文件留着"
  clean; rm -rf /tmp/copy; mkdir /tmp/copy; cp -R build/SnowNote.app /tmp/copy/
  WORD=旧版写的 LIVE=60 "$BIN" --scenario13 "$PWD/shots/files" & A=$!; sleep 8
  WORD=新版写的 LIVE=2 /tmp/copy/SnowNote.app/Contents/MacOS/SnowNote --scenario13 "$PWD/shots/files" & P=$!; sleep 4
  echo "== 旧版开着时打开新版：只剩 1 份在跑"; pgrep -x SnowNote | wc -l; wait_for $P; count "两份各写 1 张：应该 32 张"
  clean; open build/SnowNote.app; sleep 3; open /tmp/copy/SnowNote.app; sleep 4
  echo "== 从访达先后打开两份：只剩 1 份，是后开的"; ps -axo pid,comm | grep "MacOS/SnowNote" | grep -v grep; pkill -x SnowNote; rm -rf /tmp/copy
} > shots/files.txt 2> shots/files_err.txt

# 量 CPU：雪一直飘，SnowNote 自己应该接近 0
pkill -x SnowNote 2>/dev/null || true
sleep 3
{
  scripts/perf.sh "" "没开应用"
  scripts/perf.sh build/SnowNote.app 新版
} > shots/perf.txt 2>&1 || true
cat shots/perf.txt

exit 0
