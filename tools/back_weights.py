#!/usr/bin/env python3
"""등 위쪽 살에서 뒷다리 무게를 뺌 (0.14.77, 형선님 12/28 '닥스훈트 등도 고쳐줘' — 뒷다리 기지개에서 허리 뒤가 계단처럼 꺾임).
까닭: 엉덩이 위 등 살(고관절보다 3~5cm 위)에 넓적다리 뼈(HL0·HR0) 무게가 .2~.3 섞여 있어, 다리를 뒤로 뻗으면 그 살만 앞·아래로 말려 접혔음. 실제 등 살은 골반·등뼈를 따름.
고침: 고관절에서 등 꼭대기로 올라갈수록 넓적다리 무게를 0 으로 줄이고, 그만큼은 그 점의 나머지 뼈(골반·등뼈·꼬리)에 비율대로. 자리·그물은 그대로. 여섯 종 같은 식. 몸 만들기의 맨 끝에 한 번."""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
from eyelids import ss


def fix(look, src=None, dst=None, lo=.22, hi=.62, side=None):
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('backFix'): print(look, '이미 고침'); return
    nv = m['nv']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); V = rec[:, :3]; bi = np.rint(rec[:, 13:17]).astype(int); w = rec[:, 17:21].astype(float)
    nm = [j['n'] for j in m['joints']]; r = np.array(m['joints'][nm.index('HL0')]['r']); leg = np.isin(bi, [nm.index('HL0'), nm.index('HR0')])
    tw = (w * np.isin(bi, [i for i, q in enumerate(nm) if q.startswith('tail')])).sum(1); sz = m['joints'][nm.index('spine')]['r'][2]
    s = (V[:, 2] > r[2] - .02) & (V[:, 2] < sz) & (np.abs(V[:, 0]) < .012) & (rec[:, 4] > .4) & (V[:, 1] > r[1]) & (tw < .3); H = np.percentile(V[s, 1], 80) - r[1]          # 꼬리를 뺀 등 꼭대기
    cat = m.get('kind') == 'cat'; sd = side or ((.5, 1.2) if cat else (1.1, 1.8))      # 샴·벵갈은 가운데 등 살만 (옆 넓적다리까지 빼면 접은 다리 살이 몸통 속으로 더 들어감)
    k = ss((V[:, 1] - r[1]) / H, lo, hi) * (1 - (1. if cat else .35) * ss(np.abs(V[:, 0]), abs(r[0]) * sd[0], abs(r[0]) * sd[1]))
    lw = (w * leg).sum(1); k = np.where((lw > 0) & (lw < .97), k, k * (lw > 0)); new = w * np.where(leg, 1 - k[:, None], 1.); rest = (new * ~leg).sum(1); add = 1 - new.sum(1)
    f = rest > .02; new[f] += (new * ~leg)[f] * (add[f] / rest[f])[:, None]
    for i in np.nonzero(~f & (add > 1e-6))[0]:                              # 다리 무게뿐이던 점: 빈 칸을 골반으로
        j = int(np.argmin(new[i])); bi[i, j] = nm.index('root'); new[i, j] += add[i]
    new /= new.sum(1, keepdims=True); rec[:, 13:17] = bi; rec[:, 17:21] = new; m['backFix'] = 1
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + b[nv * 84:])
    print(look, '등 높이 %.0fmm' % (H * 1e3), '고친 점', int((add > .01).sum()), '가장 큰 무게 %.2f' % add.max())


if __name__ == '__main__':
    for lk in sys.argv[1:] or [q for q in famload.LOOKS if q != 'cat']: fix(lk)          # 페르시안은 접힘이 본디 적고(장마다 .7) 고쳐도 줄지 않아 그대로
