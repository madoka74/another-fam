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
    return d


def sdf_jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .212) * 1.5 + .212
    return sd_cone(q, (0, .212, .158), (0, .2105, .1955), .0170, .0120)


def sdf_ear(s):
    def f(p):
        d = sd_ell(p, (s*.050, .234, .136), (.0075, .034, .024))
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
            de = np.linalg.norm(v - np.array([s*EYE[0], EYE[1], EYE[2]]), axis=1)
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


def main():
    os.makedirs(OUT, exist_ok=True)
    box = mouth_box(*MOUTH)
    body_up, jaw_lo = mouth_split(sdf_body, sdf_jaw, box)
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", body_up, (-.085, -.005, -.20), (.085, .31, .235), 5800, None),
             ("jaw", jaw_lo, (-wid - .003, y_lip - dep - .003, z_c - .003), (wid + .003, y_lip + .003, z_f + .003), 420, ["jaw"]),
             ("earL", sdf_ear(1), (.025, .19, .10), (.07, .28, .17), 330, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.07, .19, .10), (-.025, .28, .17), 330, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []
    off = 0
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR")]
            bi, bw = weights(v, allowed)
        elif name == "jaw":
            bi, bw = mouth_jaw_weight(v, z_c)
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            k = ss(.270 - v[:, 1], 0, .02); bw[:, 0] = k; bw[:, 1] = 1 - k
        L, lg, cb = fur_fields(v, n, "body" if bones is None else ("jaw" if name == "jaw" else "ear"))
        if name in ("body", "jaw"): L = mouth_fur(v, n, L, y_lip, z_c, wid, inside=lambda q: np.minimum(sdf_body(q), sdf_jaw(q)))
        if name == "body": bag = mouth_fit(mouth_bag(v, n, y_lip, z_c, wid), lambda q: np.minimum(sdf_body(q), sdf_jaw(q)))
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형')
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    nv, nt = len(V), len(T)
    meta = {"v": 1, "nv": nv, "nt": nt, "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0098, .0078, .0072], "hipY": float(REST[IDX["HL0"]][1]), **bag}
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'dog.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        # 점마다: 자리3 법선3 무늬2 결3 털길이 긴털 뼈4(float) 무게4  = 21 float
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(__file__), '_dog_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT)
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
        k = 1.0
        while k > .2:
            r = r0 * np.array([k, 1, k])
            if (inside_f(_ell_pts(c, r)) < -keep).all(): break
            k -= .04
        out[key + "S" if key != "mouthLow" else "mouthLowS"] = [float(x) for x in r0 * np.array([k, 1, k])]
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


if __name__ == '__main__':
    main()
