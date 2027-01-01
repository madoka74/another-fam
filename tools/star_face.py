#!/usr/bin/env python3
"""샴 얼굴을 둥글고 부드럽게 (0.14.90, 형선님 12/31 22:33 — 정면 사진 기준, 사실적인 샴보다 동글동글하고 귀여운 쪽).
만드는 차례의 맨 끝(back_weights 뒤, portraits 앞)에 한 번. 점·삼각형·무게는 그대로 두고 자리·털·빛깔만 바꿈:
1. 머리: 사진에서 잰 자리로 매끈하게 옮김 (둥근 볼·짧은 주둥이) 2. 눈 구멍: 둥근 아몬드 3. 귀: 넓은 밑·둥근 끝 4. 입꼬리 올림
5. 털 길이·결 (볼·턱 밑·이마·귀 가장자리) 6. 빛깔 그림: 가운데만 짙은 마름모 → 크림빛, 털 가닥 결 7. 코 그물·홍채 그라데이션 (몸 파일 값)
numpy·PIL 만 씀. 쓰기: python3 tools/star_face.py → mouth_corner.py siamese → star_face.py --lips → portraits.py siamese"""
import os, sys, json, struct
import numpy as np
from scipy.spatial import cKDTree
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
EYE_TO = np.array([float(os.environ.get('EYE_X', 10.25)), 219.7, 154.1])          # 새 눈 가운데
SIDE = [(242, -.6, -1.2), (237, -.4, -.6), (231, -.2, 0), (224, 0., 0), (217, .5, 0), (211, 1.0, 0), (206, 1.6, -.4), (201, 1.8, -1.0)]      # 옆선: 높이, 바깥, 위
MID = [((0, 247.4, 122), (0, -.8, 0)), ((0, 243, 112), (0, 0, 0)), ((0, 241.8, 142), (0, -2.2, .6)), ((0, 233, 155), (0, 0, .2)), ((0, 222, 161.6), (0, -1.2, -1.2)),
       ((0, 209, 170.5), (0, .6, -6.4)), ((0, 203.4, 166), (0, .2, -5.8)), ((0, 195.5, 152), (0, 2.0, -3.0)), ((0, 192, 142), (0, 3.4, -.5)), ((9, 194, 142), (0, 2.8, 0)),
       ((9.2, 205.4, 163), (.2, .3, -5.4)), ((9.5, 203.5, 152), (.4, .8, -3.0)), ((15, 212, 157), (1.0, 0, -.6)), ((12, 236, 150), (.6, -1.4, .4)), ((21, 230, 143), (0, -.4, -3.8)), ((21, 218, 150), (0, 0, -5.0)), ((26, 214, 141), (-.6, 0, -4.6)), ((26, 226, 138), (-.4, 0, -3.8)),
       ((20, 240, 112), (0, -.4, 0)), ((24, 228, 105), (0, 0, 0)), ((22, 212, 112), (1.0, 0, 0)), ((0, 233, 98), (0, .4, 0))]
STILL = [(0, 222, 88), (18, 222, 90), (20, 205, 92), (0, 190, 118), (14, 192, 116), (22, 196, 104), (0, 210, 80), (15, 180, 95)]
# ── 2. 눈 ──
EYE_W, EYE_H, EYE_ROLL = float(os.environ.get('EYE_W', 10.13)), float(os.environ.get('EYE_H', 7.76)), 38.2          # mm, ° (0.15.0 형선님 1/1 16:38 '샴과 벵갈 눈사이가 너무 멀어. 눈주위는 둥근아몬드지만 홍채는 둥근편이야': 정면 사진의 눈 가운데 사이/얼굴 폭 .42~.44, 눈 높이/폭 .86~.90. 전 11.2 × 6.9, 가운데 12.9)
IRIS_R = 5.1                                    # 둥근 홍채 반지름 mm: 위아래는 눈꺼풀에 살짝 가리고 양 눈꼬리에는 바깥의 짙은 부분이 남음


def cat_nose(m, V, w=4.6, h=3.7, d=3.0, out=1.3, fur=.3):
    """파인 콧구멍 코 (nose_mesh.py). 가운데 앞뒤 자리는 전 FP.nose 처럼 얼굴 겉에서 잼"""
    import nose_mesh as NM
    c = np.array(m['nose'], float); k = (np.abs(V[:, 0]) < .003) & (np.abs(V[:, 1] - c[1]) < .0025) & (V[:, 2] > c[2] - .02); c[2] = V[k, 2].max(); NM.put(m, 'cat', c, w, h, d, out, dy=.3, V=V, fur=fur)

ALM = (.95, .591, .704, -.229, -.076, .70, .478); BOW = .10          # 윗눈꺼풀이 홍채 위를 살짝 덮음 (놀란 눈이 되지 않게)
# ── 3. 귀 (왼쪽, mm): 안쪽 밑 · 바깥 밑 · 끝 ──
EAR_A, EAR_B, EAR_C = (8.2, 243.2, 138.5), (28.5, 223.5, 132.0), (31.0, 260.0, 139.0)          # 옆얼굴 사진(4): 눈에서 귀까지가 가까움 — 정면 윤곽은 그대로, 밑동은 앞으로 7~8mm, 끝은 11mm
OLD_EAR = ((.0080, .2535, .1010), (.0300, .2265, .1050), (.0490, .2830, .0955))
LOBE_UP, PEAK_DN = 1.05, .30
CREST = .7                                        # 아랫입술 가운데 마루 올림 mm
MOUTH_LIFT = .6                                   # 4 입꼬리 올림 mm (고양이 셋 같은 값)
# ── 몸 (0.14.98, 형선님 1/1 03:36 '목이 너무 가늘어 무슨 사탕같아 … 다리도 조금 두껍게'): 온몸 사진과 겹쳐 잰 목 앞선(높이 mm → z mm)과 반폭 ──
NECK_F = [(112, 98), (122, 107), (137, 118), (150, 126), (162, 132), (173, 136), (181, 138.5)]
NECK_W = [(126, 47), (144, 47), (156, 43), (168, 39), (180, 35), (190, 31.5), (198, 29.5), (206, 29.5)]
LEG_F, LEG_H, PAW = 1.50, 1.38, .90              # 앞다리·뒷다리 정강이·발 굵기 배


def body_fix(V, T, wt, ears_, idx, REST):
    """목을 볼 폭 그대로 어깨로 잇고(앞선·반폭을 사진 값으로), 다리를 굵게. 얼굴·등·배는 그대로"""
    P = V / mm; body = ~ears_; leg = {}
    g = [(i / 6, j / 6, 1 - (i + j) / 6) for i in range(7) for j in range(7 - i)]; tb = T[body[T].all(1)]; smp = lambda A: np.concatenate([a * A[tb[:, 0]] + b * A[tb[:, 1]] + c * A[tb[:, 2]] for a, b, c in g])      # 겉면을 고르게 찍은 점 (몸통 그물은 성겨 점만으로는 단면이 빔)
    SP = smp(P)
    for a in ('FL', 'FR', 'HL', 'HR'):
        w = wt(a + '1', a + '2'); w0 = wt(a + '0'); top = REST[idx[a + '1'], 1] / mm; k = body & (w > .5); ys, c = [], []
        for y in np.arange(0, top + 8, 4.):
            q = SP[(smp(w) > .5) & (np.abs(SP[:, 1] - y) < 4)][:, [0, 2]]
            if len(q) > 5: ys.append(y); c.append((q.min(0) + q.max(0)) / 2)
        ys, c = np.array(ys), np.array(c); leg[a] = (w, ys, c)
        S = LEG_F if a[0] == 'F' else LEG_H; y = P[:, 1]; s = PAW + (S - PAW) * ss(y, 11, 44); f = ss(w + .31 * w0, .05, .8) * (1 - .75 * ss(y, top - 6, top + 34)); q = body & (w + w0 > 0) & (y < top + 40)
        for j, ax in ((0, 0), (1, 2)):
            cc = np.interp(y, ys, c[:, j]); P[q, ax] = (cc + (P[:, ax] - cc) * (1 + (s - 1) * f))[q]
    legw = wt(*[a + i for a in ('FL', 'FR', 'HL', 'HR') for i in '12']); Q = smp(P); k = smp(legw) < .3; fy, fz = np.array(NECK_F, float).T; wy, wh = np.array(NECK_W, float).T; C, D = [], []
    for y in np.arange(114, 184, 6.):
        q = k & (np.abs(Q[:, 1] - y) < 3.2) & (Q[:, 2] > 66); X = Q[q]; X = X[X[:, 0] >= -1]; z0 = X[np.abs(X[:, 0]) < 9, 2].max(); h0 = X[:, 0].max(); zp = 72.; zf = max(np.interp(y, fy, fz), z0); h = max(h0, np.interp(y, wy, wh))
        for t in np.linspace(0, 1, 6):                        # 앞 가운데 → 옆: 지금 겉에서 그 각도의 점을 찾아 둥근 단면으로
            a = t * np.pi / 2; d = np.array([np.sin(a) / h0, np.cos(a) / (z0 - zp)]); pr = X[:, 0] * d[0] + (X[:, 2] - zp) * d[1]; i = np.argmax(pr)
            C.append(X[i]); e = 2 / 2.4; D.append(np.array([h * np.sin(a) ** e, X[i, 1], zp + (zf - zp) * np.cos(a) ** e]) - X[i])
    for y in np.arange(184, 209, 5.):                          # 턱 뒤 옆목
        for z in (70, 81, 92, 104, 116):
            q = k & (np.abs(Q[:, 1] - y) < 3) & (np.abs(Q[:, 2] - z) < 5) & (Q[:, 0] > 2)
            if q.any(): i = np.nonzero(q)[0][np.argmax(Q[q, 0])]; C.append(Q[i]); D.append((max(0, np.interp(y, wy, wh) * (1 if z > 90 else .97 if z > 75 else .92) - Q[i, 0]), 0, 0))
    for (z, y), (z1, y1) in (((112, 186), (139, 186.5)), ((125, 187), (142.5, 189.5))):
        q = k & (np.abs(Q[:, 0]) < 4) & (np.hypot(Q[:, 2] - z, Q[:, 1] - y) < 6)
        if q.any(): i = np.nonzero(q)[0][np.argmin(np.hypot(Q[q, 2] - z, Q[q, 1] - y))]; C.append([0, Q[i, 1], Q[i, 2]]); D.append((0, y1 - Q[i, 1], z1 - Q[i, 2]))
    for z, y in ((84, 227.5), (78, 223), (66, 213.5), (54, 206), (42, 200.5)):                     # 목덜미: 뒤통수에서 등으로 비스듬히
        q = k & (np.abs(Q[:, 0]) < 4) & (np.abs(Q[:, 2] - z) < 3) & (Q[:, 1] > 185)
        if q.any(): y0 = Q[q, 1].max(); C.append((0, y0, z)); D.append((0, max(0, y - y0), 0))
    still = [(0, 193, 153), (0, 200, 163), (0, 209, 167), (8, 200, 158), (0, 222, 160), (0, 235, 153), (0, 247, 126), (0, 240, 108), (0, 228, 91), (13, 222, 153), (22, 212, 146), (28, 222, 128), (28, 212, 132), (20, 200, 146), (28, 232, 120), (20, 243, 118), (33, 186, 40), (45, 150, 55), (30, 105, 60), (0, 100, 60), (0, 104, 30), (35, 150, 10), (0, 194, 10), (33, 100, 78), (0, 160, 0), (47, 128, 62), (40, 170, 62)]
    for c in still: C.append(c); D.append((0, 0, 0))
    C, D = np.array(C, float), np.array(D, float); _, u = np.unique(np.round(C, 2), axis=0, return_index=True); C, D = C[u], D[u]; q = C[:, 0] > .1; C[~q, 0] = 0; C = np.r_[C, C[q] * [-1, 1, 1]]; D = np.r_[D, D[q] * [-1, 1, 1]]
    r = body & (P[:, 2] > 20) & (legw < .98); mv = rbf(P[r], C, D) * ((1 - legw[r]) * ss(P[r, 2], 20, 48) * ss(P[r, 1], 92, 112))[:, None]; P[r] += mv
    # 등: 어깨에서 엉덩이까지 거의 곧게 (전엔 가운데가 꺼지고 엉덩이가 솟음)
    for z0 in ((-118, -100, -80, -60, -45, -30, -15, 0, 15, 30, 45),):
        S2 = smp(P); tp = np.array([S2[(np.abs(S2[:, 0]) < 5) & (np.abs(S2[:, 2] - z) < 5), 1].max() for z in z0]); tg = np.array([198.5, 201.5, 203.2, 204.2, 204.6, 204.7, 204.6, 204.2, 203.4, 202.4, 201.6]); d = np.interp(P[:, 2], z0, np.maximum(tg - tp, 0), left=0, right=0); P[body, 1] += (d * ss(P[:, 1], 140, 186))[body]
    # 이음매 고르기: 목·가슴·목덜미와 다리 붙는 자리의 턱을 이웃 평균으로 (얼굴·발은 그대로)
    key = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); n = key.max() + 1; e = np.unique(np.sort(np.r_[key[tb][:, :2], key[tb][:, 1:], key[tb][:, ::2]], axis=1), axis=0); e = e[e[:, 0] != e[:, 1]]; dg = np.maximum(np.bincount(e.ravel(), minlength=n), 1)
    Q = np.zeros((n, 3)); Q[key] = P; x, y, z = P[:, 0], P[:, 1], P[:, 2]; hd = wt('head', 'jaw', 'earL', 'earR')
    a = ss(z, 22, 45) * ss(y, 100, 116) * (1 - ss(hd, .55, .95)) * .75; lg = np.where(z > 0, .45 * ss(y, 20, 30) + .55 * ss(y, 72, 84) * (1 - ss(y, 112, 128)), (.45 * ss(y, 22, 34) + .55 * ss(y, 70, 84)) * (1 - ss(y, 118, 138))) * ss(np.abs(x), 8, 16) * (((z > 0) & (z < 100)) | (z < -40)) * .8; W = np.zeros(n); np.maximum.at(W, key, np.maximum(a, lg) * body); hl = np.zeros(n); hl[key] = (lg > a)
    for it in range(26):
        A = np.zeros((n, 3)); np.add.at(A, e[:, 0], Q[e[:, 1]]); np.add.at(A, e[:, 1], Q[e[:, 0]]); st = W * np.where(hl > 0, .6, .5 if it < 9 else 0); Q += (A / dg[:, None] - Q) * st[:, None]
    P[body] = Q[key][body]; return P * mm


def tail_smooth(V, BI, BW, J, RG):
    """꼬리: 마디에서 꺾이지 않게. 뼈 무게를 마디 가운데에서 다음 마디 가운데까지 고르게 잇고, 쉬는 꼴도 매끈한 곡선으로 옮김"""
    Q = [np.array(RG.REST[J[f'tail{k}']], float) for k in (1, 2, 3, 4)] + [np.array(RG.TIPS['tail4'], float)]; Q = np.array(Q); L = np.linalg.norm(np.diff(Q, axis=0), axis=1); W = sum(np.where(BI == J[f'tail{k}'], BW, 0).sum(1) for k in (1, 2, 3, 4)); i = np.nonzero(W > .02)[0]
    P = V[i]; best = np.full(len(i), 9.); u = np.zeros(len(i))
    for k in range(4):
        d = Q[k + 1] - Q[k]; t = np.clip((P - Q[k]) @ d / (d @ d), 0 if k else -.3, 1 if k < 3 else 1.3); e = np.linalg.norm(P - Q[k] - t[:, None] * d, axis=1); a = e < best; best[a] = e[a]; u[a] = (k + t)[a]
    h = np.clip(u - .5, 0, 3); k0 = np.minimum(h.astype(int), 2); f = h - k0; w = W[i]; BI, BW = BI.copy(), BW.copy(); BI[i] = np.stack([np.full(len(i), J['root']), np.array([J[f'tail{k}'] for k in (1, 2, 3, 4)])[k0], np.array([J[f'tail{k}'] for k in (1, 2, 3, 4)])[k0 + 1], np.full(len(i), J['root'])], 1); BW[i] = np.stack([1 - w, w * (1 - f), w * f, 0 * w], 1)
    g = np.linspace(0, 4, 401); C = np.stack([np.interp(g, range(5), Q[:, j]) for j in range(3)], 1); pad = 70; C2 = np.r_[2 * C[0] - C[pad:0:-1], C, 2 * C[-1] - C[-2:-pad - 2:-1]]; kn = np.exp(-(np.arange(-pad, pad + 1) / 30.) ** 2); kn /= kn.sum(); S = np.stack([np.convolve(C2[:, j], kn, 'valid') for j in range(3)], 1); D = S - C
    V[i] += np.stack([np.interp(u, g, D[:, j]) for j in range(3)], 1) * (w * ss(u, .2, .7))[:, None]; return BI, BW


# ── 6. 빛깔 (sRGB) ──
KD = [0, .22, .45, .72, 1.]
KC = np.array([(.930, .865, .765), (.865, .780, .680), (.590, .480, .395), (.300, .205, .150), (.150, .100, .082)])
KY = np.array([(.970, .945, .905), (.940, .890, .820), (.830, .745, .655), (.590, .480, .400), (.330, .250, .205)])


def rbf(P, C, D):
    """매끈한 옮김 (|r| 바탕 + 일차식)"""
    k = np.linalg.norm(C[:, None] - C[None], axis=2); A = np.c_[np.ones(len(C)), C]; n = len(C); M = np.zeros((n + 4, n + 4)); M[:n, :n] = k; M[:n, n:] = A; M[n:, :n] = A.T
    w = np.linalg.solve(M, np.r_[D, np.zeros((4, 3))]); return np.linalg.norm(P[:, None] - C[None], axis=2) @ w[:n] + np.c_[np.ones(len(P)), P] @ w[n:]


def gaze_mid(sp, el=20.):
    """eye_fit.gaze_mid 와 같은 셈 (scipy 없이 뉴턴)"""
    e = np.radians(el); Rv = np.array([[1, 0, 0], [0, np.cos(e), -np.sin(e)], [0, np.sin(e), np.cos(e)]]); M = Rv @ EL._eye_frame(sp, 1)[1] @ np.diag(sp['es'])
    t = np.linspace(0, 2 * np.pi, 361)[:-1]; r = EL.rim_r(sp['alm'], t); rim = np.stack([r * np.cos(t), r * np.sin(t), .6 * np.sqrt(np.clip(1 - r * r, 0, None))], 1) @ M.T; mid = (rim.max(0) + rim.min(0)) / 2

    a1 = np.linspace(0, np.pi, 61); a2 = np.linspace(0, 2 * np.pi, 121)[:-1]; A, B = np.meshgrid(a1, a2); S_ = np.stack([np.sin(A) * np.cos(B), np.cos(A), np.sin(A) * np.sin(B)], -1).reshape(-1, 3); M0 = EL._eye_frame(sp, 1)[1] @ np.diag(sp['es'])

    def solve(o):
        def f(g):
            G = M @ EL.gaze(g, 1); c = G @ [0, 0, .62]; a = G @ [0, 1, 0]; return np.array([c[0] - mid[0], c[1] - mid[1], .3 * (a[0] - o)])
        g = np.zeros(3)
        for _ in range(30):
            J = np.stack([(f(g + d) - f(g - d)) / 2e-5 for d in np.eye(3) * 1e-5], 1); g = g - np.linalg.solve(J, f(g))
        return g

    def slant(g):          # 정면에서 눈알 밖으로 나와 보이는 동공의 기운 정도: 윗끝과 아랫끝의 가로 차이 / 높이
        Q = (S_ * [.345, .58, .20] + [0, 0, .52]) @ EL.gaze(g, 1).T; vis = (Q[:, 0] ** 2 + Q[:, 1] ** 2 + (Q[:, 2] / .6) ** 2 > 1) & (Q[:, 2] > 0); P = (Q @ M0.T)[vis, :2]; y0, y1 = np.percentile(P[:, 1], [4, 96]); t, b = P[P[:, 1] > y1], P[P[:, 1] < y0]
        return ((t[:, 0].max() + t[:, 0].min()) - (b[:, 0].max() + b[:, 0].min())) / 2 / (y1 - y0)
    o0, o1 = 0., .05; s0, s1 = slant(solve(o0)), slant(solve(o1))          # 눈알에 비스듬히 잘린 동공이 정면에서 곧게 서게
    for _ in range(4):
        if abs(s1 - s0) < 1e-4: break
        o0, o1, s0 = o1, float(np.clip(o1 - s1 * (o1 - o0) / (s1 - s0), -.25, .25)), s1; s1 = slant(solve(o1))
    g = solve(o1); print('동공 기움', round(s1, 3), '보정', round(o1, 3))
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
    for A_ in (hw, mid): A_[1:-1] = (A_[:-2] + 2 * A_[1:-1] + A_[2:]) / 4
    c = (edges[1:] + edges[:-1]) / 2; s = np.clip((lat - np.interp(t, c, mid)) / np.maximum(np.interp(t, c, hw), 1e-4) * 1.16, -1, 1)
    # 두께: 같은 (t, s) 자리 판 가운데에서 앞뒤로
    X = np.stack([np.ones(len(t)), s, t, s * s, t * t, s * t, s * s * t, s ** 4, t ** 3], 1); hm = X @ np.linalg.lstsq(X, h, rcond=None)[0]; th = h - hm
    T_ = np.clip(t / t1, -.2, 1)
    M2, ab2, ax2, per2, n2, L2, hb2 = ear_frame(*[np.array(q) * mm * fl for q in (EAR_A, EAR_B, EAR_C)])
    u = np.clip(T_, 0, 1); w = np.where(T_ < 0, 1 - .15 * T_, .60 * (1 - u) + .40 * np.sqrt(np.clip(1 - u ** 2.1, 0, None))); W = hb2 * w
    ld = ab2 * (1 - ss(u, .0, .8))[:, None] + per2 * ss(u, .0, .8)[:, None]; ld /= np.linalg.norm(ld, axis=1, keepdims=True)
    bump = -(1 - np.abs(s) ** 2.2) * 14.5 * mm * (1 - .93 * u) * np.where(T_ < 0, np.clip(1 + T_ * 4, 0, 1), 1)      # 앞면이 깊게 오목
    curl = 1.6 * mm * s ** 4 * (1 - u)                                                              # 가장자리는 앞으로 살짝 말림
    side = -.8 * mm * np.sin(np.pi * u)                                                             # 끝이 안쪽으로 아주 조금 굽음
    P = M2 + ax2 * (T_ * L2)[:, None] + ld * (s * W + side * 0)[:, None] + n2 * (bump + curl + th * .95 * (1 - .8 * ss(np.abs(s), .78, 1.)))[:, None]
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
    dy = y - yc; b = np.where(dy > 0, 33., 31.); a = 38.
    r = ((x / a) ** 1.35 + (np.abs(dy) / b) ** 1.35) ** (1 / 1.35) + .10 * g
    d = 1 - ss(r, .34, 1.04)
    core = np.exp(-(x / 10.5) ** 2 - ((y + 19.) / 15.) ** 2)                        # 코·입
    ring = np.exp(-((np.hypot((x - eye[0] / mm) / 1.05, y + .5) - 7.) / 4.6) ** 2)     # 눈 둘레
    d = np.maximum(d * .90, core * 1.0); d = d + (1 - d) * .85 * ring
    streak = np.exp(-(x / 5.) ** 2) * ss(y, 2, 9) * (1 - ss(y, 12, 24)) ; d = d + (1 - d) * .22 * streak           # 이마 가운데 줄 (위로 사라짐)
    d = d * ss(z, 116., 138.)
    if EARB is not None: d = np.maximum(d, 1.0 * np.exp(-(EARB.query(P)[0] / mm / 8.0) ** 1.5))      # 귀 뒤 밑동 둘레: 귀의 짙은 털이 머리로 이어져 옅어짐 (사진 4)
    return np.clip(d, 0, 1)


def body_dark(P, n, young=False):
    """몸 짙음 0~1: 등은 옅은 황갈색, 가슴·배는 크림, 다리는 위에서 발끝으로 길게 번지며 짙게, 꼬리는 짙게 (사진 6·9)"""
    x, y, z = np.abs(P[:, 0]) / mm, P[:, 1] / mm, P[:, 2] / mm; up = ss(n[:, 1], -.35, .75)
    d = (.07 + .27 * up * ss(y, 130, 190)) * (1 - ss(z, -40, 112)); d += .06 * ss(-z, 60, 130)
    f = ss(-y, -120, -40) ** .95 * (z > -20) + ss(-y, -106, -38) ** .95 * (z <= -20)
    if young: d = d * .55; f = .55 * f ** 1.3 + .45 * ss(-y, -52, -16)                                 # 새끼 (사진 10·11): 짙은 것은 발뿐, 다리는 옅게
    d = np.maximum(d, .97 * f * (1 - ss(-z, 135, 150)))
    return np.maximum(d, .95 * ss(-z, 140, 185))


EARB = None                                  # 귀 뒤 밑동 점들 (main 이 귀를 옮긴 뒤 채움)


def main():
    global EARB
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
        P = np.atleast_2d(np.asarray(P, float)); d = rbf(P / mm, C, D); d[:, 1] += lift(P); Q = P / mm + d; ax = np.abs(Q[:, 0])
        k = ss(ax, 18.5, 26.) * ss(Q[:, 2], 128, 156) * ss(Q[:, 1], 190, 200) * (1 - ss(Q[:, 1], 234, 244)); Q[:, 0] -= np.sign(Q[:, 0]) * 5.0 * k; Q[:, 2] -= 4.0 * k        # 위에서 본 머리: 광대에서 주둥이로 둥글게 좁아짐 (전엔 앞이 네모난 상자)
        xq, yq = np.abs(Q[:, 0]), Q[:, 1]; br = ss(yq, 208.5, 212.5) * (1 - ss(yq, 218.5, 224.5)) * ss(Q[:, 2], 146, 152); Q[:, 2] += br * (.9 * np.exp(-(xq / 2.4) ** 2) - 1.3 * np.exp(-((xq - 5.2) / 1.5) ** 2))          # 0.15.0 콧대: 옆면이 꺾여 내려감 (그늘은 칠하지 않고 모양에서)
        return Q * mm
    hn = ss(hw + .5 * wt('neck'), .15, .75)[:, None]; k = body & (hn[:, 0] > 0); V[k] = V[k] + (move(V[k]) - V[k]) * hn[k]
    for n in ('nose', 'mouth', 'mouthLow', 'tongue'): m[n] = [round(float(a), 6) for a in move(m[n])[0]]
    m['mouthWall'] = .5                                                          # 짧아진 주둥이: 입 안쪽 벽이 혀 위로 둥글게 튀어나오지 않게
    for n, dz in (('mouth', 1.2), ('mouthLow', 1.6), ('tongue', 1.6)): m[n][2] = round(m[n][2] - dz * mm, 6)          # 짧아진 주둥이 겉으로 비치지 않게
    m['whiskers']['pad'] = [round(float(a), 6) for a in move(m['whiskers']['pad'])[0]]
    m['tips']['head'] = m['nose'][:]; m['whiskers']['thin'] = .30; m['whiskers']['rgb'] = [.78, .75, .70]
    V[:] = body_fix(V, T, wt, PT > 0, J, RG.REST)
    BI, BW = tail_smooth(V, BI, BW, J, RG); rec[:, 13:17] = BI; rec[:, 17:21] = BW
    # 2 눈
    s0 = m['lids']['spec']; old = dict(s0, eye=EYE_TO * mm, es=np.array(s0['es']), flat=True); R = old['R']
    es = np.array([EYE_W * mm / (2 * ALM[0] * R), EYE_H * mm / ((ALM[1] + ALM[2]) * R), old['es'][2]])
    new = dict(old, es=es, alm=ALM, kx=ALM[0], ky=max(ALM[1:3]), bow=BOW, doze=1, lean=.40, tilt=float(np.radians(EYE_ROLL))); eye_move(V, body, old, new)
    # 3 귀
    ep = {s: ear_move(V, N, ears[s], s) for s in (1, -1)}
    for s, n in ((1, 'earL'), (-1, 'earR')): rec[ears[s], 13:21] = [J[n], 0, 0, 0, 1, 0, 0, 0]          # 귀는 통째로 귀 뼈 (밑이 머리 뼈를 섞어 따르면 새끼에서 안쪽 밑이 정수리 위로 뿔처럼 남음)
    eb = np.concatenate([V[ears[s]][(ep[s][0] < .12) & (ep[s][2] < 0)] for s in (1, -1)]); EARB = cKDTree(eb)
    # 법선
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(V - V0, axis=1) > 1e-7; far = mv & (np.linalg.norm(V - V0, axis=1) > .0004); N[mv] += (n1 - n0)[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True) + 1e-12
    kk = PT > 0; N[kk] = n1[kk]
    m['lids'] = EL.lid_morph(V, N, T, PT, new); m['eye'] = [round(float(a), 6) for a in new['eye']]; m['eyeShape'] = [round(float(a), 6) for a in es / [.92, .9, .92]]; m['eyeTilt'] = round(new['tilt'], 6); m['eyeGaze'] = [round(float(a), 6) for a in gaze_mid(new)]
    # 눈 구멍 바닥(눈알 뒤 평평한 살)이 눈꼬리에서 눈꺼풀로 잡혀, 감을 때 검은 조각으로 앞에 튀어나오던 점 빼기
    L_ = m['lids']; li = np.array(L_['i']); q4 = np.array(L_['q']).reshape(-1, 4); sd = np.array(L_['s']); rk = np.hypot(q4[:, 0], q4[:, 1]) / EL.rim_r(ALM, np.arctan2(q4[:, 1], sd * q4[:, 0])); fz = np.array([N[i] @ EL._eye_frame(new, s)[1][:, 2] for i, s in zip(li, sd)])
    keep = ~((rk < 1.15) & (q4[:, 2] < .02) & (q4[:, 2] > -.45) & (fz > .33)); print('눈꺼풀에서 뺀 바닥 점', int((~keep).sum()))
    for k_, n_ in (('i', 1), ('s', 1), ('q', 4), ('nm', 3), ('n1', 3)): L_[k_] = np.array(L_[k_]).reshape(-1, n_)[keep].ravel().tolist()
    eye = np.array(m['eye']); nose = np.array(m['nose'])
    # 5 털
    FL, LG, CB = rec[:, 11].astype(float), rec[:, 12].astype(float), rec[:, 8:11].astype(float); inn = np.zeros(nv, bool); inn[T[np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']]] = True
    x, y, z = np.abs(V[:, 0]) / mm, (V[:, 1] - eye[1]) / mm, V[:, 2] / mm; sg = np.sign(V[:, 0]); L = np.full(nv, 2.6)
    L += .7 * ss(x, 17, 30) * (1 - ss(y, 0, 14)) * ss(z, 108, 122)                                     # 볼
    L += .3 * ss(-y, 15, 26) * (1 - ss(z, 150, 158))                                                   # 턱 밑
    ef = cKDTree(np.concatenate([V[ears[s_]][(ep[s_][0] < .10) & (ep[s_][2] > 0)] for s_ in (1, -1)])).query(V)[0] / mm; eb_ = (1 - ss(ef, 3., 10.)) * ss(z, 124, 131); L += 1.7 * eb_; bb_ = np.exp(-(EARB.query(V)[0] / mm / 4.5) ** 2); L += 1.9 * bb_          # 귀 밑 앞쪽 머리 털을 길게: 귀 밑동을 덮음 (사진 1)
    L += .3 * ss(y, 8, 18)                                                                              # 이마
    mz = np.exp(-(x / 13) ** 2 - ((y + 13) / 11) ** 2) * ss(z, 148, 158); L = L * (1 - mz) + 1.2 * mz        # 주둥이·콧등은 짧게
    t_ = np.linspace(0, 2 * np.pi, 91)[:-1]; r_ = EL.rim_r(ALM, t_); de_ = np.minimum(*[cKDTree(EL._from_eye(np.stack([s * r_ * np.cos(t_), r_ * np.sin(t_), .6 * np.sqrt(np.clip(1 - r_ * r_, 0, None))], 1), new, s)).query(V)[0] for s in (1, -1)]) / mm; L *= .10 + .90 * ss(de_, 2.6, 8.5)          # 눈 가운데가 아니라 눈꺼풀 가장자리에서 잰 거리로 짧게 (기울어진 눈꼬리의 긴 털이 감을 때 뜯겨 보이지 않게)
    L *= .10 + .90 * ss(np.linalg.norm(V - nose, axis=1) / mm, 5., 11.)
    lp = FL / np.maximum(.0011, .0001); lipk = body & (hw > .5) & (FL < .00045) & (de_ > 9) & (y < -11)                           # 입술 둘레 짧은 털은 그대로
    w = ss(hw + .5 * wt('neck'), .3, .9) * body; FLn = FL * (1 - w) + L * mm * w; FLn = np.where(lipk | (FL < 1e-6), FL, FLn); dl = np.linalg.norm(V - np.array(m['mouth']), axis=1) / mm
    c = np.stack([sg * (.15 + .75 * ss(x, 8, 26)), np.where(y > 4, .75 * ss(y, 4, 14), -.55 * ss(-y, 2, 16)), -.35 - .5 * ss(-z, -150, -115)], 1); c /= np.linalg.norm(c, axis=1, keepdims=True); c = c * (1 - eb_[:, None]) + eb_[:, None] * np.stack([sg * .35, .85 * np.ones(nv), -.15 * np.ones(nv)], 1); c = c * (1 - bb_[:, None]) + bb_[:, None] * np.stack([sg * .25, .80 * np.ones(nv), -.05 * np.ones(nv)], 1); c *= .85
    CB = CB * (1 - w[:, None]) + c * w[:, None]; LG = LG * (1 - w) + .25 * w
    bl = 3.0 - 1.1 * np.clip(wt(*[a + i for a in ('FL', 'FR', 'HL', 'HR') for i in '12']), 0, 1) + .3 * ss(z, 70, 110) * ss(-n1[:, 1], -.3, .3); FLn = np.where(body & (FL > .0004), FLn + (np.maximum(FL, bl * mm) - FLn) * (1 - w), FLn)      # 몸 털: 짧아도 결이 보이게
    epar = np.zeros((nv, 3))
    for s in (1, -1):
        i = ears[s]; u, sl, th = ep[s]; epar[i] = np.stack([u, sl, th], 1); A_, B_, C_ = [np.array(q) * mm * [s, 1, 1] for q in (EAR_A, EAR_B, EAR_C)]; M2, ab2, ax2, per2, n2, _, _ = ear_frame(A_, B_, C_)
        front = th > 0; edge = ss(np.abs(sl), .80, .98); l = np.where(front, .7, 1.0) - .80 * edge - .75 * (1 - ss(u, .06, .22)) * (1 - front)                 # 가장자리는 짧게 (길면 앞에서 찢어진 검은 조각으로 보임)
        tuft = front * (1 - ss(np.abs(sl + .52), .20, .46)) * (1 - ss(u, .34, .66)); l += .5 * tuft                      # 안쪽 앞 흰 털 뭉치
        FLn[i] = l * mm; LG[i] = .2; cc = ax2 * .85 + np.outer(sl, ab2) * .22; tk = ss(tuft, .1, .5)[:, None]; cc = cc * (1 - tk) + tk * (ab2 * .80 + ax2 * .55 + n2 * .05); CB[i] = cc
    FL = FLn
    for s in (1, -1):          # 눈 구멍 벽(가장자리보다 깊은 살)에는 털이 없게: 반쯤 감으면 눈알 위로 삐져 톱니로 보였음
        Q = EL._to_eye(V, new, s); r_ = np.hypot(Q[:, 0], Q[:, 1]); wl = (r_ < 1.3) & (Q[:, 2] > -1.2) & (Q[:, 2] < .6 * new['es'][2] * np.sqrt(np.clip(1 - np.minimum(r_, .985) ** 2, 0, None)) - .03) & (np.sign(V[:, 0]) == s); FL[wl] = .03 * mm; ed = (Q[:, 2] > -1.2) & (np.sign(V[:, 0]) == s); d_ = r_ - EL.rim_r(ALM, np.arctan2(Q[:, 1], s * Q[:, 0])); FL = np.where(ed, np.minimum(FL, (.03 + 3.2 * np.clip(d_ - .10, 0, None)) * mm), FL); fw = EL._eye_frame(new, s)[1][:, 2] + [0, .45, 0]; up_ = ss(np.sin(np.arctan2(Q[:, 1], s * Q[:, 0]) + .35), -.1, .5); wn = ed * up_ * .8 * (1 - ss(d_, .25, .55)) * ss(Q[:, 2], -.45, -.1); N = N + (fw / np.linalg.norm(fw) - N) * wn[:, None]; N = N / np.linalg.norm(N, axis=1, keepdims=True)          # 윗눈꺼풀 안쪽은 아래를 보는 살이라 늘 검게 져 눈썹을 찌푸린 듯 보임 → 빛 받는 쪽을 앞으로 돌림
        print('눈 구멍 벽 점', int(wl.sum()))
    # 입술: 다물었을 때 앞에서 보이는 입 안 살과, 그림의 한 점만 집던 살 → 짙은 입술 자리
    Z0 = np.repeat(np.arange(len(m['zones'])), m['zones']); mz = Z0 == m['mouthZone']; mo = np.array([0, m['mouth'][1], nose[2] - 3 * mm]); near = np.linalg.norm(V[T].mean(1) - mo, axis=1) < .022
    rimp = lip_seam(V, T[near], wt('jaw'), nose)
    see = np.nonzero(mz & near)[0]; vc = visible(V, T, see, np.nonzero(near)[0]); print('입 안 보임', [(int(n), *np.round(V[T[t]].mean(0) / mm, 1).tolist(), round(float(wt('jaw')[T[t]].mean()), 1)) for t, n in zip(see, vc) if n]); see = see[(vc > 2) & (np.abs(V[T[see]].mean(1)[:, 0]) > 6.2 * mm)]; e1, e2 = UV1[T[:, 1]] - UV1[T[:, 0]], UV1[T[:, 2]] - UV1[T[:, 0]]; ar = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]); dot = np.nonzero(near & ~mz & (ar < 1e-9) & ~np.isin(T, m['lids']['i']).any(1))[0]; fixt = np.r_[see, dot]
    fk = near & ~mz & (ar > 1e-6) & (np.abs(V[T].mean(1)[:, 0]) < .004) & (N[T].mean(1)[:, 2] > .3); cc = V[T[fk]].mean(1); tt = np.nonzero(fk)[0][np.argmin(np.linalg.norm(cc - [0, rimp[0, 1] + .4 * mm, rimp[0, 2]], axis=1))]; spot = UV1[T[tt]].mean(0); rep = rec[:, 6].sum() / UV1[:, 0].sum()
    # 그 삼각형들만 쓰는 새 점을 만듦 (나머지는 그대로)
    old_i = T[fixt].ravel(); T = T.copy(); ni = np.arange(nv, nv + len(old_i)); T[fixt] = ni.reshape(-1, 3); print('짙은 입술로', len(see), '+', len(dot), '삼각형')
    grow = lambda A: np.concatenate([A, A[old_i]]); V, N, CB, FL, LG, epar, PT, hw, rec, V0, body = map(grow, (V, N, CB, FL, LG, epar, PT, hw, rec, V0, body)); UV1 = np.r_[UV1, np.tile(spot, (len(old_i), 1))]; rec[nv:, 6:8] = spot * rep
    li = np.array(m['lids']['i']); _bad = np.isin(old_i, li); assert not _bad.any(), ('입 쪽 점이 눈꺼풀에', np.round(V0[old_i[_bad]] / mm, 1).tolist()[:12]); nk = np.r_[wt('neck'), wt('neck')[old_i]]; nv = len(V); m['nv'] = nv; mzone = m['mouthZone']; Zn = Z0.copy(); Zn[see] = 9; so = np.argsort(Zn, kind='stable'); T = T[so]; m['zones'] = np.bincount(Zn, minlength=len(m['zones'])).tolist()
    # 6 빛깔: 구역(그림이 구워지기 전)과 그림
    m2 = dict(eye=eye, epar=epar, PT=PT, V=V, N=N, CB=CB, hw=ss(hw + .8 * nk, .02, .60), rim=rimp, spot=spot)
    paint(m, T, UV1, m2, b)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); c = V[T].mean(1); hd = (hw[T].mean(1) > .5) & (PT[T[:, 0]] == 0) & (Z != m['mouthZone']); d = mask(c[hd], eye); LEV = np.array([0.0, .07, .14, .21, .30, .42, .58, .78, 1.0]); rng = np.random.default_rng(3)
    lum = np.array([np.interp(q, KD, KC[:, 1]) for q in d]); zl = np.array(m['zoneRGB'])[1:10, 1]; f = np.interp(-lum, -zl, np.arange(9)); Z2 = Z.copy(); Z2[hd] = 1 + np.minimum(8, np.floor(f + rng.random(len(f))).astype(int))
    o = np.argsort(Z2, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z2, minlength=len(m['zones'])).tolist()
    # 7 코·홍채
    m['noseS'] = [.0047, .0038, .0030]; m['noseRGB'] = [.20, .145, .135]; cat_nose(m, V[body]); FP.pupil(m, .36, .57, .20)
    FP.iris(m, [0, .35, .60, .82, .94, 1.], [(.52, .75, .92), (.64, .84, .97), (.53, .77, .95), (.38, .63, .88), (.13, .24, .38), (.05, .05, .055)],
            young=[(.38, .56, .76), (.52, .72, .90), (.40, .62, .84), (.28, .48, .74), (.13, .25, .42), (.05, .08, .13)], glow=.02)
    m['eye'][1] = round(m['eye'][1] - .0001, 6)          # 눈알만 .5mm 위로 (눈꺼풀 lids.spec.eye 는 그대로): 비스듬한 윗눈꺼풀이 동공 윗끝에 살짝 닿게. 눈길(gaze)로 올리면 동공이 납작해짐
    FP.iris_round(m, IRIS_R); m['iris']['streak'] = .10; m['glint'] = [[.95, 1.75, 1.3, 1.05, .62]]          # 눈 속 반사빛 하나: 동공 가운데에서 mm (가로, 세로, 반지름 둘), 진하기
    k_ = PT > 0; np.savez(os.path.join(famload.ROOT, 'tools', '_siamese_ear_cache.npz'), V=V[k_], E=epar[k_])       # 벵갈 귀 칠하기가 씀 (cat_twin.py)
    m['starFace'] = 1; m['lipSpot'] = [float(a) for a in spot]
    rec[:, :3] = V; rec[:, 3:6] = N; rec[:, 8:11] = CB; rec[:, 11] = FL; rec[:, 12] = LG
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(PATH, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes() + UV1.astype('<f4').tobytes())
    fl = (np.einsum('ij,ij->i', np.cross(V0[T[:, 1]] - V0[T[:, 0]], V0[T[:, 2]] - V0[T[:, 0]]), np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])) < 0) & (PT[T[:, 0]] == 0); print('뒤집힌 삼각형', int(fl.sum()))


def raster(T, UV, use, size):
    """빛깔 그림의 화소마다: 어느 삼각형의 어디인지 (가장자리 밖 2화소까지)"""
    H = np.stack([UV[:, 0] * size - .5, (1 - UV[:, 1]) * size - .5], 1); row, colm, tri, bar, inside = [], [], [], [], []
    for t in use:
        p = H[T[t]]; lo = np.floor(p.min(0) - 2).astype(int); hi = np.ceil(p.max(0) + 2).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(size, hi[0] + 1)), np.arange(max(0, lo[1]), min(size, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1); dt = np.linalg.det(M)
        if abs(dt) < 1e-6 or not gx.size: continue
        s = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - s[0] - s[1], s[0], s[1]], 1); e = np.array([np.linalg.norm(p[2] - p[1]), np.linalg.norm(p[0] - p[2]), np.linalg.norm(p[1] - p[0])]) / abs(dt); out = (-B / e).max(1)      # 밖으로 나간 화소 수
        ok = out < 2.; row.append(gy.ravel()[ok]); colm.append(gx.ravel()[ok]); tri.append(np.full(ok.sum(), t)); bar.append(B[ok]); inside.append(out[ok])
    row, colm, tri, bar, inside = map(np.concatenate, (row, colm, tri, bar, inside)); o = np.argsort(-inside, kind='stable'); row, colm, tri, bar = row[o], colm[o], tri[o], bar[o]      # 안쪽 화소가 나중에 (이김)
    k = np.full((size, size), -1, np.int64); k[row, colm] = np.arange(len(row)); k = k[k >= 0]; row, colm, tri, bar = row[k], colm[k], tri[k], bar[k]
    return row, colm, tri, bar


def paint(m, T, UV, q, b, size=2048):
    V, N, CB, PT, ep, eye = q['V'], q['N'], q['CB'], q['PT'], q['epar'], q['eye']; mz = np.repeat(np.arange(len(m['zones'])), m['zones']) == m['mouthZone']
    use = np.nonzero(~mz)[0]; row, colm, tri, bar = raster(T, UV, use, size)
    at = lambda A: (A[T[tri]] * bar[..., None]).sum(1) if A.ndim > 1 else (A[T[tri]] * bar).sum(1)
    P, n, cb, w = at(V), at(N), at(CB), at(q['hw']); n /= np.linalg.norm(n, axis=1, keepdims=True); E = at(ep); pt = PT[T[tri, 0]] > 0; d = cb - (cb * n).sum(1)[:, None] * n; d /= np.linalg.norm(d, axis=1, keepdims=True) + 1e-9
    g = grain(P, d); g2 = grain(P, d, cell=.0009, n=9, step=.0009, seed=9)                                      # 가는 가닥 · 털 다발
    for young, suf in ((False, ''), (True, '_young')):
        fn = os.path.join(famload.MODEL, f'siamese_paint{suf}.png'); im = np.asarray(Image.open(fn).convert('RGB').resize((size, size), Image.BICUBIC)).astype(float) / 255; K = KY if young else KC; cur = im[row, colm]
        lid, pale = lid_edge(SP(m), P); dk = np.clip(mask(P, eye, g2 + .5 * g), 0, 1)
        if young: x_, y_ = np.abs(P[:, 0]) / mm, (P[:, 1] - eye[1]) / mm; dk = np.maximum(dk ** 1.35 * .66, 1.15 * np.exp(-(x_ / 9.5) ** 2 - ((y_ + 17.) / 11.5) ** 2) * ss(P[:, 2] / mm, 138, 152) * (1 + .15 * g2))      # 새끼: 코·입 둘레만 짙고 눈 둘레는 옅은 갈색 (사진 10·11)
        dk = np.clip(dk, 0, 1) * (1 - .22 * pale); dk = np.clip(dk * w + (body_dark(P, n, young) + (.05 * g2 + .03 * g)) * (1 - w * ss(P[:, 2] / mm, 62, 112)), 0, 1); c = np.stack([np.interp(dk, KD, K[:, i]) for i in range(3)], 1)
        under = ss(-n[:, 1], .15, .75) * ss(P[:, 2] / mm, 112, 126) * (1 - ss(P[:, 2] / mm, 150, 160)) * (1 - ss(dk, .05, .35)); under = np.maximum(under, (1 - ss(P[:, 1] / mm, 200, 214)) * (1 - ss(P[:, 2] / mm, 140, 152)) * ss(P[:, 2] / mm, 112, 126)); c = c + (np.array((.95, .905, .83)) - c) * (under * .6)[:, None]
        amp = .065 + .05 * dk; c = c * (1 + (amp * g + .06 * g2)[:, None]); c += (.10 * np.clip(g, 0, 1) ** 2 * dk)[:, None] * [1., .82, .66]           # 짙은 곳에도 가닥이 보이게 밝은 끝
        c += (np.array([.022, .015, .013]) - c) * lid[:, None]
        nr = np.nonzero(np.linalg.norm(P - q['rim'].mean(0), axis=1) < .03)[0]; ld = np.full(len(P), 9.); ld[nr] = np.concatenate([np.linalg.norm(P[i][:, None] - q['rim'][None], axis=2).min(1) for i in np.array_split(nr, 40)]) / mm; lk = (1 - ss(ld, .3, 2.2)) ** 1.3 * (1 - ss(np.abs(P[:, 0]) / mm, 4.5, 8.0)); c += (np.array([.135, .09, .08]) - c) * (lk * .6)[:, None]
        # 귀: 뒷면·테두리 짙은 갈색, 안쪽 밝은 분홍빛 갈색 + 흰 털 뭉치
        u, s, th = E.T; rim = np.array((.36, .28, .235) if young else (.200, .140, .118)); pk = np.array((.88, .72, .67) if young else (.76, .565, .505)); front = ss(th / mm, -.15, .35)
        a = front * (1 - ss(np.abs(s) + .10 * g2, .66, .97)) * (1 - ss(u + .05 * g2, .74, .98)); ce = rim * (1 + .14 * g + .08 * g2)[:, None]; pc = pk * (1 + .07 * g + .05 * g2)[:, None] * (1 - .20 * ss(u, .3, .9))[:, None] * (1 - .16 * ss(s, .1, .8))[:, None]
        ce = ce + (pc - ce) * a[:, None]; hair = .55 * ear_hair(u, s) * front * ss(u, .02, .16); ce = ce + (np.array([.93, .86, .80]) - ce) * hair[:, None]
        root = (1 - ss(u + .09 * g2 + .05 * g, .04, .42)) * (1 - front); ce = ce + (np.array((.46, .36, .29) if young else (.315, .215, .155)) * (1 + .16 * g + .10 * g2)[:, None] - ce) * (root * .9)[:, None]          # 뒤 밑동은 머리 털빛으로 이어짐 (사진 4)
        c = np.where(pt[:, None], ce, c); im[row, colm] = np.clip(c, 0, 1); a_, b_ = int((1 - q['spot'][1]) * size), int(q['spot'][0] * size); print('입술 빛', im[a_, b_].round(2)); im[a_ - 3:a_ + 4, b_ - 3:b_ + 4] = (.115, .075, .068); Image.fromarray((im * 255 + .5).astype(np.uint8)).save(fn, optimize=True)


def lid_edge(sp, P, w=1.15):
    """눈꺼풀 가장자리 부드러운 짙은 선: 구멍 꼴에서 바깥으로 좁게 (감으면 선 하나로 만남) 과, 그 바깥 눈꺼풀 살 (조금 옅게 — 짙은 얼굴에서도 감은 선이 보이게)"""
    out = np.zeros(len(P)); pale = np.zeros(len(P))
    for s in (1, -1):
        Q = EL._to_eye(P, sp, s); d = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s * Q[:, 0])); ok = (Q[:, 2] > -.6) & (Q[:, 2] < 1.2) & (np.sign(P[:, 0]) == s)
        # 살 위에서 잰 mm 로 한 바퀴 고른 가는 테 (비탈진 안쪽 위가 더 넓고 짙게 보이지 않게). 가장자리 깊이는 실제 살에서 읽음
        a_ = np.arctan2(Q[:, 1], s * Q[:, 0]); e_ = np.nonzero(ok & (np.abs(d) < .05) & (Q[:, 2] > -.35))[0]; t_ = np.linspace(-np.pi, np.pi, 361)[:-1]; r_ = EL.rim_r(sp['alm'], t_)
        if len(e_) < 50: continue
        nz_ = np.array([np.percentile(Q[e_[np.argsort(np.abs(np.angle(np.exp(1j * (a_[e_] - a)))))[:max(6, len(e_) // 40)]], 2], 85) for a in t_[::10]]); nz_ = np.convolve(np.r_[nz_[-2:], nz_, nz_[:2]], [.1, .2, .4, .2, .1], 'valid'); nz_ = np.interp(np.arange(360) / 10, np.arange(37), np.r_[nz_, nz_[0]])
        dm = cKDTree(EL._from_eye(np.stack([s * r_ * np.cos(t_), r_ * np.sin(t_), nz_], 1), sp, s)).query(P, distance_upper_bound=.004)[0] * 1e3; dm = np.where(d < 0, 0, dm)
        iu = np.exp(-(np.angle(np.exp(1j * (a_ - 2.35))) / .75) ** 2)          # 안쪽 위는 눈두덩 그늘이 이미 져서 테를 옅게 (짙으면 화나 보임)
        out = np.maximum(out, np.where(ok, .95 * (1 - ss(dm, .35, w)), 0)); pale = np.maximum(pale, np.where(ok, ss(d, .10, .22) * (1 - ss(d, .45, .95)), 0))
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


CHIN = 2.3                                        # 다문 입에서 아랫입술·턱을 뒤로 mm (윗입술이 앞, 턱은 뒤 — 사진 4)
LIPF = 1.2                                        # 윗입술 아랫단을 앞으로 mm (코 밑에서 곧게 내려와 아랫입술을 덮음)


def chin(V, wj):
    """옆에서 본 입: 윗입술은 코 밑에서 곧게, 아랫입술·턱은 그 뒤로 둥글게 (전엔 아래가 앞으로 나와 부정교합처럼 보였음)"""
    x, y, z = np.abs(V[:, 0]) / mm, V[:, 1] / mm, V[:, 2] / mm; P = V.copy(); side = 1 - ss(x, 6., 14.)
    # 입술 선을 가로질러 이어지는 옮김이라(위는 앞으로, 아래로 갈수록 뒤로) 다문 입에 틈이 생기지 않음
    P[:, 2] += mm * (LIPF * np.exp(-((y - 204.) / 2.) ** 2) * (1 - ss(x, 4., 11.)) * ss(z, 148, 155) - CHIN * ss(202.6 - y, 0, 4.2) * side * ss(z, 138, 152) * (.75 + .25 * ss(y, 194, 198)))
    return P


def lips():
    """mouth_corner.py 가 입술을 옮긴 뒤 한 번 더: 다문 입술 사이로 비치는 입 안 살 → 짙은 입술빛 (--lips)"""
    raw = open(PATH, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); UV1 = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(nv, 2); V = rec[:, :3].astype(float)
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); near = np.linalg.norm(V[T].mean(1) - [0, m['mouth'][1], m['nose'][2] - 3 * mm], axis=1) < .022; c = np.nonzero((Z == m['mouthZone']) & near)[0]
    # 가운데 앞 (아랫입술 바로 뒤) 살이 비치면 짙게 칠하지 않고 아래로 조금 낮춤: 벌린 입에서 혀 위로 짙은 조각이 올라와 보이지 않게
    rec = rec.copy(); wj = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == RG.IDX['jaw'])).sum(1); key = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); lip = np.zeros(key.max() + 1, bool); lip[key[T[Z != m['mouthZone']].ravel()]] = True
    inn = np.zeros(nv, bool); inn[T[Z == m['mouthZone']].ravel()] = True; inn &= (wj > .5) & ~lip[key] & (V[:, 2] > .144); ni = np.nonzero(near)[0]
    V[:] = chin(V, wj); m['tongue'][2] = round(m['tongue'][2] - 1.5 * mm, 6); m['mouthLow'][2] = round(m['mouthLow'][2] - .6 * CHIN * mm, 6)
    cy = V[(wj > .5) & lip[key] & (np.abs(V[:, 0]) < 1.5 * mm) & (V[:, 2] > .152), 1].max()                    # 아랫입술 마루 — 가운데를 조금 올려 윗입술 봉우리 밑 틈을 메움
    V[:, 1] += CREST * mm * np.exp(-(V[:, 0] / (2.6 * mm)) ** 2) * wj * ss(V[:, 2], .148, .153) * (1 - ss(cy - V[:, 1], .0008, .006))
    for it in range(5):
        v = c[np.isin(c, scan(V, T, ni, m))]; f = v[np.abs(V[T[v]].mean(1)[:, 0]) < .0062]; f = f[wj[T[f]].mean(1) > .5]
        if not len(f): break
        q = V[np.unique(T[f])]; d = np.linalg.norm(V[inn][:, None, ::2] - q[None, :, ::2], axis=2).min(1); V[inn, 1] -= .30 * mm * np.exp(-(d / (2.2 * mm)) ** 2)
    print('아랫입술 뒤 살 낮춤', it, '번'); print([(np.round(V[T[t]] / mm, 1).tolist(), round(float(wj[T[t]].mean()), 1)) for t in v]); rec[:, :3] = V; n = EL._vnormals(V, T); up_ = inn | ((wj > .5) & (V[:, 2] > .146)); lu = (V[:, 2] > .146) & (np.abs(V[:, 1] - .203) < .007) & (np.abs(V[:, 0]) < .013); up_ |= lu; rec[up_, 3:6] = n[up_]; c = v
    fl = (wj > .5) & ~inn & (V[:, 2] > .140); e = cy - V[:, 1]; rec[fl, 11] = np.maximum(rec[fl, 11], (1.5 * mm * ss(e, .0002, .0022))[fl]); cb = np.stack([.25 * np.sign(V[:, 0]) * ss(np.abs(V[:, 0]), .002, .01), np.full(nv, -.75), np.full(nv, .05)], 1); rec[fl, 8:11] = cb[fl]; g_ = (fl * .7 * (1 - ss(e, .003, .007)) * (1 - ss(np.abs(V[:, 0]), .008, .013)))[:, None]; q_ = rec[:, 3:6] * (1 - g_) + g_ * np.stack([V[:, 0] * 45, np.full(nv, -.55), np.full(nv, .8)], 1); rec[:, 3:6] = q_ / np.linalg.norm(q_, axis=1, keepdims=True)          # 하늘빛을 받아 회색 판처럼 번들거리지 않게
             # 아랫입술 판도 털에 묻히게
    print('다문 입술로', len(c), '삼각형')
    if not len(c): return
    T_c = T[c].copy(); old = T[c].ravel(); T = T.copy(); T[c] = np.arange(nv, nv + len(old)).reshape(-1, 3); r2 = rec[old].copy(); sp = np.array(m['lipSpot']); r2[:, 6:8] = sp * (rec[:, 6].sum() / UV1[:, 0].sum()); r2[:, 11] = 0
    rec = np.r_[rec, r2]; UV1 = np.r_[UV1, np.broadcast_to(sp, (len(old), 2))]; m['nv'] = len(rec); Z[c] = 9; o = np.argsort(Z, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z, minlength=len(m['zones'])).tolist()
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(PATH, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes() + UV1.astype('<f4').tobytes())


if __name__ == '__main__': lips() if '--lips' in sys.argv else main()
