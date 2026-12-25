#!/usr/bin/env python3
"""벌린 입 가장자리 고르기 (0.14.53) — 몸 파일(.bin)을 읽어 고쳐 씀. mouth_inside.py 다음에 한 번.
앱 화면에서 벌린 입 안 살 가장자리가 삐죽삐죽했음. 까닭 셋, 여섯 종 모두 같음:
 ① 입 안 살(분홍)과 털 살의 경계가 삼각형 변(2~4mm)을 따라 톱니 → 경계를 고른 곡선으로 삼각형을 잘라 나눔
 ② 입꼬리 둘레에서 이웃한 점의 턱 무게가 0 ↔ 1 로 뛰는 곳이 있어, 벌리면 그 삼각형만 길게 늘어나 조각이 매달림 → 뛰는 곳 둘레만 무게를 고르게
 ③ 입 안 벽이 울퉁불퉁 → 입 안에만 든 점을 벌린 자세에서 고르게 펴 다문 자리로 되돌림 (다문 얼굴은 그대로)
종마다 적은 값 없음. 쓰기: python3 tools/mouth_edge.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
import mouth_inside as MI


def rotx(q, th):
    c, s = np.cos(th), np.sin(th)
    return np.stack([q[:, 0], q[:, 1] * c - q[:, 2] * s, q[:, 1] * s + q[:, 2] * c], 1)


def opened(V, w, R, th):
    q = V - R
    return V + (rotx(q, th) - q) * w[:, None]


def closed(P, w, R, th):
    """opened 의 거꾸로 (무게 섞음)"""
    A = 1 + w * (np.cos(th) - 1); B = w * np.sin(th); d = A * A + B * B; q = P - R
    return np.stack([q[:, 0], (A * q[:, 1] + B * q[:, 2]) / d, (A * q[:, 2] - B * q[:, 1]) / d], 1) + R


def fix(look, src=None, write=True):
    famload.setenv(look)
    import importlib, dogrig; importlib.reload(dogrig)
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read()
    jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); body = raw[8 + jl:]
    if m.get('mouthEdge'): print(look, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; mz = m['mouthZone']; J = dogrig.IDX['jaw']; R = dogrig.REST[J]
    rec = np.frombuffer(body[:nv * 84], '<f4').reshape(nv, 21).astype(float)
    T = np.frombuffer(body[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); tail = body[nv * 84 + nt * 12:]
    uv1 = np.frombuffer(tail, '<f4').reshape(-1, 2).astype(float) if tail else None
    assert uv1 is None or len(uv1) == nv, len(tail)
    TZ = np.repeat(np.arange(len(m['zones'])), m['zones'])
    # ⓪ 몸에서 떨어져 입꼬리 곁에 떠 있던 작은 조각(코카 두 개)은 뺌 — 귀는 따로 된 큰 조각이라 남음
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    _, W = np.unique(np.round(rec[:, :3] / 2e-6).astype(np.int64), axis=0, return_inverse=True); t0 = W.ravel()[T]
    lab = connected_components(coo_matrix((np.ones(nt * 2), (np.r_[t0[:, 0], t0[:, 1]], np.r_[t0[:, 1], t0[:, 2]])), shape=(t0.max() + 1,) * 2), False)[1][t0[:, 0]]
    far = np.linalg.norm(rec[T, :3].mean(1) - np.array(m['mouth']), axis=1) > .035
    ok = (np.bincount(lab)[lab] >= 200) | far
    if not ok.all(): print(look, '떠 있던 조각 삼각형', int((~ok).sum()), '뺌', end=' · '); T, TZ = T[ok], TZ[ok]; nt = len(T)
    V = rec[:, :3]; BI = np.rint(rec[:, 13:17]).astype(int); BW = rec[:, 17:21]
    # 같은 자리 점(무늬 좌표 이음매) 하나로
    _, first, W = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_index=True, return_inverse=True); W = W.ravel(); n = len(first)
    p0 = V[first]; jw = (BW * (BI == J)).sum(1); w0 = jw[first]; Tw = W[T]
    mp, ms = np.array(m['mouth']), np.array(m['mouthS'])
    c = p0[Tw].mean(1); M0 = TZ == mz
    ext = np.abs(c[M0]).max(0)[0] + .008
    near = (np.abs(c[:, 0]) < ext) & (c[:, 2] > c[M0, 2].min() - .008) & (c[:, 1] > c[M0, 1].min() - .010) & (c[:, 1] < c[M0, 1].max() + .010)
    E = np.concatenate([Tw[near][:, [0, 1]], Tw[near][:, [1, 2]], Tw[near][:, [2, 0]]]); E = np.unique(np.sort(E, 1), axis=0); E = E[E[:, 0] != E[:, 1]]
    a, b = E.T
    def avg(x, k):
        """이웃 평균 (변 무게 k)"""
        s = np.zeros((n,) + x.shape[1:]); d = np.zeros(n)
        kk = k.reshape(-1, *[1] * (x.ndim - 1))
        np.add.at(s, a, x[b] * kk); np.add.at(s, b, x[a] * kk); np.add.at(d, a, k); np.add.at(d, b, k)
        ok = d > 0; r = x.copy(); r[ok] = s[ok] / d[ok].reshape(-1, *[1] * (x.ndim - 1)); return r
    one = np.ones(len(E)); inner = np.zeros(n, bool); inner[Tw[M0].ravel()] = True; outer = np.zeros(n, bool); outer[Tw[~M0].ravel()] = True
    # ② 무게: 벌리면(0.7) 4mm 넘게 늘어나거나 무게가 크게 뛰는 변 둘레
    def strain(w):
        P = opened(p0, w, R, .7); return np.linalg.norm(P[a] - P[b], axis=1) - np.linalg.norm(p0[a] - p0[b], axis=1)
    w = w0.copy(); s0 = strain(w); k = 1 / (np.linalg.norm(p0[a] - p0[b], axis=1) + 5e-4)
    for it_ in range(400):                                        # 늘어나는 변의 두 끝만, 다 풀릴 때까지 조금씩 (벌린 폭은 그대로)
        bad = strain(w) > .0020
        if not bad.any(): break
        free = np.zeros(n, bool); free[a[bad]] = True; free[b[bad]] = True
        if it_ > 100 and it_ % 4 == 0: g = free.copy(); g[a[free[b]]] = True; g[b[free[a]]] = True; free = g
        w = np.where(free, .6 * w + .4 * avg(w, k), w)
    # ③ 입 안에만 든 점: 벌린 자세(0.45)에서 고르게
    # 다물면 어디서도 안 보이는 털 살(볼 안쪽 접힘)도 같이 — 벌리면 조각으로 매달려 보이던 것. 더 세게 펴 둘레에 붙임
    P = opened(p0, w, R, .45); io = inner & ~outer
    D = np.array([[np.sin(x) * np.cos(y), np.sin(y), np.cos(x) * np.cos(y)] for x in np.radians([-90, -65, -40, -15, 15, 40, 65, 90]) for y in np.radians([-50, -20, 10, 40])])
    sub = np.nonzero(near)[0]; vis = MI.visible(p0, Tw[sub], np.arange(len(sub)), D, .04)
    v0a = vis * np.linalg.norm(np.cross(p0[Tw[sub][:, 1]] - p0[Tw[sub][:, 0]], p0[Tw[sub][:, 2]] - p0[Tw[sub][:, 0]]), axis=1)
    vop = MI.visible(opened(p0, w, R, .6), Tw[sub], np.arange(len(sub)), D, .04)
    hid = (vis < .12) & (vop > vis + .12)
    # 벌리면 위를 보고 눕는 입꼬리 아래 턱 (다물 때는 옆·아래를 봄): 입 안 쪽 살로 — 털 살로 두면 밝은 조각으로 도드라짐
    q6 = opened(p0, w, R, .6)[Tw[sub]]; nn6 = np.cross(q6[:, 1] - q6[:, 0], q6[:, 2] - q6[:, 0]); nn6 /= np.linalg.norm(nn6, axis=1, keepdims=True) + 1e-15
    wt = w[Tw[sub]].mean(1); dm = np.zeros(n) + 9; dm[inner] = 0
    for _ in range(3): g = dm.copy(); np.minimum.at(g, a, dm[b] + 1); np.minimum.at(g, b, dm[a] + 1); dm = g
    hid |= (nn6[:, 1] > .25) & (wt > .1) & (wt < .97) & (dm[Tw[sub]].min(1) <= 2) & (vop > .2) & (vis < .62)
    M0[sub[hid]] = True          # 다물면 안 보이고 벌리면 보이는 살은 모두 입 안 살빛 (볼 안쪽까지 — 아래에서 펴서 조각으로 안 매달림)
    inner[:] = False; inner[Tw[M0].ravel()] = True; outer[:] = False; outer[Tw[~M0].ravel()] = True; io = inner & ~outer
    seen = np.zeros(n, bool); seen[Tw[sub][vis > .03].ravel()] = True
    fold = np.zeros(n, bool); fold[Tw[sub].ravel()] = True; edge = np.zeros(n, bool); edge[Tw[~near].ravel()] = True; fold &= ~seen & ~edge & ~io
    for i in range(40): P = np.where(fold[:, None], .4 * P + .6 * avg(P, one), P)
    # 입술 테두리 두 줄: 벌린 자세에서 고르게 펴되 다문 자리에서는 0.8~3mm(둘레 털 길이만큼)까지만 옮김 (다문 얼굴 그대로)
    rim = inner & outer & ~edge
    for _ in range(2): g = rim.copy(); g[a[rim[b]]] = True; g[b[rim[a]]] = True; rim = g
    rim &= ~edge & ~io & ~fold
    lim = np.zeros(n); np.maximum.at(lim, W, rec[:, 11])
    for _ in range(4): g = lim.copy(); np.maximum.at(g, a, lim[b]); np.maximum.at(g, b, lim[a]); lim = g
    lim = np.where(io, .0012, np.where(fold, .0040, np.clip(.8 * lim, .0008, .0030)))[:, None]
    corner = np.zeros(n, bool); bad = s0 > .0018; corner[a[bad]] = True; corner[b[bad]] = True      # 입꼬리에서 늘어나던 자리: 조각이 매달리던 곳이라 납작하게
    for _ in range(2): g = corner.copy(); g[a[corner[b]]] = True; g[b[corner[a]]] = True; corner = g
    al = rim | io | fold
    for i in range(80):                                          # 넣었다 뺐다(Taubin): 톱니만 없애고 턱이 줄어들지 않게
        t = np.where(corner, .5, .5 if i % 2 == 0 else -.52)[:, None]
        P = np.where(al[:, None], P + t * (avg(P, one) - P), P)
        d = closed(P, w, R, .45) - p0; l = np.linalg.norm(d, axis=1, keepdims=True); d *= np.minimum(1, lim / np.maximum(l, 1e-9))
        P = np.where(al[:, None], opened(p0 + d, w, R, .45), P)
    io = io | fold | rim
    p1 = p0.copy(); p1[io] = closed(P, w, R, .45)[io]
    print(look, '접힌 점', int(fold.sum()), '늘어남 4mm 넘는 변', int((s0 > .004).sum()), '→', int((strain(w) > .004).sum()), '· 무게 고친 점', int((np.abs(w - w0) > .02).sum()), end=' · ')
    # ① 경계: 삼각형마다 0/1 을 점으로 모아 이웃끼리 고르게 → 절반 줄
    ar = np.linalg.norm(np.cross(p0[Tw[:, 1]] - p0[Tw[:, 0]], p0[Tw[:, 2]] - p0[Tw[:, 0]]), axis=1) + 1e-12
    num = np.zeros(n); den = np.zeros(n)
    for q in range(3): np.add.at(num, Tw[:, q], ar * M0); np.add.at(den, Tw[:, q], ar)
    f = num / np.maximum(den, 1e-15)
    for _ in range(8): f = .5 * f + .5 * avg(f, one)
    # 다문 얼굴에서 분홍이 전보다 더 보이지 않을 때까지 줄을 안으로 들임
    v1 = MI.visible(p1, Tw[sub], np.arange(len(sub)), D, .04) * ar[sub]; old_ = float((v0a * (TZ[sub] == mz)).sum()); fm = f[Tw[sub]].mean(1)
    # 입꼬리(머리·턱을 섞어 따르는 살)는 벌릴 때 조각으로 드러나는 곳이라 넉넉히, 앞 입술은 다문 얼굴에 맞춰
    cn = np.clip(5 * w * (1 - w), 0, 1)
    for _ in range(4): cn = np.maximum(cn, avg(cn, one))
    ct = cn[Tw[sub]].mean(1); fr = ct < .5
    for thr in np.arange(.33, .95, .02):
        if (v1 * (fm > thr) * fr).sum() <= float((v0a * (TZ[sub] == mz) * fr).sum()) * 1.1 + 1e-7: break
    print('줄 %.2f 다물 때 보이는 분홍 %.1f → %.1f㎟' % (thr, old_ * 1e6, (v1 * (fm > thr)).sum() * 1e6), end=' · ')
    f = f - (thr + (min(thr, .36) - thr) * cn); f[np.abs(f) < .02] = .02 * np.where(f[np.abs(f) < .02] < 0, -1, 1)      # 점 바로 곁을 지나는 얇은 조각이 안 생기게
    # 점 값 되돌려 쓰기
    V = V + (p1 - p0)[W]; dw = np.abs(w - w0)[W] > 1e-6; nw = w[W]
    Wt = np.zeros((nv, 64)); np.add.at(Wt, (np.arange(nv)[:, None].repeat(4, 1), BI), BW)
    oth = Wt.copy(); oth[:, J] = 0; so = oth.sum(1); hd = dogrig.IDX['head']
    empty = so < 1e-4; oth[empty, hd] = 1; so = oth.sum(1)
    Wt[dw] = (oth / so[:, None] * (1 - nw)[:, None])[dw]; Wt[dw, J] = nw[dw]
    fv = f[W]
    cnt = nv; cut = {}; T2 = []; Z2 = []
    nx = [[], [], []]
    zn = np.where(M0, -1, TZ)                                   # 분홍에서 털 살로 바뀌는 조각의 구역: 곁 삼각형 것
    et = {}
    for i in np.nonzero(near)[0]:
        for q in range(3): et.setdefault(tuple(sorted((Tw[i, q], Tw[i, (q + 1) % 3]))), []).append(i)
    for _ in range(12):
        z_ = zn.copy()
        for l in et.values():
            for i in l:
                if zn[i] < 0:
                    for j in l:
                        if zn[j] >= 0: z_[i] = zn[j]
        zn = z_
    com = int(np.bincount(TZ[near & ~M0]).argmax()); zn[zn < 0] = com
    # 입꼬리 둘레 털 살은 입술 빛 띠로 (입 안에서 멀어질수록 옅게, 앞 입술과 같은 세 단계), 털은 짧게 — 벌리면 위를 보며 흰 뭉치로 도드라졌음
    Po = opened(p1, w, R, .45); pk = f > 0; bd = np.unique(np.concatenate([a[pk[a] != pk[b]], b[pk[a] != pk[b]]])); bd = bd[pk[bd]]
    from scipy.spatial import cKDTree
    kt = cKDTree(Po[bd]); dv = kt.query(Po)[0]; dt = kt.query(Po[Tw].mean(1))[0]; wt = w[Tw].mean(1); cr = near & (wt > .03) & (wt < .97)
    lip = [q for q in m.get('zoneShade', []) if len(q) < 4]
    for lo, hi, k_ in ((0, .0020, 0), (.0020, .0036, 1), (.0036, .0052, 2)):
        am = sorted({q[2] for q in lip}, reverse=True)
        if k_ < len(am):
            zz = max((q[0] for q in lip if q[2] == am[k_]), key=lambda q: int(((TZ == q) & near).sum()))
            zn[cr & (dt >= lo) & (dt < hi)] = zz
            if k_ == 1: zn[near & ~cr & (dt < .0014)] = zz
    fs = ((dv < .006) & (w > .03) & (w < .97))[W]; rec = rec.copy(); rec[fs, 11] = np.minimum(rec[fs, 11], .0012 + 1.2 * np.maximum(0, dv[W][fs] - .002))
    def split(i, j):
        nonlocal cnt
        i, j = (i, j) if i < j else (j, i)
        if (i, j) not in cut:
            t = fv[i] / (fv[i] - fv[j]); cut[i, j] = cnt; cnt += 1; nx[0].append(i); nx[1].append(j); nx[2].append(t)
        return cut[i, j]
    for i in range(nt):
        t = T[i]
        if not near[i]: T2.append(t); Z2.append(TZ[i]); continue
        s = fv[t] > 0
        if s.all() or not s.any(): T2.append(t); Z2.append(mz if s[0] else zn[i]); continue
        q = int(np.nonzero(s == (s.sum() == 1))[0][0]); x, y, z = t[q], t[(q + 1) % 3], t[(q + 2) % 3]      # x 혼자 다른 쪽
        u, v = split(x, y), split(x, z); zx, zo = (mz, zn[i]) if s[q] else (zn[i], mz)
        T2.append((x, u, v)); Z2.append(zx); T2 += [(u, y, z), (u, z, v)]; Z2 += [zo, zo]
    rows = [np.concatenate([V, rec[:, 3:13]], 1)]
    i, j, t = np.array(nx[0], int), np.array(nx[1], int), np.array(nx[2])[:, None]
    X = np.concatenate([rows[0], rows[0][i] * (1 - t) + rows[0][j] * t]); Wt = np.concatenate([Wt, Wt[i] * (1 - t) + Wt[j] * t])
    if uv1 is not None: uv1 = np.concatenate([uv1, uv1[i] * (1 - t) + uv1[j] * t])
    T2 = np.array(T2); Z2 = np.array(Z2); o = np.argsort(Z2, kind='stable'); T2, Z2 = T2[o], Z2[o]; N = len(X)
    # 법선: 옮긴 점·새 점 둘레는 다시 (같은 자리 점은 같이)
    _, W2 = np.unique(np.round(X[:, :3] / 2e-6).astype(np.int64), axis=0, return_inverse=True); W2 = W2.ravel()
    fn = np.cross(X[T2[:, 1], :3] - X[T2[:, 0], :3], X[T2[:, 2], :3] - X[T2[:, 0], :3]); nn = np.zeros((W2.max() + 1, 3))
    for q in range(3): np.add.at(nn, W2[T2[:, q]], fn)
    nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-15
    ch = np.zeros(N, bool); ch[:nv] = io[W]; X[ch, 3:6] = nn[W2[ch]]
    l = np.linalg.norm(X[nv:, 3:6], axis=1, keepdims=True); X[nv:, 3:6] /= np.maximum(l, 1e-6)
    ins = np.zeros(N, bool); ins[T2[Z2 == mz].ravel()] = True; ous = np.zeros(N, bool); ous[T2[Z2 != mz].ravel()] = True
    X[ins & ~ous, 11] = 0
    o = np.argsort(-Wt, 1)[:, :4]; bw = np.take_along_axis(Wt, o, 1); bw[bw < .002] = 0; bw /= bw.sum(1, keepdims=True)
    out = np.concatenate([X, o, bw], 1).astype('<f4'); same = ~dw & ~io[W]; out[:nv][same] = rec[same].astype('<f4'); keep = np.nonzero(same)[0]; out[keep, 11] = X[keep, 11]
    m['mouthLowS'] = [m['mouthLowS'][0] * .85, m['mouthLowS'][1] * .4, m['mouthLowS'][2] * .82]; m['mouthLow'][2] -= m['mouthLowS'][2] * .12                                    # 입바닥 덩어리는 얇게 (내려도 턱 밑으로 안 나오게)
    # ④ 입바닥·혀 덩어리: 아래턱 살을 뚫고 얼룩처럼 비치지 않게 살 밑으로 내림 (혀는 내밀 때 앱이 올림)
    fl = (Z2 == mz) & (w[W][np.minimum(T2, nv - 1)].min(1) > .95) & (fn[:, 1] > 0)
    C = X[T2[fl], :3]; S = np.concatenate([C.mean(1), C.reshape(-1, 3)] + [(C[:, q] + C[:, (q + 1) % 3]) / 2 for q in range(3)])
    for kc, ks in (('mouthLow', 'mouthLowS'), ('tongue', 'tongueS')):
        c0, r0 = np.array(m[kc]), np.array(m[ks]); e = 1 - ((S[:, 0] - c0[0]) / r0[0]) ** 2 - ((S[:, 2] - c0[2]) / r0[2]) ** 2; g = e > 0
        if g.any():
            up = float((c0[1] + r0[1] * np.sqrt(e[g]) + .0003 - S[g, 1]).max())
            if up > 0 or kc == 'mouthLow': m[kc][1] -= up; print(kc, '%.1fmm 내림' % (up * 1000), end=' · ')      # 입바닥 윗면 = 살 바로 밑 (앱이 혀를 이 높이로 올림)
    m['nv'], m['nt'] = N, len(T2); m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist(); m['mouthEdge'] = 1
    print('점', nv, '→', N, '삼각형', nt, '→', len(T2), '입 안', int(M0.sum()), '→', m['zones'][mz])
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    if write: open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + out.tobytes() + T2.astype('<u4').tobytes() + (uv1.astype('<f4').tobytes() if uv1 is not None else b''))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or ('cocker', 'dachshund', 'siamese')): fix(lk)          # 페르시안·벵갈·말티즈는 mouth_patch.py
