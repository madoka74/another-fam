#!/usr/bin/env python3
"""입을 W 꼴로, 벵갈·샴 턱을 짧고 둥글게, 말티즈 턱을 앞으로 (0.14.72, 형선님 12/28 '인중까지 포함해서 W 형태 · 곡률 방향이 반대 · 다부져 보여야').
까닭: 0.14.41 의 八 자(가운데가 가장 높고 옆으로 곧게 내려감)라 입꼬리가 가운데보다 3~11mm 낮아 처진 입으로 보였음. 벵갈은 코 밑에서 입까지가 13mm (실제 사진 비율로는 7~8mm).
몸 그물의 점·삼각형·무게·빛깔은 그대로 두고 코 아래 살의 자리만 매끈하게 옮김 — 위아래 입술이 같은 식으로 움직여 맞물림이 그대로 (틈·비침이 새로 생기지 않음).
mouth_*.py 다음, eye_*.py 앞에 한 번. 쓰기: python3 tools/face_shape.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct, importlib
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
from scipy.spatial import cKDTree
import mouth_inside as MI
import eyelids as EL
ss = EL.ss
# mm. W 꼴: 가장 낮은 곳 자리 xl · 가운데보다 낮은 만큼 dl · 입꼬리 자리 xc · 입꼬리 높이 hc(가운데보다)
# lip·chin: 가운데 입술 선·턱 끝을 올림 · wide: 코 밑 볼·턱을 넓힘(비율) · jawz: 아래턱을 앞으로 · up·dn: 입꼬리 올림이 위·아래로 이어지는 폭
LOOKS = {'dog': dict(xl=8.5, dl=2.8, xc=21, hc=.6, lip=0, chin=0, wide=0, jawz=4.0, trim=.45, up=17, dn=15),
         'cocker': dict(xl=8.5, dl=2.8, xc=18, hc=.3, lip=0, chin=0, wide=0, jawz=0, up=17, dn=15),
         'dachshund': dict(xl=4, dl=1.1, xc=7.5, hc=.2, lip=0, chin=0, wide=0, jawz=0, up=11, dn=10),
         'cat': dict(xl=5.5, dl=2.8, xc=13, hc=.2, trim=.82, tup=.010, lip=1.5, chin=2.5, wide=0, jawz=0, ftap=(.27, .50), fl=.25, tuckin=.4, up=20, dn=15),
         'siamese': dict(xl=4.2, dl=2.2, xc=9.5, hc=.3, lip=.3, chin=3.0, wide=.20, jawz=0, ball=1.2, tuck=0, ftap=(.38, .66), fl=.5, up=11, dn=11),
         'bengal': dict(xl=4.8, dl=2.6, xc=10.5, hc=.5, lip=5.0, chin=4.5, wide=.08, jawz=0, ball=2.0, tuck=0, ftap=(.55, .95), up=24, dn=16)}


def lip_curve(m, V, T, w):
    """지금 다문 입술 선: |x| 마다 겉으로 보이는 아래턱 살의 가장 높은 곳 → 매끈한 곡선 (m)"""
    mo = np.array(m['mouth']); s = np.nonzero(np.linalg.norm(V[T].mean(1) - mo, axis=1) < .06)[0]
    D = np.array([[np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)] for a in (-1.2, -.6, 0, .6, 1.2) for e in (-.5, 0, .3)])
    vis = MI.visible(V, T[s], np.arange(len(s)), D, .05); t = T[s[vis > .12]]; c = V[t].mean(1); ww = w[t].mean(1); X = []; Y = []
    for x0 in np.arange(0, .030, .0015):
        k = (np.abs(c[:, 0]) >= x0) & (np.abs(c[:, 0]) < x0 + .0025) & (ww > .6)
        if k.sum() > 1: X.append(x0 + .00125); Y.append(c[k, 1].max())
    X, Y = np.array(X), np.array(Y); p = np.polyfit(np.r_[X, -X], np.r_[Y, Y], 4)
    return lambda x: np.polyval(p, np.minimum(np.abs(x), X[-1])), X[-1]


def warp(look, m, cur, xe, P, piv):
    """머리 쉬는 자리의 점 → 옮긴 자리 (아래턱 앞으로는 따로)"""
    u = 1e-3; ny = m['nose'][1] - m['noseS'][1] * (.75 if m.get('kind') == 'cat' else 1.); nz = m['nose'][2]; y0 = float(cur(0.)); ch = P['chinY']
    ky = np.array([-1., ch - .040, ch, y0, ny, 1.]); kd = np.array([0, 0, P['chin'] * u, P['lip'] * u, 0, 0])
    from scipy.interpolate import PchipInterpolator
    mid = PchipInterpolator(ky, kd)

    def W(x):
        a = np.minimum(np.abs(x), P['xc'] * u); l, d, c, h = P['xl'] * u, P['dl'] * u, P['xc'] * u, P['hc'] * u
        return np.where(a < l, -d * (1 - ((a - l) / l) ** 2), -d + (d + h) * ((a - l) / (c - l)) ** 2)

    def f(p, deep=0.):
        p = np.asarray(p, float); x, y, z = p.T
        back = ss(z, piv[2] - .012, piv[2] + .012)                       # 목·뺨 뒤는 그대로
        yl = cur(np.minimum(np.abs(x), P['xc'] * u)); d1 = W(x) - (yl - y0); e = y - yl; side = 1 - ss(np.abs(x), max(xe, P['xc'] * u) + .004, max(xe, P['xc'] * u) + .022)
        v = np.where(e > 0, 1 - ss(e, .0008, P['up'] * u), 1 - ss(-e, .0015, P['dn'] * u))
        d1 = d1 * (1 - deep) + deep * np.minimum(d1, -P['dl'] * u * (1 - .35 * ss(np.abs(x), .3 * P['xc'] * u, P['xc'] * u)))      # 입바닥은 W 를 따르지 않고 낮고 고르게 (벌리면 혀가 가운데서 접혀 보이지 않게)
        dy = mid(y) * (1 - ss(np.abs(x), .020, .045)) + d1 * v * side
        b = np.exp(-((y - (y0 - .004)) / .012) ** 2) * (1 - ss(np.abs(x), .024, .045))
        q = p.copy(); q[:, 1] += back * dy; q[:, 0] *= 1 + back * P['wide'] * b
        return q
    f.W = W; f.y0 = y0 + float(mid(y0))
    return f



def bag_fit(m, X, N, T, w, pink):
    """입바닥·혀 덩어리: 입바닥 살 바로 밑에 두되 (다물 때·벌릴 때 얼룩으로 비치지 않게) 턱 겉살 밖으로 나오지 않을 만큼 작게"""
    a = np.arange(0, 2 * np.pi, .3); b = np.arange(-1.4, 1.5, .28); A, B = np.meshgrid(a, b); D = np.stack([np.cos(B) * np.cos(A), np.sin(B), np.cos(B) * np.sin(A)], -1).reshape(-1, 3)
    fn = np.cross(X[T[:, 1]] - X[T[:, 0]], X[T[:, 2]] - X[T[:, 0]]); fl = pink & (w[T].min(1) > .9) & (fn[:, 1] > 0); C = X[T[fl]]; S = np.concatenate([C.mean(1), C.reshape(-1, 3)] + [(C[:, q] + C[:, (q + 1) % 3]) / 2 for q in range(3)])
    ot = ~pink & (w[T].min(1) > .5) & (fn[:, 1] < .3 * np.linalg.norm(fn, axis=1)); O = X[T[ot]].mean(1); On = fn[ot] / (np.linalg.norm(fn[ot], axis=1, keepdims=True) + 1e-15); kt = cKDTree(O)
    for kc, ks in (('mouthLow', 'mouthLowS'), ('tongue', 'tongueS')):
        c0, r0 = np.array(m[kc]), np.array(m[ks]); k = 1.
        while k > .3:
            r = r0 * [k ** .5, k, k ** .5]; c = c0.copy(); e = 1 - ((S[:, 0] - c[0]) / r[0]) ** 2 - ((S[:, 2] - c[2]) / r[2]) ** 2; g = e > 0
            if g.any(): c[1] -= float((c[1] + r[1] * np.sqrt(e[g]) + .0003 - S[g, 1]).max())
            P = c + D * r; j = kt.query(P)[1]
            if (((P - O[j]) * On[j]).sum(1) < -.0004).all(): break
            k *= .92
        m[kc] = [round(float(q), 6) for q in c]; m[ks] = [round(float(q), 6) for q in r]; print('  ', kc, '크기 %.2f 배, 높이 %.1fmm' % (k, (c[1] - c0[1]) * 1e3))


def fix(look, src=None, dst=None):
    P = dict(LOOKS[look]); path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('faceShape'): print(look, '이미 고침'); return
    famload.setenv(look); import dogrig; importlib.reload(dogrig); J = dogrig.IDX['jaw']; piv = dogrig.REST[J]
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    V, N = rec[:, :3].astype(float), rec[:, 3:6].astype(float); w = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J)).sum(1).astype(float)
    nm = [j['n'] for j in m['joints']]; bi = np.rint(rec[:, 13:17]).astype(int); hd = np.isin(bi, [nm.index(q) for q in ('head', 'jaw', 'neck')]); hw = (rec[:, 17:21] * hd).sum(1)
    P['chinY'] = float(V[(w > .8), 1].min()); cur, xe = lip_curve(m, V, T, w); f = warp(look, m, cur, xe, P, piv); s = hw > .3
    # 입바닥: 아래턱의 입 안 살 가운데 입술 테두리에서 안으로 들어간 만큼 (0 테두리 ~ 1 속)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); mz = m['mouthZone']; _, U = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True); U = U.ravel(); n = U.max() + 1
    a = np.zeros(n, bool); a[U[T[Z == mz]].ravel()] = True; o = np.zeros(n, bool); o[U[T[Z != mz]].ravel()] = True; rim = np.unique(np.nonzero((a & o)[U])[0]); inn = (a & ~o)[U] & (w > .6)
    deep = np.zeros(nv); deep[inn] = ss(cKDTree(V[rim]).query(V[inn])[0], .0002, .0035)
    X = f(V, deep); X0 = f(V); od = cKDTree(X0[(w > .6) & ~inn & ~np.isin(np.arange(nv), rim)]).query(X0)[0]      # 입바닥을 내리는 만큼은 턱 겉살까지 거리의 .4 까지 (턱 밑으로 비치지 않게)
    X[:, 1] = np.maximum(X[:, 1], X0[:, 1] - .4 * np.maximum(0, od - .0008))
    X = V + (X - V) * ss(hw, .1, .7)[:, None]; X[:, 2] += P['jawz'] * 1e-3 * np.clip(w, 0, 1)
    # 0.14.77 (형선님 12/28 13:23 '아래 입은 일자, 위 입은 W, 위 입이 아래 입을 덮어서 닫고 있을 때만 W'): 아랫입술 테두리는 거의 곧은 선까지 올리고, 올린 만큼 안으로 물려 윗입술 두 둥근 살이 앞에서 덮게.
    # 벌리면 위는 W, 아래는 일자 (전엔 아래도 W 라 톱니가 맞물린 것처럼 보였음). 윗입술은 그대로라 다문 꼴도 그대로
    c_ = P['xc'] * 1e-3; ax = np.abs(X[:, 0]); lk = ss(w, .5, .92) * (1 - ss(ax, c_ * 1.0, c_ * 1.35)) * (X[:, 2] > piv[2] + .008); am = P['hc'] * 1e-3 * np.minimum(ax / c_, 1) ** 2 - P.get('fl', 0.) * P['dl'] * 1e-3 - f.W(ax)          # fl: 곧은 선의 높이 (0 인중 끝 ~ 1 W 의 가장 낮은 곳) — 입이 좁은 고양이는 가운데를 조금 내려 양쪽을 덜 올림
    am = np.where(ax > P['xl'] * 1e-3, np.maximum(am, 0), am)
    tp = P.get('ftap', (.6, .95)); tp = 1 - ss(ax, tp[0] * c_, tp[1] * c_); am = am * tp      # 입꼬리로 갈수록 윗입술과 다시 만나게 (옆에서 입 안 살이 비치지 않게)
    e = f.y0 + f.W(ax) - X[:, 1]; lo = lk * (1 - deep); X[:, 1] += am * (1 - ss(e, .0006, P.get('fdn', 9.) * 1e-3)) * lo
    hz = np.stack([X[:, 0], np.zeros(nv), X[:, 2] - (m['mouth'][2] - .016)], 1); hz /= np.linalg.norm(hz, axis=1, keepdims=True) + 1e-9
    # 물리는 만큼은 가운데도 같게 (가운데만 앞에 남으면 벌렸을 때 아래가 V 로 뾰족해 보임)
    X -= hz * (P.get('tuckin', 1.3) * 1e-3 * tp * np.where(ax < P['xl'] * 1e-3, 1., np.clip(am / (P['dl'] * 1e-3), 0, 1)) * np.where(inn, lk * P.get('inx', 1.25), (1 - ss(e, .0004, .0055)) * lo))[:, None]      # 입 안 살은 테두리보다 조금 더 물림 (다문 입에 비치지 않게)
    P_ = P.get('trim', 0.)
    if P_:                                                                          # 긴 털 얼굴: W 가 털에 묻히지 않게 입술 선 둘레 털만 조금 짧게
        x = V[:, 0]; e = V[:, 1] - cur(np.minimum(np.abs(x), P['xc'] * 1e-3)); k = np.where(e > 0, 1 - ss(e, .003, P.get('tup', .007)), 1 - ss(-e, .002, .007)) * (1 - ss(np.abs(x), P['xc'] * .7e-3, P['xc'] * 1.15e-3)) * (1 - ss(w, .02, .3)) * (V[:, 2] > piv[2] + .012) * s; rec[:, 11] *= 1 - P_ * k
    if P.get('ball'):                                                              # 입 밑에 짧고 둥근 턱이 가슴과 갈라져 보이게: 턱 끝은 앞으로 도톰하게, 턱 밑 목은 뒤로
        y0 = float(f(np.array([[0, cur(0.), m['nose'][2] - .006]]))[0, 1]); fr = ss(X[:, 2], piv[2] + .004, piv[2] + .018) * hw * (N[:, 2] > -.6)
        cb_ = np.exp(-((X[:, 1] - (y0 - .0055)) / .0045) ** 2 - (X[:, 0] / .0085) ** 2); X[:, 2] += P['ball'] * 1e-3 * cb_ * np.clip(w, 0, 1) * fr
        tk = ss(y0 - .008 - X[:, 1], 0, .008) * (1 - ss(y0 - .020 - X[:, 1], 0, .022)) * (1 - ss(np.abs(X[:, 0]), .012, .028)) * (N[:, 2] > 0) * ss(X[:, 2], piv[2] - .045, piv[2] - .015); X[:, 2] -= P['tuck'] * 1e-3 * tk
    n0, n1 = EL._vnormals(V, T), EL._vnormals(X, T); d = np.linalg.norm(X - V, axis=1); mv = np.linalg.norm(n1 - n0, axis=1) > 1e-6
    N[mv] += n1[mv] - n0[mv]; k = (ss(d, .0015, .004) * ss(np.abs(V[:, 1] - cur(np.minimum(np.abs(V[:, 0]), P['xc'] * 1e-3))), .004, .008))[:, None]; N = N * (1 - k) + n1 * k; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, :3] = X; rec[:, 3:6] = N
    for k, jaw in (('mouth', 0), ('mouthLow', 1), ('tongue', 1)):
        q = f(np.array([m[k]]), np.array([.35 * jaw]))[0]; q[2] += jaw * P['jawz'] * 1e-3; m[k] = [round(float(a), 6) for a in q]
    bag_fit(m, X, N, T, w, Z == mz)
    if m.get('whiskers'): m['whiskers']['pad'] = [round(float(a), 6) for a in f(np.array([m['whiskers']['pad']]))[0]]
    body = b[nv * 84:]
    lip = [q for q in m.get('zoneShade', []) if len(q) < 4]
    if P_ and P.get('tup') and lip:                                                 # 벌린 입꼬리: 털이 짧은데 털 빛 구역으로 남은 살이 흰 조각으로 보이던 것 → 입술 띠 빛으로
        amt = sorted({q[2] for q in lip}, reverse=True); by = {(q[1], q[2]): q[0] for q in lip}; sh = {q[0] for q in m['zoneShade']}; c = X[T].mean(1); wt = w[T].mean(1); fl_ = rec[T, 11].max(1); Z2 = Z.copy()
        k = (np.abs(c[:, 0]) > .8e-3 * P['xc']) & (np.abs(c[:, 0]) < 1.25e-3 * P['xc']) & (wt > .03) & (wt < .95) & (c[:, 2] > piv[2] + .015) & ~np.isin(Z, list(sh)) & (Z != mz)
        for lo, hi, a_ in ((0, .0021, amt[0]), (.0021, .0030, amt[1]), (.0030, .0042, amt[2])):
            for i in np.nonzero(k & (fl_ >= lo) & (fl_ < hi))[0]: Z2[i] = by.get((int(Z[i]), a_), by[(0, a_)])
        o_ = np.argsort(Z2, kind='stable'); body = T[o_].astype('<u4').tobytes() + b[nv * 84 + nt * 12:]; m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist(); print('  입꼬리 살 빛', int((Z2 != Z).sum()))
    if lip and not m.get('uv1'):                                                    # 0.14.77 다문 입에서 겉으로 드러나는 입 안 살 조각은 입술 띠 빛으로 (분홍 점으로 비치지 않게)
        T2 = np.frombuffer(body[:nt * 12], '<u4').reshape(nt, 3).astype(int); Z2 = np.repeat(np.arange(len(m['zones'])), m['zones']); c = X[T2].mean(1); lz = np.isin(Z2, [q[0] for q in lip])
        s_ = np.nonzero(np.linalg.norm(c - np.array(m['mouth']), axis=1) < .05)[0]; D = np.array([[np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)] for a in (-1.3, -1., -.7, -.35, 0, .35, .7, 1., 1.3) for e in (-.25, 0, .3)])
        v_ = s_[(MI.visible(X, T2[s_], np.arange(len(s_)), D, .05) > .01) & (Z2[s_] == mz)]; li = np.nonzero(lz)[0]
        if len(v_) and len(li):
            Z2[v_] = Z2[li[cKDTree(c[li]).query(c[v_])[1]]]; o_ = np.argsort(Z2, kind='stable'); body = T2[o_].astype('<u4').tobytes() + body[nt * 12:]; m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist(); print('  다문 입에 비치던 입 안 살 → 입술 빛', len(v_))
    m['faceShape'] = 1; js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + body)
    g = np.array([0, .3 * P['xc'], .5 * P['xc'], P['xc']]) * 1e-3; new = f(np.stack([g, cur(g), np.full(4, m['nose'][2] - .006)], 1))[:, 1]
    fl = (np.einsum('ij,ij->i', np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]), np.cross(X[T[:, 1]] - X[T[:, 0]], X[T[:, 2]] - X[T[:, 0]])) < 0).sum()
    print(look, '입술 선(가운데 기준 mm)', np.round((cur(g) - cur(0.)) * 1e3, 1), '→', np.round((new - new[0]) * 1e3, 1), '가장 크게 옮김 %.1fmm' % (d.max() * 1e3), '뒤집힌 삼각형', int(fl))


def paint_clean(look, dst=None):
    """벵갈 턱 밑 왼쪽에 입 안 분홍이 번져 구워진 얼룩: 전엔 턱에 가려 거의 안 보였는데 턱이 짧아지며 드러남 → 그 자리만 둘레 크림빛으로"""
    from PIL import Image
    m, b = famload.chunk(os.path.join(famload.MODEL, look + '.bin'), 'AFD1'); nv, nt = m['nv'], m['nt']; X = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); uv = np.frombuffer(b[nv * 84 + nt * 12:], '<f4').reshape(-1, 2)
    c = X[T, :3].mean(1); n = np.cross(X[T[:, 1], :3] - X[T[:, 0], :3], X[T[:, 2], :3] - X[T[:, 0], :3]); mo = np.array(m['mouth']); Z = np.repeat(np.arange(len(m['zones'])), m['zones'])
    s = np.nonzero((c[:, 1] < mo[1] - .009) & (c[:, 1] > mo[1] - .024) & (c[:, 2] > mo[2] - .024) & (np.abs(c[:, 0]) < .016) & (n[:, 1] < 0) & (Z != m['mouthZone']))[0]
    for k in ('', '_young'):
        fn = os.path.join(famload.MODEL, f'{look}_paint{k}.png'); im = np.asarray(Image.open(fn).convert('RGB')).copy(); h, w = im.shape[:2]; mk = np.zeros((h, w), bool)
        for t in uv[T[s]]:
            p = np.stack([t[:, 0] * w, (1 - t[:, 1]) * h], 1); x0, y0 = np.floor(p.min(0) - 2).astype(int); x1, y1 = np.ceil(p.max(0) + 2).astype(int); mk[max(0, y0):y1, max(0, x0):x1] = True
        q = im.astype(float); r = q[..., 0] / np.maximum(q[..., 1], 1); gd = mk & (r < np.median(r[mk]) + .02); M = np.median(q[gd], 0); a = np.clip((r - r[gd].max()) / .04, 0, 1) * mk * (q[..., 1] > .55 * M[1]); lum = q[..., 1:2] / M[1]
        q = q * (1 - a[..., None]) + a[..., None] * M * np.clip(lum + .1, .9, 1.05); Image.fromarray(np.clip(q + .5, 0, 255).astype(np.uint8)).save(dst or fn, optimize=True); print(look + k, '얼룩 화소', int((a > .2).sum()), '둘레 빛', M.astype(int))


def chin_shade(look, src=None):
    """벵갈: 턱과 목·가슴이 같은 크림빛이라 앞에서 보면 턱이 가슴에 붙어 보임 → 턱 밑·목 위쪽만 부드럽게 그늘지게 (그림 자리마다 몸 자리를 재어, 턱 끝에서 시작해 목으로 옅어짐)"""
    from PIL import Image, PngImagePlugin
    m, b = famload.chunk(os.path.join(famload.MODEL, look + '.bin'), 'AFD1'); nv, nt = m['nv'], m['nt']; X = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); uv = np.frombuffer(b[nv * 84 + nt * 12:], '<f4').reshape(-1, 2).astype(float)
    V, N = X[:, :3].astype(float), X[:, 3:6].astype(float); mo = np.array(m['mouth']); y0 = mo[1] - .0135; c = V[T].mean(1); Z = np.repeat(np.arange(len(m['zones'])), m['zones'])
    s = np.nonzero((c[:, 1] < y0 + .010) & (c[:, 1] > y0 - .045) & (c[:, 2] > .085) & (np.abs(c[:, 0]) < .035) & (Z != m['mouthZone']))[0]
    for k in ('', '_young'):
        fn = os.path.join(famload.MODEL, f'{look}_paint{k}.png'); I = Image.open(src + f'/{look}_paint{k}.png' if src else fn).convert('RGB'); im = np.asarray(I).astype(float).copy(); h, w = im.shape[:2]; A = np.zeros((h, w))
        for t in T[s]:
            p = np.stack([uv[t, 0] * w - .5, (1 - uv[t, 1]) * h - .5], 1); lo = np.floor(p.min(0) - 1.5).astype(int); hi = np.ceil(p.max(0) + 1.5).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(w, hi[0] + 1)), np.arange(max(0, lo[1]), min(h, hi[1] + 1)))
            if not gx.size: continue
            M = np.stack([p[1] - p[0], p[2] - p[0]], 1)
            if abs(np.linalg.det(M)) < 1e-6: continue
            q = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - q[0] - q[1], q[0], q[1]], 1); g = 1.6 / np.sqrt(abs(np.linalg.det(M))); ok = (B > -g).all(1); B = np.clip(B[ok], 0, 1); B /= B.sum(1, keepdims=True)
            P = B @ V[t]; n = B @ N[t]; up = 1 - ss(P[:, 1], y0 - .001, y0 + .004) * ss(n[:, 1], -.70, -.30); dn = 1 - ss(y0 - P[:, 1], .004, .036); sd = 1 - ss(np.abs(P[:, 0]), .008, .024); a = np.clip(up * dn * sd * ss(P[:, 2], .088, .105), 0, 1)
            yy, xx = gy.ravel()[ok], gx.ravel()[ok]; A[yy, xx] = np.maximum(A[yy, xx], a)
        im *= 1 - A[..., None] * np.array([.25, .28, .31]); Image.fromarray(np.clip(im + .5, 0, 255).astype(np.uint8)).save(fn, optimize=True); print(look + k, '턱 밑 그늘 화소', int((A > .2).sum()))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or famload.LOOKS): fix(lk)
    if 'bengal' in (sys.argv[1:] or famload.LOOKS): paint_clean('bengal'); chin_shade('bengal')
