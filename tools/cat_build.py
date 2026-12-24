#!/usr/bin/env python3
"""페르시안 친칠라 몸 그물 만들기 → ios/AnotherFam/Model/cat.bin (+ cat_fur_c.png·cat_fur_h.png 털 무늬)
말티즈(dog_build.py)와 같은 방식·같은 뼈 이름: 거리장(SDF)으로 몸을 빚어 마칭큐브 → 줄이기 → 뼈 무게·털 길이·털 결·무늬 좌표.
다른 점: 털 끝 빛깔 구역(zone). 친칠라는 흰 털 끝만 검게 물든(팁) 털이라, 등·머리 위·꼬리 위·귀는 털 끝이 짙고 가슴·배·얼굴·다리 아래는 희다.
삼각형마다 구역(0 흰색 ~ 3 진한 팁)을 정해(경계는 무작위로 섞어 자연스럽게) 구역끼리 모아 담고, 앱은 구역마다 바깥 겹의 빛깔을 다르게 칠함.
사용: python3 tools/cat_build.py"""
import os, sys, json, struct
os.environ["AF_SPECIES"] = "cat"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from scipy.spatial import cKDTree
from PIL import Image
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, weights, ss, seg_dist

assert CAT
OUT = DB.OUT
NZ = 5          # 0 흰색 ~ 3 진한 끝털, 4 크림빛 (눈 안쪽·콧등·귀 끝 — 사진처럼 살구빛 크림, 0.12.8)


def sdf_body(p):
    d = sd_cone(p, (0, .150, -.096), (0, .158, .052), .056, .058)                  # 몸통 (짧고 굵음)
    d = smin(d, sd_ell(p, (0, .142, -.022), (.058, .046, .080)), .02)              # 배
    d = smin(d, sd_ell(p, (0, .152, .056), (.054, .052, .046)), .02)               # 넓고 깊은 가슴
    d = smin(d, sd_ell(p, (0, .150, -.092), (.057, .052, .050)), .02)              # 둥근 엉덩이
    d = smin(d, sd_cone(p, (0, .168, .068), (0, .198, .112), .047, .043), .02)     # 짧고 굵은 목
    d = smin(d, sd_ell(p, (0, .210, .126), (.051, .047, .045)), .014)              # 크고 둥근 머리 (0.12.6: 사진처럼 머리를 조금 더 크고 넓게)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .024, .196, .140), (.032, .027, .028)), .012)  # 볼살 (넓은 볼)
        # 0.12.8: 얼굴 입체 — 0.12.7 까지는 눈·코·수염 볼이 모두 같은 깊이(z≈.17)라 얼굴이 평면에 눈을 붙인 것처럼 보였음.
        # 눈두덩(눈 위 이마)이 앞으로 나와 눈이 살짝 들어가 보이고, 수염 볼은 더 크고 둥글게 앞으로 부풂
        d = smin(d, sd_ell(p, (s * .0200, .2380, .1505), (.0185, .0100, .0145)), .008)   # 눈두덩 (0.14.40c 눈을 모은 만큼 안쪽으로 — 전 x .0235) (눈 위를 둥글게 감쌈 — 눈을 덮어 찡그려 보이지 않게)
        # 0.13.65 사진 6장(옆·앞): 옆에서 얼굴 앞이 수직 평면처럼 납작했음(코·수염 볼·턱이 눈과 같은 깊이) — 실제 페르시안(친칠라)은
        # 짧지만 코가 눈보다 1cm 남짓 앞으로 나오고, 수염 볼이 둥글게 앞으로 부풀고, 작은 턱이 그 아래 받침
        # 0.13.66: 0.13.65 는 수염 볼 둘을 따로(좁게 이어 붙여) 코보다 앞(볼 앞 .181 > 코 .175)으로 내밀어, 앞에서 보면 코 아래에 둥근 혹 둘이
        # 툭 붙은 '콧수염' 처럼 보였음 → 주둥이를 한 덩이로 둥글게(아래 줄) 만들고 볼은 그 안에서 살짝만 도드라지게, 코가 가장 앞
        d = smin(d, sd_ell(p, (s * .0095, .1945, .1630), (.0110, .0105, .0115)), .009)   # 수염 볼 (주둥이 안에서 살짝)
    d = smin(d, sd_ell(p, (0, .1960, .1625), (.0200, .0120, .0130)), .010)        # 주둥이 (한 덩이, 볼·코 등과 부드럽게 이어짐)
    d = smin(d, sd_ell(p, (0, .2050, .1650), (.0085, .0100, .0095)), .008)        # 코 등 (눈 사이에서 코로 — 앞으로 솟음)
    d = smin(d, sd_ell(p, (0, .2140, .1560), (.0120, .0090, .0090)), .008)        # 콧잔등과 이마 사이 (눈 사이 움푹한 곳에서 이어짐)
    for s in (1, -1):
        # 앞다리: 어깨 → 팔꿈치 → 손목 → 둥근 큰 발
        d = smin(d, sd_cone(p, (s * .037, .136, .066), (s * .040, .079, .060), .031, .021), .018)
        d = smin(d, sd_cone(p, (s * .040, .079, .060), (s * .040, .031, .067), .0205, .0165), .006)
        d = smin(d, sd_ell(p, (s * .040, .0145, .077), (.0195, .0145, .0235)), .008)
        # 뒷다리: 굵은 넓적다리 → 무릎 → 뒤꿈치(비절) → 발
        # 0.14.36: 무릎·비절 자리는 뼈대(dogrig — 품종 기준의 곧은 선 자세)를 따름 (굵기는 그대로: 긴 털 속 다리)
        kn, hk, me, ft = DB.hind_pts(s, .020)
        d = smin(d, sd_cone(p, (s * .039, .140, -.094), kn, .041, .024), .02)
        d = smin(d, sd_cone(p, kn, hk, .0225, .015), .006)
        d = smin(d, sd_cone(p, hk, me, .015, .0145), .004)
        d = smin(d, sd_ell(p, ft + np.array([0, .0145, .008]), (.0195, .0145, .0245)), .008)
    tp = [REST[IDX[n]] for n in ("tail1", "tail2", "tail3", "tail4")] + [np.array(TIPS["tail4"])]
    tr = [.0165, .0145, .0125, .0105, .0085]
    d = smin(d, sd_cone(p, (0, .152, -.126), tp[0], .026, tr[0]), .014)
    for i in range(4):
        d = smin(d, sd_cone(p, tp[i], tp[i + 1], tr[i], tr[i + 1]), .004)
    if CARVE: d = DB.eye_carve(p, d, EYE, EYE_R, EYE_SHAPE, 0., k=EYE_K)            # 0.14.40c 눈꺼풀 사이로 홍채가 통째로
    return d


CARVE = False
EYE_SHAPE = (1.07, .88, .92)                    # 0.14.44 좌우로 약간 넓게 (형선님 12/24 '눈 형태가 위아래가 아니라 좌우로 약간 넓은') · 전 (1.0, .96, .92)
_EYE_SHAPE1 = (1.0, .96, .92)                    # 0.14.40c 앱 눈 꼴 — 크고 둥근 눈 (사진 IMG_4216)
EYE_K = .80
EYE_SP = lambda: DB.eye_spec(EYE, EYE_R, EYE_SHAPE, 0., k=EYE_K)      # 0.14.46 눈 받침 꼴 (eye_carve 와 같은 값 — 눈꺼풀)


def sdf_jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .189) * 1.5 + .189
    return sd_cone(q, (0, .189, .141), (0, .1870, .1605), .0125, .0090)        # 0.13.65: 작은 턱이 수염 볼 아래로 조금 나옴


def ear_frame(s):
    base = np.array([s * .034, .240, .121]); tip = np.array([s * .050, .270, .128])
    u = tip - base; u /= np.linalg.norm(u)
    n = np.array([s * .42, .10, 1.0]); n -= n.dot(u) * u; n /= np.linalg.norm(n)      # 귀 앞면: 앞·조금 바깥을 봄
    b = np.cross(u, n)
    return base, u, n, b


def sdf_ear(s):
    base, u, n, b = ear_frame(s)
    def f(p):
        q = p - base
        a, w, c = q @ u, q @ b, q @ n
        loc = np.stack([w, a, c], 1)
        # 0.13.26: 사진처럼 끝이 둥글게 뾰족한 귀 — 예전엔 아래가 넓고 끝이 낮아, 털을 입히면 동그란 털뭉치로 보였음
        d1 = sd_ell(loc, (0, .009, 0), (.0170, .0140, .0046))
        d2 = sd_ell(loc, (0, .0225, -.0005), (.0078, .0125, .0038))
        d3 = sd_ell(loc, (0, .031, -.0008), (.0035, .0060, .0030))
        return smin(smin(d1, d2, .006), d3, .004)
    return f


def bone_segs():
    """뼈마다 선분들 (자기 관절 → 자식 관절·끝) — 고양이 머리·몸통 덧선"""
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .212, .128]), np.array([0, .200, .164])))
    segs[IDX["head"]].append((np.array([.022, .198, .140]), np.array([-.022, .198, .140])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .150, -.116])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .156, .082])))
    return segs


DB.bone_segs = bone_segs          # weights() 가 쓰는 뼈 선분을 고양이 것으로


def fur_fields(v, n, part):
    """털 길이(다 자란 고양이, m)·긴 털 정도(0~1)·결. 페르시안은 털이 아주 길고(몸 6cm, 목 둘레 갈기·꼬리 8~9cm)
    몸에서 붕 떠 서 있음(결이 약함) — 말티즈처럼 빗어 내린 듯 처지지 않게"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .062); lg = np.full(N, .55)
    comb = np.tile(np.array([0, -.28, -.22]), (N, 1)) + n * np.array([.12, 0, 0])
    if part == "body":
        # 갈기 (목·가슴 앞): 가장 길고 앞으로 부풂
        ruff = (z > .045) & (z < .135) & (y < .205) & (y > .095)
        L = np.where(ruff, .088, L); lg = np.where(ruff, .85, lg)          # 0.12.6: 갈기를 더 풍성하게
        comb[ruff] = (0, -.25, .18)
        belly = (y < .125) & (np.abs(x) < .045) & (z < .05) & (z > -.118)
        L = np.where(belly, .066, L)
        comb[belly] = (0, -.55, -.05)
        # 다리: 위는 길게(뒷다리 '바지'), 아래로 갈수록 짧게, 발은 짧은 발가락 털
        leg = (y < .112) & (np.abs(x) > .016)
        hind = leg & (z < -.04)
        L = np.where(leg, .030 + .030 * ss(y, .05, .11), L)
        L = np.where(hind & (y > .06), .060, L)                                    # 뒷다리 바지
        L = np.where(y < .034, .016 + .010 * ss(y, .010, .034), L)
        lg = np.where(leg, .35, lg)
        comb[leg] = (0, -.45, -.10)
        # 머리: 짧게(얼굴이 보이게), 볼·뒷머리는 풍성, 눈·코·입 둘레는 아주 짧게
        head = z > .100
        # 0.13.26: 이마·정수리 앞쪽은 짧게(사진: 얼굴과 이마는 짧은 털, 볼·뒷머리·갈기가 풍성) — 예전엔 이마 털(2.6~3.6cm)이
        # 사방으로 서서 얼굴 윗부분이 털뭉치로 덮여 보였음
        hl = (.014 + .016 * ss(-z, -.150, -.110)) + .006 * ss(y, .215, .250)
        cheek = head & (np.abs(x) > .028) & (y < .215)
        L = np.where(head, hl, L)
        # 0.13.65: 볼 털은 눈 줄 뒤에서 풍성하고 앞쪽(얼굴 가장자리)으로 갈수록 짧게, 결은 뒤·옆으로 — 전엔 앞을 향해 길게 서서
        # 옆에서 보면 볼 털이 주둥이·코보다 앞으로 나와 얼굴 옆선을 덮어 납작한 판처럼 보였음
        L = np.where(cheek, .048 * (1 - .65 * ss(z, .128, .152)), L)
        lg = np.where(head, .3, lg)
        comb[head] = np.stack([np.sign(x[head]) * .35, np.full(head.sum(), -.25), np.full(head.sum(), -.20)], 1)
        comb[cheek] = np.stack([np.sign(x[cheek]) * .45, np.full(cheek.sum(), -.20), np.full(cheek.sum(), -.55)], 1)
        face = (z > .148) & (y < .222)
        L = np.where(face, np.minimum(L, .016), L)
        # 0.13.81 얼굴 판(사진 2장 — 눈·코·이마·눈 사이·주둥이 둘레가 짧고 매끈한 털, 그 둘레를 볼·턱 갈기가 둥글게 감쌈): 전엔 얼굴 앞도
        # 1.4~3.6cm 털이 사방으로 서서 눈이 털 속에 묻혀 작아 보이고 얼굴이 털 뭉치(대걸레)처럼 보였음 → 앞을 보는 얼굴 판 전체를 짧게(6~10mm),
        # 결은 코에서 바깥으로 눕힘. 판 가장자리(눈 바깥 ~ 볼)로 갈수록 길어져 볼 갈기와 이어짐 (한 곳만 바꾸지 않고 얼굴 전체 털 길이 분포를 바꿈)
        # 0.13.84: 코 아래(주둥이·입·턱)는 빼고 눈·눈 사이·이마만 — 0.13.81 은 코 아래까지 털을 짧게 해 주둥이 살갗(황갈색)이 드러나
        # 코 밑에 '밴드를 붙인 것' 같은 띠가 보였음 (사용자 사진). 주둥이는 0.13.80 털 그대로 (짧은 털이 아니라 덮인 털로 보임)
        fz = ss(z, .118, .142) * (1 - ss(np.abs(x), .030, .046)) * (1 - ss(y, .238, .252)) * ss(y, .203, .212)
        L = L * (1 - fz) + np.minimum(L, .006 + .004 * ss(np.abs(x), .012, .034)) * fz
        lg = np.where(head, lg * (1 - .85 * fz), lg)        # 뭉쳐 선 가닥 없이 벨벳처럼
        rad = v - np.array(NOSE)
        rad[:, 2] = -.6
        rad /= np.linalg.norm(rad, axis=1, keepdims=True) + 1e-9
        comb[head] = comb[head] * (1 - fz[head, None]) + rad[head] * fz[head, None]
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s * EYE[0], EYE[1], EYE[2]]), axis=1)
            L *= .06 + .94 * ss(de, .013, .031)
        dn = np.linalg.norm((v - np.array(NOSE)) * np.array([1, 1.3, 1]), axis=1)
        L *= .05 + .95 * ss(dn, .008, .026)
        chin = (z > .128) & (y < .196) & (np.abs(x) < .022)
        L = np.where(chin, np.minimum(L, .010), L)
        muz = (z > .150) & (y < .204)
        L = np.where(muz, np.minimum(L, .009 + .006 * ss(np.abs(x), .004, .016)), L)
        # 꼬리: 풍성한 깃털 꼬리 (털이 사방으로)
        tail = z < -.130
        t = ss(-z, .130, .19)
        L = np.where(tail, .066 + .036 * t, L); lg = np.where(tail, .55 + .35 * t, lg)
        comb[tail] = (0, -.15, -.30)
    elif part == "jaw":
        L[:] = .008; lg[:] = .15; comb[:] = (0, -.6, .05)
        L *= .2 + .8 * ss(.1925 - y, .0, .008)
    else:
        # 귀: 바깥은 짧은 털, 귀 안 털(귓속 장식털)은 길게 삐져나옴 (사진처럼 귀 안에 흰 털 뭉치)
        fr = np.stack([np.sign(x) * .42, np.full(N, .1), np.ones(N)], 1)
        fr /= np.linalg.norm(fr, axis=1, keepdims=True)
        inner = (n * fr).sum(1) > 0.15
        L[:] = .006; lg[:] = .2
        L = np.where(inner, .013, L)
        comb[:] = (0, .35, 0)
        comb[inner] = (0, .45, .25)
    return L, lg, comb


def tipping(v, n, part):
    """털 끝 물듦 정도 0(흰색) ~ 1(진함). 등·머리 위·귀·꼬리 위가 가장, 옆구리로 갈수록 옅고 가슴·배·얼굴·다리 아래는 흼"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    up = np.clip(n[:, 1], -1, 1)
    if part == "ear":
        # 귀 뒷면은 진한 끝털, 앞면(귓속)은 흰 털 — 앞면 = 앞·조금 바깥을 보는 면
        fr = np.stack([np.sign(x) * .42, np.full(len(v), .1), np.ones(len(v))], 1)
        fr /= np.linalg.norm(fr, axis=1, keepdims=True)
        return np.where((n * fr).sum(1) > 0.15, .15, .9)
    if part == "jaw":
        return np.zeros(len(v))
    t = np.clip(.35 + .75 * up, 0, 1) * ss(y, .125, .175)                     # 등: 위를 볼수록, 높을수록
    t *= 1 - ss(z, .040, .095) * (1 - ss(y, .232, .250))                       # 갈기·가슴 앞은 흼 (머리 위 제외)
    head = z > .095
    th = np.clip(.15 + .9 * up, 0, 1) * ss(y, .212, .245)                     # 머리 위·뒷머리
    th = np.maximum(th, .35 * ss(-n[:, 2], .1, .7) * ss(y, .19, .23))         # 뒷머리
    t = np.where(head, th, t)
    face = (z > .140) & (y < .226)
    t = np.where(face, 0, t)
    leg = (y < .11) & (np.abs(x) > .016)
    t = np.where(leg, .30 * ss(y, .075, .11) * np.clip(np.abs(n[:, 0]) + .2 * up, 0, 1), t)
    tail = z < -.130
    tt = np.clip(.55 + .6 * up, 0, 1)
    t = np.where(tail, tt, t)
    return np.clip(t, 0, 1)


def accent(v, n, part):
    """크림빛 (0~1, 0.12.8): 눈 안쪽 아래(눈물 자리)·콧등·귀 끝 — 사진의 친칠라처럼 흰 얼굴에 옅은 살구빛 크림이 얼굴 굴곡을 드러냄"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    if part == "ear":
        return ss(y, .259, .268)
    if part == "jaw":
        return np.zeros(len(v))
    a = 1 - ss(np.linalg.norm((v - np.array([0, .2105, .1660])) * np.array([1.0, .8, 1.4]), axis=1), .006, .013)      # 콧등 (눈 사이)
    for s in (1, -1):
        a = np.maximum(a, 1 - ss(np.linalg.norm((v - np.array([s * .0135, .2045, .1665])) * np.array([1.2, 1, 1.5]), axis=1), .004, .0095))   # 눈 안쪽 아래
        # 0.13.6 (사용자 사진): 이마에서 콧등으로 내려오는 옅은 베이지 줄무늬 둘 + 눈 둘레를 감싸는 크림빛 테
        a0 = np.array([s * .0065, .2215, .1600]); a1 = np.array([s * .0090, .2530, .1500])
        a = np.maximum(a, 1 - ss(seg_dist(v, a0, a1), .0028, .0060))
        de = np.linalg.norm(v - np.array([s * .0245, .2165, .1630]), axis=1)
        a = np.maximum(a, (1 - ss(np.abs(de - .0160), .0020, .0055)) * (v[:, 1] > .2080))
    return a * (n[:, 2] > .2)


def fur_texture(size=512, seed=11):
    """페르시안 털: 말티즈보다 가늘고 촘촘한 가닥 (0.13.28 가닥 다발 무늬 — dog_build.strand_texture)"""
    return DB.strand_texture(size, seed, n=7000, r0=.0080, r1=.0045, nc=700, spread=.014, tint=(255, 252, 247), lum0=.86)


MOUTH = (0.189, 0.145, 0.19, 0.017, 0.04)      # 입 가르기 (0.14.37, DB.mouth_box): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (.0000, .0004, .0030, .0018, .0000, .0050, .0110, .50)    # 0.14.40c 강한 八 자 (형선님 12/23 '실제는 아주 강한 팔자'): 인중 밑 가운데가 뾰족이 높고(3mm) 옆으로 곧게 내려감, 입 폭 2.7 → 2.2cm. 전 (.0006, .0008, .0006, .0018, .0040, .0065, .0135)          # 0.14.40 입술 선 굴곡 (DB.Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(5)
    global EYE, CARVE
    EYE = (EYE[0], EYE[1], DB.eye_z_at(sdf_body, EYE[0], EYE[1], EYE_R, EYE_SHAPE[2]))      # 0.14.40c 눈 앞면을 얼굴 겉에
    CARVE = True
    print('눈 가운데', np.round(EYE, 4))
    M = DB.Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입 (볼이 늘어나고 입술이 둥근)
    M.top = NOSE[1] - .0043 * .3                                   # 0.14.42 인중 위 끝 (코 밑) — 입 둘레 짙은 빛 띠
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.105, -.005, -.290), (.105, .275, .200), 6400, None),
             ("earL", sdf_ear(1), (.010, .225, .100), (.075, .290, .150), 260, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.075, .225, .100), (-.010, .290, .150), 260, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        jk = None
        if name == "body":
            v, n, t = DB.refine(f, v, t, lambda q: np.minimum(M.lmax(q), DB.eye_lmax(q, EYE, EYE_R, .0020)))   # 입술 둘레·눈꺼풀만 잘게
            v, n, w_jaw, low = M.close(v, t)                           # 벌린 모습 → 다문 자리
            jk = M.jaw_kind(v, w_jaw, low)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR")]
            bi, bw = weights(v, allowed)
            bi, bw = DB.add_jaw_weight(bi, bw, w_jaw)               # 0.14.40 입술 선 앞 아래 = 턱, 볼·턱 밑은 섞임
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            # 0.14.44 샴·벵갈과 같게: 밑에서 4mm 안에 다 귀 뼈 (전엔 y .240 ~ .252 를 머리와 섞어 어린 몸·귀 돌림에서 귀가 가운데서 꺾였음)
            fb, fu, fn, fbb = ear_frame(1 if name == "earL" else -1)
            k = ss((v - fb) @ fu, .0, .004); bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else "ear"
        L, lg, cb = DB.by_kind(fur_fields, v, n, kind, jk)
        if name == "body":
            L = DB.mouth_fur2(M, v, L, low)
            bag = DB.mouth_fit(DB.mouth_bag2(M, v, w_jaw, low), M.closed)
        tip = DB.by_kind(tipping, v, n, kind, jk)
        # 삼각형 구역: 꼭짓점 물듦 평균 + 무작위 (경계가 줄무늬로 보이지 않고 섞이게)
        tt = tip[t].mean(1) + rng.normal(0, .14, len(t))
        z = np.clip(np.floor(tt * 4 + .35), 0, 3).astype(int)
        ac = DB.by_kind(accent, v, n, kind, jk)[t].mean(1) + rng.normal(0, .12, len(t))
        z = np.where(ac > .5, 4, z)
        if jk is not None: z = np.where(jk[t].mean(1) > .5, 0, z)
        if name == "body":
            z = np.where(DB.mouth_tris(M, v, t), NZ, z)         # 0.14.40 입 안 살빛 구역
            z, shade = DB.lip_zones(M, v, t, z, NZ)     # 0.14.42 입 둘레 짙은 빛 (구역 NZ+1~)
            z, sh2 = DB.lid_zones(EYE_SP(), v, t, z, NZ + 1 + len(shade), keep=(NZ,)); shade += sh2     # 0.14.46 눈꺼풀 가장자리 흐린 짙은 띠
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형', '구역', np.bincount(z, minlength=NZ))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    # 삼각형을 구역 차례로 (앱은 구역마다 한 덩어리로 칠함)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ + 1 + len(shade)).tolist()
    nv, nt = len(V), len(T)
    lids = DB.lid_morph(V, Nn, T, PT, EYE_SP())          # 0.14.46 눈꺼풀 = 얼굴 피부 (감은 정도에 따라 눈 둘레 점을 옮김)
    meta = {"v": 1, "kind": "cat", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE), "eyeShape": list(EYE_SHAPE), "eyeTilt": 0.,
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0077, .0052, .0041],          # 0.14.44 1.2배 (형선님 12/24 '코는 조금만 더 크게, 1.2배')  # 전 .0064·.0043·.0034          # 0.14.42 형선님 '코를 조금만 크게' (391 .0058 — 그 전 .0068)
            "hipY": float(REST[IDX["HL0"]][1]), "zones": zones, "mouthZone": NZ,
            **bag,
            "fur": "cat_fur", "zoneShade": shade, "lipRGB": [.50, .33, .35], "lids": lids, "lidRGB": [.22, .17, .17],
            "whiskers": DB.whisker_pad(M.closed, (.0055, .1985, .1720), ln=.052)}      # 0.14.42 흰 수염 (고양이 세 종 — 사진 IMG_4216 에도 긴 흰 수염)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'cat.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_cat_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ, EYE=np.array(EYE), EYER=EYE_R)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'cat_fur_c.png')); h.save(os.path.join(OUT, 'cat_fur_h.png'))
    print('cat.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'cat.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
