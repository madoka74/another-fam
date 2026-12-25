#!/usr/bin/env python3
"""입 둘레를 새 그물로 갈아 끼움 (0.14.53, 형선님 12/25 '타샤 입') — 몸 파일(.bin)을 읽어 고쳐 씀. mouth_inside.py 다음에 한 번.
까닭: 몸 만들기의 입 식(dog_build.Mouth)이 입꼬리 4mm 안에서 머리·턱 무게를 0 ↔ 1 로 바꿔, 벌리면 입꼬리에 두께 1mm 남짓한 얇은 막이 섰음 (좌우 같음).
그 막을 2~5mm 삼각형으로 떠서 좌우가 제멋대로 뜯긴 조각이 되었음 → 조각을 다듬는 것으로는 안 없어짐.
고침: 같은 식에서 입꼬리를 넓게(입 너비의 .8) 이어 막이 안 서게 하고, 남은 얇은 것은 깎은 꼴을 0.5mm 로 뜬 뒤 입술 둘레는 촘촘·나머지는 성긴 그물로 줄여
몸 그물의 입 둘레를 오려 낸 자리에 꿰맴. 입 안 살빛 경계는 다문 몸에서 분홍이 전보다 더 안 보이는 깊이의 줄로 매끈하게 자름 (다물면 안 보임).
쓰기: python3 tools/mouth_patch.py [모양 …]  (이미 고친 파일은 그대로)"""
import os, sys, json, struct, types, inspect, textwrap, importlib, heapq
import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
from mouth_edge import opened, closed
TH = .35
DP0 = .0014


def load(look):
    """몸 만들기 도구의 입 식 M (그물은 만들지 않음)"""
    famload.setenv(look)
    try: import fast_simplification  # noqa
    except ImportError: sys.modules['fast_simplification'] = types.ModuleType('fast_simplification')
    import dogrig; importlib.reload(dogrig)
    for k in ('dog', 'cat', 'cocker', 'dachshund', 'siamese', 'bengal'): sys.modules.pop(k + '_build', None)
    B = importlib.import_module(look + '_build'); DB = importlib.import_module('dog_build')
    s = inspect.getsource(B.main); s = textwrap.dedent('\n'.join(s[:s.index('parts =')].split('\n')[1:]))
    exec('\n'.join(l for l in s.split('\n') if not l.startswith('global') and 'print' not in l and 'makedirs' not in l), B.__dict__)
    return B, DB, B.M, dogrig


def edges(t): return np.unique(np.sort(np.r_[t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]], 1), axis=0)


def avg(x, E, n):
    s = np.zeros((n,) + x.shape[1:]); d = np.zeros(n)
    np.add.at(s, E[:, 0], x[E[:, 1]]); np.add.at(s, E[:, 1], x[E[:, 0]]); np.add.at(d, E.ravel(), 1); ok = d > 0
    r = x.copy(); r[ok] = s[ok] / d[ok].reshape(-1, *[1] * (x.ndim - 1)); return r


def target(M):
    """벌린 자세(TH)의 새 입 꼴: 촘촘한 그물 v, t · 부호 거리 칸"""
    from skimage.measure import marching_cubes
    M.cut_len, M.gap_end, M.r_end = .8 * M.xm, .002, 0.
    h = .0005; c = np.array([0, M.y_lip - .006, (M.z_c + M.z_f) / 2 - .004]); s = np.array([M.xm + .020, .030, (M.z_f - M.z_c) / 2 + .018])
    k = np.ceil(s / h).astype(int); ax = [c[i] + h * np.arange(-k[i], k[i] + 1) for i in range(3)]
    G = np.stack(np.meshgrid(*ax, indexing='ij'), -1)
    F = np.concatenate([M.f_open(x) for x in np.array_split(G.reshape(-1, 3), 80)]).reshape(G.shape[:3]); F = (F + F[::-1]) / 2     # 좌우 같게
    ero = ndimage.distance_transform_edt(F < 0) * h > .0014; op = ndimage.distance_transform_edt(~ero) * h <= .0015
    corner = (np.abs(G[..., 0]) > .55 * M.xm) & (G[..., 1] < M.y_lip + .012)
    F = np.where(corner & (F < 0) & ~op, .0004, F); C = np.clip(F, -.003, .003)
    k_ = ndimage.gaussian_filter(corner.astype(float), 3.); F = C * (1 - k_) + ndimage.gaussian_filter(C, 1.6) * k_
    lab, _ = ndimage.label(F < 0); big = np.bincount(lab.ravel())[1:].argmax() + 1; F[(F < 0) & (lab != big)] = .0004
    v, t, _, _ = marching_cubes(F, 0., spacing=(h,) * 3); o = np.array([a[0] for a in ax]); v = v + o
    g = np.gradient(F, h)
    def f(p): return ndimage.map_coordinates(F, ((p - o) / h).T, order=1, mode='nearest')
    def gr(p):
        q = np.stack([ndimage.map_coordinates(a, ((p - o) / h).T, order=1, mode='nearest') for a in g], 1); return q / (np.linalg.norm(q, axis=1, keepdims=True) + 1e-12)
    if (np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]) * gr(v[t[:, 0]])).sum() < 0: t = t[:, [0, 2, 1]]
    lab = connected_components(coo_matrix((np.ones(len(t) * 2), (np.r_[t[:, 0], t[:, 1]], np.r_[t[:, 1], t[:, 2]])), shape=(len(v),) * 2), False)[1]
    keep = lab[t[:, 0]] == np.bincount(lab[t[:, 0]]).argmax(); t = t[keep]
    return v, t, f, gr, o, o + 2 * k * h


def coarsen(v, t, L, fix):
    """짧은 변부터 합침 (점마다 바라는 변 길이 L). 가장자리 점(fix)은 그대로"""
    v = v.copy(); L = L.copy(); T = {i: tuple(x) for i, x in enumerate(t)}; inc = [set() for _ in v]
    for i, x in T.items():
        for a in x: inc[a].add(i)
    ver = np.zeros(len(v), int); heap = []
    def nb(a): return {b for i in inc[a] for b in T[i]} - {a}
    def push(a, b):
        r = np.linalg.norm(v[a] - v[b]) / min(L[a], L[b])
        if r < 1: heapq.heappush(heap, (r, a, b, ver[a], ver[b]))
    for a, b in edges(t): push(a, b)
    while heap:
        _, a, b, x, y = heapq.heappop(heap)
        if ver[a] != x or ver[b] != y or not inc[a] or not inc[b]: continue
        sh = len(inc[a] & inc[b]); rim = sh == 1
        if fix[a] and fix[b] and not rim: continue
        if fix[b] and not fix[a]: a, b = b, a
        if len(nb(a) & nb(b)) != sh or sh not in (1, 2): continue
        p = v[a] if fix[a] and not rim else (v[a] + v[b]) / 2; ok = True
        for i in (inc[a] | inc[b]) - (inc[a] & inc[b]):
            q = T[i]; A = v[list(q)]; C = np.array([p if j in (a, b) else v[j] for j in q])
            n0 = np.cross(A[1] - A[0], A[2] - A[0]); n1 = np.cross(C[1] - C[0], C[2] - C[0])
            if n0 @ n1 <= .3 * np.linalg.norm(n0) * np.linalg.norm(n1): ok = False; break
        if not ok: continue
        for i in inc[a] & inc[b]:
            for j in T[i]:
                if j not in (a, b): inc[j].discard(i)
            del T[i]
        for i in list(inc[b]):
            if i in T: T[i] = tuple(a if j == b else j for j in T[i]); inc[a].add(i)
        inc[a] = {i for i in inc[a] if i in T}; inc[b] = set(); v[a] = p; L[a] = min(L[a], L[b]); ver[a] += 1; ver[b] += 1
        for c in nb(a): push(a, c)
    t = np.array(list(T.values())); u, t = np.unique(t, return_inverse=True); return v[u], t.reshape(-1, 3), L[u], fix[u]


def loops(t):
    """가장자리 고리 (삼각형 도는 방향)"""
    e = np.r_[t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]; S = set(map(tuple, e)); nx = {a: b for a, b in S if (b, a) not in S}
    out = []
    while nx:
        a = next(iter(nx)); l = []
        while a in nx: b = nx.pop(a); l.append(a); a = b
        out.append(l)
    return sorted(out, key=len, reverse=True)


def zipper(P, A, B):
    """고리 A (밖, 몸 쪽 가장자리 방향)와 B (안, 조각 쪽) 사이를 띠로 꿰맴. 두 고리는 서로 거꾸로 돎"""
    B = B[::-1]; D = np.linalg.norm(P[A][:, None] - P[B][None], axis=2); j0 = int(D[0].argmin()); B = B[j0:] + B[:j0]
    la, lb = len(A), len(B)
    def cum(l): q = P[l + l[:1]]; s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]; return s / s[-1]
    a_, b_ = P[A + A[:1]], P[B + B[:1]]; INF = 1e9
    # 가장 짧은 대각선들의 합이 되는 길 (동적 계획)
    C = np.linalg.norm(a_[:, None] - b_[None], axis=2) ** 2; W = np.full((la + 1, lb + 1), INF); W[0, 0] = 0; bk = np.zeros((la + 1, lb + 1), int)
    for i in range(la + 1):
        for j in range(lb + 1):
            if i and W[i - 1, j] + C[i, j] < W[i, j]: W[i, j] = W[i - 1, j] + C[i, j]; bk[i, j] = 1
            if j and W[i, j - 1] + C[i, j] < W[i, j]: W[i, j] = W[i, j - 1] + C[i, j]; bk[i, j] = 2
    i, j = la, lb; out = []
    while i or j:
        if bk[i, j] == 1: out.append((A[i % la], A[i - 1], B[j % lb])); i -= 1
        else: out.append((A[i % la], B[j - 1], B[j % lb])); j -= 1
    return out


def fix(look, src=None, write=True, debug=None):
    B, DB, M, rig = load(look); path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read()
    jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); body = raw[8 + jl:]
    if m.get('mouthPatch') or m.get('mouthEdge'): print(look, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; mz = m['mouthZone']; J = rig.IDX['jaw']; cat = look in ('cat', 'siamese', 'bengal')
    rec = np.frombuffer(body[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(body[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    tail = body[nv * 84 + nt * 12:]; uv1 = np.frombuffer(tail, '<f4').reshape(-1, 2).astype(float) if tail else None
    TZ = np.repeat(np.arange(len(m['zones'])), m['zones']); V = rec[:, :3]; BI = np.rint(rec[:, 13:17]).astype(int); BW = rec[:, 17:21]
    # 몸 편 뒤(dogrig BODY_WARP) → 빚은 자리
    wp = rig.warp_p if hasattr(rig, 'warp_p') else (lambda x: x)
    g = np.stack(np.meshgrid(*[np.linspace(*r, 5) for r in ((-.03, .03), (M.y_lip - .03, M.y_lip + .02), (M.z_c - .01, M.z_f + .01))], indexing='ij'), -1).reshape(-1, 3)
    A = np.linalg.lstsq(np.c_[g, np.ones(len(g))], wp(g), rcond=None)[0]; Ai = np.linalg.inv(A[:3].T)
    def inv(y):
        x = (y - A[3]) @ Ai.T
        for _ in range(30): x = x + (y - wp(x)) @ Ai.T
        return x
    nearv = np.linalg.norm(V - wp(np.array([[0, M.y_lip, (M.z_c + M.z_f) / 2]]))[0], axis=1) < .10; Q = V + 9; Q[nearv] = inv(V[nearv]); assert np.abs(wp(Q[nearv]) - V[nearv]).max() < 1e-5
    v, t, f, gr, lo, hi = target(M)
    # 무게·다문 자리 (촘촘한 그물에서)
    U, L, wu, wl, _, _ = M.branches(v); tw = np.where(np.abs(L) < np.abs(U), wl, wu); Ed = edges(t); cv = np.abs(v[:, 0]) > .45 * M.xm
    for _ in range(60): tw = np.where(cv, avg(tw, Ed, len(v)), tw)
    dq = closed(v, tw, M.J, TH); dep = M.closed(dq)
    # 같은 자리 점 하나로
    _, fi, W = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_index=True, return_inverse=True); W = W.ravel(); Tw = W[T]; n = len(fi)
    q0 = Q[fi]; w0 = (BW * (BI == J)).sum(1)[fi]; P0 = opened(q0, w0, M.J, TH); E0 = edges(Tw)
    inb = ((P0 > lo + .004) & (P0 < hi - .004)).all(1)
    lid = np.zeros(n, bool); lid[W[np.array(m['lids']['i'])]] = True; g_ = lid.copy(); g_[E0[lid[E0[:, 1]], 0]] = True; g_[E0[lid[E0[:, 0]], 1]] = True; inb &= ~g_      # 눈꺼풀은 안 건드림
    dist = cKDTree(v).query(P0)[0]; cut = inb & ((dist > .0005) | ((M.out(q0) < .003) & (np.abs(q0[:, 1] - M.ylip(q0[:, 0], q0[:, 2])) < .007)))
    cut |= inb & np.isin(np.arange(n), np.unique(Tw[TZ == mz]))
    for _ in range(2): g_ = cut.copy(); g_[E0[cut[E0[:, 1]], 0]] = True; g_[E0[cut[E0[:, 0]], 1]] = True; cut = g_ & inb
    for tryk in range(8):
        rmT = cut[Tw].any(1); keep = np.nonzero(~rmT)[0]
        lab = connected_components(coo_matrix((np.ones(len(keep) * 2), (np.r_[Tw[keep, 0], Tw[keep, 1]], np.r_[Tw[keep, 1], Tw[keep, 2]])), shape=(n, n)), False)[1]
        lb = lab[Tw[keep, 0]]; cnt = np.bincount(lb); ctr = np.linalg.norm(q0[Tw[keep]].mean(1) - np.array([0, M.y_lip, M.z_f]), axis=1) < .06
        keep = keep[~((cnt[lb] < 200) & ctr)]                                                  # 떠 있는 조각은 버림
        lp = loops(Tw[keep]); 
        if len(lp) == 1 and len(set(lp[0])) == len(lp[0]): break
        for l in lp[1:]: cut[[x_ for x_ in l if inb[x_]]] = True                                                       # 고리가 하나가 될 때까지 넓힘
        x, c_ = np.unique(np.concatenate(lp), return_counts=True); cut[x[c_ > 1]] = True; cut &= inb | (dist < 9) & ~g_
    assert len(lp) == 1, [len(l) for l in lp]
    A_ = lp[0]
    # 조각: 고리에서 1.6mm 안은 비우고 안쪽만
    ring = P0[A_ + A_[:1]]; dens = np.concatenate([np.linspace(ring[i], ring[i + 1], 12)[:-1] for i in range(len(A_))])
    near = cKDTree(dens).query(v)[0] < .0017; ok = ~near[t].any(1); lab = connected_components(coo_matrix((np.ones(ok.sum() * 2), (np.r_[t[ok, 0], t[ok, 1]], np.r_[t[ok, 1], t[ok, 2]])), shape=(len(v),) * 2), False)[1]
    seed = np.abs(dep + DP0).argmin(); 
    lt = lab[t[:, 0]]; want = np.bincount(lab[np.abs(dep + DP0) < .0004]).argmax(); pt = t[ok & (lt == want)]
    u, pt = np.unique(pt, return_inverse=True); pt = pt.reshape(-1, 3); X = v[u]; w = tw[u]; d = dep[u]; q = dq[u]
    lips = np.minimum(np.abs(d + DP0) * 1.0, np.linalg.norm(q - np.c_[q[:, 0], M.ylip(q[:, 0], q[:, 2]), q[:, 2]], axis=1) + np.maximum(0, M.out(q)) + np.maximum(0, -d - .002))
    Lw = .0016 + .0034 * DB.ss(lips, .0040, .012)
    B0 = loops(pt); assert len(B0) >= 1; bd = np.zeros(len(X), bool)
    # 가장자리를 먼저 성기게: 가장자리 점은 fix 로 두되 고리 A 와 비슷한 간격만 남김 → 작은 삼각형은 띠에서 흡수
    for _ in range(20):
        e = np.r_[pt[:, [0, 1]], pt[:, [1, 2]], pt[:, [2, 0]]]; S_ = set(map(tuple, e)); a0 = np.array([a for a, b in S_ if (b, a) not in S_]); x, c_ = np.unique(a0, return_counts=True)
        if (c_ < 2).all(): break
        pt = pt[~np.isin(pt, x[c_ > 1]).any(1)]
        lab = connected_components(coo_matrix((np.ones(len(pt) * 2), (np.r_[pt[:, 0], pt[:, 1]], np.r_[pt[:, 1], pt[:, 2]])), shape=(len(X),) * 2), False)[1]; pt = pt[lab[pt[:, 0]] == np.bincount(lab[pt[:, 0]]).argmax()]
    bd[np.unique(np.concatenate(loops(pt)))] = True; print('  조각 고리', [len(l) for l in loops(pt)])
    X, pt, Lw, _ = coarsen(X, pt, Lw, bd)
    E1 = edges(pt); bl = loops(pt); B_ = bl[0]; assert len(bl) == 1, [len(l) for l in bl]; bd = np.zeros(len(X), bool); bd[B_] = True
    for _ in range(25):
        Y = X + .5 * (avg(X, E1, len(X)) - X); 
        for _k in range(2): Y = Y - gr(Y) * f(Y)[:, None]
        X = np.where(bd[:, None], X, Y)
    kd, kj = cKDTree(np.c_[v, gr(v) * .003]).query(np.c_[X, gr(X) * .003], k=4); k = 1 / (kd + 1e-5); k /= k.sum(1, keepdims=True); w = (tw[kj] * k).sum(1)
    # 꿰맴
    PP = np.r_[P0, X]; st = zipper(PP, A_, [n + b for b in B_]); NT = np.r_[pt + n, np.array(st)]
    qn = np.r_[q0, closed(X, w, M.J, TH)]; wn = np.r_[w0, w]
    # ① 입 안 살빛 경계 자르기: 다물었을 때 분홍이 전보다 더 보이지 않는 깊이로
    import mouth_inside as MI
    D = np.array([[np.sin(x) * np.cos(y), np.sin(y), np.cos(x) * np.cos(y)] for x in np.radians([-60, -30, 0, 30, 60]) for y in np.radians([-30, -10, 10, 30])])
    def seen(P_, T_, sel):
        ar = np.linalg.norm(np.cross(P_[T_[:, 1]] - P_[T_[:, 0]], P_[T_[:, 2]] - P_[T_[:, 0]]), axis=1); o_ = np.zeros(len(T_)); o_[sel] = MI.visible(P_, T_, sel, D, .03)[:] * ar[sel]; return o_
    ctr_ = np.array([0, M.y_lip, M.z_f]); tn_ = np.nonzero(np.linalg.norm(q0[Tw].mean(1) - ctr_, axis=1) < .05)[0]; old = seen(q0, Tw[tn_], np.nonzero(TZ[tn_] == mz)[0]).sum()
    ks = np.nonzero(np.linalg.norm(q0[Tw[keep]].mean(1) - ctr_, axis=1) < .05)[0]; allT = np.r_[NT, Tw[keep][ks]]; vz = seen(qn, allT, np.arange(len(NT)))[:len(NT)]; dn = M.closed(qn)[NT].mean(1)
    for DP in np.arange(.0010, .0025, .0002):
        if vz[dn < -DP].sum() <= max(old, 2e-6): break
    print('  분홍 깊이 %.1fmm, 다물 때 보임 %.1f → %.1f㎟' % (DP * 1e3, old * 1e6, vz[dn < -DP].sum() * 1e6))
    fz = -(M.closed(qn[n:]) + DP); fz = np.r_[np.full(n, -1.), np.where(np.abs(fz) < 6e-5, np.where(fz < 0, -6e-5, 6e-5), fz)]
    cutp = {}; addp = []; T3 = []; Z3 = []
    def sp(i, j):
        i, j = min(i, j), max(i, j)
        if (i, j) not in cutp: cutp[i, j] = len(qn) + len(addp); s = fz[i] / (fz[i] - fz[j]); addp.append((i, j, s))
        return cutp[i, j]
    for a in NT:
        s = fz[a] > 0
        if s.all() or not s.any(): T3.append(tuple(a)); Z3.append(bool(s[0])); continue
        k = int(np.nonzero(s == (s.sum() == 1))[0][0]); x, y, z = a[k], a[(k + 1) % 3], a[(k + 2) % 3]; p, r = sp(x, y), sp(x, z)
        T3 += [(x, p, r), (p, y, z), (p, z, r)]; Z3 += [bool(s[k]), not s[k], not s[k]]
    ij = np.array([(i, j) for i, j, _ in addp]); s = np.array([x[2] for x in addp])[:, None]
    Pn = np.r_[PP, PP[ij[:, 0]] * (1 - s) + PP[ij[:, 1]] * s]; wn = np.r_[wn, wn[ij[:, 0]] * (1 - s[:, 0]) + wn[ij[:, 1]] * s[:, 0]]
    qn = np.r_[qn, closed(Pn[len(PP):], wn[len(PP):], M.J, TH)]; T3 = np.array(T3); Z3 = np.array(Z3)
    print(look, '오린 삼각형', int(nt - len(keep)), '새 삼각형', len(T3), '고리', len(A_), len(B_), '넓힘', tryk)
    if debug is not None: debug.update(q=qn, w=wn, P=Pn, T=T3, Z=Z3, keepT=Tw[keep], keepZ=TZ[keep] == mz, M=M)
    # 새 점 특성: 털·결은 몸 만들기와 같은 식, 뼈 무게(턱 밖)·구역·그림 자리는 가까운 옛 겉살에서
    nn = np.zeros_like(qn); full = np.r_[Tw[keep], T3]; fn = np.cross(qn[full[:, 1]] - qn[full[:, 0]], qn[full[:, 2]] - qn[full[:, 0]])
    fo = np.cross(Pn[full[:, 1]] - Pn[full[:, 0]], Pn[full[:, 2]] - Pn[full[:, 0]]); no = np.zeros_like(qn)
    for k in range(3): np.add.at(no, full[:, k], fo)
    no /= np.linalg.norm(no, axis=1, keepdims=True) + 1e-15
    # 다문 자리 법선 = 벌린 법선을 무게만큼 되돌림 (앱은 뼈 돌림을 무게로 섞음)
    c, s_ = np.cos(TH), np.sin(TH); a11 = 1 + wn * (c - 1); a12 = -wn * s_; det = a11 ** 2 + a12 ** 2
    nn = np.stack([no[:, 0], (a11 * no[:, 1] - a12 * no[:, 2]) / det, (a12 * no[:, 1] + a11 * no[:, 2]) / det], 1); nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-15
    og = DB.grad(M.closed, qn[n:]); ex = M.closed(qn[n:]) > -.0006; nn[n:][ex] = (og / (np.linalg.norm(og, axis=1, keepdims=True) + 1e-12))[ex]          # 겉살은 다문 몸 겉의 법선 (턱 밑 접히는 띠에서 되돌린 법선이 어긋나 밝게 보였음)
    new = np.arange(n, len(qn)); qv, nq = qn[new], nn[new]; lowv = wn[new] > .5
    o = M.out(qv); jk = lowv & (o < -.001)
    if cat or look in ('dog', 'cocker', 'dachshund'): Lf, lg, cb = DB.by_kind(B.fur_fields, qv, nq, 'body', jk)
    Lf = DB.mouth_fur2(M, qv, np.asarray(Lf, float), lowv)
    outz = (TZ != mz) & np.isin(np.arange(nt), np.nonzero(np.linalg.norm(q0[Tw].mean(1), axis=1) < 5)[0]); src_t = np.nonzero(outz & (M.closed(Q[T].mean(1)) > -.0006) & (np.linalg.norm(Q[T].mean(1) - [0, M.y_lip, (M.z_c + M.z_f) / 2], axis=1) < .08))[0]
    good_ = (dist[Tw[src_t]] < .0005).all(1) | (np.abs(Q[T[src_t]].mean(1)[:, 0]) < .5 * M.xm); src_t = src_t[good_] if good_.sum() > 100 else src_t      # 뜯긴 막 조각의 빛깔은 안 씀
    ct = cKDTree(Q[T[src_t]].mean(1))
    # 뼈 무게 (턱 빼고 가까운 여덟 점 평균)
    Wt = np.zeros((nv, 64)); np.add.at(Wt, (np.arange(nv)[:, None].repeat(4, 1), BI), BW); Wt[:, J] = 0; good = np.nonzero(nearv & (Wt.sum(1) > .4))[0]
    dd, jj = cKDTree(Q[good]).query(qv, k=8); k = 1 / (dd + 1e-3); O = (Wt[good[jj]] * k[..., None]).sum(1); O /= O.sum(1, keepdims=True); WN = O * (1 - wn[new])[:, None]; WN[:, J] = wn[new]
    WW = np.zeros((n, 64)); np.add.at(WW, (np.arange(n)[:, None].repeat(4, 1), BI[fi]), BW[fi])
    # 구역
    cen = qn[T3].mean(1); base = [q_[0] for q_ in m.get('zoneShade', []) if len(q_) < 4]; b_of = {q_[0]: q_[1] for q_ in m.get('zoneShade', [])}
    plain = src_t[~np.isin(TZ[src_t], list(b_of))] if b_of else src_t
    bz = TZ[plain][cKDTree(Q[T[plain]].mean(1)).query(cen)[1]]; z3 = np.where(Z3, mz, bz)
    if b_of:
        zz, sh = DB.lip_zones(M, qn, T3, np.where(Z3, mz, bz).astype(int), mz, phil=look != 'cocker'); have = {(q_[1], round(q_[2], 2)): q_[0] for q_ in m['zoneShade'] if len(q_) < 4}
        for a, b, am in sh: z3[zz == a] = have.get((b, round(am, 2)), next((have[k_] for k_ in have if k_[1] == round(am, 2)), b))
        dk = max((q_ for q_ in m['zoneShade'] if len(q_) < 4), key=lambda q_: (q_[2], q_[1] == 0)); z3[~Z3 & ((M.closed(cen) < -.0008) | (M.closed(cen) < -.0003) & (np.abs(cen[:, 1] - M.ylip(cen[:, 0], cen[:, 2])) < .0015)) & (np.abs(cen[:, 1] - M.ylip(cen[:, 0], cen[:, 2])) < .004) & (M.out(cen) < .002)] = dk[0]           # 입술 안쪽 (다물면 안 보임) = 가장 짙은 입술 빛
    # 점 묶기: (용접 점, 무늬 축 또는 그림 조각) 마다 하나
    if uv1 is None:
        fa = np.argmax(np.abs(np.cross(wp(qn[T3[:, 1]]) - wp(qn[T3[:, 0]]), wp(qn[T3[:, 2]]) - wp(qn[T3[:, 0]]))), 1); grp = fa
    else:
        ch = connected_components(coo_matrix((np.ones(nt * 2), (np.r_[T[:, 0], T[:, 1]], np.r_[T[:, 1], T[:, 2]])), shape=(nv, nv)), False)[1]; nst = src_t[ct.query(cen)[1]]; grp = ch[T[nst, 0]]
        for _ in range(3):                                                                     # 외톨이 조각은 이웃 따라
            em = {}
            for i, a in enumerate(T3):
                for k in range(3): em.setdefault((min(a[k], a[(k + 1) % 3]), max(a[k], a[(k + 1) % 3])), []).append(i)
            nb = [[] for _ in T3]
            for l in em.values():
                if len(l) == 2: nb[l[0]].append(grp[l[1]]); nb[l[1]].append(grp[l[0]])
            grp = np.array([max(set(x), key=x.count) if len(x) > 1 and x.count(grp[i]) == 0 else grp[i] for i, x in enumerate(nb)])
    key = {}; vs = []; T4 = np.zeros_like(T3)
    for i, a in enumerate(T3):
        for k in range(3):
            kk = (a[k], grp[i])
            if kk not in key: key[kk] = len(vs); vs.append(kk)
            T4[i, k] = key[kk]
    vi = np.array([a for a, _ in vs]); vg = np.array([b for _, b in vs]); R_ = np.zeros((len(vs), 21)); vp = wp(qn[vi]); isn = vi >= n; oi = fi[np.minimum(vi, n - 1)]
    R_[:, :3] = vp; j_ = np.maximum(vi - n, 0)
    fd = (rig.warp_dir(nq, qv, True), rig.warp_dir(np.asarray(cb, float), qv, False)) if hasattr(rig, 'warp_dir') else (nq, np.asarray(cb, float))
    R_[:, 3:6] = np.where(isn[:, None], fd[0][j_], rec[oi, 3:6]); R_[:, 8:11] = np.where(isn[:, None], fd[1][j_], rec[oi, 8:11])
    R_[:, 11] = np.where(isn, Lf[j_], rec[oi, 11]); R_[:, 12] = np.where(isn, np.asarray(lg)[j_], rec[oi, 12])
    WV = np.where(isn[:, None], WN[j_], WW[np.minimum(vi, n - 1)]); od = np.argsort(-WV, 1)[:, :4]; b4 = np.take_along_axis(WV, od, 1); b4[b4 < .002] = 0; R_[:, 13:17] = od; R_[:, 17:21] = b4 / b4.sum(1, keepdims=True)
    if uv1 is None:
        p = qn[vi]; R_[:, 6:8] = np.where((vg == 0)[:, None], p[:, [1, 2]], np.where((vg == 1)[:, None], p[:, [0, 2]], p[:, [0, 1]])) / .06; nu = None
    else:
        rep = np.median(rec[:, 6:8].sum(1) / np.maximum(uv1.sum(1), 1e-6)); nu = np.zeros((len(vs), 2))
        for g_ in np.unique(vg):
            s = np.nonzero(vg == g_)[0]; tt = src_t[ch[T[src_t, 0]] == g_]; 
            if not len(tt): tt = src_t
            jn = tt[cKDTree(Q[T[tt]].mean(1)).query(qn[vi[s]])[1]]; a, b, c_ = Q[T[jn, 0]], Q[T[jn, 1]], Q[T[jn, 2]]; e1, e2, r = b - a, c_ - a, qn[vi[s]] - a
            d11, d12, d22, d1, d2 = (e1 * e1).sum(1), (e1 * e2).sum(1), (e2 * e2).sum(1), (e1 * r).sum(1), (e2 * r).sum(1); D = d11 * d22 - d12 ** 2 + 1e-18
            be, ga = np.clip((d22 * d1 - d12 * d2) / D, -.3, 1.3), np.clip((d11 * d2 - d12 * d1) / D, -.3, 1.3); hid = M.closed(qn[vi[s]]) < -.0003; be = np.where(hid, 1 / 3, be); ga = np.where(hid, 1 / 3, ga); nu[s] = np.clip(uv1[T[jn, 0]] * (1 - be - ga)[:, None] + uv1[T[jn, 1]] * be[:, None] + uv1[T[jn, 2]] * ga[:, None], 0, 1)
        R_[:, 6:8] = nu * rep
    # 고리 점 법선은 옛 것 그대로. 털: 입 안에만 든 점은 0
    # 합치기 + 안 쓰는 점 빼기
    TT = np.r_[T[keep], T4 + nv]; ZZ = np.r_[TZ[keep], z3]; RR = np.r_[rec, R_]; UU = np.r_[uv1, nu] if uv1 is not None else None
    ins = np.zeros(len(RR), bool); ins[TT[ZZ == mz].ravel()] = True; ous = np.zeros(len(RR), bool); ous[TT[ZZ != mz].ravel()] = True; RR[ins & ~ous, 11] = 0
    od = np.argsort(ZZ, kind='stable'); TT, ZZ = TT[od], ZZ[od]; use = np.zeros(len(RR), bool); use[TT.ravel()] = True; mp = np.cumsum(use) - 1; TT = mp[TT]
    li = np.array(m['lids']['i']); assert use[li].all(), ('눈꺼풀 점이 오려짐', (~use[li]).sum()); m['lids']['i'] = mp[li].tolist()
    RR = RR[use]; UU = UU[use] if UU is not None else None
    # 점 차례: 앱 땅 맞춤(DogRig, 점 수 ÷ 400 마다 하나)이 보는 점이 고치기 전과 같게 — 몸은 그대로인데 디디는 높이가 바뀌지 않도록
    N = len(RR); so, sn = max(1, nv // 400), max(1, N // 400); slot = np.arange(0, N, sn); wantp = rec[np.arange(0, nv, so), :3]; free = np.ones(N, bool); perm = np.full(N, -1)
    def legear(r):                                              # 땅 맞춤에서 빠지는 점 (다리·귀·꼬리 뼈)
        bn = r[np.arange(len(r)), 13 + r[:, 17:21].argmax(1)].astype(int); nm = [q_['n'] for q_ in m['joints']]; return np.array([b_ >= len(nm) or nm[b_][:2] in ('FL', 'FR', 'HL', 'HR') or nm[b_].startswith(('ear', 'tail')) for b_ in bn])
    ex_o = legear(rec)[np.arange(0, nv, so)]; d_, j_ = cKDTree(RR[:, :3]).query(wantp, k=12); pick = []
    for a in np.nonzero(~ex_o & (d_[:, 0] < .0005))[0]:
        for b in j_[a]:
            if free[b]: pick.append(b); free[b] = False; break
    rest_ = np.nonzero(free & legear(RR))[0]; pick = (pick + rest_[np.linspace(0, len(rest_) - 1, max(0, len(slot) - len(pick))).astype(int)].tolist())[:len(slot)]
    perm[slot] = pick; free[:] = True; free[pick] = False; perm[perm < 0] = np.nonzero(free)[0]; back = np.empty(N, int); back[perm] = np.arange(N); assert (np.sort(perm) == np.arange(N)).all()
    RR = RR[perm]; UU = UU[perm] if UU is not None else None; TT = back[TT]; m['lids']['i'] = back[np.array(m['lids']['i'])].tolist()
    # 입 안 덩어리: 아래턱 살 밑으로
    lowf = (ZZ == mz) & ((RR[TT][:, :, 17:21] * (RR[TT][:, :, 13:17] == J)).sum(2).min(1) > .95); C = RR[TT[lowf], :3]; up_ = np.cross(C[:, 1] - C[:, 0], C[:, 2] - C[:, 0])[:, 1] > 0; C = C[up_]
    S = np.concatenate([C.mean(1), C.reshape(-1, 3)] + [(C[:, k] + C[:, (k + 1) % 3]) / 2 for k in range(3)]); m['mouthLowS'] = [m['mouthLowS'][0] * .85, m['mouthLowS'][1] * .4, m['mouthLowS'][2] * .82]; m['mouthLow'][2] -= m['mouthLowS'][2] * .12
    for kc, ks in (('mouthLow', 'mouthLowS'), ('tongue', 'tongueS')):
        c0, r0 = np.array(m[kc]), np.array(m[ks]); e = 1 - ((S[:, 0] - c0[0]) / r0[0]) ** 2 - ((S[:, 2] - c0[2]) / r0[2]) ** 2; g_ = e > 0
        if g_.any():
            up = float((c0[1] + r0[1] * np.sqrt(e[g_]) + .0003 - S[g_, 1]).max())
            if up > 0 or kc == 'mouthLow': m[kc][1] -= up; print('  ', kc, '%.1fmm 내림' % (up * 1000), end='')
    m['nv'], m['nt'] = len(RR), len(TT); m['zones'] = np.bincount(ZZ, minlength=len(m['zones'])).tolist(); m['mouthPatch'] = 1; print('  점', nv, '→', len(RR), '삼각형', nt, '→', len(TT))
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    if write: open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + RR.astype('<f4').tobytes() + TT.astype('<u4').tobytes() + (UU.astype('<f4').tobytes() if UU is not None else b''))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or ('cat', 'bengal', 'dog')): fix(lk)          # 나머지 셋은 mouth_edge.py 로 이미 매끈함 (막이 두드러지면 이쪽으로)
