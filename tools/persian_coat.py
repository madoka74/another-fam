#!/usr/bin/env python3
"""타샤(페르시안) 털을 보송하게 (0.14.91, 형선님 12/31 22:40 '가시처럼 보여요 … 더 가늘고 많게, 끝은 가늘어지면서 살짝 투명하게, 아래와 뒤쪽으로 흐르게, 살짝 휘어지게').
까닭: 가닥이 0.5~1mm 로 굵고, 털 결이 살에서 거의 곧게 서며, 끝이 문턱으로 잘려 투명해지지 않음 (docs/WORKLOG-0.14.md 0.14.91).
이 도구가 하는 일 — 모두 Model/cat.bin 과 털 무늬 그림에만:
 1. 털 무늬를 겹마다 한 장씩 (cat_fur_v.png): 가는 가닥 하나하나가 위로 갈수록 가늘고 옅어지며 휘고 무리로 모임. 앱은 바깥 겹을 투명 섞기로 그림 (몸 파일 "furVol")
 2. 털 길이·결 (얼굴은 짧게 코에서 바깥으로, 볼·목·가슴은 갈기, 몸은 아래·뒤로 눕힘)
 3. 머리 꼴 (볼을 넓고 둥글게), 귀 안 연분홍 살과 삐져나온 흰 털
만드는 차례의 맨 끝, portraits.py 바로 앞. 쓰기: python3 tools/persian_coat.py [--src 옛 cat.bin]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct, ctypes, subprocess, tempfile
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eyelids as EL, eye_fit as EF, face_parts as FP
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, '..', 'ios', 'AnotherFam', 'Model')
LEN = .0060; TILE = .05; SIZE = 512; NSH = 18; COLS = 4


def ss(x, a, b):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


T01 = (.20, .90)                                                      # 겹 0 ~ 17 이 놓이는 털 높이: 속(늘 꽉 참)과 맨 끝(거의 빔)에 쓰던 겹을 가운데로 모아 겹 사이를 30% 좁힘


def volume(seed=21, n=15000, nc=260, r=(.75, 1.25)):
    """겹마다의 털 무늬 (겹 1~17). 가닥: 자리·끝 높이·굵기·무리 쪽으로 모임·휨"""
    so = os.path.join(tempfile.mkdtemp(), 's.so')
    subprocess.run(['g++', '-O3', '-shared', '-fPIC', '-o', so, os.path.join(HERE, 'shellrender.cpp')], check=True)
    lib = ctypes.CDLL(so); rng = np.random.default_rng(seed)
    # 무리 자리: 고르게 퍼진 점 (가장 먼 후보 고르기)
    C = [rng.random(2)]
    for _ in range(nc - 1):
        q = rng.random((24, 2)); d = np.abs(q[:, None] - np.array(C)[None]); d = np.minimum(d, 1 - d); C.append(q[np.argmax((d ** 2).sum(2).min(1))])
    C = np.array(C); ch = .66 + .34 * rng.random(nc) ** .7; cl = rng.normal(0, .020, (nc, 2))
    P = rng.random((n, 2)); D = C[None, :, :] - P[:, None, :]; D -= np.round(D)
    w = (D ** 2).sum(2) * (1 + .5 * rng.random((n, nc))); j = np.argmin(w, 1); to = D[np.arange(n), j]; dist = np.linalg.norm(to, axis=1)
    h = np.clip(ch[j] * (1 - 5.5 * dist * (.6 + .4 * rng.random(n))) * (.72 + .33 * rng.random(n)), .16, 1.)
    fly = rng.random(n) < .035; h[fly] = .75 + .27 * rng.random(fly.sum())
    lean = cl[j] + rng.normal(0, .007, (n, 2)); pull = np.where(fly, .1, .45 + .4 * rng.random(n))
    S = np.concatenate([P, h[:, None], (rng.uniform(*r, n) / SIZE)[:, None], to, lean, rng.normal(0, .10, (n, 1)), pull[:, None]], 1).astype(np.float32); S = np.ascontiguousarray(S)
    tk = (T01[0] + (T01[1] - T01[0]) * np.arange(1, NSH) / (NSH - 1)).astype(np.float32); ln = np.full(NSH - 1, LEN / TILE, np.float32); out = np.zeros((NSH - 1, SIZE, SIZE), np.float32); f = ctypes.POINTER(ctypes.c_float)
    lib.strands(S.ctypes.data_as(f), n, S.shape[1], SIZE, NSH - 1, tk.ctypes.data_as(f), ln.ctypes.data_as(f), out.ctypes.data_as(f))
    for i, t in enumerate(tk):                                              # 속은 다 채움 (비치지 않게)
        fill = float(1 - ss(t, .10, .42)); out[i] = 1 - (1 - out[i]) * (1 - fill)
    rows = -(-(NSH - 1) // COLS); im = np.zeros((rows * SIZE, COLS * SIZE), np.uint8)
    for i in range(NSH - 1): r0, c0 = divmod(i, COLS); im[r0 * SIZE:(r0 + 1) * SIZE, c0 * SIZE:(c0 + 1) * SIZE] = np.round(out[i] * 255)
    print('겹마다 덮은 비율', np.round(out.mean((1, 2)), 2))
    # 빛깔 무늬: 가운데 겹의 가닥 사이를 아주 조금만 그늘지게
    g = out[7]; lum = .93 + .07 * g; col = np.clip(lum[..., None] * [255, 254, 251], 0, 255).astype(np.uint8)
    return Image.fromarray(im, 'L'), Image.fromarray(col, 'RGB')


def fields(V, N, FL, LG, CB, ear, jaw, m):
    x, y, z = V.T; ax = np.abs(x); nose = np.array(m['nose']); eye = np.array(m['eye'])
    tan = lambda f: f - N * (f * N).sum(1, keepdims=True)
    def unit(a): return a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
    n = len(V); L = np.full(n, .058); lg = np.full(n, .5)
    # 몸: 아래·뒤로 흐르는 결
    flow = np.tile([0, -1., -.75], (n, 1)); amt = np.full(n, 1.35)
    top = ss(N[:, 1], .35, .9); amt = amt * (1 - .15 * top)
    belly = ss(-N[:, 1], .3, .9) * (y < .14); L = L * (1 - .15 * belly); amt = amt * (1 - .6 * belly)
    # 다리·발
    leg = 1 - ss(y, .075, .118); leg = leg * (ax > .012); hind = leg * (z < -.04)
    L = L * (1 - leg) + (.024 + .016 * ss(y, .045, .11)) * leg; L = np.maximum(L, .044 * ss(y, .055, .085) * hind)
    paw = 1 - ss(y, .018, .042); L = L * (1 - paw) + .009 * paw; lg = lg * (1 - .6 * leg)
    flow = flow * (1 - leg[:, None]) + np.array([0, -1., -.15]) * leg[:, None]
    flow = flow * (1 - paw[:, None]) + np.array([0, -.45, .8]) * paw[:, None]; amt = amt * (1 - paw) + 1.1 * paw
    # 갈기: 목 둘레·가슴 (길고 풍성, 아래로 흐름)
    ruff = ss(z, .035, .062) * (1 - ss(z, .140, .152)) * ss(y, .098, .125) * (1 - ss(y, .196, .222)); front = ss(N[:, 2], -.2, .5)
    L = L * (1 - ruff) + (.082 + .012 * front) * ruff; lg = lg * (1 - ruff) + .85 * ruff
    flow = flow * (1 - ruff[:, None]) + np.stack([np.sign(x) * .35, np.full(n, -1.), np.full(n, -.10)], 1) * ruff[:, None]; amt = amt * (1 - ruff) + 1.4 * ruff
    # 꼬리
    tail = ss(-z, .128, .150); L = L * (1 - tail) + (.060 + .022 * ss(-z, .14, .2)) * tail; lg = lg * (1 - tail) + .8 * tail
    flow = flow * (1 - tail[:, None]) + np.array([0, -.15, -1.]) * tail[:, None]; amt = amt * (1 - tail) + .9 * tail
    # 머리: 코에서 바깥으로 매끈하게 퍼지는 짧은 털 → 볼 옆으로 갈수록 길어져 둥근 갈기
    head = ss(z, .092, .112) * ss(y, .172, .186); rad = V - (nose + [0, .004, -.03]); rad[:, 2] *= .6
    ex, ey = x / 1.0, y - .212; rr = np.hypot(ex, ey * 1.05)                                    # 얼굴 앞면에서 코 둘레까지
    side = ss(rr, .026, .052); back = 1 - ss(z, .112, .146)
    hl = .0045 + .0065 * ss(rr, .010, .034) + .010 * np.maximum(side, back) * ss(y, .20, .24)
    cheek = ss(ax, .026, .046) * (1 - ss(y, .208, .246)); chin = (1 - ss(y, .180, .196)) * (1 - ss(ax, .02, .05)) * ss(z, .11, .135)
    hl = hl + (.052 * cheek * (1 - .55 * ss(z, .140, .158)) * (1 - .38 * ss(ax, .046, .062)) + .012 * chin)      # 가장 넓은 자리는 짧게: 볼이 날개처럼 뻗지 않고 목으로 이어지게
    L = L * (1 - head) + hl * head; lg = lg * (1 - head) + (.25 + .45 * cheek) * head
    f2 = unit(rad); f2 = f2 * (1 - .75 * cheek[:, None]) + np.stack([np.sign(x) * .05 * cheek, -1.05 * cheek, -.40 * np.maximum(side, back)], 1)
    flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + (1.9 - .30 * cheek) * head
    for s in (1, -1):                                                                          # 눈·코·입 둘레는 아주 짧게
        de = np.linalg.norm(V - [s * eye[0], eye[1], eye[2]], axis=1); k = ss(de, .0125, .024); L = np.minimum(L, .0007 + .05 * k + .004 * ss(de, .011, .016))
    dn = np.linalg.norm((V - nose) * [1, 1.2, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0008 + .010 * ss(dn, .006, .022) + .06 * ss(dn, .022, .05)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.7, 1.5, 1], axis=1); near = dm < .020
    L = np.where(near, np.minimum(L, np.minimum(FL, .0085)), L)                                  # 입 둘레는 0.14.72 의 짧은 털을 넘지 않게 (W 가 묻히지 않음)
    L = np.where(FL < .0012, FL, L); L = np.where(jaw, np.minimum(FL, .009) + .015 * ss(dm, .009, .020) * ss(-N[:, 1], -.2, .5), L)
    for s in (1, -1):                                                                          # 귀 뿌리 둘레: 귀와 머리 사이 틈을 덮게
        k = 1 - ss(np.linalg.norm((V - [s * .043, .236, .113]) * [1, 1, .8], axis=1), .010, .024); kk = ss(k, .3, .95) * (ear == 0); L = np.maximum(L, .018 * kk); amt = amt * (1 - .85 * kk)
    # 길이를 자리마다 조금씩 다르게 (자리로 정한 값 — 이음매 양쪽이 같음): 겹 가장자리가 나란한 줄무늬로 보이지 않게
    q = np.round(V / 1e-6).astype(np.int64); hsh = ((q[:, 0] * 73856093) ^ (q[:, 1] * 19349663) ^ (q[:, 2] * 83492791)) % 9973 / 9973.; L = L * (1 + .30 * (hsh - .5) * ss(L, .015, .035))
    t = unit(tan(flow)); fl = np.linalg.norm(tan(unit(flow)), axis=1); cb = t * (amt * np.clip(fl * 1.3, 0, 1))[:, None]
    # 귀
    for s, e in ((1, ear == 1), (-1, ear == 2)):
        if not e.any(): continue
        base = np.array([s * .034, .240, .121]); tip = np.array([s * .050, .270, .128]); u = tip - base; H = np.linalg.norm(u); u /= H
        fr = np.array([s * .42, .10, 1.]); fr -= fr @ u * u; fr /= np.linalg.norm(fr); b = np.cross(u, fr)
        q = V[e] - base; a, w = q @ u, q @ b; inn = N[e] @ fr > .15
        # 귀 안: 가운데는 짧은 잔털 사이로 연분홍 살, 안쪽·아래 가장자리에서 흰 털 뭉치가 위·바깥으로 삐져나옴
        med = -w * np.sign((b * [s, 0, 0]).sum()); k = np.maximum(ss(med, .003, .012), 1 - ss(a, .004, .012)) * (1 - ss(a, .020, .027))
        out = np.array([s, 0, 0]) - fr * (fr[0] * s) - u * u[0] * s; out /= np.linalg.norm(out)
        L[e] = np.where(inn, .0030 + .0125 * k ** 1.5, .0065 + .0050 * ss(np.abs(w), .009, .015) * (1 - ss(a, .022, .030))); lg[e] = np.where(inn, .2 + .4 * k, .15)
        L[e] *= .25 + .75 * ss(a, -.004, .004)
        cb[e] = np.where(inn[:, None], u * .7 + out * .55 * k[:, None], u * 1.5)
    return L, lg, cb


def head_wide(V, N, ear, amt=.10):
    """볼을 옆으로 넓혀 가로가 넓은 둥근 얼굴로 (눈·코·입 둘레는 그대로)"""
    x, y, z = V.T; k = ss(np.abs(x), .026, .046) * ss(z, .096, .118) * ss(y, .170, .186) * (1 - ss(y, .214, .238)) * (ear == 0); V = V.copy(); V[:, 0] *= 1 + amt * k
    return V


def round_eyes(m, V, N, T, ear, alm):
    """눈 구멍을 둥글게: 지금 가장자리(alm)의 점을 같은 각의 새 가장자리로, 바깥으로 갈수록 덜 (eye_almond.fix 와 같은 방식). 눈알·기울기는 그대로"""
    s0 = m['lids']['spec']; s0['es'] = [q * EYEK for q in s0['es']]; m['eyeShape'] = [round(q * EYEK, 6) for q in m['eyeShape']]; oa = s0['alm']; s0['alm'] = [oa[0] / EYEK, oa[1] / EYEK, oa[2] / EYEK] + oa[3:]; sp = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); new = dict(sp, alm=alm, kx=alm[0], ky=max(alm[1], alm[2])); V0 = V.copy(); V = V.copy(); N = N.copy()
    fr = lambda r: .6 * np.sqrt(np.clip(1 - r * r, 0, None)) * sp['es'][2]
    for s in (1, -1):
        Q = EL._to_eye(V0, sp, s); x, y = s * Q[:, 0], Q[:, 1]; rho = np.hypot(x, y); th = np.arctan2(y, x); r0 = EL.rim_r(sp['alm'], th); r1 = EL.rim_r(alm, th); w = 1 - EL.ss(rho, r0, np.maximum(r0 + .8, 1.8))
        rn = np.where(rho < r0, rho * r1 / r0, rho + (r1 - r0) * w); dz = fr(np.minimum(r1, .985)) - fr(np.minimum(r0, .985)); zin = np.clip((Q[:, 2] + .05) / .45, 0, 1)
        sel = (np.sign(V0[:, 0]) == s) & (rho < 3.) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.2) & (ear == 0) & (N[:, 2] > -.5)
        X = EL._from_eye(np.stack([s * rn * np.cos(th), rn * np.sin(th), Q[:, 2] + dz * np.where(rho < r0, zin, w)], 1), sp, s); V[sel] = X[sel]
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(V - V0, axis=1) > 1e-7; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    m['lids'] = EL.lid_morph(V, N, T, np.where(ear > 0, 1, 0), new); m['eyeGaze'] = [round(float(q), 6) for q in EF.gaze_mid(new)]
    f = lambda a: 'x'.join('%.1f' % (1e3 * v) for v in (2 * a[0] * sp['es'][0] * sp['R'], (a[1] + a[2]) * sp['es'][1] * sp['R'])); print('눈 구멍 mm', f(sp['alm']), '→', f(alm)); return V, N


def lid_band(m, V, N, T):
    """눈꺼풀 가장자리 흐린 띠를 새 눈 구멍에 맞춰 다시 정함 (폭은 조금 좁게, 사진처럼 가늘고 짙게)"""
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); sh = [[e[0], 0 if e[1] == 4 else e[1]] + e[2:] for e in m['zoneShade']]; z = np.where(z == 4, 0, z); c = V[T].mean(1); z = np.where((z > 0) & (z < 4) & (c[:, 2] > .03) & (c[:, 1] < .212), 0, z)      # 가슴·볼은 모두 흰 털 (긴 털에 은빛 삼각형 하나가 섞이면 회색 조각으로 보임) · 크림 구역(4)은 흰 털과 한 구역으로 (그리는 묶음 줄이기)
    # 은빛(구역 1~3)을 등·꼬리 쪽으로 서서히: 구역이 뚝 바뀌면 어깨에 각진 이음 자국이 보임 → 매끈한 값에 삼각형마다 조금씩 흩은 단계
    nm = N[T].mean(1); body = z < 4; s = 3 * ss(-c[:, 2], -.075, .055) * ss(c[:, 1] + .05 * nm[:, 1], .085, .165) * (c[:, 2] < .09)
    s = np.maximum(s, 1.5 * ss(c[:, 1], .226, .246) * (c[:, 2] >= .09)); rnd = np.random.default_rng(3).random(len(T)); z = np.where(body, np.clip(np.floor(s + rnd), 0, 3).astype(int), z)
    old = [e for e in sh if len(e) > 3 and e[3] == 1]; keep = [e for e in sh if e not in old]
    for e in old: z = np.where(z == e[0], e[1], z)
    n = max([e[0] for e in keep] + [m['mouthZone']]) + 1; b = EL.LID_BANDS, EL.LID_AMT; EL.LID_BANDS, EL.LID_AMT = (.085, .14, .20), (.62, .30, .10); sp = m['lids']['spec']
    z, new = EL.lid_zones(dict(sp, eye=np.array(sp['eye']), es=np.array(sp['es'])), V, T, z, n, keep=(m['mouthZone'],)); EL.LID_BANDS, EL.LID_AMT = b; m['lidRGB'] = [.13, .10, .10]
    m['zoneShade'] = keep + new; o = np.argsort(z, kind='stable'); m['zones'] = np.bincount(z, minlength=n + len(new)).tolist(); return T[o]


def ear_zones(m, V, N, T, ear, L):
    """귀 안 연분홍 구역 (맨 끝에 하나 더함)"""
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); c = ear[T].min(1) > 0; s = np.where(ear[T[:, 0]] == 1, 1., -1.); fr = np.stack([s * .42, np.full(len(T), .1), np.ones(len(T))], 1); fr /= np.linalg.norm(fr, axis=1, keepdims=True)
    inn = c & ((N[T].mean(1) * fr).sum(1) > .15); q = np.zeros(len(V))
    for g in (1, -1):                                                       # 분홍 짙기: 귀 안 가운데 1 → 테두리·털 뭉치 쪽 0
        e = ear == (1 if g == 1 else 2); base = np.array([g * .034, .240, .121]); u = np.array([g * .016, .030, .007]); u /= np.linalg.norm(u); a = (V[e] - base) @ u; d = V[e] - base - a[:, None] * u; w = np.linalg.norm(d, axis=1)
        q[e] = ss(a, .004, .012) * (1 - ss(a, .024, .032)) * (1 - ss(w, .008, .0145)) * (1 - .8 * ss(L[e], .006, .016))
    lv = np.digitize(q[T].mean(1), [.12, .35, .62]); n0 = len(m['zones']); z = np.where(inn & (lv > 0), n0 + lv - 1, z); o = np.argsort(z, kind='stable')
    m['furVol']['earZones'] = [n0, n0 + 1, n0 + 2]; m['zones'] = np.bincount(z, minlength=n0 + 3).tolist(); return T[o]


def main(src=None):
    path = os.path.join(MODEL, 'cat.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('furVol'): print('이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    V, N = rec[:, :3], rec[:, 3:6]; nm = [j['n'] for j in m['joints']]; b0 = np.rint(rec[:, 13]).astype(int); comp = parts(V, T)
    ear = np.where(np.isin(comp, np.unique(comp[b0 == nm.index('earL')])), 1, np.where(np.isin(comp, np.unique(comp[b0 == nm.index('earR')])), 2, 0))
    if (ear == 0).sum() < nv * .5: raise SystemExit('귀가 몸과 이어져 있음')
    bi, bw = np.rint(rec[:, 13:17]).astype(int), rec[:, 17:21]; jaw = (bw * (bi == nm.index('jaw'))).sum(1) > .5
    V0 = V.copy(); V = head_wide(V, N, ear); n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(V - V0, axis=1) > 1e-7; N = N.copy(); N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    # 이마·눈썹 자리의 빛 굴곡을 둥글게: 눈두덩 그늘이 여덟 팔 자 눈썹처럼 져 찡그려 보이던 것
    x, y, z = V.T; k = .75 * ss(z, .105, .135) * ss(y, .218, .232) * (1 - ss(np.abs(x), .040, .055)) * (ear == 0); o = V - [0, .196, .100]; o /= np.linalg.norm(o, axis=1, keepdims=True)
    N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    # 입 양옆~볼: 주둥이와 볼 사이 골의 그늘이 어두운 방에서 콧수염처럼 처져 보이던 것 → 둥근 볼의 빛으로
    k = .9 * ss(z, .100, .125) * ss(y, .172, .184) * (1 - ss(y, .206, .222)) * ss(np.abs(x), .004, .012) * (ear == 0); o = V - [0, .186, .088]; o /= np.linalg.norm(o, axis=1, keepdims=True); o[:, 1] = np.maximum(o[:, 1], -.10); o /= np.linalg.norm(o, axis=1, keepdims=True); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    # 턱 밑~가슴도: 갈기 아래 그늘이 띠처럼 층져 보이던 것
    k = .7 * ss(z, .050, .085) * ss(y, .095, .125) * (1 - ss(y, .180, .194)) * (ear == 0); o = V - [0, .168, .020]; o /= np.linalg.norm(o, axis=1, keepdims=True); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    V, N = round_eyes(m, V, N, T, ear, ALM); rec[:, :3], rec[:, 3:6] = V, N
    L, lg, cb = fields(V, N, rec[:, 11], rec[:, 12], rec[:, 8:11], ear, jaw, m)
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); lip = np.isin(z, [e[0] for e in m['zoneShade'] if len(e) < 4]); k = np.zeros(nv, bool); k[T[lip]] = True      # 입술 빛 구역 털은 짧게 (긴 털로 빛이 번지면 턱 밑에 회색 조각)
    L = np.where(k, np.minimum(L, np.minimum(rec[:, 11], .0035)), L)
    rec[:, 11], rec[:, 12], rec[:, 8:11] = L, lg, cb; rec[:, 6:8] *= m['uvTile'] / TILE; m['uvTile'] = TILE
    m['furVol'] = FV; T = lid_band(m, V, N, T); T = ear_zones(m, V, N, T, ear, L)
    FP.iris(m, *IRIS); FP.pupil(m, *PUPIL); m['eyeRGB'] = IRIS[1][1]; m['eyeRGBYoung'] = [.33, .47, .66]; m['noseRGB'] = NOSE_RGB; FP.nose(m, V, **NOSE)
    rec, T, m['zones'] = align(rec, T, m)
    write(path, raw, m, rec, T); v, c = volume(); v.save(os.path.join(MODEL, 'cat_fur_v.png'), optimize=True); c.save(os.path.join(MODEL, 'cat_fur_c.png'), optimize=True)
    print('cat_fur_v.png', os.path.getsize(os.path.join(MODEL, 'cat_fur_v.png')) // 1024, 'KB')


# 앱(DogSkin.volMat)·도구가 읽는 값. blendFrom: 이 겹부터 투명 섞기 · droop: 처짐(바탕, 긴 털 몫) · root·tip: 뿌리·끝 털빛 · silver*: 털 끝 은빛
FV = {"tex": "cat_fur_v", "size": SIZE, "cols": COLS, "n": NSH - 1, "blendFrom": 5, "droop": [.22, .22], "keep": 1., "root": [.77, .745, .73], "tip": [.985, .98, .975], "rootP": .55,
      "t": [.20, .90], "silver": [.66, .66, .665], "silverAt": .42, "silverAmt": [0., .20, .40, .60, 0.], "spec": .10, "rough": .62,
      "earPink": [.95, .77, .76], "earAmt": [.35, .7, 1.], "earFade": [.35, 1.15]}
EYEK = 1.05                                                         # 눈알·홍채 크기
ALM = (.90, .95, .93, 0., .04, .56)                                  # 눈 구멍 (eyelids.rim_y) — 거의 원
IRIS = ([0, .30, .60, .84, .95], [(.19, .29, .15), (.34, .46, .22), (.60, .69, .35), (.87, .90, .62), (.34, .36, .22)], [(.24, .36, .52), (.30, .45, .64), (.42, .57, .76), (.62, .75, .88), (.24, .32, .44)], .08)
PUPIL = (.27, .56)
NOSE_RGB = [.92, .64, .58]; NOSE = dict(w=5.8, h=4.0, d=3.0)


def align(rec, T, m, nb=8):
    """무늬 좌표를 털 결에 맞춰 돌림: 가닥이 무늬의 세로로 누워 있으므로, 결 방향이 비슷한 삼각형끼리 묶어(1/nb 바퀴) 그 결이 세로가 되게. 묶음 사이 점은 갈림"""
    V, N, UV, CB = rec[:, :3], rec[:, 3:6], rec[:, 6:8], rec[:, 8:11]; f = CB - N * (CB * N).sum(1, keepdims=True); f = f + np.array([0, -.15, 0]) - N * (N[:, 1:2] * -.15)
    e1, e2 = V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]; u1, u2 = UV[T[:, 1]] - UV[T[:, 0]], UV[T[:, 2]] - UV[T[:, 0]]
    F = f[T].mean(1); g11, g12, g22 = (e1 * e1).sum(1), (e1 * e2).sum(1), (e2 * e2).sum(1); D = np.maximum(g11 * g22 - g12 ** 2, 1e-20); a1, a2 = (F * e1).sum(1), (F * e2).sum(1)
    ca, cb = (g22 * a1 - g12 * a2) / D, (g11 * a2 - g12 * a1) / D; du = ca[:, None] * u1 + cb[:, None] * u2; du /= np.maximum(np.linalg.norm(du, axis=1, keepdims=True), 1e-12)
    for _ in range(6):                                                    # 이웃끼리 고르게 (같은 무늬 조각 안)
        acc = np.zeros((len(V), 2))
        for j in range(3): np.add.at(acc, T[:, j], du)
        du = acc[T].sum(1); du /= np.maximum(np.linalg.norm(du, axis=1, keepdims=True), 1e-12)
    b = np.round(np.arctan2(du[:, 1], du[:, 0]) / (2 * np.pi / nb)).astype(int) % nb
    for _ in range(8):                                                    # 홀로 튀는 삼각형 없애기: 이웃 다수를 따름
        cnt = np.zeros((len(V), nb))
        for j in range(3): np.add.at(cnt, (T[:, j], b), 1.)
        b = np.argmax(cnt[T].sum(1) + np.eye(nb)[b] * .5, 1)
    key = T.ravel() * nb + np.repeat(b, 3); uq, inv = np.unique(key, return_inverse=True); src, bb = uq // nb, uq % nb; T2 = inv.reshape(-1, 3); out = rec[src].copy()
    # 묶음마다 실제 평균 각으로 돌림 (결 → 무늬 아래쪽)
    vu = np.zeros((len(uq), 2))
    for j in range(3): np.add.at(vu, T2[:, j], du)
    for q in range(nb):
        k = bb == q
        if k.any():
            w = vu[k].sum(0); a = -np.pi / 2 - np.arctan2(w[1], w[0]); c, s = np.cos(a), np.sin(a); out[k, 6:8] = out[k, 6:8] @ np.array([[c, s], [-s, c]]) + q * .137
    li = m['lids']; at = {}
    for i, v in enumerate(src): at.setdefault(int(v), []).append(i)
    pick = [(j, w) for j, v in enumerate(li['i']) for w in at.get(v, [])]; J = [j for j, _ in pick]
    for k_, w in (('q', 4), ('nm', 3), ('n1', 3)): li[k_] = [x for j in J for x in li[k_][j * w:(j + 1) * w]]
    li['s'] = [li['s'][j] for j in J]; li['i'] = [w for _, w in pick]
    print('결 맞춤: 점', len(rec), '→', len(out)); return out, T2, m['zones']


def parts(V, T):
    """이어진 덩어리 번호 (자리가 같은 점은 하나로)"""
    _, inv = np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True); inv = inv.ravel(); lab = np.arange(inv.max() + 1); t = inv[T]
    while True:
        k = lab[t].min(1); new = lab.copy()
        for j in range(3): np.minimum.at(new, t[:, j], k)
        new = new[new]
        if (new == lab).all(): return lab[inv]
        lab = new


def write(path, raw, m, rec, T):
    m['nv'], m['nt'] = len(rec), len(T); js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + T.astype('<u4').tobytes())


if __name__ == '__main__': main(sys.argv[sys.argv.index('--src') + 1] if '--src' in sys.argv else None)
