#!/usr/bin/env python3
"""닥스훈트 몸 그물 만들기 → ios/AnotherFam/Model/dachshund.bin (+ dachshund_fur_c.png·dachshund_fur_h.png 털 무늬) (0.14.18)
말티즈(dog_build.py)·코카(cocker_build.py)와 같은 방식·같은 뼈 이름: 거리장(SDF)으로 몸을 빚어 마칭큐브 → 줄이기 → 뼈 무게·털 길이·털 결·빛깔 구역.
닥스훈트 (미니어처, 블랙 앤 탄 단모 — 형선님 사진 5장 + 품종 기준):
- 몸: 어깨 높이 약 15cm, 가슴 앞~엉덩이 뒤 약 27cm(어깨 높이의 1.8배), 등은 수평으로 길고 허리가 살짝 들어감
- 가슴: 깊고 앞으로 튀어나온 가슴뼈(용골), 가슴 밑이 땅에서 어깨 높이의 1/3 남짓(약 5cm)
- 다리: 짧고 굵은 다리, 앞다리는 가슴을 감싸듯 붙고 발목에서 발이 살짝 바깥을 봄, 뒷다리는 근육진 넓적다리
- 머리: 길고 곧은 머리 (이마 턱이 얕고, 주둥이가 길게 앞으로 좁아짐), 아몬드꼴 짙은 밤색 눈, 검은 코
- 귀: 머리 옆 높게 붙어 둥글게 늘어진 귀 (볼을 덮고 턱선까지)
- 꼬리: 등줄을 이어 뒤로 길게, 끝으로 가늘어짐
- 털: 아주 짧고 매끈하게 몸에 붙음 (3~5mm)
- 빛깔: 몸은 검정, 탄(적갈색) 무늬 — 눈썹 점, 주둥이 옆·아래턱·볼, 앞가슴 두 점, 다리 아래·발, 뒷다리 안쪽, 꼬리 밑
빛깔 구역 (zone): 0..5 = 검정 → 탄 사다리 여섯 단계, 삼각형마다 디더링으로 섞어 경계가 몇 mm 에 걸쳐 자연스럽게 번짐 (샴 0.14.18 과 같은 방식).
앱은 구역 빛깔을 .bin 의 zoneRGB 에서 읽음 — 종마다 따로 둔 앱 코드 없음.
사용: python3 tools/dachshund_build.py"""
import os, sys, json, struct
os.environ["AF_SPECIES"] = "dog"
os.environ["AF_LOOK"] = "dachshund"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, ss

assert not CAT and LOOK == "dachshund"
OUT = DB.OUT
NLEV = 9
NZ = NLEV
KEY_T = [0, .5, 1.0]
KEY_RGB = [(0.072, 0.060, 0.056), (0.30, 0.17, 0.090), (0.62, 0.36, 0.170)]     # 검정 (살짝 따뜻한 먹색) → 적갈색 탄


def ramp(keys):
    lv = np.linspace(0, 1, NLEV)
    return [tuple(float(np.interp(d, KEY_T, [k[c] for k in keys])) for c in range(3)) for d in lv]


ZONE_RGB = ramp(KEY_RGB)


def sdf_core(p):
    """몸통·가슴·배·엉덩이 (꼬리·다리·목·머리 빼고)"""
    d = sd_cone(p, (0, .113, -.104), (0, .117, .060), .039, .041)                 # 긴 몸통 (등 수평)
    d = smin(d, sd_ell(p, (0, .090, .052), (.034, .044, .066)), .022)             # 깊은 가슴 (밑이 땅에서 약 5cm)
    d = smin(d, sd_ell(p, (0, .106, .094), (.032, .034, .034)), .018)             # 앞으로 튀어나온 가슴뼈
    d = smin(d, sd_ell(p, (0, .099, -.042), (.034, .029, .060)), .020)            # 배 (살짝 들어간 허리)
    d = smin(d, sd_ell(p, (0, .112, -.110), (.037, .037, .034)), .018)            # 엉덩이
    return d


# 머리를 목 위로 들어 올림 (처음 빚은 자리에서 위 2.8cm·앞 0.4cm — 닥스훈트는 목을 세워 머리를 등보다 높이 듦).
# 머리·턱·귀·목 위쪽 거리장은 '되돌린 자리'에서 잼: 목은 가슴 쪽에서 머리 쪽으로 갈수록 서서히 따라 올라감
HD = np.array([0, .028, .004])
def unhead(p):
    w = ss(p[:, 2], .085, .125)[:, None]
    return p - HD * w


def sdf_head(p):
    """길고 곧은 머리: 둥근 머리뼈 + 얕은 이마 턱 + 앞으로 좁아지는 긴 주둥이 + 윗입술"""
    p = unhead(p)
    d = sd_ell(p, (0, .183, .128), (.0255, .0235, .033))                          # 머리뼈
    d = smin(d, sd_ell(p, (0, .181, .152), (.0225, .0185, .022)), .010)           # 눈 둘레·이마 (얕은 스톱)
    d = smin(d, sd_cone(p, (0, .174, .158), (0, .1665, .2045), .0175, .0090), .010)  # 긴 주둥이 (앞으로 좁아짐)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0085, .1610, .186), (.0090, .0085, .0185)), .006)  # 윗입술 (살짝 늘어짐)
    return d


def sdf_body(p):
    d = sdf_core(p)
    d = smin(d, sd_cone(unhead(p), (0, .124, .076), (0, .170, .122), .031, .021), .018)   # 목 (근육진, 어깨에서 비스듬히 세움)
    d = smin(d, sdf_head(p), .010)
    for s in (1, -1):
        # 앞다리: 가슴을 감싸는 위팔 → 팔꿈치 → 짧은 아래팔 → 살짝 바깥을 보는 발
        d = smin(d, sd_cone(p, (s * .029, .104, .088), (s * .034, .062, .074), .0190, .0145), .016)
        d = smin(d, sd_cone(p, (s * .034, .062, .074), (s * .037, .027, .084), .0138, .0108), .005)
        d = smin(d, sd_cone(p, (s * .037, .027, .084), (s * .039, .014, .091), .0105, .0100), .004)
        d = smin(d, sd_ell(p, (s * .0395, .0105, .095), (.0125, .0105, .0170)), .007)
        # 뒷다리: 두툼한 넓적다리 → 무릎 → 정강이 → 비절 → 발
        d = smin(d, sd_cone(p, (s * .031, .112, -.110), (s * .035, .066, -.096), .0255, .0160), .018)
        d = smin(d, sd_cone(p, (s * .035, .066, -.096), (s * .036, .038, -.118), .0135, .0100), .005)
        d = smin(d, sd_cone(p, (s * .036, .038, -.118), (s * .036, .016, -.112), .0098, .0092), .004)
        d = smin(d, sd_ell(p, (s * .036, .0100, -.105), (.0115, .0100, .0160)), .007)
    return smin(d, sdf_tail(p), .010)


def sdf_tail(p):
    d = sd_cone(p, (0, .124, -.136), (0, .120, -.182), .0110, .0076)              # 꼬리: 등줄을 이어 뒤로, 끝으로 가늘게
    d = smin(d, sd_cone(p, (0, .120, -.182), (0, .109, -.222), .0076, .0052), .004)
    return smin(d, sd_cone(p, (0, .109, -.222), (0, .097, -.253), .0052, .0026), .003)


def sdf_jaw(p):
    q = unhead(p); q[:, 1] = (q[:, 1] - .158) * 1.4 + .158
    return sd_cone(q, (0, .1590, .150), (0, .1575, .195), .0108, .0066)            # 길고 가는 아래턱 (윗입술 밑으로 조금만)


EAR_C = lambda s: (s * .0285, .1655, .133)


def sdf_ear(s):
    """둥근 잎 꼴로 늘어진 귀 — 머리 옆 높게(눈 뒤 위) 붙어 볼을 덮고 턱선까지"""
    def f(p):
        p = unhead(p)
        d = sd_ell(p, EAR_C(s), (.0046, .0290, .0205))                         # 넓고 끝이 둥근 귀 (볼에 붙어 늘어짐)
        d = smin(d, sd_ell(p, (s * .0280, .1880, .124), (.0075, .0095, .0170)), .008)   # 귀 뿌리 (머리 위 옆, 눈 뒤)
        return d
    return f


def bone_segs():
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .183, .128]) + HD, np.array([0, .167, .205]) + HD))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .112, -.128])))
    # 깊은 가슴(용골)은 가슴 뼈에 — 앞다리 뼈로 번지면 다리를 들 때 가슴 밑이 같이 끌려감
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .070, .070])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .100, .118])))
    return segs


DB.bone_segs = bone_segs


def fur_fields(v, n, part):
    """털 길이(다 자란 개, m)·긴 털 정도·결 — 아주 짧고 매끈한 털"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .0045); lg = np.full(N, .06)
    comb = np.tile(np.array([0, -.25, -.9]), (N, 1)) + n * np.array([.05, 0, 0])
    if part == "body":
        up = ss(n[:, 1], .5, .85)[:, None]
        comb = comb * (1 - up) + np.array([0, -.05, -1.]) * up
        leg = (y < .085) & (np.abs(x) > .018)
        L = np.where(leg, .0028 + .0010 * ss(y, .02, .07), L)
        comb[leg] = (0, -.9, -.1)
        under = (n[:, 1] < -.3) & (np.abs(x) < .03) & (z > -.13) & (z < .10)
        L = np.where(under, .0050, L)
        head = z > .114
        L = np.where(head, .0030, L)
        comb[head] = np.stack([np.sign(x[head]) * .2, np.full(head.sum(), .1), np.full(head.sum(), -.9)], 1)
        face = z > .150
        L = np.where(face, .0020, L)
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s * EYE[0], EYE[1], EYE[2]]), axis=1)
            L *= .1 + .9 * ss(de, .009, .015)
        dn = np.linalg.norm(v - np.array(NOSE), axis=1)
        L *= .1 + .9 * ss(dn, .006, .013)
        tail = z < -.132
        L = np.where(tail, .0040 + .0020 * (n[:, 1] < -.2), L)
        comb[tail] = (0, -.15, -.95)
    elif part == "jaw":
        L[:] = .0018; comb[:] = (0, -.6, .3)
    else:
        L[:] = .0028; comb[:] = (0, -.95, .05)
    return L, lg, comb


def tan(v, n, part):
    """탄(적갈색) 정도 0~1 — 사진 5장: 경계는 뚜렷하되 몇 mm 에 걸쳐 섞임 (점 무늬는 가운데가 짙고 둘레로 번짐)"""
    vf = unhead(v)                     # 얼굴 무늬는 들어 올리기 전 자리로 잼 (가슴·다리는 그대로)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    fy, fz = vf[:, 1], vf[:, 2]
    if part == "jaw":
        return np.full(len(v), .95)
    if part == "ear":
        return np.zeros(len(v))
    t = np.zeros(len(v))
    # 주둥이 옆·아래 (위쪽 콧등은 검정), 입가
    muz = ss(.1705 - fy, -.002, .006) * ss(fz, .150, .168)
    t = np.maximum(t, muz)
    # 볼 (눈 아래에서 입가까지)
    for s in (1, -1):
        dc = np.linalg.norm((vf - np.array([s * .0215, .1645, .148])) * np.array([1, 1.2, .8]), axis=1)
        t = np.maximum(t, 1 - ss(dc, .006, .012))
        # 눈썹 점
        de = np.linalg.norm((vf - np.array([s * .0165, .1975, .156])) * np.array([1, 1.3, 1]), axis=1)
        t = np.maximum(t, 1 - ss(de, .0035, .0068))
        # 앞가슴 두 점 (가슴뼈 양옆)
        dp = np.linalg.norm((v - np.array([s * .0145, .104, .126])) * np.array([1, .8, 1]), axis=1)
        t = np.maximum(t, (1 - ss(dp, .005, .013)) * .92)
    # 목 아래 (턱 밑에서 이어지는 탄이 목으로 조금)
    th = ss(.160 - fy, 0, .008) * ss(fz, .128, .145) * (1 - ss(np.abs(x), .010, .018)) * (n[:, 1] < -.1)
    t = np.maximum(t, th)
    # 앞다리: 손목 조금 위부터 발까지, 다리 안쪽은 팔꿈치 가까이까지
    fl = (z > .040) & (np.abs(x) > .018)
    inner = np.clip(-n[:, 0] * np.sign(x), 0, 1)
    t = np.where(fl, np.maximum(t, (1 - ss(y, .030, .056)) + (1 - ss(y, .052, .076)) * ss(inner, .3, .7) * .9), t)
    # 뒷다리: 비절 아래 앞쪽·발, 넓적다리 안쪽
    hl = (z < -.070) & (np.abs(x) > .016)
    t = np.where(hl, np.maximum(t, (1 - ss(y, .024, .050)) + (1 - ss(y, .066, .098)) * ss(inner, .3, .7) * .85), t)
    # 발가락 위 검은 줄 (사진 1·3: 발등에 먹빛이 섞임) — 발 앞쪽 윗면만 조금 어둡게
    toe = (y < .022) & (np.abs(x) > .018) & (n[:, 1] > .15)
    fz0 = np.where(z > 0, .095, -.105)
    t = np.where(toe, t * (1 - .40 * ss(z - fz0, -.002, .010) * ss(n[:, 1], .15, .6)), t)
    # 꼬리 밑·항문 둘레
    tb = (z < -.135) * ss(-n[:, 1], .2, .6) * ss(-z, .135, .150) * (1 - ss(-z, .200, .235))
    t = np.maximum(t, tb * .9)
    dv = np.linalg.norm(v - np.array([0, .106, -.146]), axis=1)
    t = np.maximum(t, (1 - ss(dv, .006, .012)) * .9)
    return np.clip(t, 0, 1)


def fur_texture(size=512, seed=41):
    """닥스훈트 털: 짧고 매끈한 결 (샴보다 조금 굵은 가닥)"""
    return DB.strand_texture(size, seed, n=18000, r0=.0050, r1=.0034, nc=3600, spread=.0055, tint=(255, 255, 255), lum0=.92)


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(37)
    # 0.14.22: 몸 상자 위를 .220 → .250 — 0.14.18 에 머리를 2.8cm 들어 올리며 머리뼈 꼭대기(약 .235)가 상자 밖으로 나가
    # 마칭큐브가 머리 위를 평평하게 잘라 구멍이 났음 (형선님 '머리 안이 비어 보임'). 검사: ios/Spec MeshTests (모든 종 그물 닫힘)
    parts = [("body", sdf_body, (-.080, -.004, -.270), (.080, .250, .230), 7600, None),
             ("jaw", sdf_jaw, (-.020, .164, .136), (.020, .202, .214), 220, ["jaw"]),
             ("earL", sdf_ear(1), (.016, .142, .100), (.050, .234, .172), 300, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.050, .142, .100), (-.016, .234, .172), 300, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    tails = [IDX[k] for k in ("tail1", "tail2", "tail3", "tail4")]
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            # 몸: 꼬리 뼈는 몸에서 튀어나온 꼬리 점에만 (엉덩이가 꼬리 흔들기에 끌려가지 않게 — 0.13.69 코카에서 배운 것)
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail1", "tail2", "tail3", "tail4")]
            bi, bw = DB.weights(v, allowed)
            tl = (v[:, 2] < -.120) & (v[:, 1] > .085) & (sdf_core(v) > .001)
            bt, wt = DB.weights(v[tl], tails + [IDX["root"]])
            k = ss(-v[tl, 2], .128, .146)[:, None]
            wt = wt * k; bw0 = bw[tl] * (1 - k)
            bi_t = np.concatenate([bt, bi[tl]], 1); bw_t = np.concatenate([wt, bw0], 1)
            o = np.argsort(-bw_t, 1)[:, :4]
            bi[tl] = np.take_along_axis(bi_t, o, 1); w4 = np.take_along_axis(bw_t, o, 1)
            bw[tl] = w4 / (w4.sum(1, keepdims=True) + 1e-12)
        elif name == "jaw":
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = IDX["jaw"]; bi[:, 1] = IDX["head"]
            k = ss(v[:, 2], .152, .164); bw[:, 0] = k; bw[:, 1] = 1 - k
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            # 귀 뿌리에서 끝까지 서서히 귀 뼈로 (귀가 나무판처럼 한 덩어리로 움직이지 않게 — 0.13.55 코카)
            k = ss(.216 - v[:, 1], 0, .055) ** 1.3; bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else ("jaw" if name == "jaw" else "ear")
        L, lg, cb = fur_fields(v, n, kind)
        tt = np.clip(tan(v, n, kind)[t].mean(1), 0, 1) * (NLEV - 1)
        z = np.minimum(NLEV - 1, np.floor(tt + rng.random(len(t))).astype(int))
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
    meta = {"v": 1, "kind": "dog", "look": "dachshund", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0074, .0058, .0055], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones,
            "mouth": [0, .1870, .1920], "mouthS": [.0090, .0040, .0150], "tongue": [0, .1905, .1920], "tongueS": [.0058, .0022, .0125],
            "fur": "dachshund_fur",
            # 빛깔 값 (0.14.16 DogPaint — 앱이 있으면 씀): 구역 빛깔(새끼도 같은 블랙 앤 탄), 털 뿌리 그늘
            "zoneRGB": [list(c) for c in ZONE_RGB], "zoneRGBYoung": [list(c) for c in ZONE_RGB], "rootK": .85,
            "eyeRGB": [0.15, 0.080, 0.042]}   # 짙은 밤색 눈 (사진 4·5: 검은 털 위에서도 갈색이 보임)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'dachshund.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_dachshund_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ,
             EYE=np.array(EYE), NOSE=np.array(NOSE), EYER=EYE_R)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'dachshund_fur_c.png')); h.save(os.path.join(OUT, 'dachshund_fur_h.png'))
    print('dachshund.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'dachshund.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    if '--check' in sys.argv:
        P = np.array([[s * EYE[0], EYE[1], EYE[2]] for s in (1,)] + [list(NOSE)])
        print('eye sdf', sdf_body(P[:1]), 'nose sdf', sdf_body(P[1:]))
        sys.exit()
    main()
