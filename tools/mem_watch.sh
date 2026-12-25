#!/bin/bash
# 앱과 시스템 화면 프로그램의 메모리가 계속 느는지 (시뮬레이터, 맥에서 잼): 1분마다 실제 쓰는 메모리(footprint, MB)·열린 파일 수, 5분마다 메모리 구역 수
# 쓰기: mem_watch.sh 분  (vmmap 은 바쁜 맥에서 몇 분씩 걸려 따로, 시각은 잰 때 그대로 적음)
S=$(date +%s)
el(){ echo $(( ($(date +%s) - S) / 60 )); }
pids(){ pgrep -f "/$1( |\$)" | head -8; }
( while [ "$(el)" -le "$1" ]; do for n in AnotherFam backboardd; do for p in $(pids $n); do m=$(el); r=$(vmmap -summary "$p" 2>/dev/null | awk '/^TOTAL/{print $NF; exit}'); echo "REG ${m}분 $n[$p] 구역 ${r:-?}"; done; done; sleep 240; done ) &
while [ "$(el)" -le "$1" ]; do
  t=$(date +%s)
  for n in AnotherFam backboardd SimMetalHost; do for p in $(pids $n); do
    m=$(el); f=$(footprint -p "$p" 2>/dev/null | grep -m1 -i "footprint:" | sed 's/.*Footprint: //I' | cut -d'(' -f1)
    [ "$n" = SimMetalHost ] && case "$f" in *KB*) continue;; esac
    echo "MEM ${m}분 $(date +%T) $n[$p] $f 파일 $([ $n = SimMetalHost ] || lsof -p "$p" 2>/dev/null | wc -l | tr -d ' ')"
  done; done
  d=$(( 60 - ($(date +%s) - t) )); [ $d -gt 0 ] && sleep $d
done
wait
