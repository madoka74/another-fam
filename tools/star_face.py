#!/usr/bin/env python3
"""샴 얼굴을 둥글고 부드럽게 (0.14.90, 형선님 12/31 22:33 — 정면 사진 기준, 사실적인 샴보다 동글동글하고 귀여운 쪽).
만드는 차례의 맨 끝(back_weights 뒤, portraits 앞)에 한 번. 점·삼각형·무게는 그대로 두고 자리·털·빛깔만 바꿈:
1. 머리: 사진에서 잰 자리로 매끈하게 옮김 (둥근 볼·짧은 주둥이) 2. 눈 구멍: 둥근 아몬드 3. 귀: 넓은 밑·둥근 끝 4. 입꼬리 올림
5. 털 길이·결 (볼·턱 밑·이마·귀 가장자리) 6. 빛깔 그림: 가운데만 짙은 마름모 → 크림빛, 털 가닥 결 7. 코 그물·홍채 그라데이션 (몸 파일 값)
numpy·PIL 만 씀. 쓰기: python3 tools/star_face.py → mouth_corner.py siamese → star_face.py --lips → portraits.py siamese"""
import os, sys, json, struct
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
famload.setenv('siamese')
import eyelids as EL
import face_parts as FP
import dogrig as RG
ss = EL.ss; mm = 1e-3
PATH = os.path.join(famload.MODEL, 'siamese.bin')

# ── 1. 머리 옮김: (재는 법, 자리 mm) → 옮김 mm. 오른쪽은 거울 ──
EYE_TO = np.array([12.7, 221.9, 153.2])          # 새 눈 가운데
SIDE = [(242, 2.4, 1.6), (237, 3.0, 1.), (231, 3.0, .2), (224, 3.3, 0), (217, 3.8, -.4), (211, 4.2, -.9), (206, 4.4, -1.5), (201, 3.6, -2.2)]      # 옆선: 높이, 바깥, 위
MID = [((0, 247.4, 122), (0, 1.6, 0)), ((0, 243, 112), (0, 1.4, 0)), ((0, 241.8, 142), (0, 1.4, 1.2)), ((0, 233, 155), (0, 0, .2)), ((0, 222, 161.6), (0, -1.2, -1.2)),
       ((0, 209, 170.5), (0, -1.5, -3.6)), ((0, 203.4, 166), (0, -2.0, -3.2)), ((0, 195.5, 152), (0, -1.8, -1.0)), ((0, 192, 142), (0, -1.4, 0)),
       ((9.2, 205.4, 163), (.3, -1.5, -3.0)), ((9.5, 203.5, 152), (.6, -1.4, -2.0)), ((15, 212, 157), (2.6, -.6, -.6)), ((12, 236, 150), (1.6, .3, .6)), ((21, 230, 143), (3.4, 0, 1.2)), ((21, 218, 150), (3.6, 0, .8)),
       ((20, 240, 112), (3.2, 1.0, 0)), ((24, 228, 105), (3.0, 0, 0)), ((22, 212, 112), (3.0, 0, 0)), ((0, 233, 98), (0, .4, 0))]
STILL = [(0, 222, 88), (18, 222, 90), (20, 205, 92), (0, 190, 118), (14, 192, 116), (22, 196, 104), (0, 210, 80), (15, 180, 95)]
# ── 2. 눈 ──
EYE_W, EYE_H, EYE_ROLL = 12.2, 9.75, 10.          # mm, °
ALM = (.95, .745, .79, 0., .04, .70); BOW = .10          # 윗눈꺼풀이 홍채 위를 살짝 덮음 (놀란 눈이 되지 않게)
# ── 3. 귀 (왼쪽, mm): 안쪽 밑 · 바깥 밑 · 끝 ──
EAR_A, EAR_B, EAR_C = (7.2, 248.3, 125.0), (32.0, 221.0, 124.0), (42.5, 270.0, 120.5)
OLD_EAR = ((.0080, .2535, .1010), (.0300, .2265, .1050), (.0490, .2830, .0955))
LOBE_UP, PEAK_DN = 1.05, .30
CREST = .7                                        # 아랫입술 가운데 마루 올림 mm
MOUTH_LIFT = .6                                   # 4 입꼬리 올림 mm (고양이 셋 같은 값)
# ── 6. 빛깔 (sRGB) ──
KD = [0, .22, .45, .72, 1.]
KC = np.array([(.930, .865, .765), (.890, .790, .665), (.660, .510, .390), (.360, .255, .195), (.190, .135, .115)])
KY = np.array([(.970, .945, .905), (.940, .890, .820), (.830, .745, .655), (.660, .560, .490), (.470, .390, .345)])


def rbf(P, C, D):
    """매끈한 옮김 (|r| 바탕 + 일차식)"""
    k = np.linalg.norm(C[:, None] - C[None], axis=2); A = np.c_[np.ones(len(C)), C]; n = len(C); M = np.zeros((n + 4, n + 4)); M[:n, :n] = k; M[:n, n:] = A; M[n:, :n] = A.T
    w = np.linalg.solve(M, np.r_[D, np.zeros((4, 3))]); return np.linalg.norm(P[:, None] - C[None], axis=2) @ w[:n] + np.c_[np.ones(len(P)), P] @ w[n:]


def gaze_mid(sp, el=20.):
    """eye_fit.gaze_mid 와 같은 셈 (scipy 없이 뉴턴)"""
    e = np.radians(el); Rv = np.array([[1, 0, 0], [0, np.cos(e), -np.sin(e)], [0, np.sin(e), np.cos(e)]]); M = Rv @ EL._eye_frame(sp, 1)[1] @ np.diag(sp['es'])
    t = np.linspace(0, 2 * np.pi, 361)[:-1]; r = EL.rim_r(sp['alm'], t); rim = np.stack([r * np.cos(t), r * np.sin(t), .6 * np.sqrt(np.clip(1 - r * r, 0, None))], 1) @ M.T; mid = (rim.max(0) + rim.min(0)) / 2

    def f(g):
        G = M @ EL.gaze(g, 1); c = G @ [0, 0, .62]; a = G @ [0, 1, 0]; return np.array([c[0] - mid[0], c[1] - mid[1], .3 * a[0]])
    g = np.zeros(3)
    for _ in range(30):
        J = np.stack([(f(g + d) - f(g - d)) / 2e-5 for d in np.eye(3) * 1e-5], 1); g = g - np.linalg.solve(J, f(g))
    return g


def eye_move(V, sel0, old, new):
    """눈 구멍 둘레: 옛 가장자리 → 새 가장자리 (바깥 살은 멀수록 덜 따라감)"""
    V0 = V.copy(); fr = lambda sp, r: .6 * np.sqrt(np.clip(1 - np.minimum(r, .985) ** 2, 0, None)) * sp['es'][2]
    for s in (1, -1):
        Q = EL._to_eye(V0, old, s); x, y = s * Q[:, 0], Q[:, 1]; rho = np.hypot(x, y); th = np.arctan2(y, x); r0 = EL.rim_r(old['alm'], th); r1 = EL.rim_r(new['alm'], th)
        c, si = s * np.cos(th), np.sin(th); f0, f1 = fr(old, r0), fr(new, r1)
        po = EL._from_eye(np.stack([c * r0, si * r0, f0], 1), old, s); pn = EL._from_eye(np.stack([c * r1, si * r1, f1], 1), new, s)
        w = 1 - EL.ss(rho, r0, r0 + 1.7); sel = sel0 & (np.sign(V0[:, 0]) == s) & (rho < 3.2) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.4)
        ins = rho < r0; k = r1 / r0; z = Q[:, 2] + (f1 - f0) * np.clip((Q[:, 2] + .05) / .45, 0, 1)
        Pi = EL._from_eye(np.stack([Q[:, 0] * k, Q[:, 1] * k, z], 1), new, s); Po = V0 + (pn - po) * w[:, None]
        V[sel] = np.where(ins[:, None], Pi, Po)[sel]
    return V


def ear_frame(A, B, C):
    M = (A + B) / 2; ab = B - A; ax = C - M; L = np.linalg.norm(ax); ax = ax / L; hb = np.linalg.norm(ab) / 2; ab = ab / (2 * hb); per = ab - (ab @ ax) * ax; per /= np.linalg.norm(per); n = np.cross(per, ax); n = n if n[2] > 0 else -n
    return M, ab, ax, per, n, L, hb


def ear_move(V, N, idx, sgn):
    """귀 조각: 옛 세모의 (높이 t, 가로 s, 두께 h) → 새 꼴 (넓은 밑, 볼록한 옆선, 둥근 끝, 오목한 앞)"""
    fl = np.array([sgn, 1, 1]); O = [RG.warp_p(np.array(q) * fl, rigid_head=True) for q in OLD_EAR]; M, ab, ax, per, n, L, hb = ear_frame(*O)
    q = V[idx] - M; h = q @ n; t = q @ ax / L; lat = q @ per; t1 = np.quantile(t, .998); edges = np.linspace(-.12, t1, 26); hw = np.zeros(25); mid = np.zeros(25)
    for i in range(25):
        k = (t >= edges[i] - .02) & (t <= edges[i + 1] + .02); a, b = (lat[k].min(), lat[k].max()) if k.any() else (0, 0); hw[i] = (b - a) / 2; mid[i] = (a + b) / 2
    c = (edges[1:] + edges[:-1]) / 2; s = np.clip((lat - np.interp(t, c, mid)) / np.maximum(np.interp(t, c, hw), 1e-4), -1, 1)
    # 두께: 같은 (t, s) 자리 판 가운데에서 앞뒤로
    X = np.stack([np.ones(len(t)), s, t, s * s, t * t, s * t, s * s * t, s ** 4, t ** 3], 1); hm = X @ np.linalg.lstsq(X, h, rcond=None)[0]; th = h - hm
    T_ = np.clip(t / t1, -.2, 1)
    M2, ab2, ax2, per2, n2, L2, hb2 = ear_frame(*[np.array(q) * mm * fl for q in (EAR_A, EAR_B, EAR_C)])
    u = np.clip(T_, 0, 1); w = np.where(T_ < 0, 1 - .15 * T_, .38 * (1 - u) + .62 * np.sqrt(np.clip(1 - u ** 2.1, 0, None))); W = hb2 * w
    ld = ab2 * (1 - ss(u, .0, .8))[:, None] + per2 * ss(u, .0, .8)[:, None]; ld /= np.linalg.norm(ld, axis=1, keepdims=True)
    bump = -(1 - s ** 2) * 7.5 * mm * (1 - .75 * u) * np.where(T_ < 0, np.clip(1 + T_ * 4, 0, 1), 1)      # 앞면이 깊게 오목
    curl = 1.6 * mm * s ** 4 * (1 - u)                                                              # 가장자리는 앞으로 살짝 말림
    side = -.8 * mm * np.sin(np.pi * u)                                                             # 끝이 안쪽으로 아주 조금 굽음
    P = M2 + ax2 * (T_ * L2)[:, None] + ld * (s * W + side * 0)[:, None] + n2 * (bump + curl + th * .95)[:, None]
    P[:, 0] -= sgn * 5 * mm * np.clip(.10 - T_, 0, .3) / .3 * (s > 0) * s; P[:, 1] -= 3 * mm * np.clip(.12 - T_, 0, .3) / .3 * (s < 0) * -s
    V[idx] = P; return u, s, th


def grain(P, D, cell=.00030, n=11, step=.00042, seed=5):
    """털 결을 따라 늘인 잔무늬 (−1~1): 결 방향으로 3차원 잡음을 이어 평균 — 그림 이음매가 생기지 않음"""
    rng = np.random.default_rng(seed); tab = rng.random(1 << 20).astype(np.float32); out = np.zeros(len(P))
    def noise(Q):
        q = Q / cell; i = np.floor(q).astype(np.int64); f = q - i; f = f * f * (3 - 2 * f); r = np.zeros(len(Q))
        for a in (0, 1):
            for b in (0, 1):
                for c in (0, 1):
                    h = ((i[:, 0] + a) * 73856093 ^ (i[:, 1] + b) * 19349663 ^ (i[:, 2] + c) * 83492791) & 0xFFFFF
                    r += tab[h] * (f[:, 0] if a else 1 - f[:, 0]) * (f[:, 1] if b else 1 - f[:, 1]) * (f[:, 2] if c else 1 - f[:, 2])
        return r
    for k in range(-n, n + 1): out += noise(P + D * (k * step))
    out /= 2 * n + 1; out -= out.mean(); return np.clip(out / (2.2 * out.std()), -1, 1)


def fields(P, eye, nose, lipy):
    """얼굴 자리 값 (mm): 가로, 눈 높이에서 위아래"""
    return np.abs(P[:, 0]) / mm, (P[:, 1] - eye[1]) / mm, P[:, 2] / mm


def mask(P, eye, g=0.):
    """짙음 0~1: 코·입·눈 둘레 가운데만 마름모. 이마·볼·턱 바깥으로 갈수록 크림 (경계 없이)"""
    x, y, z = fields(P, eye, None, None); yc = -6.
    dy = y - yc; b = np.where(dy > 0, 31., 29.); a = 34.
    r = ((x / a) ** 1.35 + (np.abs(dy) / b) ** 1.35) ** (1 / 1.35) + .10 * g
    d = 1 - ss(r, .26, 1.04)
    core = np.exp(-(x / 9.) ** 2 - ((y + 17.) / 13.) ** 2)                        # 코·입
    ring = np.exp(-((np.hypot((x - eye[0] / mm) / 1.05, y + .5) - 6.8) / 3.0) ** 2)     # 눈 둘레
    d = np.maximum(d * .80, core * 1.0); d = d + (1 - d) * .10 * ring
    streak = np.exp(-(x / 5.) ** 2) * ss(y, 2, 9) * (1 - ss(y, 12, 24)) ; d = d + (1 - d) * .22 * streak           # 이마 가운데 줄 (위로 사라짐)
    return np.clip(d * ss(z, 116., 138.), 0, 1)


def main():
    raw = open(PATH, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('starFace'): print('이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); UV1 = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(nv, 2).astype(float)
    V = rec[:, :3].astype(float); N = rec[:, 3:6].astype(float); V0 = V.copy(); N0 = N.copy(); BI = np.rint(rec[:, 13:17]).astype(int); BW = rec[:, 17:21].astype(float); J = RG.IDX
    wt = lambda *n: (BW * np.isin(BI, [J[q] for q in n])).sum(1)
    # 빛깔 그림 자리가 빈 가는 삼각형(그림 귀퉁이를 집어 감은 눈꺼풀에 검은 금으로 보임): 같은 자리의 옆 살 자리로
    bad = np.nonzero(np.abs(UV1[T]).max((1, 2)) < 1e-6)[0]; good = np.nonzero(np.abs(UV1).max(1) > 1e-6)[0]; oi = T[bad].ravel(); src = np.repeat([good[np.argmin(((V[good] - V[i]) ** 2).sum(1))] for i in T[bad][:, 0]], 3); ex = rec[oi].copy(); ex[:, 6:8] = rec[src, 6:8]
    T = T.copy(); T[bad] = np.arange(nv, nv + len(oi)).reshape(-1, 3); rec = np.r_[rec, ex]; UV1 = np.r_[UV1, UV1[src]]; nv = len(rec); m['nv'] = nv; V, N, V0, N0, BI, BW = (np.r_[A, A[oi]] for A in (V, N, V0, N0, BI, BW)); wt = lambda *n: (BW * np.isin(BI, [J[q] for q in n])).sum(1)
    ear = wt('earL', 'earR') > 0; key = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); par = np.arange(key.max() + 1)
    def find(a):
        while par[a] != a: par[a] = par[par[a]]; a = par[a]
        return a
    for t in key[T]:
        a = find(t[0])
        for q in t[1:]: par[find(q)] = a
    comp = np.array([find(k) for k in key]); ears = {}
    for s, n in ((1, 'earL'), (-1, 'earR')): ears[s] = np.nonzero(comp == comp[np.argmax(wt(n))])[0]
    PT = np.zeros(nv, int); PT[ears[1]] = 1; PT[ears[-1]] = 2; body = PT == 0; hw = wt('head', 'jaw')
    # 1 머리
    C, D = [], []
    for y, dx, dy in SIDE:
        k = body & (hw > .3) & (np.abs(V[:, 1] / mm - y) < 1.8) & (V[:, 0] > 0); i = np.nonzero(k)[0][np.argmax(V[k, 0])]; C.append(V[i] / mm); D.append((dx, dy, 0))
    eo = np.array(m['eye']) / mm; de = EYE_TO - eo
    for d in ((0, 0, 0), (6, 0, 0), (-6, 0, 0), (0, 5, 0), (0, -5, 0)): C.append(eo + d); D.append(de)
    for c, d in MID: C.append(c); D.append(d)
    for c in STILL: C.append(c); D.append((0, 0, 0))
    C, D = np.array(C, float), np.array(D, float); q = C[:, 0] > .1; C = np.r_[C, C[q] * [-1, 1, 1]]; D = np.r_[D, D[q] * [-1, 1, 1]]
    def lift(P):                                                                    # 4 입꼬리: 살짝 올라가게
        x, y, z = np.abs(P[:, 0]) / mm, P[:, 1] / mm, P[:, 2] / mm; return MOUTH_LIFT * np.exp(-((x - 10.5) / 4.6) ** 2 - ((y - 202.5) / 7.0) ** 2) * ss(z, 138, 150) + ss(z, 146, 154) * np.exp(-((y - 201.5) / 5.) ** 2) * (LOBE_UP * np.exp(-((x - 5.6) / 2.7) ** 2) - PEAK_DN * np.exp(-(x / 2.0) ** 2))      # 윗입술 가운데 봉우리와 양쪽 처짐을 얕게
    def move(P):
        P = np.atleast_2d(np.asarray(P, float)); d = rbf(P / mm, C, D); d[:, 1] += lift(P); return P + d * mm
    hn = ss(hw + .5 * wt('neck'), .15, .75)[:, None]; k = body & (hn[:, 0] > 0); V[k] = V[k] + (move(V[k]) - V[k]) * hn[k]
    for n in ('nose', 'mouth', 'mouthLow', 'tongue'): m[n] = [round(float(a), 6) for a in move(m[n])[0]]
    m['mouthWall'] = .5                                                          # 짧아진 주둥이: 입 안쪽 벽이 혀 위로 둥글게 튀어나오지 않게
    for n, dz in (('mouth', 1.2), ('mouthLow', 1.6), ('tongue', 1.6)): m[n][2] = round(m[n][2] - dz * mm, 6)          # 짧아진 주둥이 겉으로 비치지 않게
    m['whiskers']['pad'] = [round(float(a), 6) for a in move(m['whiskers']['pad'])[0]]
    m['tips']['head'] = m['nose'][:]
    # 2 눈
    s0 = m['lids']['spec']; old = dict(s0, eye=EYE_TO * mm, es=np.array(s0['es']), flat=True); R = old['R']
    es = np.array([EYE_W * mm / (2 * ALM[0] * R), EYE_H * mm / ((ALM[1] + ALM[2]) * R), old['es'][2]])
    new = dict(old, es=es, alm=ALM, kx=ALM[0], ky=max(ALM[1:3]), bow=BOW, tilt=float(np.radians(EYE_ROLL))); eye_move(V, body, old, new)
    # 3 귀
    ep = {s: ear_move(V, N, ears[s], s) for s in (1, -1)}
    for s, n in ((1, 'earL'), (-1, 'earR')): rec[ears[s], 13:21] = [J[n], 0, 0, 0, 1, 0, 0, 0]          # 귀는 통째로 귀 뼈 (밑이 머리 뼈를 섞어 따르면 새끼에서 안쪽 밑이 정수리 위로 뿔처럼 남음)
    # 법선
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(V - V0, axis=1) > 1e-7; far = mv & (np.linalg.norm(V - V0, axis=1) > .0004); N[mv] += (n1 - n0)[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True) + 1e-12
    kk = PT > 0; N[kk] = n1[kk]
    m['lids'] = EL.lid_morph(V, N, T, PT, new); m['eye'] = [round(float(a), 6) for a in new['eye']]; m['eyeShape'] = [round(float(a), 6) for a in es / [.92, .9, .92]]; m['eyeTilt'] = round(new['tilt'], 6); m['eyeGaze'] = [round(float(a), 6) for a in gaze_mid(new)]
    # 눈 구멍 바닥(눈알 뒤 평평한 살)이 눈꼬리에서 눈꺼풀로 잡혀, 감을 때 검은 조각으로 앞에 튀어나오던 점 빼기
    L_ = m['lids']; li = np.array(L_['i']); q4 = np.array(L_['q']).reshape(-1, 4); sd = np.array(L_['s']); rk = np.hypot(q4[:, 0], q4[:, 1]) / EL.rim_r(ALM, np.arctan2(q4[:, 1], sd * q4[:, 0])); fz = np.array([N[i] @ EL._eye_frame(new, s)[1][:, 2] for i, s in zip(li, sd)])
    keep = ~((rk < 1.10) & (q4[:, 2] < .06) & (q4[:, 2] > -.16) & (fz > .6)); print('눈꺼풀에서 뺀 바닥 점', int((~keep).sum()))
    for k_, n_ in (('i', 1), ('s', 1), ('q', 4), ('nm', 3), ('n1', 3)): L_[k_] = np.array(L_[k_]).reshape(-1, n_)[keep].ravel().tolist()
    eye = np.array(m['eye']); nose = np.array(m['nose'])
    # 5 털
    FL, LG, CB = rec[:, 11].astype(float), rec[:, 12].astype(float), rec[:, 8:11].astype(float); inn = np.zeros(nv, bool); inn[T[np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']]] = True
    x, y, z = np.abs(V[:, 0]) / mm, (V[:, 1] - eye[1]) / mm, V[:, 2] / mm; sg = np.sign(V[:, 0]); L = np.full(nv, 2.6)
    L += 2.4 * ss(x, 17, 30) * (1 - ss(y, 0, 14)) * ss(z, 108, 122)                                     # 볼
    L += .8 * ss(-y, 15, 26) * (1 - ss(z, 150, 158))                                                   # 턱 밑
    L += .9 * ss(y, 8, 18)                                                                              # 이마
    mz = np.exp(-(x / 13) ** 2 - ((y + 13) / 11) ** 2) * ss(z, 148, 158); L = L * (1 - mz) + 1.2 * mz        # 주둥이·콧등은 짧게
    de_ = np.minimum(*[np.linalg.norm(V - eye * [s, 1, 1], axis=1) for s in (1, -1)]) / mm; L *= .10 + .90 * ss(de_, 6.2, 13.)
    L *= .10 + .90 * ss(np.linalg.norm(V - nose, axis=1) / mm, 5., 11.)
    lp = FL / np.maximum(.0011, .0001); lipk = body & (hw > .5) & (FL < .00045) & (de_ > 9) & (y < -11)                           # 입술 둘레 짧은 털은 그대로
    w = ss(hw + .5 * wt('neck'), .3, .9) * body; FLn = FL * (1 - w) + L * mm * w; FLn = np.where(lipk | (FL < 1e-6), FL, FLn); dl = np.linalg.norm(V - np.array(m['mouth']), axis=1) / mm
    c = np.stack([sg * (.15 + .75 * ss(x, 8, 26)), np.where(y > 4, .75 * ss(y, 4, 14), -.55 * ss(-y, 2, 16)), -.35 - .5 * ss(-z, -150, -115)], 1); c /= np.linalg.norm(c, axis=1, keepdims=True); c *= .85
    CB = CB * (1 - w[:, None]) + c * w[:, None]; LG = LG * (1 - w) + .25 * w
    epar = np.zeros((nv, 3))
    for s in (1, -1):
        i = ears[s]; u, sl, th = ep[s]; epar[i] = np.stack([u, sl, th], 1); A_, B_, C_ = [np.array(q) * mm * [s, 1, 1] for q in (EAR_A, EAR_B, EAR_C)]; M2, ab2, ax2, per2, n2, _, _ = ear_frame(A_, B_, C_)
        front = th > 0; edge = ss(np.abs(sl), .80, .98); l = np.where(front, .8, 1.0) - .25 * edge
        tuft = front * (1 - ss(np.abs(sl + .52), .20, .46)) * (1 - ss(u, .34, .66)); l += 1.3 * tuft                      # 안쪽 앞 흰 털 뭉치
        FLn[i] = l * mm; LG[i] = .2; cc = ax2 * .85 + np.outer(sl, ab2) * .22; tk = ss(tuft, .1, .5)[:, None]; cc = cc * (1 - tk) + tk * (ab2 * .80 + ax2 * .55 + n2 * .05); CB[i] = cc
    FL = FLn
    # 입술: 다물었을 때 앞에서 보이는 입 안 살과, 그림의 한 점만 집던 살 → 짙은 입술 자리
    Z0 = np.repeat(np.arange(len(m['zones'])), m['zones']); mz = Z0 == m['mouthZone']; mo = np.array([0, m['mouth'][1], nose[2] - 3 * mm]); near = np.linalg.norm(V[T].mean(1) - mo, axis=1) < .022
    rimp = lip_seam(V, T[near], wt('jaw'), nose)
    see = np.nonzero(mz & near)[0]; vc = visible(V, T, see, np.nonzero(near)[0]); print('입 안 보임', [(int(n), *np.round(V[T[t]].mean(0) / mm, 1).tolist(), round(float(wt('jaw')[T[t]].mean()), 1)) for t, n in zip(see, vc) if n]); see = see[(vc > 2) & (np.abs(V[T[see]].mean(1)[:, 0]) > 6.2 * mm)]; e1, e2 = UV1[T[:, 1]] - UV1[T[:, 0]], UV1[T[:, 2]] - UV1[T[:, 0]]; ar = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]); dot = np.nonzero(near & ~mz & (ar < 1e-9))[0]; fixt = np.r_[see, dot]
    fk = near & ~mz & (ar > 1e-6) & (np.abs(V[T].mean(1)[:, 0]) < .004) & (N[T].mean(1)[:, 2] > .3); cc = V[T[fk]].mean(1); tt = np.nonzero(fk)[0][np.argmin(np.linalg.norm(cc - [0, rimp[0, 1] + .4 * mm, rimp[0, 2]], axis=1))]; spot = UV1[T[tt]].mean(0); rep = rec[:, 6].sum() / UV1[:, 0].sum()
    # 그 삼각형들만 쓰는 새 점을 만듦 (나머지는 그대로)
    old_i = T[fixt].ravel(); T = T.copy(); ni = np.arange(nv, nv + len(old_i)); T[fixt] = ni.reshape(-1, 3); print('짙은 입술로', len(see), '+', len(dot), '삼각형')
    grow = lambda A: np.concatenate([A, A[old_i]]); V, N, CB, FL, LG, epar, PT, hw, rec, V0, body = map(grow, (V, N, CB, FL, LG, epar, PT, hw, rec, V0, body)); UV1 = np.r_[UV1, np.tile(spot, (len(old_i), 1))]; rec[nv:, 6:8] = spot * rep
    li = np.array(m['lids']['i']); assert not np.isin(old_i, li).any(); nk = np.r_[wt('neck'), wt('neck')[old_i]]; nv = len(V); m['nv'] = nv; mzone = m['mouthZone']; Zn = Z0.copy(); Zn[see] = 9; so = np.argsort(Zn, kind='stable'); T = T[so]; m['zones'] = np.bincount(Zn, minlength=len(m['zones'])).tolist()
    # 6 빛깔: 구역(그림이 구워지기 전)과 그림
    m2 = dict(eye=eye, epar=epar, PT=PT, V=V, N=N, CB=CB, hw=ss(hw + .8 * nk, .02, .60), rim=rimp, spot=spot)
    paint(m, T, UV1, m2, b)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); c = V[T].mean(1); hd = (hw[T].mean(1) > .5) & (PT[T[:, 0]] == 0) & (Z != m['mouthZone']); d = mask(c[hd], eye); LEV = np.array([0.0, .07, .14, .21, .30, .42, .58, .78, 1.0]); rng = np.random.default_rng(3)
    lum = np.array([np.interp(q, KD, KC[:, 1]) for q in d]); zl = np.array(m['zoneRGB'])[1:10, 1]; f = np.interp(-lum, -zl, np.arange(9)); Z2 = Z.copy(); Z2[hd] = 1 + np.minimum(8, np.floor(f + rng.random(len(f))).astype(int))
    o = np.argsort(Z2, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist()
    # 7 코·홍채
    m['noseS'] = [.0047, .0038, .0030]; m['noseRGB'] = [.20, .145, .135]; FP.nose(m, V[body], w=4.6, h=3.7, d=3.0); FP.pupil(m, .28, .48)
    FP.iris(m, [0, .28, .45, .75, .93, 1.], [(.30, .52, .74), (.34, .58, .80), (.44, .69, .89), (.59, .82, .97), (.65, .87, .99), (.30, .50, .68)],
            young=[(.28, .46, .68), (.32, .52, .74), (.40, .62, .84), (.54, .76, .94), (.60, .81, .97), (.28, .45, .62)], glow=.02)
    m['starFace'] = 1; m['lipSpot'] = [float(a) for a in spot]
    rec[:, :3] = V; rec[:, 3:6] = N; rec[:, 8:11] = CB; rec[:, 11] = FL; rec[:, 12] = LG
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(PATH, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes() + UV1.astype('<f4').tobytes())
    fl = (np.einsum('ij,ij->i', np.cross(V0[T[:, 1]] - V0[T[:, 0]], V0[T[:, 2]] - V0[T[:, 0]]), np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])) < 0) & (PT[T[:, 0]] == 0); print('뒤집힌 삼각형', int(fl.sum()))


def paint(m, T, UV, q, b, size=2048):
    V, N, CB, PT, ep, eye = q['V'], q['N'], q['CB'], q['PT'], q['epar'], q['eye']; mz = np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']
    use = np.nonzero(((q['hw'][T].max(1) > 0) | (PT[T[:, 0]] > 0)) & ~mz)[0]; H = np.stack([UV[:, 0] * size - .5, (1 - UV[:, 1]) * size - .5], 1); row, colm, tri, bar, inside = [], [], [], [], []
    for t in use:
        p = H[T[t]]; lo = np.floor(p.min(0) - 2).astype(int); hi = np.ceil(p.max(0) + 2).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(size, hi[0] + 1)), np.arange(max(0, lo[1]), min(size, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1); dt = np.linalg.det(M)
        if abs(dt) < 1e-6 or not gx.size: continue
        s = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - s[0] - s[1], s[0], s[1]], 1); e = np.array([np.linalg.norm(p[2] - p[1]), np.linalg.norm(p[0] - p[2]), np.linalg.norm(p[1] - p[0])]) / abs(dt); out = (-B / e).max(1)      # 밖으로 나간 화소 수
        ok = out < 2.; row.append(gy.ravel()[ok]); colm.append(gx.ravel()[ok]); tri.append(np.full(ok.sum(), t)); bar.append(B[ok]); inside.append(out[ok])
    row, colm, tri, bar, inside = map(np.concatenate, (row, colm, tri, bar, inside)); o = np.argsort(-inside, kind='stable'); row, colm, tri, bar = row[o], colm[o], tri[o], bar[o]      # 안쪽 화소가 나중에 (이김)
    k = np.full((size, size), -1, np.int64); k[row, colm] = np.arange(len(row)); k = k[k >= 0]; row, colm, tri, bar = row[k], colm[k], tri[k], bar[k]
    at = lambda A: (A[T[tri]] * bar[..., None]).sum(1) if A.ndim > 1 else (A[T[tri]] * bar).sum(1)
    P, n, cb, w = at(V), at(N), at(CB), at(q['hw']); n /= np.linalg.norm(n, axis=1, keepdims=True); E = at(ep); pt = PT[T[tri, 0]] > 0; d = cb - (cb * n).sum(1)[:, None] * n; d /= np.linalg.norm(d, axis=1, keepdims=True) + 1e-9
    g = grain(P, d); g2 = grain(P, d, cell=.0009, n=9, step=.0009, seed=9)                                      # 가는 가닥 · 털 다발
    for young, suf in ((False, ''), (True, '_young')):
        fn = os.path.join(famload.MODEL, f'siamese_paint{suf}.png'); im = np.asarray(Image.open(fn).convert('RGB').resize((size, size), Image.BICUBIC)).astype(float) / 255; K = KY if young else KC; cur = im[row, colm]
        lid, pale = lid_edge(SP(m), P); dk = np.clip(mask(P, eye, g2 + .5 * g), 0, 1) * (1 - .22 * pale); c = np.stack([np.interp(dk, KD, K[:, i]) for i in range(3)], 1)
        under = ss(-n[:, 1], .15, .75) * ss(P[:, 2] / mm, 112, 126) * (1 - ss(P[:, 2] / mm, 150, 160)) * (1 - ss(dk, .05, .35)); under = np.maximum(under, (1 - ss(P[:, 1] / mm, 200, 214)) * (1 - ss(P[:, 2] / mm, 140, 152)) * ss(P[:, 2] / mm, 112, 126)); c = c + (np.array((.95, .905, .83)) - c) * (under * .6)[:, None]
        amp = .085 + .05 * dk; c = c * (1 + (amp * g + .06 * g2)[:, None]); c += (.10 * np.clip(g, 0, 1) ** 2 * dk)[:, None] * [1., .82, .66]           # 짙은 곳에도 가닥이 보이게 밝은 끝
        c += (np.array([.055, .038, .034]) - c) * lid[:, None]
        nr = np.nonzero(np.linalg.norm(P - q['rim'].mean(0), axis=1) < .03)[0]; ld = np.full(len(P), 9.); ld[nr] = np.concatenate([np.linalg.norm(P[i][:, None] - q['rim'][None], axis=2).min(1) for i in np.array_split(nr, 40)]) / mm; lk = (1 - ss(ld, .3, 2.2)) ** 1.3 * (1 - ss(np.abs(P[:, 0]) / mm, 6.5, 10.5)); c += (np.array([.135, .09, .08]) - c) * (lk * .85)[:, None]
        # 귀: 뒷면·테두리 짙은 갈색, 안쪽 밝은 분홍빛 갈색 + 흰 털 뭉치
        u, s, th = E.T; rim = np.array((.50, .41, .37) if young else (.200, .140, .118)); pk = np.array((.88, .72, .67) if young else (.76, .565, .505)); front = ss(th / mm, -.15, .35)
        a = front * (1 - ss(np.abs(s) + .10 * g2, .66, .97)) * (1 - ss(u + .05 * g2, .74, .98)); ce = rim * (1 + .14 * g + .08 * g2)[:, None]; pc = pk * (1 + .07 * g + .05 * g2)[:, None] * (1 - .20 * ss(u, .3, .9))[:, None] * (1 - .16 * ss(s, .1, .8))[:, None]
        ce = ce + (pc - ce) * a[:, None]; hair = ear_hair(u, s) * front; ce = ce + (np.array([.985, .955, .915]) - ce) * hair[:, None]
        root = (1 - ss(u, .0, .10)) * (1 - front) ; ce = ce + (np.array(K[1]) - ce) * (root * .5)[:, None]
        c = np.where(pt[:, None], ce, cur + (c - cur) * w[:, None]); im[row, colm] = np.clip(c, 0, 1); a_, b_ = int((1 - q['spot'][1]) * size), int(q['spot'][0] * size); print('입술 빛', im[a_, b_].round(2)); im[a_ - 3:a_ + 4, b_ - 3:b_ + 4] = (.115, .075, .068); Image.fromarray((im * 255 + .5).astype(np.uint8)).save(fn, optimize=True)


def lid_edge(sp, P):
    """눈꺼풀 가장자리 부드러운 짙은 선: 구멍 꼴에서 바깥으로 좁게 (감으면 선 하나로 만남) 과, 그 바깥 눈꺼풀 살 (조금 옅게 — 짙은 얼굴에서도 감은 선이 보이게)"""
    out = np.zeros(len(P)); pale = np.zeros(len(P))
    for s in (1, -1):
        Q = EL._to_eye(P, sp, s); d = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s * Q[:, 0])); ok = (Q[:, 2] > -.6) & (Q[:, 2] < 1.2) & (np.sign(P[:, 0]) == s)
        out = np.maximum(out, np.where(ok, .95 * (1 - ss(d, .03, .17)), 0)); pale = np.maximum(pale, np.where(ok, ss(d, .10, .22) * (1 - ss(d, .45, .95)), 0))
    return out, pale


def ear_hair(u, s, seed=21):
    """귀 안쪽 밑에서 위·바깥으로 가늘게 뻗는 흰 털 가닥 (한 가닥씩: 뿌리·방향·길이·휨, 끝으로 갈수록 가늘고 옅게)"""
    rng = np.random.default_rng(seed); x, y = s * (1 - .45 * u), u * 1.55; out = np.zeros(len(u)); near = np.nonzero((u < .8) & (s < .75))[0]; x, y = x[near], y[near]; o = np.zeros(len(near))
    for i in range(62):
        r = rng.random(6); a = r[0]; x0, y0 = -.93 + .10 * a + .06 * r[1] + .55 * max(0, .25 - a), -.06 + .78 * a       # 안쪽 가장자리를 따라 난 뿌리
        ang = np.radians(70 - 50 * r[2] * (1 - .3 * a)); L = (1.45 - .65 * a) * (.45 + .55 * r[3]); cu = (r[4] - .35) * .35; w0 = .014 + .012 * r[5]
        dx, dy = x - x0, y - y0; t = (dx * np.cos(ang) + dy * np.sin(ang)) / L; d = -dx * np.sin(ang) + dy * np.cos(ang) - cu * L * t * t; w = w0 * np.clip(1 - t, 0, 1) ** .6 + .003
        o = np.maximum(o, np.where((t > 0) & (t < 1), (1 - ss(np.abs(d) / w, .45, 1.15)) * (1 - .5 * ss(t, .4, 1.)) * (.62 + .38 * r[1]), 0))
    out[near] = o; return out


def SP(m):
    s = m['lids']['spec']; return dict(s, eye=np.array(s['eye']), es=np.array(s['es']))


def lip_seam(V, T, wj, nose):
    """다문 입술 선: 앞에서 보아 위(머리)에서 아래(턱) 살로 바뀌는 자리"""
    A, B, C = V[T[:, 0]], V[T[:, 1]], V[T[:, 2]]; d = (B[:, 0] - A[:, 0]) * (C[:, 1] - A[:, 1]) - (C[:, 0] - A[:, 0]) * (B[:, 1] - A[:, 1]); ok = np.abs(d) > 1e-14; A, B, C, T, d = A[ok], B[ok], C[ok], T[ok], d[ok]; out = []
    for x in np.arange(0, 9.1, .5) * mm:
        for s in (1, -1):
            for y in np.arange(nose[1] - 2 * mm, nose[1] - 14 * mm, -.15 * mm):
                q = s * x; w1 = ((q - A[:, 0]) * (C[:, 1] - A[:, 1]) - (C[:, 0] - A[:, 0]) * (y - A[:, 1])) / d; w2 = ((B[:, 0] - A[:, 0]) * (y - A[:, 1]) - (q - A[:, 0]) * (B[:, 1] - A[:, 1])) / d; k = (w1 >= 0) & (w2 >= 0) & (w1 + w2 <= 1)
                if not k.any(): break
                z = np.where(k, A[:, 2] + w1 * (B[:, 2] - A[:, 2]) + w2 * (C[:, 2] - A[:, 2]), -9); i = np.argmax(z)
                if z[i] < nose[2] - .030: break
                if wj[T[i]] @ [1 - w1[i] - w2[i], w1[i], w2[i]] > .5: out.append((q, y, z[i])); break
    out = np.array(out); print('입술 선', np.round((out[::4] - [0, nose[1], 0]) / mm, 1).tolist()); return out


def visible(V, T, idx, occ):
    """삼각형 idx 가운데 앞쪽 여러 방향 어디선가 보이는 것 (다문 입)"""
    A, B, C = V[T[occ, 0]], V[T[occ, 1]], V[T[occ, 2]]; e1, e2 = B - A, C - A; c0 = V[T[idx]].mean(1); out = np.zeros(len(idx), int); cs = [c0] + [c0 * .12 + V[T[idx, j]] * .88 for j in range(3)]
    for a in (-1.1, -.6, -.2, 0., .2, .6, 1.1):
        for e in (-.5, -.2, 0., .1, .25, .4):
            D = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)]); p = np.cross(D, e2); det = (e1 * p).sum(1); ok = np.abs(det) > 1e-15; inv = np.where(ok, 1 / np.where(ok, det, 1), 0);
            for c in cs:
                tv = (c + D * 2e-5)[:, None] - A[None]
                u = (tv * p).sum(2) * inv; q = np.cross(tv, e1[None]); v = (q @ D) * inv; t = (e2 * q).sum(2) * inv; out += ~(ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 2e-5)).any(1)
    return out


def scan(V, T, idx, m):
    """앞쪽 여러 방향에서 입 둘레를 .12mm 간격으로 훑어 맨 앞에 보이는 삼각형들"""
    out = []; X, Y = np.meshgrid(np.arange(-9, 9.01, .12) * mm, np.arange(-11, -4.5, .12) * mm); o = np.array(m['nose'])
    for a in (-.6, -.3, 0., .3, .6):
        for e in (-.2, 0., .25):
            D = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)]); r = np.array([np.cos(a), 0, -np.sin(a)]); u = np.cross(D, r); Q = (V[T[idx]] - o - [0, 0, -.006]); px, py, pz = Q @ r, Q @ u, Q @ D; x, y = X.ravel(), Y.ravel(); bz = np.full(len(x), -9.); bi = np.full(len(x), -1)
            ar = (px[:, 1] - px[:, 0]) * (py[:, 2] - py[:, 0]) - (px[:, 2] - px[:, 0]) * (py[:, 1] - py[:, 0])
            for t in np.nonzero(np.abs(ar) > 1e-13)[0]:
                k = np.nonzero((x >= px[t].min()) & (x <= px[t].max()) & (y >= py[t].min()) & (y <= py[t].max()))[0]
                if not len(k): continue
                w1 = ((x[k] - px[t, 0]) * (py[t, 2] - py[t, 0]) - (px[t, 2] - px[t, 0]) * (y[k] - py[t, 0])) / ar[t]; w2 = ((px[t, 1] - px[t, 0]) * (y[k] - py[t, 0]) - (x[k] - px[t, 0]) * (py[t, 1] - py[t, 0])) / ar[t]; g = (w1 >= 0) & (w2 >= 0) & (w1 + w2 <= 1); z = pz[t, 0] + w1 * (pz[t, 1] - pz[t, 0]) + w2 * (pz[t, 2] - pz[t, 0]); g &= z > bz[k]; bz[k[g]] = z[g]; bi[k[g]] = t
            out.append(np.unique(bi[bi >= 0]))
    return idx[np.unique(np.concatenate(out))]


def lips():
    """mouth_corner.py 가 입술을 옮긴 뒤 한 번 더: 다문 입술 사이로 비치는 입 안 살 → 짙은 입술빛 (--lips)"""
    raw = open(PATH, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); UV1 = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(nv, 2); V = rec[:, :3].astype(float)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); near = np.linalg.norm(V[T].mean(1) - [0, m['mouth'][1], m['nose'][2] - 3 * mm], axis=1) < .022; c = np.nonzero((Z == m['mouthZone']) & near)[0]
    # 가운데 앞 (아랫입술 바로 뒤) 살이 비치면 짙게 칠하지 않고 아래로 조금 낮춤: 벌린 입에서 혀 위로 짙은 조각이 올라와 보이지 않게
    rec = rec.copy(); wj = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == RG.IDX['jaw'])).sum(1); key = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); lip = np.zeros(key.max() + 1, bool); lip[key[T[Z != m['mouthZone']].ravel()]] = True
    inn = np.zeros(nv, bool); inn[T[Z == m['mouthZone']].ravel()] = True; inn &= (wj > .5) & ~lip[key] & (V[:, 2] > .144); ni = np.nonzero(near)[0]
    cy = V[(wj > .5) & lip[key] & (np.abs(V[:, 0]) < 1.5 * mm) & (V[:, 2] > .152), 1].max()                    # 아랫입술 마루 — 가운데를 조금 올려 윗입술 봉우리 밑 틈을 메움
    V[:, 1] += CREST * mm * np.exp(-(V[:, 0] / (2.6 * mm)) ** 2) * wj * ss(V[:, 2], .148, .153) * (1 - ss(cy - V[:, 1], .0008, .006))
    for it in range(5):
        v = c[np.isin(c, scan(V, T, ni, m))]; f = v[np.abs(V[T[v]].mean(1)[:, 0]) < .0062]; f = f[wj[T[f]].mean(1) > .5]
        if not len(f): break
        q = V[np.unique(T[f])]; d = np.linalg.norm(V[inn][:, None, ::2] - q[None, :, ::2], axis=2).min(1); V[inn, 1] -= .30 * mm * np.exp(-(d / (2.2 * mm)) ** 2)
    print('아랫입술 뒤 살 낮춤', it, '번'); print([(np.round(V[T[t]] / mm, 1).tolist(), round(float(wj[T[t]].mean()), 1)) for t in v]); rec[:, :3] = V; n = EL._vnormals(V, T); up_ = inn | ((wj > .5) & (V[:, 2] > .146)); rec[up_, 3:6] = n[up_]; c = v
    print('다문 입술로', len(c), '삼각형')
    if not len(c): return
    old = T[c].ravel(); T = T.copy(); T[c] = np.arange(nv, nv + len(old)).reshape(-1, 3); r2 = rec[old].copy(); sp = np.array(m['lipSpot']); r2[:, 6:8] = sp * (rec[:, 6].sum() / UV1[:, 0].sum()); r2[:, 11] = 0
    rec = np.r_[rec, r2]; UV1 = np.r_[UV1, np.tile(sp, (len(old), 1))]; m['nv'] = len(rec); Z[c] = 9; o = np.argsort(Z, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z, minlength=len(m['zones'])).tolist()
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(PATH, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes() + UV1.astype('<f4').tobytes())


if __name__ == '__main__': lips() if '--lips' in sys.argv else main()
