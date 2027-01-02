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
import eyelids as EL, big_mouth, eye_fit as EF, face_parts as FP, nose_mesh as NM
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
    g = out[7]; lum = .90 + .10 * g; col = np.clip(lum[..., None] * [255, 255, 254], 0, 255).astype(np.uint8)
    return Image.fromarray(im, 'L'), Image.fromarray(col, 'RGB')


def fields(V, N, FL, LG, CB, ear, jaw, m, legw):
    x, y, z = V.T; ax = np.abs(x); nose = np.array(m['nose']); eye = np.array(m['eye'])
    tan = lambda f: f - N * (f * N).sum(1, keepdims=True)
    def unit(a): return a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
    n = len(V); L = np.full(n, .055); lg = np.full(n, .5)
    # 몸: 아래·뒤로 흐르는 결
    flow = np.tile([0, -1., -.75], (n, 1)); amt = np.full(n, 1.35)
    top = ss(N[:, 1], .35, .9); amt = amt * (1 - .15 * top)
    belly = ss(-N[:, 1], .3, .9) * (y < .14); amt = amt * (1 - .6 * belly)
    # 옆구리·배 아래 긴 털: 치마처럼 늘어져 다리 위쪽을 덮음 (사진 3)
    sk = (1 - .8 * legw * (z > .01)) * (1 - ss(y, .110, .150)) * ss(y, .070, .095) * (1 - ss(np.abs(z + .02), .085, .115)) * (1 - .6 * ss(-z, .035, .06)); L = L + (.022 + .012 * ss(-N[:, 1], .1, .7)) * sk; flow = flow * (1 - sk[:, None]) + np.array([0, -1., -.22]) * sk[:, None]; lg = lg + .35 * sk
    # 다리·발
    leg = 1 - ss(y, .056, .084); leg = leg * ss(legw, .35, .75); hind = leg * (z < -.04)
    L = L * (1 - leg) + (.024 + .016 * ss(y, .045, .11)) * leg; L = np.maximum(L, .040 * ss(y, .055, .085) * hind); kn = np.exp(-(((y - KNEE[0]) / .016) ** 2 + ((z - KNEE[1]) / .020) ** 2)) * ss(legw, .5, .9); amt = amt * (1 - .25 * kn); L = L * (1 - .45 * kn)      # 뒷무릎: 볼록한 앞면에서 아래로 눕힌 털이 살 속으로 들어가 맨살이 비치던 것
    paw = 1 - ss(y, .018, .042); L = L * (1 - paw) + .009 * paw; lg = lg * (1 - .6 * leg)
    flow = flow * (1 - leg[:, None]) + np.array([0, -1., -.15]) * leg[:, None]
    flow = flow * (1 - paw[:, None]) + np.array([0, -.45, .8]) * paw[:, None]; amt = amt * (1 - paw) + 1.1 * paw
    # 갈기: 목 둘레·가슴 (길고 풍성, 아래로 흐름)
    ruff = ss(z, .035, .062) * (1 - ss(z, .140, .152)) * ss(y, .098, .125) * (1 - ss(y, .196, .222)); front = ss(N[:, 2], -.2, .5)
    L = L * (1 - ruff) + (.059 + .003 * front - .010 * (1 - ss(ax, .010, .035)) * front) * ruff; lg = lg * (1 - ruff) + .85 * ruff
    flow = flow * (1 - ruff[:, None]) + np.stack([np.clip(x / .030, -1, 1) * .95, np.full(n, -.85), np.full(n, -.05)], 1) * ruff[:, None]; amt = amt * (1 - ruff) + 1.4 * ruff
    L = L * (1 - .62 * ss(y, .128, .172) * ss(z, .075, .110) * (1 - ss(ax, .022, .046)) * (ear == 0))      # 턱 밑: 짧고 부드럽게 시작해 가슴에서 길어짐 (턱 바로 밑부터 긴 줄이 떨어져 수염 같던 것)
    # 엉덩이: 뒤로 눕힌 긴 털이 윤곽에서 접혀 둥근 이음선으로 보이던 것 → 아래로 흐르게, 조금 짧게
    rp = ss(-z, .055, .100) * (1 - tail_(z)) * ss(y, .09, .12); flow = flow + np.array([0, -.10, .60]) * rp[:, None]; bk = rp * ss(-N[:, 2], .0, .6); L = L * (1 - .28 * rp) * (1 - .30 * bk); amt = amt * (1 - .20 * rp) * (1 - .62 * bk)
    # 허벅지: 결을 뒤로 더 눕힘 — 엎드리면 허벅지가 앞으로 돌아가 아래로 누운 결이 앞을 보고 서서, 그 자리만 털이 짧고 결이 다른 조각으로 보이던 것
    th = ss(legw, .25, .7) * (z < -.03) * ss(y, .072, .098) * (1 - tail_(z)); flow = flow * (1 - th[:, None]) + np.stack([x * 14, np.full(n, THIGH[0]), THIGH[1] * (1 - .8 * ss(N[:, 2], -.1, .5))], 1) * th[:, None]; L = np.where(th > 0, np.maximum(L, THIGH[2] * th), L); lg = np.maximum(lg, .6 * th); amt = amt * (1 - THIGH[3] * th)
    # 꼬리
    tail = ss(-z, .128, .150); L = L * (1 - tail) + (.055 + .008 * ss(-z, .14, .2)) * tail; lg = lg * (1 - tail) + .8 * tail
    flow = flow * (1 - tail[:, None]) + np.array([0, -.15, -1.]) * tail[:, None]; amt = amt * (1 - tail) + .9 * tail
    # 머리: 코에서 바깥으로 매끈하게 퍼지는 짧은 털 → 볼 옆으로 갈수록 길어져 둥근 갈기
    head = ss(z, .092, .112) * ss(y, .172, .186); rad = V - (nose + [0, .004, -.03]); rad[:, 1] += .012 * ss(y, nose[1] + .0015, nose[1] + .0075); rad[:, 2] *= .6
    ex, ey = x / 1.0, y - .212; rr = np.hypot(ex, ey * 1.05)                                    # 얼굴 앞면에서 코 둘레까지
    side = ss(rr, .026, .052); back = 1 - ss(z, .112, .146)
    hl = .0045 + .0065 * ss(rr, .010, .034) + .010 * np.maximum(side, back) * ss(y, .20, .24)
    cheek = ss(ax, .026, .046) * (1 - ss(y, .208, .246)); chin = (1 - ss(y, .180, .196)) * (1 - ss(ax, .02, .05)) * ss(z, .11, .135)
    hl = hl + ((.044 + CHEEKW[1]) * cheek * (1 - .55 * ss(z, .140, .158)) * (1 - .40 * ss(ax, .046, .062)) + .012 * chin)      # 가장 넓은 자리는 짧게: 볼이 날개처럼 뻗지 않고 목으로 이어지게
    L = L * (1 - head) + hl * head; lg = lg * (1 - head) + (.25 + .45 * cheek) * head
    f2 = unit(rad); f2 = f2 * (1 - .75 * cheek[:, None]) + np.stack([np.sign(x) * .55 * cheek, -.80 * cheek, -.30 * np.maximum(side, back)], 1)
    flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + (1.9 - .30 * cheek) * head
    for s in (1, -1):                                                                          # 눈·코·입 둘레는 아주 짧게
        de = np.linalg.norm(V - [s * eye[0], eye[1], eye[2]], axis=1); L = np.where(de < .032, np.minimum(L, .0005 + .24 * np.maximum(de - .0105, 0) + .05 * ss(de, .019, .032)), L)      # 눈 둘레에서만 (전엔 온몸 털이 여기서 5.5cm 로 잘려 배 털·갈기를 길게 해도 그대로였음)
    dn = np.linalg.norm((V - nose) * [1, 1.2, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0008 + .010 * ss(dn, .006, .022) + .06 * ss(dn, .022, .05)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.7, 1.5, 1], axis=1); near = dm < .020
    L = np.where(near, np.minimum(L, np.minimum(FL, .0085)), L)                                  # 입 둘레는 0.14.72 의 짧은 털을 넘지 않게 (W 가 묻히지 않음)
    L = np.where(FL < .0012, FL, L); L = np.where(jaw, np.minimum(FL, .006) + .012 * ss(dm, .009, .020) * ss(-N[:, 1], -.2, .5) + .030 * ss(dm, .016, .028) * ss(-N[:, 1], .1, .6), L)
    for s in (1, -1):                                                                          # 귀 뿌리 둘레: 귀와 머리 사이 틈을 덮게
        k = 1 - ss(np.linalg.norm((V - [s * .043, .236, .113]) * [1, 1, .8], axis=1), .010, .024); kk = ss(k, .3, .95) * (ear == 0); L = np.maximum(L, .018 * kk); amt = amt * (1 - .85 * kk)
    # 길이를 자리마다 조금씩 다르게 (자리로 정한 값 — 이음매 양쪽이 같음): 겹 가장자리가 나란한 줄무늬로 보이지 않게
    q = np.round(V / 1e-6).astype(np.int64); hsh = ((q[:, 0] * 73856093) ^ (q[:, 1] * 19349663) ^ (q[:, 2] * 83492791)) % 9973 / 9973.; L = L * (1 + .30 * (hsh - .5) * ss(L, .015, .035))
    # 가슴·목둘레 털 다발: 자리마다 길이와 쏠림이 다른 뭉치 (세로줄로 보이지 않게)
    g = np.maximum(ruff, .5 * body_(z, y)) * (ear == 0) * (1 - head * ss(y, .178, .186)); c1, c2 = clump(V, 1), clump(V, 2); L = L * (1 + .38 * c1 * g); flow = flow + np.stack([c2 * .45, .10 * c1, .35 * clump(V, 3)], 1) * g[:, None]; amt = amt * (1 - .22 * g * c1)
    t = unit(tan(flow)); fl = np.linalg.norm(tan(unit(flow)), axis=1); cb = t * (amt * np.clip(fl * 1.3, 0, 1))[:, None]
    # 귀
    for s, e in ((1, ear == 1), (-1, ear == 2)):
        if not e.any(): continue
        base = np.array([s * .034, .240, .121]); tip = np.array([s * .054, .2785, .1305]); u = tip - base; H = np.linalg.norm(u); u /= H
        fr = np.array([s * .42, .10, 1.]); fr -= fr @ u * u; fr /= np.linalg.norm(fr); b = np.cross(u, fr)
        q = V[e] - base; a, w = q @ u, q @ b; inn = N[e] @ fr > .15
        # 귀 안: 가운데는 짧은 잔털 사이로 연분홍 살, 안쪽·아래 가장자리에서 흰 털 뭉치가 위·바깥으로 삐져나옴
        med = -w * np.sign((b * [s, 0, 0]).sum()); k = np.maximum(ss(med, .003, .012), 1 - ss(a, .004, .012)) * (1 - ss(a, .020, .027))
        out = np.array([s, 0, 0]) - fr * (fr[0] * s) - u * u[0] * s; out /= np.linalg.norm(out)
        top = ss(a, H * .86, H * 1.02); mid = 1 - ss(np.abs(w), .008, .0125); L[e] = np.where(inn, .0018 + .0250 * (k * mid) ** 1.4 + .0035 * top, .0024 + .0035 * top)      # 윤곽은 짧고 매끈하게, 안쪽 아래와 끝에서만 긴 털
        lg[e] = np.where(inn, .2 + .4 * k, .15)
        L[e] *= .4 + .6 * ss(a, -.004, .006)
        cb[e] = np.where(inn[:, None], u * .7 + out * .55 * k[:, None], u * 1.5)
    return L, lg, cb


THIGH = (-.35, -1.1, .050, .45)                                              # 허벅지 결 (아래, 뒤) · 길이
KNEE = (.082, -.052)


def tail_(z): return ss(-z, .128, .150)


def body_(z, y): return ss(-z, -.06, .0) * ss(y, .09, .13)


def clump(V, seed, wl=.060):
    """자리로 정한 부드러운 흔들림 -1~1 (물결 여섯 개를 겹침)"""
    r = np.random.default_rng(seed); d = r.normal(size=(6, 3)); d /= np.linalg.norm(d, axis=1, keepdims=True); return np.clip(np.sin(V @ d.T * (2 * np.pi / (wl * r.uniform(.8, 1.7, 6))) + r.uniform(0, 6.28, 6)).sum(1) / 2.2, -1, 1)


CHEEKW = (-.17, .016)                                                # 볼 뼈를 옆으로 좁힘 · 그만큼 볼 털을 길게 (형선님 1/2 01:42 '얼굴뼈가 … 지금보다 좁아야 … 전체 볼륨이 큰건 털')


def head_wide(V, N, ear, amt=CHEEKW[0]):
    """볼 뼈의 폭 (눈·코·입 둘레는 그대로). 전엔 3% 넓혔다가 0.14.102 부터 좁힘"""
    x, y, z = V.T; k = ss(np.abs(x), .016, .050) * ss(z, .070, .112) * ss(y, .148, .184) * (1 - ss(y, .204, .240)) * (ear == 0); V = V.copy(); V[:, 0] *= 1 + amt * k
    n = ss(np.abs(x), .014, .034) * ss(z, .015, .045) * (1 - ss(z, .095, .115)) * ss(y, .164, .180) * (1 - ss(y, .192, .212)) * (ear == 0) * (1 - k); V[:, 0] *= 1 + NECK * n      # 목 옆: 볼과 목 사이 틈으로 뒤가 비쳐 각진 회색 면처럼 보이던 자리를 메움
    return V


def finer(rec, T, z, near, least=.0021):
    """near(가운데 자리) 인 삼각형의 변을 반으로 나눔 (이웃과 맞물리게, 무늬 이음매 양쪽도 같은 자리에서). 무게는 큰 넷만"""
    V = rec[:, :3]; key = np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); k = near(V[T].mean(1)); n = key.max() + 1
    E = lambda a, b: np.minimum(key[a], key[b]) * n + np.maximum(key[a], key[b]); ln = lambda a, b: np.linalg.norm(V[a] - V[b], axis=1) > least; ed = set(np.concatenate([E(T[k, i], T[k, (i + 1) % 3])[ln(T[k, i], T[k, (i + 1) % 3])] for i in range(3)]).tolist())
    out, oz, add, mid = [], [], [], {}

    def m_(a, b):
        q = (min(a, b), max(a, b))
        if q not in mid:
            r = (rec[a] + rec[b]) / 2; r[3:6] /= np.linalg.norm(r[3:6]); w = {}
            for v in (a, b):
                for j, x in zip(np.rint(rec[v, 13:17]).astype(int), rec[v, 17:21]): w[j] = w.get(j, 0) + x / 2
            t = sorted(w.items(), key=lambda e: -e[1])[:4]; t += [(t[0][0], 0.)] * (4 - len(t)); sm = sum(e[1] for e in t); r[13:17] = [e[0] for e in t]; r[17:21] = [e[1] / sm for e in t]; mid[q] = len(rec) + len(add); add.append(r)
        return mid[q]
    for t, zz in zip(T.tolist(), z.tolist()):
        h = [int(E(t[i], t[(i + 1) % 3])) in ed for i in range(3)]; c = sum(h)
        if c == 0: new = [t]
        elif c == 3: a, b, c_ = (m_(t[i], t[(i + 1) % 3]) for i in range(3)); new = [[t[0], a, c_], [a, t[1], b], [c_, b, t[2]], [a, b, c_]]
        elif c == 1: i = h.index(True); a, b, c_ = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; q = m_(a, b); new = [[a, q, c_], [q, b, c_]]
        else: i = h.index(False); a, b, c_ = t[i], t[(i + 1) % 3], t[(i + 2) % 3]; q, r = m_(b, c_), m_(c_, a); new = [[a, b, q], [a, q, r], [r, q, c_]]
        out += new; oz += [zz] * len(new)
    return np.concatenate([rec, np.array(add)]) if add else rec, np.array(out), np.array(oz)


def snap(V, T, phi, fixed):
    """phi = 0 인 선 위로 가까운 점을 옮김 → 그 선에서 빛깔을 갈라도 삼각형 톱니가 안 보임. fixed: 안 옮길 점 → (새 자리, 선 위의 점들)"""
    key = np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); n = key.max() + 1; P = np.zeros((n, 3)); P[key] = V; f = np.zeros(n); f[key] = phi; fx = np.zeros(n, bool); np.logical_or.at(fx, key, fixed)
    E = np.unique(np.sort(np.concatenate([key[T[:, [0, 1]]], key[T[:, [1, 2]]], key[T[:, [2, 0]]]]), axis=1), axis=0); a, b = E.T; k = (f[a] * f[b] < 0) & (np.linalg.norm(P[a] - P[b], axis=1) < .006); a, b = a[k], b[k]; t = f[a] / (f[a] - f[b])
    mv = np.where((t < .5) & ~fx[a] | fx[b], a, b); ot = np.where(mv == a, b, a); tt = np.where(mv == a, t, 1 - t); k = ~fx[mv]; mv, ot, tt = mv[k], ot[k], tt[k]; o = np.argsort(-tt); X = P.copy(); X[mv[o]] = P[mv[o]] + (P[ot[o]] - P[mv[o]]) * tt[o][:, None]; on = np.abs(f) < 1e-9; on[mv] = True; return X[key], on[key] | fixed


def lips():
    """mouth_corner 다음: 둥근 볼살 둘과 작은 턱을 입체로 (사진: 입은 볼살 아랫면의 부드러운 그늘, 양 끝은 위로 말려 볼 털 속으로). 입 안쪽은 털 없는 분홍 구역으로 옮겨 벌려도 매끈하게"""
    import mouth_corner as MC
    path = os.path.join(MODEL, 'cat.bin'); raw = open(path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]; nv, nt = m['nv'], m['nt']
    rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); V, N = rec[:, :3].copy(), rec[:, 3:6].copy()
    J = [j['n'] for j in m['joints']].index('jaw'); w = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == J)).sum(1); z = np.repeat(np.arange(len(m['zones'])), m['zones'])
    xs = np.arange(0, .0165, .0004); L = MC.lip_line(V, T, w, m, xs); ok = ~np.isnan(L); L = np.interp(xs, xs[ok], L[ok]); V0 = V.copy(); ax = np.abs(V[:, 0]); lx = np.interp(ax, xs, L); y0 = L[0]
    skin = V[:, 2] > np.where(w > .5, .150, .160)
    inside = np.zeros(nv, bool); inside[T[z == m['mouthZone']]] = True
    # 볼살: 양쪽에 둥근 언덕 (아랫면이 입 선까지 가파르게 말려 들어감)
    yc = y0 + PAD[1]; dx = (ax - PAD[0]) / PAD[2]; ry = np.where(V[:, 1] > yc, PAD[3], np.maximum(yc - lx + PAD[4], .003)); dyy = (V[:, 1] - yc) / ry; r2u = dx ** 2 + np.where(V[:, 1] > yc, dyy ** 2, .35 * dyy ** 2)
    dome = np.sqrt(np.clip(1 - dx ** 2, 0, 1)) * np.where(V[:, 1] > yc, np.clip(1 - dyy ** 2, 0, 1) ** 1.2, np.clip(1 - np.abs(dyy) ** 3, 0, 1) ** .5); dome *= ss(np.hypot(V[:, 0] / .0088, (V[:, 1] - m['nose'][1]) / .0062), .75, 1.15)
    up = (w < .5) & skin & ~inside; V[:, 2] += np.where(up, PAD[5] * dome, 0)
    # 턱: 볼살보다 조금 뒤에 있는 작고 둥근 공
    r2 = (V[:, 0] / CHIN[1]) ** 2 + ((V[:, 1] - y0 - CHIN[0]) / CHIN[2]) ** 2; zt = CHIN[3] + CHIN[4] * np.sqrt(np.clip(1 - r2, 0, 1)); dn = (w >= .5) & skin & ~inside & (r2 < 1); V[:, 2] = np.where(dn, np.maximum(V[:, 2], zt), V[:, 2])
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); near = (V[:, 2] > .148) & (ax < .021) & (np.abs(V[:, 1] - y0) < .017); rl = np.sqrt(r2); mk = np.where(w > .5, np.where(V[:, 1] > y0 + CHIN[0], 1 - ss(rl, .85, 1.02), 1 - ss(rl, .62, .92)), 1 - ss(np.sqrt(r2u), .75, 1.0)); mk = mk * (1 - .75 * (w < .5) * ss(ax, .0115, .0175)); mk = np.maximum(mk, (np.abs(V[:, 1] - lx) < .0016) * (1 - ss(ax, .010, .0145))); k = near * mk; N = N * (1 - k[:, None]) + n1 * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    k = .92 * ss(ax, .0165, .025) * (1 - ss(ax, .052, .064)) * ss(V[:, 2], .095, .115) * ss(V[:, 1], .172, .182) * (1 - ss(V[:, 1], .206, .216)); o = V - [0, .184, .085]; o /= np.linalg.norm(o, axis=1, keepdims=True); o[:, 1] = np.maximum(o[:, 1], -.02); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)      # 볼과 주둥이 사이 골이 검은 주름으로 보이지 않게
    lip = {e[0]: e[1] for e in m['zoneShade'] if len(e) < 4}; z = np.array([lip.get(q, q) for q in z.tolist()]); c = V[T].mean(1); cx = np.abs(c[:, 0]); dl = np.sqrt((cx[:, None] - xs) ** 2 + (c[:, 1][:, None] - L) ** 2).min(1)
    nt_ = (c[:, 2] > .140) & (cx < .024) & (np.abs(c[:, 1] - y0) < .022); hid = hidden(V, T, nt_) & (z < 5) & (dl < .009) & (cx < .0165) | (z == m['mouthZone'])
    # 안·밖 경계를 점마다의 값으로 고르게 편 다음 그 선에 점을 맞춤 → 벌렸을 때 가장자리가 톱니가 아니라 한 줄
    key = np.unique(np.round(V0 / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); n_ = key.max() + 1; kt = key[T]; f = np.where(hid, 1., -1.); a2 = np.linalg.norm(np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]), axis=1) + 1e-9
    for _ in range(5):
        q, r = np.zeros(n_), np.zeros(n_)
        for i in range(3): np.add.at(q, kt[:, i], f * a2); np.add.at(r, kt[:, i], a2)
        fv = q / r; f = np.where(z == m['mouthZone'], 1., fv[kt].mean(1))
    g0 = np.zeros(n_); g0[key] = SIDE * ss(ax, .0035, .0055) * (1 - ss(ax, .0125, .015)) * ss(w, .05, .3) * ss(V[:, 2], .166, .169); fv = np.where(fv > -.98, fv + g0, fv)      # 입 안쪽 옆에 남은 흰 조각(깨진 이빨처럼 보임)까지 분홍 살로
    fx = np.zeros(nv, bool); near2 = near & (ax < .0175); X, on = snap(V, T, np.where(near2, fv[key], -1.), ~near2); V = X; fk = np.zeros(n_); fk[key] = np.where(on & near2, 0., fv[key]); hid = (fk[kt].sum(1) > 0) & (z < 5) & nt_ & (cx < .0175); z = np.where(hid, m['mouthZone'], z); c = V[T].mean(1)
    # 그늘진 선: 볼살이 만나는 가운데(인중)와 입 선 바로 곁만 아주 옅게
    yn = min(m['noseMesh']['p'][1::3]); ph = np.where((c[:, 1] > y0 - .0005) & (c[:, 1] < yn + .001), cx, 9.); z = np.where((z < 5) & nt_ & ((ph < .0006) | (dl < .0006) & (cx < .010)), 8, np.where((z < 5) & nt_ & (dl < np.where(cx < .0105, .0012, .0013 - .12 * np.maximum(cx - .0105, 0))) & (cx < ENDX), 10, z))      # 끝까지 선으로 이어 입꼬리가 살짝 올라가 보이게 (그늘에만 기대면 빛에 따라 처져 보임)
    mw = w[T].mean(1); z = np.where((z < 5) & nt_ & (mw > .10) & (mw < .90) & (dl < .0045) & (cx < .0075) & (cx > .004), 8, z)      # 두 입술을 잇는 살
    z = np.where(((z == 8) | (z == 10)) & (mw > .9) & (cx < LOWX[1]), 0, z)      # 볼살 뒤로 올라온 아랫입술은 털빛 그대로 (벌렸을 때 어두운 띠로 보이지 않게)
    sh = {6: LIPA[0], 7: LIPA[0], 8: LIPA[1], 9: LIPA[1], 10: LIPA[2], 11: LIPA[2]}; m['zoneShade'] = [[e[0], e[1], sh[e[0]]] if len(e) < 4 else e for e in m['zoneShade']]
    d = np.sqrt((ax[:, None] - xs) ** 2 + (V[:, 1][:, None] - L) ** 2).min(1); k = near & (d < .013); fl = np.where(w > .5, .0008 + .28 * np.maximum(d - .001, 0), .0010 + .30 * np.maximum(d - .001, 0)) + 9 * np.maximum(d - .0085, 0) + .55 * np.maximum(ax - .0105, 0) + .30 * np.maximum(ax - .0140, 0); rec[:, 11] = np.where(k, np.minimum(rec[:, 11], fl), rec[:, 11])
    ch = (w >= .5) & skin & (r2 < 1.7); rec[:, 11] = np.where(ch, np.minimum(rec[:, 11], .0035 + .03 * np.maximum(np.sqrt(r2) - .9, 0)), rec[:, 11]); e = np.zeros(nv, bool); e[T[hid]] = True; rec[:, 11] = np.where(e, np.minimum(rec[:, 11], .0007), rec[:, 11])
    # 입 안 살을 뒤로: 앞에 분홍 막이 쳐져 목구멍이 검은 점으로 비치던 것 → 안쪽 어두운 벽·입천장·혀가 보이게
    q, r_ = np.zeros(n_), np.zeros(n_); mz = z == m['mouthZone']
    for i in range(3): np.add.at(q, kt[mz, i], 1); np.add.at(r_, kt[:, i], 1)
    b = (q > 0) & (q == r_); V = V.copy(); V[b[key], 2] -= .016
    # 입 바닥 살: 다문 입의 w 를 따라 가운데가 솟아 벌리면 세로로 접힌 혀처럼 보이던 것 → 가운데가 얕게 팬 매끈한 바닥, 그 위에 넓고 끝이 둥근 진짜 혀
    fb = b[key] & (w > .5); fy = .1852 + .0016 * (V[:, 0] / .006) ** 2; V[:, 1] = np.where(fb, np.minimum(V[:, 1], fy), V[:, 1]); o = np.stack([-V[:, 0] * 45, np.full(nv, .9), np.full(nv, .45)], 1); N = np.where(fb[:, None], o / np.linalg.norm(o, axis=1, keepdims=True), N)
    m['tongue'], m['tongueS'] = [0., .1884, .1606], list(TONGUE)
    f0 = np.unique(key, return_index=True)[1]; W = V[f0[key]]; q = np.linalg.norm(W - V, axis=1); print('어긋난 짝', int((q > 1e-7).sum()), float(q.max() * 1e3)); V = W      # 무늬 이음매의 짝은 늘 같은 자리
    # 입꼬리 옆과 볼 옆: 좁은 자리에서 법선이 옆을 보아, 앱의 옆빛에 흰 얼룩으로 튀던 것 (앱 화면 53077807706) → 둘레 법선으로 고르게
    d = np.hypot((ax - .0180) / .0090, (V[:, 1] - y0 + .0015) / .0110); kn = .92 * (1 - ss(d, .55, 1.05)) * (V[:, 2] > .135); d = np.hypot((ax - .050) / .016, (V[:, 1] - .190) / .030); kn = np.maximum(kn, .8 * (1 - ss(d, .6, 1.05)) * (V[:, 2] > .05) * (ax > .03)); kn = kn * ~e_in(key, T, z, m, n_)
    i_ = np.nonzero(kn > .01)[0]; u0 = np.unique(key, return_index=True)[1]; u0 = u0[~e_in(key, T, z, m, n_)[u0] & (V[u0, 2] > .04)]; N2 = N.copy()
    for i in i_:
        sg = .0065 if ax[i] < .03 else .0100; g = np.exp(-((V[u0] - V[i]) ** 2).sum(1) / (2 * sg * sg)) * ((N[u0] @ N[i]) > -.3); N2[i] = (N[u0] * g[:, None]).sum(0)
    N2 /= np.maximum(np.linalg.norm(N2, axis=1, keepdims=True), 1e-9); N = N * (1 - kn[:, None]) + N2 * kn[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    # 벌린 입이 네모가 아니라 둥근 세모로: 아랫입술이 가운데는 다 내려가고 입꼬리 쪽은 덜 내려감 (턱 뼈 몫을 양옆으로 갈수록 머리 뼈로)
    H = [j['n'] for j in m['joints']].index('head'); g = 1 - JAWR * ss(np.abs(W[:, 0]), .0040, .0150) * (1 - ss(np.abs(W[:, 0]), .021, .028)) * ss(W[:, 2], .128, .146) * ss(W[:, 1], y0 - .024, y0 - .012); bi = np.rint(rec[:, 13:17]).astype(int); bw = rec[:, 17:21]
    for i in np.nonzero((g < .999) & (w > .01))[0]:
        a = np.nonzero(bi[i] == J)[0]
        if not len(a): continue
        hs = np.nonzero(bi[i] == H)[0]; q = hs[0] if len(hs) else int(np.argmin(bw[i])); q = q if q != a[0] else None
        if q is None: continue
        if not len(hs): bw[i, a[0]] += bw[i, q]; bw[i, q] = 0; bi[i, q] = H
        d_ = bw[i, a].sum() * (1 - g[i]); bw[i, a] *= g[i]; bw[i, q] += d_
    rec[:, 13:17], rec[:, 17:21] = bi, bw
    # 아랫입술 가운데 봉우리를 낮춤 (벌렸을 때 혀 앞에 뾰족하게 솟던 것) · 입 안 살의 가장자리 점은 따로 두어 입술 빛 굴곡이 살에 주름으로 번지지 않게
    e = np.zeros(n_, bool); e[kt[mz]] = True; e2 = np.zeros(n_, bool); e2[kt[~mz]] = True; rim = (e & e2)[key] & (w > .5) & (V[:, 2] > .160) & (ax < .0095); tg = np.minimum(np.interp(ax, xs, L), y0 - LOWC); tg = tg + np.maximum(y0 + LOWC - tg, 0) * (1 - ss(ax, *LOWX)); V[:, 1] = np.where(rim, tg, np.where((w > .5) & (V[:, 2] > .160) & (ax < .0095), np.minimum(V[:, 1], tg), V[:, 1]))      # 아랫입술 가장자리를 한 줄 매끈한 곡선에 맞춤
    k = (w > .5) & (V[:, 2] > .160) & (V[:, 1] > y0 - .0050) & (ax < .0095) & ~b[key]; kn = k * .9 * (1 - ss(ax, .0060, .0095)); o = np.stack([V[:, 0] * 30, np.full(nv, -.60), np.ones(nv)], 1); N = N * (1 - kn[:, None]) + o / np.linalg.norm(o, axis=1, keepdims=True) * kn[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)      # 올린 가운데가 옆빛에 흰 줄로 튀지 않게
    rec[:, :3], rec[:, 3:6] = V, N; jz = np.nonzero(mz & (w[T].mean(1) > .5))[0]; u_, iv = np.unique(T[jz], return_inverse=True); ad = rec[u_].copy(); o = np.stack([-ad[:, 0] * 45, np.full(len(ad), .9), np.full(len(ad), .45)], 1); ad[:, 3:6] = o / np.linalg.norm(o, axis=1, keepdims=True); T = T.copy(); T[jz] = iv.reshape(-1, 3) + len(rec); rec = np.concatenate([rec, ad])
    o = np.argsort(z, kind='stable'); m['zones'] = np.bincount(z, minlength=len(m['zones'])).tolist(); rec, T = big_mouth.make(rec, T[o], z[o], m, xs, L, y0, H, J); rec, T = grounds(m, rec, T); write(path, raw, m, rec, T); print('입: 안쪽으로 옮긴 삼각형', int(hid.sum()), '선', [m['zones'][q] for q in (8, 10)], '모두', nt)


def hidden(V, T, near, eps=.0004):
    """다문 입에서 앞·옆 어디서도 안 보이는 삼각형 (입 안쪽)"""
    k = np.nonzero(near)[0]; A = V[T[k]]; seen = np.zeros(len(k), bool); h = .00035
    for az in (-70, -50, -30, -12, 0, 12, 30, 50, 70):
        for el in (-28, -8, 12, 32):
            a, e = np.radians(az), np.radians(el); f = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)]); r = np.cross([0, 1, 0], f); r /= np.linalg.norm(r); u = np.cross(f, r)
            P = np.stack([A @ r, A @ u, A @ f], -1); o = P[..., :2].min((0, 1)); G = np.ceil((P[..., :2].max((0, 1)) - o) / h).astype(int) + 2; Z = np.full(G, -9.); I = np.full(G, -1)
            for i, t in enumerate(P):
                q = (t[:, :2] - o) / h; ar = (q[1, 0] - q[0, 0]) * (q[2, 1] - q[0, 1]) - (q[2, 0] - q[0, 0]) * (q[1, 1] - q[0, 1])
                if ar < 1e-6: continue
                a0, b0 = np.maximum(np.floor(q.min(0)).astype(int), 0); a1, b1 = np.ceil(q.max(0)).astype(int) + 1; X, Y = np.meshgrid(np.arange(a0, a1), np.arange(b0, b1), indexing='ij')
                w0 = ((q[1, 0] - X) * (q[2, 1] - Y) - (q[2, 0] - X) * (q[1, 1] - Y)) / ar; w1 = ((q[2, 0] - X) * (q[0, 1] - Y) - (q[0, 0] - X) * (q[2, 1] - Y)) / ar; w2 = 1 - w0 - w1
                c = (w0 >= 0) & (w1 >= 0) & (w2 >= 0); z = w0 * t[0, 2] + w1 * t[1, 2] + w2 * t[2, 2]; c &= z > Z[a0:a1, b0:b1]; Z[a0:a1, b0:b1][c] = z[c]; I[a0:a1, b0:b1][c] = i
            n = np.bincount(I[I >= 0], minlength=len(k)); seen |= n >= 1
    key = np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); a2 = np.linalg.norm(np.cross(A[:, 1] - A[:, 0], A[:, 2] - A[:, 0]), axis=1); f = np.where(seen, -1., 1.)
    for _ in range(4):                                                    # 이웃 넓이의 다수를 따름 (얇은 조각이 톱니로 남지 않게)
        q, r = np.zeros(key.max() + 1), np.zeros(key.max() + 1)
        for i in range(3): np.add.at(q, key[T[k, i]], f * a2); np.add.at(r, key[T[k, i]], a2)
        f = np.sign((q / np.maximum(r, 1e-15))[key[T[k]]].sum(1) + .8 * f)
    out = np.zeros(len(T), bool); out[k] = f > 0; return out


def big_ears(m, V, N, T, ear, up=1.10, wide=1.16, out=.008):
    """귀를 위로 크게 (사진: 귀 높이가 눈 사이의 .85)"""
    X = V.copy()
    for s, e in ((1, ear == 1), (-1, ear == 2)):
        base = np.array([s * .034, .236, .119]); tip = np.array([s * .050, .270, .128]); u = tip - base; u /= np.linalg.norm(u); q = V[e] - base; a = q @ u; r = q - a[:, None] * u; k = ss(a, 0., .012); H = a.max(); fr = np.array([s * .42, .10, 1.]); fr -= fr @ u * u; fr /= np.linalg.norm(fr); b = np.cross(u, fr); w = r @ b
        h = np.linspace(0, H, 12); lo = np.array([w[np.abs(a - t) < .0035].min(initial=0) for t in h]); hi = np.array([w[np.abs(a - t) < .0035].max(initial=0) for t in h]); hw = np.convolve(np.pad((hi - lo) / 2, 1, 'edge'), [.25, .5, .25], 'valid'); W0 = np.interp(.22 * H, h, hw) * wide * 1.36
        t = np.clip(a / H, 0, 1); f = 1 + (np.clip(W0 * (1 - .86 * t ** 2.4) / np.maximum(np.interp(a, h, hw), .0015), .34, 2.0) - 1) * k      # 옆선을 곧고 살짝 볼록한 세모로 (잘록하거나 끝이 넓지 않게)
        X[e] = base + (np.where(a > 0, a * up, a))[:, None] * u + r + b * (w * (f - 1))[:, None] - fr * ((r @ fr) * .25 * k * ss(t, .6, 1.))[:, None] + np.array([s * out, 0, 0]) * ss(a, 0, .035)[:, None]
    n0, n1 = EL._vnormals(V, T), EL._vnormals(X, T); e = ear > 0; N = N.copy(); N[e] += n1[e] - n0[e]; return X, N / np.linalg.norm(N, axis=1, keepdims=True)


LD0 = EL.lid_dist


def rim_dist(sp, P):
    """눈 테까지의 거리를 눈꼬리·눈구석 쪽에서 늘려, 띠가 양끝에서 가늘어지게 (감은 눈이 네모난 띠가 아니라 가는 초승달 선)"""
    q = np.min([np.where(np.sign(P[:, 0]) == s, np.abs(EL._to_eye(P, sp, s)[:, 0]) / sp['kx'], 9) for s in (1, -1)], 0); out = np.full(len(P), 9.); ztop = .68 * sp['es'][2] + EL.LID_GAP + .1
    for s in (1, -1):                                                      # 실제 눈 구멍 꼴(rim_r)에서 잼 — 타원으로 재면 위가 납작한 눈에서 띠 굵기가 들쭉날쭉
        Q = EL._to_eye(P, sp, s); r = np.hypot(Q[:, 0], Q[:, 1]); d = r - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s * Q[:, 0])); out = np.minimum(out, np.where((Q[:, 2] > -.6) & (Q[:, 2] < ztop) & (np.sign(P[:, 0]) == s), np.maximum(d, 0), 9.))
    return out / (.56 + .44 * (1 - ss(q, .50, 1.0)))


def round_eyes(m, V, N, T, ear, alm):
    """눈 구멍을 둥글게: 지금 가장자리(alm)의 점을 같은 각의 새 가장자리로, 바깥으로 갈수록 덜 (eye_almond.fix 와 같은 방식). 눈알·기울기는 그대로"""
    s0 = m['lids']['spec']; s0['es'] = [q * EYEK for q in s0['es']]; m['eyeShape'] = [round(q * EYEK, 6) for q in m['eyeShape']]; oa = s0['alm']; s0['alm'] = [oa[0] / EYEK, oa[1] / EYEK, oa[2] / EYEK] + oa[3:]; sp = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); new = dict(sp, alm=alm, kx=alm[0], ky=max(alm[1], alm[2]), tilt=TILT, bow=BOW, doze=1, lead=LEAD); m['eyeTilt'] = TILT; V0 = V.copy(); V = V.copy(); N = N.copy()
    fr = lambda r: .6 * np.sqrt(np.clip(1 - r * r, 0, None)) * sp['es'][2]
    for s in (1, -1):
        Q = EL._to_eye(V0, sp, s); x, y = s * Q[:, 0], Q[:, 1]; rho = np.hypot(x, y); th = np.arctan2(y, x); r0 = EL.rim_r(sp['alm'], th); r1 = EL.rim_r(alm, th); w = 1 - EL.ss(rho, r0, np.maximum(r0 + .8, 1.8))
        rn = np.where(rho < r0, rho * r1 / r0, rho + (r1 - r0) * w); dz = fr(np.minimum(r1, .985)) - fr(np.minimum(r0, .985)); zin = np.clip((Q[:, 2] + .05) / .45, 0, 1)
        sel = (np.sign(V0[:, 0]) == s) & (rho < 3.) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.2) & (ear == 0) & (N[:, 2] > -.5)
        q_ = np.stack([s * rn * np.cos(th), rn * np.sin(th), Q[:, 2] + dz * np.where(rho < r0, zin, w)], 1); wt = np.where(rho < r0, 1., w)[:, None]; X = EL._from_eye(q_, sp, s) * (1 - wt) + EL._from_eye(q_, new, s) * wt; V[sel] = X[sel]
    n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = np.linalg.norm(V - V0, axis=1) > 1e-7; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    fx = np.zeros(len(V), bool); fr_ = (V[:, 2] > .13) & (ear == 0)
    # 눈 구멍 가장자리: 점을 매끈한 테 선 위로 옮겨, 눈알과 만나는 안쪽이 톱니가 아니라 한 줄
    def hole(P): return np.min([np.where(np.sign(P[:, 0]) == s, (lambda q: np.hypot(q[:, 0], q[:, 1]) / EL.rim_r(alm, np.arctan2(q[:, 1], s * q[:, 0])))(EL._to_eye(P, new, s)) - 1, 9.) for s in (1, -1)], 0)      # 실제 눈 구멍 꼴에 맞춤 (전엔 타원이라 위가 납작한 눈에서 눈구석 점이 어긋나 톱니)
    h = hole(V); V, on = snap(V, T, np.where(fr_ & (np.abs(h) < .5), h, 1.), ~(fr_ & (np.abs(h) < .5))); fx = on & fr_ & (np.abs(hole(V)) < .02); V[fx, 2] += .0005
    h = hole(V)                                                           # 구멍 바깥 살은 늘 눈알보다 앞 (홍채가 눈꺼풀 위로 톱니처럼 비어져 나오던 것)
    for s in (1, -1):
        Q = EL._to_eye(V, new, s); rho = np.hypot(Q[:, 0], Q[:, 1]); k = fr_ & (np.sign(V[:, 0]) == s) & (h > -.02) & (rho < 1.08) & (Q[:, 2] > -.6); Q[:, 2] = np.where(k, np.maximum(Q[:, 2], fr(np.minimum(rho, 1)) + .055 * (1 - ss(rho, 1., 1.08))), Q[:, 2]); V[k] = EL._from_eye(Q, new, s)[k]
    for b in RIM: d = rim_dist(new, V); V, fx = snap(V, T, np.where(fr_ & (d < 1.), d - b, 1.), fx | (np.abs(d) < .03) & fr_)
    m['lids'] = EL.lid_morph(V, N, T, np.where(ear > 0, 1, 0), new); m['eyeGaze'] = [round(float(q), 6) for q in EF.gaze_mid(new) + np.array([0, .14, 0])]
    f = lambda a: 'x'.join('%.1f' % (1e3 * v) for v in (2 * a[0] * sp['es'][0] * sp['R'], (a[1] + a[2]) * sp['es'][1] * sp['R'])); print('눈 구멍 mm', f(sp['alm']), '→', f(alm)); return V, N


def lid_band(m, V, N, T):
    """눈꺼풀 가장자리 흐린 띠를 새 눈 구멍에 맞춰 다시 정함 (폭은 조금 좁게, 사진처럼 가늘고 짙게)"""
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); sh = [[e[0], 0 if e[1] == 4 else e[1]] + e[2:] for e in m['zoneShade']]; z = np.where(z == 4, 0, z); c = V[T].mean(1); z = np.where((z > 0) & (z < 4) & (c[:, 2] > .03) & (c[:, 1] < .212), 0, z)      # 가슴·볼은 모두 흰 털 (긴 털에 은빛 삼각형 하나가 섞이면 회색 조각으로 보임) · 크림 구역(4)은 흰 털과 한 구역으로 (그리는 묶음 줄이기)
    # 은빛(구역 1~3)을 등·꼬리 쪽으로 서서히: 구역이 뚝 바뀌면 어깨에 각진 이음 자국이 보임 → 매끈한 값에 삼각형마다 조금씩 흩은 단계
    nm = N[T].mean(1); body = z < 4; s = 3 * ss(-c[:, 2], -.010, .085) * ss(c[:, 1] + .05 * nm[:, 1], .085, .165) * (c[:, 2] < .09) * (1 - (c[:, 2] < -.02) * (1 - ss(c[:, 1], .120, .155)) * ss(np.abs(c[:, 0]), .018, .034))      # 허벅지엔 은빛 없음: 엎드리면 털끝이 보는 쪽을 향해 은빛이 얼룩으로 보임
   
    ax, y = np.abs(c[:, 0]), c[:, 1]; fc = (c[:, 2] >= .09)
    st = np.exp(-((ax - .0125) / .0050) ** 2); fore = 4.2 * ss(y, .217, .229) * (.55 + .45 * np.minimum(st, 1)) * (1 - ss(ax, .022, .034)); bridge = 3.2 * np.exp(-((ax - .0100) / .0050) ** 2) * ss(y, .202, .208) * (1 - ss(y, .219, .227)); chk = 2.6 * np.exp(-((ax - .040) / .009) ** 2) * np.exp(-((y - .203 + .25 * (ax - .040)) / .007) ** 2)      # 사진 1: 이마의 옅은 줄 · 콧등 옆 · 눈 밑 볼
    s = np.maximum(s, np.maximum(fore, np.maximum(bridge, chk)) * fc); rnd = np.random.default_rng(3).random(len(T)); z = np.where(body, np.clip(np.floor(s + np.where(fc, .35 + .3 * rnd, rnd)), 0, np.where(fc, 4, 3)).astype(int), z)
    old = [e for e in sh if len(e) > 3 and e[3] == 1]; keep = [e for e in sh if e not in old]
    for e in old: z = np.where(z == e[0], e[1], z)
    n = max([e[0] for e in keep] + [m['mouthZone']]) + 1; b = EL.LID_BANDS, EL.LID_AMT; EL.LID_BANDS, EL.LID_AMT = RIM, (.74, .42, .15); sp = m['lids']['spec']
    EL.lid_dist = rim_dist; z, new = EL.lid_zones(dict(sp, eye=np.array(sp['eye']), es=np.array(sp['es'])), V, T, z, n, keep=(m['mouthZone'],)); EL.lid_dist = LD0; EL.LID_BANDS, EL.LID_AMT = b; m['lidRGB'] = [.20, .16, .145]
    m['zoneShade'] = keep + new; o = np.argsort(z, kind='stable'); m['zones'] = np.bincount(z, minlength=n + len(new)).tolist(); return T[o]


def ear_pink(V, ear):
    """귀 안 분홍 짙기 (자리만으로 정함): 귀 윤곽보다 조금 안쪽의 세모, 가운데 1 → 테두리 0"""
    q = np.full(len(V), -1.)
    for g in (1, -1):
        e = ear == (1 if g == 1 else 2); base = np.array([g * .034, .240, .121]); u = np.array([g * .020, .0385, .0095]); H = np.linalg.norm(u); u /= H; fr = np.array([g * .42, .10, 1.]); fr -= fr @ u * u; fr /= np.linalg.norm(fr); b = np.cross(u, fr); d = V[e] - base; a, w = d @ u, d @ b
        n = 9; h = np.linspace(-.002, H, n); lo = np.array([w[np.abs(a - t) < .004].min(initial=0) for t in h]); hi = np.array([w[np.abs(a - t) < .004].max(initial=0) for t in h]); c = np.interp(a, h, (lo + hi) / 2); r = np.maximum(np.interp(a, h, (hi - lo) / 2), .002)
        q[e] = 1 - ((np.abs(w - c) / (r * .90)) ** 2.2 + (np.maximum(a, 0) / (H * .90)) ** 3.2)
    return q


def ear_zones(m, V, N, T, ear, L):
    """귀 안 연분홍 구역 (맨 끝에 셋 더함)"""
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); c = ear[T].min(1) > 0; s = np.where(ear[T[:, 0]] == 1, 1., -1.); fr = np.stack([s * .42, np.full(len(T), .1), np.ones(len(T))], 1); fr /= np.linalg.norm(fr, axis=1, keepdims=True)
    inn = c & ((N[T].mean(1) * fr).sum(1) > .10); q = ear_pink(V, ear)
    lv = np.digitize(q[T].mean(1), EARQ); n0 = len(m['zones']); z = np.where(inn & (lv > 0), n0 + lv - 1, z); o = np.argsort(z, kind='stable')
    m['furVol']['earZones'] = [n0, n0 + 1, n0 + 2]; m['zones'] = np.bincount(z, minlength=n0 + 3).tolist(); return T[o]


def main(src=None):
    path = os.path.join(MODEL, 'cat.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('furVol'): print('이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); gp = np.arange(0, nv, max(1, nv // 400)); m['gp'] = rec[gp][~legear(m, rec[gp]), :3].round(6).tolist()
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); eye = np.array(m['eye']); mo = np.array(m['mouth'])
    sp0 = m['lids']['spec']; sp0 = dict(sp0, eye=np.array(sp0['eye']), es=np.array(sp0['es']))
    def by_eye(c, hi): return np.min([np.where(np.sign(c[:, 0]) == s, np.linalg.norm(EL._to_eye(c, sp0, s)[:, :2], axis=1), 9) for s in (1, -1)], 0) < hi
    rec, T, z = finer(rec, T, z, lambda c: (c[:, 2] > .13) & ((by_eye(c, 1.22) & ~by_eye(c, .80)) | ((np.abs(c[:, 0]) < .018) & (c[:, 1] > .173) & (c[:, 1] < .1975) & (c[:, 2] > mo[2] - .008))))      # 눈 테·입 둘레를 잘게: 빛깔이 삼각형 톱니로 보이던 것
    rec, T, z = finer(rec, T, z, lambda c: (np.abs(c[:, 0]) < .0165) & (np.abs(c[:, 1] - .1885) < .0045) & (c[:, 2] > mo[2] - .002), .0016)      # 입 가장자리는 한 번 더
    rec, T, z = finer(rec, T, z, lambda c: (c[:, 2] > .13) & by_eye(c, 1.02) & ~by_eye(c, .50), .0012)      # 눈 구멍 둘레는 한 번 더: 눈알과 만나는 선이 톱니로 보이던 것
    rec, T, z = finer(rec, T, z, lambda c: (c[:, 1] > .238) & (np.abs(c[:, 0]) > .024) & (c[:, 2] > .100), .0052)      # 귀 안 분홍 선
    rec, T, z = finer(rec, T, z, lambda c: (c[:, 1] > .200) & (c[:, 1] < .246) & (np.abs(c[:, 0]) < .030) & (c[:, 2] > .125) & ~by_eye(c, 1.3), .0070)      # 이마 은빛 줄
    rec, T, z = finer(rec, T, z, lambda c: (np.abs(c[:, 0]) > .0085) & (np.abs(c[:, 0]) < .0205) & (np.abs(c[:, 1] - .1862) < .0050) & (c[:, 2] > .146), .0021)      # 좁힌 입꼬리 둘레 (벌린 입이 각지지 않게)
    o = np.argsort(z, kind='stable'); T = T[o]; m['zones'] = np.bincount(z, minlength=len(m['zones'])).tolist(); nv, nt = len(rec), len(T); print('잘게: 삼각형', nt)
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
    lo = .030 - .045 * ss(y, .148, .168); k = .85 * ss(z, lo, lo + .040) * ss(y, .095, .125) * (1 - ss(y, .192, .206) * ss(z, .06, .09)) * (1 - ss(y, .200, .225)) * (ear == 0); o = V - [0, .168, .010]; o /= np.linalg.norm(o, axis=1, keepdims=True); o[:, 1] = np.maximum(o[:, 1], -.12 - 2.2 * np.maximum(.165 - y, 0)); o /= np.linalg.norm(o, axis=1, keepdims=True); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    k = .8 * ss((bw * (bi == nm.index('jaw'))).sum(1), .3, .8) * ss(V[:, 2], .135, .155) * (N[:, 2] > -.2); o = np.stack([V[:, 0] * 25, (V[:, 1] - .190) * 8 - .05, np.ones(len(V))], 1); o /= np.linalg.norm(o, axis=1, keepdims=True); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True)      # 턱: 앞을 보는 둥근 면의 빛 (입 밑이 회색 줄로 보이던 것)
    m['nose'][1] = NOSE_Y; V, N = big_ears(m, V, N, T, ear); o = np.stack([np.sign(V[:, 0]) * .35, np.full(nv, .55), np.full(nv, .75)], 1); k = .85 * (1 - ss(V[:, 1], .240, .256)) * (ear > 0) * (N[:, 2] > -.3); N = N * (1 - k[:, None]) + o * k[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True); q = ear_pink(V, ear); fx = np.zeros(nv, bool)
    for b in EARQ: V, on = snap(V, T, np.where(ear > 0, q - b, -1.), fx | (ear == 0)); fx |= on
    V, N = round_eyes(m, V, N, T, ear, ALM); rec[:, :3], rec[:, 3:6] = V, N
    g = ss(V[:, 2], .02, .06) * ss(V[:, 1], .095, .12) * (1 - ss(V[:, 1], .176, .186)) * (ear == 0); N = N + (np.stack([clump(V, 2) * .22, clump(V, 1) * .20, np.zeros(nv)], 1)) * g[:, None]; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, 3:6] = N      # 다발마다 빛이 조금씩 다르게
    k = .55 * (1 - ss(V[:, 1], .030, .060)) * ss(N[:, 1], .0, .5); N = N.copy(); N[:, 1] -= k * .7; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, 3:6] = N      # 발등이 다리보다 튀게 희어 장화처럼 보이던 것
    k = .75 * ss(-V[:, 2], .105, .140) * ss(N[:, 1], -.9, .1); N = N.copy(); N[:, 1] += k * .9; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, 3:6] = N      # 꼬리 뿌리 쪽이 그늘져 그 앞 엉덩이 윤곽이 둥근 선으로 보이던 것
    L, lg, cb = fields(V, N, rec[:, 11], rec[:, 12], rec[:, 8:11], ear, jaw, m, (bw * np.isin(bi, [i for i, n in enumerate(nm) if n[:2] in ('FL', 'FR', 'HL', 'HR')])).sum(1))
    k = ss((bw * (bi == nm.index('jaw'))).sum(1), .03, .20) * (1 - ss(V[:, 1], .176, .184)) * (N[:, 2] > -.5); cb = cb * (1 - .55 * k)[:, None]; L = L * (1 - .30 * k)      # 턱을 벌리면 함께 도는 목 앞 털: 살 속으로 눕지 않게 조금 세움
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); lip = np.isin(z, [e[0] for e in m['zoneShade'] if len(e) < 4]); k = np.zeros(nv, bool); k[T[lip]] = True      # 입술 빛 구역 털은 짧게 (긴 털로 빛이 번지면 턱 밑에 회색 조각)
    L = np.where(k, np.minimum(L, np.minimum(rec[:, 11], .0035)), L)
    rec[:, 11], rec[:, 12], rec[:, 8:11] = L, lg, cb; rec[:, 6:8] *= m['uvTile'] / TILE; m['uvTile'] = TILE
    m['furVol'] = FV; T = lid_band(m, V, N, T); T = ear_zones(m, V, N, T, ear, L)
    FP.iris(m, *IRIS); FP.iris_round(m, IRISR, flat=True); FP.pupil(m, *PUPIL); m['eyeRGB'] = IRIS[1][1]; m['glint'] = GLINT; m['glintSoft'] = GLOW; m['eyeRGBYoung'] = [.33, .47, .66]; m['noseRGB'] = NOSE_RGB; m['lipRGB'] = LIP; m['zoneShade'] = [[e[0], e[1], round(e[2] * LIPK, 3)] if len(e) < 4 else e for e in m['zoneShade']]; c_ = np.array(m['nose'], float); k = (np.abs(V[:, 0]) < .003) & (np.abs(V[:, 1] - c_[1]) < .0025) & (V[:, 2] > c_[2] - .02); c_[2] = V[k, 2].max(); NM.put(m, 'cat', c_, V=V, fur=.4, **NOSE); nostril(m, c_)      # 콧구멍은 그물에 파인 구멍 (작업지시/코-방법.md)
    rec, T, m['zones'] = align(rec, T, m); rec, T = hairs(m, rec, T, nm)
    write(path, raw, m, rec, T); v, c = volume(); v.save(os.path.join(MODEL, 'cat_fur_v.png'), optimize=True); c.save(os.path.join(MODEL, 'cat_fur_c.png'), optimize=True)
    print('cat_fur_v.png', os.path.getsize(os.path.join(MODEL, 'cat_fur_v.png')) // 1024, 'KB')


# 앱(DogSkin.volMat)·도구가 읽는 값. blendFrom: 이 겹부터 투명 섞기 · droop: 처짐(바탕, 긴 털 몫) · root·tip: 뿌리·끝 털빛 · silver*: 털 끝 은빛
FV = {"tex": "cat_fur_v", "size": SIZE, "cols": COLS, "n": NSH - 1, "blendFrom": 5, "droop": [.22, .22], "keep": 1., "root": [.88, .865, .855], "tip": [1., .998, .995], "rootP": .45,
      "t": [.20, .90], "silver": [.64, .645, .665], "silverAt": .42, "silverAmt": [0., .17, .33, .49, .64], "spec": .10, "rough": .62,
      "earPink": [.95, .77, .76], "earAmt": [.35, .7, 1.], "earFade": [.35, 1.15]}
EARH = (62, 20, 0, 3, 22)                                             # 귀 하나에 심는 가닥 수: 안쪽 · 밑 · 바깥 모서리 · 끝 · 이마 끝
EARX = .010                                                          # 귀 털이 귀 옆으로 나오는 한도: 옆으로 누우면 그만큼 바닥에 묻힘
NECK = 0.                                                            # 목 옆을 넓히는 만큼
EARQ = (.10, .36, .64)                                                # 귀 안 분홍 세 단계
RIM = (.060, .110, .165)                                                     # 눈 테: 짙은 띠 · 옅은 띠의 바깥 끝
TILT = .18                                                          # 눈꼬리 들림 (0.14.94 까지 .19): 반쯤 감으면 노려보던 것
TONGUE = (.0052, .0015, .0100)                                      # 혀 반너비 · 반두께 · 반길이
LOWX = (.0030, .0088)                                               # 다문 입에서 아랫입술이 볼살 뒤로 숨는 너비
LOWC = .0003                                                         # 아랫입술 가운데를 낮추는 만큼 (다문 입의 그 자리는 wedge 가 채움)
ENDX = .0142
SIDE = .35
WEDGE = (.0062, .0040, .1700)                                       # 윗입술 쐐기: 반너비 · 아래로 · 가장 앞
JAWR = .78                                                          # 입꼬리 쪽 아랫입술이 덜 내려가는 만큼
LEAD = (-.45, .90, .95, .06)                                            # 반쯤 감을 때 윗눈꺼풀이 가운데보다 양끝에서 먼저 내려오는 몫 (eyelids.lid_time)
BOW = .18                                                           # 감은 눈 선이 처지는 만큼 (.24 는 반쯤 감았을 때 윗눈꺼풀이 곧아져 노려봄)
EYEK = 1.12                                                         # 눈알·홍채 크기
ALM = (.89, .665, .93, .05, .03, .44)                                  # 눈 구멍 (eyelids.rim_y) — 사진보다 조금 납작하게 (형선님)
IRIS = ([0, .30, .52, .74, .86, 1.], [(.27, .40, .34), (.38, .53, .43), (.51, .63, .46), (.69, .74, .48), (.75, .75, .47), (.16, .14, .09)], [(.24, .36, .52), (.30, .45, .64), (.38, .54, .73), (.52, .67, .83), (.60, .73, .86), (.13, .17, .24)], .08)      # 사진 1: 가운데 청록 → 바깥 노란 연두
GLOW = [[-.17, .22, .735, .215, .185, .97]]         # 가장자리가 흐린 반짝임: x · y · 앞 · 반너비 · 반높이 · 짙기 (사진 1: 동공 왼쪽 위에 걸친 창문 빛)
GLINT = [.16, .26, .68, .080]                                        # 눈 반짝임 점: x · y · 앞 · 크기 (눈알 반지름 몫, 두 눈 같은 쪽)
PUPIL = (.29, .61, .22)
IRISR = 11.7                                                         # 둥근 홍채 반지름 mm
LIP = [.22, .095, .09]; LIPK = 1.; LIPA = (.60, .30, .12); PAD = (.0092, .0046, .0124, .0062, .0004, .0025); CHIN = (-.0072, .0140, .0092, .1650, .0082)      # 볼살: 가운데 x, 입 선 위 y, 반너비, 위 반높이, 입 선 아래로 더, 높이 · 턱: 입 선 아래 y, 반너비, 반높이, 뒤, 앞으로
NOSE_RGB = [.92, .64, .58]; NOSE = dict(w=7.0, h=5.5, d=3.6, out=2.3); NOSE_Y = .1990                 # 사진: 눈 사이 1 에 견줘 코가 눈에서 .38 아래, 폭 .35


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


def nostril(m, c):
    """콧구멍 안의 검정이 코 가장자리까지 가는 골로 이어짐 (사진 1): 코 그물 점의 밝기만 낮춤"""
    q = m['noseMesh']; P = np.array(q['p']).reshape(-1, 3); u = np.abs(P[:, 0] - c[0]) / (NOSE['w'] * 1e-3); v = (P[:, 1] - c[1]) / (NOSE['h'] * 1e-3); a, b = np.array([.66, -.26]), np.array([1.02, -.20]); g = np.stack([u, v], 1) - a; t = np.clip(g @ (b - a) / ((b - a) @ (b - a)), 0, 1)
    d = np.linalg.norm((g - t[:, None] * (b - a)) * [1, .8], axis=1); k = (1 - ss(d, .03, .13)) * (.72 - .22 * t); q['s'] = [round(float(x), 3) for x in np.array(q['s']) * (1 - k)]


def hairs(m, rec, T, nm, seed=5):
    """진짜 가닥으로 심은 긴 털 (가늘고 끝이 뾰족한 세모 기둥): 귀 안쪽에서 바깥으로 쓸린 털이 분홍과 흰 테의 경계를 덮고, 귀 밑·바깥 모서리는 털에 묻히고, 이마 털이 귀 앞에서 칼로 자른 선으로 끝나지 않게.
    겹 털(부피)은 살 윤곽에서 납작하게 접혀 끝이 선이 되므로 숫자로는 안 됨 → 가닥은 그물로"""
    r = np.random.default_rng(seed); V, N = rec[:, :3], rec[:, 3:6]; bi, bw = np.rint(rec[:, 13:17]).astype(int), rec[:, 17:21]; R, F, nv = [], [], len(rec); dom = bi[np.arange(nv), bw.argmax(1)]; BOX = {nm.index(q): (V[dom == nm.index(q)].max(0) + [off, 9, 9], V[dom == nm.index(q)].min(0) - [off, 9, 9]) for q, off in (('head', 0),)}
    for q in ('earL', 'earR'): k = dom == nm.index(q); BOX[nm.index(q)] = (V[k].max(0) + [EARX, 0, .012], V[k].min(0) - [EARX, 0, .0])
    def one(p, d, L, w, bend, bone, nr):
        """p 뿌리 · d 방향 · L 길이 · w 반폭 · bend 끝에서 휘는 쪽(m) · nr 빛 받는 쪽"""
        d = d / np.linalg.norm(d); p = np.clip(p, BOX[bone][1] + .0006, BOX[bone][0] - .0006)
        for _ in range(24):                                                # 머리 폭·귀 높이(아기 비율 표가 재는 값)를 넘지 않게
            e = p + d * L + bend; lim = BOX[bone]
            if (e > lim[0] - .0004).any() or (e < lim[1] + .0004).any(): L *= .88; bend = bend * .88
        if L < .004: return
        nr = nr / np.linalg.norm(nr); a = np.cross(d, nr); a /= np.linalg.norm(a) + 1e-9; c = np.cross(a, d); k = nv + sum(len(q) for q in R); P = []
        for t, f in ((0., 1.), (.36, .95), (.70, .68)):
            o = p + d * L * t + bend * t * t
            for an in (np.pi / 2, np.pi / 2 + 2.094, np.pi / 2 + 4.189): P.append(o + (a * np.cos(an) + c * np.sin(an) * .6) * w * f)
        P.append(p + d * L + bend); P = np.array(P); q = np.zeros((10, rec.shape[1])); q[:, :3] = P; q[:, 3:6] = nr; q[:, 6:8] = rec[0, 6:8] + r.random(2); q[:, 8:11] = d * .1; q[:, 11] = .0002; q[:3, 11] = .0015; q[3:9, 11] = [.0002, .0012] * 3; q[:, 12] = 0; q[:, 13:17] = [bone, 0, 0, 0]; q[:, 17] = 1; R.append(q)
        f = [(0, 2, 1)]
        for i in (0, 3):
            for j in range(3): e = (j + 1) % 3; f += [(i + j, i + e, i + 3 + j), (i + e, i + 3 + e, i + 3 + j)]
        f += [(6 + j, 6 + (j + 1) % 3, 9) for j in range(3)]; f = np.array(f); X = P[f]; g = np.cross(X[:, 1] - X[:, 0], X[:, 2] - X[:, 0]); f = f if (g * (X.mean(1) - P[:9].mean(0))).sum() > 0 else f[:, ::-1]; F.append(f + k)
    for s, nmj in ((1, 'earL'), (-1, 'earR')):
        J = nm.index(nmj); E = (bw * (bi == J)).sum(1) > .5; H = (bw * (bi == nm.index('head'))).sum(1) > .5; base = np.array([s * .034, .240, .121]); u = np.array([s * .020, .0385, .0095]); u /= np.linalg.norm(u); fr = np.array([s * .42, .10, 1.]); fr -= fr @ u * u; fr /= np.linalg.norm(fr); o = np.cross(u, fr); o *= np.sign(o[0] * s)
        i = np.nonzero(E & (N @ fr > .15))[0]; q = V[i] - base; h, w = q @ u, q @ o; top = h.max(); lit = np.array([s * .15, .55, .85]); up_ = np.array([s * .25, .95, .25])
        def at(hh, ww):
            j = np.argsort((h - hh) ** 2 + (w - ww) ** 2)[:6]; k = 1 / ((h[j] - hh) ** 2 + (w[j] - ww) ** 2 + 1e-8); d = ((q[j] @ fr) * k).sum() / k.sum(); return base + u * hh + o * ww + fr * d
        def span(hh): k = np.abs(h - hh) < .0045; return w[k].min(), w[k].max()
        for n_ in range(EARH[0]):                                            # 안쪽 가장자리 → 바깥 위로 쓸린 긴 털
            hh = top * (.02 + .70 * r.random() ** 1.05); lo, hi = span(hh); f = .03 + .42 * r.random() ** 1.3; p = at(hh, lo + (hi - lo) * f) - fr * .0004; g = r.random() ** .7
            l = (.012 + .012 * r.random()) * (1 - .40 * hh / top); one(p, u * (1. + r.normal(0, .10)) + o * (.10 + .30 * g) + fr * (.42 + .20 * r.random()), l, .00010 + .00006 * r.random(), o * l * (.45 + .45 * g) - u * l * (.10 + .30 * g) - fr * l * .22, J, lit)      # 위로 나와 바깥으로 둥글게 휨
        for n_ in range(EARH[1]):                                            # 귀 밑: 앞에서 위·바깥으로 (분홍 아래 끝과 이마 털 끝을 함께 덮음)
            f = .14 + .86 * r.random(); lo, hi = span(.004); p = at(.001 + .004 * r.random(), lo + (hi - lo) * f) + fr * .0006 - u * .002
            one(p, u * (.9 + .2 * r.random()) + o * (f - .30 + r.normal(0, .18)) + fr * (.35 + .25 * r.random()), .008 + .009 * r.random(), .00010 + .00006 * r.random(), o * .006 * (f - .2) - fr * .002, J, lit)
        for n_ in range(EARH[2]):                                            # 바깥 아래 모서리: 옆·아래로 늘어진 털
            hh = top * (.0 + .34 * r.random()); lo, hi = span(max(hh, .002)); p = at(hh, hi - .001 * r.random())
            one(p, o * (.95 + .2 * r.random()) + u * (.45 - .7 * r.random()) + fr * (.1 + .3 * r.random()), .009 + .010 * r.random(), .00015 + .00009 * r.random(), -u * .005 * r.random(), J, up_)
        for n_ in range(EARH[3]):                                            # 귀 끝: 짧은 잔털 몇 올
            p = V[i[np.argmax(h)]] - u * .003 * r.random() + o * r.normal(0, .0012); one(p, u + o * r.normal(.05, .22) + fr * r.normal(0, .15), .003 + .003 * r.random(), .00014, o * .001, J, lit)
        c = V[T].mean(1); nt_ = N[T].mean(1); j = np.nonzero(H[T].all(1) & (np.linalg.norm(c - (base + fr * .006 - u * .002), axis=1) < .021) & (nt_[:, 2] > .05) & (nt_[:, 1] > .25) & (np.abs(c[:, 0]) > .023))[0]; ar = np.linalg.norm(np.cross(V[T[j, 1]] - V[T[j, 0]], V[T[j, 2]] - V[T[j, 0]]), axis=1); ar = ar / ar.sum()      # 머리: 귀 앞 이마 끝에서 위로 선 털
        for n_ in range(EARH[4] if len(j) else 0):
            k = T[j[r.choice(len(j), p=ar)]]; b_ = r.dirichlet([1, 1, 1]); vk, nk = b_ @ V[k], b_ @ N[k]; one(vk + nk * .0035, u * .35 + fr * .10 + np.array([s * r.normal(.55, .22), 0, 0]) + nk * .45, .011 + .008 * r.random(), .00010 + .00006 * r.random(), np.array([s * .001, 0, -.002]), nm.index('head'), up_)
    A = np.concatenate(R); G = np.concatenate(F); print('심은 가닥', len(R), '삼각형', len(G)); k = m['furVol']['earZones'][0]; a = sum(m['zones'][:k]); m['zones'][k] += len(G); return np.concatenate([rec, A]), np.concatenate([T[:a], G, T[a:]])      # 가장 옅은 분홍 구역: 흰 바늘처럼 튀지 않게


def e_in(key, T, z, m, n):
    k = np.zeros(n, bool); k[key[T[z == m['mouthZone']]]] = True; return k[key]


def wedge(m, rec, T, xs, L, y0, H, V0):
    """윗입술 가운데 안쪽 살: 두 볼살 사이 ∧ 틈을 뒤에서 채우는 얇은 판 (머리 뼈를 따름). 전엔 아랫입술이 그 틈까지 솟아 있어, 벌리면 혀 앞에 톱니처럼 서 있었음 — 다문 입은 그대로 보이고 벌리면 윗입술이 둥근 선, 아랫입술은 매끈한 선"""
    X = np.linspace(-WEDGE[0], WEDGE[0], 13); lx = np.interp(np.abs(X), xs, L); bot = y0 - WEDGE[1] + .0006 * (X / WEDGE[0]) ** 2; top = np.maximum(lx + .0012, bot + .0006)
    f = (V0[:, 2] > .150) & (np.abs(V0[:, 0]) < .009) & (np.abs(V0[:, 1] - y0) < .008)
    def zf(x, y): d = (np.abs(V0[f, 0] - x) < .0012) & (np.abs(V0[f, 1] - y) < .0012); return V0[f][d, 2].max() if d.any() else np.nan
    G = np.array([[[x, t + (b - t) * k / 3, 0] for k in range(4)] for x, t, b in zip(X, top, bot)]); z = np.array([[zf(*q[:2]) for q in r] for r in G]); z = np.where(np.isnan(z), np.nanmedian(z), z); z = np.minimum(z, WEDGE[2] + .0018 * np.array([1., .45, 0, 0]) - 25 * G[:, :, 0] ** 2); G[:, :, 2] = z; print('쐐기 앞', z.round(4)[6])
    B = G.copy(); B[:, :, 2] -= .0014; P = np.concatenate([G.reshape(-1, 3), B.reshape(-1, 3)]); n = len(X) * 4; q = np.zeros((len(P), rec.shape[1])); q[:, :3] = P; nr = np.stack([P[:, 0] * 30, np.full(len(P), -.55), np.ones(len(P))], 1); q[:, 3:6] = nr / np.linalg.norm(nr, axis=1, keepdims=True); q[:, 6:8] = P[:, :2] / .05 + .3; q[:, 8:11] = [0, -.9, 0]; q[:, 11] = np.where(np.arange(len(P)) < n, .0009, .0002); q[:, 12] = .1; q[:, 13] = H; q[:, 17] = 1; t = []
    for i in range(len(X) - 1):
        for k in range(3): a, b, c, d = i * 4 + k, i * 4 + k + 1, i * 4 + k + 4, i * 4 + k + 5; t += [(a, b, c), (b, d, c), (a + n, c + n, b + n), (b + n, c + n, d + n)]
        for k, fl in ((0, 0), (3, 1)): a, c = i * 4 + k, i * 4 + k + 4; e = [(a, c, a + n), (c, c + n, a + n)]; t += [x[::-1] for x in e] if fl else e
    for i, fl in ((0, 1), (len(X) - 1, 0)):
        for k in range(3): a, b = i * 4 + k, i * 4 + k + 1; e = [(a, a + n, b), (b, a + n, b + n)]; t += [x[::-1] for x in e] if fl else e
    t = np.array(t); C = P[t]; g = np.cross(C[:, 1] - C[:, 0], C[:, 2] - C[:, 0]); print('쐐기', len(t), '앞면 바로', bool(g[0, 2] > 0)); a = sum(m['zones'][:10]); m['zones'][10] += len(t); return np.concatenate([rec, q]), np.concatenate([T[:a], t + len(rec), T[a:]])


def legear(m, r):
    """땅 맞춤에서 빠지는 점 (다리·귀·꼬리 뼈)"""
    b = np.rint(r[np.arange(len(r)), 13 + r[:, 17:21].argmax(1)]).astype(int); return np.array([m['joints'][i]['n'][:2] in ('FL', 'FR', 'HL', 'HR') or m['joints'][i]['n'][:3] in ('ear', 'tai') for i in b])


def grounds(m, rec, T):
    """점 차례: 앱 땅 맞춤(DogRig, 점 수 ÷ 400 마다 하나)이 보는 몸통·머리 점이 고치기 전과 같은 자리이게 (mouth_patch 와 같은 방식) — 점이 늘어 성기게 보면 몸이 더 묻힘. 심은 가닥은 보지 않음"""
    n = len(rec); gp = np.array(m.pop('gp')); slot = np.arange(0, n, max(1, n // 400)); le = legear(m, rec); ok = np.nonzero(~le & ~((rec[:, 11] < .0016) & (rec[:, 12] == 0) & (rec[:, 1] > .225)))[0]; j = np.array([np.argsort(((rec[ok, :3] - q) ** 2).sum(1))[:16] for q in gp]); free = np.ones(n, bool); pick = []
    for a in j:
        for b in ok[a]:
            if free[b]: pick.append(b); free[b] = False; break
    i = np.arange(48) + .5; ph = np.arccos(1 - 2 * i / 48); th = np.pi * (1 + 5 ** .5) * i; D = np.stack([np.cos(th) * np.sin(ph), np.cos(ph), np.sin(th) * np.sin(ph)], 1); hd = rec[ok, 2] > .09      # 볼·엉덩이처럼 가장 튀어나온 점도 꼭 봄 (옆으로 누우면 먼저 닿는 곳)
    for q in (ok[hd], ok[~hd]):
        for b in q[np.argmax(rec[q, :3] @ D.T, 0)]:
            if free[b]: pick.append(b); free[b] = False
    r = np.nonzero(free & le)[0]; pick = (pick + r[np.linspace(0, len(r) - 1, max(0, len(slot) - len(pick))).astype(int)].tolist())[:len(slot)]; perm = np.full(n, -1); perm[slot] = pick; free[:] = True; free[pick] = False; perm[perm < 0] = np.nonzero(free)[0]; back = np.empty(n, int); back[perm] = np.arange(n); m['lids']['i'] = back[np.array(m['lids']['i'])].tolist(); m.get('lipDrop', {}).update(i=back[np.array(m['lipDrop']['i'])].tolist()) if m.get('lipDrop') else None; print('땅 맞춤 점', len(gp), '자리', len(slot)); return rec[perm], back[T]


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


if __name__ == '__main__': lips() if '--lips' in sys.argv else main(sys.argv[sys.argv.index('--src') + 1] if '--src' in sys.argv else None)
