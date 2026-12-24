#!/bin/bash
# 여섯 팸을 털까지 그리며 오래 켜 두고 메모리가 계속 느는지 (작업 브랜치). 25분 그대로 → 뒤로 보냈다 앞으로 10번 → 5분 더
set -u
HOST=com.blankishworks.another-fam; L="$RUNNER_TEMP/mem.log"; W="$RUNNER_TEMP/watch.log"
xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1; sleep 60
touch "$RUNNER_TEMP/mark"
TEST_RUNNER_SIM_HOLD=2700 xcodebuild test-without-building -project ios/AnotherFamSim.xcodeproj -scheme FamSim -configuration Debug -destination "id=$UDID" CODE_SIGNING_ALLOWED=NO -only-testing:AnotherFamSim/FamSimTests/testDrawHold > "$L" 2>&1 &
XP=$!
for i in $(seq 1 90); do grep -q "SIMDRAW 시작" "$L" && break; sleep 5; done; echo "시작 $(date +%T)"
bash tools/mem_watch.sh 42 > "$W" 2>&1 & MP=$!
shot(){ xcrun simctl io "$UDID" screenshot "$RUNNER_TEMP/m-$1.png" >/dev/null 2>&1; }
sleep 60; shot 01; for q in $(seq 1 48); do sleep 30; kill -0 $XP 2>/dev/null || break; done; shot 25; echo "되풀이 시작 $(date +%T)"
if kill -0 $XP 2>/dev/null; then
  for k in $(seq 1 10); do
    xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null 2>&1; sleep 25; [ $k = 1 ] && shot bg
    xcrun simctl launch "$UDID" $HOST >/dev/null 2>&1; sleep 25; echo "뒤·앞 $k $(date +%T) $(xcrun simctl spawn "$UDID" launchctl list | grep -c another-fam)"
  done; shot fg; for q in $(seq 1 10); do sleep 30; kill -0 $XP 2>/dev/null || break; done; shot end
fi
echo "끝 $(date +%T)"; kill $MP $XP 2>/dev/null; sleep 5
cat "$W"; grep -E "SIMDRAW|Test Case|crash|Restarting|error:" "$L" | awk 'NR<14 || NR%12==0' | cut -c1-200; tail -5 "$L" | cut -c1-300
for f in $(find ~/Library/Logs/DiagnosticReports -newer "$RUNNER_TEMP/mark" -name '*.ips' | grep -v -E "RealityKeyboard|RealityWidgets" | head -6); do python3 -I tools/ips_brief.py "$f"; done
for f in "$RUNNER_TEMP"/m-*.png; do n=$(basename "$f" .png); sips -s format jpeg -s formatOptions 60 -Z 1000 "$f" --out "$RUNNER_TEMP/$n.jpg" >/dev/null; echo "SHOT-BEGIN $n"; base64 -i "$RUNNER_TEMP/$n.jpg" | fold -w 4000; echo "SHOT-END $n"; done
exit 0
