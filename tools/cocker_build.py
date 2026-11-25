#!/usr/bin/env python3
"""코카스패니얼 몸 그물 만들기 → ios/AnotherFam/Model/cocker.bin (0.12.6)
말티즈(dog_build.py)와 같은 뼈대(같은 자리·같은 동작 dog_anim.bin 을 그대로 씀)에 코카스패니얼 모양·털·빛깔을 입힘.
크기는 말티즈 뼈대 크기로 빚고, 앱이 품종 크기(1.55배 — 어깨 높이 약 37cm)를 곱함. 털 길이는 실제 길이(m)라 크기와 상관없음.
코카스패니얼: 둥근 돔 머리와 뚜렷한 이마 턱(스톱), 넓고 네모난 주둥이에 늘어진 윗입술, 눈높이에서 낮게 달려 턱 아래까지 늘어진
길고 물결진 귀, 깊은 가슴, 몸은 비단결 중간 길이 털에 가슴·배·다리 뒤·꼬리에 긴 장식털, 머리 위·얼굴은 짧은 털.
빛깔(버프): 주둥이·턱·가슴 아래·다리 안쪽은 옅은 크림, 몸은 황금빛, 귀·등은 조금 짙은 황금빛 (구역 셋)
사용: python3 tools/cocker_build.py"""
import os, sys, json, struct
os.environ["AF_SPECIES"] = "dog"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from scipy.spatial import cKDTree
from PIL import Image
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, ss

OUT = DB.OUT
NZ = 3
EYE_C = (0.0215, .2375, .1772)          # 둥근 머리에 반쯤 묻힌 크고 둥근 눈 (말티즈 눈 자리보다 조금 안쪽)


def sdf_body(p):
    d = sd_cone(p, (0, .163, -.104), (0, .166, .056), .049, .054)                 # 몸통
    d = smin(d, sd_ell(p, (0, .140, .030), (.050, .055, .070)), .022)             # 깊은 가슴 (팔꿈치 높이까지)
    d = smin(d, sd_ell(p, (0, .150, -.040), (.046, .040, .060)), .02)             # 배 (조금 올라감)
    d = smin(d, sd_cone(p, (0, .176, .074), (0, .222, .122), .041, .034), .022)   # 목
    d = smin(d, sd_ell(p, (0, .240, .136), (.043, .046, .044)), .014)             # 둥근 돔 머리
    d = smin(d, sd_ell(p, (0, .232, .166), (.026, .022, .016)), .010)             # 이마 턱(스톱)
    d = smin(d, sd_cone(p, (0, .2225, .170), (0, .2185, .205), .0265, .0225), .010)  # 넓고 네모난 주둥이
    d = smin(d, sd_ell(p, (0, .2190, .190), (.0300, .0240, .0210)), .008)              # 0.13.8 사진: 옆으로 넓고 깊은 주둥이 (앞은 그대로 — 코 자리)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0150, .2060, .192), (.0160, .0180, .0190)), .008)  # 늘어진 윗입술 (사진처럼 두툼하게 아래로)
    for s in (1, -1):
        d = smin(d, sd_cone(p, (s*.036, .146, .066), (s*.040, .085, .058), .028, .0185), .018)
        d = smin(d, sd_cone(p, (s*.040, .085, .058), (s*.040, .034, .066), .0185, .0145), .006)
        d = smin(d, sd_ell(p, (s*.040, .0150, .077), (.0185, .0150, .0240)), .008)   # 크고 둥근 발
        d = smin(d, sd_cone(p, (s*.038, .146, -.104), (s*.042, .090, -.084), .037, .0215), .02)
        d = smin(d, sd_cone(p, (s*.042, .090, -.084), (s*.042, .048, -.124), .0205, .0135), .006)
        d = smin(d, sd_cone(p, (s*.042, .048, -.124), (s*.042, .022, -.116), .0135, .0135), .004)
        d = smin(d, sd_ell(p, (s*.042, .0150, -.108), (.0185, .0150, .0240)), .008)
    # 꼬리: 등 높이에서 뒤로 곧게, 짧게 (0.13.8 사진·자료: 짧은 꼬리 — 전엔 길게 뻗은 깃털 꼬리)
    d = smin(d, sd_cone(p, (0, .172, -.124), (0, .181, -.170), .015, .011), .012)
    return d


def sdf_jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .211) * 1.5 + .211
    return sd_cone(q, (0, .211, .158), (0, .2095, .197), .0185, .0135)


def sdf_ear(s):
    """길고 넓은 늘어진 귀: 눈높이(머리 옆 낮게)에서 시작해 턱 아래까지"""
    def f(p):
        d = sd_ell(p, (s*.049, .198, .130), (.0090, .060, .032))    # 0.13.8 사진: 턱 아래 가슴께까지 내려오는 긴 귀
        d = smin(d, sd_ell(p, (s*.046, .246, .134), (.010, .014, .022)), .010)       # 귀 뿌리
        return d
    return f


def bone_segs():
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS and not n.startswith("tail"): segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .240, .136]), np.array([0, .222, .200])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .165, -.125])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .150, .085])))
    # 곧은 꼬리: 첫 뼈는 뿌리 쪽 절반, 둘째 뼈는 끝 쪽 (말티즈의 말린 꼬리 뼈 자리 대신 곧은 선)
    segs[IDX["tail1"]].append((np.array([0, .172, -.126]), np.array([0, .181, -.170])))
    return segs


DB.bone_segs = bone_segs


def fur_fields(v, n, part):
    """털 길이(다 자란 개, 실제 m)·긴 털 정도(0~1)·결"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .030); lg = np.full(N, .25)
    comb = np.tile(np.array([0, -.55, -.40]), (N, 1)) + n * np.array([.20, 0, 0])
    if part == "body":
        # 옆구리 아래·배·가슴: 길게 늘어지는 치마 장식털
        skirt = ss(.150 - y, 0, .04) * (1 - ss(np.abs(x), .055, .07))
        L = L + .040 * skirt; lg = np.maximum(lg, .9 * skirt)
        chest = (z > .040) & (z < .120) & (y < .175)
        L = np.where(chest, .060, L); lg = np.where(chest, .85, lg)
        comb[chest] = (0, -.8, .10)
        # 다리: 앞은 짧고, 뒤쪽(앞다리 뒤·뒷다리 바지)은 긴 장식털, 발은 짧게
        leg = (y < .112) & (np.abs(x) > .014)
        back = leg & (n[:, 2] < -.2)
        L = np.where(leg, .016, L); lg = np.where(leg, .2, lg)
        L = np.where(back, .045 * ss(y, .03, .09) + .016, L); lg = np.where(back, .8, lg)
        L = np.where(y < .030, .011, L)
        comb[leg] = (0, -.75, -.25)
        # 머리: 위는 짧고 매끈(어릴 땐 보송), 얼굴·주둥이는 아주 짧게
        head = z > .108
        L = np.where(head, .013, L); lg = np.where(head, .1, lg)
        comb[head] = np.stack([np.sign(x[head]) * .15, np.full(head.sum(), -.3), np.full(head.sum(), -.55)], 1)
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s*EYE_C[0], EYE_C[1], EYE_C[2]]), axis=1)
            L *= .12 + .88 * ss(de, .010, .026)
        muz = (z > .165) & (y < .238)
        L = np.where(muz, np.minimum(L, .007), L)
        dn = np.linalg.norm((v - np.array(NOSE)) * np.array([1, 1.3, 1]), axis=1)
        L *= .05 + .95 * ss(dn, .010, .030)
        # 꼬리: 아래로 늘어지는 장식털
        tail = z < -.122
        L = np.where(tail, .028, L); lg = np.where(tail, .6, lg)
        comb[tail] = (0, -.8, -.2)
    elif part == "jaw":
        L[:] = .008; lg[:] = .2; comb[:] = (0, -.7, .05)
        L *= .2 + .8 * ss(.2165 - y, .0, .010)
    else:
        # 귀: 길고 물결진 장식털 — 아래로 갈수록 길게
        t = ss(.250 - y, 0, .09)
        L = .024 + .050 * t; lg = .40 + .45 * t       # 아래로 갈수록 길고 물결진 털 (사진의 '머리카락처럼 웨이브 진 귀')
        comb[:] = (0, -.9, 0)
    return L, lg, comb


def zone(v, n, part):
    """빛깔 구역: 0 옅은 크림(주둥이·턱·목 아래·가슴 아래·다리 안쪽·발), 1 황금빛(몸), 2 짙은 황금빛(귀·등줄기·머리 위)"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    if part == "ear": return np.full(len(v), 1.85)
    if part == "jaw": return np.zeros(len(v))
    up = np.clip(n[:, 1], -1, 1)
    t = 1 + .9 * np.clip(up, 0, 1) * ss(y, .16, .20)                          # 등
    t = np.where(z > .108, 1.0 + .7 * np.clip(up, 0, 1), t)                   # 머리 위
    muz = (z > .160) & (y < .232)
    t = np.where(muz, 0.1, t)
    under = (y < .150) & (z > -.02) & (n[:, 1] < -.2)
    t = np.where(under, .35, t)
    feet = y < .035
    t = np.where(feet, .9, t)
    return t


def fur_texture(size=512, seed=17):
    """코카스패니얼 털: 비단결에 굵은 물결 뭉치 (뭉치 800개, 조금 더 큼)"""
    rng = np.random.default_rng(seed)
    n = 800
    pts = rng.random((n, 2))
    for _ in range(12):
        tr = cKDTree(pts, boxsize=1.0)
        d, j = tr.query(pts, 2)
        dv = pts - pts[j[:, 1]]; dv -= np.round(dv)
        pts = (pts + dv / (np.linalg.norm(dv, axis=1, keepdims=True) + 1e-9) * (.024 - np.minimum(d[:, 1:2], .024)) * .5) % 1
    peak = .45 + .55 * rng.random(n) ** .7
    rad = .032 + .014 * rng.random(n)
    gx, gy = np.meshgrid((np.arange(size) + .5) / size, (np.arange(size) + .5) / size)
    P = np.stack([gx.ravel(), gy.ravel()], 1)
    tr = cKDTree(pts, boxsize=1.0)
    d, j = tr.query(P, 6)
    h = np.max(peak[j] * np.clip(1 - d / rad[j], 0, 1) ** 1.2, 1).reshape(size, size)
    h = .12 + .88 * h
    wave = .04 * np.sin(gy * 2 * np.pi * 9 + 2.5 * np.sin(gx * 2 * np.pi * 3))      # 물결 결
    lum = .80 + .20 * h + wave + rng.normal(0, .015, h.shape)
    col = np.zeros((size, size, 3), np.uint8)
    col[..., 0] = np.clip(lum * 255, 0, 255); col[..., 1] = np.clip(lum * 248, 0, 255); col[..., 2] = np.clip(lum * 236, 0, 255)
    hh = np.clip(h * 255, 0, 255).astype(np.uint8)
    return Image.fromarray(col, 'RGB'), Image.fromarray(np.stack([hh, hh, hh], -1), 'RGB')


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(9)
    parts = [("body", sdf_body, (-.09, -.005, -.235), (.09, .31, .24), 5800, None),
             ("jaw", sdf_jaw, (-.03, .188, .13), (.03, .235, .22), 260, ["jaw"]),
             ("earL", sdf_ear(1), (.025, .125, .085), (.075, .275, .180), 360, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.075, .125, .085), (-.025, .275, .180), 360, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail2", "tail3", "tail4")]
            bi, bw = DB.weights(v, allowed)
            # 곧은 꼬리는 꼬리 첫 뼈 하나에 통째로 (말티즈의 말린 꼬리 뼈 자리를 축으로 돌면 꼬리가 꺾여 떨어져 보임) — 뿌리에서 엉덩이와 섞음
            tl = (v[:, 2] < -.112) & (v[:, 1] > .135)
            k = ss(-v[tl, 2], .112, .132)
            bi[tl] = 0; bw[tl] = 0
            bi[tl, 0] = IDX["tail1"]; bi[tl, 1] = IDX["root"]
            bw[tl, 0] = k; bw[tl, 1] = 1 - k
        elif name == "jaw":
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = IDX["jaw"]; bi[:, 1] = IDX["head"]
            k = ss(v[:, 2], .152, .166); bw[:, 0] = k; bw[:, 1] = 1 - k
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            k = ss(.252 - v[:, 1], 0, .02); bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else ("jaw" if name == "jaw" else "ear")
        L, lg, cb = fur_fields(v, n, kind)
        zt = zone(v, n, kind)
        tt = zt[t].mean(1) + rng.normal(0, .18, len(t))
        z = np.clip(np.round(tt), 0, NZ - 1).astype(int)
        if kind == "jaw": z[:] = 0
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형', '구역', np.bincount(z, minlength=NZ))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ).tolist()
    nv, nt = len(V), len(T)
    meta = {"v": 1, "kind": "dog", "look": "cocker", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE_C), "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0104, .0080, .0072], "eyeR": .0102, "hipY": float(REST[IDX["HL0"]][1]), "zones": zones, "fur": "cocker_fur"}
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'cocker.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_cocker_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'cocker_fur_c.png')); h.save(os.path.join(OUT, 'cocker_fur_h.png'))
    print('cocker.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'cocker.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
