#!/usr/bin/env python3
"""말티즈 몸 그물 만들기 → ios/AnotherFam/Model/dog.bin (+ fur.png 털 무늬)
거리장(SDF)으로 몸을 빚어 마칭큐브 → 줄이기 → 뼈 무게·털 길이·털 결·무늬 좌표를 붙임. 털은 앱에서 이 그물을 여러 겹(껍데기)으로 부풀려 그림.
몸(몸통·목·머리·주둥이·다리·꼬리) / 아래턱 / 두 귀는 따로 빚어 한 그물에 담음 (입이 벌어지고 귀가 따로 펄럭이게).
사용: python3 tools/dog_build.py"""
import os, json, struct
import numpy as np
from skimage import measure
import fast_simplification
from scipy.spatial import cKDTree
from PIL import Image
from dogrig import *

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'ios', 'AnotherFam', 'Model')
VOX = 0.0022


def sd_cone(p, a, b, ra, rb):
    """둥근 원뿔 (끝 반지름이 다른 캡슐)"""
    a = np.asarray(a, float); b = np.asarray(b, float)
    ba = b - a
    h = np.clip(((p - a) @ ba) / (ba @ ba), 0, 1)
    return np.linalg.norm(p - a - h[:, None] * ba, axis=1) - (ra + (rb - ra) * h)


def sd_ell(p, c, r):
    q = (p - np.asarray(c, float)) / np.asarray(r, float)
    k = np.linalg.norm(q, axis=1)
    return (k - 1) * min(r)


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b + (a - b) * h - k * h * (1 - h)


def sdf_body(p):
    d = sd_cone(p, (0, .165, -.108), (0, .167, .058), .050, .055)                 # 몸통
    d = smin(d, sd_ell(p, (0, .152, -.02), (.049, .04, .075)), .02)               # 배
    d = smin(d, sd_cone(p, (0, .176, .076), (0, .220, .124), .042, .036), .022)   # 목
    d = smin(d, sd_ell(p, (0, .234, .142), (.046, .043, .047)), .014)             # 머리뼈
    d = smin(d, sd_cone(p, (0, .2255, .172), (0, .2235, .204), .0235, .018), .012)  # 주둥이
    d = smin(d, sd_ell(p, (0, .218, .180), (.028, .014, .02)), .008)              # 윗입술 볼
    for s in (1, -1):
        d = smin(d, sd_cone(p, (s*.036, .146, .066), (s*.040, .085, .058), .027, .0175), .018)
        d = smin(d, sd_cone(p, (s*.040, .085, .058), (s*.040, .034, .066), .0175, .0135), .006)
        d = smin(d, sd_ell(p, (s*.040, .0145, .076), (.0170, .0145, .0225)), .008)
        # 0.14.15: 뒷다리 뼈(dogrig)를 따라 — 무릎 뒤·위로, 짧은 정강이, 높은 비절 (코카 0.13.81 과 같은 자리, 굵기는 말티즈 그대로)
        d = smin(d, sd_cone(p, (s*.038, .146, -.104), (s*.042, .088, -.093), .035, .0205), .02)
        d = smin(d, sd_cone(p, (s*.042, .088, -.093), (s*.042, .052, -.118), .0195, .0125), .006)
        d = smin(d, sd_cone(p, (s*.042, .052, -.118), (s*.042, .022, -.112), .0125, .0125), .004)
        d = smin(d, sd_ell(p, (s*.042, .0145, -.106), (.0170, .0145, .0225)), .008)
    tp = [REST[IDX[n]] for n in ("tail1", "tail2", "tail3", "tail4")] + [np.array(TIPS["tail4"])]
    tr = [.0135, .011, .009, .0075, .006]
    d = smin(d, sd_cone(p, (0, .175, -.130), tp[0], .02, tr[0]), .012)
    for i in range(4):
        d = smin(d, sd_cone(p, tp[i], tp[i+1], tr[i], tr[i+1]), .004)
    if M_CARVE: d = eye_carve(p, d, M_EYE, M_EYER, (1, 1, 1), 0., k=.86, yaw=0., base=(.86, .86, .86), zshift=0.)   # 0.14.40c 눈꺼풀 사이로 눈알이 다 보이게
    return d


# 0.14.40c 말티즈 눈 (형선님 12/23 사진 IMG_4217: 크고 둥근 눈이 코 가까이) — 조금 크게·안쪽으로, z 는 얼굴 겉에 맞춰 다시 셈
M_EYE = (0.0185, .2385, .1805)
M_EYE_SP = lambda: eye_spec(M_EYE, M_EYER, (1, 1, 1), 0., k=.86, yaw=0., base=(.86, .86, .86), zshift=0., flat=False)   # 0.14.46 눈 받침 (eye_carve 와 같은 값)
M_EYER = .0111                     # 0.14.42 형선님 '눈을 조금만 작게, 예전(10.5mm)보다 조금만 크게' (391 11.8mm)
M_CARVE = False


def sdf_jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .212) * 1.5 + .212
    return sd_cone(q, (0, .212, .158), (0, .2100, .1955), .0145, .0095)          # 0.14.40c 아래턱을 앞으로 좁게 (형선님 12/23 '넓게 되어 있음'). 전 .0170 → .0120


def sdf_ear(s):
    def f(p):
        d = sd_ell(p, (s*.050, .240, .136), (.0075, .026, .022))                 # 0.14.40c 귀를 짧게 (형선님 12/23 '귀가 너무 긴 감' — 사진: 털 포함 귀 끝이 볼 높이). 전 높이 반 .034
        return smin(d, sd_ell(p, (s*.045, .260, .138), (.008, .012, .018)), .008)
    return f


def hind_pts(s, y_me):
    """0.14.36: 뒷다리 몸 그물 자리 — 뼈대(dogrig REST·PAW_HIND)의 무릎·비절·발등뼈 끝(높이 y_me)·발 닿는 자리. s = ±1 (왼·오른)"""
    side = "L" if s > 0 else "R"
    kn = REST[IDX["H" + side + "1"]].copy(); hk = REST[IDX["H" + side + "2"]].copy()
    ft = hk + PAW_HIND
    t = (hk[1] - y_me) / max(1e-6, hk[1] - ft[1])
    me = hk + (ft - hk) * t
    return kn, hk, me, np.array([hk[0], 0., ft[2]])


def mesh_of(f, lo, hi, target):
    lo = np.asarray(lo); hi = np.asarray(hi)
    n = np.ceil((hi - lo) / VOX).astype(int) + 1
    ax = [lo[i] + np.arange(n[i]) * VOX for i in range(3)]
    g = np.stack(np.meshgrid(*ax, indexing='ij'), -1).reshape(-1, 3)
    vol = np.concatenate([f(g[i:i+400000]) for i in range(0, len(g), 400000)]).reshape(n)
    v, t, _, _ = measure.marching_cubes(vol, 0, spacing=(VOX,)*3)
    v = v + lo
    t = t[:, ::-1]
    v, t = fast_simplification.simplify(v.astype(np.float32), t.astype(np.int32), target_count=target, agg=3)
    v = v.astype(np.float64)
    e = 1e-4
    nr = np.stack([f(v + np.eye(3)[i]*e) - f(v - np.eye(3)[i]*e) for i in range(3)], 1)
    nr /= np.linalg.norm(nr, axis=1, keepdims=True) + 1e-12
    # 바깥을 보게 (법선 쪽으로 감긴 삼각형)
    fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    if (np.einsum('ij,ij->i', fn, nr[t[:, 0]]) < 0).mean() > .5: t = t[:, ::-1]
    return v, nr, t


def seg_dist(p, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float); ba = b - a
    h = np.clip(((p - a) @ ba) / max(ba @ ba, 1e-12), 0, 1)
    return np.linalg.norm(p - a - h[:, None]*ba, axis=1)


def bone_segs():
    """뼈마다 선분들 (자기 관절 → 자식 관절·끝)"""
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .234, .142]), np.array([0, .224, .186])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .165, -.125])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .169, .085])))
    return segs


def weights(v, allowed):
    segs = bone_segs()
    D = np.full((len(v), NJ), 9.0)
    for i in allowed:
        if not segs[i]: continue
        d = np.min([seg_dist(v, a, b) for a, b in segs[i]], 0)
        n = NAMES[i]
        if n[0] in "FH" and n[1] in "LR":           # 다리는 같은 쪽만
            side = 1 if n[1] == "L" else -1
            d = np.where(v[:, 0]*side > -.004, d, 9.0)
        D[:, i] = d
    dm = D.min(1, keepdims=True)
    W = np.exp(-(D - dm) / .011)
    W[D > 8] = 0
    idx = np.argsort(-W, 1)[:, :4]
    w = np.take_along_axis(W, idx, 1)
    w[w < .03] = 0
    w /= w.sum(1, keepdims=True)
    return idx, w


def ss(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t*t*(3 - 2*t)


def fur_fields(v, n, part):
    """털 길이(성견, m)·긴 털 정도(0 몸 ~ 1 귀·꼬리)·결(쉬는 자세 방향, 세기 포함)"""
    N = len(v)
    L = np.full(N, .030); lg = np.zeros(N)
    comb = np.tile(np.array([0, -.55, -.35]), (N, 1)) + n * np.array([.25, 0, 0])
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    if part == "body":
        # 0.13.39: 등 꼭대기(법선이 위)에선 결을 '아래'가 아닌 '뒤'로 — 아래 성분이 등뼈 양쪽으로 갈라져 척추를 따라 가르마가 생기고,
        # 그 틈으로 겹 사이가 점선처럼 보였음(등 털 위 무늬). 옆구리로 갈수록 원래 결
        up = ss(n[:, 1], .5, .85)[:, None]
        comb = comb * (1 - up) + np.array([0, -.15, -.6]) * up
        leg = (y < .112) & (np.abs(x) > .012)
        L = np.where(leg, .027, L)
        L = np.where(y < .034, .019 + .008 * ss(y, .012, .034), L)
        comb[leg] = (0, -.6, -.05)
        head = z > .108
        hl = .029 + .007 * ss(y, .250, .272)
        L = np.where(head, hl, L)
        comb[head] = np.stack([np.sign(x[head]) * .25, np.full(head.sum(), -.6), np.full(head.sum(), .03)], 1)
        muz = (z > .168) & (y < .240)
        L = np.where(muz, .016 + .012 * np.clip(np.abs(x) / .02, 0, 1), L)        # 주둥이 옆은 길게 늘어짐
        tail = (z < -.135) & (y > .182)
        t = ss(y, .182, .235)
        L = np.where(tail, .034 + .018 * t, L); lg = np.where(tail, t, lg)
        comb[tail] = (0, -.7, 0)
        belly = (y < .135) & ~leg & (z < .1)
        comb[belly] = (0, -.7, -.1)
        for s in (1, -1):                                # 눈·코·입 둘레는 짧게 (얼굴이 보이게)
            de = np.linalg.norm(v - np.array([s*M_EYE[0], M_EYE[1], M_EYE[2]]), axis=1)
            L *= .08 + .92 * ss(de, .011, .034)
        dn = np.linalg.norm((v - np.array(NOSE)) * np.array([1, 1.3, 1]), axis=1)
        L *= .04 + .96 * ss(dn, .011, .038)
        front = (z > .186) & (y < .2235)                 # 윗입술 아래
        L = np.where(front, np.minimum(L, .010), L)
    elif part == "jaw":
        L[:] = .014; comb[:] = (0, -.7, .05)
        L *= .2 + .8 * ss(.2175 - y, .0, .012)           # 입 안쪽(윗면)은 짧게
    else:
        t = ss(.264 - y, 0, .05)
        L = .028 + .018 * t; lg = t
        comb[:] = (0, -.8, 0)
    return L, lg, comb


def no_split(v, n, t):
    """그림으로 칠하는 몸 (paint_step 이 uv 를 펼친 좌표로 정함): 점을 나누지 않음"""
    return np.arange(len(v)), np.zeros((len(v), 2)), t


def box_uv(v, n, t, scale=.06):
    """세 축 투영 (삼각형마다 가장 마주 보는 축) — 축이 바뀌는 곳은 점을 나눔. 털 무늬는 무작위라 이음이 안 보임"""
    fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    ax = np.argmax(np.abs(fn), 1)
    key = {}; src = []; uv = []; nt = np.zeros_like(t)
    for fi in range(len(t)):
        a = ax[fi]
        for k in range(3):
            vi = t[fi, k]
            kk = (vi, a)
            if kk not in key:
                key[kk] = len(src); src.append(vi)
                p = v[vi]
                uv.append([(p[1], p[2]), (p[0], p[2]), (p[0], p[1])][a])
            nt[fi, k] = key[kk]
    return np.array(src), np.array(uv) / scale, nt


def strand_texture(size=512, seed=7, n=5200, r0=.0095, r1=.0055, nc=520, spread=.016, tint=(255, 253, 247), lum0=.84, wave=0.0):
    """털 높이 무늬 (0.13.28): 가는 가닥이 다발로 모인 무늬. 가닥은 굵기가 거의 같다가 끝에서만 가늘어지고(원기둥),
    다발 가운데 가닥이 길고 가장자리가 짧아 다발 끝이 모여 보임 → 비단결 털.
    0.13.27 까지는 뭉치마다 뾰족한 봉우리(원뿔) 하나라, 겹(껍데기)마다 문턱을 올리면 뭉치가 가시처럼 서 보였음"""
    rng = np.random.default_rng(seed)
    cc = rng.random((nc, 2)); ch = .62 + .38 * rng.random(nc) ** .5
    k = rng.integers(0, nc, n); off = rng.normal(0, spread, (n, 2))
    pts = (cc[k] + off) % 1
    dd = np.linalg.norm(off, axis=1)
    peak = np.clip(ch[k] * (1 - .9 * dd / (2.5 * spread)) * (.9 + .2 * rng.random(n)), .25, 1)
    rad = r1 + (r0 - r1) * rng.random(n)
    gx, gy = np.meshgrid((np.arange(size) + .5) / size, (np.arange(size) + .5) / size)
    P = np.stack([gx.ravel(), gy.ravel()], 1)
    tr = cKDTree(pts, boxsize=1.0)
    d, j = tr.query(P, 8)
    prof = np.clip(1 - (d / rad[j]) ** 3, 0, 1) ** .6
    h = np.max(peak[j] * prof, 1).reshape(size, size)
    h = .14 + .86 * h                                              # 바닥 겹은 다 채움 (속이 비치지 않게)
    lum = lum0 + (1 - lum0) * h + rng.normal(0, .015, h.shape)
    if wave: lum = lum + wave * np.sin(gy * 2 * np.pi * 9 + 2.5 * np.sin(gx * 2 * np.pi * 3))
    col = np.zeros((size, size, 3), np.uint8)
    for c in range(3): col[..., c] = np.clip(lum * tint[c], 0, 255)
    hh = np.clip(h * 255, 0, 255).astype(np.uint8)
    return Image.fromarray(col, 'RGB'), Image.fromarray(np.stack([hh, hh, hh], -1), 'RGB')


def fur_texture(size=512, seed=7):
    """말티즈 털: 비단결 가닥 다발 (strand_texture)"""
    return strand_texture(size, seed)


MOUTH = (.2120, .160, .236, .032, .040)      # 입 가르기 (0.14.37): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (-.0008, .0008, .0018, .0020, .0025, .0130, .0215, .16)    # 0.14.40c 작은 입, 八 자와 원호 중간 (형선님 12/23 '말티즈는 작은 만큼 입도 작은데 너무 큼'): 입 폭 6.0 → 4.3cm, 인중 밑을 올리고 옆으로 곧게 내려감. 전 (-.0014, .0010, .0006, .0020, .0045, .0160, .0300)          # 0.14.40 입술 선 굴곡 (Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


def main():
    os.makedirs(OUT, exist_ok=True)
    global M_EYE, M_CARVE
    M_EYE = (M_EYE[0], M_EYE[1], eye_z_at(sdf_body, M_EYE[0], M_EYE[1], M_EYER, 1., base_z=.86 / .6, gap=.0015, zshift=0.))
    M_CARVE = True
    print('눈 가운데', np.round(M_EYE, 4))
    M = Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입 (볼이 늘어나고 입술이 둥근)
    M.top = NOSE[1] - .0067 * .3                                   # 0.14.42 인중 위 끝 (코 밑)
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.085, -.005, -.20), (.085, .31, .235), 5800, None),
             ("earL", sdf_ear(1), (.025, .19, .10), (.07, .28, .17), 330, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.07, .19, .10), (-.025, .28, .17), 330, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        jk = None
        if name == "body":
            v, n, t = refine(f, v, t, lambda q: np.minimum(M.lmax(q), eye_lmax(q, M_EYE, M_EYER, .0024)))   # 입술 둘레·눈꺼풀만 잘게
            v, n, w_jaw, low = M.close(v, t)                           # 벌린 모습 → 다문 자리
            jk = M.jaw_kind(v, w_jaw, low)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR")]
            bi, bw = weights(v, allowed)
            bi, bw = add_jaw_weight(bi, bw, w_jaw)               # 0.14.40 입술 선 앞 아래 = 턱, 볼·턱 밑은 섞임
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            k = ss(.270 - v[:, 1], 0, .02); bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else "ear"
        L, lg, cb = by_kind(fur_fields, v, n, kind, jk)
        if name == "body":
            L = mouth_fur2(M, v, L, low)
            bag = mouth_fit(mouth_bag2(M, v, w_jaw, low), M.closed)
        z = np.zeros(len(t), int)
        if name == "body":
            z = np.where(mouth_tris(M, v, t), 1, z)         # 0.14.40 입 안 살빛 구역 (구역 0 털, 1 입 안)
            z, shade = lip_zones(M, v, t, z, 1)     # 0.14.42 입 둘레 짙은 빛 (구역 2~)
            z, sh2 = lid_zones(M_EYE_SP(), v, t, z, 2 + len(shade), keep=(1,)); shade += sh2     # 0.14.46 눈꺼풀 가장자리 흐린 짙은 띠
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형')
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=2 + len(shade)).tolist()
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    nv, nt = len(V), len(T)
    lids = lid_morph(V, Nn, T, PT, M_EYE_SP())             # 0.14.46 눈꺼풀 = 얼굴 피부
    meta = {"v": 1, "nv": nv, "nt": nt, "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(M_EYE), "eyeR": M_EYER, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0084, .0067, .0062], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones, "mouthZone": 1, **bag,
            "zoneShade": shade, "lipRGB": [.13, .10, .10], "lids": lids, "lidRGB": [.10, .08, .08]}
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'dog.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        # 점마다: 자리3 법선3 무늬2 결3 털길이 긴털 뼈4(float) 무게4  = 21 float
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(__file__), '_dog_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ, EYE=np.array(M_EYE), EYER=M_EYER)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'fur_c.png')); h.save(os.path.join(OUT, 'fur_h.png'))
    print('dog.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'dog.bin')) // 1024, 'KB')



def smooth_leg_weights(v, t, bi, bw, iters=8, keep_paw=True):
    """0.14.36 (형선님 12/22 '앉거나 엎드리거나 누우면 다리가 종이를 접은 것 같다'): 다리 관절 둘레 뼈 무게를 그물 이웃끼리 고르게 섞음.
    weights() 는 점마다 '가장 가까운 뼈 선분'과의 거리 차 1.1cm 로 섞어, 굵기 1~2cm 인 털 짧은 다리에선 팔꿈치·무릎·엉덩 관절 둘레의
    섞임 띠가 몇 mm — 크게 접으면 관절 한 줄에서 꺾여 판을 접은 듯 모서리가 섰음. 이웃 점 평균을 몇 번 되풀이해 섞임 띠를 넓혀
    (관절이 둥글게 굽음) 다리 뼈가 걸린 점에만. 발끝(발 뼈만 걸린 점)은 그대로 — 발바닥 자리가 흔들리지 않게"""
    N = len(v)
    legb = [IDX[l + str(k)] for l in ("FL", "FR", "HL", "HR") for k in range(3)]
    W = np.zeros((N, max(NJ, int(bi.max()) + 1)))          # 덧뼈(닥스훈트 등뼈 마디)까지
    for k in range(bi.shape[1]):
        np.add.at(W, (np.arange(N), bi[:, k]), bw[:, k])
    legw = W[:, legb].sum(1)
    mask = legw > 0.02
    if keep_paw:
        paw = W[:, [IDX[l + "2"] for l in ("FL", "FR", "HL", "HR")]].max(1) > 0.995
        mask &= ~paw
    # 이웃 (삼각형 변)
    e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
    e = np.concatenate([e, e[:, ::-1]])
    deg = np.bincount(e[:, 0], minlength=N).astype(float)
    for _ in range(iters):
        acc = np.zeros_like(W)
        np.add.at(acc, e[:, 0], W[e[:, 1]])
        avg = acc / np.maximum(deg, 1)[:, None]
        W[mask] = .5 * W[mask] + .5 * avg[mask]
    idx = np.argsort(-W, 1)[:, :4]
    w = np.take_along_axis(W, idx, 1)
    w[w < .02] = 0
    w /= w.sum(1, keepdims=True) + 1e-12
    return idx, w


# ---------------- 입 가르기 (0.14.37) ----------------
# 형선님 12/22 5번 '짖거나 물 때 입이 거의 안 벌어짐': 여섯 종 모두 아래턱이 주둥이 밑의 작은 턱끝 덩어리뿐이고, 위 주둥이 살이 그 자리까지
# 내려와 있어, 턱 뼈를 40° 돌려도 턱끝만 처지고 위아래 입술 사이가 갈라지지 않았음(입 안이 안 보임).
# 이제 입술 선(y_lip)에서 입꼬리(z_c)부터 주둥이 앞까지 머리를 둘로 가름: 위(머리 뼈) · 아래(턱 뼈). 다물면 두 조각이 그대로 맞붙어
# 겉모습은 전과 같고, 벌리면 위 조각의 아랫면(입천장)과 아래 조각의 윗면(혀 자리)이 드러남. 갈린 면엔 털이 없고(mouth_fur),
# 입천장·혀는 앱의 입 안(짙은 붉은색)·혀(분홍) 덩어리가 덮음 (mouth_bag 이 갈린 면 크기에 맞춰 자리·크기를 정함)
def mouth_box(y_lip, z_c, z_f, depth, width):
    """아래턱 조각 모양 (0.14.38): 윗면은 입술 선(y_lip)에서 평평, 아래·뒤는 둥글게 — 앞끝(z_f) 아래로 depth 만큼 내려가 턱끝을 덮고,
    뒤로 갈수록 얕아져 입꼬리(z_c)에서 입술 선과 만남 (가운데가 앞끝에 있는 납작 공의 아래 뒤 4분의 1).
    0.14.37 은 네모 상자라 입꼬리 뒤까지 목·턱 밑 살을 depth 깊이로 통째로 잘라 턱 조각에 붙여, 턱 밑에 네모난 덩어리가 따로 붙은 것처럼
    보이고(앞면이 평평하게 잘림) 입을 벌리면 그 덩어리가 얼굴 밑으로 늘어졌음 (형선님 12/22 20:36 1번 '샴 얼굴 아래 턱 같은 게 추가로 붙어 있음')"""
    c = np.array([0, y_lip, z_f + .004]); r = np.array([width, depth, z_f + .004 - z_c])
    def f(p):
        q = (p - c) / r
        k0 = np.linalg.norm(q, axis=1); k1 = np.linalg.norm(q / r, axis=1)
        e = k0 * (k0 - 1) / np.maximum(k1, 1e-9)                       # 납작 공 거리 (어림)
        return np.maximum(e, p[:, 1] - y_lip)
    return f


def mouth_split(body_f, jaw_f, box):
    """(위 = 몸 - 상자, 아래 = (몸 ∪ 옛 턱) ∩ 상자)"""
    up = lambda p: np.maximum(body_f(p), -box(p))
    lo = lambda p: np.maximum(np.minimum(body_f(p), jaw_f(p)), box(p))
    return up, lo


def mouth_jaw_weight(v, z_c, blend=.007):
    """턱 조각: 입꼬리(z_c)에서 blend 만큼은 머리와 섞어 볼처럼 늘어나게, 그 앞은 모두 턱"""
    k = ss(v[:, 2], z_c, z_c + blend)
    bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4))
    bi[:, 0] = IDX["jaw"]; bi[:, 1] = IDX["head"]; bw[:, 0] = k; bw[:, 1] = 1 - k
    return bi, bw


def mouth_fur(v, n, L, y_lip, z_c, width, tol=.0012, inside=None):
    """갈린 면(입천장·혀 자리)엔 털 없음 — 털이 입 안으로 늘어져 틈을 덮지 않게.
    0.14.38: 턱 조각이 둥근 모양(mouth_box)이라 뒤쪽 갈린 면이 비스듬한 곡면 — 다문 몸(inside)의 겉에서 tol 넘게 안쪽에 있는 점(갈린 면)은 모두
    털 없음, 겉과 만나는 테두리는 짧은 털"""
    if inside is not None:
        d = inside(v)
        L = L.copy()
        L[d < -tol] = 0
        rim = (d >= -tol) & (np.abs(v[:, 1] - y_lip) < tol * 1.5) & (v[:, 2] > z_c - .001) & (np.abs(v[:, 0]) < width + .002)
        L[rim] = np.minimum(L[rim], .0025)                        # 입술 끝: 짧은 털 (밑의 둥근 이음매는 겉 털이 덮음)
        return L
    # 갈린 면의 테두리 점(겉면과 만나는 입술 끝)도 털 없음 — 테두리에 털이 있으면 갈린 면의 큰 삼각형마다 털 길이가 이어져 면 전체를 털이 덮었음
    near = (np.abs(v[:, 1] - y_lip) < tol) & (v[:, 2] > z_c + .001) & (np.abs(v[:, 0]) < width)
    face = near & (np.abs(n[:, 1]) > .7)
    rear = (np.abs(v[:, 2] - z_c) < tol) & (n[:, 2] > .5) & (v[:, 1] < y_lip)
    L = L.copy(); L[face | rear] = 0
    L[near & ~face] = np.minimum(L[near & ~face], .0025)        # 입술 끝: 짧은 털 (0 이면 다문 입에 털 없는 선이 톱니처럼 보였음)
    return L


def _ell_pts(c, r, n=14):
    u = np.linspace(0, np.pi, n); w = np.linspace(0, 2 * np.pi, 2 * n)
    U, W = np.meshgrid(u, w, indexing='ij')
    d = np.stack([np.sin(U) * np.cos(W), np.cos(U), np.sin(U) * np.sin(W)], -1).reshape(-1, 3)
    return np.asarray(c) + d * np.asarray(r)


def mouth_fit(bag, inside_f, keep=.0006):
    """입 안·입바닥·혀 덩어리가 다문 입(몸 ∪ 턱)의 겉 밖으로 나오지 않게 (keep 만큼 안쪽) 가로·앞뒤를 줄임 — 입술이 둥글게 말려 들어가
    갈린 면 위아래 2mm 에서 겉이 안쪽으로 물러나, 갈린 면 크기로만 잡은 덩어리가 다문 입술 사이로 비쳤음(벵갈 아기 그림)"""
    out = dict(bag)
    for key in ("mouth", "mouthLow", "tongue"):
        c = np.array(bag[key]); r0 = np.array(bag[key + "S"] if key != "mouthLow" else bag["mouthLowS"])
        # 0.14.44 (형선님 12/24 394 '혀가 위아래로 통통해 세로로 긴 느낌 — 납작하고 가로로 넓게'): 입천장·입바닥 덩어리는 두께를 늘 4mm 로 두고
        # 가로만 줄여, 작은 입(고양이 반너비 3~5mm, 벵갈 입바닥 0.6mm)은 폭보다 두께가 큰 세로 알이 됐음 — 입천장 아래 절반이 윗입술 밑으로
        # 2mm 내려와 벌린 입 가운데 둥근 공으로 보였음. 두께를 폭의 .45 이하로 (납작한 판), 줄일 때 같이 줄임
        def fr(k):
            r = r0 * np.array([k, 1, k])
            if key != "tongue": r[1] = min(r0[1], max(.0010, r[0] * .45))
            return r
        k = 1.0
        while k > .2:
            if (inside_f(_ell_pts(c, fr(k))) < -keep).all(): break
            k -= .04
        out[key + "S" if key != "mouthLow" else "mouthLowS"] = [float(x) for x in fr(k)]
    t = out["tongueS"]; out["tongueS"] = [t[0], float(max(.0007, min(t[1], t[0] * .38))), t[2]]     # 0.14.44 혀 두께 ≤ 폭의 .38 (납작한 혀)
    return out


def mouth_bag(v, n, y_lip, z_c, width, margin=.0016):
    """갈린 면(위 조각 아랫면)의 크기를 재어 입 안·혀 덩어리 자리·크기 (머리 쉬는 자세 좌표)"""
    s = (np.abs(v[:, 1] - y_lip) < .0008) & (n[:, 1] < -.7) & (v[:, 2] > z_c) & (np.abs(v[:, 0]) < width)
    if s.sum() < 6:
        raise RuntimeError(f'입 가른 면이 너무 작음 ({s.sum()}점)')
    z0, z1 = v[s, 2].min(), v[s, 2].max()
    zc = (z0 + z1) / 2
    mid = s & (np.abs(v[:, 2] - zc) < (z1 - z0) * .25)
    hw = np.abs(v[mid, 0]).max() if mid.any() else np.abs(v[s, 0]).max()
    rx = max(.002, hw * .80 - margin); rz = max(.003, (z1 - z0) / 2 - margin)
    # 입천장(머리): 갈린 면 위로 묻혀 0.6mm 만 아래로 · 입바닥(턱): 갈린 면 아래로 묻혀 0.6mm 만 위로 · 혀(턱): 입바닥 위로 조금 더
    # 두툼한 납작 공(높이 4mm)의 가운데를 갈린 면에서 2mm 안쪽에 둬, 면 위로 가운데가 2mm 솟고 둘레 87% 까지 면을 덮음 (다물면 맞은편 조각 속)
    mouth = [0., float(y_lip + .0020), float(zc)]; mouthS = [float(rx), .0040, float(rz)]
    low = [0., float(y_lip - .0020), float(zc)]
    tongue = [0., float(y_lip - .0012), float(zc + rz * .1)]; tongueS = [float(rx * .60), float(min(.0035, rz * .80 * .45)), float(rz * .80)]   # 0.14.38: 작은 입은 혀를 얇게 (샴 혀가 둥근 알처럼 보였음)
    return {"mouth": mouth, "mouthS": mouthS, "mouthLow": low, "mouthLowS": mouthS, "tongue": tongue, "tongueS": tongueS}



# ---------------- 입 (0.14.40): 한 그물로 빚고 볼 살이 늘어나게 ----------------
# 형선님 12/23 '입이 다들 너무 무섭게 나와. 칼로 자른 듯 얼굴을 갈라서 입이 벌어지니 더 그렇고.. 입 위아래로 자연스럽게 살짝 굴곡도 있어야'.
# 0.14.37~39 는 아래턱을 따로 빚은 조각(mouth_box)으로 떼어 내, 벌리면 ① 입꼬리(턱 관절 바로 앞)에서 평평한 두 면이 쐐기처럼 갈라지고
# ② 아래턱 조각 뒤·아래가 얼굴과 끊겨 떨어진 덩어리로 보이며 ③ 입술 선이 곧은 평면이었음.
# 이제: 입을 벌린 모습(TH0)으로 머리 한 그물을 빚고(입술은 둥글게 말림, 입술 선은 입꼬리·수염 패드·가운데 굴곡), 그 점들을 다문 자리로
# 되돌려(뼈 무게 섞음의 거꾸로) 저장. 입술 선 앞은 위(머리)·아래(턱)로 갈리고, 입꼬리 뒤 볼·턱 밑 살은 머리·턱 무게가 섞여 벌릴 때 늘어남.
MOUTH_TH0 = .35


def smax(a, b, k):
    return -smin(-a, -b, k)


def _rotx(p, J, a):
    c, s = np.cos(a), np.sin(a)
    q = p - J
    return np.stack([q[:, 0], q[:, 1] * c - q[:, 2] * s, q[:, 1] * s + q[:, 2] * c], 1) + J


def _unblend(p, J, w, a):
    """뼈 무게 섞음 p = J + (I + w (R(a) - I)) (q - J) 의 거꾸로 (x 축 돌림)"""
    c, s = np.cos(a), np.sin(a)
    A = 1 + w * (c - 1); B = w * s
    det = A * A + B * B
    q = p - J
    y = (A * q[:, 1] + B * q[:, 2]) / det
    z = (-B * q[:, 1] + A * q[:, 2]) / det
    return np.stack([q[:, 0], y, z], 1) + J


class Mouth:
    """mouth = (입술 선 y · 입꼬리 z · 앞 z · 턱 깊이 · 반너비) — 0.14.37 MOUTH 와 같은 값.
    shape = (입꼬리 올림 · 수염 패드 아래 처짐 · 가운데(인중 밑) 올림 · 입술 둥글기) m. 고양이는 입꼬리가 살짝 올라간 '웃는' 선, 개는 내려감"""

    def __init__(self, body_f, jaw_f, mouth, shape, pivot, th0=MOUTH_TH0, blend=None, inset=None):
        self.body_f, self.jaw_f = body_f, jaw_f
        self.y_lip, self.z_c, self.z_f, self.dep, self.wid = mouth
        self.corner, self.sag, self.notch, self.r = shape[:4]
        self.side, self.x0 = (shape[4], shape[5]) if len(shape) > 5 else (0., .01)
        self.xm = shape[6] if len(shape) > 6 else self.x0 + .007          # 입꼬리 반너비 (입 테두리 타원의 옆 반지름)
        self.slope = shape[7] if len(shape) > 7 else 0.                    # 0.14.40c 八 자 입: 코 밑 가운데에서 옆으로 갈수록 곧게 내려감 (|x| 당 m)
        self.J = np.asarray(pivot, float)
        self.th0 = th0
        self.len = self.z_f - self.z_c
        self.Lc = min(.45 * self.len, .014)       # 볼 (입꼬리 뒤로 늘어나는 살 — 주둥이가 긴 종도 1.4cm 까지)
        self.hb = .0065                          # 볼에서 머리·턱 무게가 섞이는 높이 반
        self.fd = .008                           # 턱 밑 살이 턱을 따르다 목으로 넘어가는 폭
        self.cut_len = .004                      # 입꼬리에서 입술 틈이 닫히는 길이 (0.14.40b .003 → .004: 입꼬리가 칼끝처럼 얇지 않게, 더 길면 위 입술 끝이 턱을 따라 처짐)
        self.gap_end = .012                      # 입꼬리 밖에서 가름 면을 밀어내는 양
        self.r_end = 1.5                         # 입꼬리 둥글기 배수
        # 0.14.40b 아래턱: 턱 덩어리를 얼굴·목에 부드럽게 녹이고(붙인 덩어리 X), 위 입술보다 좁고 얇게 들어가 있게
        self.blend = .35 * self.wid if blend is None else blend      # 턱과 얼굴 사이 녹임 반경
        self.inset = .07 * self.wid if inset is None else inset      # 아래턱이 위 입술 안으로 들어간 깊이
        self.top = None                          # 0.14.42 인중 위 끝 y (코 밑) — 만들기 도구가 정하면 입 둘레 짙은 빛 띠를 잘게 나누고 칠함

    def raw(self, q):
        return smin(self.body_f(q), self.jaw_f(q), self.blend)

    def closed(self, q):
        """다문 몸 (아래턱이 위 입술 안으로 들어간 꼴)"""
        return self.raw(q) + self.recess(q)

    def recess(self, q):
        """아래 갈래만 안으로 들어가는 양 (입꼬리 앞 · 입술 선 밑 아래턱 둘레) — 위 입술이 아래턱을 살짝 덮음"""
        e = q[:, 1] - self.ylip(q[:, 0], q[:, 2])
        front = ss(-self.out(q), -.003, .005)
        depth = ss(-e, -.002, .002) * (1 - ss(-e, self.dep * 1.4, self.dep * 1.4 + .012))
        return self.inset * front * depth

    def ylip(self, x, z):
        u = np.clip((z - self.z_c) / self.len, 0, 1)
        y = self.y_lip + self.corner * (1 - u) ** 2 - self.sag * np.sin(np.pi * np.clip(u / .85, 0, 1)) ** 2
        y = y + self.notch * np.exp(-(x / .0035) ** 2) * ss(u, .70, 1.0)
        # 옆: 위 입술(수염 패드 밑 살)이 아래턱 옆을 덮어 내려옴 — 아래턱은 위 주둥이보다 좁음 (정면에서 벌린 입이 넓은 삽이 아니라 둥근 꼴)
        y = y - self.side * ss(np.abs(x), self.x0, self.x0 + .006)
        # 0.14.40c (형선님 12/23 '입이 완만한 원의 일부 — 실제는 한문 八 자'): 인중 밑 가운데가 가장 높고 옆으로 곧게 내려가는 선.
        # 전엔 가운데가 평평하고 옆에서 계단(side)으로 내려가 정면에서 반원처럼 보였음
        if self.slope:
            y = y - self.slope * (np.sqrt(x * x + .0010 ** 2) - .0010)
        return y

    def out(self, q):
        """입 테두리(위에서 본 입술 선: 입꼬리 둘 ±xm 에서 앞끝까지 반 타원) 밖 거리 — 음수면 입술 선 안 (앞·가운데). 입꼬리 뒤와 옆 볼은 양수"""
        rz = self.z_f + .004 - self.z_c; rxm = self.xm
        k = ((np.maximum(q[:, 2] - self.z_c, 0) / rz) ** 4 + (q[:, 0] / rxm) ** 4) ** .25     # 입꼬리 줄(z_c)에서 옆 반너비 xm — 네모에 가까운 타원이라 옆은 주둥이 밖, 입꼬리만 섞임
        return np.maximum(self.z_c - q[:, 2], (k - 1) * min(rz, rxm))

    def _c(self, q):
        return ss(-self.out(q), 0, self.cut_len)

    def _fields(self, q):
        e = q[:, 1] - self.ylip(q[:, 0], q[:, 2])
        dz = -self.out(q)
        u = np.clip((q[:, 2] - self.z_c) / self.len, 0, 1)
        da = self.dep * (.4 + .6 * u)
        df = 1 - ss(-e, da, da + self.fd)
        cheek = (1 - ss(e, -self.hb, self.hb)) * ss(dz, -self.Lc, 0)
        return e, df, cheek

    def weights(self, p):
        """(위 갈래 무게, 아래 갈래 무게) — 벌린 자리 p 에서. 입꼬리 뒤는 둘이 같음"""
        ph = _rotx(p, self.J, -self.th0 / 2)
        _, dfh, ch = self._fields(ph)
        c_h = self._c(ph)
        p1 = _rotx(p, self.J, -self.th0)
        _, df1, _ = self._fields(p1)
        c_1 = self._c(p1)
        wu = (1 - c_h) * ch * dfh
        wl = (1 - c_1) * ch * dfh + c_1 * df1
        return np.clip(wu, 0, 1), np.clip(wl, 0, 1)

    def branches(self, p):
        wu, wl = self.weights(p)
        qu = _unblend(p, self.J, wu, self.th0); ql = _unblend(p, self.J, wl, self.th0)
        c_u, c_l = self._c(qu), self._c(ql)
        cu = (self.ylip(qu[:, 0], qu[:, 2]) - qu[:, 1]) - (1 - c_u) * self.gap_end
        cl = (ql[:, 1] - self.ylip(ql[:, 0], ql[:, 2])) - (1 - c_l) * self.gap_end
        # 입꼬리로 갈수록 입술 둥글기를 키움 — 두 갈래가 얇은 쐐기로 만나며 생기던 조각(입꼬리 털뭉치·가시)을 둥근 입꼬리로
        ru = self.r * (1 + self.r_end * (1 - c_u)); rl = self.r * (1 + self.r_end * (1 - c_l))
        U = smax(self.raw(qu), cu, ru)
        L = smax(self.closed(ql), cl, rl)
        return U, L, wu, wl, qu, ql

    def f_open(self, p):
        out = self.body_f(p)
        J = self.J
        near = (np.abs(p[:, 0]) < self.wid + .02) & (p[:, 2] > self.z_c - self.Lc - .02) & (p[:, 1] > self.y_lip - self.dep - .04) & (p[:, 1] < self.y_lip + .03)
        if near.any():
            U, L, *_ = self.branches(p[near])
            out[near] = np.minimum(U, L)
        return out

    def close(self, v, t):
        """벌린 모습의 그물 점 → 다문 자리 · 턱 무게 · 갈래(아래 = True) · 다문 자리 법선"""
        U, L, wu, wl, qu, ql = self.branches(v)
        low = np.abs(L) < np.abs(U)
        w = np.where(low, wl, wu)
        q = np.where(low[:, None], ql, qu)
        far = (np.abs(v[:, 0]) >= self.wid + .02) | (v[:, 2] <= self.z_c - self.Lc - .02) | (v[:, 1] <= self.y_lip - self.dep - .04) | (v[:, 1] >= self.y_lip + .03)
        q[far] = v[far]; w[far] = 0; low[far] = False
        # 0.14.40c 입꼬리 조각 (페르시안 흰 조각): 입꼬리 바로 안쪽(입술 선 2~3mm 밑, 입꼬리 3mm 안)의 위 갈래 점이 다문 자리로 돌아온 뒤
        # 다문 몸 겉보다 1~2mm 밖에 남아, 위 입술 밑면이 입꼬리에서 작은 턱(조각)처럼 튀어나왔음 — 털이 빠진 자리라 흰 살로 보임.
        # 다문 몸 겉 밖에 남은 입술 둘레 점만 겉면으로 끌어당김 (몸 속 점·입꼬리 뒤 볼은 그대로)
        if os.environ.get("CORNER_PROJ", "1") == "1":
            o = self.out(q); e = q[:, 1] - self.ylip(q[:, 0], q[:, 2])
            pr = (~far) & (self.closed(q) > .0003) & (o > -.008) & (o < .006) & (np.abs(e) < .008)
            if pr.any(): q[pr] = project(self.closed, q[pr])
        w = self.smooth_corner(q, t, w)
        n = vertex_normals(q, t)
        return q, n, w, low

    def smooth_corner(self, q, t, w, it=10):
        """0.14.40b 입꼬리·볼: 그물 이웃끼리 턱 무게를 고르게 — 한 삼각형 안에서 무게가 크게 뛰면 입 벌릴 때 그 삼각형만 길게 늘어나 실 같은 조각(입꼬리 털뭉치)이 됨.
        입 틈 안(위·아래 입술이 떨어진 곳)은 그물이 이어져 있지 않아 섞이지 않음"""
        o = self.out(q)
        e = q[:, 1] - self.ylip(q[:, 0], q[:, 2])
        sel = (o > -.002) & (o < .012) & (np.abs(e) < self.hb * 2.2) & (np.abs(q[:, 0]) < self.wid + .02)
        if not sel.any(): return w
        E = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
        E = np.concatenate([E, E[:, ::-1]])
        deg = np.bincount(E[:, 0], minlength=len(q)).astype(float) + 1
        w = w.astype(float).copy()
        for _ in range(it):
            acc = w.copy()
            np.add.at(acc, E[:, 0], w[E[:, 1]])
            w = np.where(sel, acc / deg, w)
        return w

    def lmax(self, p, fine=.0038):
        """나눌 변 길이 한계 — 입술 둘레(위 입술 선·벌린 아래 입술 선 곁)만 잘게"""
        eu = p[:, 1] - self.ylip(p[:, 0], p[:, 2])
        p1 = _rotx(p, self.J, -self.th0)
        el = p1[:, 1] - self.ylip(p1[:, 0], p1[:, 2])
        # 입술 테두리(입술 선이 겉살과 만나는 곳)만 — 입 안 넓은 면(입천장·입바닥)은 잘게 나누지 않음
        rim = (np.abs(eu) < .0035) & (np.abs(self.closed(p)) < .0035) | (np.abs(el) < .0035) & (np.abs(self.closed(p1)) < .0035)
        zone = rim & (self.out(p) < .004)
        L = np.where(zone, fine, 1.0)
        if self.top is not None:
            # 0.14.42 입 둘레 짙은 빛 띠(lip_zones)·인중이 삼각형 계단으로 보이지 않게 그 띠 겉면만 더 잘게
            band = (lip_dist(self, p, self.top) < LIP_BANDS[2] * 1.1) & (np.abs(self.closed(p)) < .002) | \
                   (lip_dist(self, p1, None) < LIP_BANDS[2] * 1.1) & (np.abs(self.closed(p1)) < .002) & (el < 0)     # 벌린 아래턱 쪽 (다문 자리로 돌려 잼)
            # 겉을 보는 면만 (입 안 벽·입술 틈 안쪽은 칠해도 안 보이고 점만 늘어남): 다문 몸 기울기가 주둥이 바깥(옆·앞)을 향하는 곳
            i = np.nonzero(band)[0]
            if len(i):
                q = np.where((el[i] < 0)[:, None], p1[i], p[i]); h = .0004
                g = np.stack([self.closed(q + np.eye(3)[k] * h) - self.closed(q - np.eye(3)[k] * h) for k in range(3)], 1)
                g /= np.linalg.norm(g, axis=1, keepdims=True) + 1e-12
                rad = np.stack([q[:, 0], np.zeros(len(q)), q[:, 2] - (self.z_c - .010)], 1)
                rad /= np.linalg.norm(rad, axis=1, keepdims=True) + 1e-12
                band[i] = (g * rad).sum(1) > .35
            L = np.where(band, np.minimum(L, .0020), L)
        return L

    def jaw_kind(self, q, w, low):
        """털·빛깔을 '턱'으로 칠할 점: 입술 선 앞의 아래 갈래"""
        return low & (w > .5) & (self.out(q) < -.001)


# 입 안 살빛 (0.14.40): 입천장·잇몸·입바닥 — 다문 몸 속에 든 면(벌릴 때만 보임). 앱은 이 구역을 털 없이 이 빛으로 (DogSkin mouthZone)
MOUTH_RGB = (0.80, 0.50, 0.52)



def mouth_tris(M, q, t, tol=.0009):
    """입 안 면 삼각형: 세 점이 모두 다문 몸 속(tol 넘게)"""
    inside = (M.closed(q) < -tol) & (M.out(q) < .002)
    return inside[t].all(1)


def by_kind(fn, v, n, kind, jk):
    """점마다 부위 함수(fur_fields·pointness 등)를 부름 — jk 인 점은 '턱'으로"""
    out = fn(v, n, kind)
    if jk is None or not jk.any(): return out
    oj = fn(v[jk], n[jk], "jaw")
    if isinstance(out, tuple):
        out = tuple(np.array(a, copy=True) for a in out)
        for a, b in zip(out, oj): a[jk] = b
        return out
    out = np.array(out, copy=True); out[jk] = oj
    return out


def vertex_normals(v, t):
    fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    n = np.zeros_like(v)
    for k in range(3): np.add.at(n, t[:, k], fn)
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-12)


def add_jaw_weight(bi, bw, w):
    """몸 무게에 턱 무게 w 를 섞음 (나머지는 1 - w 로 줄임), 큰 넷만"""
    J = IDX["jaw"]
    bi2 = np.concatenate([bi, np.full((len(w), 1), J)], 1)
    bw2 = np.concatenate([bw * (1 - w)[:, None], w[:, None]], 1)
    o = np.argsort(-bw2, 1)[:, :4]
    bi3 = np.take_along_axis(bi2, o, 1); bw3 = np.take_along_axis(bw2, o, 1)
    bw3[bw3 < .01] = 0
    return bi3, bw3 / (bw3.sum(1, keepdims=True) + 1e-12)


def mouth_bag2(M, q, w, low, margin=.0016):
    """입 안 덩어리(입천장·입바닥·혀) 자리·크기 — 다문 입에서 입술 틈 안쪽(몸 속)에 든 위 갈래 점으로 잼"""
    inside = M.closed(q) < -.0008
    s = inside & ~low & (M.out(q) < 0) & (np.abs(q[:, 1] - M.ylip(q[:, 0], q[:, 2])) < .0015)
    if s.sum() < 6:
        raise RuntimeError(f'입 안 면이 너무 작음 ({s.sum()}점)')
    z0, z1 = q[s, 2].min(), q[s, 2].max()
    zc = (z0 + z1) / 2
    mid = s & (np.abs(q[:, 2] - zc) < (z1 - z0) * .25)
    hw = np.abs(q[mid, 0]).max() if mid.any() else np.abs(q[s, 0]).max()
    yl = float(np.median(M.ylip(q[s, 0], q[s, 2])))
    rx = max(.002, hw * .80 - margin); rz = max(.003, (z1 - z0) / 2 - margin)
    mouth = [0., yl + .0020, float(zc)]; mouthS = [float(rx), .0040, float(rz)]
    lowp = [0., yl - .0020, float(zc)]
    # 0.14.44 (형선님 12/24 394 '혀가 위아래로 통통해 세로로 긴 느낌 — 납작하고 가로로 넓은 형태여야'): 혀 폭을 입 폭의 .60 → .74, 두께는 폭의 .38 까지
    # (전엔 두께 .0035 가 고양이 혀 반폭 .0023 보다 커서 앞에서 세로로 긴 알처럼 보였음). mouth_fit 이 폭을 줄이면 두께도 같이 줄임
    tongue = [0., yl - .0012, float(zc + rz * .1)]; tongueS = [float(rx * .74), float(min(.0030, rx * .74 * .38)), float(rz * .80)]
    return {"mouth": mouth, "mouthS": mouthS, "mouthLow": lowp, "mouthLowS": mouthS, "tongue": tongue, "tongueS": tongueS}


def mouth_fur2(M, q, L, low):
    """다문 입 안쪽(몸 속) 점은 털 없음. 입술 가까이는 털이 점점 짧아져 입술 가장자리는 거의 맨살 (0.14.40b — 벌릴 때 입꼬리에 털뭉치가 튀어나오지 않게)"""
    d = M.closed(q)
    L = L.copy()
    o = M.out(q)
    L[(d < -.0012) & (o < .002)] = 0
    e = np.abs(q[:, 1] - M.ylip(q[:, 0], q[:, 2]))
    k = .12 + .88 * ss(e, M.r * .5, M.r * .5 + .0065)       # 입술 선에서 6~7mm 안 털 짧게
    # 0.14.40c (형선님 12/23 '고양이는 코 아래 입 옆으로 털이 있어야'): 위 입술(수염 패드)은 입술 선 2.5mm 위부터 원래 털 — 벌릴 때 움직이는 건 아래턱이라
    # 위 입술 털은 튀어나오지 않음. 아래 입술은 전처럼 6~7mm
    up = (q[:, 1] - M.ylip(q[:, 0], q[:, 2])) > 0
    k = np.where(up, .12 + .88 * ss(e, M.r * .5, M.r * .5 + .0025), k)
    k = 1 - (1 - k) * (1 - ss(o, .001, .010))                # 입꼬리 뒤 볼로 가며 원래 길이
    sel = d >= -.0012
    L[sel] = L[sel] * k[sel]
    return L


def grad(f, p, e=1e-4):
    return np.stack([f(p + np.eye(3)[i] * e) - f(p - np.eye(3)[i] * e) for i in range(3)], 1) / (2 * e)


def project(f, p, it=3):
    for _ in range(it):
        g = grad(f, p)
        p = p - (f(p) / (np.einsum('ij,ij->i', g, g) + 1e-12))[:, None] * g
    return p


def refine(f, v, t, lmax_fn, rounds=8, only=None, lmax=None):
    """긴 변 나누기 (빨강-초록 나누기): 한계보다 긴 변을 가운데에서 나누고 새 점은 몸 면 위로. 이웃 삼각형도 같은 변을 나눠 틈이 없음"""
    for _ in range(rounds):
        e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
        L = np.linalg.norm(v[e[:, 0]] - v[e[:, 1]], axis=1)
        mid = (v[e[:, 0]] + v[e[:, 1]]) / 2
        if only is not None:
            mark = (L > lmax) & np.tile(only, 3)
        else:
            mark = L > lmax_fn(mid)
        if not mark.any(): break
        # 삼각형마다 가장 긴 변이 표시되면 그 변을 나눔 (가장 긴 변을 나눠 삼각형이 가늘어지지 않게)
        nt = len(t)
        L3 = L.reshape(3, nt).T; M3 = mark.reshape(3, nt).T
        longest = np.argmax(L3, 1)
        want = M3.any(1)
        key = {}
        newp = []
        def kid(a, b):
            k = (a, b) if a < b else (b, a)
            if k not in key:
                key[k] = len(v) + len(newp); newp.append((v[a] + v[b]) / 2)
            return key[k]
        split = np.zeros((nt, 3), bool)
        split[np.arange(nt)[want], longest[want]] = True
        # 이웃과 맞추기: 나눈 변은 그 변을 쓰는 모든 삼각형에서 나눔 (가장 긴 변 규칙을 지킴).
        # 0.14.28: 바뀜이 없을 때까지 (전엔 네 번만 돌아, 무늬 가장자리만 나눌 때 번짐이 덜 끝나 이웃과 어긋난 변 — 그물 틈 — 이 남았음. MeshTests 가 잡음)
        for _r in range(200):
            es = set()
            for fi, k in zip(*np.nonzero(split)):
                a, b = t[fi, k], t[fi, (k + 1) % 3]
                es.add((min(a, b), max(a, b)))
            changed = False
            for fi in range(nt):
                for k in range(3):
                    a, b = t[fi, k], t[fi, (k + 1) % 3]
                    if not split[fi, k] and (min(a, b), max(a, b)) in es:
                        split[fi, k] = True; changed = True
                # 다른 변이 나뉘면 가장 긴 변도 나눔 (모양 좋게)
                if split[fi].any() and not split[fi, longest[fi]]:
                    split[fi, longest[fi]] = True; changed = True
            if not changed: break
        out = []
        for fi in range(nt):
            a, b, c = t[fi]
            sp = split[fi]
            if not sp.any():
                out.append((a, b, c)); continue
            # 가장 긴 변부터 나눔: 가장 긴 변 (k) 가운데 m 과 맞은편 꼭짓점으로 둘로, 나머지 나뉜 변은 그 반쪽에서 다시
            k = longest[fi]
            q = [t[fi, k], t[fi, (k + 1) % 3], t[fi, (k + 2) % 3]]          # q0-q1 이 가장 긴 변
            sk = [sp[k], sp[(k + 1) % 3], sp[(k + 2) % 3]]
            m = kid(q[0], q[1])
            # 반쪽 1: (q0, m, q2), 반쪽 2: (m, q1, q2)
            if sk[2]:     # 변 q2-q0
                m2 = kid(q[2], q[0]); out += [(q[0], m, m2), (m, q[2], m2)]
            else:
                out.append((q[0], m, q[2]))
            if sk[1]:     # 변 q1-q2
                m1 = kid(q[1], q[2]); out += [(m, q[1], m1), (m, m1, q[2])]
            else:
                out.append((m, q[1], q[2]))
        if newp:
            P = project(f, np.array(newp))
            v = np.concatenate([v, P])
        t = np.array(out, int)
    nr = grad(f, v)
    nr /= np.linalg.norm(nr, axis=1, keepdims=True) + 1e-12
    return v, nr, t


# ---------------- 빛깔 그림 (0.14.40): 몸에 펼친 그림으로 털 빛깔을 칠함 ----------------
# 0.14.37 까지 빛깔은 삼각형(변 5mm 남짓)마다 한 단계(구역) — 샴 가면 그라데이션이 계단지고 벵갈 로제트(지름 1~2cm)가 삼각형 두세 개로 뭉개졌음.
# 이제 몸 그물을 펼쳐(xatlas, 두 번째 무늬 좌표 uv1) 그림 한 장(1024², 한 칸 약 0.3mm)에 점마다 빛깔 식을 그대로 칠함 — 삼각형 크기와 상관없이
# 사진처럼 부드러운 그라데이션·또렷한 로제트. 앱은 털 겹마다 이 그림(나이에 맞춰 새끼 그림과 섞음)을 털 가닥 무늬와 곱함 (DogSkin·FurPaint 가 구움).
# 구역(zones)은 그대로 남겨 그림을 못 쓰는 경우(재질을 못 읽을 때)에 씀.
def unwrap(V, T, size=1024, pad=6):
    """(새 점 → 옛 점 번호, 새 삼각형, uv1) — 삼각형 차례는 그대로"""
    import xatlas
    at = xatlas.Atlas()
    at.add_mesh(V.astype(np.float32), T.astype(np.uint32))
    co = xatlas.ChartOptions()
    po = xatlas.PackOptions(); po.resolution = size; po.padding = pad; po.bilinear = True; po.bruteForce = False
    at.generate(co, po)
    vm, it, uvs = at[0]
    return np.asarray(vm, int), np.asarray(it, int).reshape(-1, 3), np.asarray(uvs, float)


def bake(V, N, T, UV, fn, size=1024, dil=8):
    """그림 굽기: 칸마다 삼각형 안 자리·법선을 섞어 fn(자리, 법선, 삼각형 번호) → RGB. 빈 칸은 이웃 빛으로 채움(겹침 경계 번짐 막기)"""
    H = W = size
    img = np.zeros((H, W, 3)); has = np.zeros((H, W), bool)
    P = UV * np.array([W, H]); P[:, 1] = H - P[:, 1]                     # 그림 줄 = (1 - v) × 높이 (RealityKit·softrender 와 같음)
    rows = []; cols = []; tri = []; bary = []
    for ti, (a, b, c) in enumerate(T):
        pa, pb, pc = P[a], P[b], P[c]
        x0 = int(max(0, np.floor(min(pa[0], pb[0], pc[0])))); x1 = int(min(W - 1, np.ceil(max(pa[0], pb[0], pc[0]))))
        y0 = int(max(0, np.floor(min(pa[1], pb[1], pc[1])))); y1 = int(min(H - 1, np.ceil(max(pa[1], pb[1], pc[1]))))
        if x1 < x0 or y1 < y0: continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + .5, np.arange(y0, y1 + 1) + .5)
        gx = gx.ravel(); gy = gy.ravel()
        d = (pb[0] - pa[0]) * (pc[1] - pa[1]) - (pc[0] - pa[0]) * (pb[1] - pa[1])
        if abs(d) < 1e-12: continue
        w1 = ((gx - pa[0]) * (pc[1] - pa[1]) - (pc[0] - pa[0]) * (gy - pa[1])) / d
        w2 = ((pb[0] - pa[0]) * (gy - pa[1]) - (gx - pa[0]) * (pb[1] - pa[1])) / d
        w0 = 1 - w1 - w2
        e = -.02
        ok = (w0 >= e) & (w1 >= e) & (w2 >= e)
        if not ok.any(): continue
        rows.append(gy[ok].astype(int)); cols.append(gx[ok].astype(int)); tri.append(np.full(ok.sum(), ti))
        bary.append(np.clip(np.stack([w0[ok], w1[ok], w2[ok]], 1), 0, 1))
    rows = np.concatenate(rows); cols = np.concatenate(cols); tri = np.concatenate(tri); bary = np.concatenate(bary)
    bary /= bary.sum(1, keepdims=True)
    tv = T[tri]
    Pp = (V[tv] * bary[:, :, None]).sum(1)
    Np = (N[tv] * bary[:, :, None]).sum(1); Np /= np.linalg.norm(Np, axis=1, keepdims=True) + 1e-12
    col = fn(Pp, Np, tri)
    img[rows, cols] = col; has[rows, cols] = True
    for _ in range(dil):                                                  # 빈 칸 채우기 (번짐 막이)
        acc = np.zeros_like(img); cnt = np.zeros((H, W))
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)):
            sh = np.roll(np.roll(has, dy, 0), dx, 1); si = np.roll(np.roll(img, dy, 0), dx, 1)
            acc += si * sh[..., None]; cnt += sh
        fill = ~has & (cnt > 0)
        img[fill] = acc[fill] / cnt[fill, None]; has |= fill
    return img, has


def save_paint(img, path):
    # 빛깔 값은 앱 구역 빛깔(zoneRGB, UIColor = sRGB 값)과 같은 값을 그대로 PNG 에 (PNG 도 sRGB — 앱이 .color 로 읽어 똑같이 풂)
    Image.fromarray((np.clip(img, 0, 1) * 255 + .5).astype(np.uint8), 'RGB').save(path, optimize=True)



def paint_step(V, N, T, per_vertex, fn, look, size=1024):
    """몸 그물을 펼쳐 빛깔 그림 두 장(다 자란·새끼)을 구움 → (점마다 배열들을 새 점 차례로, 새 삼각형, uv1).
    fn(자리, 법선, 삼각형 번호, young) → RGB. 그림: Model/<look>_paint.png · <look>_paint_young.png"""
    vm, T2, uv1 = unwrap(V, T, size)
    V2, N2 = V[vm], N[vm]
    out = {k: a[vm] for k, a in per_vertex.items()}
    # 털 가닥 무늬 좌표(uv0)도 펼친 좌표로 (xatlas 는 몸 어디서나 같은 크기로 펼침 — 6cm 마다 한 장): 세 축 투영(box_uv)이 점을 또 나누지 않게
    e = np.concatenate([T2[:, [0, 1]], T2[:, [1, 2]]])
    k = np.median(np.linalg.norm(V2[e[:, 0]] - V2[e[:, 1]], axis=1) / (np.linalg.norm(uv1[e[:, 0]] - uv1[e[:, 1]], axis=1) + 1e-12))
    out["UV"] = uv1 * k / .06
    for young, suf in ((False, ''), (True, '_young')):
        img, _ = bake(V2, N2, T2, uv1, lambda P, Nn, tri: fn(P, Nn, tri, young), size)
        save_paint(img, os.path.join(OUT, f'{look}_paint{suf}.png'))
    return V2, N2, T2, uv1, out


def write_uv1(f, uv1):
    """몸 파일 끝(삼각형 뒤)에 uv1 — 옛 앱·도구는 이 뒤를 읽지 않음 (meta "uv1": 1)"""
    f.write(uv1.astype('<f4').tobytes())




def eye_carve(p, d, eye, R, shape, tilt, k=.78, blend=.0012, yaw=.10, base=(.92, .9, .92), zshift=.0012):
    """0.14.40c 고양이 눈 자리 (형선님 12/23 '눈이 훨씬 커야, 눈동자가 가운데'): 앱 눈(DogSkin.buildFace)은 앞뒤로 납작한(0.6) 공이라,
    눈 가운데를 얼굴 겉보다 5mm 안에 두면 앞면이 얼굴 속 1~2mm 에 묻혀 — 얼굴이 옆으로 비탈진 바깥쪽 끝만 조금 드러났음 (작은 눈이 바깥에 몰리고
    동공은 묻힘). 앱 눈과 같은 받침(1.2mm 안 · ry(s·yaw) · rz(s·tilt) · (.92,.9,.92)×shape) 앞에 아몬드 구멍(홍채 반지름의 k 배)을 파서
    눈꺼풀 사이로 홍채가 통째로 보이게. 구멍 가장자리는 blend 로 둥글게 (눈꺼풀)"""
    p = np.asarray(p, float)
    es3 = np.array(base, float) * np.asarray(shape, float)     # 개: base = 앱 eyeS (말티즈 .86 · 코카 .74), shape 1, yaw·tilt·zshift 0
    out = d
    for s in (1, -1):
        c = np.array([s * eye[0], eye[1], eye[2] - zshift])
        a1, a2 = s * yaw, s * tilt
        Ry = np.array([[np.cos(a1), 0, np.sin(a1)], [0, 1, 0], [-np.sin(a1), 0, np.cos(a1)]])
        Rz = np.array([[np.cos(a2), -np.sin(a2), 0], [np.sin(a2), np.cos(a2), 0], [0, 0, 1]])
        loc = (p - c) @ (Ry @ Rz)                     # 받침 좌표 (돌림만)
        lx, ly, lz = loc[:, 0] / es3[0], loc[:, 1] / es3[1], loc[:, 2]
        r2 = np.sqrt(lx ** 2 + ly ** 2)
        hole = np.maximum((r2 - k * R) * min(es3[0], es3[1]), -lz - R * .05)
        out = smax(out, -hole, blend)
    return out


def eye_z_at(f, x, y, R, shape_z, base_z=.92, gap=.0010, zshift=.0012, z0=.30, z1=.0):
    """0.14.40c 눈 가운데 z: 얼굴 겉(f = 0, x·y 에서 앞에서 뒤로 찾음)에서 앱 눈(앞뒤 0.6 납작) 앞면이 gap 만큼 안에 오게. 앱이 고양이 눈을 zshift 안으로 옮기는 것까지 셈"""
    lo, hi = z1, z0
    p = lambda z: np.array([[x, y, z]])
    # 앞(z 큼)에서 처음 몸 속으로 들어가는 자리
    zs = np.linspace(z0, z1, 600)
    vals = f(np.stack([np.full(len(zs), x), np.full(len(zs), y), zs], 1))
    k = int(np.argmax(vals < 0))
    hi, lo = zs[k - 1], zs[k]
    for _ in range(40):
        m = (hi + lo) / 2
        if f(p(m))[0] < 0: lo = m
        else: hi = m
    return float(lo) - gap - .6 * R * base_z * shape_z + zshift


def eye_hole(p, eye, R, shape, tilt, k=.78, yaw=.10, base=(.92, .9, .92), zshift=.0012):
    """eye_carve 의 구멍 값 (두 눈 중 작은 것) — 그림에서 눈꺼풀 테(아이라인)를 구멍 가장자리를 따라 칠할 때"""
    p = np.asarray(p, float)
    es3 = np.array(base, float) * np.asarray(shape, float)
    out = np.full(len(p), 9.)
    for s in (1, -1):
        c = np.array([s * eye[0], eye[1], eye[2] - zshift])
        a1, a2 = s * yaw, s * tilt
        Ry = np.array([[np.cos(a1), 0, np.sin(a1)], [0, 1, 0], [-np.sin(a1), 0, np.cos(a1)]])
        Rz = np.array([[np.cos(a2), -np.sin(a2), 0], [np.sin(a2), np.cos(a2), 0], [0, 0, 1]])
        loc = (p - c) @ (Ry @ Rz)
        r2 = np.sqrt((loc[:, 0] / es3[0]) ** 2 + (loc[:, 1] / es3[1]) ** 2)
        out = np.minimum(out, (r2 - k * R) * min(es3[0], es3[1]))
    return out


def lip_line(M, P, w=.0011):
    """0.14.40c 다문 입술 선 (고양이 입술 가장자리의 짙은 살): 입술 선(ylip) 둘레 ±w, 입 테두리 안. 다문 입 틈으로 보이던 입 안 분홍을 가림"""
    e = np.abs(P[:, 1] - M.ylip(P[:, 0], P[:, 2]))
    return (1 - ss(e, w * .55, w)) * (1 - ss(M.out(P), .0015, .0035))


def eye_lmax(q, eye, R, fine=.0016, rad=1.2):
    """눈꺼풀 둘레만 잘게 나눌 변 길이 (구멍 가장자리가 톱니 없이 둥글게)"""
    de = np.minimum(np.linalg.norm(q - np.array([eye[0], eye[1], eye[2]]), axis=1), np.linalg.norm(q - np.array([-eye[0], eye[1], eye[2]]), axis=1))
    return np.where(de < R * rad, fine, 1.0)


# ---------------- 0.14.42 입 둘레 짙은 빛 (형선님 12/23 391 기기: '입 모양은 괜찮아졌는데 컬러 때문에 안 보여 — 사진을 보면 입 자체는 약간 어둡고
# 입에서 바깥으로 살짝 그라데이션이 있어 구분이 됨') ----------------
LIP_BANDS = (.0011, .0024, .0040)          # 입술 선(·인중)에서 거리: 이 안이면 1 · 2 · 3 단계
LIP_AMT = (.46, .27, .10)                  # 0.14.59 (형선님 12/26 '조금만 더 흐리게'): .62·.36·.14 → ×.75
LINE_K = .75                               # 0.14.59 빛깔 그림(샴·벵갈)의 다문 입술 선(lip_line)·벵갈 눈 화장선을 본래 털빛에서 짙은 빛 쪽으로 섞는 양 (전 1). 띠 셋을 옅게 한 것과 같은 비율
# 단계마다 입술 빛 쪽으로 섞는 양 (가장 짙은 1 단계가 입술 선, 바깥으로 옅어짐). 0.14.44 (형선님 12/24 394 '입과 코에서 내려오는 선이 너무 진해 — 조금 더 옅게'): .88·.62·.30 → .62·.36·.14


def lip_dist(M, P, top=None):
    """입술 선(八)과 인중(코 밑 ~ 입술 가운데 세로 줄)까지 거리 (다문 자리 P). 입꼬리 밖(볼 쪽)으로는 빨리 멀어져 입꼬리에서 흐려짐"""
    e = np.abs(P[:, 1] - M.ylip(P[:, 0], P[:, 2]))
    d = e + np.maximum(M.out(P) + .0008, 0) * 1.6
    if top is not None:
        yc = M.ylip(np.zeros(len(P)), P[:, 2])
        ph = np.abs(P[:, 0]) * 3.0 + np.maximum(P[:, 1] - top, 0) * 2 + np.maximum(yc - P[:, 1], 0) * 2 + .0006   # 0.14.44 인중 줄을 가늘고 옅게 (|x|·2.2 → 3.0, +0.6mm — 가장 짙은 단계가 인중엔 거의 안 닿음)
        front = P[:, 2] > M.z_c + .55 * (M.z_f - M.z_c)              # 주둥이 앞면만 (y·|x| 조건과 함께 — 입 안은 구역에서 뺌)
        d = np.minimum(d, np.where(front, ph, 1.))
    return d


def lip_amount(M, P, top=None):
    """빛깔 그림(샴·벵갈)용: 입술 선에서 바깥으로 이어지는 섞는 양 (0 ~ LIP_AMT[0])"""
    top = M.top if top is None else top
    f = lambda d: np.interp(d, [0, LIP_BANDS[0] * .5, LIP_BANDS[1], LIP_BANDS[2] * 1.15], [LIP_AMT[0], LIP_AMT[0], LIP_AMT[1] * .9, 0])
    # 0.14.44 인중(코 ~ 입 세로 줄)은 가장 옅은 단계까지만 (lip_zones 와 같게) — 입술 선 둘레는 그대로
    return np.maximum(f(lip_dist(M, P, None)), np.minimum(f(lip_dist(M, P, top)), LIP_AMT[2]))


def lip_zones(M, v, t, z, mouth_z, top=None, skip=None, phil=True):
    top = (M.top if top is None else top) if phil else None             # 0.14.44 phil=False: 인중(코 ~ 입 세로 줄) 없이 입술 선만 (코카 — 형선님 '코에서 입까지 내려오는 선은 없애고')
    """삼각형 구역 z (다문 자리 v) → 입 둘레 삼각형을 새 구역으로 옮김. 새 구역 = mouth_z + 1 부터, (본래 구역, 단계)마다 하나.
    → (새 z, [[새 구역, 본래 구역, 섞는 양], ...]). skip: 옮기지 않을 삼각형 (귀 등)"""
    c = v[t].mean(1)
    d = lip_dist(M, c, top)
    nt_ = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); nt_ /= np.linalg.norm(nt_, axis=1, keepdims=True) + 1e-12
    rad = np.stack([c[:, 0], np.zeros(len(c)), c[:, 2] - (M.z_c - .010)], 1); rad /= np.linalg.norm(rad, axis=1, keepdims=True) + 1e-12
    d = np.where((nt_ * rad).sum(1) > .2, d, 1.)                       # 겉을 보는 삼각형만 (입술 틈 안쪽 벽은 그대로)
    b = np.select([d < LIP_BANDS[0], d < LIP_BANDS[1], d < LIP_BANDS[2]], [1, 2, 3], 0)
    if top is not None:
        # 0.14.44 (형선님 12/24 '코에서 내려오는 선이 너무 진해 — 옅게'): 인중(코 ~ 입 세로 줄) 자리는 입술 선과 같은 진한 단계로 칠해져
        # 페르시안·말티즈에서 코 밑에 굵은 줄로 보였음 → 인중 때문에만 띠에 든 삼각형은 가장 옅은 단계로
        d0 = lip_dist(M, c, None)
        only = (d0 >= LIP_BANDS[2]) & (b > 0)
        b = np.where(only, 3, b)
    b = np.where(z == mouth_z, 0, b)
    if skip is not None: b = np.where(skip, 0, b)
    z = z.copy(); shade = []; nxt = mouth_z + 1
    for k in (1, 2, 3):
        s = (b == k)
        if not s.any(): continue
        # 단계마다 본래 구역은 많은 것 셋까지만 (구역 하나 = 털 겹마다 재질 하나 — 닥스훈트처럼 빛깔 단계가 많은 몸에서 구역이 수십 개로 늘지 않게).
        # 나머지는 번호가 가장 가까운 것으로 (빛깔 사다리 차례라 가까운 빛)
        cnt = np.bincount(z[s]); top = np.argsort(-cnt)[:3]; top = top[cnt[top] > 0]
        base_of = top[np.argmin(np.abs(z[s][:, None] - top[None, :]), 1)]
        idx = np.nonzero(s)[0]
        for base in top:
            sel = idx[base_of == base]
            z[sel] = nxt; shade.append([int(nxt), int(base), float(LIP_AMT[k - 1])]); nxt += 1
    return z, shade



def whisker_pad(f, c, d=(.55, .05, .83), ln=.058, rgb=(.95, .94, .90)):
    """0.14.42 수염 (몸 파일 "whiskers"): 왼쪽 수염 패드 가운데 c 에서 d 쪽으로 몸 겉까지 간 점(0.4mm 안) — 앱 DogSkin.whiskerLines 가 이 점에서 세 줄 × 네 가닥"""
    c = np.asarray(c, float); d = np.asarray(d, float); d /= np.linalg.norm(d)
    t = np.linspace(0, .03, 601); P = c + np.outer(t, d)
    v = f(P); k = np.nonzero(v > 0)[0]
    t0 = t[k[0]] if len(k) else 0.
    p = c + d * (t0 - .0004)
    return {"pad": [round(float(x), 5) for x in p], "len": ln, "rgb": list(rgb)}




from eyelids import *          # 0.14.46 눈꺼풀 (몸 만들기·그림기·검사가 같이 씀)

if __name__ == "__main__":
    main()
