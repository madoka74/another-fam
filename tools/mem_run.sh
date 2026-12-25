#!/bin/bash
# 여섯 팸을 털까지 그리며 오래 켜 두고 메모리가 계속 느는지 (작업 브랜치). 25분 그대로 → 뒤로 보냈다 앞으로 10번 → 5분 더
set -u
HOST=com.blankishworks.another-fam; L="$RUNNER_TEMP/mem.log"; W="$RUNNER_TEMP/watch.log"
xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1; sleep 60
touch "$RUNNER_TEMP/mark"
TEST_RUNNER_SIM_HOLD=3600 xcodebuild test-without-building -project ios/AnotherFamSim.xcodeproj -scheme FamSim -configuration Debug -destination "id=$UDID" CODE_SIGNING_ALLOWED=NO -only-testing:AnotherFamSim/FamSimTests/testDrawHold > "$L" 2>&1 &
XP=$!
for i in $(seq 1 90); do grep -q "SIMDRAW 시작" "$L" && break; sleep 5; done; echo "시작 $(date +%T)"
bash tools/mem_watch.sh 62 > "$W" 2>&1 & MP=$!
shot(){ xcrun simctl io "$UDID" screenshot "$RUNNER_TEMP/m-$1.png" >/dev/null 2>&1; }
T0=$(date +%s); at(){ while [ $(( $(date +%s) - T0 )) -lt $1 ] && kill -0 $XP 2>/dev/null; do sleep 5; done; }
at 90; shot 01; at 1500; shot 25; echo "되풀이 시작 $(date +%T)"
for k in $(seq 1 10); do
  kill -0 $XP 2>/dev/null || { echo "앱이 먼저 끝남"; break; }
  xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null 2>&1; sleep 20; [ $k = 1 ] && shot bg
  xcrun simctl launch "$UDID" $HOST 2>&1 | tail -1; sleep 20; echo "뒤·앞 $k $(date +%T) 앱 번호 $(pgrep -f '/AnotherFam( |$)' | tr '\n' ' ')"
done; shot fg; at $(( $(date +%s) - T0 + 600 )); shot end
echo "끝 $(date +%T)"; kill $MP $XP 2>/dev/null; sleep 5
cat "$W" | grep -v Terminated; grep -E "SIMDRAW|Test Case|crash|Restarting|error:" "$L" | awk '!a[$0]++' | awk 'NR<14 || NR%24==0' | cut -c1-200; tail -5 "$L" | cut -c1-300
for f in $(find ~/Library/Logs/DiagnosticReports -newer "$RUNNER_TEMP/mark" -name '*.ips' | grep -v -E "RealityKeyboard|RealityWidgets" | head -6); do python3 -I tools/ips_brief.py "$f"; done
for f in "$RUNNER_TEMP"/m-*.png; do n=$(basename "$f" .png); sips -s format jpeg -s formatOptions 60 -Z 1000 "$f" --out "$RUNNER_TEMP/$n.jpg" >/dev/null; echo "SHOT-BEGIN $n"; base64 -i "$RUNNER_TEMP/$n.jpg" | fold -w 4000; echo "SHOT-END $n"; done
exit 0
