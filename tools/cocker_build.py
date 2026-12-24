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
os.environ["AF_LOOK"] = "cocker"     # 0.13.81: 코카 뒷다리 뼈 (dogrig)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from scipy.spatial import cKDTree
from PIL import Image
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, ss

OUT = DB.OUT
NZ = 3
EYE_C = (0.0183, .2375, .1772)          # 0.14.44 조금 더 안으로 (형선님 12/24 '조금만 안으로 모아') · 전 .0195
_EYE_C1 = (0.0195, .2375, .1772)          # 0.14.40c 눈을 조금 안쪽으로 (형선님 12/23) — z 는 얼굴 겉에 맞춰 다시 셈. 전 x .0215
_EYE_C0 = (0.0215, .2375, .1772)          # 둥근 머리에 반쯤 묻힌 크고 둥근 눈 (말티즈 눈 자리보다 조금 안쪽) — 아래 머리 줄이기 전 자리
# 0.13.65 사진 8장(성견·강아지, 옆·앞): 머리가 몸에 비해 너무 컸음 — 머리 너비가 가슴 너비와 거의 같았고(0.086 : 0.098, 사진은 약 2/3),
# 옆에서 머리 높이가 어깨 높이의 40% 남짓(사진 약 30%). 머리(두개·이마 턱·주둥이·입술·아래턱·귀 뿌리)를 머리 관절을 중심으로
# 가로·세로 86%, 앞뒤 90% 로 줄임 (뼈는 그대로 — 동작·발 디딤은 같음). 귀는 길이 그대로(사진처럼 가슴께까지), 붙는 자리만 머리를 따라 안쪽으로
HP = np.array([0, .230, .132])
HK = np.array([.86, .86, .90])
def hmap(p): return HP + (np.asarray(p) - HP) / HK          # 줄인 머리 자리 → 원래 모양 자리
def hpt(q): return tuple(map(float, HP + (np.asarray(q, float) - HP) * HK))   # 원래 자리 → 줄인 자리
def hsdf(f): return lambda p: f(hmap(p)) * HK.min()
EYE_S = hpt(EYE_C)
EYE_SP = lambda: DB.eye_spec(EYE_S, EYE_RA, (1, 1, 1), 0., k=.86, yaw=0., base=(.74, .74, .74), zshift=0., flat=False)   # 0.14.46 눈 받침
EYE_RA = .0096                          # 0.14.44 조금 작게 (형선님 12/24 — 전 .0104) · 0.14.40c 앱 눈 반지름 (전 .0094 — 눈을 조금 크게). 앱이 .74 배로 그림
CARVE = False
NOSE_S = hpt(NOSE)
def unhead(v):
    """털·빛깔 구역을 고를 땐 머리를 원래 크기 자리로 되돌려 같은 기준을 씀"""
    w = ss(v[:, 2], .100, .125)[:, None]
    return v * (1 - w) + hmap(v) * w


def sdf_core(p):
    """꼬리를 뺀 몸 (0.13.69: 꼬리 무게를 꼬리에만 주려고 나눔)"""
    d = sd_cone(p, (0, .163, -.104), (0, .166, .056), .049, .054)                 # 몸통
    d = smin(d, sd_ell(p, (0, .145, .030), (.049, .046, .068)), .022)             # 깊은 가슴 — 0.13.55: 조금 올려 다리가 더 드러나게 (짧아 보였음)
    d = smin(d, sd_ell(p, (0, .160, -.040), (.044, .030, .056)), .02)             # 배 — 0.13.65 사진: 배가 가슴보다 올라붙어(턱업) 다리가 길어 보임
    d = smin(d, sd_cone(p, (0, .176, .074), (0, .222, .122), .041, .034), .022)   # 목
    d = smin(d, head_sdf(p), .012)
    if CARVE: d = DB.eye_carve(p, d, EYE_S, EYE_RA, (1, 1, 1), 0., k=.86, yaw=0., base=(.74, .74, .74), zshift=0.)   # 0.14.40c 눈꺼풀 사이로 눈알이 다 보이게
    for s in (1, -1):
        d = smin(d, sd_cone(p, (s*.036, .146, .066), (s*.040, .085, .058), .028, .0185), .018)
        d = smin(d, sd_cone(p, (s*.040, .085, .058), (s*.040, .034, .066), .0185, .0145), .006)
        d = smin(d, sd_ell(p, (s*.040, .0150, .077), (.0185, .0150, .0240)), .008)   # 크고 둥근 발
        # 0.13.81: 뒷다리 뼈(dogrig 코카)를 따라 — 무릎 뒤·위로, 짧은 정강이, 높은 비절
        # 0.13.99: 정강이·발목을 굵게 (.0205/.0135 → .0240/.0165) — 말티즈 굵기를 그대로 써 긴 털이 없는 코카는 뒤에서·돌 때
        # 큰 엉덩이 아래 다리가 막대처럼 가늘어 보였음 (사용자 영상). 실제 코카는 뼈가 굵고 뒷다리 근육이 두툼함
        d = smin(d, sd_cone(p, (s*.038, .146, -.104), (s*.042, .088, -.093), .037, .0245), .02)
        d = smin(d, sd_cone(p, (s*.042, .088, -.093), (s*.042, .052, -.118), .0240, .0165), .008)
        d = smin(d, sd_cone(p, (s*.042, .052, -.118), (s*.042, .022, -.112), .0165, .0150), .005)
        d = smin(d, sd_ell(p, (s*.042, .0150, -.106), (.0185, .0150, .0240)), .008)
    return d


def sdf_body(p):
    # 꼬리: 등 높이에서 뒤로 곧게, 짧게 (0.13.8 사진·자료: 짧은 꼬리 — 전엔 길게 뻗은 깃털 꼬리)
    return smin(sdf_core(p), sd_cone(p, (0, .172, -.124), (0, .181, -.170), .015, .011), .012)


def _head(p):
    d = sd_ell(p, (0, .240, .136), (.043, .046, .044))                            # 둥근 돔 머리
    d = smin(d, sd_ell(p, (0, .232, .166), (.026, .022, .016)), .010)             # 이마 턱(스톱)
    d = smin(d, sd_cone(p, (0, .2225, .170), (0, .2185, .205), .0265, .0225), .010)  # 넓고 네모난 주둥이
    d = smin(d, sd_ell(p, (0, .2190, .190), (.0275, .0240, .0210)), .008)   # 0.14.44 .0300 → .0275 (주둥이 아래를 좁게)              # 0.13.8 사진: 옆으로 넓고 깊은 주둥이 (앞은 그대로 — 코 자리)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0125, .2075, .192), (.0135, .0165, .0185)), .008)  # 0.14.44 윗입술을 턱과 같이 좁게 (형선님 12/24 '턱 좁히고 윗입도 자연스럽게 좁아져야') · 전 x .0140 반지름 .0150  # 늘어진 윗입술 (0.14.40c 아래로 갈수록 좁게 — 전 x .0150 · 반지름 .0160·.0180) (사진처럼 두툼하게 아래로)
    return d


head_sdf = hsdf(_head)


def _jaw(p):
    q = p.copy(); q[:, 1] = (q[:, 1] - .211) * 1.5 + .211
    return sd_cone(q, (0, .211, .158), (0, .2095, .197), .0148, .0096)     # 0.14.44 턱을 더 좁게 (형선님 12/24 '여전히 넓어') · 전 .0165/.0110     # 0.14.40c 아래턱이 앞으로 좁아지게 (형선님 12/23 '똑같이 넙적하게 내려옴'). 전 .0185 → .0135


sdf_jaw = hsdf(_jaw)


def sdf_ear(s):
    """길고 넓은 늘어진 귀: 눈높이(머리 옆 낮게)에서 시작해 턱 아래까지"""
    def f(p):
        d = sd_ell(p, (s*.0435, .200, .130), (.0090, .060, .032))   # 0.13.8 사진: 턱 아래 가슴께까지 내려오는 긴 귀 (0.13.65 줄인 머리에 붙게 안쪽으로)
        d = smin(d, sd_ell(p, hpt((s*.046, .246, .134)), (.009, .012, .020)), .010)  # 귀 뿌리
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
    v = unhead(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .030); lg = np.full(N, .25)
    comb = np.tile(np.array([0, -.55, -.40]), (N, 1)) + n * np.array([.20, 0, 0])
    if part == "body":
        # 0.13.39: 등 꼭대기(법선이 위)에선 결을 '아래'가 아닌 '뒤'로 — 아래 성분이 등뼈 양쪽으로 갈라져 척추를 따라 가르마가 생기고,
        # 그 틈으로 겹 사이가 점선처럼 보였음(등 털 위 무늬). 옆구리로 갈수록 원래 결
        up = ss(n[:, 1], .5, .85)[:, None]
        comb = comb * (1 - up) + np.array([0, -.15, -.6]) * up
        # 옆구리 아래·배·가슴: 길게 늘어지는 치마 장식털
        skirt = ss(.150 - y, 0, .04) * (1 - ss(np.abs(x), .055, .07))
        L = L + .040 * skirt; lg = np.maximum(lg, .9 * skirt)
        chest = (z > .040) & (z < .120) & (y < .175)
        L = np.where(chest, .060, L); lg = np.where(chest, .85, lg)
        comb[chest] = (0, -.8, .10)
        # 다리: 앞은 짧고, 뒤쪽(앞다리 뒤·뒷다리 바지)은 긴 장식털, 발은 짧게
        leg = (y < .112) & (np.abs(x) > .014)
        back = leg & (n[:, 2] < -.2)
        # 0.13.99: 뒷다리 바깥쪽에도 바지 털 (뒤에서 볼 때 다리 옆이 맨살처럼 짧은 털뿐이라 가늘어 보였음)
        side = leg & (z < -.07) & (np.abs(n[:, 0]) > .45) & ~back
        L = np.where(leg, .016, L); lg = np.where(leg, .2, lg)
        # 0.14.0 뒷다리 발목(비절~발등, 높이 1~7cm)이 가늘어 보인 까닭: 장식털이 높이 3cm 아래에선 없고(ss 3~9cm), 발목 털은 1.6cm 를
        # 다리 결 그대로 아래로 눕혀(빗은 방향 = 다리 축) 굵기를 거의 더하지 않았음 — 그 위 바지 털·아래 둥근 발 사이가 잘록하게 보였고, 제자리 돌기에서
        # 다리가 벌어지며 바지 털이 흔들려 그 잘록한 곳이 드러났음. 실제 코카는 비절 장식털이 발뒤꿈치까지 내려옴 → 장식털을 1cm 까지 내리고,
        # 발목 털은 바깥(법선)으로 조금 세워 굵기를 줌
        hindLow = leg & (z < -.07) & (y < .075)
        L = np.where(back, .045 * ss(y, .012, .08) + .018, L); lg = np.where(back, .8, lg)
        L = np.where(side, .024 * ss(y, .012, .08) + .018, L); lg = np.where(side, .55, lg)
        L = np.where(hindLow & ~back & ~side, .019, L)
        L = np.where((y < .030) & ~hindLow, .011, L)
        L = np.where((y < .012), np.minimum(L, .011), L)
        comb[leg] = (0, -.75, -.25)
        comb[hindLow] = np.array([0, -.6, -.2]) + n[hindLow] * .55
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
    v = unhead(v); x, y, z = v[:, 0], v[:, 1], v[:, 2]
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
    """코카스패니얼 털: 비단결에 물결진 굵은 다발 (0.13.28 가닥 다발 무늬 — dog_build.strand_texture)"""
    return DB.strand_texture(size, seed, n=4200, r0=.0110, r1=.0065, nc=420, spread=.018, tint=(255, 248, 236), lum0=.80, wave=.04)


MOUTH = (0.2135, 0.158, 0.232, 0.022, 0.045)      # 입 가르기 (0.14.37, DB.mouth_box): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (-.0006, .0010, .0018, .0020, .0018, .0140, .0245, .26)    # 0.14.44 (형선님 12/24 '얘만 일자에 가까워 — 다른 팸들처럼 약간 원호'): 옆으로 내려가는 기울기 .16 → .26, 옆 계단 .0030 → .0018, 입꼬리·턱 반너비를 좁힌 턱에 맞춰 · 전 (-.0010, .0010, .0018, .0020, .0030, .0160, .0280, .16)
_LIP1 = (-.0010, .0010, .0018, .0020, .0030, .0160, .0280, .16)    # 0.14.40c 八 자와 원호 중간 (형선님 12/23 '강아지는 입이 커서 팔자와 원호 중간쯤'): 인중 밑 가운데를 올리고 옆으로 곧게 내려감. 전 (-.0020, .0012, .0006, .0020, .0060, .0160, .0290)          # 0.14.40 입술 선 굴곡 (DB.Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(9)
    global EYE_S, CARVE
    EYE_S = (EYE_S[0], EYE_S[1], DB.eye_z_at(sdf_body, EYE_S[0], EYE_S[1], EYE_RA, 1., base_z=.74 / .6, gap=.0012, zshift=0.))   # 0.14.40c 눈알 앞이 얼굴 겉 1.2mm 안
    CARVE = True
    print('눈 가운데', np.round(EYE_S, 4))
    M = DB.Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입 (볼이 늘어나고 입술이 둥근)
    M.top = NOSE_S[1] - .0079 * .3                                   # 0.14.42 인중 위 끝 (코 밑) — 입 둘레 짙은 빛 띠
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.09, -.005, -.235), (.09, .31, .24), 6000, None),
             ("earL", sdf_ear(1), (.025, .125, .085), (.075, .275, .180), 360, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.075, .125, .085), (-.025, .275, .180), 360, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []
    off = 0
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        jk = None
        if name == "body":
            v, n, t = DB.refine(f, v, t, lambda q: np.minimum(M.lmax(q), DB.eye_lmax(q, EYE_S, EYE_RA, .0022)))   # 입술 둘레·눈꺼풀만 잘게
            v, n, w_jaw, low = M.close(v, t)                           # 벌린 모습 → 다문 자리
            jk = M.jaw_kind(v, w_jaw, low)
        src, uv, t2 = box_uv(v, n, t)
        if bones is None:
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail1", "tail2", "tail3", "tail4")]   # 꼬리 뼈는 아래에서 꼬리에만 (0.13.69)
            bi, bw = DB.weights(v, allowed)
            # 곧은 꼬리는 꼬리 첫 뼈 하나에 통째로 (말티즈의 말린 꼬리 뼈 자리를 축으로 돌면 꼬리가 꺾여 떨어져 보임) — 뿌리에서 엉덩이와 섞음
            # 0.13.69: 꼬리 무게는 몸에서 튀어나온 꼬리에만 — 전엔 '몸 가운데에서 11cm 뒤 + 13.5cm 위' 전부(엉덩이 윗부분 336 점, 엉덩이 뒷면은
            # 통째로 꼬리 뼈)라 꼬리를 흔들 때마다(초당 4~5번, 최대 ±0.6 라디안) 엉덩이가 좌우·위아래로 크게 흔들렸음
            tl = (v[:, 2] < -.112) & (v[:, 1] > .135) & (sdf_core(v) > .002)
            k = ss(-v[tl, 2], .126, .146)
            bi[tl] = 0; bw[tl] = 0
            bi[tl, 0] = IDX["tail1"]; bi[tl, 1] = IDX["root"]
            bw[tl, 0] = k; bw[tl, 1] = 1 - k
            bi, bw = DB.add_jaw_weight(bi, bw, w_jaw)               # 0.14.40 입술 선 앞 아래 = 턱, 볼·턱 밑은 섞임
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            # 0.13.55: 귀 뿌리에서 끝까지 서서히 귀 뼈로 (전엔 뿌리 2cm 아래부터 통째로 귀 뼈 — 귀가 나무판처럼 한 덩어리로 움직였음).
            # 가운데는 머리·귀 뼈가 반씩이라 귀 뼈가 흔들리면 귀가 길이 따라 휘어 보임
            k = ss(.252 - v[:, 1], 0, .11) ** 1.3; bw[:, 0] = k; bw[:, 1] = 1 - k
        kind = "body" if bones is None else "ear"
        L, lg, cb = DB.by_kind(fur_fields, v, n, kind, jk)
        if name == "body":
            L = DB.mouth_fur2(M, v, L, low)
            bag = DB.mouth_fit(DB.mouth_bag2(M, v, w_jaw, low), M.closed)
        zt = DB.by_kind(zone, v, n, kind, jk)
        tt = zt[t].mean(1) + rng.normal(0, .18, len(t))
        z = np.clip(np.round(tt), 0, NZ - 1).astype(int)
        if jk is not None: z = np.where(jk[t].mean(1) > .5, 0, z)
        if name == "body":
            z = np.where(DB.mouth_tris(M, v, t), NZ, z)         # 0.14.40 입 안 살빛 구역
            z, shade = DB.lip_zones(M, v, t, z, NZ, phil=False)     # 0.14.42 입 둘레 짙은 빛 (구역 NZ+1~). 0.14.44 인중 줄 없음
            z, sh2 = DB.lid_zones(EYE_SP(), v, t, z, NZ + 1 + len(shade), keep=(NZ,)); shade += sh2     # 0.14.46 눈꺼풀 가장자리 흐린 짙은 띠
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형', '구역', np.bincount(z, minlength=NZ))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ + 1 + len(shade)).tolist()
    nv, nt = len(V), len(T)
    lids = DB.lid_morph(V, Nn, T, PT, EYE_SP())          # 0.14.46 눈꺼풀 = 얼굴 피부
    meta = {"v": 1, "kind": "dog", "look": "cocker", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE_S), "nose": list(NOSE_S),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0102, .0079, .0071], "eyeR": EYE_RA, "hipY": float(REST[IDX["HL0"]][1]), "zones": zones, "mouthZone": NZ, "fur": "cocker_fur", **bag, "zoneShade": shade, "lipRGB": [.36, .24, .17], "lids": lids, "lidRGB": [.16, .10, .07]}       # 0.14.44 입 빛 연하게 (형선님 12/24 — 전 .22·.13·.09)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'cocker.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_cocker_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ, EYE=np.array(EYE_S), NOSE=np.array(NOSE_S), EYER=EYE_RA)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'cocker_fur_c.png')); h.save(os.path.join(OUT, 'cocker_fur_h.png'))
    print('cocker.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'cocker.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
