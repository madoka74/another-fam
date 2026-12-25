#!/usr/bin/env python3
"""입 안쪽 테 빛깔 고르기 (0.14.53) — mouth_edge.py · mouth_patch.py 다음에 한 번. 꼴·무게는 안 바꾸고 빛깔 구역만 바꿈.
 ① 다물면 입술 사이로 비치던 분홍: 분홍 가장자리에서 '다문 몸에서 분홍이 안 보일 깊이'까지를 고른 줄로 잘라 짙은 입술 빛으로 (깊이는 자리마다 재어 정함)
 ② 벌리면 보이는데 털 빛으로 남아 있던 입 안쪽 면(타샤 회색 얼룩): 다물면 안 보이는 면은 모두 같은 짙은 입술 빛, 털 없음
짙은 빛 = 입술 띠 구역 가운데 가장 짙은 것. 빛깔 그림으로 칠한 몸(샴·벵갈)은 입 둘레 가장 짙은 자리의 그림 좌표.
쓰기: python3 tools/mouth_tone.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct, importlib
import numpy as np
from scipy.spatial import cKDTree
from scipy.ndimage import gaussian_filter1d
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
import mouth_inside as MI
from mouth_edge import opened
D = np.array([[np.sin(x) * np.cos(y), np.sin(y), np.cos(x) * np.cos(y)] for x in np.radians([-60, -36, -12, 12, 36, 60]) for y in np.radians([-20, 0, 20, 45])])


def dark_uv(look, rec, uv, near):
    """입 둘레 점 가운데 그림이 가장 짙은 자리 (어른·새끼 그림 모두에서)"""
    from PIL import Image
    s = 0
    for k in ('', '_young'):
        im = np.asarray(Image.open(os.path.join(famload.MODEL, f'{look}_paint{k}.png')).convert('RGB')).astype(float) / 255; h, w_ = im.shape[:2]
        from scipy.ndimage import uniform_filter
        g = uniform_filter(im.max(2), 5); s = s + g[np.clip(((1 - uv[near, 1]) * h).astype(int), 0, h - 1), np.clip((uv[near, 0] * w_).astype(int), 0, w_ - 1)]
    k = int(np.argsort(s)[len(s) // 20]); return uv[near[k]], float(s[k] / 2)


def fix(look):
    famload.setenv(look); import dogrig; importlib.reload(dogrig); J = dogrig.IDX['jaw']; R = dogrig.REST[J]
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('mouthTone'): print(look, '이미 고침'); return
    nv, nt, mz = m['nv'], m['nt'], m['mouthZone']; X = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    tail = b[nv * 84 + nt * 12:]; uv = np.frombuffer(tail, '<f4').reshape(-1, 2).copy() if tail else None
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); V = X[:, :3].astype(float); W = (X[:, 17:21] * (np.rint(X[:, 13:17]) == J)).sum(1).astype(float)
    pink = Z == mz; c = V[T].mean(1); sub = np.nonzero(np.linalg.norm(c - c[pink].mean(0), axis=1) < .05)[0]; Ts = T[sub]
    P = opened(V, W, R, .45); dp = cKDTree(P[np.unique(T[pink])]).query(P[Ts].mean(1))[0]; ci = np.nonzero(pink[sub] | (dp < .012))[0]; cset = set(ci.tolist()); fi_ = ci[~pink[sub][ci]]      # 재 볼 살: 분홍과 그 둘레 8mm
    def look_(Q, i): r_ = np.zeros(len(sub)); r_[i] = MI.visible(Q, Ts, i, D, .2)[:len(i)] if len(i) else 0; return r_
    v0 = look_(V, ci); v6 = np.maximum(*[look_(opened(V, W, R, a), fi_) for a in (.35, .7)])
    ar = np.linalg.norm(np.cross(V[Ts[:, 1]] - V[Ts[:, 0]], V[Ts[:, 2]] - V[Ts[:, 0]]), axis=1) / 2 * 1e6
    lip = [q for q in m.get('zoneShade', []) if len(q) < 4]
    if lip: top = max(q[2] for q in lip); dk = max((q[0] for q in lip if q[2] == top), key=lambda q: int((Z[sub] == q).sum()))
    else: dk = int(np.argmin([sum(q) for q in m['zoneRGB']]))
    duv = None
    if uv is not None: duv, lum = dark_uv(look, X, uv, np.unique(Ts[(~pink)[sub] & (dp < .003)])); print(look, '짙은 자리 밝기 %.2f' % lum, end=' · ')
    # ② 다물면 안 보이고 벌리면 보이는, 분홍과 이어진 쪽의 털 살 (분홍·짙은 테에서 6mm 안)
    hid = ~pink[sub] & (v0 < .12) & (v6 > .02) & (dp < .012)
    if lip: hid |= ~pink[sub] & ~np.isin(Z[sub], [q[0] for q in m['zoneShade']]) & (dp < .0038) & (v6 > .02) & (X[Ts, 11].max(1) < .2 * np.quantile(X[Ts, 11], .9))      # 분홍 바로 곁인데 입술 띠에서 빠져 털 빛이던 것
    dark = np.zeros(nt, bool); dark[sub[hid]] = True
    pt_uv = {}
    if uv is not None:                                              # 털 살인데 그림에서 입 안 분홍을 집던 것
        from PIL import Image
        im = np.asarray(Image.open(os.path.join(famload.MODEL, look + '_paint.png')).convert('RGB')).astype(float); hh, ww = im.shape[:2]
        WB = np.array([(1 / 3, 1 / 3, 1 / 3), (.7, .15, .15), (.15, .7, .15), (.15, .15, .7), (.45, .45, .1), (.45, .1, .45), (.1, .45, .45)])
        def rosy(U3):                                               # 그림에서 분홍을 집나
            u = WB @ U3; q = im[np.clip(((1 - u[:, 1]) * hh).astype(int), 0, hh - 1), np.clip((u[:, 0] * ww).astype(int), 0, ww - 1)]; return bool(((q[:, 0] > 1.3 * q[:, 1]) & (q[:, 2] > .95 * q[:, 1])).any())
        fr = np.nonzero(~pink[sub] & (np.abs(c[sub][:, 1] - m['mouth'][1]) < .012) & (c[sub][:, 2] > m['mouth'][2] - .004))[0]; bad = np.array([rosy(uv[Ts[i]]) for i in fr])
        dn = np.ptp(uv[Ts[fr]], axis=1).max(1) / (np.ptp(V[Ts[fr]], axis=1).max(1) + 1e-9); bad |= dn < .35 * np.median(dn)      # 여러 장이 그림 한 점만 집어 한 빛 덩어리로 도드라지던 것 (벵갈 왼쪽 입꼬리)
        near_ = np.abs(c[sub][fr][:, 1] - m['mouth'][1]) < .008
        # 다물어도 보이는 겉살이면 짙은 한 빛으로 덮지 않고 (새끼는 얼굴 털이 옅어 네모난 얼룩으로 도드라졌음) 맞은편 같은 자리의 털 빛을 가져옴
        g = fr[~bad]; g = g[(v0[g] > .12) | (np.isin(g, ci) == False)]; gt = Ts[g]; ch = connected_components(coo_matrix((np.ones(nt * 2), (np.r_[T[:, 0], T[:, 1]], np.r_[T[:, 1], T[:, 2]])), shape=(nv, nv)), False)[1]
        def take(p3, fl):                                           # 세 점 → 깨끗한 겉살 조각 하나의 그림 좌표
            q3 = p3 * [fl, 1, 1]; k_ = np.argsort(np.linalg.norm(c[sub][g] - q3.mean(0), axis=1))[:12]
            for h0 in dict.fromkeys(ch[gt[k_, 0]].tolist()):
                cand = np.nonzero(ch[gt[:, 0]] == h0)[0]; o_ = np.zeros((3, 2))
                for a_, q_ in enumerate(q3):
                    bst = 9.
                    for t_ in cand[np.argsort(np.linalg.norm(c[sub][g[cand]] - q_, axis=1))[:10]]:
                        A, e1, e2 = V[gt[t_, 0]], V[gt[t_, 1]] - V[gt[t_, 0]], V[gt[t_, 2]] - V[gt[t_, 0]]; be, ga = np.linalg.lstsq(np.stack([e1, e2], 1), q_ - A, rcond=None)[0]
                        b3 = np.clip([1 - be - ga, be, ga], 0, 1); b3 /= b3.sum(); d_ = np.linalg.norm(b3 @ V[gt[t_]] - q_)
                        if d_ < bst: bst = d_; o_[a_] = b3 @ uv[gt[t_]]
                if not rosy(o_) and np.ptp(o_, axis=0).max() < .03: return o_
            return None
        for i in fr[bad & near_]:
            o_ = None
            if (v0[i] >= .12 or i not in cset) and not (rosy(uv[Ts[i]]) and W[Ts[i]].mean() > .5): o_ = take(V[Ts[i]], -1); o_ = take(V[Ts[i]], 1) if o_ is None else o_
            if o_ is None: dark[sub[i]] = dark[sub[i]] or rosy(uv[Ts[i]])
            else: pt_uv[int(sub[i])] = o_; dark[sub[i]] = False
        for i in np.nonzero(pink[sub] & (v0 > .45) & (W[Ts].mean(1) < .5))[0]:   # 다물어도 훤히 보이는 분홍 (윗입술 겉)
            o_ = take(V[Ts[i]], -1); o_ = take(V[Ts[i]], 1) if o_ is None else o_
            if o_ is not None: pt_uv[int(sub[i])] = o_
        print(look, '분홍을 집던 겉살', int((bad & near_).sum()), '→ 털 빛', len(pt_uv), end=' · ')
    # ① 분홍 가장자리에서 잴 깊이
    _, U = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True); U = U.ravel(); n = U.max() + 1
    a = np.zeros(n, bool); a[U[T[pink]].ravel()] = True; b_ = np.zeros(n, bool); b_[U[T[~pink]].ravel()] = True; bd = (a & b_)
    Pu = np.zeros((n, 3)); Pu[U] = P; e = np.concatenate([U[T[pink]][:, [i, (i + 1) % 3]] for i in range(3)]); e = np.unique(np.sort(e[bd[e].all(1)], 1), axis=0)
    line = np.concatenate([Pu[e[:, 0]] * (1 - t) + Pu[e[:, 1]] * t for t in np.linspace(0, 1, 9)]); kt = cKDTree(line); du = kt.query(Pu)[0]
    hs = {}; ps = pink[sub]; vis = ps & (v0 > .01) & (ar * v0 > .002); before = float((v0 * ar * ps).sum()); lowj = W[Ts].mean(1) > .5; f = np.full(n, 9.)
    for low in (True, False):                                      # 위·아래 입술 따로, 좌우 같게
        s = vis & (lowj == low)
        if not s.any(): continue
        gx = np.linspace(0, .03, 61); x = np.abs(P[Ts][s][:, :, 0]); dd = du[U[Ts[s]]].max(1); h = np.zeros(61)
        for i, g in enumerate(gx): k = (x.min(1) - .0025 < g) & (x.max(1) + .0025 > g); h[i] = dd[k].max() if k.any() else 0
        h = np.minimum(gaussian_filter1d(h, 3) + .0003, .005); h[:] = h.max(); hs[low] = h; un = np.unique(U[T[pink]]); wu = np.zeros(n); wu[U] = W
        un = un[(wu[un] > .5) == low]; f[un] = du[un] - np.interp(np.abs(Pu[un, 0]), gx, h)
    f[(f == 9.) & a] = du[(f == 9.) & a] - (.0004 if before > .05 else 0)
    f[np.abs(f) < 1e-4] = 1e-4                                      # 줄이 점 바로 곁을 지나지 않게
    gx = np.linspace(0, .03, 61); P_u = Pu; wm = np.zeros(n); wm[U] = W
    # 자를 자리 (같은 자리 점은 한 번에): 변을 따라 참 깊이로 재고, 이웃한 자리끼리 고르게 — 줄이 삼각형을 따라 울퉁불퉁하지 않게
    tv_, nbr = {}, {}
    if before > .05:
        for t in T[pink]:
            k3 = []
            for q in range(3):
                i, j = sorted((int(U[t[q]]), int(U[t[(q + 1) % 3]])))
                if i == j or (f[i] > 0) == (f[j] > 0): continue
                k3.append((i, j))
                if (i, j) in tv_: continue
                r_ = f[i] / (f[i] - f[j]); lo_ = bool(wm[i] > .5)
                if lo_ in hs and (wm[j] > .5) == lo_:
                    tt = np.linspace(.03, .97, 48); pp = Pu[i] * (1 - tt[:, None]) + Pu[j] * tt[:, None]; g = kt.query(pp)[0] - hs[lo_][0]; s_ = np.sign(g) != np.sign(f[i])
                    if s_.any(): r_ = tt[int(np.argmax(s_))]
                tv_[i, j] = min(.97, max(.03, r_))
            if len(k3) == 2: nbr.setdefault(k3[0], []).append(k3[1]); nbr.setdefault(k3[1], []).append(k3[0])
        at = lambda k: Pu[k[0]] * (1 - tv_[k]) + Pu[k[1]] * tv_[k]
        for _ in range(60):
            nw = {}
            for k, l in nbr.items():
                if len(l) != 2: continue
                e_ = Pu[k[1]] - Pu[k[0]]; g = (at(l[0]) + at(l[1])) / 2; nw[k] = min(.97, max(.03, .5 * tv_[k] + .5 * float((g - Pu[k[0]]) @ e_ / (e_ @ e_ + 1e-15))))
            tv_.update(nw)
    own = []
    nX, nU, T2, Z2, mk, cut = [], [], [], [], [], {}; cnt = nv
    def split(i, j):
        nonlocal cnt
        i, j = min(i, j), max(i, j)
        if (i, j) not in cut:
            t = tv_[U[i], U[j]] if U[i] < U[j] else 1 - tv_[U[j], U[i]]
            y = X[i] * (1 - t) + X[j] * t; y[3:6] /= max(np.linalg.norm(y[3:6]), 1e-6)
            w = np.zeros(64); np.add.at(w, np.rint(X[i, 13:17]).astype(int), X[i, 17:21] * (1 - t)); np.add.at(w, np.rint(X[j, 13:17]).astype(int), X[j, 17:21] * t); o = np.argsort(-w)[:4]; q = w[o]; q[q < .002] = 0
            y[13:17] = o; y[17:21] = q / q.sum(); nX.append(y); cut[i, j] = cnt; cnt += 1
            if uv is not None: nU.append(uv[i] * (1 - t) + uv[j] * t)
        return cut[i, j]
    for i, t in enumerate(T):
        if i in pt_uv: own.append((len(T2), pt_uv[i]))
        if not pink[i] or before < .05: T2.append(tuple(t)); Z2.append(dk if dark[i] else Z[i]); mk.append(dark[i]); continue
        s = f[U[t]] > 0
        if s.all() or not s.any(): T2.append(tuple(t)); Z2.append(mz if s[0] else dk); mk.append(not s[0])
        if s.all() or not s.any():
            if s[0] and i in pt_uv: own.pop()
            elif i in pt_uv: mk[-1] = False
            continue
        q = int(np.nonzero(s == (s.sum() == 1))[0][0]); x, y, z = t[q], t[(q + 1) % 3], t[(q + 2) % 3]; u, v = split(x, y), split(x, z); zx, zo = (mz, dk) if s[q] else (dk, mz)
        T2 += [(x, u, v), (u, y, z), (u, z, v)]; Z2 += [zx, zo, zo]; mk += [zx == dk, zo == dk, zo == dk]
    T2, Z2 = np.array(T2), np.array(Z2)
    if nX: X = np.r_[X, np.array(nX, X.dtype)]; uv = np.r_[uv, np.array(nU, uv.dtype)] if uv is not None else None
    Vn = X[:, :3].astype(float); wn = (X[:, 17:21] * (np.rint(X[:, 13:17]) == J)).sum(1).astype(float); cn = Vn[T2].mean(1); in_ = np.nonzero(np.linalg.norm(cn - c[pink].mean(0), axis=1) < .05)[0]
    pk2 = np.nonzero((Z2[in_] == mz) | (Z2[in_] == dk))[0]; v1 = np.ones(len(in_)); v1[pk2] = MI.visible(Vn, T2[in_], pk2, D, .2); an = np.linalg.norm(np.cross(Vn[T2[in_, 1]] - Vn[T2[in_, 0]], Vn[T2[in_, 2]] - Vn[T2[in_, 0]]), axis=1) / 2 * 1e6
    # 짙은 면의 점: 털 없음 (털 살과 같이 쓰는 점은 그대로), 그림 좌표는 짙은 한 자리 (이음매는 점을 나눔)
    left = (v1 > 0) & (Z2[in_] == mz) & (before > .05); Z2[in_[left]] = dk        # 그래도 남은 작은 점
    N = len(X); after = float((v1 * an * (Z2[in_] == mz)).sum())
    ds = (Z2 == dk) & np.isin(np.arange(len(T2)), in_[v1 < .05]) if lip else np.zeros(len(T2), bool)
    new = np.array(mk, bool); new[in_[left]] = True; ds |= new
    oth = np.zeros(N, bool); oth[T2[~ds & (Z2 != mz)].ravel()] = True; me = np.zeros(N, bool); me[T2[ds].ravel()] = True; X[me & ~oth, 11] = 0
    if uv is not None:
        use = np.zeros(N, bool); use[T2[~new].ravel()] = True; on = np.unique(T2[new]); mp = np.arange(N); sh = on[use[on]]; mp[sh] = N + np.arange(len(sh)); rep = float(np.median(X[:, 6:8].sum(1) / np.maximum(uv.sum(1), 1e-6)))
        X = np.r_[X, X[sh]]; uv = np.r_[uv, uv[sh]]; T2[new] = mp[T2[new]]; q = np.unique(T2[new]); uv[q] = duv; X[q, 6:8] = duv * rep; X[N:, 11] = np.minimum(X[N:, 11], 0)
    if own:                                                         # 겉살 조각: 점을 따로 두고 그림 좌표만 바꿈 (털·결은 그대로)
        rep = float(np.median(X[:, 6:8].sum(1) / np.maximum(uv.sum(1), 1e-6)))
        for k, u3 in own:
            n0 = len(X); y = X[T2[k]].copy(); y[:, 6:8] = u3 * rep; X = np.r_[X, y]; uv = np.r_[uv, u3.astype(uv.dtype)]; T2[k] = [n0, n0 + 1, n0 + 2]
        used = np.zeros(len(X), bool); used[T2.ravel()] = True
    o = np.argsort(Z2, kind='stable'); T2, Z2 = T2[o], Z2[o]; m['nv'], m['nt'] = len(X), len(T2); m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist(); m['mouthTone'] = 1
    print(look, '짙은 구역', dk, '· 다물 때 비치는 분홍 %.2f → %.2f㎟' % (before, after), '· 안쪽 털 빛 면 %.1f㎟ 칠함' % float((ar * hid).sum()), '· 점', nv, '→', len(X), '땅 맞춤 간격', nv // 400, len(X) // 400)
    so, sn, N = max(1, nv // 400), max(1, len(X) // 400), len(X)
    if so != sn:                                                    # 앱 땅 맞춤이 보는 점 (점 수 ÷ 400 마다 하나)을 전과 같게: 간격이 바뀌면 점 차례를 맞춤. 모자란 자리는 높은 점부터 뺌
        want = np.arange(0, nv, so); slot = np.arange(0, N, sn)
        if len(want) > len(slot): want = want[np.sort(np.argsort(X[want, 1], kind='stable')[:len(slot)])]
        else: slot = slot[:len(want)]
        perm = np.full(N, -1); perm[slot] = want; rest = np.setdiff1d(np.arange(N), want); perm[perm < 0] = rest; back = np.empty(N, int); back[perm] = np.arange(N)
        X = X[perm]; uv = uv[perm] if uv is not None else None; T2 = back[T2]; m['lids']['i'] = back[np.array(m['lids']['i'])].tolist()
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + X.astype('<f4').tobytes() + T2.astype('<u4').tobytes() + (uv.astype('<f4').tobytes() if uv is not None else b''))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or ('dog', 'cocker', 'dachshund', 'cat', 'siamese', 'bengal')): fix(lk)
