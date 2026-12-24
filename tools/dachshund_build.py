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
import dogrig as RG
# 0.14.43 몸은 옛 자리(REST0 …)로 빚고 적을 때 RG.warp_p 로 옮김 (dogrig BODY_WARP — 몸 펴기·고개 들기)
REST = RG.REST0.copy(); TIPS = dict(RG.TIPS0); EYE = RG.EYE0; NOSE = RG.NOSE0; PAW_FRONT = RG.PAW_FRONT0.copy(); PAW_HIND = RG.PAW_HIND0.copy()
EXTRA = [dict(e) for e in RG.EXTRA0]
DB.REST, DB.TIPS, DB.EYE, DB.NOSE, DB.PAW_FRONT, DB.PAW_HIND = REST, TIPS, EYE, NOSE, PAW_FRONT, PAW_HIND


def rest_all():
    return np.concatenate([REST, np.array([e["r"] for e in EXTRA], float)])

assert not CAT and LOOK == "dachshund"
OUT = DB.OUT
NLEV = 9
NZ = NLEV
KEY_T = [0, .5, 1.0]
KEY_RGB = [(0.040, 0.043, 0.054), (0.27, 0.16, 0.085), (0.62, 0.36, 0.170)]     # 0.14.28: 윤기 있는 검정 (살짝 푸른 먹빛) → 적갈색 탄


def ramp(keys):
    lv = np.linspace(0, 1, NLEV)
    return [tuple(float(np.interp(d, KEY_T, [k[c] for k in keys])) for c in range(3)) for d in lv]


ZONE_RGB = ramp(KEY_RGB)


def sdf_core(p):
    """몸통·가슴·배·엉덩이 (꼬리·다리·목·머리 빼고) — 0.14.28: 곧고 평평한 등, 깊고 앞으로 튀어나온 가슴, 뒤로 갈수록 살짝 올라붙는 배"""
    d = sd_cone(p, (0, .101, -.118), (0, .103, .058), .0375, .0405)                # 긴 몸통 (등 수평)
    d = smin(d, sd_ell(p, (0, .087, .050), (.0345, .0405, .060)), .022)          # 깊은 가슴 (밑이 땅에서 어깨 높이의 1/3)
    d = smin(d, sd_ell(p, (0, .099, .099), (.0295, .0335, .033)), .018)          # 앞으로 튀어나온 가슴뼈
    d = smin(d, sd_ell(p, (0, .096, -.034), (.0320, .0285, .062)), .020)         # 배 (뒤로 갈수록 올라붙음)
    d = smin(d, sd_ell(p, (0, .1025, -.114), (.0355, .0350, .041)), .018)        # 엉덩이
    return d


HD = np.zeros(3)          # 0.14.28: 머리를 따로 들어 올리지 않음 (뼈대 자리가 곧 머리 자리)
def unhead(p):
    return p


def sdf_head(p):
    """길고 코끝으로 가늘어지는 머리: 둥근 머리뼈 + 낮고 완만한 이마 턱 + 머리 길이 절반쯤의 주둥이 + 윗입술"""
    # 0.14.42 (형선님 12/23 391 사진 첨부7: '다른 팸들처럼 얼굴이 앞(아래)쪽이 좁아져야, 눈 사이가 너무 멀고 옆에 있음'): 머리뼈 아래를 좁히고
    # 눈 둘레를 앞을 보는 면으로 — 정면에서 둥근 머리 위에서 주둥이로 V 꼴로 좁아짐, 눈은 그 앞면에서 앞을 봄
    d = sd_ell(p, (0, .1950, .118), (.0222, .0210, .031))                         # 머리뼈 (아래를 좁게 — 전 반폭 2.4cm 가 y .169 까지)
    d = smin(d, sd_ell(p, (0, .1895, .1455), (.0195, .0150, .0175)), .012)        # 눈 둘레 — 앞을 보는 면 (낮은 스톱)
    d = smin(d, sd_cone(p, (0, .183, .150), (0, .176, .2075), .0150, .0080), .011)   # 주둥이 (코끝으로 가늘어짐)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0072, .1715, .185), (.0080, .0080, .0190)), .006)  # 윗입술 (좁게)
    return d


CARVE = False


def sdf_body(p):
    d = sdf_core(p)
    d = smin(d, sd_cone(p, (0, .118, .080), (0, .176, .116), .029, .020), .018)  # 목 (근육진, 비스듬히 세움)
    d = smin(d, sdf_head(p), .010)
    # 0.14.44 (형선님 12/24 394 샴 옆·뒤집어 누운 모습 '턱 아래가 왜 각이 꺾여 있어 — 측면 사진과 비교해 자연스럽게, 다른 팸도 공통인지'): 턱 조각 뒤끝과
    # 머리 밑·목 앞 사이가 위로 파여(옆에서 본 아랫선이 턱 뒤에서 1cm 올라갔다 목으로 꺾여 내려감) 오목한 각이 생겼음 → 턱 밑 살로 메워 턱 → 목이 둥글게 이어지게
    d = smin(d, sd_ell(p, (0, .1630, .139), (.0100, .0050, .0120)), .007)
    if CARVE: d = DB.eye_carve(p, d, EYE, EYE_R, (1, 1, 1), 0., k=.86, yaw=0., base=(.86, .86, .86), zshift=0.)   # 0.14.42 눈꺼풀 사이로 눈알이 다 보이게 (말티즈와 같은 식)
    for s in (1, -1):
        # 앞다리: 가슴을 감싸는 짧고 굵은 위팔(팔꿈치는 몸에 붙음) → 짧은 아래팔 → 크고 살짝 바깥을 보는 발
        d = smin(d, sd_cone(p, (s * .027, .100, .084), (s * .030, .061, .071), .0200, .0160), .016)
        d = smin(d, sd_cone(p, (s * .030, .061, .071), (s * .034, .027, .083), .0148, .0124), .005)
        d = smin(d, sd_cone(p, (s * .034, .027, .083), (s * .037, .014, .090), .0118, .0112), .004)
        d = smin(d, sd_ell(p, (s * .0390, .0100, .0960), (.0122, .0096, .0165)), .007)       # 0.14.43 발을 조금 작게 (사진)
        # 뒷다리: 둥글고 탄탄한 넓적다리 → 무릎 → 정강이 → 비절 → 발
        # 0.14.36: 무릎·비절 자리는 뼈대(dogrig, 사진의 선 자세 — 뒷다리가 거의 곧게 섬)를 따름. 넓적다리·둥근 볼기를 조금 가늘게 — 엉덩이 폭이 가슴의 1.16배였음
        kn, hk, me, ft = DB.hind_pts(s, .016)
        d = smin(d, sd_cone(p, (s * .029, .102, -.112), kn, .0235, .0160), .017)
        d = smin(d, sd_ell(p, (s * .029, .086, -.108), (.0160, .0250, .0235)), .012)
        d = smin(d, sd_cone(p, kn, hk, .0132, .0100), .005)
        d = smin(d, sd_cone(p, hk, me, .0100, .0094), .004)
        d = smin(d, sd_ell(p, ft + np.array([0, .0094, .004]), (.0110, .0094, .0150)), .007)
    return smin(d, sdf_tail(p), .010)


TAIL_PTS = [((0, .114, -.140), .0105), ((0, .116, -.150), .0098), ((0, .108, -.196), .0074), ((0, .101, -.242), .0052),
            ((0, .104, -.288), .0036), ((0, .118, -.318), .0024)]


def sdf_tail(p):
    """가늘고 긴 꼬리 (몸길이의 약 2/3): 등선보다 살짝 아래로 뻗다가 끝이 위로 휨"""
    d = None
    for (a, ra), (b, rb) in zip(TAIL_PTS[:-1], TAIL_PTS[1:]):
        c = sd_cone(p, a, b, ra, rb)
        d = c if d is None else smin(d, c, .003)
    return d


def sdf_jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .166) * 1.4 + .166
    return sd_cone(q, (0, .1665, .146), (0, .1650, .196), .0105, .0064)            # 아래턱 (윗입술 밑으로 조금만)


def sdf_ear(s):
    """길고 넓적한 귀 — 눈높이 뒤, 머리 위쪽 뒤편에 붙어 뺨을 덮고 턱선 아래까지, 끝은 둥글게"""
    # 0.14.42 (형선님 12/23 391 '귀가 자연스럽게 접혀 살짝 앞쪽으로 떨어져야 하는데, 위로 올라갔다가 아래로 떨어지네'): 귀 판 위끝이 뿌리보다
    # 높이 솟아(앞에서 머리 옆에 혹처럼) 보였음 → 판 위끝을 뿌리 높이 아래로 내리고, 뿌리에서 바깥·아래로 접혀 넘어가는 접힌 살을 두고,
    # 판은 아래로 갈수록 앞으로 (18°) — 사진처럼 뺨을 감싸며 앞쪽으로 늘어짐
    # 판 면은 옆을 똑바로 보지 않고 앞·바깥을 봄(뒤 가장자리가 바깥으로 .45 rad) — 사진처럼 앞에서 귀의 넓은 면이 보이고 얼굴을 감쌈
    ca, sa = np.cos(-.30), np.sin(-.30)
    ya = .80          # 0.14.44 (형선님 12/24 394 '앞에서 보면 귀 면이 조금 더 보여야 — 지금은 너무 옆면이 보이는 각도'): .45 → .80 rad, 판 면이 앞을 더 봄
    xa = np.array([np.cos(ya), 0, s * np.sin(ya)]); za = np.array([-s * np.sin(ya), 0, np.cos(ya)])
    def f(p):
        c = np.array([s * .0350, .1650, .1205])
        r = p - c
        q = np.stack([r @ xa, r[:, 1], r @ za], 1)
        q = np.stack([q[:, 0], ca * q[:, 1] - sa * q[:, 2], sa * q[:, 1] + ca * q[:, 2]], 1)   # 판 가로축으로 돌림: 아래가 앞으로
        d = sd_ell(q, (0, 0, 0), (.0046, .0340, .0235))                           # 넓은 귀 판 (뺨에 붙어 늘어짐)
        d = smin(d, sd_ell(p, (s * .0285, .1930, .1180), (.0068, .0075, .0150)), .009)   # 접힌 곳 (뿌리에서 바깥·아래로 넘어감)
        d = smin(d, sd_ell(p, (s * .0245, .1975, .1140), (.0070, .0080, .0150)), .008)   # 귀 뿌리 (머리 위 옆, 눈 뒤)
        return d
    return f


def bone_segs():
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .192, .120]), np.array([0, .176, .205])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .104, -.132])))
    # 깊은 가슴(용골)은 가슴 뼈에 — 앞다리 뼈로 번지면 다리를 들 때 가슴 밑이 같이 끌려감
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .066, .066])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .096, .120])))
    return segs


DB.bone_segs = bone_segs


# 등뼈 7마디 (엉덩이 → 가슴): 몸통 점의 root·spine·chest 무게를 앞뒤 자리(z)에 따라 일곱 뼈에 나눔 → 등이 마디마디 부드럽게 굽음
SPINE = ["root", "spA", "spB", "spine", "spC", "spD", "chest"]
# 귀 3마디: 귀 점의 귀 뼈 무게를 뿌리 → 끝 높이(y)에 따라 세 뼈에 나눔 → 귀가 한 판으로 꺾이지 않고 휘어 늘어짐
EAR_Y = [.196, .172, .148]


def jidx(n):
    if n in IDX: return IDX[n]
    return NJ + [e["n"] for e in EXTRA].index(n)


def rest_of(n):
    return np.asarray(rest_all()[jidx(n)], float)


def redistribute(bi, bw, groups, coord, centers):
    """bi·bw (점마다 4) 에서 groups 뼈들의 무게 합을 coord 값의 자리(centers)에 따라 이웃 두 뼈에 직선으로 나누고, 다시 큰 4개만 남김"""
    N = len(bi)
    full = {}
    W = np.zeros((N, NJ + len(EXTRA)))
    for k in range(4):
        np.add.at(W, (np.arange(N), bi[:, k]), bw[:, k])
    m = W[:, groups[0]].copy() * 0
    for g in set(groups): m += W[:, g]; W[:, g] = 0
    c = np.asarray(centers, float)
    order = np.argsort(c)
    cs = c[order]; gs = [groups[i] for i in order]
    x = np.clip(coord, cs[0], cs[-1])
    j = np.clip(np.searchsorted(cs, x) - 1, 0, len(cs) - 2)
    t = (x - cs[j]) / (cs[j + 1] - cs[j])
    for k in range(len(cs) - 1):
        sel = j == k
        W[sel, gs[k]] += m[sel] * (1 - t[sel])
        W[sel, gs[k + 1]] += m[sel] * t[sel]
    o = np.argsort(-W, 1)[:, :4]
    w4 = np.take_along_axis(W, o, 1)
    w4 /= w4.sum(1, keepdims=True) + 1e-12
    return o, w4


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
    """탄(적갈색) 정도 0~1 — 0.14.28 형선님 기준: 눈썹 위 점, 뺨, 주둥이 양옆, 목 앞, 가슴, 다리 아래쪽(앞다리 팔꿈치 아래·뒷다리 뒷무릎 아래),
    꼬리 밑면과 항문 둘레. 경계는 뚜렷하되 몇 mm 에 걸쳐 섞임"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    ax = np.abs(x)
    if part == "jaw":
        return np.full(len(v), .95)
    if part == "ear":
        return np.zeros(len(v))
    t = np.zeros(len(v))
    # 주둥이 양옆·아래 (콧등 위쪽은 검정): 주둥이 축 높이보다 아래쪽, 옆으로 갈수록
    axy = .183 - (z - .150) * (.007 / .0575)
    side = ss(ax, .004, .011)
    muz = ss(axy + .002 - y, -.004, .004) * ss(z, .148, .162) * np.maximum(side, ss(axy - .004 - y, 0, .004))
    t = np.maximum(t, muz)
    for s in (1, -1):
        # 뺨 (눈 아래에서 입가까지)
        dc = np.linalg.norm((v - np.array([s * .0200, .1785, .141])) * np.array([1, 1.15, .85]), axis=1)
        t = np.maximum(t, 1 - ss(dc, .0055, .0110))
        # 눈썹 위 점
        de = np.linalg.norm((v - np.array([s * .0135, .2085, .1490])) * np.array([1, 1.3, 1]), axis=1)
        t = np.maximum(t, 1 - ss(de, .0032, .0062))
        # 가슴 (가슴뼈 양옆 두 점이 목 앞 탄과 이어짐)
        dp = np.linalg.norm((v - np.array([s * .0140, .102, .128])) * np.array([1, .8, 1.1]), axis=1)
        t = np.maximum(t, (1 - ss(dp, .005, .011)) * .95)
    # 목 앞: 턱 밑에서 가슴까지 앞쪽 띠 (옆으로는 좁게)
    nf = ss(n[:, 2] - .25 * n[:, 1], .15, .55)
    th = ss(z, .100, .118) * ss(.170 - y, 0, .010) * ss(y, .100, .112) * (1 - ss(ax, .008, .014)) * nf
    t = np.maximum(t, th)
    inner = np.clip(-n[:, 0] * np.sign(x), 0, 1)
    back = np.clip(-n[:, 2], 0, 1)
    # 앞다리: 팔꿈치 아래 (앞쪽은 조금 더 아래부터, 안쪽·뒤쪽은 팔꿈치까지)
    fl = (z > .040) & (ax > .016) & (y < .090)
    t = np.where(fl, np.maximum(t, 1 - ss(y, .046 + .012 * np.maximum(inner, back), .058 + .012 * np.maximum(inner, back))), t)
    # 뒷다리: 뒷무릎 아래 (뒤쪽·안쪽이 더 위까지), 넓적다리 안쪽
    hl = (z < -.075) & (ax > .016) & (y < .095)
    t = np.where(hl, np.maximum(t, 1 - ss(y, .044 + .016 * np.maximum(inner, back), .056 + .018 * np.maximum(inner, back))), t)
    # 발가락 위 검은 줄 (발등에 먹빛이 조금 섞임)
    toe = (y < .022) & (ax > .018) & (n[:, 1] > .15)
    fz0 = np.where(z > 0, .0965, -.109)
    t = np.where(toe, t * (1 - .35 * ss(z - fz0, -.002, .010) * ss(n[:, 1], .15, .6)), t)
    # 꼬리 밑면 · 항문 둘레
    tb = (z < -.138) * ss(-n[:, 1], .15, .55) * (1 - ss(-z, .230, .290))
    t = np.maximum(t, tb * .9)
    dv = np.linalg.norm(v - np.array([0, .103, -.152]), axis=1)
    t = np.maximum(t, (1 - ss(dv, .006, .012)) * .9)
    return np.clip(t, 0, 1)


def fur_texture(size=512, seed=41):
    """닥스훈트 털: 짧고 매끈한 결 (샴보다 조금 굵은 가닥)"""
    return DB.strand_texture(size, seed, n=18000, r0=.0050, r1=.0034, nc=3600, spread=.0055, tint=(255, 255, 255), lum0=.92)


MOUTH = (0.1705, 0.147, 0.225, 0.016, 0.035)      # 입 가르기 (0.14.37, DB.mouth_box): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (-.0008, .0008, .0015, .0018, .0025, .0090, .0180, .16)    # 0.14.40c 八 자와 원호 중간 (형선님 12/23 모든 팸 공통 — 개는 입이 커서 八 자와 원호 중간): 인중 밑을 올리고 옆으로 곧게 내려감. 전 (-.0016, .0008, .0005, .0018, .0040, .0090, .0190)          # 0.14.40 입술 선 굴곡 (DB.Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


EYE_SP = lambda warp=None: DB.eye_spec(EYE, EYE_R, (1, 1, 1), 0., k=.86, yaw=0., base=(.86, .86, .86), zshift=0., flat=False, warp=warp)   # 0.14.46 눈 받침


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(37)
    # 0.14.22: 몸 상자 위를 .220 → .250 — 0.14.18 에 머리를 2.8cm 들어 올리며 머리뼈 꼭대기(약 .235)가 상자 밖으로 나가
    # 마칭큐브가 머리 위를 평평하게 잘라 구멍이 났음 (형선님 '머리 안이 비어 보임'). 검사: ios/Spec MeshTests (모든 종 그물 닫힘)
    # 0.14.28: 상자 뒤를 −.270 → −.335 (꼬리가 몸길이의 2/3로 길어짐 — 상자가 꼬리를 자르면 그물에 구멍, MeshTests 가 잡음)
    global EYE, CARVE
    EYE = (EYE[0], EYE[1], DB.eye_z_at(sdf_body, EYE[0], EYE[1], EYE_R, 1., base_z=.86 / .6, gap=.0012, zshift=0.))
    CARVE = True
    print('눈 가운데', np.round(EYE, 4))
    M = DB.Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입 (볼이 늘어나고 입술이 둥근)
    M.top = NOSE[1] - .0056 * .3                                   # 0.14.42 인중 위 끝 (코 밑) — 입 둘레 짙은 빛 띠
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.080, -.004, -.335), (.080, .250, .232), 8400, None),
             ("earL", sdf_ear(1), (.010, .118, .080), (.062, .222, .172), 340, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.062, .118, .080), (-.010, .222, .172), 340, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    tails = [IDX[k] for k in ("tail1", "tail2", "tail3", "tail4")]
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        jk = None
        if name == "body":
            v, n, t = DB.refine(f, v, t, lambda q: np.minimum(M.lmax(q), DB.eye_lmax(q, EYE, EYE_R, .0020)))   # 입술 둘레·눈꺼풀만 잘게
            v, n, w_jaw, low = M.close(v, t)                           # 벌린 모습 → 다문 자리
            jk = M.jaw_kind(v, w_jaw, low)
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
            bi, bw = redistribute(bi, bw, [jidx(n) for n in SPINE], v[:, 2], [rest_of(n)[2] for n in SPINE])
            bi, bw = DB.smooth_leg_weights(v, t, bi, bw)          # 0.14.36 다리 관절을 둥글게 (DB.smooth_leg_weights)
            bi, bw = DB.add_jaw_weight(bi, bw, w_jaw)               # 0.14.40 입술 선 앞 아래 = 턱, 볼·턱 밑은 섞임
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            # 귀 뿌리에서 끝까지 서서히 귀 뼈로 (귀가 나무판처럼 한 덩어리로 움직이지 않게 — 0.13.55 코카)
            k = ss(.210 - v[:, 1], 0, .050) ** 1.3; bw[:, 0] = k; bw[:, 1] = 1 - k
            e = bones[0]
            bi, bw = redistribute(bi, bw, [jidx(e), jidx(e + "2"), jidx(e + "3")], v[:, 1], EAR_Y)
        kind = "body" if bones is None else "ear"
        L, lg, cb = DB.by_kind(fur_fields, v, n, kind, jk)
        if name == "body":
            L = DB.mouth_fur2(M, v, L, low)
            bag = DB.mouth_fit(DB.mouth_bag2(M, v, w_jaw, low), M.closed)
        tt = np.clip(DB.by_kind(tan, v, n, kind, jk)[t].mean(1), 0, 1) * (NLEV - 1)
        z = np.minimum(NLEV - 1, np.floor(tt + rng.random(len(t))).astype(int))
        if name == "body":
            z = np.where(DB.mouth_tris(M, v, t), NZ, z)         # 0.14.40 입 안 살빛 구역
            z, shade = DB.lip_zones(M, v, t, z, NZ)     # 0.14.42 입 둘레 짙은 빛 (구역 NZ+1~)
            z, sh2 = DB.lid_zones(EYE_SP(), v, t, z, NZ + 1 + len(shade), keep=(NZ,)); shade += sh2     # 0.14.46 눈꺼풀 가장자리 흐린 짙은 띠 (몸 펴기 전 자리)
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형', '구역', np.bincount(z, minlength=NZ))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ + 1 + len(shade)).tolist()
    V0 = V                                                                  # 0.14.43 몸 펴기·고개 들기 (dogrig BODY_WARP) — 법선·결도 같이
    V = RG.warp_p(V0); Nn = RG.warp_dir(Nn, V0, True); CB = RG.warp_dir(CB, V0, False)
    ear = PT > 0                                                            # 귀 조각은 머리와 통째로 (고개 들 때 귀 아래끝만 남아 늘어나지 않게)
    V[ear] = RG.warp_p(V0[ear], rigid_head=True); Nn[ear] = RG.warp_dir(Nn[ear], V0[ear], True, rigid_head=True); CB[ear] = RG.warp_dir(CB[ear], V0[ear], False, rigid_head=True)
    nv, nt = len(V), len(T)
    lids = DB.lid_morph(V, Nn, T, PT, EYE_SP(RG.warp_p))   # 0.14.46 눈꺼풀 = 얼굴 피부 (몸 편 뒤 자리 — 앱 눈 자리와 같게)
    meta = {"v": 1, "kind": "dog", "look": "dachshund", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE),
            # 덧뼈 (0.14.28, 등뼈 7마디·귀 3마디): 앱 DogRig.extras 가 읽음 — 24 뼈 뒤 차례 (24, 25, …)
            "extra": [{kk: (list(map(float, vv)) if isinstance(vv, (tuple, list, np.ndarray)) else vv) for kk, vv in e.items()} for e in EXTRA], "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0072, .0056, .0054], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones, "mouthZone": NZ,
            **bag,
            "fur": "dachshund_fur",
            # 빛깔 값 (0.14.16 DogPaint — 앱이 있으면 씀): 구역 빛깔(새끼도 같은 블랙 앤 탄), 털 뿌리 그늘
            "zoneRGB": [list(c) for c in ZONE_RGB] + [list(DB.MOUTH_RGB)] + [list(ZONE_RGB[e[1]]) for e in shade],
            "zoneRGBYoung": [list(c) for c in ZONE_RGB] + [list(DB.MOUTH_RGB)] + [list(ZONE_RGB[e[1]]) for e in shade], "rootK": .85,
            "zoneShade": shade, "lipRGB": [.09, .07, .06], "lids": lids, "lidRGB": [.05, .035, .03],      # 0.14.42 입 둘레 (구역 빛깔은 본래 구역 그대로, 앱이 입술 빛 쪽으로 섞음)
            "eyeRGB": [0.15, 0.080, 0.042],   # 짙은 밤색 눈 (사진 4·5: 검은 털 위에서도 갈색이 보임)
            # 0.14.28: 짧고 매끈한 털의 윤기 — 털 겉면을 덜 거칠게, 털 끝으로 갈수록 살짝 푸르스름한 빛 (형선님: 빛 받으면 푸르스름한 광택)
            "furRough": .58, "tipTint": [0.90, 0.97, 1.18]}
    meta = RG.warp_meta(meta)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'dachshund.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_dachshund_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ,
             EYE=RG.warp_p(np.array(EYE)), NOSE=RG.warp_p(np.array(NOSE)), EYER=EYE_R)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'dachshund_fur_c.png')); h.save(os.path.join(OUT, 'dachshund_fur_h.png'))
    print('dachshund.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'dachshund.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    if '--check' in sys.argv:
        P = np.array([[s * EYE[0], EYE[1], EYE[2]] for s in (1,)] + [list(NOSE)])
        print('eye sdf', sdf_body(P[:1]), 'nose sdf', sdf_body(P[1:]))
        sys.exit()
    main()
