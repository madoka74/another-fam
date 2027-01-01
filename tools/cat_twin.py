#!/usr/bin/env python3
"""벵갈 = 샴의 몸 + 벵갈의 무늬·빛깔 (0.14.98, 형선님 1/1 03:36 '샴하고 모양을 똑같이 맞춰죠. 색이나 패턴은 지금 상태를 유지하고 … 따로 하나하나 맞추려고 하니까 계속 조금씩 어긋나는거 같네').
샴의 그물·뼈·무게·털 길이·눈·코·입을 그대로 쓰고, 옛 벵갈 몸(커밋 SRC)의 무늬를 새 몸 겉면으로 옮겨 칠함. 두 팸의 모양은 언제나 같음 — 모양은 star_face.py 에서만 고침.
무늬 옮기기: 두 몸의 뼈·눈·코·입·머리·등·배 자리를 짝지어 매끈하게 겹친 뒤, 새 그림의 화소마다 가장 가까운 옛 겉면의 빛을 읽음. 귀·눈꺼풀 선·입술은 새 모양에 맞춰 새로 칠함.
빛깔: 주황을 줄이고 노랑 쪽으로 (걷는 벵갈 사진 기준 — 금빛 황갈색). 차례: star_face → mouth_corner siamese → star_face --lips → 이것 → dog_anim --bengal → portraits. 쓰기: python3 tools/cat_twin.py"""
import os, sys, json, struct, subprocess, io, copy
import numpy as np
from PIL import Image
from scipy.spatial import cKDTree
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
famload.setenv('siamese')
import dogrig as RG
import eyelids as EL
import star_face as SF
ss, mm = EL.ss, SF.mm
SRC = '8bb4b36'                               # 옛 벵갈 몸과 그림이 있는 커밋
NOSE_RGB = [.60, .35, .29]
KEEP = ('fur', 'rootK', 'eyeRGB', 'eyeRGBYoung', 'noseRGB', 'furRough', 'tipTint', 'zoneRGB', 'zoneRGBYoung', 'iris', 'irisGlow')
SIZE = 2048


def parse(raw):
    jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    R = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); U = np.frombuffer(b[nv * 84 + nt * 12:], '<f4')[:nv * 2].reshape(nv, 2).astype(float)
    return m, R, T, U


def old(name): return subprocess.run(['git', '-C', famload.ROOT, 'show', f'{SRC}:ios/AnotherFam/Model/{name}'], capture_output=True, check=True).stdout


def marks(m, R, T):
    """두 몸에서 짝이 되는 자리들 (m)"""
    V = R[:, :3]; J = {j['n']: np.array(j['r']) for j in m['joints']}; W = lambda *n: (R[:, 17:21] * np.isin(np.rint(R[:, 13:17]), [RG.IDX[q] for q in n])).sum(1); ear = W('earL', 'earR') > .2
    P = [J[n] for n in RG.NAMES if n[:3] != 'ear']; P += [np.array(m['tips']['tail4'])]
    for a, s in (('FL', 1), ('FR', -1)): P.append(J[a + '2'] + np.array(m['pawFront']))
    for a in ('HL', 'HR'): P.append(J[a + '2'] + np.array(m['pawHind']))
    sp = SF.SP(m)
    for s in (1, -1):
        t = np.linspace(0, 2 * np.pi, 9)[:-1]; r = EL.rim_r(sp['alm'], t) * 1.05; P += list(EL._from_eye(np.stack([s * r * np.cos(t), r * np.sin(t), .3 * np.ones(8)], 1), sp, s))
    P += [np.array(m['nose']), np.array(m['mouth'])]
    g = [(i / 5, j / 5, 1 - (i + j) / 5) for i in range(6) for j in range(6 - i)]; t = T[~ear[T].any(1)]; S = np.concatenate([a * V[t[:, 0]] + b * V[t[:, 1]] + c * V[t[:, 2]] for a, b, c in g]); ax = np.abs(S[:, 0])
    def pick(k, f): i = np.nonzero(k)[0]; return S[i[np.argmax(f(S[i]))]]
    h, n, eye = J['head'], np.array(m['nose']), np.array(m['eye'])
    for y in (eye[1] + .012, eye[1], eye[1] - .010, eye[1] - .018):
        q = pick((np.abs(S[:, 1] - y) < .0015) & (S[:, 2] > h[2] - .01), lambda p: p[:, 0]); P += [q, q * [-1, 1, 1]]
    top = pick((ax < .003) & (S[:, 2] > h[2] - .02), lambda p: p[:, 1]); P.append(top * [0, 1, 1]); P.append(pick((ax < .003) & (np.abs(S[:, 1] - (eye[1] + top[1]) / 2) < .0015) & (S[:, 2] > h[2]), lambda p: p[:, 2]) * [0, 1, 1])
    P.append(pick((ax < .003) & (S[:, 2] > n[2] - .016) & (S[:, 1] < n[1]), lambda p: -p[:, 1]) * [0, 1, 1])
    a, c = J['HL0'][2], J['FL0'][2]
    for f in (-.1, .15, .4, .65, .9):
        z = a + (c - a) * f; k = np.abs(S[:, 2] - z) < .003; P.append(pick(k & (ax < .004), lambda p: p[:, 1]) * [0, 1, 1])
        if .1 < f < .8: P.append(pick(k & (ax < .004), lambda p: -p[:, 1]) * [0, 1, 1])
        q = pick(k & (np.abs(S[:, 1] - J['chest'][1]) < .004), lambda p: p[:, 0]); P += [q, q * [-1, 1, 1]]
    for y in (J['chest'][1], (J['chest'][1] + J['FL1'][1]) / 2 + .01): P.append(pick((ax < .004) & (np.abs(S[:, 1] - y) < .003), lambda p: p[:, 2]) * [0, 1, 1])
    for a in ('FL', 'HL'):                                                    # 다리 굵기
        for y in (J[a + '2'][1], (J[a + '1'][1] + J[a + '2'][1]) / 2):
            k = (np.abs(S[:, 1] - y) < .002) & (S[:, 0] > .012) & (np.abs(S[:, 2] - J[a + '2'][2]) < .045); 
            for f in (lambda p: p[:, 0], lambda p: -p[:, 0], lambda p: p[:, 2], lambda p: -p[:, 2]): q = pick(k, f); P += [q, q * [-1, 1, 1]]
    return np.array(P), ear


def yellow(c):
    """주황을 줄이고 노랑 쪽으로: 주황(색상 22~30도)을 금빛(35도 남짓)으로 돌리고 조금 덜 진하게. 흰 털·짙은 무늬·로제트 속 밤색은 거의 그대로"""
    mx, mn = c.max(1), c.min(1); d = np.maximum(mx - mn, 1e-6); sat = d / np.maximum(mx, 1e-3); h = 60 * (c[:, 1] - c[:, 2]) / d; w = ss(sat, .25, .55) * ss(mx, .45, .65) * (c[:, 0] >= mx - 1e-9)
    h2 = np.minimum(h, 40.) + w * np.clip(35.5 - h, 0, 13) * .74; s2 = sat * (1 - .25 * w); v = mx * (1 - .11 * w); lo = v * (1 - s2); return np.where((c[:, 0] >= mx - 1e-9)[:, None] & (h > 0)[:, None], np.stack([v, lo + (v - lo) * h2 / 60, lo], 1), c)


def chest(c, P, n, g2, eye, young):
    """목이 굵어지며 넓어진 흰 자리: 볼·목·가슴은 사진처럼 옅은 금빛으로, 목걸이처럼 끊어진 가로 띠를 이어 줌. 주둥이·턱은 흰빛 그대로"""
    x, y, z = np.abs(P[:, 0]) / mm, P[:, 1] / mm, P[:, 2] / mm; ey = eye[1] / mm; muz = np.clip(1.25 * np.exp(-(x / 19.) ** 2 - ((y - 197.) / 13.) ** 2), 0, 1) * ss(z, 126, 142)
    reg = ss(z, 40, 70) * ss(y, 104, 128) * (1 - ss(y, ey - 9, ey - 2)) * (1 - muz); lum = c @ [.3, .59, .11]; pale = ss(lum, .50, .72); gold = np.array((.90, .79, .60) if young else (.86, .70, .45)); c = c + (gold - c) * (reg * pale * .72)[:, None]; c = c + (np.array((.96, .92, .85)) - c) * (muz * pale * .55)[:, None]
    dk = np.array((.42, .31, .22) if young else (.21, .14, .09)); b = np.zeros(len(P)); X = P[:, 0] / mm
    for i, (y0, ph, cut) in enumerate(((181., .3, .8), (169., 1.9, 2.6), (156.5, 4.0, 4.4), (143., 2.7, .2), (129.5, 5.1, 3.4))):
        yc = y0 + .0105 * x ** 2 + 1.6 * np.sin(X * .17 + ph) + .4 * g2; wd = (1.9 + .5 * np.sin(X * .23 + cut)) * (1 - .6 * ss(x, 26, 40)); gap = ss(np.sin(X * .115 + cut * 1.7), -.92, -.62)
        b = np.maximum(b, (1 - ss(np.abs(y - yc), wd * .25, wd * 1.45)) * gap * (1 - ss(x, 34, 42)))
    return c + (dk - c) * (b * ss(z, 74, 92) * (1 - ss(z, 143, 150)) * ss(n[:, 2] + .35 * (x > 18), -.05, .3) * .80)[:, None]


def mend(c, P, n, g2, young):
    """옮긴 무늬에서 이음매처럼 잘려 보이던 두 곳을 새로 칠함: 뒷발목(비절 아래)은 다리를 돌아 이어지는 고리 무늬, 목덜미는 길이로 흐르는 줄무늬"""
    X, y, z = P[:, 0] / mm, P[:, 1] / mm, P[:, 2] / mm; x = np.abs(X); gold = np.array((.86, .69, .47) if young else (.80, .55, .27)); pale = np.array((.93, .84, .69) if young else (.84, .71, .49)); dk = np.array((.42, .31, .22) if young else (.15, .10, .07))
    lum = c @ [.3, .59, .11]; k = (1 - ss(lum, .48, .68)) * ss(z, 136, 142) * (1 - ss(x, 8, 10.5)) * ss(y, 184, 189) * (1 - ss(y, 202.5, 205)); c = c + (np.array((.94, .90, .83) if young else (.90, .84, .74)) - c) * k[:, None]          # 아랫입술 왼쪽에만 남던 짙은 얼룩 (옛 입 안 빛이 옮겨 온 것)
    lum = c @ [.3, .59, .11]; k = (1 - ss(lum, .45, .62)) * ss(x, 15, 18) * (1 - ss(x, 30, 33)) * ss(z, 106, 110) * (1 - ss(z, 137, 140)) * ss(y, 201, 205) * (1 - ss(y, 211.3, 213.0)); c = c + (np.array((.90, .77, .57) if young else (.82, .66, .42)) - c) * k[:, None]          # 0.15.0 입가 뒤 볼에 하나씩 떨어져 있던 짙은 조각
    out = ss(np.sign(X) * n[:, 0] + .5 * np.clip(-n[:, 2], 0, 1) + .12 * g2, -.75, .55)[:, None]; b = pale + (gold - pale) * out; r = np.zeros(len(P))                          # 안쪽으로 갈수록 천천히 옅어짐
    for y0, ph, wd, a in ((50., .4, 2.6, 1.), (40., 2.1, 1.9, .9), (31.5, 4.0, 2.2, .95), (23., 1.2, 1.5, .7)):
        th = np.arctan2(n[:, 0], n[:, 2]); yc = y0 + 1.6 * np.sin(th + ph) + .9 * np.sin(2 * th + 2 * ph) + .6 * g2; w = wd * (1 - .45 * np.clip(np.sin(th * np.sign(X) * 1. + ph * 1.3), 0, 1)); r = np.maximum(r, a * (1 - ss(np.abs(y - yc), w * .45, w * 1.35)) * (.45 + .55 * out[:, 0]))
    b = b + (dk - b) * r[:, None]; k = (z < -40) * (x > 8) * (x < 60) * (1 - ss(y, 47, 56)) * ss(z, -185, -160); c = c + (b - c) * k[:, None]
    b = np.tile(gold, (len(P), 1)); r = np.zeros(len(P))
    for x0, ph, a, z0, z1 in ((0., .3, 1., 42, 124), (6.6, 1.7, .95, 46, 108), (-6.4, 4.2, .95, 44, 112), (13.4, 3.1, .9, 40, 114), (-13.6, .9, .9, 43, 106), (20.5, 5.2, .9, 48, 104), (-20.3, 2.6, .9, 45, 110)):          # 머리 무늬 속까지 이어 이음매를 덮음
        xc = x0 * (1 + .004 * (80 - z)) + .9 * np.sin(z * .16 + ph) + .35 * g2; w = 1.75 * (.75 + .35 * np.sin(z * .23 + 2 * ph)); gap = ss(np.sin(z * .19 + ph * 3.1), -.95, -.55); r = np.maximum(r, a * (1 - ss(np.abs(X - xc), w * .6, w * 1.2)) * gap * ss(z, z0 - 5, z0 + 4) * (1 - ss(z, z1 - 4, z1 + 5)))
    b = b + (dk - b) * r[:, None]; k = ss(n[:, 1], .15, .5) * ss(y, 170, 185) * ss(z + 1.5 * g2, 40, 50) * (1 - ss(z + 2.5 * g2 + 4 * np.sin(X * .45), 98, 114)) * (1 - ss(x + 1.5 * g2, 23, 30)); return c + (b - c) * k[:, None]


def main():
    raw = open(SF.PATH, 'rb').read(); ms, R, T, U = parse(raw); mo, Ro, To, Uo = parse(old('bengal.bin')); V, N = R[:, :3], R[:, 3:6]
    A, ear = marks(ms, R, T); B, earo = marks(mo, Ro, To); _, i = np.unique(np.round(A / 1e-4), axis=0, return_index=True); A, B = A[i], B[i]; print('짝 자리', len(A), '가장 크게 %.0fmm' % (np.linalg.norm(A - B, axis=1).max() / mm))
    # 옛 겉면을 촘촘히 찍음 (자리·법선·그림 좌표)
    zo = np.repeat(np.arange(len(mo['zones'])), mo['zones']); t = To[(zo != mo['mouthZone']) & ~earo[To].any(1)]; ar = np.linalg.norm(np.cross(Ro[t[:, 1], :3] - Ro[t[:, 0], :3], Ro[t[:, 2], :3] - Ro[t[:, 0], :3]), axis=1) / 2; e1, e2 = Uo[t[:, 1]] - Uo[t[:, 0]], Uo[t[:, 2]] - Uo[t[:, 0]]; ok = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) > 1e-8; t, ar = t[ok], ar[ok]
    rng = np.random.default_rng(1); n = 1400000; k = rng.choice(len(t), n, p=ar / ar.sum()); r1, r2 = np.sqrt(rng.random(n)), rng.random(n); w = np.stack([1 - r1, r1 * (1 - r2), r1 * r2], 1); mix = lambda Q: (Q[t[k]] * w[..., None]).sum(1); So, No, Us = mix(Ro[:, :3]), mix(Ro[:, 3:6]), mix(Uo)
    No /= np.linalg.norm(No, axis=1, keepdims=True); tree = cKDTree(np.c_[So, No * .012])
    zs = np.repeat(np.arange(len(ms['zones'])), ms['zones']); mz = zs == ms['mouthZone']; use = np.nonzero(~mz)[0]; row, colm, tri, bar = SF.raster(T, U, use, SIZE)
    at = lambda Q: (Q[T[tri]] * bar[..., None]).sum(1) if Q.ndim > 1 else (Q[T[tri]] * bar).sum(1)
    P, nr, cb = at(V), at(N), at(R[:, 8:11]); nr /= np.linalg.norm(nr, axis=1, keepdims=True); M = np.concatenate([p + SF.rbf(p / mm, A / mm, (B - A) / mm) * mm for p in np.array_split(P, 60)])
    d, j = tree.query(np.c_[M, nr * .012], k=6, workers=-1); wt = 1 / (d + 2e-4) ** 2; wt /= wt.sum(1, keepdims=True); print('겹친 뒤 옛 겉면까지 (mm): 가운데 %.1f · 95%% %.1f' % (np.median(d[:, 0]) / mm, np.percentile(d[:, 0], 95) / mm))
    dv = cb - (cb * nr).sum(1)[:, None] * nr; dv /= np.linalg.norm(dv, axis=1, keepdims=True) + 1e-9; g = SF.grain(P, dv); g2 = SF.grain(P, dv, cell=.0009, n=9, step=.0009, seed=9)
    ec = np.load(os.path.join(famload.ROOT, 'tools', '_siamese_ear_cache.npz')); EP = np.zeros((len(V), 3)); PT = (R[:, 17:21] * np.isin(np.rint(R[:, 13:17]), [RG.IDX['earL'], RG.IDX['earR']])).sum(1) > .9; EP[PT] = ec['E'][cKDTree(ec['V']).query(V[PT])[1]]
    pt = PT[T[tri, 0]]; u, s, th = at(EP).T; sp = SF.SP(ms); lid, pale = SF.lid_edge(sp, P); wj = (R[:, 17:21] * (np.rint(R[:, 13:17]) == RG.IDX['jaw'])).sum(1); near = np.linalg.norm(V[T].mean(1) - [0, ms['mouth'][1], ms['nose'][2] - 3 * mm], axis=1) < .022; rim = SF.lip_seam(V, T[near], wj, np.array(ms['nose']))
    ab = np.array([-1., 1, 1]); ld = np.minimum(cKDTree(rim).query(P)[0], cKDTree(rim).query(P * ab)[0]) / mm; lk = (1 - ss(ld, .1, .9)) * (1 - ss(np.abs(P[:, 0]) / mm, 6.5, 10.)); m = copy.deepcopy(ms); tone = None
    for suf in ('', '_young'):
        img = np.asarray(Image.open(io.BytesIO(old(f'bengal_paint{suf}.png'))).convert('RGB')).astype(float) / 255; H = img.shape[0]; uv = Us[j]; X = np.clip(uv[..., 0] * H - .5, 0, H - 1.01); Y = np.clip((1 - uv[..., 1]) * H - .5, 0, H - 1.01); x0, y0 = X.astype(int), Y.astype(int); fx, fy = (X - x0)[..., None], (Y - y0)[..., None]
        c = (img[y0, x0] * (1 - fx) + img[y0, x0 + 1] * fx) * (1 - fy) + (img[y0 + 1, x0] * (1 - fx) + img[y0 + 1, x0 + 1] * fx) * fy; c = yellow((c * wt[..., None]).sum(1)); c = chest(c, P, nr, g2, np.array(ms['eye']), bool(suf)); c = mend(c, P, nr, g2, bool(suf)); c = c * (1 + .07 * g + .05 * g2)[:, None]
        c += (np.array([.045, .03, .024]) - c) * (lid * .92)[:, None]; c += (np.array([.34, .21, .16]) - c) * (lk * .80)[:, None]
        # 귀: 앞은 옅은 살구빛 속 + 크림 털, 테두리는 짙은 갈색. 뒤는 짙은 갈색에 가운데 밝은 자국
        base = np.array((.86, .70, .48) if suf else (.82, .58, .32)); dark = np.array((.56, .43, .31) if suf else (.40, .265, .165)); pk = np.array((.95, .84, .73) if suf else (.93, .79, .66)); front = ss(th / mm, -.15, .35); inn = front * (1 - ss(np.abs(s) + .10 * g2, .70, .97)) * (1 - ss(u + .05 * g2, .80, .98))
        tipd = ss(u + .05 * g2, .74, .95) * .85 + .25 * ss(np.abs(s) + .1 * g2, .80, 1.); bk = base + (dark - base) * np.clip(tipd, 0, 1)[:, None]; ce = bk * (1 + .16 * g + .08 * g2)[:, None]; ce += (pk * (1 + .07 * g + .05 * g2)[:, None] * (1 - .2 * ss(u, .3, .9))[:, None] - ce) * inn[:, None]; hair = SF.ear_hair(u, s) * front * .9; ce += (np.array([.985, .95, .88]) - ce) * hair[:, None]
        c = np.clip(np.where(pt[:, None], ce, c), 0, 1); im = np.zeros((SIZE, SIZE, 3)) + np.median(c, 0); im[row, colm] = c; q = ms['lipSpot']; a_, b_ = int((1 - q[1]) * SIZE), int(q[0] * SIZE); im[a_ - 3:a_ + 4, b_ - 3:b_ + 4] = (.60, .45, .38)
        Image.fromarray((im * 255 + .5).astype(np.uint8)).save(os.path.join(famload.MODEL, f'bengal_paint{suf}.png'), optimize=True)
        if not suf: tone = np.stack([np.bincount(tri, c[:, i], len(T)) for i in range(3)], 1) / np.maximum(np.bincount(tri, minlength=len(T)), 1)[:, None]
    # 구역 (그림이 구워지기 전 잠깐 보이는 빛깔): 삼각형 평균 빛에 가장 가까운 벵갈 구역
    for k in KEEP: 
        if k in mo: m[k] = mo[k]
        else: m.pop(k, None)
    for k in ('zoneRGB', 'zoneRGBYoung'): a = np.array(m[k], float); a[:mo['mouthZone']] = yellow(a[:mo['mouthZone']]); m[k] = a.round(4).tolist()
    zc = np.array(m['zoneRGB'])[:mo['mouthZone']]; Z = np.linalg.norm(tone[:, None] - zc[None], axis=2).argmin(1); Z[mz] = mo['mouthZone']; o = np.argsort(Z, kind='stable'); T = T[o]; m['zones'] = np.bincount(Z, minlength=len(mo['zones'])).tolist(); m['mouthZone'] = mo['mouthZone']
    m['look'] = 'bengal'; m['paint'] = 'bengal_paint'; m['pupil'] = [.41, .55, .20]; m['tipTint'] = [1.06, 1.04, .90]; m['twin'] = 'siamese'; m['glint'] = ms['glint']; m['noseRGB'] = NOSE_RGB
    m['iris'] = dict(r=[0, .35, .60, .82, .94, 1.], c=[[.52, .50, .20], [.70, .69, .34], [.60, .63, .28], [.42, .49, .20], [.14, .17, .08], [.05, .05, .035]], y=[[.36, .44, .46], [.50, .58, .58], [.44, .53, .54], [.32, .42, .44], [.15, .21, .22], [.05, .07, .07]], round=ms['iris']['round'], streak=.10)
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(os.path.join(famload.MODEL, 'bengal.bin'), 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + R.astype('<f4').tobytes() + T.astype('<u4').tobytes() + U.astype('<f4').tobytes())


if __name__ == '__main__': main()
