#!/bin/bash
# preview 分支专用：只跑这一轮检查
set -uo pipefail
cd "$(dirname "$0")/.."
rm -rf shots; mkdir -p shots/a
./build.sh || exit 1
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false 2>&1 || true
killall WindowManager 2>/dev/null || true
OUT="$PWD/shots/a"; APP="$PWD/build/SnowNote.app"; BIN="$APP/Contents/MacOS/SnowNote"
D="$HOME/Library/Application Support/SnowNote"
clean() { pkill -x SnowNote 2>/dev/null; sleep 1; rm -rf "$D"; mkdir -p "$D"; defaults delete com.solomenn.snownote 2>/dev/null; defaults write com.solomenn.snownote openedBefore -bool true; }
wait_for() { for i in $(seq 1 "$1"); do kill -0 $PID 2>/dev/null || return; sleep 1; done; kill $PID 2>/dev/null; }
notes() { python3 -c "
import json,sys
n=json.load(open(sys.argv[1]))['notes']; print(len(n),'张:',[x['text'][:14] for x in n][:6])" "$D/notes.json" 2>&1 | tail -1; }
make30() { python3 -c "
import json,sys,uuid
json.dump({'notes':[{'id':str(uuid.uuid4()).upper(),'seq':i,'text':'第%d张便签'%i} for i in range(30,0,-1)]},open(sys.argv[1],'w'))" "$D/notes.json"; }

clean; make30
"$BIN" --scenario12 "$OUT" & PID=$!; wait_for 60

# 便签文件坏了一处，再打开应用写一张
clean; make30; { echo "== 文件坏之前"; notes; } >> "$OUT/file.txt"
python3 -c "
import sys;p=sys.argv[1];s=open(p).read();open(p,'w').write(s[:-40])" "$D/notes.json"
WORD=坏了以后写的 "$BIN" --scenario13 "$OUT" & PID=$!; wait_for 30
{ echo "== 文件末尾少了 40 个字符，打开应用写一张、退出以后"; notes; ls -la "$D"; } >> "$OUT/file.txt"

# 旧版还开着，又从别的文件夹打开一份新的
clean; make30; rm -rf /tmp/copy; mkdir /tmp/copy; cp -R "$APP" /tmp/copy/SnowNote.app
open "$APP"; sleep 3; open /tmp/copy/SnowNote.app; sleep 4
{ echo "== 开着一份，又打开另一个文件夹里的一份"; pgrep -xl SnowNote; ps -axo pid,comm | grep "MacOS/SnowNote" | grep -v grep; } >> "$OUT/two.txt"
screencapture -x "$OUT/two.png"
clean; make30
WORD=旧版写的 LIVE=16 "$BIN" --scenario13 "$OUT" & A=$!; sleep 9
WORD=新版写的 LIVE=1 /tmp/copy/SnowNote.app/Contents/MacOS/SnowNote --scenario13 "$OUT" & PID=$!; wait_for 25
{ echo "== 两份都开着，旧版先写一张、新版后写一张，新版先退出"; notes; } >> "$OUT/two.txt"
PID=$A; wait_for 25
{ echo "== 旧版也退出以后"; notes; } >> "$OUT/two.txt"
clean
exit 0
