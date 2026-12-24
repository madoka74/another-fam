#!/bin/bash
# 앱과 시스템 화면 프로그램의 메모리가 계속 느는지: 1분마다 실제 쓰는 메모리(footprint)·메모리 구역 수·열린 파일 수 (시뮬레이터, 맥에서 잼)
# 쓰기: mem_watch.sh 분
for m in $(seq 0 "$1"); do
  for n in AnotherFam backboardd SimMetalHost; do
    for p in $(pgrep -f "/$n( |\$)" | head -8); do
      f=$(footprint -p "$p" 2>/dev/null | grep -m1 -i "footprint:" | sed 's/.*Footprint: //I' | cut -c1-28)
      r=$(vmmap -summary "$p" 2>/dev/null | awk '/^TOTAL/{print $NF; exit}')
      d=$(lsof -p "$p" 2>/dev/null | wc -l | tr -d ' ')
      echo "MEM ${m}분 $n[$p] $f 구역 $r 파일 $d"
    done
  done
  sleep 52
done
