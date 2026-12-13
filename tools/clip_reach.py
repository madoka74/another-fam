"""동작마다 발이 선 자세보다 얼마나 더 나가는지 (0.14.0) → ios/AnotherFam/ClipReach.swift

쓰는 곳: Dog 가 한 번 하는 동작(play)·붙드는 동작(hold)을 틀기 전에, 그 동작에서 앞발·뒷발이 뻗는 만큼 몸 둘레를 늘려 물건과 겹치는지 봄
(놀자 인사·앞으로 기지개·땅 파기·덮치기를 바구니·계단 바로 앞에서 해 앞발이 물건 속으로 들어갔음).
새 동작을 dog_anim.py 에 넣으면 이것도 다시 돌림:  python3 tools/clip_reach.py
값은 크기 g = 1 의 m — 앞(z+)·뒤(z−)·옆(|x|) 으로 선 자세의 발끝보다 더 나간 길이 (발이 바닥 가까이, 높이 10cm 아래일 때만 셈)
"""
import sys, os, subprocess, json
HERE = os.path.dirname(os.path.abspath(__file__))
if len(sys.argv) > 1 and sys.argv[1] in ('--dog', '--cat'):
    if sys.argv[1] == '--cat': sys.argv = ['x', '--cat']
    else: sys.argv = ['x']
    sys.path.insert(0, HERE)
    import numpy as np
    import dog_anim as A
    from dogrig import fk, IDX, REST, TIPS
    feet = ['FL2', 'FR2', 'HL2', 'HR2']
    def pts(p, q):
        R, T, S = fk(q, p)
        out = []
        for n in feet:
            j = IDX[n]
            out.append(T[j])
            if n in TIPS: out.append(T[j] + R[j] @ (S[j] * (np.array(TIPS[n]) - REST[j])))
        return np.array(out)
    st = pts(*A.frame('stand', 0)[:2])
    sf, sb, sw = st[:, 2].max(), st[:, 2].min(), np.abs(st[:, 0]).max()
    res = {}
    for c in A.CLIPS:
        f = b = w = 0.0
        for fr in c['fr']:
            P = pts(fr[0], fr[1]); P = P[P[:, 1] < 0.10]
            if len(P):
                f = max(f, P[:, 2].max() - sf); b = max(b, sb - P[:, 2].min()); w = max(w, np.abs(P[:, 0]).max() - sw)
        if max(f, b, w) >= 0.02: res[c['name']] = (round(float(f), 3), round(float(b), 3), round(float(w), 3))
    print(json.dumps(res))
    sys.exit(0)

out = {}
for k in ('dog', 'cat'):
    r = subprocess.run([sys.executable, os.path.abspath(__file__), '--' + k], capture_output=True, text=True, cwd=os.path.dirname(HERE))
    out[k] = json.loads(r.stdout.strip().splitlines()[-1])
lines = ['// 만든 것: tools/clip_reach.py — 손으로 고치지 말고 다시 돌릴 것 (dog_anim.py 동작을 바꾸면)', 'import simd', '',
         '/// 동작마다 발이 선 자세보다 더 나가는 길이 (크기 1 기준 m): x 앞 · y 뒤 · z 옆 (0.14.0)', 'enum ClipReach {']
for k in ('dog', 'cat'):
    lines.append(f'    static let {k}: [String: SIMD3<Float>] = [')
    for n, (f, b, w) in sorted(out[k].items()):
        lines.append(f'        "{n}": SIMD3<Float>({f}, {b}, {w}),')
    lines.append('    ]')
lines.append('}')
open(os.path.join(HERE, '..', 'ios', 'AnotherFam', 'ClipReach.swift'), 'w').write('\n'.join(lines) + '\n')
print('ClipReach.swift', {k: len(v) for k, v in out.items()})
