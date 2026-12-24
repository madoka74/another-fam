#!/bin/bash
# 시뮬레이터가 꺼지는 조건 견주기: 조건마다 시뮬레이터를 새로 켜고 같은 시험을 돌리며 메모리·프로세스를 재고, 죽으면 그 순간의 시스템 오류 보고를 바로 찍음
# 쓰기: sim_crash.sh "이름|환경값 환경값|시험" ...
set -u
DR="$HOME/Library/Logs/DiagnosticReports"; mkdir -p "$DR"
PAT='AnotherFam|SurfBoard|backboardd|RealityRender|RealityIO|realityd|MTLSim|SimRender|SimMetal|CoreSimulator'
for C in "$@"; do
  IFS='|' read -r NAME ENVS T <<< "$C"
  xcrun simctl shutdown "$UDID" >/dev/null 2>&1; sleep 3
  xcrun simctl boot "$UDID" >/dev/null 2>&1; xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
  touch "$RUNNER_TEMP/mark"; START=$(date '+%Y-%m-%d %H:%M:%S'); S0=$(date +%s)
  echo "######## $NAME | $ENVS | $T | $START"
  ( while true; do
      echo "PS $(( $(date +%s) - S0 ))s load$(sysctl -n vm.loadavg | cut -c2-7) free$(memory_pressure -Q 2>/dev/null | awk '/percentage/{print $NF}') swap$(sysctl -n vm.swapusage | awk '{print $6}') $(ps -Axo rss=,pcpu=,comm= | grep -E "$PAT" | grep -v grep | awk '{n=split($3,a,"/"); printf "%s:%dMB/%d%% ", a[n], $1/1024, $2}')"
      sleep 6; done ) > "$RUNNER_TEMP/ps.txt" 2>&1 &
  SP=$!
  ( for q in $(seq 1 60); do sleep 5; grep -q "SIMDRAW 끝까지\|SIMDRAW [2-4][0-9]초" "$RUNNER_TEMP/x-$NAME.log" 2>/dev/null && { xcrun simctl io "$UDID" screenshot "$RUNNER_TEMP/shot-$NAME.png" >/dev/null 2>&1; break; }; done ) &
  L="$RUNNER_TEMP/x-$NAME.log"
  E=(); for v in $ENVS; do E+=("TEST_RUNNER_$v"); done
  env ${E[@]+"${E[@]}"} perl -e 'alarm shift; exec @ARGV' "${LIMIT:-600}" xcodebuild test-without-building -project ios/AnotherFamSim.xcodeproj -scheme FamSim -configuration Debug \
    -destination "id=$UDID" CODE_SIGNING_ALLOWED=NO -only-testing:AnotherFamSim/FamSimTests/$T > "$L" 2>&1
  echo "RESULT $NAME exit=$? $(( $(date +%s) - S0 ))s"
  kill $SP 2>/dev/null
  grep -E "Test Case|FurPaint|SIMDRAW|SIMLEAP|SIMTRICK.*됨|TEST (SUCC|FAIL)|probably crashed|Restarting|IOHID|\*\* " "$L" | cut -c1-260 | awk '!a[$0]++' | head -40
  if [ -n "${SHOWALL:-}" ]; then grep -E "SIMRESULT|SIMLINE|TIMELAPSE|SIMTRICK|SIMCARE|SIMPOTTY|SIMAGE|SIMLEAP|error:|Executed" "$L" | head -2500; grep SIMSCENE "$L" | head -5000; fi
  awk 'NR<=6 || NR%3==0' "$RUNNER_TEMP/ps.txt" | head -70; echo "PS-끝:"; tail -4 "$RUNNER_TEMP/ps.txt"
  sleep 8
  echo "-- 새 오류 보고:"
  find "$DR" /Library/Logs/DiagnosticReports "$HOME/Library/Logs/CoreSimulator/$UDID" "$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Logs" -newer "$RUNNER_TEMP/mark" -type f 2>/dev/null | head -40
  find "$DR" /Library/Logs/DiagnosticReports -newer "$RUNNER_TEMP/mark" -name '*.ips' -type f 2>/dev/null | head -8 | while read -r f; do python3 -I tools/ips_brief.py "$f"; done
  if grep -q "probably crashed\|TEST EXECUTE FAILED" "$L"; then
    echo "-- 시뮬레이터 기록 (죽음·끝남·메모리·그래픽):"
    xcrun simctl spawn "$UDID" log show --start "$START" --style compact --predicate '(eventMessage CONTAINS[c] "jetsam" OR eventMessage CONTAINS[c] "watchdog" OR eventMessage CONTAINS[c] "exited due to" OR eventMessage CONTAINS[c] "crashed" OR eventMessage CONTAINS[c] "GPU" OR eventMessage CONTAINS[c] "command buffer" OR eventMessage CONTAINS[c] "abort" OR eventMessage CONTAINS[c] "server died" OR eventMessage CONTAINS[c] "out of memory")' 2>/dev/null | cut -c1-330 | awk '{k=substr($0,60,120)} c[k]++<2' | tail -n 70
    echo "-- 맥 쪽 기록:"
    log show --start "$START" --style compact --predicate '(process == "kernel" OR process CONTAINS "Sim" OR process == "ReportCrash" OR process == "WindowServer") AND (eventMessage CONTAINS[c] "GPU" OR eventMessage CONTAINS[c] "paravirt" OR eventMessage CONTAINS[c] "memorystatus" OR eventMessage CONTAINS[c] "low swap" OR eventMessage CONTAINS[c] "crash" OR eventMessage CONTAINS[c] "hang" OR eventMessage CONTAINS[c] "timeout")' 2>/dev/null | cut -c1-300 | awk '{k=substr($0,60,100)} c[k]++<2' | tail -n 50
  fi
done
for f in "$RUNNER_TEMP"/shot-*.png; do [ -f "$f" ] || continue; n=$(basename "$f" .png); sips -s format jpeg -s formatOptions 70 -Z 1400 "$f" --out "$RUNNER_TEMP/$n.jpg" >/dev/null; echo "SHOT-BEGIN $n"; base64 -i "$RUNNER_TEMP/$n.jpg" | fold -w 4000; echo "SHOT-END $n"; done
exit 0
