#!/usr/bin/env python3
"""샴 고양이 몸 그물 만들기 → ios/AnotherFam/Model/siamese.bin (+ siamese_fur_c.png·siamese_fur_h.png 털 무늬) (0.14.16)
페르시안(cat_build.py)과 같은 방식·같은 뼈 이름: 거리장(SDF)으로 몸을 빚어 마칭큐브 → 줄이기 → 뼈 무게·털 길이·털 결·무늬 좌표.
샴의 생김새 (형선님 사진 8장 + 품종 기준):
- 가늘고 긴 몸, 길고 가는 다리(뒷다리가 조금 더 길어 엉덩이가 어깨보다 높음), 작고 갸름한 타원 발, 가늘고 긴 채찍 꼬리
- 머리는 쐐기꼴: 귀 끝에서 주둥이 끝까지 곧은 세모, 옆에서 보면 이마에서 코끝까지 거의 곧은 선, 긴 주둥이·작은 턱
- 크고 밑이 넓은 세모 귀가 머리 양옆으로 벌어짐 (쐐기를 이어 감), 아몬드 꼴로 비스듬한 깊은 파란 눈
- 털은 아주 짧고 몸에 붙음 (2~4mm) — 털이 부풀리지 않으니 몸 모양·관절 움직임이 그대로 보임
- 빛깔 (씰 포인트): 몸은 상아빛 크림, 얼굴 가면·귀·다리 아래·꼬리가 짙은 밤갈색(포인트), 등·옆구리는 옅은 황갈색 그늘, 가슴·배는 가장 밝음.
  새끼는 거의 흰 몸에 포인트가 옅게 (자라며 짙어짐 — 앱이 zoneRGBYoung 과 섞음)
빛깔 구역 (zone, 0.14.18): 0 가장 밝음(가슴·배·목 아래) · 1~8 짙음 사다리(크림 → 그늘 → 포인트), 삼각형마다 디더링으로 섞어 경계 없이 번짐
앱은 구역 빛깔을 .bin 의 zoneRGB(다 자란)·zoneRGBYoung(새끼)에서 읽음 — 종마다 따로 둔 앱 코드 없음.
사용: python3 tools/siamese_build.py"""
import os, sys, json, struct
os.environ["AF_SPECIES"] = "cat"
os.environ["AF_LOOK"] = "siamese"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from PIL import Image
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, ss, seg_dist

assert CAT and LOOK == "siamese"
OUT = DB.OUT
# 0.14.18: 구역을 '짙음 사다리'로 — 전엔 구역 다섯(크림·그늘·띠·포인트·가장 밝음)의 단색이라 포인트 경계가 칼로 자른 듯했고
# (형선님: '검정 마스크와 스타킹을 신은 것 같다'), 포인트 빛깔도 거의 검정(0.22, 0.15, 0.115)이었음.
# 이제 구역 0 = 가장 밝음(가슴·배·목 아래), 구역 1..8 = 짙음 0 → 1 을 여덟 단계로 나눈 빛깔. 삼각형마다 짙음 값을
# 단계 사이에서 무작위로 섞어(디더링) 고르므로, 평균 빛깔이 짙음 값을 그대로 따라가 경계 없이 번짐.
# 빛깔 열쇠 (사진 8장 평균 — 짙은 씰 포인트 두 장, 옅은 포인트·새끼 여섯 장): 포인트 끝은 따뜻한 밤갈색, 검정 아님.
NLEV = 8
NZ = 1 + NLEV
KEY_D = [0, .20, .45, .70, 1.0]
# 0.14.24 (형선님 사진 5장 — '전체가 너무 흐려. 그라데이션은 양쪽 진한 부분에서 자연스레 섞이는 것'): 포인트 끝을 사진처럼 짙은 씰 갈색으로
# (0.14.18 은 끝이 0.31 로 옅어 얼굴·다리가 흐린 밤색이었음). 짙은 곳(가면·귀·발·꼬리)은 넓게 짙고, 몸 크림과 만나는 띠에서만 섞임
KEY_RGB = [(0.92, 0.86, 0.76), (0.79, 0.67, 0.53), (0.50, 0.37, 0.28), (0.27, 0.185, 0.14), (0.155, 0.105, 0.08)]
# 새끼: 몸은 더 하얗고 포인트는 옅은 갈색 — 그래도 가면·귀·발이 또렷이 보이게 (자라며 다 자란 빛깔로 — 앱이 나이로 섞음)
KEY_RGB_YOUNG = [(0.96, 0.93, 0.88), (0.89, 0.82, 0.73), (0.69, 0.58, 0.49), (0.49, 0.39, 0.32), (0.37, 0.28, 0.23)]
BRIGHT, BRIGHT_YOUNG = (0.97, 0.94, 0.88), (0.98, 0.96, 0.93)


# 0.14.24: 사다리 단계를 크림 쪽에 촘촘히 — 등 그늘(짙음 0.1~0.3)이 옆 단계와 빛깔 차가 작아 디더링이 얼룩으로 보이지 않게
LEV_D = [0.0, .08, .17, .28, .42, .58, .75, 1.0]
assert len(LEV_D) == NLEV


def ramp(keys):
    lv = LEV_D
    return [tuple(float(np.interp(d, KEY_D, [k[c] for k in keys])) for c in range(3)) for d in lv]


ZONE_RGB = [BRIGHT] + ramp(KEY_RGB)
ZONE_RGB_YOUNG = [BRIGHT_YOUNG] + ramp(KEY_RGB_YOUNG)


def sdf_core(p):
    """몸통·가슴·엉덩이·목 (꼬리·다리·머리 빼고) — 꼬리 무게를 몸에서 튀어나온 꼬리에만 주려고"""
    d = sd_cone(p, (0, .164, -.094), (0, .170, .048), .040, .041)                 # 몸통 (가늘고 김)
    d = smin(d, sd_ell(p, (0, .156, .050), (.034, .046, .040)), .02)              # 좁고 깊은 가슴
    d = smin(d, sd_ell(p, (0, .160, -.022), (.038, .034, .074)), .02)             # 배 (살짝 들어간 허리)
    d = smin(d, sd_ell(p, (0, .163, -.088), (.039, .041, .046)), .02)             # 엉덩이
    return d


def sdf_head(p):
    """쐐기꼴 머리: 납작하고 좁은 머리뼈 + 앞으로 좁아지는 얼굴 + 광대 + 눈 둘레 + 긴 주둥이"""
    d = sd_ell(p, (0, .223, .106), (.0255, .023, .032))                          # 머리뼈 (위가 납작, 좁음)
    d = smin(d, sd_cone(p, (0, .219, .116), (0, .2045, .163), .0225, .0105), .012)  # 얼굴: 앞으로 곧게 좁아짐 (쐐기)
    d = smin(d, sd_ell(p, (0, .2175, .137), (.0245, .0165, .0235)), .010)         # 눈 둘레 (얼굴 너비 — 눈이 박힐 자리)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0150, .2105, .124), (.0110, .0125, .021)), .010)   # 광대 (세모 얼굴의 옆선)
    d = smin(d, sd_ell(p, (0, .2005, .1625), (.0115, .0095, .0125)), .008)        # 주둥이 끝 (좁고 긺)
    d = smin(d, sd_ell(p, (0, .2085, .1600), (.0070, .0060, .0120)), .006)        # 콧등 (이마에서 코로 곧게)
    return d


def sdf_body(p):
    d = sdf_core(p)
    d = smin(d, sd_cone(p, (0, .176, .062), (0, .206, .102), .026, .020), .016)   # 길고 가는 목
    d = smin(d, sdf_head(p), .012)
    for s in (1, -1):
        # 앞다리: 가는 어깨 → 팔꿈치 → 손목 → 작고 갸름한 발
        d = smin(d, sd_cone(p, (s * .032, .150, .064), (s * .036, .090, .056), .021, .0135), .016)
        d = smin(d, sd_cone(p, (s * .036, .090, .056), (s * .036, .036, .066), .0118, .0090), .005)
        d = smin(d, sd_cone(p, (s * .036, .036, .066), (s * .036, .015, .072), .0090, .0086), .004)   # 손목 → 발 (발이 떨어져 보이지 않게)
        d = smin(d, sd_ell(p, (s * .036, .0105, .075), (.0112, .0105, .0162)), .008)
        # 뒷다리: 긴 넓적다리 → 무릎 → 정강이 → 높은 비절 → 발
        d = smin(d, sd_cone(p, (s * .034, .158, -.092), (s * .039, .098, -.068), .029, .0155), .018)
        d = smin(d, sd_cone(p, (s * .039, .098, -.068), (s * .039, .052, -.108), .0132, .0090), .005)
        d = smin(d, sd_cone(p, (s * .039, .052, -.108), (s * .039, .016, -.100), .0090, .0085), .004)
        d = smin(d, sd_ell(p, (s * .039, .0105, -.090), (.0108, .0105, .0170)), .008)
    tp = [REST[IDX[n]] for n in ("tail1", "tail2", "tail3", "tail4")] + [np.array(TIPS["tail4"])]
    tr = [.0105, .0088, .0074, .0060, .0040]                                       # 가늘고 끝으로 갈수록 뾰족한 채찍 꼬리
    d = smin(d, sd_cone(p, (0, .164, -.124), tp[0], .017, tr[0]), .010)
    for i in range(4):
        d = smin(d, sd_cone(p, tp[i], tp[i + 1], tr[i], tr[i + 1]), .003)
    return d


def sdf_jaw(p):
    return sd_cone(p, (0, .1950, .134), (0, .1940, .1585), .0105, .0068)          # 작고 좁은 턱


def ear_frame(s):
    base = np.array([s * .026, .234, .106]); tip = np.array([s * .058, .274, .104])   # 쐐기 얼굴 선을 이어 바깥으로 벌어진 귀
    u = tip - base; u /= np.linalg.norm(u)
    n = np.array([s * .30, .05, 1.0]); n -= n.dot(u) * u; n /= np.linalg.norm(n)     # 귀 앞면: 앞·조금 바깥
    b = np.cross(u, n)
    return base, u, n, b


def sdf_ear(s):
    base, u, n, b = ear_frame(s)
    def f(p):
        q = p - base
        a, w, c = q @ u, q @ b, q @ n
        loc = np.stack([w, a, c], 1)
        # 크고 밑이 넓은 세모 귀: 밑은 넓게(2.2cm), 끝으로 곧게 좁아져 끝이 살짝 둥긂. 얇은 판, 앞면은 오목(귓속)
        d1 = sd_ell(loc, (0, .010, -.0004), (.0185, .0150, .0040))
        d2 = sd_ell(loc, (0, .026, -.0008), (.0105, .0150, .0034))
        d3 = sd_ell(loc, (0, .040, -.0010), (.0044, .0090, .0028))
        d = smin(smin(d1, d2, .006), d3, .005)
        cup = sd_ell(loc, (0, .020, .0034), (.0140, .0200, .0030))              # 귓속 오목
        return np.maximum(d, -cup)
    return f


def bone_segs():
    """뼈마다 선분 — 샴 머리·몸통 덧선 (cat_build 와 같은 꼴, 샴 자리)"""
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .224, .110]), np.array([0, .204, .166])))
    segs[IDX["head"]].append((np.array([.018, .212, .128]), np.array([-.018, .212, .128])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .164, -.120])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .160, .080])))
    return segs


DB.bone_segs = bone_segs


def fur_fields(v, n, part):
    """털 길이(다 자란 고양이, m)·긴 털 정도(0~1)·결. 샴은 아주 짧고 몸에 붙은 털 (몸 3.5mm, 얼굴·발 2mm 남짓)"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .0024); lg = np.full(N, .06)
    comb = np.tile(np.array([0, -.30, -.85]), (N, 1)) + n * np.array([.05, 0, 0])        # 앞에서 뒤로 눕힌 결
    if part == "body":
        leg = (y < .118) & (np.abs(x) > .014)
        L = np.where(leg, .0015 + .0008 * ss(y, .03, .11), L)
        comb[leg] = (0, -.9, -.1)
        belly = (y < .135) & (np.abs(x) < .03)
        L = np.where(belly, .0030, L)
        head = z > .092
        L = np.where(head, .0016, L)
        comb[head] = np.stack([np.sign(x[head]) * .25, np.full(head.sum(), .15), np.full(head.sum(), -.9)], 1)
        face = (z > .135)
        L = np.where(face, .0011, L)
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s * EYE[0], EYE[1], EYE[2]]), axis=1)
            L *= .1 + .9 * ss(de, .011, .018)
        dn = np.linalg.norm(v - np.array(NOSE), axis=1)
        L *= .1 + .9 * ss(dn, .006, .014)
        tail = z < -.128
        L = np.where(tail, .0022, L)
        comb[tail] = (0, -.15, -.95)
    elif part == "jaw":
        L[:] = .0012; comb[:] = (0, -.6, .2)
    else:
        fr = np.stack([np.sign(x) * .30, np.full(N, .05), np.ones(N)], 1)
        fr /= np.linalg.norm(fr, axis=1, keepdims=True)
        inner = (n * fr).sum(1) > 0.2
        L[:] = .0010
        L = np.where(inner, .0016, L)                                                      # 귓속은 털이 거의 없고 아주 가는 털만
        comb[:] = (0, .4, -.2)
    return L, lg, comb


def pointness(v, n, part):
    """포인트 짙음 0~1 (0.14.18: 넓고 부드러운 번짐). 사진 8장에서 본 것:
    - 얼굴 가면: 코·주둥이가 가장 짙고, 눈 둘레를 지나 이마·볼로 갈수록 천천히 옅어져 크림과 섞임 (이마는 옅은 황갈색)
    - 귀: 짙되 밑동은 조금 옅음
    - 다리: 팔꿈치·무릎 위부터 아주 옅게 시작해 발로 갈수록 짙어짐 (발끝이 가장 짙음) — 무릎 위 넓적다리는 몸 그늘
    - 꼬리: 뿌리는 그늘빛, 끝으로 갈수록 짙어짐
    - 몸: 등·옆구리 위와 엉덩이에 옅은 황갈색 그늘 (다 자랄수록 — 새끼 빛깔은 zoneRGBYoung 이 옅게)"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    # 0.14.24: 짙은 곳은 넓게 꽉 짙고(1.0) 가장자리 띠에서만 크림으로 섞임 — 0.14.18 은 가운데부터 바로 옅어지기 시작해(거듭제곱 번짐) 얼굴·다리 전체가 흐렸음
    if part == "ear":
        return .94 + .06 * ss(y, .238, .262)
    if part == "jaw":
        return .80 + .20 * ss(z, .138, .156)               # 턱도 가면 (사진: 턱 아래까지 짙음)
    # 얼굴 가면: 코·주둥이·눈 둘레·턱이 꽉 짙고, 이마·볼로 가는 띠(약 3cm)에서 크림과 섞임
    e = np.linalg.norm((v - np.array([0, .212, .160])) * np.array([.85, 1.0, 1.05]), axis=1)
    m = 1 - ss(e, .024, .060)
    for s in (1, -1):
        # 눈에서 귀 밑으로 이어지는 옅은 줄 (트레이서리)
        m = np.maximum(m, .45 * (1 - ss(seg_dist(v, np.array([s * .020, .222, .140]), np.array([s * .026, .236, .110])), .003, .014)))
    m *= ss(z, .094, .124)                                # 뒷머리·목으로는 사라짐
    # 다리: 앞다리는 팔꿈치(약 9cm) 아래, 뒷다리는 무릎 아래가 꽉 짙고, 그 위 넓적다리로 띠를 이루며 크림과 섞임
    leg = (np.abs(x) > .010)
    fr = z > 0
    lp = np.where(fr, 1 - ss(y, .072, .128), 1 - ss(y, .082, .140))
    lp = lp * leg * (1 - ss(y, .128, .152))
    # 꼬리: 뿌리에서 조금 지나면 꽉 짙음
    tp = ss(-z, .116, .168) * (y > .04)
    # 몸 그늘: 등·옆구리 위쪽은 옅은 황갈색 (위를 볼수록), 엉덩이 쪽이 조금 더 — 다 자란 샴의 등 안장
    up = np.clip(n[:, 1], -1, 1)
    # (짙음 0.22 까지만 — 크림과 가까운 단계 안에서 섞여 얼룩 없이 은은한 황갈색)
    sh = (.08 + .12 * np.clip(up, 0, 1)) * ss(y, .140, .190) * (1 - ss(z, .060, .105)) + .05 * ss(-z, .03, .12) * ss(y, .12, .19)
    sh = np.where(z > .092, .12 * ss(-n[:, 2], -.2, .8) * ss(y, .212, .24), sh)            # 뒷머리·이마 위 옅은 그늘
    p = np.maximum.reduce([m, lp, tp, sh])
    return np.clip(p, 0, 1)


def brightest(v, n, part):
    """가장 밝은 곳 (구역 0): 가슴 앞·배·목 아래 — 몸 그늘보다 밝은 크림"""
    if part != "body":
        return np.zeros(len(v))
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    dn = np.clip(-n[:, 1], 0, 1)
    b = ss(.140, .115, y) * (np.abs(x) < .032) * (np.abs(z) < .09)                # 배 아래
    b = np.maximum(b, (1 - ss(np.abs(x), .016, .030)) * ss(z, .045, .075) * (y < .175) * (y > .110))   # 가슴 앞
    b = np.maximum(b, (z > .075) * (z < .125) * (y < .192) * (1 - ss(np.abs(x), .012, .024)) * dn)    # 목 아래
    return np.clip(b, 0, 1)


def fur_texture(size=512, seed=23):
    """샴 털: 아주 가늘고 촘촘한 짧은 털 (벨벳 같은 결)"""
    return DB.strand_texture(size, seed, n=22000, r0=.0040, r1=.0028, nc=5000, spread=.0045, tint=(255, 253, 249), lum0=.93)


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(31)
    parts = [("body", sdf_body, (-.085, -.004, -.285), (.085, .262, .190), 6400, None),
             ("jaw", sdf_jaw, (-.020, .180, .118), (.020, .208, .170), 200, ["jaw"]),
             ("earL", sdf_ear(1), (.004, .222, .088), (.078, .292, .128), 300, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.078, .222, .088), (-.004, .292, .128), 300, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    tails = [IDX[k] for k in ("tail1", "tail2", "tail3", "tail4")]
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            # 몸: 꼬리 뼈는 빼고 무게를 줌 → 몸에서 튀어나온 꼬리 점만 꼬리 뼈(+뿌리에서 엉덩이와 섞음) — 0.13.69 코카에서 배운 것:
            # 꼬리 무게가 엉덩이에 번지면 꼬리를 흔들 때마다 엉덩이가 흔들림
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail1", "tail2", "tail3", "tail4")]
            bi, bw = DB.weights(v, allowed)
            tl = (v[:, 2] < -.118) & (v[:, 1] > .040) & (sdf_core(v) > .001)
            bt, wt = DB.weights(v[tl], tails + [IDX["root"]])
            k = ss(-v[tl, 2], .124, .142)[:, None]
            # 뿌리 쪽은 엉덩이(뿌리) 무게와 섞음: 꼬리 무게 k, 나머지는 원래 몸 무게
            wt = wt * k; bw0 = bw[tl] * (1 - k)
            bi_t = np.concatenate([bt, bi[tl]], 1); bw_t = np.concatenate([wt, bw0], 1)
            o = np.argsort(-bw_t, 1)[:, :4]
            bi[tl] = np.take_along_axis(bi_t, o, 1); w4 = np.take_along_axis(bw_t, o, 1)
            bw[tl] = w4 / (w4.sum(1, keepdims=True) + 1e-12)
        elif name == "jaw":
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = IDX["jaw"]; bi[:, 1] = IDX["head"]
            k = ss(v[:, 2], .136, .146); bw[:, 0] = k; bw[:, 1] = 1 - k
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            k = ss(v[:, 1], .236, .252); bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else ("jaw" if name == "jaw" else "ear")
        L, lg, cb = fur_fields(v, n, kind)
        pt = pointness(v, n, kind)
        br = brightest(v, n, kind)
        # 구역 (0.14.18): 삼각형 짙음 = 꼭짓점 평균 → 사다리 여덟 단계 사이에서 무작위로 섞어 고름(디더링) — 평균 빛깔이 짙음을 그대로 따라감.
        # 가장 밝은 곳(가슴·배·목 아래)도 크림과 같은 방식으로 섞음
        tt = np.interp(np.clip(pt[t].mean(1), 0, 1), LEV_D, np.arange(NLEV))
        lvl = np.minimum(NLEV - 1, np.floor(tt + rng.random(len(t))).astype(int))
        z = 1 + lvl
        bb = br[t].mean(1) * (1 - np.clip(pt[t].mean(1) * 4, 0, 1))
        z = np.where((lvl == 0) & (rng.random(len(t)) < bb), 0, z)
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
    meta = {"v": 1, "kind": "cat", "look": "siamese", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0062, .0042, .0034], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones,
            "mouth": [0, .1960, .1470], "mouthS": [.0070, .0026, .0085], "tongue": [0, .1975, .1470], "tongueS": [.0042, .0016, .0072],
            "fur": "siamese_fur",
            # 0.14.16 빛깔·얼굴 값 (앱이 있으면 쓰고 없으면 종류 기본값): 구역 빛깔(다 자란·새끼), 털 뿌리 그늘, 눈·코 빛깔, 눈 꼴·기울기
            "zoneRGB": [list(c) for c in ZONE_RGB], "zoneRGBYoung": [list(c) for c in ZONE_RGB_YOUNG], "rootK": .86,
            "eyeRGB": [.40, .58, .78], "eyeRGBYoung": [.36, .52, .72], "noseRGB": [.24, .17, .15],
            "eyeShape": [1.05, .66, .90], "eyeTilt": .32}
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'siamese.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_siamese_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'siamese_fur_c.png')); h.save(os.path.join(OUT, 'siamese_fur_h.png'))
    print('siamese.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'siamese.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
