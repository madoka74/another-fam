#!/usr/bin/env python3
"""닥스훈트 몸·얼굴을 실제 사진에 겹쳐 맞춤 (0.14.98, 형선님 1/1 04:15 '이 방향으로 강아지들도 진행해봐', 04:18 '비율과 디테일이 중요한거니').
만드는 차례의 맨 끝(back_weights 뒤)에 한 번. 점·무게는 그대로 두고 자리·털·빛깔만 바꿈. 다리·등뼈 뼈 자리는 그대로(걸음·자세 그대로), 턱·귀·꼬리 뼈만 옮김.
사진과 견준 값(등 높이 = 1): 가슴 밑 .31 → .25, 목 굵기 .29 → .40, 머리 길이 .88 → .77, 주둥이 두께 .21 → .27, 앞다리 .20 → .15, 뒷다리 .17 → .12.
쓰기: python3 tools/dach_shape.py [본디 몸 파일]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
famload.setenv('dachshund')
import eyelids as EL
ss = EL.ss; mm = 1e-3
PATH = os.path.join(famload.MODEL, 'dachshund.bin')


def sm(x, *p):
    """마디 사이를 매끈하게 잇는 값"""
    xs = np.array([a for a, _ in p], float); ys = np.array([b for _, b in p], float); i = np.clip(np.searchsorted(xs, x) - 1, 0, len(xs) - 2); t = np.clip((x - xs[i]) / (xs[i + 1] - xs[i]), 0, 1)
    d = np.gradient(ys, xs); h = xs[i + 1] - xs[i]; t2, t3 = t * t, t * t * t
    return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * d[i] + (3 * t2 - 2 * t3) * ys[i + 1] + (t3 - t2) * h * d[i + 1]


HC = np.array([0, 195.7, 131.5]); U = np.array([0, .447, .894]); P0 = HC + [0, -21, -23]
EYE_S = 1.07; EYE_X = 12.83; EYE_DY = .2; EYE_DZ = -1.4; LID_DROP = .345; EYE_PAD = 3.0


def trunk(P, wl):
    """가슴 깊게 · 뒤로 갈수록 올라붙는 배 · 앞으로 나온 가슴뼈 · 잘록한 허리"""
    x, y, z = P.T; Q = P.copy()
    top = sm(z, (-170, 125), (-120, 138), (-40, 137), (40, 139), (100, 150)); bot = sm(z, (-150, 75), (-110, 62), (-60, 58), (-20, 56), (20, 48), (60, 44), (90, 48), (125, 75))
    db = sm(z, (-150, 0), (-115, 3), (-88, 5), (-55, -3), (-20, -9), (20, -9.5), (60, -8), (95, -5), (125, 0))
    f = np.clip((top - y) / (top - bot), 0, 1.15); leg = ss(np.abs(x), 17, 30) * np.maximum(ss(z, 28, 50) * (1 - ss(z, 108, 124)), ss(-z, 72, 92)); leg = np.maximum(leg, wl)
    nk = ss((P - P0) @ U, -30, -8); w = (1 - leg) * (1 - nk) * ss(z, -160, -145) * (1 - ss(z, 122, 134))
    Q[:, 1] += db * f ** 1.5 * w
    Q[:, 0] *= 1 + (1 - wl) * (1 - nk) * (-.14 * np.exp(-((z + 80) / 32) ** 2) * ss(110 - y, 0, 40) - .01 * np.exp(-((z - 45) / 45) ** 2))
    Q[:, 2] += 5 * np.exp(-((y - 92) / 20) ** 2 - (x / 24) ** 2) * ss(z, 95, 122) * (1 - nk)
    return Q


def legs(P, wf, wh):
    """다리 가늘게 (뼈 축 둘레로): 발목으로 갈수록"""
    x, y, z = P.T; Q = P.copy(); s = np.sign(x)
    ax = sm(y, (0, 38.5), (12, 38.5), (26, 35), (57, 31.5), (96, 29)); az = sm(y, (0, 98), (12, 97), (26, 92), (45, 82), (57, 78), (96, 88)); k = sm(y, (0, .90), (10, .86), (20, .74), (34, .72), (50, .80), (66, .94), (80, 1.))
    kx = sm(y, (0, .92), (10, .90), (20, .80), (34, .78), (50, .86), (66, .97), (80, 1.)); Q[:, 0] += wf * (kx - 1) * (x - s * ax); Q[:, 2] += wf * (k - 1) * (z - az)
    ax = sm(y, (0, 33.5), (33, 33), (60, 33), (96, 34)); az = sm(y, (0, -126), (12, -126), (24, -130), (34, -131), (46, -125), (60, -116), (75, -116), (96, -118)); k = sm(y, (0, .92), (10, .88), (20, .74), (34, .68), (46, .72), (58, .88), (72, 1.), (90, 1.02))
    kx = sm(y, (0, .92), (10, .90), (20, .78), (34, .74), (46, .80), (60, .92), (72, 1.), (90, 1.)); Q[:, 0] += wh * (kx - 1) * (x - s * ax); Q[:, 2] += wh * (k - 1) * (z - az)
    return Q


NA, NB = np.array([0, 112., 92.]), np.array([0, 198., 124.])


def neck(P):
    """목 굵게: 어깨에서 머리로 매끈하게 이어지는 근육진 목"""
    d = NB - NA; L = np.linalg.norm(d); d = d / L; t = (P - NA) @ d / L; r = P - NA - np.outer(t * L, d); R = np.linalg.norm(r, axis=1); e = np.array([0, -d[2], d[1]])
    b = sm(t, (-.6, 0), (-.25, .16), (.1, .70), (.4, 1.), (.75, 1.0), (1.0, .5), (1.25, 0)); b = np.where((t < -.6) | (t > 1.25), 0, b); f = (1 - ss(R, 30, 78)) * b * np.minimum(1, 34 / np.maximum(R, 1e-3))
    rp = r @ e; q = P.copy(); q[:, 0] += .22 * f * r[:, 0]; bk = ss(t, .62, .92); q += np.outer(f * np.where(rp > 0, .26, .46 * (1 - bk)) * rp, e); return q


def top_y(z): return sm(z, (100, 212), (120, 218), (140, 218), (150, 214.5), (160, 209.5), (170, 204), (180, 198), (190, 193), (200, 190), (212, 187.5), (222, 186))


def head(P):
    """머리: 짧게, 주둥이는 두껍고 이마에서 코까지 완만하게"""
    P = np.atleast_2d(P); w = ss((P - P0) @ U, -4, 16); x, y, z = P.T; Q = P.copy()
    m = ss(z, 150, 178); dp = top_y(z) - y                                           # 콧등에서 아래로
    y1 = y + m * (-.17 * dp) + 2.2 * np.exp(-((z - 172) / 16) ** 2) * np.clip(1 - dp / 34, 0, 1.2)      # 이마 턱을 메워 완만하게
    dz = z - HC[2]; z1 = HC[2] + np.where(dz > 0, sm(dz, (0, 0), (20, 18.4), (45, 40.8), (84, 74.6), (100, 88.3)), sm(dz, (-60, -46), (-34, -27), (-18, -16), (0, 0)))
    x1 = x * sm(z, (100, .96), (125, 1.0), (143, 1.07), (158, 1.01), (176, 1.), (195, 1.), (222, .99)) * (1 - .05 * ss(192 - y, 0, 14) * ss(z, 138, 156) * (1 - ss(z, 196, 214))); y2 = HC[1] + .95 * (y1 - HC[1]); q = np.clip(y1 - 199., 0, None); y2 = np.where(y1 > 199., HC[1] + .95 * 3.3 + q - .06 * q * ss(q, 0, 9), y2)          # 낮은 머리 꼭대기
    Q[:, 0] += w * (x1 - x); Q[:, 1] += w * (y2 - y); Q[:, 2] += w * (z1 - z)
    Q[:, 1] += w * 3.2 * np.exp(-((np.abs(x) - 11.) / 4.6) ** 2 - ((y - 170.) / 7.) ** 2) * ss(z, 172, 190); return Q          # 처진 윗입술 옆을 들어 뚱한 표정이 되지 않게


def lip_y(z): return sm(z, (130, 169), (154, 169), (160, 170), (172, 171.5), (184, 173.5), (198, 174.2))


def jaw(P, wj=0.):
    """아래턱: 458 의 기본 입 그대로 (주둥이를 옮긴 만큼만 함께 옮김)"""
    Q = P.copy(); x, y, z = P.T; Q[:, 0] *= 1 + .075 * wj          # 줄인 주둥이 폭을 458 턱 폭으로 되돌림
    ly = lip_y(z); d = np.clip(ly + 2 - y, 0, None); Q[:, 1] += wj * (.16 * d + .9); e = wj * ss(y, ly - 4., ly - .5) * ss(np.abs(x), 3.5, 7.5); Q[:, 1] += e * (1.2 * (1 - ss(z, 160, 168)) - 1.3 * ss(z, 168, 178))          # 테두리 옆은 윗입술 안쪽에 숨고, 입꼬리 쪽은 붙게
    Q[:, 2] -= 7.6 * sm(z, (130, 0), (148, .8), (156, 1.), (163, .95), (190, 0)) * ss(y, 152, 162) * (1 - ss(y, 178, 190)); return Q          # 입꼬리를 458 처럼 눈 바로 아래까지 뒤로 (주둥이를 줄이며 앞으로 왔던 만큼)


def throat(P, wj=0.):
    """턱 밑에서 목으로 비스듬히 이어지게 살을 채움 (턱과 목이 직각으로 만나 볼이 세모로 처져 보이던 것)"""
    x, y, z = P.T; Q = P.copy(); Q[:, 2] += sm(y, (126, 0), (140, 2.5), (150, 6.), (156, 8.5), (161, 8.), (166, 4.), (170, 0)) * ss(z, 122, 138) * (1 - ss(z, 146, 164)) * (1 - ss(np.abs(x), 5, 17)) * (1 - .25 * wj); return Q


CHIN_Z = 3.4                         # 턱끝을 앞으로 mm (458: 윗입술 앞끝에서 12mm, 줄인 주둥이 몫 10mm 보다 조금 덜 들어가게)
BAND = 2.0                           # 혀 둘레 검은 입술 띠의 너비 mm
PEAK = (1.0, 4.2)                    # 입 줄 가운데를 코 쪽으로 올리는 높이 · 너비 mm
FLOOR_DN = 0.5                       # 분홍 바닥을 입술 줄보다 낮추는 깊이 mm
JAW_BACK = 9.0                       # 턱 관절을 뒤로 mm: 주둥이가 짧아진 만큼 줄어든 입 길이 (두 달 새끼가 공을 물 수 있게)
CORNER_UP = 5.4                      # 입꼬리를 올리는 높이 mm


def mouth_line(P, wj, we, hl, ky, ed, MT, jk):
    """입 줄 · 아래턱 (1/1 16:39 지적): 윗입술은 앞까지 곧게, 가운데는 코에 가깝고 입꼬리는 위로, 턱끝은 앞으로 · 둥글게, 혀 둘레 입술은 가늘게, 턱 밑은 목으로 이어지게"""
    P = P.copy(); J = wj > .5; head_ = (1 - we) * (P[:, 2] > 138)
    # 1. 턱끝: 앞으로 + 위에서 본 앞 둘레를 타원으로 + 앞 아래 모서리를 둥글게
    x, y, z = P.T.copy(); tip = z[wj > .9].max(); P[:, 2] += CHIN_Z * ss(z, 166, tip) * wj; x, y, z = P.T.copy(); tip = z[wj > .9].max(); z0 = tip - 19.; k = J & (z > z0 - 14)
    th = np.arctan2(np.maximum(z - z0, 0), np.abs(x) + 1e-6); R = np.hypot(x, np.maximum(z - z0, 0)); tc = np.radians(np.arange(0, 91, 7.5)); fl = np.zeros(len(P), bool); q = np.zeros(ky.max() + 1, bool); q[MT] = True; fl = q[ky] & J
    mxr = lambda sel: np.array([max([R[sel & (np.abs(th - a) < .11)].max(initial=0), 1e-3]) for a in tc]); gs = lambda a: np.convolve(np.pad(a, 1, 'edge'), [.25, .5, .25], 'valid')
    Ro = gs(mxr(k & (z > z0 - 2))); a_, b_ = 10.6, 19.; Re = ((np.cos(tc) / a_) ** 2. + (np.sin(tc) / b_) ** 2.) ** -.5; f = np.interp(th, tc, Re / Ro); w = wj * ss(z, z0 - 6, z0 + 2); P[:, 0] *= 1 + (f - 1) * w; P[:, 2] = np.where(z > z0, z + (z - z0) * (f - 1) * w, z)
    x, y, z = P.T.copy(); d = np.clip(lip_y(z) + 2 - y, 0, None); P[:, 1] += wj * d * .42 * ss(z, tip - 11, tip) ** 1.5; P[:, 2] -= wj * ss(d, 2, 9) * 2.2 * ss(z, tip - 10, tip)
    # 2. 혀 둘레: 분홍 바닥의 가장자리를 바깥으로 밀어 검은 입술을 가는 띠로 (바깥 살은 그대로)
    x, y, z = P.T.copy(); th = np.arctan2(np.maximum(z - z0, 0), np.abs(x) + 1e-6); R = np.hypot(x, np.maximum(z - z0, 0)); top = J & (hl < .5) & (y > 150)
    Rp, Rt = gs(mxr(fl & (z > z0 - 3))), gs(mxr(top & (z > z0 - 3))); rp, ro = np.interp(th, tc, Rp), np.interp(th, tc, Rt); rq = np.maximum(ro - BAND, rp); rn = np.where(R < rp, R * rq / rp, rq + (R - rp) * (ro - rq) / np.maximum(ro - rp, .1)); c = top & (z > z0) & (R < ro); P[c] = (P * (rn / np.maximum(R, 1e-6))[:, None] * [1, 0, 1] + [0, 1, 0] * P + np.outer(z0 * (1 - rn / np.maximum(R, 1e-6)), [0, 0, 1]))[c]
    zs = np.arange(158, z0 + 3, 3.); wd = lambda sel: gs(np.array([np.abs(x[sel & (np.abs(z - a) < 2.5)]).max(initial=1e-3) for a in zs])); wp, wo = np.interp(z, zs, wd(fl)), np.interp(z, zs, wd(top)); ax = np.abs(x); wq = np.maximum(wo - BAND * 1.1, wp); xn = np.where(ax < wp, ax * wq / wp, wq + (ax - wp) * (wo - wq) / np.maximum(wo - wp, .1)); c = top & (z <= z0) & (z > 160) & (ax < wo); P[c, 0] = (np.sign(x) * (ax + (xn - ax) * ss(z, 160, 168)))[c]
    n = ky.max() + 1; Q = np.zeros((n, 3)); Q[ky] = P; e_ = np.sort(np.concatenate([MT[:, [0, 1]], MT[:, [1, 2]], MT[:, [2, 0]]]), 1); ue, ct = np.unique(e_, axis=0, return_counts=True); be = ue[ct == 1]; be = be[(jk[be] > .5).all(1)]; dgb = np.bincount(be.ravel(), minlength=n)[:, None]; bd = dgb[:, 0] > 0
    for _ in range(10): av = np.zeros((n, 3)); np.add.at(av, be[:, 0], Q[be[:, 1]]); np.add.at(av, be[:, 1], Q[be[:, 0]]); Q[bd] += .45 * (av[bd] / dgb[bd] - Q[bd])
    P = np.where(bd[ky][:, None], Q[ky], P)
    P[fl, 1] -= (FLOOR_DN * (1 - ss(P[:, 2], 187, 193)))[fl]          # 다문 입 줄 사이로 분홍 바닥이 비치지 않게
    # 3. 입 줄: 옆은 앞까지 고르게 들고(코 밑이 파이지 않게), 가운데는 코 쪽으로, 입꼬리는 위로 (윗입술과 아래턱을 함께 옮겨 입 크기는 그대로)
    x, y, z = P.T.copy(); ax = np.abs(x); nr = np.maximum(np.exp(-((y - lip_y(z) - 1.) / 8.) ** 2), wj) * (1 - we); side = np.maximum(ss(ax, 2.5, 7.), ss(z, 182, 192))
    P[:, 1] += LIP_UP * sm(np.clip(z, 140, 206), (140, 0), (152, .6), (162, 1.), (206, 1.)) * side * nr * (z > 140)
    wid = np.where(J, PEAK[1] * 1.6, PEAK[1]); P[:, 1] += PEAK[0] * np.exp(-(x / wid) ** 2) * ss(z, 184, 193) * nr
    P[:, 1] += CORNER_UP * np.where(z > 157, np.exp(-((z - 157) / 17.) ** 2), np.exp(-((z - 157) / 12.) ** 2)) * ss(ax, 3, 6.5) * np.exp(-((y - lip_y(z) - 1.) / 9.) ** 2) * (1 - we)
    x, y, z = P.T.copy(); zj = np.arange(160, tip + 1, 3.); rj = np.array([y[J & (hl > .1) & (np.abs(x) > 3.5) & (np.abs(z - a) < 2.5)].max(initial=-99) for a in zj]); ok = rj > 0; rm_ = np.interp(z, zj[ok], gs(rj[ok])); P[:, 1] += 1.1 * wj * ~fl * ss(y, rm_ - 4.5, rm_ - 1.) * np.exp(-((z - 187) / 7.) ** 2) * ss(np.abs(x), 2.5, 5.); cap = rm_ - .9; P[fl, 1] = np.minimum(y, cap)[fl]          # 분홍 바닥은 턱 테두리보다 늘 낮게 (다문 입 줄 사이로 비치지 않게)
    # 윗입술 안쪽 검은 살과 입천장 가장자리: 겉 털 줄 아래로 삐죽삐죽 내려오지 않게 겉 줄 높이까지만, 매끈하게
    n = ky.max() + 1; Q = np.zeros((n, 3)); Q[ky] = P; hk = np.zeros(n); hk[ky] = hl; jj = np.zeros(n); jj[ky] = wj; em = np.zeros(n); em[ky] = we; X, Y, Z = np.abs(Q[:, 0]), Q[:, 1], Q[:, 2]; u = (jj < .5) & (em < .5) & (Z > 150) & (Z < 206) & (X < 13) & (Y > 160) & (Y < 184)
    zs = np.arange(152, 207, 3.); lo = np.array([np.percentile(Y[u & (hk > .3) & (np.abs(Z - a) < 3) & (X > 3)], 4) if (u & (hk > .3) & (np.abs(Z - a) < 3) & (X > 3)).any() else np.nan for a in zs]); ok = ~np.isnan(lo); lo = np.interp(zs, zs[ok], lo[ok]); lo = gs(gs(lo)); print('윗입술 겉 줄', lo.round(1).tolist())
    lo = np.minimum(lo, 174.4); mzk = np.zeros(n, bool); mzk[MT] = True
    iq = u & (hk < .1); fl_ = np.interp(Z, zs, lo) + .5 + 2.2 * mzk; dy = np.clip(fl_ - Y, 0, None) * ss(Z, 156, 163) * iq
    for _ in range(5): av = np.zeros(n); np.add.at(av, ed[:, 0], dy[ed[:, 1]]); np.add.at(av, ed[:, 1], dy[ed[:, 0]]); dy = np.where(iq, np.maximum(dy, av / np.maximum(np.bincount(ed.ravel(), minlength=n), 1)), 0)
    hq = u & ~iq & (Z > 182) & (Y < np.interp(Z, zs, lo)); Q[hq, 1] += (np.interp(Z, zs, lo) - Y)[hq] * .8; iq |= hq          # 앞쪽에 혼자 처진 혹도 줄 높이로
    Q[:, 1] += dy; P = np.where(iq[ky][:, None], Q[ky], P)
    # 4. 턱 밑과 볼 아래: 목으로 이어지는 살을 고르게 (홈과 겹친 주름 없애기)
    n = ky.max() + 1; Q = np.zeros((n, 3)); Q[ky] = P; h = np.zeros(n); h[ky] = head_; dg = np.maximum(np.bincount(ed.ravel(), minlength=n), 1)[:, None]; X, Y, Z = np.abs(Q[:, 0]), Q[:, 1], Q[:, 2]; hk = np.zeros(n); hk[ky] = hl
    w = ss(Z, 126, 136) * (1 - ss(Z, 164, 174)) * (1 - ss(Y, 163, 169)) * ss(Y, 130, 142) * (1 - ss(X, 20, 26)) * (hk > .5) * .5; w[MT] = 0; w = w[:, None]
    for _ in range(THROAT_N): av = np.zeros((n, 3)); np.add.at(av, ed[:, 0], Q[ed[:, 1]]); np.add.at(av, ed[:, 1], Q[ed[:, 0]]); Q += w * (av / dg - Q)
    return np.where(w[ky] > 0, Q[ky], P)


THROAT_N = 14
EYE_BACK, EYE_LOW = 14., 5.5         # 눈구멍 바깥쪽을 뒤로 · 아래쪽을 더 트는 각 °
EYE_NRM = .85
INNER = (.165, .19, .10)          # 안쪽 눈꼬리를 짧고 둥글게: 눈꼬리를 당기는 만큼 · 그 위와 아래를 더 트는 만큼 (눈 넓이는 그대로)
GAZE = (21., 9.)          # 눈동자가 보는 쪽 ° (바깥, 위): 정면에서 보이는 눈구멍의 한가운데에 동공이 오는 값 (t/em.py 로 잼)


def tail(P, wt):
    """꼬리: 몸길이에 맞게 조금 짧게, 뿌리는 굵게"""
    x, y, z = P.T; Q = P.copy(); d = np.clip(-161 - z, 0, None); Q[:, 2] = np.where(z < -161, -161 - d * .84, z); cy = sm(z, (-330, 113), (-299, 101), (-253, 97), (-207, 103), (-172, 110), (-160, 112)); k = 1 + .22 * np.exp(-((z + 186) / 26) ** 2)
    Q[:, 0] += wt * (k - 1) * x; Q[:, 1] += wt * (k - 1) * (y - cy); return Q


# 귀 한 장 (왼쪽, mm): 높이 u (0 뿌리 ~ 1 끝) → 가운데 자리 · 반너비 · 면 방향 · 두께
PAL_UP = 2.0                         # 입천장을 입술 줄보다 더 올리는 높이 mm
LIP_UP = 1.0                         # 입 줄 옆을 드는 높이 mm
LIP_C = (10.5, 169.5, 153.)          # 입꼬리
EAR_FUR = .0021          # 귀 털 길이 m (458 은 .0028 — 귀 모양은 그대로, 털만 부드럽고 짧게)


def old_ears(m, rec, T, Z, earv, V0, V):
    """458 의 접혀 늘어진 귀 조각을 모양 그대로 둠: 머리에서 귀가 난 자리가 옮겨진 만큼만 통째로 따라감 →
    (점 표, 삼각형, 귀 값 (u 뿌리 0 → 끝 1, 가로, 바깥면 1 · 볼 쪽 −1)). 점은 몸 먼저, 귀는 뒤"""
    from scipy.spatial import cKDTree
    keep = ~earv; o1 = np.r_[np.nonzero(keep)[0], np.nonzero(earv)[0]]; inv = np.empty(len(rec), int); inv[o1] = np.arange(len(rec)); R = rec.copy(); E = np.full((len(rec), 3), 9.); names = [j['n'] for j in m['joints']]
    J = {j['n']: j for j in m['joints'] + m['extra']}; kv = np.nonzero(keep)[0]; side = np.zeros(len(rec)); side[earv] = np.sign(V0[earv, 0]); off = []
    for s, nm in ((1, 'earL'), (-1, 'earR')):
        k = side == s; root = np.array(J[nm]['r']); hd = k & (rec[:, 17] * (np.rint(rec[:, 13]) == names.index('head')) > .9); _, i = cKDTree(V0[kv]).query(V0[hd]); off.append((V[kv[i]] - V0[kv[i]]).mean(0) * [s, 1, 1])
    d = np.mean(off, 0); print('귀 옮김 mm', (d / mm).round(2))
    for s, nm in ((1, 'earL'), (-1, 'earR')):
        k = side == s; o = d * [s, 1, 1]; P = V0[k] / mm * [s, 1, 1]; pts = np.array([J[nm]['r'], J[nm + '2']['r'], J[nm + '3']['r'], m['tips'][nm]]) / mm * [s, 1, 1]; L = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]; best = np.full(len(P), 1e9); u = np.zeros(len(P)); ce = np.zeros((len(P), 3))
        for i in range(3):
            e = pts[i + 1] - pts[i]; t = np.clip(((P - pts[i]) @ e) / (e @ e), 0, 1); q = pts[i] + t[:, None] * e; dd = np.linalg.norm(P - q, axis=1); j = dd < best; best[j] = dd[j]; u[j] = ((L[i] + t * np.linalg.norm(e)) / L[-1])[j]; ce[j] = q[j]
        n = rec[k, 3:6] * [s, 1, 1]; fr = np.clip(n @ np.array([.93, .30, .20]) * 1.6, -1, 1); l = np.clip((ce - P)[:, 2] / 17., -1, 1); R[k, :3] = V0[k] + o; R[k, 3:6] = rec[k, 3:6]; E[k] = np.stack([u, l, fr], 1)
        R[k, 11] = EAR_FUR * (.45 + .55 * ss(u, .02, .25)); m['tips'][nm] = [float(x) for x in np.array(m['tips'][nm]) + o]
        for q in (nm, nm + '2', nm + '3'): J[q]['r'] = [float(x) for x in np.array(J[q]['r']) + o]
    m['lids']['i'] = inv[np.array(m['lids']['i'])].tolist(); return R[o1], inv[T], E[o1]


def pieces(V, T):
    """따로 닫힌 조각 번호 (같은 자리 점은 하나로)"""
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    key = np.unique(np.round(V / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); t = key[T]; n = key.max() + 1
    return connected_components(coo_matrix((np.ones(len(t) * 2), (np.r_[t[:, 0], t[:, 1]], np.r_[t[:, 1], t[:, 2]])), shape=(n, n)), False)[1][key]


def ground_order(m, rec, T, U1):
    """점 차례만 바꿈: 앱(DogRig ground)과 pose_audit 는 몸을 바닥에 맞출 때 점을 (점 수 ÷ 400)개마다 하나씩만 봄 →
    그 차례에 몸통·머리 겉을 고르게 덮는 점이 오게 (점 수가 조금만 달라져도 배·턱이 바닥에 1cm 가까이 더 들어가거나 뜨던 것)"""
    n = len(rec); st = max(1, n // 400); slot = np.arange(0, n, st); nm = [j['n'] for j in m['joints']] + [e['n'] for e in m['extra']]
    bad = np.array([q[:2] in ('FL', 'FR', 'HL', 'HR') or q.startswith(('ear', 'tail', 'toe')) for q in nm]); dom = np.rint(rec[np.arange(n), 13 + rec[:, 17:21].argmax(1)]).astype(int); c = np.nonzero(~bad[dom] & (rec[:, 11] > 0))[0]
    _, u = np.unique(np.round(rec[c, :3], 6), axis=0, return_index=True); c = c[np.sort(u)]; P = rec[c, :3]; pick = [int(P[:, 1].argmin())]; d = np.linalg.norm(P - P[pick[0]], axis=1)
    while len(pick) < min(len(slot), len(c)): k = int(d.argmax()); pick.append(k); d = np.minimum(d, np.linalg.norm(P - P[k], axis=1))
    o = np.full(n, -1); o[slot[:len(pick)]] = c[pick]; rest = np.setdiff1d(np.arange(n), c[pick]); o[o < 0] = rest; inv = np.empty(n, int); inv[o] = np.arange(n); m['lids']['i'] = inv[np.array(m['lids']['i'])].tolist()
    return rec[o], inv[T], None if U1 is None else U1[o]


def main(src):
    raw = open(src, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    if m.get('photoFit'): print('이미 고침'); return
    rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    names = [j['n'] for j in m['joints']] + [e['n'] for e in m['extra']]; W = np.zeros((nv, len(names)))
    for k in range(4): np.add.at(W, (np.arange(nv), np.rint(rec[:, 13 + k]).astype(int)), rec[:, 17 + k])
    g = lambda *p: W[:, [i for i, n in enumerate(names) if n.startswith(p)]].sum(1)
    V0 = rec[:, :3].copy(); comp = pieces(V0, T); earv = comp != np.bincount(comp).argmax(); P = V0 / mm; sg = np.sign(P[:, 0])
    wf, wh = [ss(g(a, b_), .15, .75) * ss(np.abs(P[:, 0]), 10, 20) for a, b_ in (('FL', 'FR'), ('HL', 'HR'))]; wt = ss(g('tail'), .1, .7)
    body = lambda P, wf, wh, wt, wj=0.: tail(throat(jaw(head(neck(trunk(legs(P, wf, wh), np.maximum(wf, wh)))), wj), wj), wt)
    z1 = np.zeros(1); pt = lambda q: body(np.array([q], float) / mm, z1, z1, z1)[0]     # 머리 쪽 한 점
    # 눈 둘레는 모양 그대로 옮기고 줄임
    ec = np.array(m['eye']) / mm; en = pt(m['eye']); en[0] = EYE_X; en += [0, EYE_DY, EYE_DZ]; R = m['eyeR'] / mm; print('눈 가운데', ec.round(1), '→', en.round(1))
    ax_ = np.array([.49, .24, .84])
    def pad(Q, c, s, shut=False):
        """눈 둘레 살을 눈알 높이까지 완만한 언덕으로 돋움 — 눈알이 살 속에 앉아 감은 눈이 혹처럼, 뜬 눈이 안경처럼 보이지 않게. shut: 감은 눈꺼풀을 눈알에 붙임"""
        a = ax_ / np.linalg.norm(ax_) * [s, 1, 1]; d = (Q - c) / (R * EYE_S); h = d @ a; rho = np.linalg.norm(d - np.outer(h, a), axis=1)
        t = sm(rho, (0, .64), (.8, .54), (1., .45), (1.2, .22), (1.38, -.10), (1.6, -.46), (1.9, -1.05), (2.2, -1.9)); mx = lambda p, q: q + .5 * (p - q + np.sqrt((p - q) ** 2 + .012))
        if shut: b = np.sqrt(np.clip(.905 ** 2 - rho ** 2, 0, None)); h1 = mx(b, t); w = 1 - ss(h, .9, 1.4) * ss(rho, .9, 1.1); h1 = np.where(rho > .8, np.maximum(h1, h), h1); return Q + np.outer((h1 - h) * w * R * EYE_S, a)
        w = ss(rho, .74, .92) * (1 - ss(rho, 2.2, 2.6)) * ss(h, -1.6, -1.0) * np.where(rho < 1., ss(h, .06, .16), 1); return Q + np.outer((mx(h, t) - h) * w * R * EYE_S, a)
    wj = g('jaw'); N = body(P, wf, wh, wt, wj)
    for s in (1, -1):
        c0, c1 = ec * [s, 1, 1], en * [s, 1, 1]; w = (1 - ss(np.linalg.norm(P - c0, axis=1) / R, 1.35, 3.2))[:, None]; r = np.linalg.norm(P - c0, axis=1) / R; N = N + (c1 + (P - c0) * EYE_S - N) * w; N = pad(N, c1, s)
    V = N * mm; L = m['lids']; p1 = np.array(L['p1']).reshape(-1, 3) / mm; sd = np.array(L['s'], float)[:, None] * [1, 0, 0] + [0, 1, 1]; p1 = en * sd + (p1 - ec * sd) * EYE_S
    for s in (1, -1): k = np.array(L['s']) == s; p1[k] = pad(p1[k], en * [s, 1, 1], s, True)
    L['p1'] = [round(float(a), 6) for a in (p1 * mm).ravel()]
    m['eyeR'] *= EYE_S; L['spec']['R'] = m['eyeR']; m['eye'] = [round(float(a), 6) for a in en * mm]; L['spec']['eye'] = m['eye'][:]
    # 윗 눈꺼풀이 눈 위를 조금 덮게 (사진: 놀란 눈이 아님)
    Vpre = V.copy()          # 눈꺼풀을 내리고 눈구멍을 트기 전 자리: 눈 둘레 빛깔·감은 줄은 여기서 잰 거리로 (내린 눈꺼풀이 검게 칠해지지 않게)
    li = np.array(L['i']); ls = np.array(L['s']); h_ = (V[li, 1] / mm - en[1]) / (R * EYE_S); td = LID_DROP * ss(h_, -.15, .35); q_ = V[li].copy()
    for a_ in np.unique(np.round(td, 3)): k = np.round(td, 3) == a_; q_[k] = EL.lid_arc(V[li][k], p1[k] * mm, ls[k], en * mm, float(a_))
    V[li] = q_
    # 눈구멍 바깥쪽을 뒤로, 아래쪽을 조금 더 틈 (옆·비스듬히에서도 눈이 보이게). 눈알·앞모습의 윗눈꺼풀은 그대로, 감은 자리(p1)도 바깥쪽은 함께 옮김
    def widen(Q, s_, low):
        c_ = en * [s_, 1, 1]; d = (Q - c_) * [s_, 1, 1]; r = np.linalg.norm(d, axis=1); h = np.hypot(d[:, 0], d[:, 2]); az = np.degrees(np.arctan2(d[:, 0], d[:, 2])); el = np.degrees(np.arctan2(d[:, 1], h)); w = (1 - ss(r / (R * EYE_S), 1.25, 2.1)) * ss(d[:, 0], -2., 1.)
        a2 = az + EYE_BACK * w * ss(az, 38, 78) * (1 - ss(az, 112, 160)); e2 = el - low * (1 - ss(r / (R * EYE_S), 1.25, 2.1)) * ss(-el, 2, 26) * (1 - ss(-el, 48, 80)) * ss(az, -75, -40) * (1 - ss(az, 120, 150))
        a2, e2 = np.radians(a2), np.radians(e2); n_ = np.stack([np.cos(e2) * np.sin(a2), np.sin(e2), np.cos(e2) * np.cos(a2)], 1) * r[:, None]; return c_ + n_ * [s_, 1, 1]
    def inner(Q, s_):
        c_ = en * [s_, 1, 1]; d = (Q - c_) * [s_, 1, 1]; r = np.linalg.norm(d, axis=1); y_ = np.radians(20.); ax_ = np.array([np.sin(y_), 0, np.cos(y_)]); ix = np.array([-np.cos(y_), 0, np.sin(y_)]); z = d @ ax_; h = d @ ix; v = d[:, 1]
        ro = np.degrees(np.arctan2(np.hypot(h, v), z)); th = np.degrees(np.arctan2(v, h)); g_ = -INNER[0] * np.exp(-((th + 3) / 24) ** 2) + INNER[1] * np.exp(-((th - 48) / 24) ** 2) + INNER[2] * np.exp(-((th + 50) / 24) ** 2)
        r2 = np.radians(ro * (1 + g_ * ss(ro, 10, 45) * (1 - ss(ro, 62, 98)) * (1 - ss(r / (R * EYE_S), 1.25, 2.1)))); t_ = np.radians(th)
        n_ = np.outer(np.cos(r2), ax_) + np.outer(np.sin(r2) * np.cos(t_), ix) + np.outer(np.sin(r2) * np.sin(t_), [0, 1, 0]); return c_ + n_ * r[:, None] * [s_, 1, 1]
    for s_ in (1, -1):
        k = (np.linalg.norm(V / mm - en * [s_, 1, 1], axis=1) < 2.2 * R * EYE_S) & ~earv; V[k] = inner(widen(V[k] / mm, s_, EYE_LOW), s_) * mm; k = ls == s_; p1[k] = inner(widen(p1[k], s_, 0.), s_)
    L['p1'] = [round(float(a), 6) for a in (p1 * mm).ravel()]
    ky = np.unique(np.round(V0 / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); n_ = ky.max() + 1; ed = np.unique(np.sort(np.concatenate([ky[T[:, [0, 1]]], ky[T[:, [1, 2]]], ky[T[:, [2, 0]]]]), 1), axis=0); dg = np.bincount(ed.ravel(), minlength=n_)[:, None]
    Vk = np.zeros((n_, 3)); Vk[ky] = V / mm; wk = np.exp(-(np.linalg.norm(np.abs(Vk) - np.array(LIP_C), axis=1) / 5.) ** 2); wk[wk < .1] = 0          # 입꼬리 살이 조각나 보이던 것만 고르게
    for _ in range(6): av = np.zeros((n_, 3)); np.add.at(av, ed[:, 0], Vk[ed[:, 1]]); np.add.at(av, ed[:, 1], Vk[ed[:, 0]]); Vk += (av / np.maximum(dg, 1) - Vk) * (.35 * wk)[:, None]
    # 입 안 살 가장자리를 고르게
    Zt = np.repeat(np.arange(len(m['zones'])), m['zones']); MT = ky[T[Zt == m['mouthZone']]]; e_ = np.sort(np.concatenate([MT[:, [0, 1]], MT[:, [1, 2]], MT[:, [2, 0]]]), 1); ue, ct = np.unique(e_, axis=0, return_counts=True); be = ue[ct == 1]; dgb = np.bincount(be.ravel(), minlength=n_)[:, None]; bd = dgb[:, 0] > 0
    for _ in range(8): av = np.zeros((n_, 3)); np.add.at(av, be[:, 0], Vk[be[:, 1]]); np.add.at(av, be[:, 1], Vk[be[:, 0]]); Vk[bd] += .4 * (av[bd] / dgb[bd] - Vk[bd])
    jk = np.zeros(n_); jk[ky] = wj; up_ = np.zeros(n_, bool); up_[MT] = True; up_ &= jk < .5; Vk[up_, 1] += 1.8 * sm(Vk[up_, 2], (152, 0), (162, 1.), (180, 1.1), (200, 2.2))          # 입천장은 윗입술 안쪽으로
    mv = (wk > 0) | bd | up_; V[mv[ky]] = Vk[ky][mv[ky]] * mm
    Vm = V / mm; V = mouth_line(Vm, wj, g('ear'), rec[:, 11] / mm, ky, ed, MT, jk) * mm
    # 등·엉덩이 위와 어깨 위: 다리와 등뼈 무게가 한 모서리에서 갑자기 바뀌어 구를 때 살이 접히던 것 → 고르게 번지게
    Wf = np.zeros((n_, len(names)))
    for k in range(4): Wf[ky, np.rint(rec[:, 13 + k]).astype(int)] = np.maximum(Wf[ky, np.rint(rec[:, 13 + k]).astype(int)], rec[:, 17 + k])
    yk, zk = np.zeros(n_), np.zeros(n_); yk[ky], zk[ky] = V[:, 1] / mm, V[:, 2] / mm; bw_ = ss(yk, 100, 114) * ss(zk, -150, -130) * (1 - ss(zk, -40, 0)); b2_ = ss(yk, 124, 134) * ss(zk, 10, 24) * (1 - ss(zk, 54, 70)); bw_ = np.maximum(bw_, b2_); bw_[bw_ < .05] = 0
    lg_ = np.array([q[:2] in ('FL', 'FR', 'HL', 'HR') for q in names]); cut = np.maximum(ss(yk, 108, 124) * (zk < 0), 0 * ss(yk, 128, 140) * (zk >= 0)) * (bw_ > 0); lw = Wf[:, lg_].sum(1); Wf[:, lg_] *= (1 - .8 * cut)[:, None]; r_ = 1 - lw; f_ = np.where(r_ > .05, (1 - Wf[:, lg_].sum(1)) / np.maximum(r_, .05), 1.); Wf[:, ~lg_] *= f_[:, None]
    for _ in range(3): av = np.zeros_like(Wf); np.add.at(av, ed[:, 0], Wf[ed[:, 1]]); np.add.at(av, ed[:, 1], Wf[ed[:, 0]]); Wf += .4 * bw_[:, None] * (av / np.maximum(dg, 1) - Wf)
    c_ = bw_[ky] > 0; q_ = Wf[ky][c_]; o_ = np.argsort(-q_, 1)[:, :4]; w_ = np.take_along_axis(q_, o_, 1); rec[c_, 13:17] = o_; rec[c_, 17:21] = w_ / w_.sum(1, keepdims=True); print('등 무게 고름', int(c_.sum()))
    # 뼈와 자리 값
    for n in ('nose', 'mouth', 'mouthLow', 'tongue'): m[n] = [round(float(a), 6) for a in pt(m[n]) * mm]
    for n, k in (('mouthS', (1., 1., .84)), ('mouthLowS', (1., 1., .84)), ('tongueS', (1., 1., .84))): m[n] = [a * b_ for a, b_ in zip(m[n], k)]          # 입 안 덩어리는 458 그대로, 줄인 주둥이 길이만큼만
    wl = m['mouthS'][0]; m['mouth'][1] = round(m['mouth'][1] - m['mouthS'][1] * .5, 6); m['mouthS'][:2] = [1e-6, 1e-6]; m['mouth'][1] = round(m['mouth'][1] + .0024, 6); m['mouthWall'] = .42; fl_ = MT[(jk[MT] > .5).all(1)].ravel(); fy = float(np.median(np.stack([V[ky == q, 1].mean() for q in np.unique(fl_)]))); m['tongue'] = [0., round(fy - .0003, 6), round(m['tongue'][2] - .0012, 6)]; m['tongueS'][1] *= .8; m['tongueS'][2] *= .90; m['mouthLowS'] = [wl, .0001, .002]; m['mouthLow'][1:] = [round(fy - .0007, 6), .166]          # 입천장은 그물이 대신함 (윗입술 아래로 매달려 보이던 자주색 판)
    lz0, lz1 = m['mouth'][2] - m['mouthS'][2], float(V[wj > .9][:, 2].max()) + .0040; m['mouth'][2], m['mouthS'][2] = round((lz0 + lz1) / 2, 6), round((lz1 - lz0) / 2, 6); print('입 길이 (입꼬리 · 앞끝 mm)', round(lz0 / mm, 1), round(lz1 / mm, 1))          # 물건을 무는 입 길이: 458 처럼 턱끝보다 4mm 앞까지 (실제 입술 앞끝)
    J = {j['n']: j for j in m['joints']}; tl = lambda q: (tail(np.array([q]) / mm, np.zeros(1))[0] * mm).tolist()
    J['jaw']['r'] = ((pt(J['jaw']['r']) - [0, 0, JAW_BACK]) * mm).tolist()
    for n in ('tail2', 'tail3', 'tail4'): J[n]['r'] = tl(J[n]['r'])
    m['tips']['tail4'] = tl(m['tips']['tail4']); m['tips']['head'] = (pt(m['tips']['head']) * mm).tolist(); m['tips']['jaw'] = ((pt(m['tips']['jaw']) + [0, 0, CHIN_Z]) * mm).tolist()
    # 법선
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); nn = rec[:, 3:6] + n1 - n0; nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12
    cr = lambda A: np.cross(A[T[:, 1]] - A[T[:, 0]], A[T[:, 2]] - A[T[:, 0]]); fl = (cr(V0) * cr(V)).sum(1) < 0; print('뒤집힌 삼각형', int(fl.sum()), V[T[fl]].mean(1).round(3)[:6].tolist())
    li, sg_ = np.array(L['i']), np.array(L['s'])                              # 반·다 감았을 때 법선도 새 모양에서
    L['spec']['dozeArc'] = [.30, 0., .68, round(float(L['spec']['R'] * L['spec']['es'][0]), 6)]          # 반쯤 감을 때 윗눈꺼풀이 먼저 둥글게 (도카 값, eyelids.arc_time)
    for k, tt in (('nm', .5), ('n1', 1.)): A = V.copy(); A[li] = EL.lid_arc(V[li], p1 * mm, sg_, m['lids']['spec']['eye'] if isinstance(m['lids']['spec']['eye'], np.ndarray) else np.array(m['eye']), tt, L['spec']['dozeArc']); L[k] = [round(float(a), 4) for a in EL._vnormals(A, T)[li].ravel()]
    # 눈 둘레: 볼록한 눈두덩이 저 혼자 빛을 받아 밝은 고리로 보이던 것 → 빛 받는 방향을 둘레 얼굴 살처럼. 눈꺼풀 살은 그 순간(뜬·반·감은)의 자리에서 재야
    # 감았을 때 옆의 붙박이 살과 이어짐 (뜬 자리에서 재면 눈썹 점과 안쪽 눈꼬리 사이에 회색 조각·검은 골이 생겼음). 콧등 건너편 살은 빼고 잼
    ism = np.zeros(nv, bool); ism[li] = True; Re = m['eyeR'] / mm
    def face_ref(Q, sg_q):
        """(둘레 얼굴 살의 빛 받는 방향, 따르는 만큼)"""
        rf, w_ = np.zeros((len(Q), 3)), np.zeros(len(Q))
        for s_ in (1, -1):
            c_ = np.array(m['eye']) / mm * [s_, 1, 1]; d_ = np.linalg.norm(V / mm - c_, axis=1) / Re; ar_ = ~ism & ~earv & (d_ > 1.45) & (d_ < 4.2) & (rec[:, 11] > .0012) & (V[:, 0] * s_ > .0015); dq = np.linalg.norm(Q / mm - c_, axis=1) / Re; k_ = (dq < 2.9) & (sg_q * s_ > 0)
            g_ = np.exp(-((Q[k_][:, None] - V[ar_][None]) ** 2).sum(2) / (7. * mm) ** 2) @ nn[ar_]; rf[k_] = g_ / (np.linalg.norm(g_, axis=1, keepdims=True) + 1e-12); w_[k_] = EYE_NRM * (1 - ss(dq[k_], 1.7, 2.8))
        return rf, w_
    out = {}
    for k, tt in (('nm', .5), ('n1', 1.)):
        Q_ = EL.lid_arc(V[li], p1 * mm, sg_, np.array(m['eye']), tt, L['spec']['dozeArc']); rf, w_ = face_ref(Q_, sg_); q_ = np.array(L[k]).reshape(-1, 3); q_ = q_ + (rf - q_) * np.minimum(1.12 * w_, .95)[:, None]; out[k] = [round(float(a), 4) for a in (q_ / np.linalg.norm(q_, axis=1, keepdims=True)).ravel()]
    rf, wr = face_ref(V, np.sign(V[:, 0])); md = ss(np.abs(V[:, 0]) / mm, .5, 3.); wr = wr * md; nn = nn + (rf - nn) * wr[:, None]; nn /= np.linalg.norm(nn, axis=1, keepdims=True); L.update(out)
    rec[:, :3] = V; rec[:, 3:6] = nn; m['photoFit'] = 1; U1 = None; Z = np.repeat(np.arange(len(m['zones'])), m['zones']); rec, T, E = old_ears(m, rec, T, Z, earv, V0, V); E = np.c_[E, np.r_[Vpre[~earv], rec[int((~earv).sum()):, :3]]]
    # 눈: 밤색 홍채 + 까만 눈동자 + 짙은 테 (앱 DogSkin 이 개 눈에도 iris 를 읽을 때 — 못 읽으면 전처럼 eyeRGB 한 빛)
    import face_parts as FP; sp = dict(L['spec'], eye=np.array(m['eye']), es=np.array(L['spec']['es'])); a = np.linspace(0, 2 * np.pi, 121)[:-1]; r = EL.rim_r(sp['alm'], a); q = EL._from_eye(np.stack([r * np.cos(a), r * np.sin(a), np.sqrt(np.clip(1 - r * r, 0, None))], 1), sp, 1) - sp['eye']
    q = np.array([q[:, 0].max() + q[:, 0].min(), q[:, 1].max() + q[:, 1].min()]) / 2 / (sp['R'] * sp['es'][0]); m['eyeGaze'] = [round(float(np.radians(GAZE[0])), 5), round(float(np.radians(GAZE[1])), 5), 0.]; print('눈길', np.degrees(m['eyeGaze'][:2]).round(1))
    FP.iris(m, [0, .43, .50, .64, .77, .88, .95, 1.], [(.012, .010, .010), (.014, .011, .010), (.105, .053, .027), (.225, .112, .050), (.165, .084, .040), (.066, .037, .023), (.028, .019, .015), (.026, .018, .015)])
    import nose_mesh as NM; ns_ = np.array(m['noseS']) / mm; NM.put(m, 'dog', np.array(m['nose'], float), float(ns_[0]), float(ns_[1]), float(ns_[2]), float(ns_[2]), V=V, fur=1.1)          # 파인 콧구멍 (크기·자리는 458 그대로)
    if '--nopaint' not in sys.argv:
        import dach_paint; m, rec, T, U1 = dach_paint.run(m, rec, T, E, V0[~earv])
    names = [j['n'] for j in m['joints']]; bk = np.rint(rec[np.arange(len(rec)), 13 + rec[:, 17:21].argmax(1)]).astype(int); gp = np.array([j['g'] for j in m['joints']] + [e['g'] for e in m['extra']])[bk]; hd, sk, er = rec[np.isin(gp, (1, 2)), :3], rec[gp == 1, :3], rec[gp == 3, :3]; w = np.ptp(sk[:, 0])
    print('BabyShape.adult 에 넣을 값: (%.4f, %.4f)' % (np.ptp(hd[:, 2]) / w, np.ptp(er[:, 1]) / w))
    rec, T, U1 = ground_order(m, rec, T, U1)
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(PATH, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes() + (U1.astype('<f4').tobytes() if U1 is not None else b''))


if __name__ == '__main__': main(next((a for a in sys.argv[1:] if a[0] != '-'), PATH))
