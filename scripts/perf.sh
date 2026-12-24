#!/bin/bash
# 量 CPU：把一个 SnowNote.app 放着不动（雪景玻璃固定在桌面、开着两张小便签），看它和系统画面进程各用多少。
# 用法：scripts/perf.sh <SnowNote.app 的路径> <名字>
APP="$1"; NAME="$2"
D="$HOME/Library/Application Support/SnowNote"
pkill -x SnowNote 2>/dev/null; sleep 1
rm -rf "$D"; mkdir -p "$D"
defaults delete com.solomenn.snownote 2>/dev/null
cp scripts/perf_notes.json "$D/notes.json"
[ -n "$NO_SMALL" ] && sed -i "" 's/"floating": true/"floating": false/' "$D/notes.json"
defaults write com.solomenn.snownote pinned -bool ${PIN:-true}
defaults write com.solomenn.snownote pinnedX -float 200
defaults write com.solomenn.snownote pinnedY -float 600
defaults write com.solomenn.snownote didSetupLogin -bool true
secs() { ps -axo cputime=,comm= | awk -v n="$1" '{c=$1; $1=""; k=split($0,q,"/"); if (q[k]==n || $0==" "n) {m=split(c,t,":"); s=0; for(i=1;i<=m;i++) s=s*60+t[i]; T+=s}} END {printf "%.2f", T+0}'; }
span() {  # 名字 秒数
  a1=$(secs SnowNote); b1=$(secs WindowServer); c1=$(secs MenuBarAgent)
  sleep "$2"
  a2=$(secs SnowNote); b2=$(secs WindowServer); c2=$(secs MenuBarAgent)
  awk -v n="$NAME $1" -v s="$2" -v a="$a1 $a2" -v b="$b1 $b2" -v c="$c1 $c2" 'BEGIN{split(a,x," ");split(b,y," ");split(c,z," ");
    printf "%s: SnowNote %.1f%%  WindowServer %.1f%%  MenuBarAgent %.1f%%\n", n, (x[2]-x[1])/s*100, (y[2]-y[1])/s*100, (z[2]-z[1])/s*100}'
}
if [ -z "$APP" ]; then span "$1" 20; exit; fi
"$APP/Contents/MacOS/SnowNote" & PID=$!
sleep 2.5; span "刚打开（雪在飘）" 5
sleep 7; span "放着不动" 15
screencapture -x "shots/perf_$NAME-1.png"; sleep 3; screencapture -x "shots/perf_$NAME-2.png"
kill $PID 2>/dev/null
