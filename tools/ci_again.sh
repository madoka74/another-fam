#!/usr/bin/env bash
# 0.14.50: TestFlight 판(ios.yml)이 맥을 못 받아 취소됐을 때만 못 한 일만 다시 걺 — 빌드 오류·검사 실패·손으로 취소한 판은 다시 걸지 않음.
# 쓰는 곳: .github/workflows/again.yml (리눅스). 손으로 보기만: DRY=1 GH_REPO=madoka74/another-fam bash tools/ci_again.sh <run id>
# 같은 판을 다시 거는 것이라 빌드 번호가 그대로고, 이미 통과한 검사·올라간 앱은 다시 하지 않음
set -euo pipefail
run=$1; max=${MAX:-5}                                   # 처음 것까지 모두 다섯 번 (한 번에 15~20분 기다림)
R="repos/${GH_REPO:-$GITHUB_REPOSITORY}"
stop() { echo "다시 걸지 않음: $*"; exit 0; }
for i in $(seq 1 30); do                                # 판이 다 끝난 뒤에만 다시 걸 수 있음
  st=$(gh api "$R/actions/runs/$run" --jq .status); [ "$st" = completed ] && break; sleep 10
done
[ "$st" = completed ] || stop "판이 아직 안 끝남"
IFS=$'\t' read -r path branch num try co < <(gh api "$R/actions/runs/$run" --jq '[.path,.head_branch,.run_number,.run_attempt,.conclusion]|@tsv')
[ "$path" = .github/workflows/ios.yml ] && [ "$branch" = main ] || stop "main 의 TestFlight 판이 아님"
[ "$co" != success ] || stop "이미 다 됨"
[ "$try" -lt "$max" ] || { echo "::warning::맥을 $max 번 못 받아 그만둠 — 손으로 다시 걸어 주세요"; stop "$try 번째 — 한도"; }
newest=$(gh api "$R/actions/workflows/ios.yml/runs?branch=main&per_page=1" --jq '.workflow_runs[0].run_number')
[ "$newest" = "$num" ] || stop "더 새 판(#$newest)이 있음"
n=0
while IFS=$'\t' read -r id name jc runner steps; do
  case "$jc" in success|skipped) continue;; esac
  # 맥을 받은 적이 없고(runner 0·단계 0) GitHub 이 '못 받음'이라고 적은 것만
  why=$(gh api "$R/check-runs/$id/annotations" --jq '.[].message')
  if [ "$jc" = cancelled ] && [ "${runner:-0}" = 0 ] && [ "$steps" = 0 ] && grep -q 'not acquired by Runner' <<< "$why"; then
    echo "맥 못 받음: $name"; n=$((n + 1))
  else stop "$name — $jc (맥을 못 받은 것이 아님)"; fi
done < <(gh api "$R/actions/runs/$run/jobs?per_page=100" --jq '.jobs[]|[.id,.name,.conclusion,(.runner_id//0),(.steps|length)]|@tsv')
[ "$n" -gt 0 ] || stop "맥을 못 받은 일이 없음"
echo "다시 걺: #$num ($((try + 1))/$max)"
[ -n "${DRY:-}" ] || gh api -X POST "$R/actions/runs/$run/rerun-failed-jobs" > /dev/null
