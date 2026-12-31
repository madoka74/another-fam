#!/usr/bin/env python3
"""벵갈 얼굴을 둥글게 (0.14.92, 형선님 12/31 22:44 '주둥이가 길고 뾰족해서 여우처럼 … 주둥이를 짧게 하고 볼을 통통하게 해서 둥근 얼굴로 · 눈은 지금보다 동그랗게 · 코는 좀 더 작고 벽돌빛 분홍').
재서 본 까닭 (걷는 벵갈 사진과 견줌, 얼굴 폭 비): 코끝이 눈 앞면보다 17mm 앞(폭의 .29)이고 볼이 눈 바로 아래부터 곧게 좁아져 입 높이의 폭이 사진의 3분의 2.
몸 그물의 점·삼각형·무게·무늬 그림은 그대로 두고 머리 살의 자리만 매끈하게 옮김. 위아래 입술은 같은 식으로 움직여 맞물림이 그대로. 입 안 덩어리·수염·코·입 자리 값도 같은 식으로.
차례: … → face_shape → eye_almond → chin_shade → back_weights → 이것 → mouth_corner.py → 이것 --lips (입·눈 둘레 빛, 한 번) → portraits.py. 쓰기: python3 tools/bengal_round.py [--lips]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct, importlib
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
import eyelids as EL
import eye_fit as EF
import face_parts as FP
ss = EL.ss; u = 1e-3
MUZ = dict(z0=147., z1=173., d=7.0)                                       # 주둥이: z0 앞을 줄여 z1 이 d 만큼 뒤로 (mm)
# 볼: (y, z, y폭, z폭, 바깥으로 미는 만큼) — 가운데(|x|<6)는 그대로라 입 폭은 안 바뀜
CHEEK = [(205., 148., 12., 14., 7.8), (194., 146., 9., 13., 6.0)]
FILL = (19., 31., .80)                                                  # 이미 넓은 자리(|x| 19→31)는 덜 밀어, 홀쭉한 앞볼만 차오르고 턱살처럼 늘어지지 않게
FLUFF = 1.6                                                             # 볼털을 더 길게 (mm, 볼 가운데에서)
PUFF = [(8.0, 19., 8., 199.5, 8.5, 6., 14.), (6.0, 14., 7., 192., 7., 4., 10.)]                          # 볼 아래쪽을 앞으로 도톰하게 (전엔 입 옆이 바로 뒤로 꺼져, 볼 밑이 선반처럼 꺾여 그늘졌음): (앞으로 mm, x, x폭, y, y폭, 시작 |x|, 끝 |x|)
# 코·입·턱을 위로: (y, 올림 mm) — 사진: 눈에서 입까지 = 얼굴 폭의 .38 (전 .45)
LIFT = [(170., 0.), (182., .8), (191., 2.6), (199., 3.0), (207.6, 2.4), (216., 0.), (260., 0.)]
SLIDE = dict(d=3.2, x0=3., x1=11., x2=13., x3=26., sy=6.5)               # 입꼬리를 얼굴 겉을 따라 안쪽으로 d (사진: 입 폭 = 얼굴 폭의 .24) — 얼굴 꼴은 그대로, 살이 미끄러지기만
# 눈: 새 눈알 배율(가로·세로, 지금 것에 곱함) · 구멍 꼴(rim_y, 여섯째 = 둥글기) · 바깥 올림(°)
# 둘째 손질 (형선님 첫째 요청 '주둥이 짧게', 앱 화면 455 에서 본 것): 옆에서 뾰족한 쐐기 → 이마를 앞으로 둥글게, 주둥이 더 뒤로, 턱을 앞으로. 눈 바깥은 상자 모서리처럼 꺾여 고글로 보임 → 옆으로 돌아가게 깎음
DOME = dict(d=6.5, y=240., sy=8.5, up=.35, z0=110., z1=132.)               # 이마: 앞(+위 up 배)으로 mm
SNOUT = dict(d=4.0, z0=151., z1=163.)                                    # 주둥이 더 뒤로 mm
CHIN = dict(d=4.5, y=186., sy=6.5, x=16.)                                # 턱을 앞으로 mm
CORNER = dict(d=8.0, x0=18.5, x1=29.5, y=221., sy=11.)                    # 눈 바깥 모서리를 뒤로 mm
EYE = dict(w=1.0, h=1.085, alm=(.95, .90, .86, 0., .04, .60), roll=10., bow=.20)
PUPIL = (.42, .54)
IRIS = dict(r=[0., .72, .85, 1.], k=[1.06, 1., .16, .08], glow=.02)     # 홍채: 빛은 그대로, 바깥 둘레만 짙은 테 (매끈한 눈알 그물이라 톱니가 안 짐)
RIM = .42                                                              # 눈 구멍 둘레 살의 짙기 (짙은 테는 눈알 그물의 매끈한 바깥 고리가 맡음)
BLEND = (.0, 1.0, .88)                                                   # 눈 구멍에서의 거리(눈 반지름 단위) 여기부터 여기까지 크림 → 주황, 가장 많이 섞는 양
NOSE = dict(w=4.3, h=3.5, d=2.8); NOSE_RGB = [.65, .355, .29]


def warp(eye, V, N, lip):
    """lip: 다문 입 가운데 높이 (m). V·N 은 겉면을 재는 데만"""
    from scipy.interpolate import PchipInterpolator
    e = np.array(eye) / u; lf = PchipInterpolator(*np.array(LIFT).T); S = SLIDE; ly = lip / u; ly += float(lf(ly)); prof = [None]

    def f(p):
        p = np.asarray(p, float) / u; x, y, z = p.T; ax = np.abs(x); q = p.copy()
        r = np.hypot(ax - e[0], y - e[1]); keep = ss(r, 7.5, 15.)                     # 눈 둘레는 그대로 (눈은 아래에서 따로)
        q[:, 2] -= MUZ['d'] * ss(z, MUZ['z0'], MUZ['z1'] + 1) * keep
        a = sum(A * np.exp(-((y - yc) / sy) ** 2 - ((z - zc) / sz) ** 2) for yc, zc, sy, sz, A in CHEEK)
        q[:, 0] += np.sign(x) * a * ss(ax, 8.5, 17.) * (1 - FILL[2] * ss(ax, FILL[0], FILL[1])) * ss(r, 5.5, 13.)
        q_ = sum(d * np.exp(-((ax - x_) / sx) ** 2 - ((y - y_) / sy) ** 2) * ss(ax, a0, a1) for d, x_, sx, y_, sy, a0, a1 in PUFF)
        q[:, 2] += q_ * ss(z, 105., 132.) * (1 - ss(z, 152., 164.)) * ss(r, 6.5, 12.)
        q[:, 1] += lf(y) * ss(z, 140., 154.) * (1 - ss(ax, 16., 30.)) * ss(r, 6., 11.)
        ax = np.abs(q[:, 0]); y, z = q[:, 1].copy(), q[:, 2].copy(); r2 = np.hypot(ax - e[0], y - e[1]); kp = ss(r2, 6.5, 12.)
        a = DOME['d'] * np.exp(-((y - DOME['y']) / DOME['sy']) ** 2) * ss(z, DOME['z0'], DOME['z1']) * (1 - ss(ax, 20., 30.)) * kp; q[:, 2] += a; q[:, 1] += a * DOME['up']
        q[:, 2] -= SNOUT['d'] * ss(z, SNOUT['z0'], SNOUT['z1']) * kp * (1 - ss(y, 217., 228.))
        q[:, 2] += CHIN['d'] * np.exp(-((y - CHIN['y']) / CHIN['sy']) ** 2) * ss(z, 118., 136.) * (1 - ss(ax, .5 * CHIN['x'], 1.5 * CHIN['x']))
        q[:, 2] -= CORNER['d'] * ss(ax, CORNER['x0'], CORNER['x1']) * np.exp(-((y - CORNER['y']) / CORNER['sy']) ** 2) * ss(z, 120., 140.)
        if prof[0] is not None:
            a = np.abs(q[:, 0]); g = np.exp(-((q[:, 1] - ly) / S['sy']) ** 2) * ss(z, 138., 148.); a1 = a - S['d'] * g * ss(a, S['x0'], S['x1']) * (1 - ss(a, S['x2'], S['x3']))
            q[:, 2] += prof[0](a1) - prof[0](a); q[:, 0] = np.sign(q[:, 0]) * a1
        return q * u
    Q = f(V) / u; k = (np.abs(Q[:, 1] - ly) < 5) & (N[:, 2] > .1) & (Q[:, 2] > 130); a = np.abs(Q[k, 0]); g = np.arange(0, 27, 2.); z_ = np.array([np.percentile(Q[k, 2][np.abs(a - c) < 1.8], 85) for c in g]); z_ = np.minimum.accumulate(z_); prof[0] = PchipInterpolator(np.r_[g, 60.], np.r_[z_, z_[-1] - 40]); f.prof = np.round(z_, 1)
    return f


def eyes(m, V, N, T, ear, rec, nm):
    """눈 구멍을 둥글게: 지금 아몬드 가장자리의 점을 같은 각의 새 가장자리로, 바깥으로 갈수록 덜 (eye_almond.py 와 같은 식)"""
    s0 = m['lids']['spec']; old = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); ex, ey = old['es'][:2]; alm = EYE['alm']; V0 = V.copy(); dr = float(np.radians(EYE['roll'])) - old['tilt']; W, H = EYE['w'], EYE['h']
    new = dict(old, tilt=old['tilt'] + dr, kx=alm[0], ky=max(alm[1], alm[2]), alm=alm, bow=EYE['bow'], es=old['es'] * [W, H, 1.]); fr = lambda r: .6 * np.sqrt(np.clip(1 - r * r, 0, None)) * old['es'][2]
    t = np.linspace(0, 2 * np.pi, 721)[:-1]; rr = EL.rim_r(alm, t); px, py = rr * np.cos(t) * W, rr * np.sin(t) * H; pa = np.arctan2(py, px); o = np.argsort(pa); OUT = 2.3
    for s in (1, -1):
        Q = EL._to_eye(V0, old, s); x, y = s * Q[:, 0], Q[:, 1]; rho = np.hypot(x, y); th = np.arctan2(y, x); r0 = EL.rim_r(old['alm'], th); r1 = np.interp(th, pa[o], np.hypot(px, py)[o], period=2 * np.pi); rq = np.hypot(r1 * np.cos(th) / W, r1 * np.sin(th) / H)
        k = rho / r0; w = 1 - EL.ss(rho, r0, np.maximum(r0 + .75, OUT - .3)); rn = np.where(k < 1, rho * r1 / r0, rho + (r1 - r0) * w); zr = fr(np.minimum(rq, .985)) - fr(np.minimum(r0, .985)); zin = np.clip((Q[:, 2] + .05) / .45, 0, 1); z = Q[:, 2] + zr * np.where(k < 1, zin, w)
        sel = (np.sign(V0[:, 0]) == s) & (rho < 3.) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.2) & ~ear & (N[:, 2] > -.5)
        L = np.stack([s * rn * np.cos(th) * ex, rn * np.sin(th) * ey], 1); a = s * dr * (1 - EL.ss(rho, 1., 3.)); c, si = np.cos(a), np.sin(a); L = np.stack([c * L[:, 0] - si * L[:, 1], si * L[:, 0] + c * L[:, 1]], 1)
        X = EL._from_eye(np.stack([L[:, 0] / ex, L[:, 1] / ey, z], 1), old, s); V[sel] = X[sel]
    for s in (1, -1):                                                         # 옛 아몬드의 뾰족한 바깥 눈꼬리에 남은 틈을 둥근 테까지 오므림
        Q = EL._to_eye(V, new, s); th = np.arctan2(Q[:, 1], s * Q[:, 0]); rm = EL.rim_r(alm, th); d = np.hypot(Q[:, 0], Q[:, 1]) - rm; k = (np.sign(V[:, 0]) == s) & (d > 0) & (d < .5) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.) & ~ear
        cw = EL.ss(np.cos(th), .55, .85); r = rm + d * (1 - .92 * cw * (1 - EL.ss(d, .12, .5))); Q[:, 0], Q[:, 1] = s * r * np.cos(th), r * np.sin(th); Q[:, 2] = np.maximum(Q[:, 2], np.where(Q[:, 2] > .1, .25 * cw * (1 - EL.ss(d, .1, .5)), -9)); V[k] = EL._from_eye(Q[k], new, s)
    m['eyeGaze'] = [round(float(q), 6) for q in EF.gaze_mid(new)]; m['eyeShape'] = [round(float(q), 6) for q in new['es'] / [.92, .9, .92]]; m['eyeTilt'] = round(float(new['tilt']), 6)
    return V, new


def relax(V, T, m, w, k=None, n_=14):
    """볼 밑에 남은 꺾임을 이웃 평균으로 폄 (입술·눈 둘레는 그대로, 같은 자리 점은 함께)"""
    from scipy.sparse import coo_matrix
    _, U = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True); U = U.ravel(); n = U.max() + 1; P = np.zeros((n, 3)); P[U] = V; t = U[T]; i = np.r_[t[:, 0], t[:, 1], t[:, 2]]; j = np.r_[t[:, 1], t[:, 2], t[:, 0]]
    A = coo_matrix((np.ones(2 * len(i)), (np.r_[i, j], np.r_[j, i])), (n, n)).tocsr(); A.data[:] = 1; deg = np.asarray(A.sum(1)).ravel(); x, y, z = P.T / u; ax = np.abs(x); e = np.array(m['eye']) / u
    if k is not None: k_ = np.ones(n); np.minimum.at(k_, U, k); k = k_
    else: k = ss(ax, 11., 15.) * (1 - ss(ax, 26., 32.)) * ss(y, 184., 190.) * (1 - ss(y, 208., 214.)) * ss(z, 120., 132.) * ss(np.hypot(ax - e[0], y - e[1]), 9., 13.)
    for _ in range(n_): P += (.5 * k)[:, None] * (A @ P / np.maximum(deg, 1)[:, None] - P)
    return P[U]


def lip_paint(look='bengal'):
    """입꼬리 밖 볼까지 번져 있던 짙은 입술 빛을 지우고, 입술 선 바로 둘레만 가늘게. 윗입술은 아래 끝, 아랫입술은 테두리에 (벌려도 턱 가운데 줄이 남지 않게) (빛깔 그림 두 장에서 입 둘레 화소만)"""
    from PIL import Image
    from scipy.spatial import cKDTree
    import mouth_corner as MC
    m, b = famload.chunk(os.path.join(famload.MODEL, look + '.bin'), 'AFD1'); nv, nt = m['nv'], m['nt']; R = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); uv = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(-1, 2).astype(float); V = R[:, :3]
    famload.setenv(look); import dogrig; importlib.reload(dogrig); w = (R[:, 17:21] * (np.rint(R[:, 13:17]) == dogrig.IDX['jaw'])).sum(1); xs = np.arange(0, .0095, .0005); L = MC.lip_line(V, T, w, m, xs); L = np.interp(xs, xs[~np.isnan(L)], L[~np.isnan(L)]); ly = L[0]; Z = np.repeat(np.arange(len(m['zones'])), m['zones']); c = V[T].mean(1)
    s = np.nonzero((np.abs(c[:, 0]) < .024) & (np.abs(c[:, 1] - ly) < .013) & (c[:, 2] > .132) & (Z != m['mouthZone']))[0]
    _, U = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True); U = U.ravel(); n = U.max() + 1; pk = np.zeros(n, bool); pk[U[T[Z == m['mouthZone']]].ravel()] = True; sk = np.zeros(n, bool); sk[U[T[Z != m['mouthZone']]].ravel()] = True; kt = cKDTree(V[(pk & sk)[U]])      # 아랫입술 테두리 (입 안 살과 만나는 줄)
    for k in ('', '_young'):
        fn = os.path.join(famload.MODEL, f'{look}_paint{k}.png'); im = np.asarray(Image.open(fn).convert('RGB')).astype(float); h, W = im.shape[:2]; A = np.full((h, W, 4), np.nan)
        for t in T[s]:
            p = np.stack([uv[t, 0] * W - .5, (1 - uv[t, 1]) * h - .5], 1); lo = np.floor(p.min(0) - 1.5).astype(int); hi = np.ceil(p.max(0) + 1.5).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(W, hi[0] + 1)), np.arange(max(0, lo[1]), min(h, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1)
            if not gx.size or abs(np.linalg.det(M)) < 1e-6: continue
            q = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - q[0] - q[1], q[0], q[1]], 1); g = 1.6 / np.sqrt(abs(np.linalg.det(M))); inn = (B > -1e-6).all(1); ok = (B > -g).all(1); B = np.clip(B, 0, 1); B /= B.sum(1, keepdims=True); yy, xx = gy.ravel(), gx.ravel(); ok &= inn | np.isnan(A[yy, xx, 0]); A[yy[ok], xx[ok]] = (B @ np.c_[V[t], w[t]])[ok]
        a_, b_ = uv[T[:, 1]] - uv[T[:, 0]], uv[T[:, 2]] - uv[T[:, 0]]; ar = np.abs(a_[:, 0] * b_[:, 1] - a_[:, 1] * b_[:, 0]) * W * h
        q_, n_ = np.unique(np.round(np.stack([uv[T[ar < 1e-4]][..., 0] * W, (1 - uv[T[ar < 1e-4]][..., 1]) * h], -1).reshape(-1, 2)), axis=0, return_counts=True)
        for q in q_[n_ > 60].astype(int): spot = (slice(max(0, q[1] - 2), q[1] + 2), slice(max(0, q[0] - 2), q[0] + 2)); A[max(0, q[1] - 2):q[1] + 2, max(0, q[0] - 2):q[0] + 2] = np.nan      # 입 안쪽 면이 함께 쓰는 짙은 자리(mouth_tone.py)는 그대로
        g = ~np.isnan(A[..., 0]); P = A[g][:, :3]; jw = A[g][:, 3] > .5; C = im[g]; ax = np.abs(P[:, 0]); e = P[:, 1] - np.interp(ax, xs, L); lum = C.mean(1); red = C[:, 0] / np.maximum(C[:, 2], 1)
        cr = (np.abs(e) < .009) & (e < .003) & (red <= np.percentile(red[e < .003], 60)); M0 = np.median(C[cr & (lum >= np.percentile(lum[cr], 60))], 0)       # 둘레 크림빛
        reg = ss(e, -.0095, -.0065) * np.where(jw, 1, 1 - ss(e, .0016, .0034)) * (1 - ss(ax, .019, .023)); shade = 1 - .22 * ss(-e, .003, .0095) * (1 - ss(ax, .009, .020))
        lip = np.where(jw, .5 * np.exp(-(kt.query(P)[0] / .0009) ** 2), np.where(e < 0, 1, np.exp(-(e / .0007) ** 2))) * (1 - ss(ax, .0052, .0078)) * .62; out = M0 * np.clip(lum / np.median(lum[cr]), .97, 1.03)[:, None] * shade[:, None]; out = out * (1 - lip[:, None]) + lip[:, None] * np.array([.34, .22, .15]) * 255
        im[g] = C * (1 - reg[:, None]) + out * reg[:, None]; im[spot] = im[spot] * .55 + M0 * .8 * .45      # 벌린 입꼬리의 짙은 조각이 삐죽하게 보이지 않게 옅게
        Image.fromarray(np.clip(im + .5, 0, 255).astype(np.uint8)).save(fn, optimize=True); print(look + k, '짙은 자리', q_[n_ > 60].tolist(), '입 둘레 빛 고친 화소', int((reg > .2).sum()), '크림', M0.astype(int))


def eye_paint(look='bengal'):
    """눈 구멍 둘레 짙은 띠를 새 둥근 꼴로 매끈하게 (전 아몬드의 눈꼬리 얼룩은 둘레 크림빛으로). 이마 무늬는 그대로"""
    from PIL import Image
    m, b = famload.chunk(os.path.join(famload.MODEL, look + '.bin'), 'AFD1'); nv, nt = m['nv'], m['nt']; R = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); uv = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(-1, 2).astype(float); V = R[:, :3]
    s0 = m['lids']['spec']; sp = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); rho = np.full(nv, 9.); up = np.zeros(nv)
    for s in (1, -1):
        Q = EL._to_eye(V, sp, s); k = (np.sign(V[:, 0]) == s) & (Q[:, 2] > -3.) & (Q[:, 2] < 2.) & (np.hypot(Q[:, 0], Q[:, 1]) < 3.); rho[k] = np.hypot(Q[k, 0], Q[k, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[k, 1], s * Q[k, 0])); up[k] = Q[k, 1]
    sel = np.nonzero(rho[T].min(1) < 1.0)[0]
    for kk in ('', '_young'):
        fn = os.path.join(famload.MODEL, f'{look}_paint{kk}.png'); im = np.asarray(Image.open(fn).convert('RGB')).astype(float); h, W = im.shape[:2]; A = np.zeros((h, W, 3)); F = np.zeros((h, W, 3))      # 안쪽 화소 · 가장자리 화소: 겹치는 삼각형들을 평균 (여기 삼각형은 화소 하나만 해서, 하나씩 덮어쓰면 짙은 조각이 삐죽 떨어져 보임)
        for t in T[sel]:
            p = np.stack([uv[t, 0] * W - .5, (1 - uv[t, 1]) * h - .5], 1); lo = np.floor(p.min(0) - 1.5).astype(int); hi = np.ceil(p.max(0) + 1.5).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(W, hi[0] + 1)), np.arange(max(0, lo[1]), min(h, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1)
            if not gx.size or abs(np.linalg.det(M)) < 1e-6: continue
            q = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - q[0] - q[1], q[0], q[1]], 1); g = 1.6 / np.sqrt(abs(np.linalg.det(M))); inn = (B > -1e-6).all(1); ok = (B > -g).all(1) & ~inn; B = np.clip(B, 0, 1); B /= B.sum(1, keepdims=True); yy, xx = gy.ravel(), gx.ravel(); q = np.c_[B @ np.c_[rho[t], up[t]], np.ones(len(B))]; A[yy[inn], xx[inn]] += q[inn]; F[yy[ok], xx[ok]] += q[ok]
        A = np.where(A[..., 2:] > 0, A, F); g = A[..., 2] > 0; r, y = (A[g][:, :2] / A[g][:, 2:]).T; C = im[g]; lum = C.mean(1); far = (r > .5) & (r < 1.); M0 = np.median(C[far & (lum > np.percentile(lum[far], 40))], 0)
        reg = 1 - ss(r, .46, .62); a = (1 - ss(r, .02, .34)) * RIM * (1 + .1 * np.clip(y, -1, 1)); lid = np.array(m.get('lidRGB', [.13, .09, .07])) * 255; out = M0 * (1 - a[:, None]) + lid * a[:, None]
        im[g] = C * (1 - reg[:, None]) + out * reg[:, None]; Image.fromarray(np.clip(im + .5, 0, 255).astype(np.uint8)).save(fn, optimize=True); print(look + kk, '눈 둘레 고친 화소', int((reg > .2).sum()), M0.astype(int))


def patch_paint(look='bengal'):
    """눈 둘레 밝은 크림빛 판을 바깥으로 갈수록 이마·콧등의 주황 털로 부드럽게 섞음 (전엔 경계가 또렷해, 눈을 감으면 안경처럼 보임). 짙은 줄무늬는 그대로"""
    from PIL import Image
    m, b = famload.chunk(os.path.join(famload.MODEL, look + '.bin'), 'AFD1'); nv, nt = m['nv'], m['nt']; R = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); uv = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(-1, 2).astype(float); V = R[:, :3]
    s0 = m['lids']['spec']; sp = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); D = np.full(nv, 9.); famload.setenv(look); import dogrig; importlib.reload(dogrig); ear = (R[:, 17:21] * np.isin(np.rint(R[:, 13:17]), [dogrig.IDX['earL'], dogrig.IDX['earR']])).sum(1) > .05
    for s in (1, -1): Q = EL._to_eye(V, sp, s); k = (np.sign(V[:, 0]) == s) & (Q[:, 2] < 2.5) & (V[:, 2] > .10); D[k] = (np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s * Q[:, 0])))[k]
    sel = np.nonzero((D[T].min(1) < 4.) & (V[T][..., 1].max(1) > .204) & ~ear[T].any(1))[0]
    for kk in ('', '_young'):
        fn = os.path.join(famload.MODEL, f'{look}_paint{kk}.png'); im = np.asarray(Image.open(fn).convert('RGB')).astype(float); h, W = im.shape[:2]; A = np.zeros((h, W, 3)); F = np.zeros((h, W, 3))
        for t in T[sel]:
            p = np.stack([uv[t, 0] * W - .5, (1 - uv[t, 1]) * h - .5], 1); lo = np.floor(p.min(0) - 1.5).astype(int); hi = np.ceil(p.max(0) + 1.5).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(W, hi[0] + 1)), np.arange(max(0, lo[1]), min(h, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1)
            if not gx.size or abs(np.linalg.det(M)) < 1e-6: continue
            q = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - q[0] - q[1], q[0], q[1]], 1); g = 1.6 / np.sqrt(abs(np.linalg.det(M))); inn = (B > -1e-6).all(1); ok = (B > -g).all(1) & ~inn; B = np.clip(B, 0, 1); B /= B.sum(1, keepdims=True); yy, xx = gy.ravel(), gx.ravel(); q = np.c_[B @ np.c_[D[t], V[t, 1] / u], np.ones(len(B))]; A[yy[inn], xx[inn]] += q[inn]; F[yy[ok], xx[ok]] += q[ok]
        A = np.where(A[..., 2:] > 0, A, F); g = A[..., 2] > 0; d, y = (A[g][:, :2] / A[g][:, 2:]).T; C = im[g]; lum = C.mean(1); red = C[:, 0] / np.maximum(C[:, 2], 1)
        n_ = (d > .5) & (d < .9) & (lum > np.percentile(lum, 50)); cr = np.median(C[n_], 0); o_ = (red > np.percentile(red[(d > 1.) & (lum > 90)], 80)) & (lum > 90); og = np.median(C[o_], 0)
        s = np.clip(((C - og) @ (cr - og)) / ((cr - og) @ (cr - og)), 0, 1) * ss(lum, 90, 125); w = (BLEND[2] * ss(d, *BLEND[:2])) * ss(y, 205.5, 210.5); im[g] = C - (s * w)[:, None] * (cr - og); print(look + kk, '눈 둘레 크림', cr.astype(int), '→ 주황', og.astype(int), int((s * w > .2).sum()))
        Image.fromarray(np.clip(im + .5, 0, 255).astype(np.uint8)).save(fn, optimize=True)


def fix(look='bengal', src=None, dst=None):
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('roundFace'): print(look, '이미 고침'); return
    famload.setenv(look); import dogrig; importlib.reload(dogrig); I = dogrig.IDX; nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    V0, N = rec[:, :3].astype(float), rec[:, 3:6].astype(float); bi = np.rint(rec[:, 13:17]).astype(int); nm = [j['n'] for j in m['joints']]; ear = np.isin(bi[:, 0], [I['earL'], I['earR']]); hw = (rec[:, 17:21] * np.isin(bi, [I['head'], I['jaw'], I['neck']])).sum(1)
    import mouth_corner as MC; w = (rec[:, 17:21] * (bi == I['jaw'])).sum(1); f = warp(m['eye'], V0, N, float(np.nanmean(MC.lip_line(V0, T, w, m, np.arange(0, .0015, .0005))))); print('  입 둘레 겉면', f.prof); V = V0 + (f(V0) - V0) * ss(hw, .1, .8)[:, None] * ~ear[:, None]
    for k in ('nose', 'mouth', 'mouthLow', 'tongue'):
        q, s = np.array([m[k]]), m.get(k + 'S') if k != 'nose' else None; m[k] = [round(float(a), 6) for a in f(q)[0]]
        if s: m[k + 'S'][2] = round(float((f(q + [0, 0, s[2]]) - f(q - [0, 0, s[2]]))[0, 2] / 2), 6)
    for k in ('head', 'jaw'): m['tips'][k] = [float(a) for a in f(np.array([m['tips'][k]]))[0]]
    m['whiskers']['pad'] = [round(float(a), 6) for a in f(np.array([m['whiskers']['pad']]))[0]]
    V = relax(V, T, m, w)
    V, sp = eyes(m, V, N, T, ear, rec, nm); kr = np.zeros(nv)      # 옛 아몬드 바깥 눈꼬리에 남은 접힌 살을 매끈하게
    for s_ in (1, -1): Q = EL._to_eye(V, sp, s_); r = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0])); h_ = (np.sign(V[:, 0]) == s_) & (Q[:, 2] > -.6) & (Q[:, 2] < 2.) & (N[:, 2] > -.3); kr = np.where(h_, ss(r, .03, .14) * (1 - ss(r, .6, 1.1)), kr)
    V = relax(V, T, m, w, kr, 16); d = np.linalg.norm(V - V0, axis=1); n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(n1 - n0, axis=1) > 1e-6; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    x, y, z = V0.T / u; ck = np.exp(-((np.abs(x) - 25) / 9) ** 2 - ((y - 203) / 9) ** 2 - ((z - 138) / 18) ** 2) * ss(np.abs(x), 12, 18); rec[:, 11] += FLUFF * u * ck * ~ear
    for s_ in (1, -1):                                                        # 눈 테 둘레 살은 털 없이 매끈하게
        Q = EL._to_eye(V, sp, s_); r = np.hypot(Q[:, 0], Q[:, 1]) / EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0])); rec[:, 11] *= np.where((np.sign(V[:, 0]) == s_) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.), ss(r, 1.15, 1.6), 1.)
    c0, c1 = np.array(m['eyeRGB']), np.array(m.get('eyeRGBYoung', m['eyeRGB'])); FP.iris(m, IRIS['r'], [np.minimum(c0 * k, 1) for k in IRIS['k']], [np.minimum(c1 * k, 1) for k in IRIS['k']], glow=IRIS['glow'])
    rec[:, :3] = V; rec[:, 3:6] = N; m['lids'] = EL.lid_morph(rec[:, :3].astype(float), N, T, np.where(ear, 1, 0), sp); FP.pupil(m, *PUPIL); m['noseRGB'] = NOSE_RGB; FP.nose(m, V, **NOSE)
    k = (np.abs(V[:, 0]) < .0022) & (w < .3) & (V[:, 2] > m['nose'][2] - .016); q = V[k][np.argsort(V[k][:, 1])]; yn = min(m['noseMesh']['p'][1::3]) + .0004; yl = float(np.nanmean(MC.lip_line(V, T, w, m, np.arange(0, .0015, .0005)))) + .0002; ym = (yn + yl) / 2      # 인중: 코 밑에서 윗입술 봉우리까지 가는 선 (콧구멍처럼 짙은 덩어리 하나)
    zf = lambda y: float(V[k & (np.abs(V[:, 1] - y) < .0015), 2].max()); h_ = (yn - yl) / 3
    for y_ in (yl + h_ / 2, ym, yn - h_ / 2): m['noseMesh']['holes'].append([0., round(y_, 6), round(zf(y_) - .00025, 6), .00017, round(h_ * .68, 6), .00035])      # 얼굴 겉의 비탈을 따라 세 마디
    uv1 = np.frombuffer(b[nv * 84 + nt * 12:nv * 92 + nt * 12], '<f4').reshape(-1, 2).copy(); z0 = (uv1 == 0).all(1)      # 눈 테 안쪽에 그림 자리가 없던(0,0) 점 → 테 가장 짙은 자리 하나로 (눈 밑 밝은 조각)
    for s_ in (1, -1): Q = EL._to_eye(V, sp, s_); r = np.abs(np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0]))) + 9 * (np.sign(V[:, 0]) != s_) + 9 * (np.abs(Q[:, 2]) > 2); uv1[z0 & (r < .6)] = uv1[np.where(z0, 9, r).argmin()]
    k = ~z0; rec[z0, 6:8] = uv1[z0] * (rec[k, 6].sum() / uv1[k, 0].sum())      # 털 무늬 좌표는 늘 그림 좌표의 일정한 배수 (mat_check.py — 앱이 둘을 한 좌표로 구움)
    m['roundFace'] = 1; js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + b[nv * 84:nv * 84 + nt * 12] + uv1.tobytes() + b[nv * 92 + nt * 12:])
    fl = (np.einsum('ij,ij->i', np.cross(V0[T[:, 1]] - V0[T[:, 0]], V0[T[:, 2]] - V0[T[:, 0]]), np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])) < 0).sum()
    print(look, '코', np.round(np.array(m['nose']) * 1e3, 1), '· 가장 크게 옮김 %.1fmm' % (d.max() * 1e3), '· 뒤집힌 삼각형', int(fl))


if __name__ == '__main__': (lip_paint(), eye_paint(), patch_paint()) if '--lips' in sys.argv else fix()
