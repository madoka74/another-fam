#!/usr/bin/env python3
"""닥스훈트 접은 다리가 깊어진 가슴·배 살 속으로 조금 더 들던 것 (0.14.98): 몸통에 묻히는 만큼만 허벅지·위팔을 바깥으로(최대 뒷다리 14°·앞다리 14°), 앞발이 위팔에 묻히는 만큼만 팔꿈치를 폄(최대 12°).
고침은 그 장의 자세만으로 정해져(깊이 → 각) 동작이 이어지는 곳에서 튀지 않음. 걷기·뛰기 같은 옮겨 가는 동작은 손대지 않음. 쓰기: python3 tools/dach_fold.py <본디 동작 파일>"""
import os, sys, json, struct
from multiprocessing import get_context
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pose_audit as PA, famload
SRC = sys.argv[1]; sys.argv = ['x']; OUT = os.path.join(famload.MODEL, 'dachshund_anim.bin'); open(OUT, 'wb').write(open(SRC, 'rb').read())          # 늘 본디 동작에서 시작 (고침이 쌓이지 않게)
rig, M, A = PA.load('dachshund'); I = rig.IDX; rest = rig.rest_all(); dom = PA.dominant(M); segs = PA.torso_segments(rig, M); AGES = (7, 60, None); LOCO = ('walk', 'trot', 'run', 'prance', 'bound', 'toddle', 'backup', 'stalk')
low = {l: np.where((dom == I[l + '1']) | (dom == I[l + '2']))[0] for l in PA.LEGS}; foot = {l: np.isin(low[l], np.where(dom == I[l + '2'])[0]) for l in PA.LEGS}; low = {l: v for l, v in low.items()}
TH = {}
for l in PA.LEGS:
    P = np.unique(np.round(M['V'][dom == I[l + '0']], 6), axis=0); a, b = rest[I[l + '0']], rest[I[l + '1']]; u = (b - a) / np.linalg.norm(b - a); t = np.clip((P - a) @ u, 0, np.linalg.norm(b - a)); TH[l] = float(np.percentile(np.linalg.norm(P - a - np.outer(t, u), axis=1), 60))


def over(q, p, l, ages):
    """(몸통 속 − 한도, 넓적다리 속 − 한도) 나이 가운데 가장 큰 값 m"""
    bo = fo = -1.
    for ag in ages:
        R, T, S = rig.extras(q, *rig.fk(q, p, ag)); P, _ = PA.skin(rig, M, q, p, ag, low[l])
        for s in segs:
            a = s['a']; w = PA.local(R, T, S, rest, a, P) - rest[a]; u = rest[s['b']] - rest[a]; L = np.linalg.norm(u); u = u / L; t = w @ u; k = (t > .15 * L) & (t < .85 * L)
            if k.any(): w = w[k] - np.outer(t[k], u); r = np.sqrt((w[:, 0] / s['rx']) ** 2 + ((w @ s['up'] - s['off']) / s['ry']) ** 2); mn = min(s['rx'], s['ry']) * S[a][0]; bo = max(bo, float((1 - r).max()) * mn - PA.LIM['body'] * mn)
        j = I[l + '0']; w = PA.local(R, T, S, rest, j, P[foot[l]]) - rest[j]; u = rest[I[l + '1']] - rest[j]; L = np.linalg.norm(u); u = u / L; t = w @ u; k = (t > .1 * L) & (t < .9 * L)
        if k.any(): fo = max(fo, (TH[l] - float(np.linalg.norm(w[k] - np.outer(t[k], u), axis=1).min()) - PA.LIM['fold'] * TH[l]) * S[j][0])
    return bo, fo


CAP, SIG = np.radians(12.), 3.5


def apply(q, l, c):
    """c = (팔꿈치 펴는 각, 바깥, 앞뒤)"""
    z = q.copy(); sd = 1 if l[1] == 'L' else -1; e = q[I[l + '1']]; e = e if e[0] >= 0 else -e; an = 2 * np.arccos(min(1., e[0]))
    if c[0] > 1e-5 and an > 1e-3: s = np.sin((1 - min(1., c[0] / an)) * an / 2); v = e.copy(); v[0] = np.sqrt(max(0, 1 - s * s)); v[1:] = e[1:] / max(1e-9, np.linalg.norm(e[1:])) * s; z[I[l + '1']] = v
    if abs(c[1]) + abs(c[2]) > 1e-6: z[I[l + '0']] = rig.qmul(rig.qmul(rig.rz(sd * c[1]), rig.rx(c[2])), q[I[l + '0']])
    return z


def smooth(C):
    n = len(C); r = np.arange(-10, 11); w = np.exp(-.5 * (r / SIG) ** 2); w /= w.sum(); X = np.pad(C, ((10, 10), (0, 0)), 'edge'); return np.stack([np.convolve(X[:, k], w, 'valid') for k in range(C.shape[1])], 1)


def clip(nm):
    c = A[nm]; ages = AGES
    if c['mask'] == 'head' or nm.split('_')[0].split('>')[0] in LOCO: return nm, None
    if not (c['tag'] in ('nb', 'pup', 'held') or nm in PA.BABY_CLIPS): ages = (60, None)
    Q = c['q'].copy(); ch = 0; h = np.radians(3)
    for l in PA.LEGS:
        C = np.zeros((c['n'], 3)); idx = list(range(0, c['n'], 2)); idx += [c['n'] - 1] * (idx[-1] != c['n'] - 1)
        for k in idx:
            q, p = c['q'][k], c['p'][k]; b0, f0 = over(q, p, l, ages); f = lambda *d: over(apply(q, l, d), p, l, ages)
            if l[0] == 'F' and f0 > -.0005:
                sl = (f0 - f(h, 0, 0)[1]) / h
                if sl > 1e-3: C[k, 0] = min(CAP, (f0 + .0005) / sl)
            b0 = f(C[k, 0], 0, 0)[0] if C[k, 0] > 0 else b0
            if b0 > -.0015:
                g = np.array([max(0., (b0 - f(C[k, 0], h, 0)[0]) / h), .6 * (f(C[k, 0], 0, -h)[0] - f(C[k, 0], 0, h)[0]) / (2 * h)]); G = float(np.linalg.norm(g))
                if G > 1e-3: C[k, 1:] = g / G * min(CAP * 1.2, (b0 + .0015) / G)
        if not C.any(): continue
        C = np.stack([np.interp(np.arange(c['n']), idx, C[idx, j]) for j in range(3)], 1); C = smooth(C); ch = 1
        for k in range(c['n']): Q[k] = apply(Q[k], l, C[k])
    return nm, (Q if ch else None)


if __name__ == '__main__':
    raw = bytearray(open(SRC, 'rb').read()); jl = struct.unpack('<I', raw[4:8])[0]; a = json.loads(raw[8:8 + jl]); nj, st = a['nj'], a['stride']
    with get_context('fork').Pool() as p: res = dict(p.imap_unordered(clip, sorted(A, key=lambda n: -A[n]['n']), 1))
    n = 0
    for c in a['clips']:
        Q = res[c['name']]
        if Q is None: continue
        o = 8 + jl + c['off']; F = np.frombuffer(bytes(raw[o:o + c['n'] * st * 2]), '<i2').reshape(c['n'], st).copy(); old = A[c['name']]['q']; mv = np.abs(Q - old).max(2) > 1e-9; J = F[:, 3:3 + nj * 4].reshape(-1, nj, 4)
        new = np.rint(Q * 32767).astype('<i2'); J[mv] = new[mv]; F[:, 3:3 + nj * 4] = J.reshape(-1, nj * 4); raw[o:o + c['n'] * st * 2] = F.tobytes(); n += 1
    open(OUT, 'wb').write(raw); print('고친 동작', n, '/', len(a['clips']))
