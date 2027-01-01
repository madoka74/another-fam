#!/usr/bin/env python3
"""말티즈·코카를 형선님 사진에 겹쳐 맞춤 (0.14.96). 만드는 차례의 맨 끝(back_weights 뒤, portraits 앞)에 한 번 — 이미 고친 파일은 그대로 (meta dogPhoto).
1 얼굴: 사진에서 잰 자리로 매끈하게 옮김 (RBF) · 눈은 눈 가운데 둘레를 통째로 줄임(눈꺼풀·감은 자리도 같이) 2 귀: 붙는 자리·길이·벌어짐 3 꼬리(코카) 4 몸: dogrig BODY_WARP
5 코 그물 6 가는 털(furVol)·털 길이·결 7 빛깔 구역을 매끈하게 (빛은 지금 빛 그대로)
쓰기: python3 tools/dog_photo.py dog|cocker [--src 옛.bin] [--dst 새.bin] [--eye 배율]"""
import os, sys, json, struct
LK = next((a for a in sys.argv[1:] if a in ('dog', 'cocker')), os.environ.get('LK', 'dog'))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload; famload.setenv(LK)
import numpy as np
import eyelids as EL, dogrig as RG, persian_coat as PC
ss = EL.ss; mm = 1e-3; J = RG.IDX

IRIS_ = {'dog': [(.060, .034, .020), (.105, .060, .034), (.066, .038, .024)], 'cocker': [(.135, .068, .030), (.255, .130, .058), (.150, .078, .038)]}[LK]      # 홍채 빛 (안·가운데·바깥): 깨몽 아주 짙은 갈색 · 도카 갈색
# (지금 자리 mm, 옮김 mm). x > 0 은 거울로
P = {
 'dog': dict(nose=(8.0, 6.6, 6.6, 6.6), eye=.62, yaw=14., smile=.0024, iris=IRIS_, alm=(1.0, .95, .95, -.03, .03, .54), eyed=(-.6, 0, 1.), MID=[
    ((0, 277, 132), (0, -4.5, 1)), ((0, 268, 158), (0, -4.5, -3)), ((0, 270, 112), (0, -5, 0)), ((25, 268, 132), (0, -3, 0)), ((37, 245, 132), (0, 0, 0)), ((34, 228, 146), (1., 0, 0)),
    ((0, 246, 182), (0, 0, 3.0)), ((0, 236, 197), (0, -4.5, -10)), ((0, 227.5, 215), (0, -8.5, -19)), ((0, 215, 212), (0, -6.5, -17)), ((9, 212, 206), (-2.0, -6, -15)),
    ((16, 210, 192), (-4.5, -5.0, -10)), ((22, 209, 176), (-5, -4, -5)), ((13, 222, 203), (-.5, -6.5, -13)), ((20, 224, 188), (0, -4, -6)),
    ((0, 201, 198), (0, -6, -15)), ((0, 200, 180), (0, -4.5, -8)), ((10, 202, 190), (-2, -5.5, -12)), ((0, 201, 160), (0, -2.5, -2)), ((18, 204, 160), (-1, -2, -1))],
    STILL=[(0, 255, 100), (0, 225, 100), (28, 240, 105), (0, 185, 135), (25, 200, 125), (30, 215, 120), (0, 170, 118)],
    ear=dict(pivot=(.047, .2735, .137), to=(.0375, .2595, .134), sx=1.0, sy=.88, sz=1.08, tilt=21.)),
 'cocker': dict(nose=(9.4, 8.0, 7.6, 8.0), eye=.78, yaw=14., smile=.0024, iris=IRIS_, alm=(1.0, .95, .94, -.03, .03, .56), eyed=(1.0, 0, 1.), MID=[
    ((0, 278, 135), (0, -5.5, 1)), ((0, 270, 110), (0, -5.5, 0)), ((22, 268, 135), (-3.0, -4, 1)), ((29.5, 246, 135), (-4., -1, 0)), ((29, 232, 140), (-3.6, 0, 0)), ((27, 250, 155), (-2.4, -.5, 1)),
    ((0, 268, 164), (0, -4.0, -2)), ((0, 256, 172), (0, -.5, 2.0)), ((15, 254, 166), (0, -.5, 2.0)), ((0, 244, 178), (0, -1.0, .5)), ((0, 238, 190), (0, -3.5, -6)), ((0, 228, 208), (0, -2, -9)), ((9, 236, 186), (-.6, -2.5, -5)), ((12, 229, 199), (-.6, -1.5, -7.5)),
    ((0, 214, 208), (0, -3.5, -9)), ((12, 213, 203), (-2.0, -5.5, -7.5)), ((21, 214, 192), (-5.0, -5.5, -4)), ((24, 212, 178), (-7.0, -3.5, -2)), ((23, 224, 182), (-4.6, -1.5, -2)),
    ((0, 201, 196), (0, -2.5, -8)), ((12, 203, 188), (-3.4, -2, -5)), ((0, 200, 175), (0, 0, -1)), ((18, 206, 165), (-4.5, 0, 0)), ((26, 215, 160), (-4.4, 0, 0))],
    STILL=[(0, 250, 98), (0, 225, 95), (24, 235, 102), (0, 185, 130), (25, 195, 120), (0, 170, 118)],
    ear=dict(pivot=(.041, .262, .130), to=(.0315, .2465, .134), sx=1.0, sy=.52, sz=.74, tilt=9.)),
}[LK]


def rbf(Pq, C, D):
    k = np.linalg.norm(C[:, None] - C[None], axis=2); A = np.c_[np.ones(len(C)), C]; n = len(C); M = np.zeros((n + 4, n + 4)); M[:n, :n] = k; M[:n, n:] = A; M[n:, :n] = A.T
    w = np.linalg.solve(M, np.r_[D, np.zeros((4, 3))]); return np.linalg.norm(Pq[:, None] - C[None], axis=2) @ w[:n] + np.c_[np.ones(len(Pq)), Pq] @ w[n:]


def face_map(m, eyek):
    """머리 쉬는 자리(m) → 옮긴 자리"""
    e0 = np.array(m['eye']) / mm; ed = np.array(P['eyed'], float); C, D = [], []
    for c, d in P['MID']: C.append(c); D.append(d)
    for c in P['STILL']: C.append(c); D.append((0, 0, 0))
    for d in ((0, 0, 0), (7, 0, -3), (-7, 0, 2), (0, 7, 0), (0, -7, 0)): C.append(e0 + d); D.append(ed)
    C, D = np.array(C, float), np.array(D, float); q = C[:, 0] > .1; C = np.r_[C, C[q] * [-1, 1, 1]]; D = np.r_[D, D[q] * [-1, 1, 1]]
    r = m['lids']['spec']['R'] * m['lids']['spec']['es'][0] / mm; k = eyek

    def f(X, near=True):
        X = np.atleast_2d(np.asarray(X, float)) / mm; Y = X + np.concatenate([rbf(p, C, D) for p in np.array_split(X, max(1, len(X) // 2000))])
        for s in (1, -1):
            c = e0 * [s, 1, 1]; c1 = c + ed * [s, 1, 1]; d = np.linalg.norm(X - c, axis=1); core = 1 - ss(d, 1.35 * r, 2.2 * r); w = 1 - ss(d, 1.5 * r, 3.6 * r); w = w * (np.sign(X[:, 0]) == s)
            Y = Y * (1 - core * (np.sign(X[:, 0]) == s))[:, None] + (c1 + (X - c)) * (core * (np.sign(X[:, 0]) == s))[:, None]
            Y = Y - (Y - c1) * ((1 - k) * w)[:, None]
            t = -np.radians(P['yaw']) * s * w; d_ = Y - c1; Y = c1 + np.stack([d_[:, 0] * np.cos(t) + d_[:, 2] * np.sin(t), d_[:, 1], d_[:, 2] * np.cos(t) - d_[:, 0] * np.sin(t)], 1)      # 눈이 옆이 아니라 앞을 보게
        return Y * mm
    return f


def round_eye(X, m, alm, still=None):
    """눈 구멍을 새 꼴로 (줄인 뒤): 가장자리 r0(각) → r1(각), 바깥 살은 멀수록 덜 따라감, 눈알 겉을 따라"""
    sp = m['lids']['spec']; r = sp['R'] * sp['es'][0]; c = np.array(sp['eye']); y, p, ro = sp['yaw'], sp['pitch'], sp['tilt']; out = X.copy(); a0 = sp['alm']
    ez = np.array([np.sin(y) * np.cos(p), np.sin(p), np.cos(y) * np.cos(p)]); ex = np.cross([0, 1, 0], ez); ex /= np.linalg.norm(ex); ey = np.cross(ez, ex); co, si = np.cos(ro), np.sin(ro); F = np.stack([co * ex + si * ey, co * ey - si * ex, ez], 1)
    for s in (1, -1):
        q = (X * [s, 1, 1] - c) @ F / r; rho = np.hypot(q[:, 0], q[:, 1]); th = np.arctan2(q[:, 1], q[:, 0]); r0, r1 = EL.rim_r(a0, th), EL.rim_r(alm, th); w = 1 - ss(rho, r0, r0 + 1.6)
        rn = np.where(rho < r0, rho * r1 / r0, rho + (r1 - r0) * w); sph = lambda v: np.sqrt(np.clip(1.1 ** 2 - np.minimum(v, 1.02) ** 2, 0, None)); dz = (sph(r1) - sph(r0)) * w * np.clip((q[:, 2] + .3) / .6, 0, 1)
        k = (np.sign(X[:, 0]) == s) & (q[:, 2] > -.4) & (q[:, 2] < 2.2) & (rho < 3.2); Q = np.stack([rn * np.cos(th), rn * np.sin(th), q[:, 2] + dz], 1); out[k] = ((c + Q * r @ F.T) * [s, 1, 1])[k]
    return out


def ear_map(s):
    e = P['ear']; pv, to = np.array(e['pivot']) * [s, 1, 1], np.array(e['to']) * [s, 1, 1]; a = np.radians(e['tilt']) * s; R = np.array([[np.cos(a), -np.sin(a), 0], [np.sin(a), np.cos(a), 0], [0, 0, 1]])
    return lambda X: to + ((X - pv) * [e['sx'], e['sy'], e['sz']]) @ R.T


def tail_map(V, rec):
    """코카 긴 꼬리: 지금 짧은 꼬리의 (길이 u, 옆) → 새 뼈 선을 따라. 뼈 무게도 네 마디로"""
    A, B = np.array([0, .1745, -.137]), np.array([0, .181, -.181]); ax = B - A; L = np.linalg.norm(ax); ax /= L; up = np.cross(ax, [1., 0, 0]); bi = np.rint(rec[:, 13:17]).astype(int)
    tw = (rec[:, 17:21] * (bi == J['tail1'])).sum(1); u = (V - A) @ ax / L; k = (tw > .02)
    line = np.array([A, *RG.REST0[[J['tail2'], J['tail3'], J['tail4']]], RG.TIPS0['tail4']]); seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))]; T_ = seg[-1]
    from scipy.interpolate import CubicSpline
    cs = CubicSpline(seg / T_, line); uu = np.clip(u, 0, 1); c = cs(uu); t = cs(uu, 1); t /= np.linalg.norm(t, axis=1, keepdims=True); n = np.cross(t, [1., 0, 0]); n /= np.linalg.norm(n, axis=1, keepdims=True); n *= np.sign(n[:, 1:2])
    o = V - (A + np.outer(u, ax * L)); w = 1 - .45 * uu; upn = up * np.sign(up[1]); X = c + t * ((u - uu) * L)[:, None] + np.outer(o[:, 0] * w, [1, 0, 0]) + n * ((o @ upn) * w)[:, None]
    mv = ss(u, 0, .12) * k; out = V + (X - V) * mv[:, None]
    # 무게: 꼬리 뼈 네 마디로 서서히
    js = [J['tail%d' % i] for i in (1, 2, 3, 4)]; st = np.array([0, seg[1], seg[2], seg[3]]) / T_
    for i in np.nonzero(k & (u > 0))[0]:
        a = np.clip((uu[i] - st) / .10 + .5, 0, 1); ww = np.array([a[0] - a[1], a[1] - a[2], a[2] - a[3], a[3]]); ww[0] = 1 - ww[1:].sum(); ww *= tw[i]; o4 = np.argsort(-ww)[:3]; r = max(0, 1 - tw[i]); root = J['root']
        b = [js[j] for j in o4] + [root]; q = np.r_[ww[o4], r]; q /= q.sum(); rec[i, 13:17] = b; rec[i, 17:21] = q
    return out


def subdivide(rec, T, Z, sel, li):
    """고른 삼각형(귀)을 넷으로 나눔 — 점 값은 가운데 평균 (털 무늬 좌표·무게까지). 이웃 없는 따로 떨어진 조각만"""
    e = {}; new = []; n = len(rec); out = [T[~sel]]; zo = [Z[~sel]]; t2 = []
    def mid(a, b):
        k = (min(a, b), max(a, b))
        if k not in e: e[k] = n + len(new); q = (rec[a] + rec[b]) / 2; q[13:17] = rec[a, 13:17]; q[17:21] = (rec[a, 17:21] + rec[b, 17:21]) / 2 if (rec[a, 13:17] == rec[b, 13:17]).all() else rec[a, 17:21]; new.append(q)
        return e[k]
    for t in T[sel]: a, b, c = t; x, y, z = mid(a, b), mid(b, c), mid(c, a); t2 += [(a, x, z), (x, b, y), (z, y, c), (x, y, z)]
    out.append(np.array(t2)); zo.append(np.repeat(Z[sel], 4)); T2 = np.concatenate(out); Z2 = np.concatenate(zo); o = np.argsort(Z2, kind='stable'); return np.concatenate([rec, np.array(new)]), T2[o], np.bincount(Z2, minlength=Z.max() + 1).tolist()


def refine(rec, T, Z, sel):
    """고른 삼각형을 넷으로, 이웃은 나뉜 모서리에 맞춰 둘·셋으로 (그물에 틈이 없게). 자리가 같은 점의 모서리도 같이 나눔"""
    w = np.unique(np.round(rec[:, :3] * 1e5).astype(int), axis=0, return_inverse=True)[1].ravel(); cut = set(); e = {}; new = []; n = len(rec); O, zo = [], []
    key = lambda a, b: (min(w[a], w[b]), max(w[a], w[b]))
    for t in T[sel]: cut |= {key(t[0], t[1]), key(t[1], t[2]), key(t[2], t[0])}
    def mid(a, b):
        k = (min(a, b), max(a, b))
        if k not in e:
            q = (rec[a] + rec[b]) / 2; d = {}
            for v in (a, b):
                for j in range(4): d[int(round(rec[v, 13 + j]))] = d.get(int(round(rec[v, 13 + j])), 0) + rec[v, 17 + j] / 2
            top = sorted(d.items(), key=lambda x: (-x[1], x[0]))[:4]; top += [(0, 0.)] * (4 - len(top)); s_ = sum(x[1] for x in top); q[13:17] = [x[0] for x in top]; q[17:21] = [x[1] / s_ for x in top]; nn = np.linalg.norm(q[3:6]); q[3:6] /= max(nn, 1e-9)
            e[k] = n + len(new); new.append(q)
        return e[k]
    for t, z in zip(T, Z):
        a, b, c = t; f = [key(a, b) in cut, key(b, c) in cut, key(c, a) in cut]; k = sum(f)
        if k == 0: o = [(a, b, c)]
        elif k == 3: x, y, u = mid(a, b), mid(b, c), mid(c, a); o = [(a, x, u), (x, b, y), (u, y, c), (x, y, u)]
        else:
            while not (f[0] and not f[2]): a, b, c = b, c, a; f = [f[1], f[2], f[0]]
            x = mid(a, b)
            if k == 1: o = [(a, x, c), (x, b, c)]
            else: y = mid(b, c); o = [(a, x, c), (x, y, c), (x, b, y)]
        O += o; zo += [z] * len(o)
    O = np.array(O); zo = np.array(zo); i = np.argsort(zo, kind='stable'); return np.concatenate([rec, np.array(new)]), O[i], np.bincount(zo, minlength=Z.max() + 1).tolist()


def rim_edges(rec, T, zt):
    """살과 입 안이 만나는 선 (자리로 묶은 점 번호의 모서리들)"""
    w = np.unique(np.round(rec[:, :3] * 1e5).astype(int), axis=0, return_inverse=True)[1].ravel(); al = lambda q: {tuple(e) for e in np.sort(w[np.r_[T[q][:, [0, 1]], T[q][:, [1, 2]], T[q][:, [2, 0]]]], 1).tolist()}
    return w, np.array(sorted(al(zt) & al(~zt)))


DOZE = {'dog': (.35, .10, .55), 'cocker': (.30, .0, .68)}[LK]      # 반쯤 감은 눈이 졸린 눈으로: 윗눈꺼풀이 먼저, 바깥쪽은 더 먼저 (eyelids.arc_time)
LIP = {'dog': dict(f=.0030, b=.0014, low=.0011, phil=.0006, end=(.97, 1.2)), 'cocker': dict(f=.0026, b=.0013, low=.0, phil=0., end=(.34, .52))}[LK]      # 입술 띠 폭 (m): 앞 가운데 · 입꼬리 · 아래 · 인중 반 폭


def lips(m, rec, T, Z):
    """입술 빛을 삼각형 단위가 아니라 매끈한 선으로: 입 선에서 잰 거리로 띠를 그리고, 그 선이 지나는 삼각형을 선을 따라 자름 (옆에서 톱니처럼, 벌린 입에서 각진 조각처럼 보이던 것)"""
    mz = m['mouthZone']; sh = {int(e[0]): e for e in m['zoneShade']}; lip = sorted([(e[2], k) for k, e in sh.items() if len(e) < 4 and e[1] == 0], reverse=True)[:3]; old = [k for k, e in sh.items() if len(e) < 4]; Z = Z.copy()
    for k in old: Z[Z == k] = sh[k][1]
    w, R = rim_edges(rec, T, Z == mz); G = np.zeros((w.max() + 1, 3)); G[w] = rec[:, :3]; jw = np.zeros(len(G)); jw[w] = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J['jaw'])).sum(1); mo = np.array(m['mouth']); zf = mo[2] + m['mouthS'][2]; nz = np.array(m['nose'])
    E = [R[(jw[R].mean(1) > .5) == bool(k) & True] for k in (0, 1)]; E = [e[G[e].mean(1)[:, 2] > mo[2] - .030] for e in E]

    # 윗입술: 밖에서 보이는 아래 끝 높이를 앞→입꼬리 각(θ)의 함수로 (입 선 자체는 안으로 말려 있음)
    U = G[np.unique(E[0])]; U = U * [1, 1, 1]; cx = np.abs(U[:, 0]).max(); cz = U[np.argmax(np.abs(U[:, 0])), 2] - .003; th = lambda X: np.degrees(np.arctan2(np.abs(X[:, 0]), X[:, 2] - cz)); ra = lambda X: np.hypot(X[:, 0], X[:, 2] - cz)
    ok_ = T[Z != mz]; jv = jw[w]; ok_ = ok_[(jv[ok_] < .3).all(1)]; S = np.concatenate([rec[ok_[:, a], :3] * (1 - t) + rec[ok_[:, b], :3] * t for a, b in ((0, 1), (1, 2), (2, 0)) for t in np.linspace(0, 1, 6)[:-1]]); S = S[(np.abs(S - mo).max(1) < .030)]
    tb = np.arange(0, 91, 3.); o = np.argsort(th(U)); rr = np.interp(th(S), th(U)[o], ra(U)[o]); S = S[ra(S) > rr - .0004]; ye = np.array([S[np.abs(th(S) - t) < 2.2, 1].min() for t in tb]); pad = np.r_[ye[2:0:-1], ye, ye[-1], ye[-1]]; ye = np.convolve(pad, [.1, .22, .36, .22, .1], 'valid')
    tc = float(th(U[[np.argmax(np.abs(U[:, 0]))]])[0])

    from scipy.spatial import cKDTree
    D_U = lambda X: cKDTree(G[np.unique(E[0])]).query(X)[0]

    def field(X, j):
        q = np.full(len(X), 9.)
        for k in (0, 1):
            i = np.nonzero((j > .5) == bool(k))[0]; A, B = G[E[k][:, 0]], G[E[k][:, 1]]; i = i[np.abs(X[i] - mo).max(1) < .045]
            if k and not LIP['low'] or not len(i): continue
            if not k:
                P_ = X[i]; t = th(P_); wd = LIP['f'] + (LIP['b'] - LIP['f']) * ss(t, 15, .9 * tc); q[i] = np.maximum(.2, (P_[:, 1] - np.interp(t, tb, ye)) / wd) + 6 * ss(t, *(np.array(LIP['end']) * tc)) + 6 * (ra(P_) < .002)
                if LIP['phil']: q[i] = np.where((ra(P_) < np.interp(t, th(U)[o], ra(U)[o]) + .0009) & (np.abs(P_[:, 1] - np.interp(t, tb, ye)) < .006) | (D_U(P_) < .0012), .2, q[i])      # 입 안으로 말린 살은 입술 빛 (입꼬리에 이빨처럼 하얗게 보이던 것)
                if LIP['phil']: ok = (P_[:, 1] < nz[1] + .001) & (P_[:, 2] > mo[2] + .002); q[i] = np.where(ok, np.minimum(q[i], .70 + .30 * np.abs(P_[:, 0]) / LIP['phil']), q[i])
                continue
            d = B - A; t = np.clip(((X[i][:, None] - A) * d).sum(2) / np.maximum((d * d).sum(1), 1e-12), 0, 1); D = np.linalg.norm(X[i][:, None] - A - t[..., None] * d, axis=2).min(1)
            q[i] = D / LIP['low']
        return q
    C = [.45, .75, 1.]
    for c in ([0.] if LIP['phil'] else []) + C:
        w = np.unique(np.round(rec[:, :3] * 1e6).astype(int), axis=0, return_inverse=True)[1].ravel(); j = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J['jaw'])).sum(1); q = field(rec[:, :3], j) - c if c else np.where(np.abs(rec[:, :3] - nz).max(1) < .03, rec[:, 0], 1.); sk = (Z != mz) & ~np.isin(Z, [k for k, e in sh.items() if len(e) > 3]); Ts = T[sk]
        for _ in range(3):      # 점 바로 곁을 지나면 그 점을 지나는 것으로 (가는 조각이 안 생기게)
            for a, b in ((0, 1), (1, 2), (2, 0)):
                A, B = Ts[:, a], Ts[:, b]; x = q[A] * q[B] < 0; t = np.abs(q[A]) / np.maximum(np.abs(q[A]) + np.abs(q[B]), 1e-12); g0 = np.r_[w[A[x & (t < .03)]], w[B[x & (t > .97)]]]; q[np.isin(w, g0)] = 0.
        new, e, n, O, zo = [], {}, len(rec), [T[~sk]], [Z[~sk]]; x = np.stack([q[Ts[:, a]] * q[Ts[:, b]] < 0 for a, b in ((0, 1), (1, 2), (2, 0))], 1); k0 = ~x.any(1); O.append(Ts[k0]); zo.append(Z[sk][k0]); t2, z2 = [], []

        def mid(a, b):
            a, b = (a, b) if (w[a], a) < (w[b], b) else (b, a)
            if (a, b) not in e:
                t = abs(q[a]) / (abs(q[a]) + abs(q[b])); r = rec[a] * (1 - t) + rec[b] * t; d = {}
                for v, f in ((a, 1 - t), (b, t)):
                    for h in range(4): d[int(round(rec[v, 13 + h]))] = d.get(int(round(rec[v, 13 + h])), 0) + rec[v, 17 + h] * f
                top = sorted(d.items(), key=lambda y: (-y[1], y[0]))[:4]; top += [(0, 0.)] * (4 - len(top)); s_ = sum(y[1] for y in top); r[13:17] = [y[0] for y in top]; r[17:21] = [y[1] / s_ for y in top]; r[3:6] /= np.linalg.norm(r[3:6]); e[a, b] = n + len(new); new.append(r)
            return e[a, b]
        for (a, b, c_), f, z in zip(Ts[~k0], x[~k0], Z[sk][~k0]):
            f = list(f); k = sum(f)
            while not (f[0] and (k == 1 or f[2])): a, b, c_ = b, c_, a; f = f[1:] + f[:1]
            p = mid(a, b)
            if k == 1: t2 += [(a, p, c_), (p, b, c_)]
            else: u = mid(c_, a); t2 += [(a, p, u), (p, b, c_), (p, c_, u)]
            z2 += [z] * (2 if k == 1 else 3)
        cut = {tuple(sorted((w[a], w[b]))) for a, b in e}; O0, Z0 = O[0], zo[0]; h = np.zeros(len(w), bool); h[np.unique([i for ab in e for i in ab] or [0])] = True; h = np.isin(w, w[h]); hit = h[O0].sum(1) >= 2; O[0], zo[0] = O0[~hit], Z0[~hit]; st = list(zip(O0[hit].tolist(), Z0[hit]))      # 입 안 쪽 이웃도 같은 자리에서 나눔 (틈이 없게)
        while st:
            (a, b, c_), z = st.pop(); ok = False
            for _ in range(3):
                if a < n and b < n and tuple(sorted((w[a], w[b]))) in cut: p = mid(a, b); st += [((a, p, c_), z), ((p, b, c_), z)]; ok = True; break
                a, b, c_ = b, c_, a
            if not ok: t2.append((a, b, c_)); z2.append(z)
        rec = np.concatenate([rec, np.array(new).reshape(-1, 21)]); q = np.r_[q, np.zeros(len(new))]; T = np.concatenate(O + [np.array(t2, int).reshape(-1, 3)]); Z = np.concatenate(zo + [np.array(z2, int)])
    j = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J['jaw'])).sum(1); q = field(rec[:, :3], j)[T].mean(1); sk = (Z != mz) & ~np.isin(Z, [k for k, e in sh.items() if len(e) > 3])
    for c, (_, k) in list(zip(C, lip))[::-1]: Z[sk & (q < c)] = k
    o = np.argsort(Z, kind='stable'); m['zones'] = np.bincount(Z, minlength=len(m['zones'])).tolist(); return rec, T[o]


def curl(V, yt):
    """곱슬 다발: u 다발 번호(이어진 값), d 물결 자리 — 다발마다 높이가 어긋나 덩어리로 뭉쳐 보이지 않게"""
    y, z = yt - V[:, 1], V[:, 2]; u = z / .0085 + .55 * np.sin(y / .034 * 2 * np.pi + z * 160); return u, y / .0135 * 2 * np.pi + 2.1 * np.sin(u * 2.4) + u * 1.9 + np.sign(V[:, 0]) * .6


def locks(V, V0, T, ear):
    """코카 귀: 물결지며 내려오는 털 다발 — 겉에 세로 골을 얕게 (사진)"""
    e = ear > 0; n = EL._vnormals(V, T); yt = V[e, 1].max(); t = ss(yt - V[:, 1], .008, .030); s = np.sign(V[:, 0])
    u, d = curl(V, yt); h = np.cos(u * 2 * np.pi); out = V.copy(); out[e] += (n * (.0019 * h * t)[:, None])[e]
    out[e, 2] += (.0022 * np.sin(d) * t)[e]; return out


def nose(m, V, N, w, h, d, out):
    """개 코 그물: 위가 넓은 둥근 사다리꼴, 양옆 콧방울, 파인 콧구멍, 가운데 홈 (앱은 몸 파일 noseMesh 가 있으면 공 대신 이 그물)"""
    c = np.array(m['nose'], float); U, S = 16, 44; P_, T_ = [], []
    for i in range(U + 1):
        r = i / U
        for j in range(S):
            t = 2 * np.pi * j / S; x, y = np.cos(t), np.sin(t); wd = 1 - .40 * ss(-y, -.10, 1.); X = w * wd * np.sign(x) * abs(x) ** .86 * r; Y = h * np.sign(y) * abs(y) ** .92 * (.92 if y > 0 else 1.) * r
            z = z0_ = d * max(0., 1 - r ** 2.7) ** .5; u, v = abs(X) / w, Y / h
            z += .13 * d * np.exp(-((u - .60) / .20) ** 2 - ((v + .12) / .34) ** 2)                      # 콧방울
            z -= .34 * d * np.exp(-((u - .40 - .10 * (v + .2)) / .13) ** 2 - ((v + .20) / .17) ** 2)     # 콧구멍 자리
            z -= .24 * d * np.exp(-((u - .66) / .12) ** 2 - ((v + .42) / .09) ** 2)                      # 옆 틈
            z -= .11 * d * np.exp(-(X / (.075 * w)) ** 2) * ss(.25 - v, 0, .3)                           # 가운데 홈
            z = z0_ + (z - z0_) * (1 - ss(r, .62, .97))
            P_.append((X, Y, z - .16 * d * ss(-v, .3, 1.) * r))
    for i in range(U):
        for j in range(S):
            a, b = i * S + j, i * S + (j + 1) % S; T_ += ([(a, a + S, b + S), (a, b + S, b)] if i else [(a, a + S, b + S)])
    X = c + np.array(P_) * mm; X[:, 2] += (out - d) * mm; n = EL._vnormals(X, np.array(T_)); r6 = lambda a, k: [round(float(q), k) for q in np.asarray(a).ravel()]; zc = c[2] + (out - .30 * d) * mm
    m['noseMesh'] = dict(p=r6(X, 6), n=r6(n, 4), t=[int(q) for q in np.ravel(T_)], holes=[r6((c[0] + s * .40 * w * mm, c[1] - .22 * h * mm, zc, .155 * w * mm, .135 * h * mm, .12 * d * mm), 6) for s in (1, -1)])
    m['noseS'] = [w * mm, h * mm, d * mm]


def weld(V, g):
    """같은 자리였던 점(무늬 경계에서 둘로 나뉜 점)은 옮긴 뒤에도 같은 자리로 — 그물에 틈이 없게"""
    n = np.bincount(g); return np.stack([np.bincount(g, V[:, k])[g] / n[g] for k in range(3)], 1)


def ground_order(m, rec, T):
    """점 차례만 바꿈: 앱(DogRig ground)과 pose_audit 는 몸을 바닥에 맞출 때 점을 (점 수 ÷ 400)개마다 하나씩만 봄 →
    그 차례에 몸통·머리 겉을 고르게 덮는 점이 오게 (점 수가 조금만 달라져도 배·턱이 바닥에 1cm 가까이 더 들어가거나 뜨던 것)"""
    n = len(rec); st = max(1, n // 400); slot = np.arange(0, n, st); nm = [j['n'] for j in m['joints']] + [e['n'] for e in (m.get('extra') or [])]
    bad = np.array([q[:2] in ('FL', 'FR', 'HL', 'HR') or q.startswith(('ear', 'tail', 'toe')) for q in nm]); dom = np.rint(rec[np.arange(n), 13 + rec[:, 17:21].argmax(1)]).astype(int); c = np.nonzero(~bad[dom] & (rec[:, 11] > 0))[0]
    _, u = np.unique(np.round(rec[c, :3], 6), axis=0, return_index=True); c = c[np.sort(u)]; P = rec[c, :3]; pick = [int(P[:, 1].argmin())]; d = np.linalg.norm(P - P[pick[0]], axis=1)
    while len(pick) < min(len(slot), len(c)): k = int(d.argmax()); pick.append(k); d = np.minimum(d, np.linalg.norm(P - P[k], axis=1))
    o = np.full(n, -1); o[slot[:len(pick)]] = c[pick]; rest = np.setdiff1d(np.arange(n), c[pick]); o[o < 0] = rest; inv = np.empty(n, int); inv[o] = np.arange(n); m['lids']['i'] = inv[np.array(m['lids']['i'])].tolist()
    return rec[o], inv[T]


def main(src=None, dst=None, eyek=None):
    path = os.path.join(famload.MODEL, LK + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('dogPhoto'): print(LK, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    if LK == 'cocker':                                                   # 귀 그물을 잘게 (물결이 보이게)
        q = PC.parts(rec[:, :3], T); w_ = (rec[:, 17:21] * np.isin(np.rint(rec[:, 13:17]), [J['earL'], J['earR']])).sum(1); es = np.isin(q, [q[np.argmax(w_ * (rec[:, 0] > 0))], q[np.argmax(w_ * (rec[:, 0] < 0))]]); Z = np.repeat(np.arange(len(m['zones'])), m['zones'])
        rec, T, m['zones'] = subdivide(rec, T, Z, es[T[:, 0]], None)
        c = rec[T, :3].mean(1); Z = np.repeat(np.arange(len(m['zones'])), m['zones']); bz = np.isin(Z, [m['mouthZone'], *[z[0] for z in m.get('zoneShade', []) if len(z) > 3]])      # 이마·콧등: 밝은 무늬가 부드럽게 번지게 잘게
        rec, T, m['zones'] = refine(rec, T, Z, (np.abs(c[:, 0]) < .022) & (c[:, 1] > .232) & (c[:, 1] < .275) & (c[:, 2] > .148) & ~bz & (np.linalg.norm(rec[T, :3] - rec[np.roll(T, 1, 1), :3], axis=2).max(1) > .0065))
        Z = np.repeat(np.arange(len(m['zones'])), m['zones']); w_, R_ = rim_edges(rec, T, Z == m['mouthZone']); z_ = np.zeros(w_.max() + 1); z_[w_] = np.where((rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J['jaw'])).sum(1) < .5, rec[:, 2], 0); R_ = {tuple(e) for e in R_[z_[R_].mean(1) > .180].tolist()}; q = np.sort(w_[np.stack([T, np.roll(T, -1, 1)], 2)], 2)
        sel = np.array([[tuple(e) in R_ for e in t] for t in q.tolist()]) & (np.linalg.norm(rec[T, :3] - rec[np.roll(T, -1, 1), :3], axis=2) > .0012); rec, T, m['zones'] = refine(rec, T, Z, sel.any(1)); nv, nt = len(rec), len(T)      # 입 선을 잘게
    V, N = rec[:, :3].copy(), rec[:, 3:6].copy(); V0 = V.copy(); grp = np.unique(np.round(V0 * 1e5).astype(int), axis=0, return_inverse=True)[1].ravel(); bi, bw = np.rint(rec[:, 13:17]).astype(int), rec[:, 17:21]; wt = lambda *n: (bw * np.isin(bi, [J[q] for q in n])).sum(1)
    m0 = dict(mouth=list(m['mouth'])); comp = PC.parts(V, T); ear = np.zeros(nv, int); ear[comp == comp[np.argmax(wt('earL'))]] = 1; ear[comp == comp[np.argmax(wt('earR'))]] = 2; body = ear == 0; assert body.sum() > nv * .8
    hw = wt('head', 'jaw'); k_ = eyek or P['eye']; f = face_map(m, k_); hn = ss(hw + .5 * wt('neck'), .1, .7) * body; i = hn > 0
    V[i] += (f(V[i]) - V[i]) * hn[i][:, None]
    s1 = m['lids']['spec']; s1['eye'] = f(np.array(m['eye']))[0].tolist(); s1['R'] *= k_; s1['yaw'] -= float(np.radians(P['yaw'])); V[body] = round_eye(V[body], m, P['alm']); s1['alm'] = list(P['alm']); s1['R'] /= k_
    q = body * hn * np.exp(-((V[:, 1] - f(np.array(m0['mouth']))[0][1]) / .007) ** 2) * ss(np.abs(V[:, 0]), .0045, .0105) * (1 - ss(np.abs(V[:, 0]), .014, .024)) * ss(V[:, 2], f(np.array(m0['mouth']))[0][2] - .030, f(np.array(m0['mouth']))[0][2] - .014); V[:, 1] += P['smile'] * q      # 입 끝이 처져 보이지 않게 살짝 위로
    # 입꼬리에 튀어나온 조각을 둘레와 고르게 (위·아래 입술 따로)
    from scipy.spatial import cKDTree
    jw = (bw * (bi == J['jaw'])).sum(1) > .5; mo = f(np.array(m['mouth']))[0]
    # 아래턱 가장자리를 매끈하게 (벌린 입에서 조각처럼 보이던 것)
    g_, ed = grp, np.unique(np.sort(grp[np.r_[T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]]], 1), axis=0); ng = grp.max() + 1; Vg = np.stack([np.bincount(g_, V[:, k]) / np.bincount(g_) for k in range(3)], 1); jg = np.bincount(g_, jw * 1.) / np.bincount(g_) > .5
    wj_ = jg * ss(Vg[:, 2], mo[2] - .034, mo[2] - .020) * (1 - ss(np.abs(Vg[:, 1] - mo[1]), .010, .018)); ed = ed[jg[ed].all(1)]
    for it in range(12):
        su = np.stack([np.bincount(np.r_[ed[:, 0], ed[:, 1]], np.r_[Vg[ed[:, 1], k], Vg[ed[:, 0], k]], ng) for k in range(3)], 1); de = np.bincount(ed.ravel(), minlength=ng); Vg = Vg + ((su / np.maximum(de, 1)[:, None] - Vg) * ((de > 0) * wj_ * (.55 if it % 2 == 0 else -.50))[:, None])
    zt = np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']; al_ = lambda q: {tuple(e) for e in np.sort(grp[np.r_[T[q][:, [0, 1]], T[q][:, [1, 2]], T[q][:, [2, 0]]]], 1).tolist()}; rim = np.array([e for e in al_(zt) & al_(~zt) if jg[list(e)].all()]).reshape(-1, 2)      # 살과 입 안이 만나는 선
    for it in range(36 if LK == 'cocker' else 12):
        su = np.stack([np.bincount(np.r_[rim[:, 0], rim[:, 1]], np.r_[Vg[rim[:, 1], k], Vg[rim[:, 0], k]], ng) for k in range(3)], 1); de = np.bincount(rim.ravel(), minlength=ng); Vg = Vg + ((su / np.maximum(de, 1)[:, None] - Vg) * ((de > 1) * .5)[:, None]); wj_[de > 1] = np.maximum(wj_[de > 1], .01)
    up_ = np.array([e for e in al_(zt) & al_(~zt) if not jg[list(e)].any() and Vg[list(e), 2].min() > mo[2] - .028]).reshape(-1, 2); de = np.bincount(up_.ravel(), minlength=ng)      # 윗입술 선: 꺾은선이 아니라 둥근 w
    for it in range(40):
        su = np.stack([np.bincount(np.r_[up_[:, 0], up_[:, 1]], np.r_[Vg[up_[:, 1], k], Vg[up_[:, 0], k]], ng) for k in range(3)], 1); Vg = Vg + ((su / np.maximum(de, 1)[:, None] - Vg) * ((de > 1) * ss(Vg[:, 2], mo[2] - .002, mo[2] + .006) * (.5 if it % 2 == 0 else -.52))[:, None]); wj_[de > 1] = np.maximum(wj_[de > 1], .01)
    V = np.where((wj_[g_] > 0)[:, None], Vg[g_], V)
    for _ in range(3):
        for u in (jw, ~jw):
            q = np.nonzero(body & u & (np.abs(V[:, 1] - mo[1]) < .012) & (V[:, 2] > mo[2] - .030) & (V[:, 2] < mo[2] + .004) & (np.abs(V[:, 0]) > .005))[0]
            for sg in (1, -1):
                i = q[np.sign(V[q, 0]) == sg]; X = V[i]; c = np.array([sg * .0105, mo[1], mo[2] - .0115]); w = (1 - ss(np.linalg.norm(X - c, axis=1), .003, .008))[:, None]; V[i] = X + (X[cKDTree(X).query(X, 9)[1]].mean(1) - X) * w * .6
    # 입꼬리: 접혀 뒤집힌 작은 삼각형을 이웃과 고르게 펴 줌 (벌린 입에서 꼬리에 점처럼 뚫려 보이던 것)
    Vg = np.stack([np.bincount(g_, V[:, k]) / np.bincount(g_) for k in range(3)], 1); E_ = np.array(sorted(al_(~zt))); wjg = np.bincount(g_, (bw * (bi == J['jaw'])).sum(1)) / np.bincount(g_); rv = np.unique(np.array(sorted(al_(zt) & al_(~zt)))); rv = rv[Vg[rv, 2] > mo[2] - .024]; rv = rv[np.abs(Vg[rv, 0]) > .6 * np.abs(Vg[rv, 0]).max()]
    co_ = rv[(wjg[rv] > .2) & (wjg[rv] < .8)] if LK == 'dog' else rv[:0]; de = np.bincount(E_.ravel(), minlength=ng)
    if len(co_):
        cr = np.abs(Vg[co_]).mean(0); dc = np.linalg.norm(Vg * np.stack([np.sign(Vg[:, 0]), 1 + 0 * Vg[:, 0], 1 + 0 * Vg[:, 0]], 1) - cr, axis=1); wc = 1 - ss(dc, .003, .008)
        for _ in range(25): su = np.stack([np.bincount(np.r_[E_[:, 0], E_[:, 1]], np.r_[Vg[E_[:, 1], k], Vg[E_[:, 0], k]], ng) for k in range(3)], 1); Vg = Vg + (su / np.maximum(de, 1)[:, None] - Vg) * (.5 * wc * (de > 0))[:, None]
        V = np.where((wc[g_] > 0)[:, None], Vg[g_], V)
    li = np.array(m['lids']['i']); p1 = f(np.array(m['lids']['p1']).reshape(-1, 3)); e0 = np.array(m['eye'])
    # 입·코 자리와 크기
    def jac(q, h=2e-3): return np.array([(f(np.array(q) + np.eye(3)[a] * h)[0, a] - f(np.array(q) - np.eye(3)[a] * h)[0, a]) / (2 * h) for a in range(3)])
    for a in ('mouth', 'mouthLow', 'tongue'): g = jac(m[a]); m[a + 'S'] = [float(x) for x in np.array(m[a + 'S']) * np.minimum(g, 1.05)]; m[a] = f(m[a])[0].tolist()
    if LK == 'dog': m['mouth'][1] -= .0029      # 입 끝을 올리고 주둥이를 줄인 만큼 입술이 만나는 자리를 다시 (문 줄이 아래턱에도 닿게 — hold_check)
    m['nose'] = f(m['nose'])[0].tolist(); m['eye'] = f(e0)[0].tolist()
    for s, c in ((1, 1), (-1, 2)): q = ear == c; V[q] = ear_map(s)(V[q])
    # 발: 조금 작게 (털에 묻히게)
    j = {q: RG.REST0[J[q]] for q in ('FL2', 'FR2', 'HL2', 'HR2')}
    for q, r in j.items():
        w = (bw * (bi == J[q])).sum(1) * (1 - ss(V0[:, 1], .024, .040)); c = np.array([r[0], 0, r[2] + (.010 if q[0] == 'F' else .008)]); V[:, [0, 2]] -= (V - c)[:, [0, 2]] * (.13 * w)[:, None]
    if LK == 'cocker': V = locks(V, V0, T, ear)
    if LK == 'cocker' and RG.COCKER_TAIL: V = tail_map(V, rec)
    nose(m, V, N, *P['nose'])
    # 몸 (dogrig BODY_WARP)
    W = RG.warp_p(V); q = ear > 0; W[q] = RG.warp_p(V[q], rigid_head=True); p1 = RG.warp_p(p1); V = W; nq = np.array(m['nose']); m = RG.warp_meta(m); dn = np.array(m['nose']) - nq; q = m['noseMesh']; q['p'] = [round(float(x), 6) for x in (np.array(q['p']).reshape(-1, 3) + dn).ravel()]; q['holes'] = [[round(float(x), 6) for x in np.r_[np.array(o[:3]) + dn, o[3:]]] for o in q['holes']]
    if LK == 'dog':
        hy = RG.REST[J['head']]; q = body * (1 - hn) * ss(V[:, 2], .055, .085) * ss(V[:, 1], .125, .165) * (1 - ss(V[:, 1], hy[1] + .000, hy[1] + .025)); V[:, 0] *= 1 - .16 * q
    if LK == 'dog':      # 꼬리·귀 아래는 살을 조금 불림 (털을 짧게 한 만큼)
        nn = EL._vnormals(V, T); q = np.maximum(ss(-V0[:, 2], .138, .150) * ss(V0[:, 1], .182, .196), ss(V0[:, 1], .228, .24) * (V0[:, 2] < -.05)); e_ = ear > 0; V = V + nn * (q * .006 + e_ * .0030 * ss(V[e_, 1].max() - V[:, 1], .005, .03))[:, None]
    V = weld(V, grp)
    # 법선
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); N += n1 - n0; big = np.linalg.norm(n1 - n0, axis=1) > .5; N[big] = n1[big]; N /= np.linalg.norm(N, axis=1, keepdims=True) + 1e-12
    if LK == 'cocker':
        e_ = ear > 0; from scipy.spatial import cKDTree; ii = cKDTree(V[e_]).query(V[e_], 10)[1]; q = N[e_][ii].mean(1); q = .5 * N[e_] + .5 * q / np.linalg.norm(q, axis=1, keepdims=True); N[e_] = q / np.linalg.norm(q, axis=1, keepdims=True)
    # 눈꺼풀
    L = m['lids']; sp = L['spec']; sp['dozeArc'] = DOZE and [*DOZE, round(float(sp['R'] * k_ * sp['es'][0]), 6)]; sp['eye'] = [round(float(x), 6) for x in m['eye']]; sp['R'] *= k_; m['eyeR'] *= k_; sd = np.array(L['s']); c = np.array(m['eye']); b0 = EL._vnormals(V, T)[li]; out = []
    for t in (.5, 1.):
        X = V.copy(); X[li] = EL.lid_arc(V[li], p1, sd, c, t, sp['dozeArc']); nk = N[li] + (EL._vnormals(X, T)[li] - b0); out.append(nk / np.linalg.norm(nk, axis=1, keepdims=True))
    r6 = lambda a, d=6: [round(float(x), d) for x in np.asarray(a).ravel()]; L['p1'] = r6(p1); L['nm'] = r6(out[0], 4); L['n1'] = r6(out[1], 4)
    rec[:, :3], rec[:, 3:6] = V, N
    # 입바닥·혀 덩어리를 좁아진 턱 살 안에 다시 맞춤 · 입꼬리 뒤 살의 꺾인 법선은 둘레처럼 매끈하게
    import face_shape as FS; Zq = np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']; wj = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J['jaw'])).sum(1); FS.bag_fit(m, V, N, T, wj, Zq)
    ins = np.zeros(len(V), bool); ins[T[Zq]] = True; ins[T[~Zq]] = False; q = ins & (V[:, 2] < m['mouth'][2] - .010); V[q, 0] *= .86; V = weld(V, grp); rec[:, :3] = V      # 입 안 벽이 볼 밖으로 비치지 않게
    from scipy.spatial import cKDTree
    pk = np.zeros(len(V), bool); pk[T[Zq]] = True; nose_ = np.array(m['nose']); ax = np.abs(V[:, 0]); reg = body & ~pk & (ax > .010) & (np.abs(V[:, 1] - m['mouth'][1]) < .014) & (V[:, 2] > nose_[2] - .062) & (V[:, 2] < nose_[2] - .012); far_ = body & ~pk
    ii = cKDTree(V[far_]).query(V[reg], 40)[1]; q = N[far_][ii].mean(1); o = V[reg] - np.c_[np.zeros(reg.sum()), np.full(reg.sum(), m['mouth'][1] + .006), V[reg, 2] - .004]; q = q + .6 * o / np.linalg.norm(o, axis=1, keepdims=True); k_n = .75 if LK == 'dog' else .9; N[reg] = (1 - k_n) * N[reg] + k_n * q / np.linalg.norm(q, axis=1, keepdims=True); N[reg] /= np.linalg.norm(N[reg], axis=1, keepdims=True); rec[:, 3:6] = N
    if LK == 'cocker':      # 입꼬리 밑으로 접힌 살의 어두운 법선 (떨어진 점처럼 보이던 것)
        s_ = np.sign(V[:, 0]); d_ = np.linalg.norm((V - np.stack([s_ * .0112, 0 * s_ + m['mouth'][1] - .0005, 0 * s_ + nose_[2] - .0175], 1)) * [1, 1, .6], axis=1); w_ = .80 * (1 - ss(d_, .0045, .0075)) * body * ~pk * (wj < .5); q = np.stack([s_ * .85, 0 * s_ + .05, 0 * s_ + .52], 1); N = N * (1 - w_)[:, None] + q * w_[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, 3:6] = N
    try:
        import dog_coat as DC; n_ = len(rec); rec, T = lips(m, rec, T, np.repeat(np.arange(len(m['zones'])), m['zones'])); ear = np.r_[ear, np.zeros(len(rec) - n_, int)]; V0 = np.r_[V0, rec[n_:, :3]]; rec, T = DC.coat(LK, m, rec, T, ear, V0)
    except ImportError: print('털은 아직')
    # 눈: 까만 눈동자 + 갈색 홍채 + 짙은 테 (0.14.97 앱 눈 코드), 눈꺼풀 틈의 가운데를 봄
    import face_parts as FP; sp = dict(m['lids']['spec'], eye=np.array(m['eye']), es=np.array(m['lids']['spec']['es'])); a = np.linspace(0, 2 * np.pi, 121)[:-1]; r = EL.rim_r(sp['alm'], a)
    q = EL._from_eye(np.stack([r * np.cos(a), r * np.sin(a), np.sqrt(np.clip(1 - r * r, 0, None))], 1), sp, 1) - sp['eye']; q = np.array([q[:, 0].max() + q[:, 0].min(), q[:, 1].max() + q[:, 1].min()]) / 2 / (sp['R'] * sp['es'][0]); m['eyeGaze'] = [round(float(np.arcsin(v)), 5) for v in q] + [0.]
    FP.iris(m, [0, .34, .40, .58, .72, .80, .92, 1.], [(.012, .010, .010), (.014, .011, .010), *P['iris'], (.04, .026, .020), (.10, .075, .065), (.26, .22, .20)])
    rec, T = ground_order(m, rec, T)
    m['dogPhoto'] = 1; m['nv'], m['nt'] = len(rec), len(T); js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes())
    print(LK, '점', len(rec), '삼각형', len(T), '눈 %.1fmm' % (m['eyeR'] * 2e3), '눈 사이 %.1f' % (m['eye'][0] * 2e3), '코', np.round(np.array(m['nose']) / mm, 1), '눈', np.round(np.array(m['eye']) / mm, 1))


if __name__ == '__main__':
    g = lambda k, d=None: sys.argv[sys.argv.index(k) + 1] if k in sys.argv else d
    main(g('--src'), g('--dst'), float(g('--eye')) if g('--eye') else None)
