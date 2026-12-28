#!/usr/bin/env python3
"""0.14.77 등이 계단처럼 꺾이는지: 모든 동작 × 나이에서 등 위쪽 살(꼬리 뿌리~어깨)의 이웃 삼각형이 쉬는 자세보다 얼마나 더 꺾이는지(도).
까닭이던 것: 등 위쪽 살에 뒷다리 넓적다리 뼈(HL0·HR0) 무게가 섞여, 다리를 뒤로 뻗으면 등 살이 앞으로 말려 접힘.
쓰기: back_check.py 모양 [--ages 60,adult] [--limit 60]   한도를 넘으면 끝 코드 1"""
import os, sys, argparse
ap = argparse.ArgumentParser(); ap.add_argument('look'); ap.add_argument('--ages', default='60,adult'); ap.add_argument('--limit', type=float, default=999); ap.add_argument('--step', type=int, default=4); ap.add_argument('--top', type=int, default=6); a = ap.parse_args()
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload; famload.MODEL = os.environ.get('AF_MODEL', famload.MODEL); famload.setenv(a.look)
sys.argv = ['x'] + ([] if a.look == 'dog' else ['--' + a.look]); famload.write_cache(a.look)
import numpy as np, dog_anim as A, preview as P, dogrig as rig
C = {k: P.C[k] for k in P.C.files}; V, N, T = C['V'], C['N'], C['T']
hip = rig.REST[rig.IDX['HL0']]; sh = rig.REST[rig.IDX['FL0']]; tail = rig.REST[rig.IDX['tail1']]
c = V[T].mean(1); fn = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]); ar = np.linalg.norm(fn, axis=1); fn /= ar[:, None] + 1e-15
k = (np.abs(c[:, 0]) < abs(hip[0]) * 1.1) & (fn[:, 1] > .35) & (c[:, 1] > hip[1] + .012) & (c[:, 2] > tail[2] - .005) & (c[:, 2] < sh[2]) & (ar > 6e-6)      # 아주 작은 조각(털 밑 잔주름)은 뺌
t = T[k]; u, inv = np.unique(t, return_inverse=True); t = inv.reshape(-1, 3)
for q in ('V', 'N', 'CB', 'BI', 'BW', 'FL', 'LG'): C[q] = C[q][u]
key = np.unique(np.round(C['V'] * 1e5).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); E = {}
for i, x in enumerate(key[t]):
    for p, q in ((0, 1), (1, 2), (2, 0)): E.setdefault((min(x[p], x[q]), max(x[p], x[q])), []).append(i)
E = np.array([v for v in E.values() if len(v) == 2])
P.C = C; P.LIDV = 0


def ang(X):
    n = np.cross(X[t[:, 1]] - X[t[:, 0]], X[t[:, 2]] - X[t[:, 0]]); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-15; return np.degrees(np.arccos(np.clip((n[E[:, 0]] * n[E[:, 1]]).sum(1), -1, 1)))


a0 = ang(C['V']); R = []; el = 0.; nf = 0; L = np.linalg.norm(C['V'][t[E[:, 0]]].mean(1) - C['V'][t[E[:, 1]]].mean(1), axis=1)
for age in a.ages.split(','):
    ag = None if age == 'adult' else int(age)
    for cl in A.CLIPS:
        b = (0, 0, 0)
        for f in range(0, cl['n'], a.step):
            p, q = cl['fr'][f][:2]; X = P.shells(q, p, ag, nsh=2)[0][0]; d = ang(X) - a0; j = int(np.argmax(d)); el += float((d > 60).sum()); nf += 1
            if d[j] > b[0]: b = (float(d[j]), f / cl['fps'], float(C['V'][t[E[j, 0]]].mean(0)[2]))
        R.append((b[0], cl['name'], age, b[1], b[2]))
R.sort(reverse=True); print(f"BACK {a.look}: 가장 크게 {R[0][0]:.0f}° · " + ', '.join(f'{n}({g}) {d:.0f}°@{s:.1f}s z{z * 100:.0f}cm' for d, n, g, s, z in R[:a.top]) + f' · 60° 넘게 접힌 모서리 장마다 {el / nf:.1f}개')
sys.exit(1 if R[0][0] > a.limit else 0)
