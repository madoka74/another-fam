#!/usr/bin/env python3
"""고양이 입을 실제처럼 크게 벌어지게 (0.15.0, 형선님 1/1 12:54 '입 크게 벌릴때 보면 입을 너무 작게', 15:41 '정면에서 보이는 산 모양보다는 더 크게 벌어지는 거야 … 아래턱도 그만큼 더 큰거야').
전: 입은 산 모양 선이 보이는 데(가운데에서 8mm)까지만 갈라져 있었고 턱 관절도 입술 바로 뒤(2cm)라, 크게 벌려도 작은 구멍이었음.
고침: 1. 입 선을 볼 털 밑으로 눈 아래까지 더 가름 (다물면 털에 덮여 안 보임) 2. 턱 관절을 귀 쪽으로 물림 3. 아래턱 무게를 새 입 선 전체로 고르게 다시 나눔 4. 입 안을 새로 (짙은 입천장·볼 안쪽·목구멍, 송곳니) 5. 아래턱을 넓고 앞으로.
사진에서 잰 값 (눈 사이 = 1): 벌린 입 폭 1.03, 높이 1.06, 송곳니 사이 .64, 혀 폭 .50.
쓰기: python3 tools/cat_mouth.py siamese bengal   (얼굴·입 선을 다 고친 몸 파일에 마지막으로 한 번. 이미 한 파일은 그대로)"""
import os, sys, json, struct, importlib
from collections import defaultdict
import numpy as np
import scipy.sparse as sp, scipy.sparse.linalg as sla
from scipy.sparse.csgraph import connected_components
from scipy.ndimage import gaussian_filter1d
from scipy.spatial import cKDTree
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload, eyelids as EL
ss = EL.ss
CFG = dict(siamese=dict(xc=10.9, xo=9.7, yc=204.2, fang=(5.3, 151.9), chin=3.8, wide=.4, tongue=(4.9, 1.8, 13.4)))
CFG['bengal'] = CFG['siamese']
TAPER = .30
FLESH = (2.3, 1.0, 1.6, .8)          # 입가 살 mm: 아래쪽 앞으로 · 위쪽 앞으로 · 옆으로 · 테를 안으로
JSM = 14          # 아래턱 살 고르기 번 수
KC = .36          # 입꼬리 무게: 입 높이의 위에서 이만큼 되는 곳이 가장 넓고 아래는 혓바닥처럼 길게 좁아짐 (형선님 1/2 01:42)
LIP, WALL, DEEP, IVORY, PALATE = (.27, .13, .115), (.36, .135, .135), (.25, .075, .080), (.93, .88, .76), (.52, .26, .26)


def load(p):
    raw = open(p, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    return raw[:4], m, np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float), np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int), np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(nv, 2).astype(float)


def keys(V): return np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel()


def loops(K):
    """열린 가장자리 고리들 (몸 점 번호)"""
    E = set((t[i], t[(i + 1) % 3]) for t in K.tolist() for i in range(3)); nx = defaultdict(list)
    for a, b in E:
        if (b, a) not in E: nx[b].append(a)
    out = []
    while any(nx.values()):
        s = next(k for k in nx if nx[k]); l = [s]
        while nx[l[-1]]: l.append(nx[l[-1]].pop())
        out.append(l[:-1] if l[0] == l[-1] else l)
    return out


def harmonic(n, K, fixed, val):
    """그물 위 고른 채움 (이웃 평균)"""
    i = np.r_[K[:, 0], K[:, 1], K[:, 2]]; j = np.r_[K[:, 1], K[:, 2], K[:, 0]]; A = sp.coo_matrix((np.ones(len(i)), (i, j)), (n, n)).tocsr(); A = ((A + A.T) > 0).astype(float); L = sp.diags(np.asarray(A.sum(1)).ravel() + 1e-9) - A
    f = np.asarray(fixed, bool); u = ~f; x = np.array(val, float)
    if u.any(): x[u] = sla.splu(L[u][:, u].tocsc()).solve(-(L[u][:, f] @ x[f]))
    return x


def refine(R, U, T, Z, inside, L):
    """inside(점) 안의 L mm 보다 긴 변을 반으로 (양쪽 세모가 같은 자리에서 나뉨 — 그물에 틈이 안 생김)"""
    inb = inside(R[:, :3]); mid = {}; ad, au, out, oz = [], [], [], []
    def cut(a, b):
        if not (inb[a] and inb[b]) or np.linalg.norm(R[a, :3] - R[b, :3]) <= L: return None
        e = (a, b) if a < b else (b, a)
        if e not in mid: q = R[a if tuple(np.round(R[a, :3], 3)) < tuple(np.round(R[b, :3], 3)) else b].copy(); q[:13] = (R[a, :13] + R[b, :13]) / 2; q[3:6] /= np.linalg.norm(q[3:6]) + 1e-12; mid[e] = len(R) + len(ad); ad.append(q); au.append((U[a] + U[b]) / 2)
        return mid[e]
    for t, z in zip(T, Z):
        c = [cut(t[i], t[(i + 1) % 3]) for i in range(3)]; k = [i for i in range(3) if c[i] is not None]
        if not k: q = [t]
        elif len(k) == 1: i = k[0]; a, b, d = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; q = [(a, c[i], d), (c[i], b, d)]
        elif len(k) == 2:
            i = next(i for i in range(3) if c[i] is not None and c[(i + 1) % 3] is not None); a, b, d = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; m1, m2 = c[i], c[(i + 1) % 3]; q = [(m1, b, m2), (a, m1, m2), (a, m2, d)]
        else: q = [(t[0], c[0], c[2]), (c[0], t[1], c[1]), (c[2], c[1], t[2]), (c[0], c[1], c[2])]
        out += q; oz += [z] * len(q)
    return (np.r_[R, ad] if ad else R), (np.r_[U, au] if au else U), np.array(out), np.array(oz)


NECK = (.08, .06)          # 목 옆 폭 · 앞뒤 두께를 줄이는 몫 (형선님 1/2 02:54 '은비, 스타 목을 약간만 더 가늘게')


def neck_slim(m, V):
    """목 가운데에서만 조금 가늘게, 머리와 어깨 쪽으로 가며 그대로 (V: mm, 제자리에서 고침)"""
    J_ = {j['n']: np.array(j['r']) * 1e3 for j in m['joints']}; a = J_['neck']; u = J_['head'] - a; u /= np.linalg.norm(u); f = np.cross([1., 0, 0], u); d = V - a; s = d @ u; y = d @ f
    w = ss(s, -30, 0) * (1 - ss(s, 24, 46)) * (np.abs(V[:, 0]) < 60) * (np.abs(y - 2) < 60); V[:, 0] *= 1 - NECK[0] * w; V -= np.outer(NECK[1] * w * (y - 2), f)


def run(look):
    path = os.path.join(famload.MODEL, look + '.bin'); mg, m, R, T, U = load(path)
    if m.get('mouthBag'): print(look, '이미 고침'); return
    famload.setenv(look); import dogrig; importlib.reload(dogrig); J = dogrig.IDX['jaw']; c_ = CFG[look]; mm = .001; V = R[:, :3]; V *= 1e3; neck_slim(m, V)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); MZ = m['mouthZone']
    wj = lambda: (R[:, 17:21] * (np.rint(R[:, 13:17]) == J)).sum(1)
    # 1 옛 입 안 걷어 내기
    key = keys(V * mm); K = key[T]; cen = V[T].mean(1); near = (np.abs(cen[:, 0]) < 22) & (cen[:, 1] > 180) & (cen[:, 1] < 216) & (cen[:, 2] > 115)
    dark = (np.abs(U[T] - np.array(m['lipSpot'])).max((1, 2)) < 1e-4) & near; rm = (Z == MZ) | dark; r = np.nonzero(rm)[0]
    ee = defaultdict(list)
    for a in r:
        for i in range(3): ee[tuple(sorted((K[a, i], K[a, (i + 1) % 3])))].append(a)
    pr = [(q[0], x) for q in ee.values() for x in q[1:]]; lab = connected_components(sp.coo_matrix((np.ones(len(pr)), np.array(pr).T), (len(T),) * 2), directed=False)[1]; big = np.bincount(lab[r]).argmax(); keep = ~(rm & (lab == big))
    K2 = K[keep]; lab = connected_components(sp.coo_matrix((np.ones(2 * len(K2)), (np.r_[K2[:, 0], K2[:, 1]], np.r_[K2[:, 1], K2[:, 2]])), (key.max() + 1,) * 2), directed=False)[1]; cnt = np.bincount(lab[K2[:, 0]]); keep[keep] = cnt[lab[K2[:, 0]]] > 100
    T, Z = T[keep], Z[keep]; dv0 = np.unique(T[(np.abs(U[T] - np.array(m['lipSpot'])).max((1, 2)) < 1e-4) & (np.abs(V[T][:, :, 2].mean(1) - 155) < 20)])          # 겉에 남은 옛 입 안 빛 조각 (왼쪽 입꼬리 밑의 검은 점) → 곁의 털빛
    if len(dv0): 
        ok0 = np.setdiff1d(np.unique(T), dv0); k0 = cKDTree(V[ok0]); t0 = T[np.isin(T, dv0).all(1)]; g0 = connected_components(sp.coo_matrix((np.ones(2 * len(t0)), (np.r_[t0[:, 0], t0[:, 1]], np.r_[t0[:, 1], t0[:, 2]])), (len(R),) * 2), directed=False)[1][dv0]
        for g in np.unique(g0): d0 = dv0[g0 == g]; q0 = ok0[k0.query(V[d0].mean(0) + [np.sign(V[d0, 0].mean()) * .5, -2.5, 0])[1]]; U[d0] = U[q0]; R[d0, 6:8] = R[q0, 6:8]; print('  남은 짙은 조각', V[d0].mean(0).round(1), len(d0))          # 조각마다 한 빛깔 (그림 조각을 가로지르면 엉뚱한 무늬가 비침)
    lp = max(loops(key[T]), key=len); P = np.zeros((key.max() + 1, 3)); P[key] = V; print(look, '옛 입 가장자리', len(lp), '점, 폭', P[lp][:, 0].min().round(1), P[lp][:, 0].max().round(1))
    # 2 더 가르기: 옛 입꼬리에서 볼 쪽으로
    lpx = np.array(lp)[np.isin(lp, lp)]; ends = {s: lpx[np.argmax(s * P[lpx, 0])] for s in (1, -1)}; rows = [R]; UU = [U]; n = len(R); xc, yc, xo = c_['xc'], c_['yc'], c_['xo']; lowdup = []
    for s in (1, -1):
        A = P[ends[s]]; h = lambda x: A[1] + (yc - A[1]) * ss(x, s * A[0], xc)
        R = np.concatenate(rows); U = np.concatenate(UU); rows, UU = [R], [U]; key = keys(R[:, :3] * mm); K = key[T]; P = np.zeros((key.max() + 1, 3)); P[key] = R[:, :3]; f = P[:, 1] - h(s * P[:, 0]); ek = key[np.argmin(np.linalg.norm(R[:, :3] - A, axis=1))]
        reg = (s * P[:, 0] > s * A[0] - 4) & (s * P[:, 0] < xc + 3) & (P[:, 2] > 138); sn = reg & (s * P[:, 0] > s * A[0] + .3) & (np.abs(f) < .22) & (s * P[:, 0] < xc); P[sn, 1] -= f[sn]; f[sn] = 0; f[ek] = 0; R[:, :3] = P[key]
        sp_ = {}; new = []; nu = []; out = []; oz = []; n = len(R)
        def cut(a, b):
            ka, kb = key[a], key[b]
            if not (reg[ka] and reg[kb]) or f[ka] * f[kb] >= 0: return None
            t = f[ka] / (f[ka] - f[kb]); x = s * (P[ka, 0] + t * (P[kb, 0] - P[ka, 0]))
            if not s * A[0] < x < xc: return None
            e = (a, b) if (ka, a) < (kb, b) else (b, a)
            if e not in sp_: t_ = t if e == (a, b) else 1 - t; sp_[e] = n + len(new); new.append(R[e[0]] * (1 - t_) + R[e[1]] * t_); new[-1][13:21] = R[e[0] if t_ < .5 else e[1], 13:21]; new[-1][1] = h(s * new[-1][0]); nu.append(U[e[0]] * (1 - t_) + U[e[1]] * t_)
            return sp_[e]
        for t, z in zip(T, Z):
            c = [cut(t[i], t[(i + 1) % 3]) for i in range(3)]; k = [i for i in range(3) if c[i] is not None]
            if not k: out.append(t); oz.append(z); continue
            if len(k) == 1: i = k[0]; a, b, d = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; q = [(a, c[i], d), (c[i], b, d)]
            else:
                i = next(i for i in range(3) if c[i] is not None and c[(i - 1) % 3] is not None); a, b, d = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; e, g = c[i], c[(i - 1) % 3]; q = [(a, e, g), (e, b, d), (e, d, g)]
            out += q; oz += [z] * len(q)
        T, Z = np.array(out), np.array(oz); R = np.r_[R, np.array(new)] if new else R; U = np.r_[U, np.array(nu)] if nu else U
        # 선 위 점을 아래쪽 세모에게는 따로
        key = keys(R[:, :3] * mm); P = np.zeros((key.max() + 1, 3)); P[key] = R[:, :3]; f = P[:, 1] - h(s * P[:, 0]); on = (np.abs(f) < 1e-3) & (s * P[:, 0] > s * A[0] - 1e-3) & (s * P[:, 0] < xc) & (P[:, 2] > 138)
        K = key[T]; path_ = [key[np.argmin(np.linalg.norm(R[:, :3] - A, axis=1))]]; adj = defaultdict(set)
        for t in K:
            for i in range(3):
                a, b = t[i], t[(i + 1) % 3]
                if on[a] and on[b]: adj[a].add(b); adj[b].add(a)
        pg = lambda q: s * P[q, 0] - P[q, 2]
        while True:
            c = [q for q in adj[path_[-1]] if q not in path_ and pg(q) > pg(path_[-1])]
            if not c: break
            path_.append(min(c, key=pg))
        if os.environ.get('DBG'): print('split',len(new),'on',[(P[q].round(1).tolist()) for q in np.nonzero(on)[0]],'adj',len(adj)); print([ (P[q].round(1).tolist(),round(f[q],2)) for t in K if path_[0] in t for q in t])
        print('  가른 길', s, len(path_), P[path_[0]].round(1), '→', P[path_[-1]].round(1)); dupk = set(path_[:-1]); low = np.zeros(len(T), bool); pk = np.array(path_)
        # 아래쪽: 길의 점을 가진 세모 가운데 무게중심이 선 아래
        cf = P[K][:, :, 1].mean(1) - h(s * P[K][:, :, 0].mean(1)); mp = {}
        add = []; au = []; T = T.copy()
        p0, p1 = path_[0], path_[1]; fan = np.nonzero((K == p0).any(1))[0].tolist(); seed = [q for q in fan if p1 in K[q] and cf[q] < 0]; stay = set(seed); go = list(seed)          # 옛 입꼬리 점: 가른 길 아래쪽 부채만
        while go:
            q = go.pop()
            for q2 in fan:
                if q2 not in stay and len((set(K[q]) & set(K[q2])) - {p0, p1}) > 0: stay.add(q2); go.append(q2)
        for q in np.nonzero(np.isin(K, list(dupk)).any(1))[0]:
            for i in range(3):
                if K[q, i] in dupk and (q in stay if K[q, i] == p0 else cf[q] < 0):
                    a = T[q, i]
                    if a not in mp: mp[a] = len(R) + len(add); x = R[a].copy(); x[1] -= .012; add.append(x); au.append(U[a])          # 아주 조금 아래 (다른 점으로 세도록)
                    T[q, i] = mp[a]
        R = np.r_[R, np.array(add)]; U = np.r_[U, np.array(au)]; rows, UU = [R], [U]
    # 입술 가장자리를 잘게 (벌린 입 테두리가 각지지 않게): 긴 변의 가운데에 점을 넣고 그 바깥 세모를 둘로
    for _ in range(6):
        key = keys(R[:, :3] * mm); K = key[T]; lp = max(loops(K), key=len); P = np.zeros((key.max() + 1, 3)); P[key] = R[:, :3]; E_ = {(lp[(i + 1) % len(lp)], lp[i]) for i in range(len(lp))}; E_ |= {(b, a) for a, b in E_}; T = T.copy(); ad, au, at_, az_ = [], [], [], []
        for q in range(len(T)):
            for i in range(3):
                a, b, c = T[q, i], T[q, (i + 1) % 3], T[q, (i + 2) % 3]
                if (key[a], key[b]) in E_ and np.linalg.norm(P[key[a]] - P[key[b]]) > .16 + .74 * (1 - ss(.5 * abs(P[key[a], 0] + P[key[b], 0]), .62 * xc, .90 * xc)):
                    r_ = R[a].copy(); r_[:13] = (R[a, :13] + R[b, :13]) / 2; n_ = len(R) + len(ad); ad.append(r_); au.append((U[a] + U[b]) / 2); T[q] = [a, n_, c]; at_.append([n_, b, c]); az_.append(Z[q]); break
        if not ad: break
        R = np.r_[R, ad]; U = np.r_[U, au]; T = np.r_[T, at_]; Z = np.r_[Z, az_]
    for _ in range(3): R, U, T, Z = refine(R, U, T, Z, lambda q: (np.abs(q[:, 0]) < 9) & (q[:, 1] > 200) & (q[:, 1] < 209) & (q[:, 2] > 152), .9)          # 앞에서 보이는 윗입술 아랫단을 잘게
    for _ in range(2): R, U, T, Z = refine(R, U, T, Z, lambda q: (np.abs(q[:, 0]) > 4) & (np.abs(q[:, 0]) < 15) & (q[:, 1] > 195) & (q[:, 1] < 211) & (q[:, 2] > 136), 1.9)          # 입가 살 (비스듬히 볼 때 입술 테가 둥글게 말려 보이도록)
    V = R[:, :3]; key = keys(V * mm); K = key[T]; nk = key.max() + 1; P = np.zeros((nk, 3)); P[key] = V; lp = max(loops(K), key=len); Lp = P[lp]; print('  새 가장자리', len(lp), '폭', Lp[:, 0].min().round(1), Lp[:, 0].max().round(1))
    iR, iL = int(Lp[:, 0].argmax()), int(Lp[:, 0].argmin()); lp = lp[iL:] + lp[:iL]; iR = (iR - iL) % len(lp); A_, B_ = lp[:iR + 1], lp[iR:] + lp[:1]; B_ = B_[::-1]           # 둘 다 왼(-x)→오른
    W = np.zeros(nk); W[key] = wj(); up, lo = (A_, B_) if W[A_][np.abs(P[A_][:, 0]) < 7].mean() < W[B_][np.abs(P[B_][:, 0]) < 7].mean() else (B_, A_)            # 옛 무게로 (다문 입은 서로 겹쳐 높이로는 못 가림)
    if os.environ.get('DBG'):
        print('고리', [len(q) for q in loops(K)])
        for n_, c in (('up', up), ('lo', lo)): print(n_, ' '.join('%.1f/%.1f/%.1f' % tuple(P[q]) for q in c))
    # 3 입술 선 고르게: 위·아래가 같은 부드러운 선
    def smooth(c):
        Q = P[c].copy(); d = np.r_[0, np.cumsum(np.linalg.norm(np.diff(Q, axis=0), axis=1))]; g = np.linspace(0, d[-1], 241); F = np.stack([np.interp(g, d, Q[:, i]) for i in range(3)], 1); F2 = gaussian_filter1d(F, 7, axis=0, mode='nearest'); F2[0], F2[-1] = F[0], F[-1]; F2[:, 0] = np.maximum.accumulate(F2[:, 0]); return d, g, F2
    du, gu, Fu = smooth(up); dl, gl, Fl = smooth(lo); xs = np.linspace(0, xc, 80); sy = lambda F, i: .5 * (np.interp(xs, F[:, 0], F[:, i]) + np.interp(xs, -F[::-1, 0], F[::-1, i])); cy = sy(Fu, 1); cz = sy(Fu, 2); pk = np.exp(-(xs / 1.9) ** 2) * .6; cy = gaussian_filter1d(cy, 4, mode='nearest') + pk; cz = gaussian_filter1d(cz, 5.4, mode='nearest')
    cyx = lambda i: np.interp(i * 14.8 / 79, xs, cy); czl = gaussian_filter1d(cz, 19, mode='nearest'); czl = np.minimum.accumulate(np.minimum(czl, np.interp(4.5, xs, cz) + .5)); czl = czl + (cz - czl) * ss(xs, 6.5, xo)          # 아랫입술 앞선은 고르게 (가운데가 뾰족하면 벌렸을 때 V 로 꺾임)
    CE = .5 * (P[up[-1]] + P[up[0]] * [-1, 1, 1]); CE[0] = max(CE[0], xc - .7); D = np.zeros((nk, 3)); fx = np.zeros(nk, bool)
    for c, d, g, F, lowr in ((up, du, gu, Fu, 0), (lo, dl, gl, Fl, 1)):
        x = np.interp(d, g, F[:, 0]); x = x + (np.sign(x) * np.abs(x) * (np.linspace(-1, 1, len(x)) * 0)); ax = np.abs(x); e = 1 - (np.clip(ax / xo, 0, 1)) ** 4
        t = np.stack([x, np.interp(ax, xs, cy) + (0 if not lowr else 1.0 * e), np.interp(ax, xs, czl if lowr else cz) - ((.60 * (1 - ss(ax, 8.9, xo)) + .25 * np.clip(ax / 9, 0, 1) ** 2 * (1 - ss(ax, 7, xo))) if lowr else 0)], 1); t[0], t[-1] = CE * [-1, 1, 1], CE; D[c] = t - P[c]; fx[c] = True
    dist = np.linalg.norm(P[:, None] - Lp[None], axis=2).min(1) if nk < 30000 else None; fx |= dist > 7.5
    D = np.stack([harmonic(nk, K, fx, D[:, i]) for i in range(3)], 1); P = P + D
    # 무게
    val = np.zeros(nk); fx = (P[:, 1] > 214) | (P[:, 2] < 112) | (np.abs(P[:, 0]) > 24) | (P[:, 1] < 176); wl = lambda c, a, b, p_, q_: a + (b - a) * (1 - (1 - np.clip(np.abs(P[c][:, 0]) / xo, 0, 1) ** p_) ** q_)
    core = (P[:, 1] < np.interp(np.abs(P[:, 0]), xs, cy) - 1.5) & (P[:, 2] > 137.5) & (np.abs(P[:, 0]) < np.minimum(12, 5.5 + 1.0 * (cyx(20) - P[:, 1]))) & (W > .5); val[core] = 1; fx |= core
    val[up] = wl(up, 0, KC, 2.6, .5); val[lo] = wl(lo, 1, KC, 2.3, .5); fx[up] = fx[lo] = True; used = np.zeros(nk, bool); used[K.ravel()] = True; fx |= ~used; W2 = np.clip(harmonic(nk, K, fx, val), 0, 1); W2[~used] = 0; zone = used & ((P[:, 1] <= 216) & (P[:, 2] >= 110) & (np.abs(P[:, 0]) < 29) & (P[:, 1] > 174))
    # 5 아래턱: 넓고 앞으로
    x, y, z = np.abs(P[:, 0]), P[:, 1], P[:, 2]; 
    bel = ss(W2, .25, .8) * (1 - ss(x, 17, 25)) * ss(z, 124, 140); dn = ss(np.interp(x, xs, cy) - y, .3, 4.5); P[:, 2] += c_['chin'] * bel * (.12 + .88 * dn) * (1 - ss(x, 6, 15)); P[:, 0] += np.sign(P[:, 0]) * c_['wide'] * bel * (.3 + .7 * dn) * ss(x, 1, 7) * (1 - ss(x, 13, 20)); P[:, 1] -= 1.6 * dn * bel * (1 - ss(x, 7, 17)) * ss(z, 134, 148)
    # 아래턱 앞을 둥글게: 입술 바로 밑이 얇은 판처럼 물러나 있던 것 → 입술에서 턱 밑까지 한 호로 (옆에서 본 턱끝에 살이 있게)
    x, y, z = np.abs(P[:, 0]), P[:, 1], P[:, 2]; d_ = np.interp(x, xs, cy) + .5 - y; RC = 10.6; g_ = RC - np.sqrt(np.clip(RC ** 2 - np.clip(d_, 0, RC * .97) ** 2, 0, None)); zl = np.interp(x, xs, czl) - .1 - 1.2 * np.clip(x / 9, 0, 1) ** 2
    kq = ss(W2, .6, .95) * ss(d_, .6, 2.5) * (1 - ss(d_, RC - 1, RC + 3)) * (1 - ss(x, 8, 15)) * ss(z, 136, 142); kq[lp] = 0; P[:, 2] += kq * np.maximum(0, zl - g_ - z); P[:, 1] -= 1.5 * ss(d_, 5, 9) * ss(W2, .6, .95) * (1 - ss(x, 6, 13)) * ss(z, 134, 141)
    # 아래턱 살을 매끈한 한 덩이로: 입선의 w 를 따라 파인 골과 모난 면을 없앰 (형선님 1/2 01:42 '아래 입술선은 완만한 선'). 줄어들지 않는 고르기
    i_, j_ = np.concatenate([K[:, [0, 1]], K[:, [1, 2]], K[:, [2, 0]]]).T; Aj = sp.coo_matrix((np.ones(len(i_)), (i_, j_)), (nk, nk)).tocsr(); Aj = ((Aj + Aj.T) > 0).astype(float); gj = np.maximum(np.asarray(Aj.sum(1)).ravel(), 1); dr_ = cKDTree(P[lp]).query(P)[0]
    jw = used * ss(W2, .35, .8) * ss(P[:, 1], 176, 186) * ss(P[:, 2], 126, 138) * (1 - ss(np.abs(P[:, 0]), 17, 23)) * ss(dr_, .2, 1.6); jw[lp] = 0
    for _ in range(JSM):
        for f_ in (.62, -.65): P += (f_ * jw)[:, None] * (Aj @ P / gj[:, None] - P)
    # 입가의 살: 비스듬히 보면 먼 쪽 입 안 벽이 그대로 얼굴 윤곽이 되던 것 → 입술 테 바깥 살을 앞·옆으로 도톰하게, 테는 그 안쪽으로 말림
    du_, dl_0 = cKDTree(P[up]).query(P)[0], cKDTree(P[lo]).query(P)[0]; isl0 = W2 > KC; d0 = np.minimum(dl_0, du_); ax0 = np.abs(P[:, 0]); bp = used * ss(d0, .3, 2.0) * (1 - ss(d0, 3.5, 9.0)) * ss(ax0, 5.5, 9.5) * (1 - ss(ax0, 15, 21)) * ss(P[:, 2], 132, 140); cd_ = np.linalg.norm(np.stack([ax0, P[:, 1], P[:, 2]], 1) - CE, axis=1); bp *= ss(cd_, 1.5, 5.5); bp[lp] = 0          # 입꼬리 점 바로 곁은 그대로 (접히지 않게)
    P[:, 2] += (FLESH[1] + (FLESH[0] - FLESH[1]) * ss(W2, KC - .15, KC + .35)) * bp; P[:, 0] += np.sign(P[:, 0]) * FLESH[2] * bp; rc_ = FLESH[3] * ss(np.abs(P[lp][:, 0]), 4.5, 8.5); P[lp, 2] -= rc_
    dt0 = cyx(20) - P[:, 1]; tp0 = used * ss(W2, .5, .9) * ss(dt0, 2.5, 11) * (1 - ss(ax0, 15, 22)) * ss(P[:, 2], 130, 138); tp0[lp] = 0; P[:, 0] *= 1 - TAPER * tp0          # 턱 밑으로 갈수록 좁게 (벌리면 네모나게 각지지 않게)
    for _ in range(8): P += (.5 * np.maximum(bp, jw * ss(d0, .5, 2)))[:, None] * (Aj @ P / gj[:, None] - P)
    # 앞에서 보이는 윗입술 아랫단 (입선보다 앞으로 접혀 내려온 살): 좌우가 같은 매끈한 산 모양으로
    PHIL = np.array(m['noseMesh']['p']).reshape(-1, 3)[:, 1].min() * 1e3 - 2.0          # 봉우리: 코 밑에서 2.0mm (코 높이의 .33; 사진 .33~.39)
    xe = np.linspace(-8, 8, 129); g6 = [(i / 6, j / 6, 1 - (i + j) / 6) for i in range(7) for j in range(7 - i)]
    def edge():
        t = K[(W2[K].mean(1) < .5) & (P[K][:, :, 2].mean(1) > 152) & (np.abs(P[K][:, :, 0].mean(1)) < 9.5) & (np.abs(P[K][:, :, 1].mean(1) - cy[0]) < 7)]; q = np.concatenate([a * P[t[:, 0]] + b * P[t[:, 1]] + c * P[t[:, 2]] for a, b, c in g6]); q = q[q[:, 2] > np.interp(np.abs(q[:, 0]), xs, cz) - .5]
        y = np.array([q[np.abs(q[:, 0] - x) < .16, 1].min(initial=999) for x in xe]); ok = y < 900; return np.interp(xe, xe[ok], y[ok])
    for _ in range(3):
        ye = edge(); sym = gaussian_filter1d((ye + ye[::-1]) / 2, 5, mode='nearest'); ax_ = np.abs(xe); lo_ = sym[(ax_ > 3) & (ax_ < 5.2)].mean(); pk_ = PHIL; tg = np.where(ax_ < 4.1, pk_ - (pk_ - lo_) * (1 - np.clip(1 - ax_ / 4.1, 0, 1) ** 1.7), lo_ + max(.6, float(np.interp(7.2, xe, sym)) - lo_) * np.clip((ax_ - 4.1) / 3.1, 0, 1) ** 2)          # 산 → 낮은 곳 → 입꼬리: 꺾임 없는 두 곡선
        tg = gaussian_filter1d(tg, 2, mode='nearest'); ee = P[:, 1] - np.interp(P[:, 0], xe, ye); dy = np.interp(P[:, 0], xe, np.clip(tg - ye, -1.5, 1.5)) * (1 - ss(ee, .6, 3.6)) * ss(ee, -2.5, -.6) * (W2 < .5) * ss(P[:, 2], 150, 153) * (1 - ss(np.abs(P[:, 0]), 6.5, 8)); dy[lp] = 0; P[:, 1] += dy
    # 코 밑 윗입술 살의 주름을 폄
    i_, j_ = np.concatenate([K[:, [0, 1]], K[:, [1, 2]], K[:, [2, 0]]]).T; Ad = sp.coo_matrix((np.ones(len(i_)), (i_, j_)), (nk, nk)).tocsr(); Ad = ((Ad + Ad.T) > 0).astype(float); dg = np.asarray(Ad.sum(1)).ravel(); eu = P[:, 1] - np.interp(P[:, 0], xe, edge()); ks = ((W2 < .5) & used) * (1 - ss(np.abs(P[:, 0]), 4, 7)) * ss(eu, .5, 1.5) * (1 - ss(eu, 4.5, 6.5)) * ss(P[:, 2], 156, 159); ks[lp] = 0
    for _ in range(12): P += (.6 * ks)[:, None] * (Ad @ P / np.maximum(dg, 1)[:, None] - P)
    pc = (W2 < .5) * ss(P[:, 2], 155, 158) * ss(P[:, 1], PHIL - .6, PHIL + .5) * (1 - ss(P[:, 1], PHIL + 2.6, PHIL + 4)); pc[lp] = 0; P[:, 2] -= .75 * pc * np.exp(-(P[:, 0] / .75) ** 2)          # 인중: 얕은 골
    ye = edge(); print('  앞에서 본 산 모양', [round(float(np.interp(x, xe, ye)) - float(np.interp(0, xe, ye)), 1) for x in (-7, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 7)])
    # 아랫입술: 다물면 윗입술 산 밑을 채우고, 벌리면 곧은 선으로 내려감 (lipDrop: 턱 .22 라디안까지 점마다 내릴 만큼. 앱 DogSkin.compute, preview.shells)
    x4 = 4.8; lowc = lambda x: np.maximum(0, np.interp(x, xs, cy) + .7 * (1 - np.clip(x / xc, 0, 1) ** 4) - (np.interp(x4, xs, cy) + .7 - .45 * (1 - np.clip(x / x4, 0, 1) ** 2))) * (1 - ss(x, x4 - .6, x4 + .8))
    dv_ = np.zeros(nk); dv_[lo] = lowc(np.abs(P[lo][:, 0])); dl2 = np.linalg.norm(P[:, None] - P[lo][None], axis=2).min(1); fx = (dl2 > 7) | (W2 < .4); fx[lo] = True; fx[up] = True; dv_ = harmonic(nk, K, fx | ~used, dv_); dv_[dv_ < .01] = 0
    if os.environ.get('DBG2'): print('벌린 아랫입술', ' '.join('%.1f:%.2f/%.1f' % (q[0], q[1] - a, q[2]) for q, a in zip(P[lo], dv_[lo]) if abs(q[0]) < 7))
    # 벌렸을 때 입 구멍 안으로 말려 들어오는 살 조각을 밖으로 밀어냄 (앞에서 본 구멍 둘레 기준)
    nb_ = 0; HJ = np.array(dogrig.JAW_HINGE[look]) * 1e3; rg_ = list(up) + list(lo[1:-1][::-1]); mv_ = np.zeros(nk)
    def opened(a):
        q = P - HJ; c, s_ = np.cos(a), np.sin(a); o = np.stack([P[:, 0], q[:, 1] * c - q[:, 2] * s_ + HJ[1], q[:, 1] * s_ + q[:, 2] * c + HJ[2]], 1); O = P + W2[:, None] * (o - P); O[:, 1] -= dv_ * min(1, a / .06); return O
    for it_ in range(int(os.environ.get("NOPUSH", 6))):
        nb_ = 0
        for a in (.30, .42, .60, .85):
            O = opened(a); A = O[rg_]; B = np.roll(A, -1, 0); cand = np.nonzero(used & (O[:, 2] > A[:, 2].min() - 3) & (np.abs(O[:, 0]) < 18))[0]; cand = np.setdiff1d(cand[(np.abs(P[cand][:, 0]) > 5.2) | (W2[cand] > .5)], rg_); q = O[cand][:, None, :2]; a_, b_ = A[None, :, :2], B[None, :, :2]; e_ = b_ - a_; t = np.clip(((q - a_) * e_).sum(2) / np.maximum((e_ ** 2).sum(2), 1e-9), 0, 1); cp = a_ + t[..., None] * e_; dd = np.linalg.norm(q - cp, axis=2); k_ = dd.argmin(1); dm = dd[np.arange(len(cand)), k_]; cp = cp[np.arange(len(cand)), k_]; rz = A[k_, 2]
            cr = ((a_[..., 1] > q[..., 1]) != (b_[..., 1] > q[..., 1])) & (q[..., 0] < (b_[..., 0] - a_[..., 0]) * (q[..., 1] - a_[..., 1]) / np.where(np.abs(b_[..., 1] - a_[..., 1]) < 1e-9, 1e-9, b_[..., 1] - a_[..., 1]) + a_[..., 0]); ins = cr.sum(1) % 2 == 1
            bad = ins & (O[cand, 2] > rz - 3) & (dm < 5); u = (cp - O[cand][:, :2]) / np.maximum(dm, 1e-6)[:, None]; g = cand[bad]; P[g, :2] += u[bad] * np.minimum(dm[bad] + .25, .8)[:, None]; nb_ += len(g); mv_[g] = 1
        if not nb_: break
    for _ in range(6): P += (.5 * bp * (mv_ > 0))[:, None] * (Aj @ P / gj[:, None] - P)          # 밀어낸 자리의 톱니를 고름
    print('  구멍 안으로 들어온 살 점', int(mv_.sum()), '남음', nb_)
    V[:] = P[key]; h_ = dogrig.IDX['head']; bi = np.rint(R[:, 13:17]).astype(int); bw = R[:, 17:21]
    for v in np.nonzero(zone[key])[0]:
        o = defaultdict(float)
        for a, b in zip(bi[v], bw[v]):
            if a != J: o[a] += b
        t = sum(o.values()); w = W2[key[v]]
        if t < 1e-6: o = {h_: 1.}; t = 1.
        q = sorted([(b / t * (1 - w), a) for a, b in o.items()] + [(w, J)], reverse=True)[:4]; t = sum(a for a, _ in q); R[v, 13:21] = [a for _, a in q] + [0] * (4 - len(q)) + [a / t for a, _ in q] + [0] * (4 - len(q))
    # 인중: 코 밑 가운데에서 봉우리까지
    nq = np.array(m['noseMesh']['p']).reshape(-1, 3) * 1e3; n0 = np.array([0, nq[:, 1].min() + .3]); n1_ = np.array([0, np.interp(0, xe, ye) + .1])
    def phil(Q): t = np.clip((Q[:, 1] - n1_[1]) / (n0[1] - n1_[1]), 0, 1); return np.hypot(Q[:, 0], Q[:, 1] - (n1_[1] + t * (n0[1] - n1_[1]))) + 9 * (Q[:, 2] < cz[0] - 8)
    # 입술 가장자리 털은 짧게: 벌렸을 때 입 안으로 안 들어오게
    dl_ = np.linalg.norm(P[:, None] - P[lp][None], axis=2).min(1)[key]; isl_ = W2[key] > .5; ed = np.where(isl_, ss(dl_, .1, 1.3), ss(dl_, .2, 2.6)); sk = np.isin(key, K); R[:, 11] = np.where(sk & (dl_ < 9) & (V[:, 1] < np.interp(np.abs(V[:, 0]), xs, cy) + .5), np.maximum(R[:, 11], 1.5 * mm), R[:, 11]); cf_ = W2[key] * ss(V[:, 2], 138, 146) * (1 - ss(np.abs(V[:, 0]), 10, 15)); R[:, 11] *= 1 - .60 * cf_          # 턱끝 털을 짧게: 벌린 턱이 뾰족한 털 조각으로 안 보이게
    dq = (d_[key] + 0.); bt = ss(W2[key], .55, .9) * ss(dq, 5, 9) * (1 - ss(np.abs(V[:, 0]), 12, 18)) * ss(V[:, 2], 126, 134) * np.isin(key, K); R[:, 11] = np.where(bt > 0, R[:, 11] * (1 - bt) + bt * np.minimum(R[:, 11], 1.5 * mm), R[:, 11]); R[:, 8:11] = R[:, 8:11] * (1 - bt[:, None]) + bt[:, None] * np.stack([.15 * np.clip(V[:, 0] / 6, -1, 1), np.full(len(V), -.12), np.full(len(V), -.80)], 1)          # 턱 밑 털은 뒤로 눕힘
    cf3 = isl_ * sk * ss(dl_, 2.0, 5.0) * (1 - ss(np.abs(V[:, 0]), 12, 17)) * ss(V[:, 2], 136, 142); R[:, 11] = np.maximum(R[:, 11], 2.3 * mm * cf3); R[:, 8:11] = R[:, 8:11] * (1 - .6 * cf3[:, None]) + .6 * cf3[:, None] * np.stack([.05 * V[:, 0], np.full(len(V), -.85), np.full(len(V), -.10)], 1)          # 턱 앞 짧은 털 (맨살 띠처럼 안 보이게)
    lim = np.minimum(.04 + .40 * np.maximum(0, dl_ - .95) + 9 * ss(dl_, 4.5, 8), .05 + .42 * np.maximum(0, phil(V) - .25) + 9 * ss(phil(V), 2.5, 5)) * mm; R[:, 11] = np.where(sk & (dl_ < 9), np.minimum(np.maximum(R[:, 11], .04 * mm), lim), R[:, 11])          # 입선·인중에서 잰 거리만큼만 (선이 찢긴 털에 덮이지 않게)
    # 정면에서 보이는 입선은 코 폭의 1.2배까지만: 그 바깥은 볼 털이 덮음
    co = sk & ~isl_ & (dl_ < 3.2); cw = np.where(co, ss(np.abs(V[:, 0]), 5.2, 7.0) * (1 - ss(dl_, 1.8, 3.2)), 0); R[:, 11] += cw * np.maximum(0, 1.2 * mm - R[:, 11]); R[:, 8:11] = R[:, 8:11] * (1 - cw[:, None]) + cw[:, None] * np.stack([.35 * np.sign(V[:, 0]), np.full(len(V), -.85), np.full(len(V), .05)], 1)
    # 4 입 안: 가장자리 고리에서 안쪽으로
    ring = list(up) + list(lo[1:-1][::-1]); nr = len(ring); rp = P[ring]; isup = np.arange(nr) < len(up); wr = W2[ring]; ax = np.clip(np.abs(rp[:, 0]) / xo, 0, 1); e = (1 - ax ** 2.4) ** .5; sg = np.where(isup, 1., -1.); zz = np.interp(np.abs(rp[:, 0]), xs, cz); ym = np.interp(np.abs(rp[:, 0]), xs, cy); zf = cz[0]
    #      깊이(z 로 가는 몫)  폭  위로  아래로
    PR = [(0, 1, 0, 0), (.05, .985, .5, .3), (.14, .95, 2.0, 1.2), (.30, .88, 3.6, 2.9), (.52, .78, 4.6, 4.6), (.75, .62, 4.4, 4.2), (.93, .40, 3.2, 2.6), (1., .16, 1.4, 1.0)]; zb = 127.; S = []
    for d, fw, u_, l_ in PR:
        yy = ym * (1 - d) + d * (cyx(12) + .5) + np.where(isup, u_, -l_) * e ** (.8 if d < .3 else .5) + (rp[:, 1] - ym) * (1 - min(1, d * 6)); S.append(np.stack([rp[:, 0] * fw, yy, rp[:, 2] + (zb - rp[:, 2]) * d], 1))
    S.append(np.array([[0, cyx(12) + .5, zb - 1.]]))
    # 입 바닥: 혀가 얹히는 자리를 혀 허리까지 올려, 옆에서 봐도 혀가 떠 있지 않고 바닥에서 이어짐
    tx, ty, tz = c_['tongue']; tyc = float(cyx(20)) - 1.9; tzc = zf - 4.0 - tz
    for k in range(2, len(PR)):
        q = S[k]; on = (1 - ss(np.abs(q[:, 0]), tx * .75, tx * 1.25)) * (1 - ss(q[:, 2], tzc + tz - 2.5, tzc + tz)) * ~isup; q[:, 1] += on * np.maximum(0, tyc - .1 * ty - q[:, 1])
    IP = np.concatenate(S); nrg = len(PR); it = []
    for k in range(nrg - 1):
        for i in range(nr): a, b = k * nr + i, k * nr + (i + 1) % nr; it += [(a, b, a + nr), (b, b + nr, a + nr)]
    cap = nrg * nr; it += [((nrg - 1) * nr + i, (nrg - 1) * nr + (i + 1) % nr, cap) for i in range(nr)]; it = np.array(it); IW = np.r_[np.tile(wr, nrg), .5]; col = np.r_[np.repeat([0, .10, .34, .52, .66, .82, .95, 1.], nr), 1.]; row = np.r_[np.tile(np.where(isup, 1., 0) * e ** 2.5, nrg), 0] * ((col > .25) & (col < .8))
    hq = IP - HJ; c6, s6 = np.cos(.6), np.sin(.6); OP = IP + IW[:, None] * (np.stack([IP[:, 0], hq[:, 1] * c6 - hq[:, 2] * s6 + HJ[1], hq[:, 1] * s6 + hq[:, 2] * c6 + HJ[2]], 1) - IP)          # 빛은 벌린 모양에서 셈 (다문 모양은 눌려 있어 입꼬리에서 안쪽 벽까지 곧은 금이 비쳤음)
    nn = np.cross(OP[it[:, 1]] - OP[it[:, 0]], OP[it[:, 2]] - OP[it[:, 0]]); g_ = OP[it].mean(1); tc = np.stack([g_[:, 0] * 0, np.full(len(g_), OP[:, 1].mean()), g_[:, 2]], 1); inw = ((tc - g_) * nn).sum(1); flip = np.sum(np.sign(inw) * np.linalg.norm(nn, axis=1)) < 0
    if flip: it = it[:, ::-1]; nn = -nn
    IN = np.zeros_like(IP); [np.add.at(IN, it[:, i], nn) for i in range(3)]; IN[np.linalg.norm(IN, axis=1) < 1e-6] = [0, 0, 1.]; IN /= np.linalg.norm(IN, axis=1, keepdims=True) + 1e-12
    ir_ = IN[:-1].reshape(nrg, nr, 3); or_ = OP[:-1].reshape(nrg, nr, 3)
    for k in range(nrg):          # 벌린 둘레를 따라 잰 거리로 고르게 (점이 입꼬리에 몰려 있어 개수로는 안 됨)
        g1_ = np.r_[0, np.cumsum(np.linalg.norm(np.diff(or_[k], axis=0), axis=1))]; L1_ = g1_[-1] + np.linalg.norm(or_[k, 0] - or_[k, -1]); ds_ = np.abs(g1_[:, None] - g1_[None]); ds_ = np.minimum(ds_, L1_ - ds_); ln_ = np.gradient(g1_) + 1e-6; kw_ = np.exp(-(ds_ / (.17 * L1_)) ** 2) * ln_[None]; ir_[k] = kw_ @ ir_[k] / kw_.sum(1, keepdims=True)
    IN[:-1] = (ir_ / (np.linalg.norm(ir_, axis=2, keepdims=True) + 1e-12)).reshape(-1, 3)          # 입꼬리에서 천장과 벽이 만나는 금을 부드럽게
    IN = .30 * IN + [0, 0, .85]; IN /= np.linalg.norm(IN, axis=1, keepdims=True)          # 입 안은 안으로 갈수록 고르게 어둡게 (벽마다 빛이 달라 입꼬리에서 곧은 금이 비쳤음)
    if os.environ.get('DBG3'):
        for k in (2, 4, 6):
            for i in list(range(len(up) - 6, len(up) + 5)): print(k, i, IP[k * nr + i].round(2), IN[k * nr + i].round(2), IW[k * nr + i].round(2), row[k * nr + i].round(3))
    # 송곳니와 앞니
    def cone(p, d, r, w, nseg=10, nh=5):
        p, d = np.array(p, float), np.array(d, float); L_ = np.linalg.norm(d); u = d / L_; a = np.cross(u, [0, 0, 1.]); a /= np.linalg.norm(a); b = np.cross(u, a); Q = []; N_ = []
        for k in range(nh):
            t = k / (nh - 1); rr = r * (1 - t ** 2.4) ** .5 * (1 - .28 * t); c0 = p + d * t + np.array([0, 0, -1.]) * L_ * .12 * t * t
            for i in range(nseg): q = a * np.cos(6.28319 * i / nseg) + b * np.sin(6.28319 * i / nseg); Q.append(c0 + q * rr); N_.append(q * .95 + u * .3)
        t_ = [(k * nseg + i, k * nseg + (i + 1) % nseg, (k + 1) * nseg + i) for k in range(nh - 1) for i in range(nseg)] + [(k * nseg + (i + 1) % nseg, (k + 1) * nseg + (i + 1) % nseg, (k + 1) * nseg + i) for k in range(nh - 1) for i in range(nseg)]; t_ = np.array(t_); Q, N_ = np.array(Q), np.array(N_)
        Q = np.r_[Q, [p]]; N_ = np.r_[N_, [-u]]; t_ = np.r_[t_, [(len(Q) - 1, (i + 1) % nseg, i) for i in range(nseg)], [((nh - 1) * nseg + i, (nh - 1) * nseg + (i + 1) % nseg, len(Q)) for i in range(nseg)]]; Q = np.r_[Q, [Q[(nh - 1) * nseg:nh * nseg].mean(0)]]; N_ = np.r_[N_, [u]]          # 밑동과 끝을 막음
        nn = np.cross(Q[t_[:, 1]] - Q[t_[:, 0]], Q[t_[:, 2]] - Q[t_[:, 0]]); t_ = t_ if (nn * N_[t_].mean(1)).sum() > 0 else t_[:, ::-1]; return Q, N_ / np.linalg.norm(N_, axis=1, keepdims=True), t_, np.full(len(Q), float(w))
    fx_, fz_ = c_['fang']; ly = np.interp(fx_, xs, cy); teeth = []
    for s in (1, -1):
        teeth.append(cone((s * fx_, ly + 2.4, fz_), (-s * .3, -4.2, -1.1), 1.0, 0, 12, 9)); teeth.append(cone((s * (fx_ - 1.3), ly - 2.9, fz_ - 1.2), (s * .2, 2.5, -.2), .70, 1, 12, 8))
        for i in range(3): teeth.append(cone((s * (.5 + 1.02 * i), cyx(8) - 2.3, zf - 4.5 - .3 * i), (0, .5, 0), .46, 1, 8, 5))
    # 다물었을 때 이빨 끝이 입술·턱 살 밖으로 안 나오게: 앞에서 본 겉면보다 1mm 안쪽으로, 끝으로 갈수록 뒤로 눕힘
    out_ = np.unique(T[np.isin(key[T], key[T]).all(1) & (V[T][:, :, 2].mean(1) > 130) & (np.abs(V[T][:, :, 0].mean(1)) < 16)]); tk = cKDTree(V[out_][:, :2])
    def front(q):
        d, j = tk.query(q[:, :2], k=12); z = V[out_][:, 2][j]; w = 1 / (d + .15) ** 2; top = z.max(1, keepdims=True); w = w * (z > top - 3.5); return (z * w).sum(1) / w.sum(1)
    for q, nq, tq, wq in teeth:
        ys = q[:, 1]; t = np.abs(ys - ys[0]) / max(1e-6, np.abs(ys - ys[0]).max()); need = np.max(np.where(t > .15, (q[:, 2] + 2.0 - front(q)) / np.maximum(t, .3), 0)); q[:, 2] -= max(0, need) * t
    # 빛깔 칸: 그림의 빈 자리
    size = 2048; cov = np.zeros((256, 256), bool); uu = U[np.unique(T)]; a = np.clip((np.stack([1 - uu[:, 1], uu[:, 0]], 1) * 256).astype(int), 0, 255)
    for t in T:
        p = np.stack([1 - U[t, 1], U[t, 0]], 1) * 256; l, h2 = np.clip(np.floor(p.min(0)).astype(int) - 1, 0, 255), np.clip(np.ceil(p.max(0)).astype(int) + 1, 0, 256); cov[l[0]:h2[0], l[1]:h2[1]] = True
    I = np.pad(cov, ((1, 0), (1, 0))).astype(int).cumsum(0).cumsum(1); hh, ww = 6, 14; free = (I[hh:, ww:] - I[:-hh, ww:] - I[hh:, :-ww] + I[:-hh, :-ww]) == 0; assert free.any(), '빈 자리 없음'; r0, c0 = np.argwhere(free)[len(np.argwhere(free)) // 2]; r0, c0 = (r0 * 8, c0 * 8)
    gx = np.linspace(0, 1, 64); base = np.stack([np.interp(gx, [0, .12, .40, .75, 1], [q[i] for q in (LIP, LIP, WALL, DEEP, DEEP)]) for i in range(3)], 1); pal = np.stack([np.interp(gx, [0, .12, .40, .75, 1], [q[i] for q in (LIP, LIP, PALATE, DEEP, DEEP)]) for i in range(3)], 1); patch = np.zeros((48, 112, 3)); ry = np.clip((np.arange(48) - 10) / 27, 0, 1)[:, None, None]; strip = base[None] * (1 - ry) + pal[None] * ry; patch[:, 8:72] = strip; patch[:, :8] = strip[:, :1]; patch[:, 72:80] = strip[:, -1:]; patch[:24, 80:] = IVORY
    for suf in ('', '_young'):
        fn = os.path.join(famload.MODEL, f"{m['paint']}{suf}.png"); im = np.asarray(Image.open(fn).convert('RGB')); assert im.shape[0] == size; im = im.copy(); im[r0:r0 + 48, c0:c0 + 112] = (patch * 255 + .5).astype(np.uint8); Image.fromarray(im).save(fn, optimize=True)
    # 입선과 인중을 가늘고 짙은 한 줄로 (털이 아니라 살 그림에)
    import star_face as SF
    nos_ = np.array(m['noseMesh']['p']).reshape(-1, 3) * 1e3
    lt = [cKDTree(P[c]) for c in (up, lo)]; cT = V[T].mean(1); use = np.nonzero((np.minimum(lt[0].query(cT)[0], lt[1].query(cT)[0]) < 5) | (phil(cT) < 4) | ((cKDTree(nos_[:, :2]).query(cT[:, :2])[0] < 4) & (cT[:, 2] > nos_[:, 2].min() - 8)))[0]; rw, cl, tri, bar = SF.raster(T, U, use, size); Qp = (V[T[tri]] * bar[..., None]).sum(1)
    dL = np.minimum(lt[0].query(Qp)[0], lt[1].query(Qp)[0]); ph_ = phil(Qp); upx = (W2[key][T[tri]] * bar).sum(1) < .5; fe = np.where(upx & (Qp[:, 2] > np.interp(np.abs(Qp[:, 0]), xs, cz) - .5) & (np.abs(Qp[:, 0]) < 8), np.abs(Qp[:, 1] - np.interp(Qp[:, 0], xe, ye)) / np.sqrt(1 + np.interp(Qp[:, 0], xe, np.gradient(ye, xe)) ** 2), 9)          # 앞에서 보이는 아랫단
    xa = np.abs(Qp[:, 0]); thin = 1 - .55 * ss(xa, 3, 11)          # 입꼬리로 갈수록 가늘어져 털에 묻힘
    # 0.15.0 형선님 1/1 23:45 '고양이 입술선은 짙은 색상이 더해지는 게 맞지 않아?': 사진처럼 인중 → 입술산 → 양 끝이 한 줄로 이어지고, 입술산에서 가장 굵고 짙으며 끝은 털에 섞여 흐려짐
    gn = SF.grain(Qp * mm, np.tile([0., -1., 0.], (len(Qp), 1)), cell=.0006, n=7, step=.0006, seed=21); wd = (1.30 - .75 * ss(xa, 0, 5.5)) * (1 + .22 * gn); ln = 1 - ss(xa + .5 * gn, 4.2, 8.0); dm_ = np.minimum(np.where(upx, dL, lt[1].query(Qp)[0]), fe)
    wd = np.where(upx, wd, .62 * (1 + .15 * gn)); aL = np.where(upx, .96, .80) * (1 - ss(dm_ / wd, .30, 1.10)) * ln; aL = np.maximum(aL, np.where(upx, .30, .0) * (1 - ss(dm_ / np.where(upx, 1.3, 2.0 - .10 * np.minimum(xa, 6)), .2, 1.)) * (1 - ss(xa + .6 * gn, 3.0, 7.0)) * (1 + .25 * gn))          # 줄 둘레: 아랫입술 털에 옅게 번진 짙은 물
    aP = .95 * (1 - ss(ph_ * (1 + .2 * gn), .16, .78 + .5 * ss(-(Qp[:, 1] - n1_[1]), -.9, 0))) * upx
    nd = cKDTree(nos_[:, :2]).query(Qp[:, :2])[0] + 9 * (Qp[:, 2] < nos_[:, 2].min() - 7); ya = nos_[np.abs(nos_[:, 0]) > np.abs(nos_[:, 0]).max() * .8][:, 1].min(); nx_ = np.abs(nos_[:, 0]).max(); below = 1 - ss(Qp[:, 1], ya - .6, ya + .8)
    aP = np.maximum(aP, .52 * (1 - ss(nd, .6, 1.9)) * below * upx)          # 코 아래 테두리의 짙은 골
    gv = np.hypot((xa - nx_ * 1.0) / 2.4, (Qp[:, 1] - (ya + .1 + .3 * (xa - nx_))) / 1.0) + 9 * (Qp[:, 2] < nos_[:, 2].min() - 7); aP = np.maximum(aP, .50 * (1 - ss(gv, .2, 1.15)) * upx * (xa > nx_ * .55)); print('코 둘레 골', nx_, ya, int((gv < 1).sum()), int((nd < 2).sum()), np.round(nos_.min(0), 1), np.round(nos_.max(0), 1))          # 콧구멍 바깥 끝에서 옆으로 빠지는 골
    if look == 'siamese':
        u3 = np.nonzero((W2[key][T].mean(1) > .2) & (lt[1].query(cT)[0] < 17) & (np.abs(cT[:, 0]) < 23))[0]; rw3, cl3, tr3, br3 = SF.raster(T, U, u3, size); Qp3 = (V[T[tr3]] * br3[..., None]).sum(1); wq3 = ss((W2[key][T[tr3]] * br3).sum(1), .2, .45)
    for suf in ('', '_young'):
        fn = os.path.join(famload.MODEL, f"{m['paint']}{suf}.png"); im = np.asarray(Image.open(fn).convert('RGB')).astype(float) / 255; ink = np.array({'siamese': (.012, .008, .008), 'bengal': (.105, .062, .048)}[look] if not suf else {'siamese': (.25, .18, .15), 'bengal': (.15, .095, .075)}[look]); aL = np.maximum(aL, aP); 
        # 입꼬리 쪽에 남은 옛 입선 얼룩을 곁의 털빛으로 (정면에서 입선이 코 폭만큼만 보이게)
        lowx = ~upx; far = (dL > 3.0) & (dL < 4.9) & (xa > 4.5); fx_w = ss(xa, 5.0, 6.6) * (1 - ss(dL, 2.2, 3.2)); 
        TU = lambda c_, x_: c_ + (np.array([.30, .228, .192]) - c_) * (1 - ss(x_, 5.5, 8.5))[:, None]          # 스타 윗입술 밑면: 그늘져도 콧등 밑 털과 같은 밝기로 보이게
        for side in (upx, lowx):
            src = np.nonzero(far & side)[0]; fx_w = np.maximum(fx_w, (1 - ss(dL, 2.2, 3.2)) * upx * .85) if look == 'siamese' else fx_w; fx_w = np.maximum(fx_w, (1 - ss(lt[1].query(Qp)[0], 2.6, 4.2)) * lowx * (1 - ss(xa, 9, 11))) if look == 'bengal' else fx_w; dst = np.nonzero((fx_w > 0) & side)[0]          # 은비 아랫입술에 비치던 옛 입선 물감도 털빛으로
            if len(src) < 50 or not len(dst): continue
            _, nn_ = cKDTree(Qp[src]).query(Qp[dst], k=24); cc = im[rw[src], cl[src]]; im[rw[dst], cl[dst]] += ((TU(np.median(cc[nn_], 1), xa[dst]) if look == 'siamese' and side is upx and not suf else np.median(cc[nn_], 1)) - im[rw[dst], cl[dst]]) * fx_w[dst][:, None]
        if look == 'siamese':          # 턱 밑 짙은 털이 V 로 끊기지 않게: 아랫입술에서 멀어지며 둥글게 크림빛으로 번짐
            dl3 = lt[1].query(Qp3)[0]; nz = SF.grain(Qp3 * mm, np.tile([0., -1., 0.], (len(Qp3), 1)), cell=.0009, n=9, step=.0009, seed=9); yl_ = float(cy.min()); a = ss(yl_ - Qp3[:, 1] + 3.2 * (np.abs(Qp3[:, 0]) / 10) ** 2 + 1.5 * nz, 2.2, 10.5)          # 턱끝까지 짙고 그 밑에서 둥글게 번짐 (산 모양 때문에 가운데만 먼저 밝아지지 않게 낮은 곳에서 잼)
            tone = np.stack([np.interp(a, [0, .30, .65, 1], q) for q in np.array([(.245, .180, .150), (.285, .210, .172), (.60, .49, .395), (.90, .83, .73)] if not suf else [(.60, .49, .41), (.75, .64, .55), (.88, .80, .71), (.94, .90, .84)]).T], 1) * (1 + (.17 if not suf else .07) * nz[:, None]); k_ = (wq3 * (np.maximum(ss(dl3, .9, 2.4), ss(np.abs(Qp3[:, 0]), 5.5, 7.5)) if not suf else ss(dl3, .05, .6)) * (1 - ss(dl3, 12, 15)) * (1 - ss(np.abs(Qp3[:, 0]), 15, 21)))[:, None]; im[rw3, cl3] += (tone - im[rw3, cl3]) * k_ * .92
        im[rw, cl] += (ink - im[rw, cl]) * aL[:, None]; Image.fromarray((np.clip(im, 0, 1) * 255 + .5).astype(np.uint8)).save(fn, optimize=True)
    uvat = lambda c, r_: np.stack([(c0 + 8.5 + 63 * np.asarray(c)) / size, 1 - (r0 + 10.5 + 27 * np.asarray(r_)) / size], 1)
    rep = R[:, 6].sum() / U[:, 0].sum(); adds = [(IP, IN, it, IW, uvat(col, row))]
    for Q, N_, t_, w_ in teeth: adds.append((Q, N_, t_, w_, np.tile([(c0 + 98.5) / size, 1 - (r0 + 12.5) / size], (len(Q), 1))))
    # 털 빛 점: 겉살 법선 다시 (옮긴 곳만)
    Vn = EL._vnormals(V * mm, T); kn_ = np.zeros((nk, 3)); kn_[key] = Vn
    for _ in range(10): q_ = Aj @ kn_ / gj[:, None]; kn_ += jw[:, None] * .8 * (q_ - kn_)
    kn_ /= np.linalg.norm(kn_, axis=1, keepdims=True) + 1e-12; Vn = np.where((jw[key] > 0)[:, None], kn_[key], Vn); mvd = (np.linalg.norm(D, axis=1)[key] > .02) | (dl_ < 9); q = (mvd * ss(-dl_, -10, -6))[:, None]; q = np.where(mvd, 1., 0)[:, None] * (1 - ss(dl_, 9, 12))[:, None]; q[~np.isin(key, K)] = 0; nn = R[:, 3:6] * (1 - q) + Vn * q; R[:, 3:6] = nn / (np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12)
    e_ = np.interp(np.abs(V[:, 0]), xs, cy) - V[:, 1]; g1 = (np.isin(key, K) * ss(W2[key], .5, .9) * ss(V[:, 2], 146, 151) * (1 - ss(np.abs(V[:, 0]), 7, 12)) * (1 - ss(e_, 5, 9)) * .75)[:, None]; nn = R[:, 3:6] * (1 - g1) + g1 * np.stack([V[:, 0] * .045, np.full(len(V), -.60), np.full(len(V), .85)], 1); R[:, 3:6] = nn / (np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12)          # 아랫입술 앞이 하늘빛을 받아 회색 판처럼 뜨지 않게
    g2_ = (np.isin(key, K) * (1 - ss(W2[key], .2, .5)) * (1 - ss(dl_, 2.5, 4.5)) * ss(V[:, 2], 148, 153) * (1 - ss(np.abs(V[:, 0]), 8, 11)) * .7)[:, None]; nn = R[:, 3:6] * (1 - g2_) + g2_ * np.stack([V[:, 0] * .04, np.full(len(V), -.10), np.full(len(V), .98)], 1); R[:, 3:6] = nn / (np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12)          # 윗입술 밑단이 통째로 그늘져 검은 띠로 보이지 않게
    gc_ = (np.isin(key, K) * (1 - ss(cd_[key], 4, 10)) * .9)[:, None]; cn_ = np.stack([np.sign(V[:, 0]) * .72, np.full(len(V), .10), np.full(len(V), .66)], 1); nn = R[:, 3:6] * (1 - gc_) + gc_ * cn_; R[:, 3:6] = nn / (np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12)          # 입꼬리 둘레 빛을 한결같이 (모난 밝은 조각이 안 보이게)
    dr = np.r_[dv_[key], (np.tile(dv_[ring], nrg) * np.repeat([(1 - q[0]) ** 1.5 for q in PR], nr)), 0]; dr = np.r_[dr, np.zeros(sum(len(q[0]) for q in teeth))]
    for Q, N_, t_, w_, uv in adds:
        x = np.zeros((len(Q), 21)); x[:, :3] = Q; x[:, 3:6] = N_; x[:, 6:8] = uv * rep; x[:, 8:11] = [0, 0, 1]; x[:, 13] = h_; x[:, 14] = J; x[:, 17] = 1 - w_; x[:, 18] = w_; T = np.r_[T, t_ + len(R)]; Z = np.r_[Z, np.full(len(t_), MZ - 1)]; R = np.r_[R, x]; U = np.r_[U, uv]
    # 안 쓰는 점 빼기 (눈꺼풀 점 번호도 함께)
    us = np.zeros(len(R), bool); us[T.ravel()] = True; us[np.array(m['lids']['i'])] = True; mp = np.cumsum(us) - 1; R, U, T = R[us], U[us], mp[T]; m['lids']['i'] = mp[np.array(m['lids']['i'])].tolist()
    dr = dr[us]; iq = np.nonzero(dr > 0)[0]; m['lipDrop'] = dict(i=iq.tolist(), d=[round(float(a) * mm, 6) for a in dr[iq]], a=.06)
    o = np.argsort(Z, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z, minlength=len(m['zones'])).tolist(); m['nv'], m['nt'] = len(R), len(T); R[:, :3] *= mm
    hj = dogrig.JAW_HINGE[look]; jt = next(j for j in m['joints'] if j['n'] == 'jaw'); jt['r'] = [float(q) for q in hj]; ly = float(cyx(20)); cornz = float(cz[-1])
    r6 = lambda a: [round(float(q) * mm, 6) for q in a]; Sz = (zf - 1.6 - cornz) / 2; m['mouth'] = r6((0, ly + .9, cornz + Sz)); m['mouthS'] = r6((xo * .9, 1.8, Sz)); m['mouthLow'] = r6((0, ly - 5.2, 145)); m['mouthLowS'] = r6((5, .6, 8)); m['tongue'] = r6((0, tyc, tzc)); m['tongueS'] = r6((tx, ty, tz)); m['tips']['jaw'] = r6((0, ly - 4, zf - 2)); m['tongueArch'] = .0048; m['mouthBag'] = 1
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(path, 'wb').write(mg + struct.pack('<I', len(js)) + js + R.astype('<f4').tobytes() + T.astype('<u4').tobytes() + U.astype('<f4').tobytes()); print('  점', len(R), '세모', len(T), '입술 선 z', zf.round(1), '→', round(cornz, 1))


if __name__ == '__main__':
    for lk in [a for a in sys.argv[1:] if a[0] != '-'] or ['siamese', 'bengal']: run(lk)
