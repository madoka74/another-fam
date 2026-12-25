#!/usr/bin/env python3
"""벵갈 고양이 몸 그물 만들기 → ios/AnotherFam/Model/bengal.bin (+ bengal_fur_c.png·bengal_fur_h.png 털 무늬) (0.14.20)
샴(siamese_build.py)과 같은 방식·같은 뼈 이름: 거리장(SDF)으로 몸을 빚어 마칭큐브 → 줄이기 → 뼈 무게·털 길이·털 결·무늬 좌표.
벵갈의 생김새 (형선님 사진 6장을 고루 + 품종 기준):
- 길고 탄탄한 몸(허리가 길고 근육질), 엉덩이가 어깨보다 조금 높음, 중간 길이 굵은 다리, 크고 둥근 발, 굵고 끝이 둥근 꼬리
- 몸에 비해 작은 머리: 둥근 쐐기꼴, 도톰한 수염 패드와 넓은 주둥이, 넓은 코, 굵은 턱. 밑이 넓고 끝이 둥근 중간 크기 귀가 머리 옆쪽에
- 눈: 크고 살짝 아몬드꼴인 연두·금빛 눈(사진 2·4), 새끼는 푸른 잿빛
- 털은 짧고 촘촘함 (몸 3mm 남짓)
빛깔·무늬 (사진마다 보인 것을 함께):
- 바탕: 등은 짙은 금빛 주황(사진 1·3·6), 옆구리로 갈수록 옅은 금빛, 배·가슴·턱·수염 패드·눈가(고글)는 크림·흰빛
- 무늬: 옆구리·등·엉덩이에 속이 밤색이고 테가 짙은 로제트(사진 1·3·4·6) — 닫힌 것·한쪽이 트인 것,
  사이사이 속이 찬 점(사진 2), 어깨·등줄을 따라 이어진 마블 줄(사진 5). 무늬는 몸 길이 쪽으로 길쭉하게 흐름
- 가슴 앞 끊어진 가로 띠(목걸이, 사진 1·4), 배에 성긴 점, 다리 바깥에 가로 띠·점, 꼬리에 고리 띠와 검은 끝
- 얼굴: 이마의 M 줄과 머리 위를 지나 목으로 이어지는 세로 줄, 눈꼬리에서 귀 밑으로 가는 마스카라 줄과 볼 줄,
  눈 테두리 짙게(아이라인)·그 바깥은 밝게, 코 테두리 짙게. 귀 뒤는 끝·테두리가 짙고 가운데가 밝음(엄지 자국)
빛깔 구역 (zone): 바탕 셋(0 흰 크림 · 2 금빛 · 4 주황빛 금색) + 5 로제트 속 밤색 + 7 짙은 밤색 · 8 검은 밤색 무늬.
무늬 경계가 삼각형 모양으로 들쭉날쭉하지 않게, 고르게 나눈 그물(몸 2.1cm·얼굴 8.5mm 변)을 바탕 경계 둘·로제트 속 경계·무늬 경계(값 .5)의
등고선을 따라 잘라 구역 경계가 무늬 선을 그대로 따라감 (샴의 '무작위 섞기'와 달리 매끄러운 경계).
점 수: 앱은 점마다 털 겹을 매 장면 휘어 그리므로 무늬 크기·간격·자르는 등고선 수를 골라 약 9.7천 점 (몸 전체를 잘게 나누면 5만 점 넘음)
앱은 구역 빛깔을 .bin 의 zoneRGB(다 자란)·zoneRGBYoung(새끼)에서 읽음 — 종마다 따로 둔 앱 코드 없음.
0.14.24 (형선님: 무늬가 더 많아야 함, 노랑에 가까운 무늬 → 고동색으로 더 진하게, 옆에서 얼굴이 너무 김, 빛깔 빼면 샴과 똑같음):
- 얼굴: 머리 가운데(z .112)보다 앞을 .76배로 줄임 (fz) — 코 z .175 → .160, 눈·입·턱 뼈도 같이. 머리뼈는 더 높고 넓게
- 몸: 몸통·가슴·엉덩이·어깨·목·넓적다리를 8~10% 굵게 (샴은 가늘고 벵갈은 탄탄)
- 무늬: 로제트를 작게(몸 길이의 6~8%) 촘촘히, 몸 길이 쪽으로 더 띄워 서로 붙지 않게, 속이 고동색인 닫힌 로제트를 많이, 다리 띠 더 이어지게
- 빛깔: 바탕은 노랑이 아닌 따뜻한 금빛·호박빛, 로제트 속 고동색, 테는 검은 고동색. 눈가 고글은 흰빛 대신 옅은 금빛, 눈알 조금 작게
- 점 수 약 9.7천 → 11.4천 (무늬가 작아져 몸 삼각형을 2.1 → 1.8cm 로)
사용: python3 tools/bengal_build.py"""
import os, sys, json, struct
os.environ["AF_SPECIES"] = "cat"
os.environ["AF_LOOK"] = "bengal"
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from PIL import Image
import dog_build as DB
from dogrig import *
from dog_build import sd_cone, sd_ell, smin, mesh_of, box_uv, ss, seg_dist
import dogrig as RG
# 0.14.43 몸은 옛 자리(REST0 …)로 빚고 적을 때 RG.warp_p 로 옮김 (dogrig BODY_WARP — 몸 펴기·다리 줄이기)
REST = RG.REST0.copy(); TIPS = dict(RG.TIPS0); EYE = RG.EYE0; NOSE = RG.NOSE0; PAW_FRONT = RG.PAW_FRONT0.copy(); PAW_HIND = RG.PAW_HIND0.copy()
DB.REST, DB.TIPS, DB.EYE, DB.NOSE, DB.PAW_FRONT, DB.PAW_HIND = REST, TIPS, EYE, NOSE, PAW_FRONT, PAW_HIND

assert CAT and LOOK == "bengal"
OUT = DB.OUT

# ---------------- 빛깔 사다리 ----------------
# 짙음 값(0~1)과 그 빛깔. 바탕은 흰 크림(0)·금빛(2)·주황빛 금색(4) 세 구역 — 금빛과 등 빛을 가깝게 해 경계가 띠로 보이지 않게. 다 자란: 흰 크림 → 금빛 → 짙은 주황 → 로제트 속 밤색 → 검은 밤색 (검정 아님, 사진의 무늬 끝도 짙은 밤색)
LV_D = [0.0, .14, .27, .39, .50, .62, .75, .87, 1.0]
# 0.14.24 (형선님: 무늬가 노랑에 가까움 → 고동색에 가깝게 더 진하게): 바탕은 노랑이 아닌 따뜻한 금빛·호박빛, 로제트 속은 고동색, 테는 검은 고동색
# 0.14.28 (형선님 12/19 기준): 바탕은 따뜻한 황금빛 갈색(배 쪽으로 크림), 로제트는 두 톤 — 진한 갈색~검정 테두리 안을
# 바탕보다 살짝 진한 적갈색으로 채움 (전엔 속이 짙은 고동색(0.40)이라 테와 섞여 검은 얼룩으로 보였음)
# 0.14.37 (형선님 12/22 '사진과 색이 전혀 다름' — 기기에서 바랜 겨자·황토빛): 사진(57217bef·0146·e79a)의 바탕은 또렷한 주황빛 금색 →
# 금빛·주황 단계의 채도를 올림 (흰 크림·무늬 빛은 그대로)
LV_RGB = [(0.93, 0.86, 0.72), (0.89, 0.74, 0.50), (0.84, 0.58, 0.30), (0.80, 0.52, 0.25), (0.74, 0.44, 0.19),
          (0.58, 0.30, 0.12), (0.30, 0.17, 0.09), (0.17, 0.100, 0.055), (0.095, 0.060, 0.040)]
# 새끼(퍼지 시기): 바탕이 옅은 잿빛 베이지, 무늬도 흐린 잿밤색 (자라며 또렷해짐 — 앱이 나이에 맞춰 섞음)
# 0.14.33 (형선님: 벵갈이 고양이가 아니라 호랑이 같음): 6주 아기(은비 42일)는 섞임 3/4 이 새끼 빛깔인데, 잿빛 베이지 바탕에 짙은 줄이라
# 흰 호랑이처럼 보였음. 사진 속 벵갈 새끼·다 자란 벵갈 모두 황금빛 바탕 → 새끼도 다 자란 빛깔과 같은 황금빛에서 바탕은 크림 쪽으로 1/4,
# 무늬는 바탕 쪽으로 1/3 옅게 (무늬가 자라며 또렷해지는 것만 남김)
# 0.14.37: 새끼도 다 자란 빛깔에 가깝게 — 바탕 3/4·무늬 2/3 만큼 다 자란 빛깔 (전엔 바랜 베이지라 기기에서 분홍빛 도는 흐린 겨자색으로 보였음)
LV_RGB_YOUNG = [tuple(round(a + (b - a) * (.75 if k < 5 else .67), 3) for a, b in zip((0.93, 0.87, 0.76), LV_RGB[k])) for k in range(9)]
NZ = len(LV_D)
G_CUTS = [.135, .385]                                              # 바탕 경계 둘: 흰 크림(사다리 0) · 금빛(2) · 짙은 주황(4) — 등고선마다 점이 늘어 셋만 씀
G_ZONE = np.array([0, 2, 4])
M_LEVEL = 5                                                        # 로제트 속 밤색 구역
EDGE_ROUNDS = 1
EDGE_L = .0055                                                     # 무늬 가장자리를 지나는 삼각형의 변 한계 (m)

# 얼굴 길이 (0.14.24): 형선님 — 옆에서 보면 얼굴이 너무 길고 샴과 같아 보임. 사진(특히 4·5 옆모습)의 벵갈은 머리 길이가 높이의 1.3배 남짓으로
# 둥글고 짧은 주둥이. 머리뼈 가운데(z .112)보다 앞쪽을 FACE_K 배로 줄임 — 얼굴 모양 값은 줄이기 전 자리로 적고 fz 로 옮김 (뼈·눈·코 자리도 같이)
FACE_PIV, FACE_K = .112, .76


def fz(z):
    return np.where(np.asarray(z) > FACE_PIV, FACE_PIV + (np.asarray(z) - FACE_PIV) * FACE_K, z)


def unfz(p):
    q = np.array(p, float, copy=True)
    q[:, 2] = np.where(q[:, 2] > FACE_PIV, FACE_PIV + (q[:, 2] - FACE_PIV) / FACE_K, q[:, 2])
    return q


# ---------------- 몸 모양 ----------------
def sdf_core(p):
    """몸통·가슴·엉덩이 (꼬리·다리·머리 빼고) — 꼬리 무게를 몸에서 튀어나온 꼬리에만 주려고"""
    # 0.14.28 (형선님 기준): 날씬하고 근육질인 긴 몸통 — 0.14.24 의 굵은 몸을 가늘게, 어깨·넓적다리 근육은 남김
    d = sd_cone(p, (0, .168, -.094), (0, .164, .046), .0410, .0420)               # 긴 몸통
    d = smin(d, sd_ell(p, (0, .151, .048), (.0370, .0480, .0420)), .02)           # 깊은 가슴
    d = smin(d, sd_ell(p, (0, .167, -.024), (.0370, .0280, .0780)), .02)          # 배 (허리가 김 — 0.14.43 뒤로 올라붙게, 네모 상자처럼 배가 처지지 않게)
    d = smin(d, sd_ell(p, (0, .170, -.090), (.0420, .0430, .0480)), .02)          # 엉덩이 (어깨보다 조금 높음, 넓적다리 근육)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .022, .178, .040), (.0160, .0170, .0300)), .016)   # 어깨뼈 근육
        d = smin(d, sd_ell(p, (s * .026, .140, -.090), (.0160, .0400, .0320)), .016)  # 0.14.43 넓적다리 근육 (아래로 두툼 — 사진·샴과 같이; 옆으로는 좁게 — 엉덩이 폭 / 가슴 폭 1.12 아래)
    return d


def sdf_head(p):
    """작고 둥근 머리 + 짧고 넓은 주둥이(도톰한 수염 패드) + 굵은 볼 — 앞쪽은 fz 로 줄임 (얼굴 길이)"""
    p = unfz(p)
    # 0.14.28: 정면이 폭이 길이보다 약간 좁은 둥근 역삼각형 — 머리뼈·눈 둘레·볼을 조금 좁힘
    d = sd_ell(p, (0, .217, .108), (.0275, .0258, .0300))              # 머리뼈 (둥글고 높음)
    # 0.14.42 (형선님 12/23 391 '얼굴이 너무 길어 — 실제는 거의 원형인데 아래로 길어, 그러니까 입도 크고 턱도 넓음'): 코 밑 얼굴(주둥이·수염 패드·볼 아래·턱)을
    # 3.5~5mm 올리고 줄임 — 눈에서 턱 끝까지 4.1 → 3.5cm (얼굴 폭의 0.72, 사진 IMG_4206 정면 0.7 남짓)
    d = smin(d, sd_cone(p, (0, .212, .118), (0, .2035, .156), .0228, .0125), .012) # 얼굴: 앞으로 좁아짐 (둥근 역삼각형)
    d = smin(d, sd_ell(p, (0, .2155, .134), (.0240, .0170, .0235)), .010)         # 눈 둘레
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0150, .2080, .124), (.0115, .0118, .0190)), .012)   # 볼
        d = smin(d, sd_ell(p, (s * .0074, .1998, .1590), (.0086, .0076, .0098)), .006)  # 도톰한 수염 패드 (작게)
        d = smin(d, sd_ell(p, (s * .0150, .2230, .1405), (.0095, .0050, .0115)), .006)  # 눈썹 뼈 (눈을 살짝 덮는 이마 — 깊은 눈)
    d = smin(d, sd_ell(p, (0, .2025, .1630), (.0108, .0086, .0110)), .008)        # 주둥이 끝
    d = smin(d, sd_ell(p, (0, .2085, .1580), (.0074, .0058, .0115)), .006)        # 콧등 (이마에서 코로 완만한 곡선)
    return d


def sdf_body(p):
    d = sdf_core(p)
    d = smin(d, sd_cone(p, (0, .172, .058), (0, .198, .098), .0295, .0240), .016)  # 목
    d = smin(d, sdf_head(p), .012)
    # 0.14.44 (형선님 12/24 394 샴 옆·뒤집어 누운 모습 '턱 아래가 왜 각이 꺾여 있어 — 측면 사진과 비교해 자연스럽게, 다른 팸도 공통인지'): 턱 조각 뒤끝과
    # 머리 밑·목 앞 사이가 위로 파여(옆에서 본 아랫선이 턱 뒤에서 1cm 올라갔다 목으로 꺾여 내려감) 오목한 각이 생겼음 → 턱 밑 살로 메워 턱 → 목이 둥글게 이어지게
    d = smin(d, sd_ell(p, (0, .1875, .128), (.0090, .0045, .0130)), .007)
    if CARVE: d = DB.eye_carve(p, d, EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=EYE_K)        # 0.14.40c 눈꺼풀 사이로 홍채가 통째로
    for s in (1, -1):
        # 앞다리: 굵은 어깨 → 팔꿈치 → 손목 → 크고 둥근 발
        # 0.14.43 다리를 조금 가늘게·발을 조금 작게 (다리를 줄이니 굵은 기둥에 큰 발처럼 보였음 — 사진은 탄탄하되 길쭉한 다리)
        d = smin(d, sd_cone(p, (s * .033, .146, .064), (s * .037, .088, .054), .0215, .0138), .016)
        d = smin(d, sd_cone(p, (s * .037, .088, .054), (s * .037, .034, .064), .0120, .0092), .005)
        d = smin(d, sd_cone(p, (s * .037, .034, .064), (s * .037, .015, .070), .0088, .0084), .004)   # 손목 → 발 (이어짐)
        d = smin(d, sd_ell(p, (s * .037, .0108, .072), (.0110, .0104, .0152)), .008)
        # 뒷다리: 굵은 넓적다리 → 무릎 → 정강이 → 높은 비절 → 발
        # 0.14.36: 무릎·비절 자리는 뼈대(dogrig, 사진의 선 자세 각)를 따름. 넓적다리를 조금 가늘게(.0320 → .0270) — 엉덩이 폭이 가슴의 1.20배로 넓었음
        kn, hk, me, ft = DB.hind_pts(s, .016)
        d = smin(d, sd_cone(p, (s * .035, .162, -.098), kn, .0250, .0150), .017)   # 0.14.43 .0270 → .0250 (앞다리를 가늘게 해 가슴 폭이 줄어든 만큼 — 엉덩이 폭 / 가슴 폭 1.12 아래)
        d = smin(d, sd_cone(p, kn, hk, .0125, .0090), .005)
        d = smin(d, sd_cone(p, hk, me, .0086, .0082), .004)
        d = smin(d, sd_ell(p, ft + np.array([0, .0104, .008]), (.0108, .0102, .0160)), .008)
    tp = [REST[IDX[n]] for n in ("tail1", "tail2", "tail3", "tail4")] + [np.array(TIPS["tail4"])]
    tr = [.0124, .0112, .0101, .0091, .0082]                                       # 중간 굵기, 고르게 가늘어지다 끝이 둥근 꼬리 (몸통 길이의 약 2/3)
    d = smin(d, sd_cone(p, (0, .170, -.126), tp[0], .019, tr[0]), .010)
    for i in range(4):
        d = smin(d, sd_cone(p, tp[i], tp[i + 1], tr[i], tr[i + 1]), .003)
    d = smin(d, sd_ell(p, tp[4], (.0082, .0082, .0082)), .004)                     # 둥근 꼬리 끝
    return d


CARVE = False


def sdf_jaw(p):
    return sd_cone(unfz(p), (0, .1935, .134), (0, .1920, .1580), .0098, .0070)   # 0.14.42 턱을 4mm 올리고 좁게 (전 y .1895/.1875, 반지름 .0118/.0086)


# 0.14.44 귀 (형선님 12/24 394 '낙엽 같은 모양 — 밑보다 가운데가 넓어졌다 올라감, 자연스럽게 일자로 세모꼴로'):
# 전엔 타원 세 개를 이어 붙인 잎 모양이라 밑에서 8mm 위가 가장 넓고(반폭 1.45cm) 밑은 머리 둥근 윤곽에 가려 좁아 보였고,
# 바깥 밑이 머리 옆선보다 6mm 바깥에 있는데 끝은 그보다 안쪽이라 바깥 테두리가 불룩했음.
# 이제 샴과 같은 밑이 넓은 세모(모서리·끝만 둥글게): 바깥 밑은 머리 옆선 위(머리가 가장 넓은 높이 바로 위), 안쪽 밑은 정수리,
# 끝은 바깥 밑보다 조금 바깥 — 머리 옆선 → 귀 바깥 테두리가 거의 곧게 이어짐. 크기는 전과 비슷(밑 2.7cm, 높이 2.9cm)
EAR_IN = (.0100, .2405, .1040)       # 안쪽 밑 (정수리)
EAR_OUT = (.0282, .2200, .1060)      # 바깥 밑 (머리 옆선 위 — 머리 반폭 .028)
EAR_TIP = (.0322, .2560, .1055)      # 끝 (조금 바깥, 둥글게)


def ear_pts(s):
    sx = np.array([s, 1, 1])
    A, B, C = np.array(EAR_IN) * sx, np.array(EAR_OUT) * sx, np.array(EAR_TIP) * sx
    return A, B, C


def ear_frame(s):
    """밑 가운데·끝 쪽 축 u·앞면 n·폭 축 b (빛깔 칠하기가 씀)"""
    A, B, C = ear_pts(s)
    base = (A + B) / 2
    u = C - base; u /= np.linalg.norm(u)
    n = np.cross(B - A, C - A); n /= np.linalg.norm(n)
    if n[2] < 0: n = -n
    n -= n.dot(u) * u; n /= np.linalg.norm(n)
    b = np.cross(u, n)
    return base, u, n, b


def ear_size(s):
    A, B, C = ear_pts(s)
    return np.linalg.norm(B - A) / 2, np.linalg.norm(C - (A + B) / 2)


def _sd_tri2(q, p0, p1, p2):
    e0, e1, e2 = p1 - p0, p2 - p1, p0 - p2
    v0, v1, v2 = q - p0, q - p1, q - p2
    def pq(v, e):
        return v - np.outer(np.clip((v @ e) / (e @ e), 0, 1), e)
    sg = np.sign(e0[0] * e2[1] - e0[1] * e2[0])
    q0, q1, q2 = pq(v0, e0), pq(v1, e1), pq(v2, e2)
    dx = np.minimum.reduce([(q0 * q0).sum(1), (q1 * q1).sum(1), (q2 * q2).sum(1)])
    dy = np.minimum.reduce([sg * (v0[:, 0] * e0[1] - v0[:, 1] * e0[0]), sg * (v1[:, 0] * e1[1] - v1[:, 1] * e1[0]), sg * (v2[:, 0] * e2[1] - v2[:, 1] * e2[0])])
    return -np.sqrt(dx) * np.sign(dy)


def sdf_ear(s):
    """밑이 넓은 세모 판(모서리·끝 둥글게), 앞면 가운데가 뒤로 오목 (귓속) — siamese_build.sdf_ear 와 같은 꼴"""
    A, B, C = ear_pts(s)
    u = (B - A) / np.linalg.norm(B - A)
    n = np.cross(u, C - A); n /= np.linalg.norm(n)
    if n[2] < 0: n = -n
    v = np.cross(n, u)
    if (C - A) @ v < 0: v = -v
    a2 = np.zeros(2); b2 = np.array([np.linalg.norm(B - A), 0]); c2 = np.array([(C - A) @ u, (C - A) @ v])
    R = .0050                                            # 끝·모서리 둥글게 (벵갈 귀 끝은 둥긂)
    g = (a2 + b2 + c2) / 3
    sh = lambda q: g + (q - g) * .82
    m2 = (a2 + b2) / 2; L = np.linalg.norm(c2 - m2); ax = (c2 - m2) / L
    def f(p):
        r = p - A
        q = np.stack([r @ u, r @ v], 1)
        e = _sd_tri2(q, sh(a2), sh(b2), sh(c2)) - R
        t = np.clip(((q - m2) @ ax) / L, 0, 1)
        lat = np.abs((q - m2) @ np.array([-ax[1], ax[0]]))
        hw = (1 - t) * b2[0] / 2 + t * R + 1e-6
        bump = np.clip(1 - (lat / hw) ** 2, 0, 1) * (1 - .5 * t)
        h = r @ n + .0040 * bump                         # 귓속 4mm 오목
        th = .0021 - .0009 * t
        k = np.abs(h) - th
        return np.sqrt(np.maximum(e, 0) ** 2 + np.maximum(k, 0) ** 2) + np.minimum(np.maximum(e, k), 0)
    return f


def ear_weight(v, s):
    """0.14.44 귀 뼈 무게: 밑 줄에서 4mm 안에 다 귀 뼈 — 전엔 밑 위 y .231 ~ .245 (귀 아래 절반)를 머리와 섞어, 어린 팸처럼 귀를 머리보다 작게
    줄이거나 귀를 돌리면 그 띠에서 귀 테두리가 꺾였음 (형선님 '중간에 한 번 꺾여 좁아져 올라감'). 밑은 머리 속이라 거기서 꺾여도 안 보임"""
    A, B, C = ear_pts(s)
    e = B - A
    t = np.clip(((v - A) @ e) / (e @ e), 0, 1)
    dist = np.linalg.norm(v - (A + np.outer(t, e)), axis=1)
    return ss(dist, .0, .004)


def bone_segs():
    """뼈마다 선분 — 벵갈 머리·몸통 덧선"""
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .218, .110]), np.array([0, .199, .166])))
    segs[IDX["head"]].append((np.array([.019, .208, .126]), np.array([-.019, .208, .126])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .168, -.124])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .155, .080])))
    return segs


DB.bone_segs = bone_segs


# ---------------- 그물 다듬기: 잘게 나누기·등고선 자르기 ----------------
def grad(f, p, e=1e-4):
    return np.stack([f(p + np.eye(3)[i] * e) - f(p - np.eye(3)[i] * e) for i in range(3)], 1) / (2 * e)


def project(f, p, it=3):
    """점을 거리장 0 면 위로 (뉴턴 걸음)"""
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


def cut(v, n, t, F, c, L):
    """삼각형을 F[:, c] = L 등고선을 따라 자름 (등고선 위 점은 이웃 삼각형과 같이 씀) → 구역 경계가 등고선 그대로.
    새 점의 다른 값(F 의 다른 열·법선)은 변 위에서 같은 비율로 섞음"""
    d = F[:, c].copy()
    d = np.where(np.abs(d - L) < 1e-7, L + 1e-7, d)
    F = F.copy(); F[:, c] = d
    up = d[t] > L
    cnt = up.sum(1)
    mixed = (cnt == 1) | (cnt == 2)
    if not mixed.any(): return v, n, t, F
    key = {}; ea = []; eb = []; ew = []
    def ep(a, b):
        k = (a, b) if a < b else (b, a)
        if k not in key:
            key[k] = len(v) + len(ea)
            ea.append(a); eb.append(b); ew.append((L - d[a]) / (d[b] - d[a]))
        return key[k]
    out = [tuple(x) for x in t[~mixed]]
    for fi in np.nonzero(mixed)[0]:
        tri = t[fi]; u = up[fi]
        lone = int(np.nonzero(u if cnt[fi] == 1 else ~u)[0][0])
        a, b, c3 = tri[lone], tri[(lone + 1) % 3], tri[(lone + 2) % 3]
        pab, pac = ep(a, b), ep(a, c3)
        out += [(a, pab, pac), (pab, b, c3), (pab, c3, pac)]
    ea = np.array(ea); eb = np.array(eb); w = np.array(ew)[:, None]
    nv = v[ea] + (v[eb] - v[ea]) * w
    nn = n[ea] + (n[eb] - n[ea]) * w; nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-12
    nf = F[ea] + (F[eb] - F[ea]) * w; nf[:, c] = L
    return np.concatenate([v, nv]), np.concatenate([n, nn]), np.array(out, int), np.concatenate([F, nf])


# ---------------- 무늬 ----------------
def body_frame():
    """몸 무늬를 놓을 자리 (로제트·점의 가운데) — 같은 씨앗이라 늘 같은 무늬"""
    rng = np.random.default_rng(20)
    return rng


def noise3(p, k, seed):
    """부드러운 값 잡음 (사인 겹침) — 무늬 가장자리를 고르지 않게"""
    r = np.random.default_rng(seed)
    out = np.zeros(len(p))
    for i in range(6):
        w = r.normal(0, 1, 3); w /= np.linalg.norm(w)
        out += np.sin(p @ w * k * (1 + .35 * i) + r.random() * 6.28) / (1 + .5 * i)
    return out / 2.2


def spot_layout(V, N):
    """몸 무늬 점 고르기 (포아송 원반): 옆구리·등·엉덩이·어깨·배 — 자리마다 크기·꼴·간격이 다름.
    꼴: 0 닫힌 로제트, 1 한쪽이 트인 로제트, 2 속이 찬 점, 3 마블 줄 (길쭉하고 이어짐)"""
    rng = np.random.default_rng(20)
    x, y, z = V[:, 0], V[:, 1], V[:, 2]
    ok = (z > -.150) & (z < .080) & (y > .100)
    ok &= ~((np.abs(x) > .018) & (y < .125) & (z > .025))                       # 앞다리 (따로 띠)
    ok &= ~((np.abs(x) > .022) & (y < .115))                                     # 뒷다리 아래 (따로 띠)
    ok &= ~((z > .060) & (N[:, 2] > .55))                                        # 가슴 앞 (목걸이)
    cand = np.nonzero(ok)[0]
    rng.shuffle(cand)
    spots = []
    pts = []
    for i in cand:
        p = V[i]; nrm = N[i]
        belly = nrm[1] < -.55
        shoulder = (p[2] > .010) & (p[2] < .070) & (p[1] > .150)
        spine = abs(p[0]) < .016 and nrm[1] > .8
        gap = .0130 if belly else (.0088 if shoulder or spine else .0095)   # 0.14.40c 호피를 더 많이 (형선님 12/23)       # 0.14.40b 사진(형선님 벵갈 세 장)처럼 작은 점이 촘촘히 — 383 로제트는 사진보다 1.6배 크고 듬성        # 0.14.40 그림으로 칠하니 작은 로제트도 또렷 — 사진처럼 더 작고 촘촘히        # 0.14.24: 형선님 — 무늬가 더 많아야 함 (사진처럼 촘촘히)
        if pts and np.min(np.linalg.norm((np.array(pts) - p) * np.array([1, 1, 1 / 1.55]), axis=1)) < gap: continue   # 몸 길이 쪽은 길쭉한 꼴만큼 더 띄움 (서로 붙어 큰 얼룩이 되지 않게)
        pts.append(p)
        r = rng.random()
        if belly: kind = 2
        elif shoulder: kind = 3 if r < .55 else (2 if r < .80 else 1)
        elif spine: kind = 3 if r < .45 else (2 if r < .75 else 0)
        # 0.14.28 (형선님 기준): 도넛형(닫힌 로제트)·화살촉형(한쪽 트인)·발자국형(가운데 점 + 한쪽 작은 점 셋)이 섞이고 크기가 제각각
        # 0.14.40b 사진: 대부분 속이 찬 짙은 점·한쪽 트인 점, 속이 밤색인 로제트는 일부 — 똑같은 도넛이 줄지어 '로봇 그림' 같았음
        else: kind = 0 if r < .26 else (1 if r < .46 else (4 if r < .56 else (2 if r < .90 else 3)))
        size = (.0038 if belly else .0058) * (.55 + .90 * rng.random())   # 사진: 로제트 하나가 몸 길이의 6~8% — 많되 서로 붙지 않고 사이 금빛이 보이게
        if p[2] < -.060 and p[1] > .120: size *= 1.05                               # 엉덩이 로제트가 조금 큼 (사진 3·4·6)
        tone = 7. if (kind == 3 or rng.random() < .25) else 8.                     # 마블 줄·일부 점은 짙은 밤색, 나머지는 검은 밤색
        spots.append(dict(i=int(i), p=p, n=nrm, kind=kind, size=size, tone=tone, ph=rng.random(4) * 6.28, open=rng.random() * 6.28,
                          ang=rng.normal(0, .16) + (1.25 if kind == 3 and shoulder else 0.)))   # 몸통 방향 따라 가로로 흐르듯
    return spots


HEAD_SPOTS = None


def head_spot_layout(V, N):
    """0.14.42 머리 점 (형선님 12/23 391 '패턴을 다양하게 — 지금은 이마에만 규칙적으로'): 정수리·머리 옆·귀 밑·볼 뒤에 작은 점·트인 점·짧은 마블 획.
    사진 IMG_4206·측면: 이마 줄 사이·관자놀이·볼 뒤가 작은 점으로 얼룩짐. 눈가 고글·수염 패드·턱·코 등줄 둘레는 비움"""
    rng = np.random.default_rng(44)
    x, y, z = V[:, 0], V[:, 1], V[:, 2]
    E = np.array(EYE)
    de = np.minimum(np.linalg.norm(V - E, axis=1), np.linalg.norm(V - E * np.array([-1, 1, 1]), axis=1))
    ok = (z > fz(.090)) & (y > .199) & (de > EYE_R * 1.75)
    ok &= ~((np.abs(x) < .0045) & (z > fz(.120)))                                  # 이마 가운데 줄 자리
    ok &= ~((np.abs(x) < .0125) & (z > fz(.140)) & (y < .2200))                    # 콧등·눈 사이 아래
    ok &= ~((y < .2085) & (z > fz(.138)))                                         # 주둥이·수염 패드
    ok &= ~(N[:, 1] < -.35)                                                        # 턱 밑
    cand = np.nonzero(ok)[0]; rng.shuffle(cand)
    spots = []; pts = []
    for i in cand:
        p = V[i]
        if pts and np.min(np.linalg.norm(np.array(pts) - p, axis=1)) < .0058: continue
        pts.append(p)
        r = rng.random()
        kind = 2 if r < .55 else (1 if r < .78 else 3)
        size = .0019 + .0016 * rng.random()
        spots.append(dict(i=int(i), p=p, n=N[i], kind=kind, size=size, tone=8. if rng.random() < .7 else 7., ph=rng.random(4) * 6.28,
                          open=rng.random() * 6.28, ang=rng.normal(0, .5) + 1.57))
    return spots


def spot_field(v, n, spots):
    """몸 무늬 → (짙음 D 0~1, 밤색 속 B 0~1, 짙은 빛 단계 K 7~8).
    로제트: 짙은 테 + 밤색 속 · 트인 로제트(화살촉·반달): 테만 · 점: 속이 찬 짙은 점 · 마블 줄: 길쭉하게 이어진 짙은 줄"""
    D = np.zeros(len(v)); B = np.zeros(len(v)); K = np.full(len(v), 8.)
    ez = np.array([0, 0, 1.]); ey = np.array([0, 1., 0])
    for s in spots:
        c = s["p"]; nc = s["n"]
        dv = v - c
        near = (np.abs(dv).max(1) < .045)
        if not near.any(): continue
        idx = np.nonzero(near)[0]
        q = dv[idx]
        h = q @ nc
        keep = (np.abs(h) < .010) & ((n[idx] @ nc) > .35)
        idx = idx[keep]; q = q[keep]
        if not len(idx): continue
        tz = ez - nc * (ez @ nc)
        if np.linalg.norm(tz) < .3: tz = ey - nc * (ey @ nc)
        tz /= np.linalg.norm(tz); tw = np.cross(nc, tz)
        ca, sa = np.cos(s["ang"]), np.sin(s["ang"])
        a1 = ca * tz + sa * tw; a2 = -sa * tz + ca * tw
        u = q @ a1; w = q @ a2
        k = s["kind"]; sz = s["size"]
        el = {0: 1.50, 1: 1.50, 2: 1.30, 3: 2.7, 4: 1.25}[k]                       # 몸 길이 쪽으로 길쭉
        ru, rw = sz * np.sqrt(el), sz / np.sqrt(el)
        th = np.arctan2(w / rw, u / ru)
        wob = 1 + .13 * np.sin(3 * th + s["ph"][0]) + .05 * np.sin(5 * th + s["ph"][1]) + .06 * np.sin(2 * th + s["ph"][2])
        e = np.sqrt((u / ru) ** 2 + (w / rw) ** 2) / wob
        e = e * (1 + .10 * noise3(v[idx] * 1.0, 900, 31 + int(s["ph"][3] * 10)))     # 0.14.40b 가장자리를 털결처럼 고르지 않게 (매끈한 타원 X)
        if k in (2, 3):
            dv_ = 1 - ss(e, .80, 1.0)
            bv = np.zeros(len(idx))
        elif k == 4:   # 발자국형: 가운데 짙은 점 + 한쪽에 작은 점 셋 (발가락)
            dv_ = 1 - ss(e, .52, .66)
            for a_ in (-.75, 0., .75):
                aa = s["open"] + a_
                du = u - 1.18 * ru * np.cos(aa); dw = w - 1.18 * rw * np.sin(aa)
                dv_ = np.maximum(dv_, 1 - ss(np.sqrt(du ** 2 + dw ** 2) / (.30 * sz), .80, 1.0))
            bv = np.zeros(len(idx))
        else:
            dv_ = 1 - ss(np.abs(e - .74), .20, .32)                               # 테 (0.14.40b 두껍게 — 작은 로제트는 사진에서 속이 조금만 보임)
            if k == 1:   # 트인 로제트 (테의 한쪽이 끊김 — 화살촉·반달 꼴), 속은 바탕 빛
                dv_ = dv_ * (1 - ss(np.cos(th - s["open"]), .30, .70))
                bv = np.zeros(len(idx))
            else:
                bv = 1 - ss(e, .46, .58)                                           # 적갈색 속
        tone = s["tone"]
        upd = dv_ > D[idx]
        K[idx] = np.where(upd & (dv_ > .3), tone, K[idx])
        D[idx] = np.maximum(D[idx], dv_)
        B[idx] = np.maximum(B[idx], bv)
    return D, B, K


def head_lines():
    """얼굴·머리 줄 (휜 선, 선마다 굵기 m, 짙음, 끊김 0~1). 점은 몸 면 위로 붙여 씀"""
    L = []
    def add(pts, w, k=1.0, sym=True, brk=.6):
        pts = np.array(pts, float)
        L.append((pts, w, k, brk))
        if sym and np.any(np.abs(pts[:, 0]) > 1e-6):
            m = pts.copy(); m[:, 0] *= -1; m[:, 2] += .0004; L.append((m, w * 1.08, k, brk))
    # 이마 M: 가운데 줄 — 콧등 위에서 이마·머리 위를 지나 목까지 (목에서는 끊어진 줄)
    add([(0, .2140, .1500), (0, .2260, .1380), (0, .2340, .1240), (0, .2390, .1080), (0, .2350, .0920), (0, .2200, .0800)], .0016, sym=False, brk=.35)
    # M 옆 다리 둘
    add([(.0085, .2210, .1440), (.0105, .2320, .1260), (.0120, .2380, .1090), (.0130, .2330, .0910), (.0125, .2160, .0790)], .0015)
    add([(.0150, .2245, .1410), (.0185, .2330, .1250), (.0215, .2350, .1120)], .0013)
    # 마스카라 (눈꼬리 → 귀 밑) 와 볼 줄
    add([(.0255, .2170, .1375), (.0290, .2185, .1270), (.0315, .2210, .1150)], .0015, brk=0.)
    add([(.0215, .2060, .1365), (.0270, .2070, .1240), (.0305, .2095, .1110)], .0014)
    # 0.14.40c 얼굴 호피를 더 (형선님 12/23 사진 IMG_4206: 이마에 가는 세로 줄 여럿, 정수리 끊어진 줄, 볼에 작은 점 줄)
    add([(.0040, .2200, .1470), (.0048, .2300, .1310), (.0052, .2360, .1150)], .0011, .9)
    add([(.0175, .2330, .1200), (.0200, .2390, .1050), (.0210, .2360, .0920)], .0012, .9)
    for cx, cy, cz in ((.0190, .2020, .1400), (.0225, .2000, .1330), (.0255, .1990, .1250), (.0170, .1985, .1430), (.0205, .1960, .1360), (.0235, .1950, .1280)):
        add([(cx, cy, cz), (cx + .0012, cy - .0002, cz - .0010)], .0013, .95)     # 볼 점 (수염 뿌리 위 줄지은 작은 점)
    return L


# 얼굴 줄 점을 몸 면 위로 붙임
def _snap_lines():
    out = []
    for pts, w, k, brk in head_lines():
        dense = []
        for i in range(len(pts) - 1):
            for t in np.linspace(0, 1, 8, endpoint=False):
                dense.append(pts[i] * (1 - t) + pts[i + 1] * t)
        dense.append(pts[-1])
        dense = np.array(dense); dense[:, 2] = fz(dense[:, 2])
        out.append((project(sdf_body, dense), w, k, brk))
    return out


def line_field(v, lines):
    out = np.zeros(len(v))
    for li, (pts, w, k, brk) in enumerate(lines):
        dm = np.full(len(v), 9.)
        for i in range(len(pts) - 1):
            dm = np.minimum(dm, seg_dist(v, pts[i], pts[i + 1]))
        near = dm < w * 1.2
        val = np.zeros(len(v))
        if near.any():
            # 0.14.42 (형선님 12/23 391 '이마에만 규칙적으로 있으니 이상해'): 줄을 군데군데 끊고(점선·짧은 획) 굵기를 고르지 않게 — 사진 IMG_4206 의 이마 줄은 끊긴 획
            nz = noise3(v[near], 520, 300 + li)
            wv = w * (.80 + .45 * ss(noise3(v[near], 900, 400 + li), -.5, .5))
            cut_ = 1 - brk * (1 - ss(nz, -.30, .02))
            val[near] = k * (1 - ss(dm[near], wv * .40, wv)) * cut_
        out = np.maximum(out, val)          # 0.14.40 칸마다 칠하니 줄이 또렷해져 — 사진처럼 가늘게 (전엔 삼각형이 뭉개 가늘게 보였음)
    return out


def blend(a, b, w):
    return a * (1 - w) + b * w


def darkness(v, n, part, spots=None, lines=None):
    """값 네 가지: 바탕 짙음 g(0 흰빛 ~ .5 짙은 주황, 부드럽게 바뀜) · 무늬 짙음 D · 로제트 밤색 속 B · 무늬 빛 단계 K(7 짙은 밤색, 8 검은 밤색).
    바탕: 배·가슴·턱·수염 패드·눈가는 흰 크림, 옆구리 옅은 금빛, 등은 짙은 주황"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    N = len(v)
    up = np.clip(n[:, 1], -1, 1)
    D = np.zeros(N); B = np.zeros(N); K = np.full(N, 8.)
    if part == "ear":
        g = np.zeros(N)
        for s in (1, -1):
            sel = (x * s > 0)
            if not sel.any(): continue
            base, u, nf, b = ear_frame(s)
            q = v[sel] - base
            a, w, c = q @ u, q @ b, q @ nf
            fw = ss(n[sel] @ nf, -.05, .35)                                 # 귀 앞(귓속) 1, 뒤 0
            hb, La = ear_size(s)
            half = np.maximum(hb * (1 - a / La), .002)
            r = np.clip(np.abs(w) / half, 0, 1.2)
            edge = ss(r, .72, .92)
            thumb = 1 - ss(np.sqrt(((a - .0136) / .0064) ** 2 + (w / .0051) ** 2), .7, 1.1)
            back = blend(.46, .18, thumb)                                     # 귀 뒤: 머리 빛, 가운데 밝은 엄지 자국
            # 0.14.40c 귓속 그라데이션 (형선님 12/23 '그라데이션 없이 두 색'): 가운데 밝은 크림(.05) → 가장자리 머리 빛(.44)으로 이어서, 끝으로 갈수록 조금 짙게
            inner = .05 + .39 * ss(r, .15, .98) ** 1.3 + .10 * ss(a, .016, .030)
            g[sel] = blend(back, inner, fw)
            # 귀 뒤 끝·가장자리 짙게
            D[sel] = (1 - fw) * np.maximum(ss(a, .019, .025), edge * ss(a, .007, .014)) * (1 - thumb)
        return g, D, B, K
    if part == "jaw":
        return np.full(N, .03), D, B, K                                     # 턱 흰빛
    # ----- 몸 바탕 -----
    side = ss(up + .22 * noise3(v, 28, 3), -.55, .15)                       # 흰 배 ~ 금빛 옆: 경계를 털결처럼 굽이지게 (곧은 줄이면 띠처럼 보임)
    topk = ss(up + .16 * noise3(v, 24, 5), .15, .85)
    g = .27 * side + .23 * topk                                                # 배 0 · 옆 .27 (금빛) · 등 .50 (짙은 주황) — 단계 값에 맞춰 등고선이 넓은 면을 헤매지 않게
    wch = ss(n[:, 2], .25, .55) * ss(z, .045, .075) * (1 - ss(y, .178, .196)) * (1 - ss(np.abs(x), .020, .036))
    g = blend(g, 0., wch)                                                     # 가슴 앞 흰 크림
    g = blend(g, 0., ss(z, .072, .092) * ss(-up, .05, .40))                   # 목 아래
    legw = (1 - ss(y, .108, .128)) * ss(np.abs(x), .012, .020)
    s_in = ss(-np.sign(x) * n[:, 0], -.05, .40)
    g = blend(g, .12, legw * s_in)                                            # 다리 안쪽 밝게 (0.14.28: 흰빛이 아닌 옅은 금빛 크림)
    g = blend(g, .27, legw * (1 - s_in))               # 다리 바깥 옅은 금빛
    # ----- 머리 -----
    E = np.array(EYE)
    gh = .39 + .11 * topk
    for s in (1, -1):
        de = np.linalg.norm(v - E * np.array([s, 1, 1]), axis=1)
        gh = blend(gh, .12, 1 - ss(de, EYE_R * 1.22, EYE_R * 1.45))          # 눈가 밝은 고글 (0.14.28: 좁게)
    pad = np.zeros(N)
    for s in (1, -1):
        pad = np.maximum(pad, 1 - ss(np.linalg.norm((v - np.array([s * .0080, .1990, float(fz(.1600))])) / np.array([.011, .0095, .012]), axis=1), .7, 1.15))
    gh = blend(gh, 0., pad)                                                   # 수염 패드 흰빛
    gh = blend(gh, 0., ss(-up, .20, .50))                                     # 턱 밑
    gh = blend(gh, 0., ss(z, fz(.122), fz(.132)) * (1 - ss(y, .1955, .2025)))         # 턱·입가 (0.14.42 얼굴을 짧게 한 만큼 위로)
    hw = ss(z, .085, .097)
    g = blend(g, gh, hw)
    # ----- 꼬리 바탕 -----
    tw = ss(-z, .135, .147) * ss(y, .07, .085)
    g = blend(g, .39 + .11 * topk - .12 * (1 - side), tw)
    # ----- 무늬 -----
    if spots is not None:
        Ds, Bs, Ks = spot_field(v, n, spots)
        wsp = (1 - hw) * (1 - tw)
        D = Ds * wsp; B = Bs * wsp; K = Ks
    def put(val, tone):
        nonlocal D, K
        upd = val > D
        K = np.where(upd & (val > .3), tone, K); D = np.maximum(D, val)
    # 다리 바깥 가로 띠 (끊어짐) — 정강이·팔뚝
    yy = y + .25 * np.where(z > 0, z - .06, -(z + .10))
    bar = .5 + .5 * np.sin(yy * 2 * np.pi / .028 + 1.3 * np.sign(x))
    br = ss(bar, .60, .78) * ss(noise3(v, 200, 7), -.55, -.15)              # 0.14.24: 다리 띠를 더 이어지게·더 많이 (사진 4·5)
    put(br * legw * (1 - .6 * s_in) * ss(y, .026, .036) * (1 - ss(y, .112, .124)), 8.)
    # 뒷발 뒤 (비절 ~ 발꿈치) 짙은 밤색
    put(ss(-n[:, 2], .55, .80) * ss(-z, .090, .100) * (1 - ss(y, .040, .052)) * ss(y, .014, .020) * ss(np.abs(x), .024, .030), 7.)
    # 가슴 목걸이 (끊어진 가로 띠 둘)
    yc = y + 1.6 * x ** 2 / .03
    band = np.maximum(1 - ss(np.abs(yc - .1715), .0026, .0042), 1 - ss(np.abs(yc - .1505), .0024, .0040))
    band *= ss(noise3(v, 180, 11), -.30, .05) * ss(n[:, 2], .20, .40) * ss(z, .048, .060) * (1 - hw)
    put(band, 7.)
    # 꼬리: 고리 띠 + 검은 끝
    tz = -z
    ring = ss(.5 + .5 * np.sin(tz * 2 * np.pi / .027 + 1.0), .64, .82) * ss(tz, .146, .158)
    put(ring * tw, 8.)
    tipd = np.linalg.norm(v - np.array(TIPS["tail4"]), axis=1)
    put((1 - ss(tipd, .015, .021)) * tw, 8.)
    # 0.14.42 머리 점 (정수리·옆·볼 뒤) — 흰 고글·수염 패드·턱은 비움(gh 가 밝은 곳)
    if HEAD_SPOTS is not None and part == "body":
        Dh, _, Kh = spot_field(v, n, HEAD_SPOTS)
        wh = hw * ss(gh, .22, .32)
        upd = Dh * wh > D
        K = np.where(upd & (Dh * wh > .3), Kh, K); D = np.maximum(D, Dh * wh)
    # 머리 줄·눈 테두리(아이라인)·코 테두리
    if lines is not None:
        put(line_field(v, lines) * ss(z, .072, .080), 8.)
    for s in (1, -1):
        # 0.14.28: 아몬드꼴 가는 아이라인 (둥근 테 없이 — 형선님 기준). 위아래로 눌린 타원 거리
        pass
    # 0.14.40c 아이라인은 눈꺼풀 구멍 가장자리를 따라 가늘게 (형선님 12/23 — 전엔 눈알보다 큰 둥근 고리가 떠 있었음)
    hd = DB.eye_hole(v, EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=EYE_K)
    if LINER_IN_D: put(1 - ss(hd, .0005, .0013), 8.)          # 0.14.59 빛깔 그림에선 무늬와 따로 옅게 칠함 (paint_rgb)
    # 0.14.36 (형선님 12/21 10번 '코 주위로 동그랗게 패턴이 있는데 자연스러워?'): 코 가운데에서 7.6mm 떨어진 둥근 고리를 짙게 칠해,
    # 코(앱이 그리는 벽돌빛 코, 반폭 6.4mm) 바깥에 동그란 테가 생겼음. 사진(벵갈 열두 장)의 코는 벽돌빛 코 가죽 가장자리만 가늘게 짙고,
    # 그 둘레 주둥이·수염 패드는 밝은 크림 — 둥근 테는 없음 → 고리를 뺌 (코 가장자리 빛은 앱의 코 빛깔이 맡음)
    return np.clip(g, 0, .55), np.clip(D, 0, 1), np.clip(B, 0, 1), K


def brighten_eye_pos():
    """눈 가운데를 얼굴 면 3mm 안으로 (눈이 튀어나오지 않게, 0.13.26) — 눈 둘레 면을 재어 확인용으로 출력"""
    p = np.array([[EYE[0], EYE[1], .120]])
    for zz in np.linspace(.120, .175, 2000):
        p[0, 2] = zz
        if sdf_body(p)[0] > 0: break
    return p[0, 2]


def fur_fields(v, n, part):
    """털 길이(다 자란 고양이, m)·긴 털 정도(0~1)·결. 벵갈은 짧고 촘촘한 털 (몸 3mm, 얼굴·발 1.5mm 남짓)"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .0030); lg = np.full(N, .06)
    comb = np.tile(np.array([0, -.30, -.85]), (N, 1)) + n * np.array([.05, 0, 0])
    if part == "body":
        leg = (y < .118) & (np.abs(x) > .014)
        L = np.where(leg, .0018 + .0010 * ss(y, .03, .11), L)
        comb[leg] = (0, -.9, -.1)
        belly = (y < .135) & (np.abs(x) < .03)
        L = np.where(belly, .0034, L)
        head = z > .090
        L = np.where(head, .0019, L)
        comb[head] = np.stack([np.sign(x[head]) * .25, np.full(head.sum(), .15), np.full(head.sum(), -.9)], 1)
        face = (z > fz(.132))
        L = np.where(face, .0013, L)
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s * EYE[0], EYE[1], EYE[2]]), axis=1)
            L *= .1 + .9 * ss(de, .011, .018)
        dn = np.linalg.norm(v - np.array(NOSE), axis=1)
        L *= .1 + .9 * ss(dn, .006, .014)
        tail = z < -.130
        L = np.where(tail, .0032, L)
        comb[tail] = (0, -.15, -.95)
    elif part == "jaw":
        L[:] = .0014; comb[:] = (0, -.6, .2)
    else:
        fr = np.stack([np.sign(x) * .25, np.full(N, .05), np.ones(N)], 1)
        fr /= np.linalg.norm(fr, axis=1, keepdims=True)
        inner = (n * fr).sum(1) > 0.2
        L[:] = .0011
        L = np.where(inner, .0018, L)
        comb[:] = (0, .4, -.2)
    return L, lg, comb


def fur_texture(size=512, seed=29):
    """벵갈 털: 가늘고 촘촘한 짧은 털 (매끈하게 윤기 나는 결)"""
    return DB.strand_texture(size, seed, n=20000, r0=.0044, r1=.0030, nc=4600, spread=.0048, tint=(255, 252, 246), lum0=.92)


def lmax_fn(p):
    """나눌 변 길이 한계 (m): 무늬가 잔 얼굴은 잘게, 몸 옆·등은 무늬 크기에 맞게"""
    z = p[:, 2]; y = p[:, 1]
    L = np.full(len(p), .018)                           # 0.14.24: 무늬가 작고 많아져 몸도 조금 잘게 (점보다 큰 삼각형은 무늬를 놓침)
    L = np.where(z > .090, .0085, L)                    # 머리·얼굴 (줄·눈 테두리)
    return L


EYE_SHAPE = (1.06, .74, .90)                  # 0.14.40c 앱 눈 꼴 (사진 IMG_4206: 크고 살짝 아몬드꼴, 바깥 꼬리 올라감)
EYE_TILT = .16
EYE_SP = lambda warp=None: DB.eye_spec(EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=EYE_K, warp=warp)    # 0.14.46 눈 받침 (eye_carve 와 같은 값)
EYE_K = .64                                    # 눈꺼풀 구멍 = 홍채의 76%
MOUTH = (0.1928, 0.131, 0.178, 0.017, 0.032)      # 0.14.42 입술 선 3.8mm 위로·입을 작게 (얼굴을 짧게). 전 (0.189, 0.131, 0.18, 0.019, 0.038)      # 입 (0.14.37): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (.0000, .0004, .0000, .0015, .0000, .0042, .0088, .50)    # 0.14.40c 八 자 작은 입 (형선님 12/23 '반원 → 코 밑으로 팔자, 훨씬 작게'): 인중 밑 가운데가 가장 높고 옆으로 곧게 내려감, 입 폭 3.0 → 2.1cm. 전 (.0008, .0010, .0008, .0016, .0040, .0065, .0150)          # 0.14.40 입술 선 굴곡 (DB.Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


LINER_IN_D = True                              # 눈 화장선을 무늬 짙음(D)에 넣기 — 그림을 못 쓸 때의 구역 빛깔에만


def paint_rgb(P, N, tri, young, M, T, PT, JK, spots, lines):
    """0.14.40 그림 빛깔: 바탕(흰 크림 → 금빛 → 주황빛 금색)은 짙음 값을 이어서, 로제트 속 적갈색·무늬(짙은·검은 밤색)는 부드러운 가장자리로 덮음, 입 안 살빛"""
    lv = np.array(LV_RGB_YOUNG if young else LV_RGB)
    pt = PT[T[tri, 0]]; jk = JK[T[tri]].mean(1) > .5
    part = np.where(pt > 0, 2, np.where(jk, 1, 0))
    out = np.zeros((len(P), 3))
    for k, kind in ((0, "body"), (1, "jaw"), (2, "ear")):
        s = part == k
        if not s.any(): continue
        global LINER_IN_D; LINER_IN_D = False
        g, D, B, K = darkness(P[s], N[s], kind, spots if kind == "body" else None, lines if kind == "body" else None)
        # 0.14.59 눈 화장선 = 이 종의 눈 테두리: 이마 줄·점(무늬)은 그대로 두고 선만 털빛에서 LINE_K 만큼 (형선님 12/26 '조금만 더 흐리게').
        # 선 안에 걸친 무늬 조각은 빼서 선 진하기가 고르게
        e = ss(1 - ss(DB.eye_hole(P[s], EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=EYE_K), .0005, .0013), .40, .60) if kind == "body" else np.zeros(s.sum())
        D = D * (1 - e)
        c = np.stack([np.interp(g, LV_D, lv[:, ch]) for ch in range(3)], 1)
        c = c + (lv[M_LEVEL] - c) * ss(B, .38, .62)[:, None]
        pat = np.where((K > 7.5)[:, None], lv[8], lv[7])
        c = c + (pat - c) * ss(D, .40, .60)[:, None]
        c = c + (lv[8] - c) * (e * DB.LINE_K)[:, None]
        LINER_IN_D = True
        out[s] = c
    fur = out
    d = M.closed(P)
    inside = ss(-d, .0005, .0011) * (M.out(P) < .002) * (part != 2)
    out = out + (np.array(DB.MOUTH_RGB) - out) * inside[:, None]
    line = DB.lip_line(M, P) * (part != 2)
    out = out + (fur - out) * line[:, None]                                    # 0.14.59 선을 옅게 해도 입 안 분홍이 비치지 않게 선 자리는 먼저 털빛으로 덮음
    lip = np.maximum(line * DB.LINE_K, DB.lip_amount(M, P) * (part != 2))      # 0.14.42 입술 선·인중이 짙고 바깥으로 옅어짐 (형선님 12/23 391)
    return out + (np.array([.34, .22, .15]) - out) * (lip[:, None] * .80)      # 0.14.44 입 빛 연하게 (형선님 12/24) — 전 .16·.10·.07 를 그대로 섞음


def main():
    os.makedirs(OUT, exist_ok=True)
    global EYE, CARVE
    # 0.14.40c 눈 가운데 z 를 얼굴 겉에 맞춤 (앱 눈 앞면이 겉 1mm 안) — 그 뒤 눈꺼풀 구멍을 팜
    EYE = (EYE[0], EYE[1], DB.eye_z_at(sdf_body, EYE[0], EYE[1], EYE_R, EYE_SHAPE[2]))
    CARVE = True
    print('눈 가운데', np.round(EYE, 4))
    M = DB.Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입 (볼이 늘어나고 입술이 둥근)
    M.top = NOSE[1] - .0042 * .3                                     # 0.14.42 인중 위 끝 (코 밑)
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.085, -.004, -.345), (.085, .262, .190), 5400, None),
             ("earL", sdf_ear(1), (.004, .214, .088), (.070, .276, .126), 260, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.070, .214, .088), (-.004, .276, .126), 260, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []; JK = []
    off = 0
    tails = [IDX[k] for k in ("tail1", "tail2", "tail3", "tail4")]
    lines = _snap_lines()
    spots = None
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        nt0 = len(t)
        jk = None
        if name == "body":
            # 0.14.40: 무늬는 빛깔 그림(paint_step)이 칸마다 칠함 — 무늬 가장자리 나누기·등고선 자르기(점 1.6만 개)는 없앰. 몸 모양만 (머리는 조금 잘게)
            v, n, t = DB.refine(f, v, t, lambda p: np.minimum(np.minimum(M.lmax(p), lmax_fn(p)), DB.eye_lmax(p, EYE, EYE_R, .0018)))
            v, n, w_jaw, low = M.close(v, t)
            jk = M.jaw_kind(v, w_jaw, low)
            # 무늬 자리(로제트 가운데) 고르기는 촘촘한 후보 점에서 (그물 점이 성기어도 무늬 배치는 전과 같은 촘촘함)
            cv, cn, _ = DB.refine(M.closed, v, t, lmax_fn)
            spots = spot_layout(cv, cn)
            global HEAD_SPOTS
            HEAD_SPOTS = head_spot_layout(cv, cn)
            print('머리 점', len(HEAD_SPOTS))
        else:
            v, n, t = refine(f, v, t, lambda p: np.full(len(p), .0085))
        kind = "body" if bones is None else "ear"
        # 구역 (그림을 못 쓸 때만 보이는 대체 빛깔): 삼각형 가운데의 빛깔 값으로
        cen = v[t].mean(1); cnn = n[t].mean(1); cnn /= np.linalg.norm(cnn, axis=1, keepdims=True) + 1e-12
        tj = jk[t].mean(1) > .5 if jk is not None else np.zeros(len(t), bool)
        g = np.zeros(len(t)); Dk = np.zeros(len(t)); Br = np.zeros(len(t)); K = np.full(len(t), 8.)
        for kk, sel in (("body" if kind == "body" else "ear", ~tj), ("jaw", tj)):
            if sel.any():
                a = darkness(cen[sel], cnn[sel], kk, spots if kk == "body" else None, lines if kk == "body" else None)
                g[sel], Dk[sel], Br[sel], K[sel] = a
        z = np.where(Dk > .5, np.where(K > 7.5, 8, 7), np.where(Br > .5, M_LEVEL, G_ZONE[np.searchsorted(np.array(G_CUTS), g)]))
        if name == "body": z = np.where(DB.mouth_tris(M, v, t), NZ, z)         # 0.14.40 입 안 살빛 구역
        src, uv, t2 = DB.no_split(v, n, t)                              # 0.14.40 uv 는 그림 펼치기에서 (paint_step)
        if bones is None:
            # 몸: 꼬리 뼈는 빼고 무게를 줌 → 몸에서 튀어나온 꼬리 점만 꼬리 뼈(+뿌리에서 엉덩이와 섞음) (0.13.69)
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail1", "tail2", "tail3", "tail4")]
            bi, bw = DB.weights(v, allowed)
            tl = (v[:, 2] < -.118) & (v[:, 1] > .040) & (sdf_core(v) > .001)
            bt, wt = DB.weights(v[tl], tails + [IDX["root"]])
            k = ss(-v[tl, 2], .126, .144)[:, None]
            wt = wt * k; bw0 = bw[tl] * (1 - k)
            bi_t = np.concatenate([bt, bi[tl]], 1); bw_t = np.concatenate([wt, bw0], 1)
            o = np.argsort(-bw_t, 1)[:, :4]
            bi[tl] = np.take_along_axis(bi_t, o, 1); w4 = np.take_along_axis(bw_t, o, 1)
            bw[tl] = w4 / (w4.sum(1, keepdims=True) + 1e-12)
            bi, bw = DB.smooth_leg_weights(v, t, bi, bw)          # 0.14.36 다리 관절을 둥글게 (DB.smooth_leg_weights)
            bi, bw = DB.add_jaw_weight(bi, bw, w_jaw)               # 0.14.40 입술 선 앞 아래 = 턱, 볼·턱 밑은 섞임
        else:
            e = IDX[bones[0]]
            bi = np.zeros((len(v), 4), int); bw = np.zeros((len(v), 4)); bi[:, 0] = e; bi[:, 1] = IDX["head"]
            k = ear_weight(v, 1 if name == "earL" else -1); bw[:, 0] = k; bw[:, 1] = 1 - k
        L, lg, cb = DB.by_kind(fur_fields, v, n, kind, jk)
        if name == "body":
            L = DB.mouth_fur2(M, v, L, low)
            bag = DB.mouth_fit(DB.mouth_bag2(M, v, w_jaw, low), M.closed)
        V.append(v[src]); Nn.append(n[src]); UV.append(uv); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        JK.append(jk[src] if jk is not None else np.zeros(len(src), bool))
        off += len(src)
        print(name, nt0, '→', len(t), '삼각형', len(src), '점', '구역', np.bincount(z, minlength=NZ + 1))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    JK = np.concatenate(JK)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ + 1).tolist()
    # 0.14.40 빛깔 그림 (DB.paint_step): 로제트·얼굴 줄을 칸마다 (한 칸 약 0.3mm) — 삼각형 크기에 묶이지 않음
    V, Nn, T, UV1, pv = DB.paint_step(V, Nn, T, dict(UV=UV, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, JK=JK),
                                      lambda P, N_, tri, young: paint_rgb(P, N_, tri, young, M, T, PT, JK, spots, lines), "bengal")
    UV, BI, BW, FL, LG, CB, PT, JK = (pv[k] for k in ("UV", "BI", "BW", "FL", "LG", "CB", "PT", "JK"))
    # 0.14.43 몸 펴기·다리 줄이기 (dogrig BODY_WARP): 빚고 칠한 몸(옛 자리)을 새 자리로 — 법선·결도 같이
    V0 = V
    V = RG.warp_p(V0); Nn = RG.warp_dir(Nn, V0, True); CB = RG.warp_dir(CB, V0, False)
    ear = PT > 0                                                            # 귀 조각은 머리와 통째로 (고개 들 때 귀 아래끝만 남아 늘어나지 않게)
    V[ear] = RG.warp_p(V0[ear], rigid_head=True); Nn[ear] = RG.warp_dir(Nn[ear], V0[ear], True, rigid_head=True); CB[ear] = RG.warp_dir(CB[ear], V0[ear], False, rigid_head=True)
    nv, nt = len(V), len(T)
    lids = DB.lid_morph(V, Nn, T, PT, EYE_SP(RG.warp_p))   # 0.14.46 눈꺼풀 = 얼굴 피부 (몸 편 뒤 자리 — 앱 눈 자리와 같게)
    meta = {"v": 1, "kind": "cat", "look": "bengal", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0064, .0042, .0034], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones,
            **bag,
            "fur": "bengal_fur",
            # 빛깔·얼굴 값: 구역 빛깔(다 자란·새끼), 털 뿌리 그늘, 눈(연두·금빛 / 새끼 푸른 잿빛)·코(벽돌빛) 빛깔, 눈 꼴·기울기
            "zoneRGB": [list(c) for c in LV_RGB] + [list(DB.MOUTH_RGB)], "zoneRGBYoung": [list(c) for c in LV_RGB_YOUNG] + [list(DB.MOUTH_RGB)], "rootK": .84,
            "mouthZone": NZ, "uv1": 1, "paint": "bengal_paint",
            "eyeRGB": [.56, .58, .26], "eyeRGBYoung": [.38, .46, .54], "noseRGB": [.55, .30, .25],
            "eyeShape": list(EYE_SHAPE), "eyeTilt": EYE_TILT, "lids": lids,
            # 0.14.28: 털끝 은은한 금빛 광택(글리터) — 털 끝으로 갈수록 금빛을 곱하고 겉을 덜 거칠게
            "furRough": .62, "tipTint": [1.12, 1.03, 0.84],
            "whiskers": DB.whisker_pad(M.closed, (.0074, .1998, float(fz(.1590))), ln=.048)}     # 0.14.44 조금 짧게 (형선님 12/24 — 전 .058; 어린 팸은 앱이 머리 배율만큼 더 늘리지 않음) ·     # 0.14.42 흰 수염 (형선님 12/23 '수염 어딨어?')
    meta = RG.warp_meta(meta)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'bengal.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
        DB.write_uv1(f, UV1)
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_bengal_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ, UV1=UV1, EYE=RG.warp_p(np.array(EYE)), EYER=EYE_R)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'bengal_fur_c.png')); h.save(os.path.join(OUT, 'bengal_fur_h.png'))
    print('bengal.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'bengal.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
