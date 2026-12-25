#!/usr/bin/env python3
"""화면 없는 시뮬레이션 결과를 기준(ios/SimTests/baseline.json)과 견줌 (0.14.11).

쓰는 법: sim_compare.py 결과.json 기준.json [xcodebuild 기록]
- 결과 파일이 없으면 기록의 'SIMRESULT 장면 kind=수 …' 줄에서 읽음
- 기준에 없는 장면·종류는 '기준 없음'으로 알리고 통과 (처음 돌린 숫자를 기준으로 올림)
- 기준보다 max(2, 기준의 절반) 넘게 늘면 실패 — 팸 움직임에 무작위가 섞여 같은 코드라도 수가 조금씩 다름
- GITHUB_STEP_SUMMARY 가 있으면 표를 거기에도 씀
"""
import json, math, os, re, sys

KINDS = [("overlap", "팸끼리 겹침"), ("object", "물건에 묻힘"), ("float", "뜸·가라앉음"),
         ("slide", "발 없이 미끄러짐"), ("loop", "짧은 동작 되풀이"), ("stuck", "멈춤·제자리 걸음"),
         ("sink", "발·몸통이 디딘 면 속"), ("hold", "문 물건")]

def load_result(path, log):
    if path and os.path.exists(path):
        with open(path) as f:
            return json.load(f)
    out = {}
    if log and os.path.exists(log):
        for line in open(log, errors="replace"):
            m = re.search(r"SIMRESULT (\S+) (.*)", line)
            if not m:
                continue
            out[m.group(1)] = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", m.group(2))}
    return out

def main():
    res = load_result(sys.argv[1] if len(sys.argv) > 1 else None, sys.argv[3] if len(sys.argv) > 3 else None)
    base = {}
    if len(sys.argv) > 2 and os.path.exists(sys.argv[2]):
        with open(sys.argv[2]) as f:
            base = json.load(f).get("scenes", {})
    if not res:
        print("::error::시뮬레이션 결과가 없어요 (시험이 돌지 않았거나 중간에 멈춤)")
        return 1
    # 견줄 값: 종류별 수(한도 +max(2, 50%)), 종류별 이어진 시간 합 '_s'(+max(20초, 50%)), 남은 간식(+2)
    metrics = [(k, t, 2) for k, t in KINDS] + [(k + "_s", t + " (이어진 초)", 20) for k, t in KINDS] + [("treats_left", "남은 간식", 2), ("fetch_missed", "던졌는데 못 물어 옴", 2)]
    rows, bad, missing = [], [], []
    for scene in sorted(res):
        for k, title, slack in metrics:
            if k not in res[scene]:
                continue
            n = res[scene].get(k, 0)
            b = base.get(scene, {}).get(k)
            if b is None:
                missing.append(f"{scene}/{k}")
                mark = "기준 없음"
            else:
                limit = b + (slack if k in ("treats_left", "fetch_missed") else max(slack, math.ceil(b * 0.5)))
                if n > limit:
                    bad.append(f"{scene} · {title}: {n} (기준 {b}, 한도 {limit})")
                    mark = f"늘어남 (기준 {b})"
                else:
                    mark = f"기준 {b}"
            rows.append(f"| {scene} | {title} | {n} | {mark} |")
    table = ["| 장면 | 종류 | 수 | 견줌 |", "|---|---|---|---|"] + rows
    print("\n".join(table))
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write("## 화면 없는 시뮬레이션 — 이상 동작 수\n\n" + "\n".join(table) + "\n\n")
            if missing:
                f.write(f"기준 없음 {len(missing)}칸 — 이번 숫자를 기준(ios/SimTests/baseline.json)으로 올려 주세요.\n\n")
            for b in bad:
                f.write(f"- 늘어남: {b}\n")
    if missing:
        print(f"::notice::기준 없음 {len(missing)}칸 (처음 돌림이면 정상)")
    for b in bad:
        print(f"::error::이상 동작이 늘었어요 — {b}")
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main())
