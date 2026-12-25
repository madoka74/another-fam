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
import dogrig as RG
# 0.14.43 몸은 옛 자리(REST0 …)로 빚고 적을 때 RG.warp_p 로 옮김 (dogrig BODY_WARP — 몸 펴기·다리 줄이기)
REST = RG.REST0.copy(); TIPS = dict(RG.TIPS0); EYE = RG.EYE0; NOSE = RG.NOSE0; PAW_FRONT = RG.PAW_FRONT0.copy(); PAW_HIND = RG.PAW_HIND0.copy()
DB.REST, DB.TIPS, DB.EYE, DB.NOSE, DB.PAW_FRONT, DB.PAW_HIND = REST, TIPS, EYE, NOSE, PAW_FRONT, PAW_HIND

assert CAT and LOOK == "siamese"
OUT = DB.OUT
# 0.14.18: 구역을 '짙음 사다리'로 — 전엔 구역 다섯(크림·그늘·띠·포인트·가장 밝음)의 단색이라 포인트 경계가 칼로 자른 듯했고
# (형선님: '검정 마스크와 스타킹을 신은 것 같다'), 포인트 빛깔도 거의 검정(0.22, 0.15, 0.115)이었음.
# 이제 구역 0 = 가장 밝음(가슴·배·목 아래), 구역 1..8 = 짙음 0 → 1 을 여덟 단계로 나눈 빛깔. 삼각형마다 짙음 값을
# 단계 사이에서 무작위로 섞어(디더링) 고르므로, 평균 빛깔이 짙음 값을 그대로 따라가 경계 없이 번짐.
# 빛깔 열쇠 (사진 8장 평균 — 짙은 씰 포인트 두 장, 옅은 포인트·새끼 여섯 장): 포인트 끝은 따뜻한 밤갈색, 검정 아님.
NLEV = 9
NZ = 1 + NLEV
KEY_D = [0, .20, .45, .70, 1.0]
# 0.14.24 (형선님 사진 5장 — '전체가 너무 흐려. 그라데이션은 양쪽 진한 부분에서 자연스레 섞이는 것'): 포인트 끝을 사진처럼 짙은 씰 갈색으로
# (0.14.18 은 끝이 0.31 로 옅어 얼굴·다리가 흐린 밤색이었음). 짙은 곳(가면·귀·발·꼬리)은 넓게 짙고, 몸 크림과 만나는 띠에서만 섞임
# 0.14.28 (형선님 기준): 몸은 따뜻한 베이지~연갈색(크림보다 짙게), 포인트는 거의 검정에 가까운 짙은 갈색
KEY_RGB = [(0.93, 0.88, 0.78), (0.84, 0.74, 0.60), (0.46, 0.33, 0.24), (0.22, 0.150, 0.110), (0.115, 0.080, 0.062)]   # 0.14.40b 몸 크림빛 (사진 c68bc106·a00337ec 와 나란히 — 383 몸은 누런 황갈색)
# 새끼: 몸은 더 하얗고 포인트는 옅은 갈색 — 그래도 가면·귀·발이 또렷이 보이게 (자라며 다 자란 빛깔로 — 앱이 나이로 섞음)
# 0.14.33 (형선님: 샴 아기 귀가 아주 크고 얼굴이 어색): 6주 아기(스타 44일)는 섞임 3/4 이 새끼 빛깔인데, 새끼 포인트 끝이 0.37 로 짙어
# 귀·얼굴이 짙은 밤색 덩어리로 보였음. 사진 속 새끼(3201a0c0·cb8ba4b0)는 크림빛 흰 몸에 코·귀·발만 옅은 잿밤색 → 포인트 끝 0.55 로 옅게
KEY_RGB_YOUNG = [(0.97, 0.95, 0.91), (0.92, 0.88, 0.82), (0.80, 0.74, 0.67), (0.66, 0.58, 0.52), (0.55, 0.47, 0.42)]
BRIGHT, BRIGHT_YOUNG = (0.97, 0.94, 0.88), (0.98, 0.96, 0.93)


# 0.14.24: 사다리 단계를 크림 쪽에 촘촘히 — 등 그늘(짙음 0.1~0.3)이 옆 단계와 빛깔 차가 작아 디더링이 얼룩으로 보이지 않게
# 0.14.28: 아홉 단계 — 몸 빛깔(짙음 0.1~0.3)을 더 잘게 나눠 디더링 얼룩이 보이지 않게 (형선님: 반점·줄무늬 없음)
LEV_D = [0.0, .07, .14, .21, .30, .42, .58, .78, 1.0]
assert len(LEV_D) == NLEV


def ramp(keys):
    lv = LEV_D
    return [tuple(float(np.interp(d, KEY_D, [k[c] for k in keys])) for c in range(3)) for d in lv]


ZONE_RGB = [BRIGHT] + ramp(KEY_RGB)
ZONE_RGB_YOUNG = [BRIGHT_YOUNG] + ramp(KEY_RGB_YOUNG)


def sdf_core(p):
    """몸통·가슴·엉덩이 (꼬리·다리·머리 빼고) — 0.14.28: 짧고 탄탄한 몸통(옆에서 거의 정사각형), 배가 살짝 올라붙음"""
    # 0.14.43 (형선님 12/23 측면 사진 70148fac '몸통도 뒷다리 허벅지 부분이 두툼해서 앞보다 커 보여 — 옆으로 넓은 게 아니라 아래로'):
    # 네모 상자 같던 몸통 → 깊은 가슴(앞이 가장 깊음) · 허리로 올라붙는 배 · 아래로 두툼한 엉덩이·허벅지. 폭은 그대로(옆으로 넓히지 않음).
    # 몸길이·다리 길이는 dogrig BODY_WARP 가 펴고 줄임
    d = sd_cone(p, (0, .180, -.086), (0, .180, .040), .0330, .0335)                # 등 (곧은 윗선)
    d = smin(d, sd_ell(p, (0, .163, .040), (.0300, .0470, .0420)), .02)           # 깊은 가슴 (가장 깊은 곳이 앞다리 뒤)
    d = smin(d, sd_ell(p, (0, .172, -.018), (.0310, .0320, .0600)), .02)          # 배 (뒤로 갈수록 올라붙음)
    d = smin(d, sd_ell(p, (0, .174, -.086), (.0340, .0420, .0400)), .02)          # 엉덩이 (둥글고 높음)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0255, .150, -.078), (.0165, .0360, .0300)), .016)   # 넓적다리 근육 (아래로 두툼 — 무릎 위까지)
    return d


def sdf_head(p):
    """0.14.36 (형선님 12/22: '귀만 사진처럼 바꾸니 뿔이 됐다 — 얼굴 형태도 어울리게'): 쐐기 얼굴.
    사진(정면): 머리는 귀 밑 높이(관자놀이·광대)에서 가장 넓고, 눈 아래로 곧게 좁아져 좁은 주둥이·작은 턱 — 귀 바깥 선이 뺨 선을 그대로 이어
    머리+귀가 큰 세모 하나로 보임. 정수리는 평평하고 넓음(귀 안쪽 밑이 그 양 끝). 옆에서는 이마에서 코끝까지 거의 곧은 선.
    전(0.14.28)엔 머리뼈가 좁고 둥근 공(폭 4.7cm, 정수리가 귀 사이로 솟음)에 둥근 주둥이가 높이 붙어, 귀가 공 위에 꽂힌 뿔처럼 보였음.
    주둥이 앞 길이는 0.14.28 기준(짧게)을 거의 그대로 두고, 얼굴을 아래로 조금 길게(코 6mm 낮게)·옆을 세모로 바꿈"""
    # 0.14.40c (형선님 12/23 사진 IMG_4198 정면과 나란히: '귀를 빼고 보면 원에 가깝고 턱 쪽이 살짝 뾰족 — 지금은 옆으로 넓적하고 볼부터 홀쭉해져
    # 턱이 이상하게 붙음'): 쐐기 옆선(광대 → 주둥이 콘)을 빼고 둥근 볼·수염 패드로. 눈 높이 폭 6.1cm, 코 높이 폭 5.5cm(사진 0.9배), 턱으로 둥글게 좁아짐.
    # 눈 둘레는 앞을 보는 넓고 얕은 면(눈 자리를 파도 눈꺼풀이 고르게 둘러싸게)
    d = sd_ell(p, (0, .2365, .0960), (.0255, .0195, .0275))                       # 머리뼈 (조금 넓고 둥글게)
    d = smin(d, sd_ell(p, (0, .2285, .1240), (.0280, .0150, .0130)), .010)        # 눈 둘레 — 앞을 보는 넓은 면 (눈 바깥까지 14° 남짓만 비탈)
    for s in (1, -1):
        d = smin(d, sd_ell(p, (s * .0180, .2330, .1045), (.0105, .0110, .0165)), .012)   # 관자놀이·광대 위 (0.14.42 조금 안으로 — 귀 바깥 테두리가 꺾이지 않고 이어지게)
        # 0.14.42 (형선님 12/23 391 '볼이 빵빵 — 사진은 훨씬 부드럽게 완만하게 원을 그림'): 볼을 안으로·납작하게, 녹임을 크게 —
        # 눈 밑에서 불룩 튀어나왔다 주둥이로 홀쭉해지던 선이 관자놀이에서 턱까지 한 호로 이어지게 (코 높이 폭 5.5 → 5.0cm)
        d = smin(d, sd_ell(p, (s * .0108, .2170, .1225), (.0110, .0125, .0150)), .016)   # 볼
        d = smin(d, sd_ell(p, (s * .0052, .2075, .1415), (.0058, .0048, .0055)), .005)   # 수염 패드 (코 밑 입 옆 도톰한 살 — 코 앞으로 나오지 않게)
    d = smin(d, sd_ell(p, (0, .2115, .1400), (.0078, .0072, .0095)), .007)        # 주둥이 (0.14.40c 조금 작게 — 둥근 볼과 겹쳐 돼지코처럼 부풀지 않게)
    d = smin(d, sd_cone(p, (0, .2420, .1150), (0, .2150, .1480), .0075, .0050), .006)   # 이마 → 콧등 곧은 선
    return d


def sdf_body(p):
    d = sdf_core(p)
    d = smin(d, sd_cone(p, (0, .186, .052), (0, .216, .090), .0225, .0170), .016)  # 목 (0.14.43 조금 가늘게 — 고개를 들면 목이 보임)
    d = smin(d, sdf_head(p), .012)
    # 0.14.44 (형선님 12/24 394 샴 옆·뒤집어 누운 모습 '턱 아래가 왜 각이 꺾여 있어 — 측면 사진과 비교해 자연스럽게, 다른 팸도 공통인지'): 턱 조각 뒤끝과
    # 머리 밑·목 앞 사이가 위로 파여(옆에서 본 아랫선이 턱 뒤에서 1cm 올라갔다 목으로 꺾여 내려감) 오목한 각이 생겼음 → 턱 밑 살로 메워 턱 → 목이 둥글게 이어지게
    d = smin(d, sd_ell(p, (0, .1985, .108), (.0100, .0065, .0160)), .008)
    d = DB.eye_carve(p, d, EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=.76)                         # 0.14.40c 눈꺼풀 사이로 홍채가 통째로 보이게
    for s in (1, -1):
        # 앞다리: 가늘고 곧게 긴 다리 → 작고 둥근 타원 발
        # 0.14.43 다리를 가늘게·발을 작게 (사진: 다리 굵기가 몸통 깊이의 1/4 남짓, 작고 둥근 발 — 다리를 줄이니 굵은 기둥처럼 보였음)
        d = smin(d, sd_cone(p, (s * .030, .156, .058), (s * .034, .094, .050), .0185, .0110), .016)
        d = smin(d, sd_cone(p, (s * .034, .094, .050), (s * .034, .036, .060), .0090, .0070), .005)
        d = smin(d, sd_cone(p, (s * .034, .036, .060), (s * .034, .015, .066), .0070, .0067), .004)
        d = smin(d, sd_ell(p, (s * .034, .0100, .068), (.0088, .0092, .0128)), .007)
        # 뒷다리: 조금 더 긴 넓적다리 → 무릎 → 정강이 → 높은 비절 → 발
        # 0.14.36: 무릎·비절 자리는 뼈대(dogrig, 사진의 선 자세 각)를 따름. 넓적다리를 가늘게(.0270 → .0215) — 엉덩이 폭이 가슴의 1.19배로
        # 사진(1.05배 남짓)보다 넓어 엉덩이만 커 보였음 (형선님 12/21 8번)
        kn, hk, me, ft = DB.hind_pts(s, .016)
        d = smin(d, sd_cone(p, (s * .032, .165, -.084), kn, .0200, .0125), .014)
        d = smin(d, sd_cone(p, kn, hk, .0102, .0072), .005)
        d = smin(d, sd_cone(p, hk, me, .0072, .0068), .004)
        d = smin(d, sd_ell(p, ft + np.array([0, .0095, .005]), (.0088, .0092, .0132)), .007)
    tp = [REST[IDX[n]] for n in ("tail1", "tail2", "tail3", "tail4")] + [np.array(TIPS["tail4"])]
    tr = [.0102, .0086, .0070, .0054, .0034]                                       # 0.14.43 길고 뿌리가 조금 굵은 꼬리 (사진: 몸통 길이만큼, 끝으로 갈수록 가늘게)
    d = smin(d, sd_cone(p, (0, .178, -.114), tp[0], .015, tr[0]), .010)
    for i in range(4):
        d = smin(d, sd_cone(p, tp[i], tp[i + 1], tr[i], tr[i + 1]), .003)
    return d


def sdf_jaw(p):
    return sd_cone(p, (0, .2025, .124), (0, .2010, .1405), .0085, .0055)          # 0.14.40c 턱을 조금 넓게 — 둥근 얼굴이 살짝 뾰족한 턱으로 끝나게 (전 .0074)          # 작고 짧은 턱 (주둥이 밑에 숨듯) — 0.14.36 주둥이와 함께 4mm 낮게


def _ud_tri(p, a, b, c):
    """점들 p 에서 삼각형 abc 까지 거리 (부호 없음)"""
    a, b, c = (np.asarray(x, float) for x in (a, b, c))
    ba, pa = b - a, p - a; cb, pb = c - b, p - b; ac, pc = a - c, p - c
    nor = np.cross(ba, ac)
    s1 = np.sign(np.cross(ba, nor) @ pa.T) + np.sign(np.cross(cb, nor) @ pb.T) + np.sign(np.cross(ac, nor) @ pc.T)
    def seg(e, q):
        t = np.clip((q @ e) / (e @ e), 0, 1)
        return np.linalg.norm(q - np.outer(t, e), axis=1)
    edge = np.minimum(np.minimum(seg(ba, pa), seg(cb, pb)), seg(ac, pc))
    face = np.abs(pa @ nor) / np.linalg.norm(nor)
    return np.where(s1 < 2, edge, face)


# 0.14.36 귀 (형선님 12/21: '샴 귀가 무슨 뿔이 달린 것 같아. 모양은 얼굴에서 바로 이어지는 건데'): 전엔 머리 꼭대기 양옆에 밑 폭 3.6cm 의
# 둥근 잎 모양을 따로 세워, 앞에서 보면 머리와 귀 사이가 잘록하고 귀가 머리 위에 꽂힌 뿔처럼 보였음.
# 사진(형선님 첨부 정면 사진 + 12/18 샴 사진들): 귀는 아주 크고 밑이 넓은 세모 — 안쪽 밑은 정수리 가까이, 바깥쪽 밑은 눈 높이 바로 위
# 머리 옆에서 시작해 바깥 테두리가 쐐기 얼굴선(뺨 → 관자놀이)을 그대로 이어 올라가고, 끝은 위·바깥으로 약 45° 벌어짐. 얇고 앞면은 넓게 오목.
# 꼭짓점 셋(안쪽 밑·바깥 밑·끝)으로 얇은 판 두 장(가운데 줄을 뒤로 접어 오목)을 만들고, 밑은 머리 겉면 안쪽에 묻어 얼굴에서 바로 자라 나오게 함
EAR_IN = (.0080, .2535, .1010)       # 안쪽 밑 (평평한 정수리 양 끝)
EAR_OUT = (.0300, .2265, .1050)      # 바깥 밑 (관자놀이 — 뺨·광대 선이 귀 바깥 테두리로 이어짐). 0.14.44 (.0282, .2345) → 머리가 가장 넓은 높이(.030)로 내림: 전엔 바깥 밑이 머리 옆선 1.9mm 안에 있어 그 위로 머리 옆선이 곧게 서다가 귀 테두리가 바깥으로 꺾였음
EAR_TIP = (.0490, .2830, .0955)      # 끝 (위·바깥으로 벌어짐, 둥글게)
# 0.14.42 (형선님 12/23 391 '귀는 조금 더 크게, 바깥 테두리가 한 번 꺾임(파란 원), 조금 더 앞쪽에 — 지금은 뒤라 이마가 넓어 보임'):
# 세 점을 5.5mm 앞으로, 끝을 7mm 더 멀리(밑에서 끝까지 4.0 → 4.6cm), 바깥 밑을 관자놀이 덧살(광대 위) 바깥·아래에 둬 머리 옆선이 귀 바깥 테두리로 곧게 이어짐
# (전엔 관자놀이 덧살이 귀 바깥 밑보다 바깥으로 불룩해 그 위에서 귀 테두리가 꺾여 올라갔음)
# 0.14.36 (형선님 12/22): 귀를 얼굴에 맞춤 — 밑 폭 약 2.7cm · 밑에서 끝까지 약 4cm (사진: 귀 밑 폭 ≈ 머리 폭의 0.4, 길이 ≈ 밑 폭의 1.3배).
# 전엔 밑 3.5cm · 길이 6.4cm 의 바늘처럼 뾰족한 세모라 좁은 머리 위에서 뿔처럼 보였음. 끝은 둥글게(반지름 4mm), 앞면은 넓게 오목.


def ear_pts(s):
    sx = np.array([s, 1, 1])
    A, B, C = np.array(EAR_IN) * sx, np.array(EAR_OUT) * sx, np.array(EAR_TIP) * sx
    M = (A + B) / 2 + np.array([0, 0, -.0060])          # 밑 가운데를 뒤로 → 앞면이 오목
    Mt = M + (C - M) * .55 + np.array([0, 0, -.0030])   # 가운데 줄 (끝 쪽으로 갈수록 덜 접힘)
    return A, B, C, M, Mt


def _sd_tri2(q, p0, p1, p2):
    """2D 삼각형까지 부호 거리 (안 음수)"""
    e0, e1, e2 = p1 - p0, p2 - p1, p0 - p2
    v0, v1, v2 = q - p0, q - p1, q - p2
    def pq(v, e):
        return v - np.outer(np.clip((v @ e) / (e @ e), 0, 1), e)
    s = np.sign(e0[0] * e2[1] - e0[1] * e2[0])
    q0, q1, q2 = pq(v0, e0), pq(v1, e1), pq(v2, e2)
    dx = np.minimum.reduce([(q0 * q0).sum(1), (q1 * q1).sum(1), (q2 * q2).sum(1)])
    dy = np.minimum.reduce([s * (v0[:, 0] * e0[1] - v0[:, 1] * e0[0]), s * (v1[:, 0] * e1[1] - v1[:, 1] * e1[0]), s * (v2[:, 0] * e2[1] - v2[:, 1] * e2[0])])
    return -np.sqrt(dx) * np.sign(dy)


def sdf_ear(s):
    """밑이 넓은 세모를 귀 판 위에 그리고(끝·모서리 둥글게) 두께를 줌. 판 가운데는 뒤로 오목 (앞에서 보면 넓은 귓속)"""
    A, B, C, M, Mt = ear_pts(s)
    u = (B - A) / np.linalg.norm(B - A)
    n = np.cross(u, C - A); n /= np.linalg.norm(n)
    if n[2] < 0: n = -n                                  # 앞(+z)을 보는 면
    v = np.cross(n, u)
    if (C - A) @ v < 0: v = -v
    a2 = np.zeros(2); b2 = np.array([np.linalg.norm(B - A), 0]); c2 = np.array([(C - A) @ u, (C - A) @ v])
    R = .0055                                            # 둥근 끝 반지름 (0.14.40c .0040 → .0055: '위가 너무 뾰족')
    g = (a2 + b2 + c2) / 3
    sh = lambda q: g + (q - g) * .80                     # 둥글게 부풀릴 만큼 세모를 줄여 둠
    m2 = (a2 + b2) / 2; L = np.linalg.norm(c2 - m2); ax = (c2 - m2) / L
    def f(p):
        r = p - A
        q = np.stack([r @ u, r @ v], 1)
        e = _sd_tri2(q, sh(a2), sh(b2), sh(c2)) - R
        t = np.clip(((q - m2) @ ax) / L, 0, 1)
        lat = np.abs((q - m2) @ np.array([-ax[1], ax[0]]))
        hw = (1 - t) * b2[0] / 2 + t * R + 1e-6
        bump = np.clip(1 - (lat / hw) ** 2, 0, 1) * (1 - .5 * t)
        h = r @ n + .0065 * bump                         # 가운데를 뒤로 6.5mm 오목 (0.14.40c 깔때기처럼 — 전 4mm 는 판처럼 보였음)
        th = .0022 - .0010 * t                           # 두께 밑 2.2mm → 끝 1.2mm
        k = np.abs(h) - th
        return np.sqrt(np.maximum(e, 0) ** 2 + np.maximum(k, 0) ** 2) + np.minimum(np.maximum(e, k), 0)
    return f


def ear_weight(v, s):
    """귀 뼈 무게: 밑 줄(안쪽 밑 ~ 바깥 밑)에서 멀어질수록 귀 뼈 — 밑은 머리를 따름"""
    A, B, C, M, Mt = ear_pts(s)
    e = B - A
    t = np.clip(((v - A) @ e) / (e @ e), 0, 1)
    dist = np.linalg.norm(v - (A + np.outer(t, e)), axis=1)
    # 0.14.44 (형선님 12/24 394 '귀가 중간에 한 번 꺾여 갑자기 좁아져 올라감'): 전엔 밑에서 4 ~ 16mm 를 머리와 섞어, 어린 팸(귀를 머리보다
    # 작게 줄임)이나 귀를 돌릴 때 그 띠 아래는 머리 크기·위는 귀 크기라 테두리가 꺾였음 (다 큰 몸 정지 그림에선 안 보임). 밑 4mm 안에서 다 귀 뼈로
    return ss(dist, .0, .004)


def bone_segs():
    """뼈마다 선분 — 샴 머리·몸통 덧선 (cat_build 와 같은 꼴, 샴 자리)"""
    segs = {i: [] for i in range(NJ)}
    for i, n in enumerate(NAMES):
        for j in range(NJ):
            if PARENT[j] == i and not NAMES[j].startswith(("ear", "jaw", "FL0", "FR0", "HL0", "HR0", "tail1")):
                segs[i].append((REST[i], REST[j]))
        if n in TIPS: segs[i].append((REST[i], np.array(TIPS[n])))
    segs[IDX["head"]].append((np.array([0, .234, .100]), np.array([0, .2115, .151])))
    segs[IDX["head"]].append((np.array([.020, .226, .110]), np.array([-.020, .226, .110])))
    segs[IDX["root"]].append((REST[IDX["root"]], np.array([0, .178, -.112])))
    segs[IDX["chest"]].append((REST[IDX["chest"]], np.array([0, .168, .076])))
    return segs


DB.bone_segs = bone_segs


def fur_fields(v, n, part):
    """털 길이(다 자란 고양이, m)·긴 털 정도(0~1)·결. 샴은 아주 짧고 몸에 붙은 털 (몸 3.5mm, 얼굴·발 2mm 남짓)"""
    N = len(v)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    L = np.full(N, .0024); lg = np.full(N, .06)
    comb = np.tile(np.array([0, -.30, -.85]), (N, 1)) + n * np.array([.05, 0, 0])        # 앞에서 뒤로 눕힌 결
    if part == "body":
        leg = (y < .128) & (np.abs(x) > .014)
        L = np.where(leg, .0010 + .0006 * ss(y, .03, .11), L)              # 0.14.43 다리 털을 더 짧게 (털 겹이 가는 다리를 굵은 기둥처럼 보이게 했음)
        comb[leg] = (0, -.9, -.1)
        belly = (y < .146) & (np.abs(x) < .03)
        L = np.where(belly, .0030, L)
        head = z > .080
        L = np.where(head, .0016, L)
        comb[head] = np.stack([np.sign(x[head]) * .25, np.full(head.sum(), .15), np.full(head.sum(), -.9)], 1)
        face = (z > .126)
        L = np.where(face, .0011, L)
        for s in (1, -1):
            de = np.linalg.norm(v - np.array([s * EYE[0], EYE[1], EYE[2]]), axis=1)
            L *= .1 + .9 * ss(de, .011, .018)
        dn = np.linalg.norm(v - np.array(NOSE), axis=1)
        L *= .1 + .9 * ss(dn, .006, .014)
        tail = z < -.116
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
    """포인트 짙음 0~1 — 0.14.28 형선님 기준 (실 포인트):
    - 얼굴 마스크: 미간·눈 둘레·코·입·턱을 덮는 둥근 짙은 갈색 — 정수리(마스크와 귀 사이)는 몸과 같은 베이지 띠로 끊김 (귀와 이어지지 않음)
    - 귀·꼬리 전체·다리 아래: 거의 검정에 가까운 짙은 갈색. 다리는 팔꿈치·뒷무릎 아래부터 진해지고 위쪽과 부드럽게 번짐
    - 몸: 따뜻한 베이지~연갈색, 등·엉덩이·허벅지가 조금 더 진함. 반점·줄무늬 없음"""
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    if part == "ear":
        # 0.14.40c (형선님 12/23 '바깥쪽이 가장 어둡고 안쪽으로 조금 더 밝게 그라데이션 — 지금은 없음'): 귀 뒷면·테두리 1, 앞(귓속) 가운데로 갈수록
        # 0.62 까지 옅게, 끝으로 갈수록 다시 짙게
        out = np.zeros(len(v))
        for sg in (1, -1):
            A, B, C, Mm, Mt = ear_pts(sg)
            sel = np.sign(x) == sg
            if not sel.any(): continue
            ax = C - Mm; L = np.linalg.norm(ax); ax = ax / L
            q = v[sel] - Mm
            t = np.clip(q @ ax / L, 0, 1)
            lat = np.linalg.norm(q - np.outer(q @ ax, ax), axis=1)
            hw = (1 - t) * np.linalg.norm(B - A) / 2 + t * .004
            mid = 1 - ss(lat / hw, .25, .95)
            front = ss(n[sel, 2] + .15 * sg * -n[sel, 0], -.05, .35)
            out[sel] = 1 - .50 * front * mid * (1 - .6 * ss(t, .55, 1.0))
        return out
    # 얼굴 마스크 (0.14.37, 형선님 12/22 '사진과 색·그라데이션이 전혀 다름'): 꽉 찬 한 빛깔 가면 → 코·주둥이에서 가장 짙고(1) 눈 둘레·미간으로
    # 갈수록 옅어지는(0.66) 그라데이션. 다 자란 빛깔 사다리에선 0.66 도 짙은 갈색이라 어른은 전처럼 또렷한 가면이고, 새끼 사다리에선 0.66 이
    # 옅은 잿빛이라 6주 새끼(사진 3201a0c0·cb8ba4b0)처럼 코·주둥이만 짙고 얼굴은 크림빛. 전엔 가면 전체가 같은 짙음(.97)이라 새끼도 얼굴이
    # 통째로 짙은 밤색 덩어리였음
    e = np.linalg.norm((v - np.array([0, .2170, .1420])) * np.array([.92, .98, .78]), axis=1)   # 0.14.36 주둥이와 함께 낮게
    en = np.linalg.norm((v - np.array([0, .2105, .1480])) * np.array([1, 1.1, .9]), axis=1)    # 코·주둥이 가운데
    core = 1 - ss(en, .007, .026)
    if part == "jaw":
        return np.clip(np.maximum(.66 + .2 * core, core), 0, 1)                     # 턱: 주둥이와 같은 그라데이션
    # 0.14.42 (형선님 12/23 391 '그라데이션이 부드럽게 안 되고 그냥 투톤'): 가면 가장자리를 1.4 → 3.2cm 에 걸쳐 옅게(사진 IMG_4198: 눈 둘레·미간에서
    # 이마·뺨 바깥 베이지로 천천히 번짐), 뒤로 사라지는 곳도 넓게
    fall = 1 - ss(e, .0180, .0480)
    m = np.maximum(.70 * fall ** .85, core)
    m *= ss(z, .088, .122)                                  # 뒤(정수리·뺨 바깥)로는 사라짐
    # 다리: 앞다리 팔꿈치(약 .094) 아래, 뒷다리 뒷무릎(약 .106) 아래부터 진해지고 위로 부드럽게 번짐
    leg = (np.abs(x) > .012)
    fr = z > 0
    lp = np.where(fr, 1 - ss(y, .060, .114), 1 - ss(y, .066, .130))
    lp = lp * leg * (1 - ss(y, .132, .150))
    # 꼬리 전체
    tp = ss(-z, .112, .136) * (y > .04)
    # 몸: 베이지 바탕(짙음 약 .12) — 등·엉덩이·허벅지는 조금 더 진하게(.22~.28)
    up = np.clip(n[:, 1], 0, 1)
    body = .12 + .07 * up * ss(y, .170, .205) + .05 * ss(-z, .030, .090) * ss(y, .120, .200)
    thigh = (z < -.040) * (np.abs(x) > .020) * ss(y, .095, .130) * (1 - ss(y, .170, .190))
    body = body + .04 * thigh
    sh = np.where(z > .080, .12 + .04 * ss(-n[:, 2], -.2, .8) * ss(y, .228, .250), body)   # 머리 뒤·정수리: 몸과 같은 베이지 띠
    p = np.maximum.reduce([m, lp, tp, sh])
    return np.clip(p, 0, 1)


def brightest(v, n, part):
    """가장 밝은 곳 (구역 0): 뺨 바깥쪽·목·가슴·배 아래 — 밝은 크림"""
    if part != "body":
        return np.zeros(len(v))
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    dn = np.clip(-n[:, 1], 0, 1)
    b = (1 - ss(y, .128, .150)) * (np.abs(x) < .030) * (np.abs(z) < .08)                # 배 아래
    b = np.maximum(b, (1 - ss(np.abs(x), .016, .028)) * ss(z, .045, .072) * (y < .190) * (y > .125))   # 가슴 앞
    b = np.maximum(b, (z > .060) * (z < .112) * (y < .212) * (1 - ss(np.abs(x), .014, .024)) * ss(n[:, 2] - n[:, 1], .1, .5))   # 목 앞·아래 (앞·아래를 보는 면만)
    # 뺨 바깥쪽 (0.14.42 네모 상자 경계 → 부드러운 경계: 가면과 크림 사이가 칼로 자른 듯한 선이 되지 않게)
    b = np.maximum(b, ss(z, .086, .100) * (1 - ss(z, .116, .132)) * ss(np.abs(x), .016, .024) * (1 - ss(y, .218, .230)) * ss(y, .196, .206))
    return np.clip(b, 0, 1)


def pv_part(T, PT, JK, tri):
    """삼각형마다 부위: 0 몸 · 1 턱 · 2 귀 (그림 굽기에서 빛깔 식을 고름)"""
    pt = PT[T[tri, 0]]
    jk = JK[T[tri]].mean(1) > .5
    return np.where(pt > 0, 2, np.where(jk, 1, 0))


def paint_rgb(P, N, tri, young, M, part):
    """0.14.40 그림 빛깔: 구역(삼각형마다 사다리 한 단계 + 무작위 섞기) 대신 같은 식을 칸마다 이어진 값으로.
    짙음(포인트) → 사다리 빛깔을 이어서 섞음, 가장 밝은 곳(목·가슴·뺨 바깥)은 밝은 크림으로 부드럽게, 입 안은 살빛"""
    keys = KEY_RGB_YOUNG if young else KEY_RGB
    bright = np.array(BRIGHT_YOUNG if young else BRIGHT)
    out = np.zeros((len(P), 3))
    for k, kind in ((0, "body"), (1, "jaw"), (2, "ear")):
        s = part == k
        if not s.any(): continue
        pt = pointness(P[s], N[s], kind); br = brightest(P[s], N[s], kind)
        lowp = pt * (1 - .75 * br * (1 - np.clip((pt - .16) * 5, 0, 1)))
        if young and kind != "ear": lowp = lowp ** 1.8          # 새끼 얼굴: 사진(3201a0c0·cb8ba4b0)처럼 크림빛에 코·주둥이만 잿빛 — 가면 가장자리(.66)는 옅게
        c = np.stack([np.interp(np.clip(lowp, 0, 1), KEY_D, [kk[ch] for kk in keys]) for ch in range(3)], 1)
        bw = ss(br, .40, .85) * (1 - ss(pt, .14, .30))
        c = c + (bright - c) * bw[:, None]
        out[s] = c
    fur = out                                                               # 0.14.59 입 안 분홍을 칠하기 전 털빛
    d = M.closed(P)
    inside = ss(-d, .0005, .0011) * (M.out(P) < .002) * (part != 2)
    out = out + (np.array(DB.MOUTH_RGB) - out) * inside[:, None]
    line = (DB.lip_line(M, P) * (part != 2))[:, None]                       # 0.14.40c 짙은 입술 선 (다문 입 틈의 분홍을 가림)
    dark = np.array([.10, .07, .055])
    # 0.14.59 선을 옅게: 분홍 위에 덜 칠하면 분홍이 비치므로, 선 자리는 먼저 본래 털빛으로 다 덮고 그 털빛에서 짙은 빛 쪽으로 LINE_K 만큼만
    out = out + (fur + (dark - fur) * DB.LINE_K - out) * line
    lid = DB.lid_amount(EYE_SP(), P) * (part == 0)                           # 0.14.46 눈꺼풀 가장자리 흐린 짙은 띠 (감으면 한 줄, 뜨면 눈 테)
    return out + (dark - out) * lid[:, None]


def fur_texture(size=512, seed=23):
    """샴 털: 아주 가늘고 촘촘한 짧은 털 (벨벳 같은 결)"""
    return DB.strand_texture(size, seed, n=22000, r0=.0040, r1=.0028, nc=5000, spread=.0045, tint=(255, 253, 249), lum0=.93)


EYE_SHAPE = (1.04, .68, .90)                   # 0.14.40c 앱 눈 꼴 (.92,.9,.92 에 곱함) — 큰 아몬드 (사진: 눈 높이 ≈ 폭의 0.75). 전 (1.05, .66, .90) 은 가는 실눈
EYE_TILT = .22
EYE_SP = lambda warp=None: DB.eye_spec(EYE, EYE_R, EYE_SHAPE, EYE_TILT, k=.76, warp=warp)    # 0.14.46 눈 받침 (eye_carve 와 같은 값)                                # 바깥 눈꼬리 올림 (전 .32 — 사진은 10° 남짓)
MOUTH = (.2062, .121, .165, .018, .035)      # 입 (0.14.37): 입술 선 y · 입꼬리 z · 앞 z · 깊이 · 반너비
LIP = (.0000, .0004, .0000, .0016, .0000, .0045, .0100, .45)    # 0.14.40c 八 자 (형선님 12/23): 인중 밑이 가장 높고 옆으로 곧게 내려감(|x| 1cm 에 2.6mm), 입꼬리 올림·옆 계단 없앰, 입 폭 2.9 → 2.4cm. 전 (.0008, .0010, .0008, .0016, .0040, .0055, .0145)          # 0.14.40 입술 선 굴곡 (DB.Mouth): 입꼬리 올림 · 수염 패드 밑 처짐 · 가운데 올림 · 둥글기 · 옆 위 입술 내려옴 · 아래턱 반너비 · 입꼬리 반너비


def main():
    os.makedirs(OUT, exist_ok=True)
    rng = np.random.default_rng(31)
    M = DB.Mouth(sdf_body, sdf_jaw, MOUTH, LIP, REST[IDX["jaw"]])      # 0.14.40 한 그물 입
    y_lip, z_c, z_f, dep, wid = MOUTH
    parts = [("body", M.f_open, (-.085, -.004, -.300), (.085, .262, .176), 6800, None),
             ("earL", sdf_ear(1), (.000, .212, .074), (.068, .298, .112), 420, ["earL", "head"]),
             ("earR", sdf_ear(-1), (-.068, .212, .074), (-.000, .298, .112), 420, ["earR", "head"])]
    V = []; Nn = []; UV = []; T = []; BI = []; BW = []; FL = []; LG = []; CB = []; PT = []; TZ = []; JK = []
    off = 0
    tails = [IDX[k] for k in ("tail1", "tail2", "tail3", "tail4")]
    for pi, (name, f, lo, hi, target, bones) in enumerate(parts):
        v, n, t = mesh_of(f, lo, hi, target)
        if name == "body":
            def eye_l(q):
                de = np.minimum(np.linalg.norm(q - np.array([EYE[0], EYE[1], EYE[2]]), axis=1), np.linalg.norm(q - np.array([-EYE[0], EYE[1], EYE[2]]), axis=1))
                return np.where(de < EYE_R * 1.15, .0020, 1.0)
            v, n, t = DB.refine(f, v, t, lambda q: np.minimum(M.lmax(q), eye_l(q)))      # 입술 둘레·눈꺼풀만 잘게
            v, n, w_jaw, low = M.close(v, t)                           # 벌린 모습 → 다문 자리
            jk = M.jaw_kind(v, w_jaw, low)
        src, uv, t2 = DB.no_split(v, n, t)                              # 0.14.40 uv 는 그림 펼치기에서 (paint_step)
        if bones is None:
            # 몸: 꼬리 뼈는 빼고 무게를 줌 → 몸에서 튀어나온 꼬리 점만 꼬리 뼈(+뿌리에서 엉덩이와 섞음) — 0.13.69 코카에서 배운 것:
            # 꼬리 무게가 엉덩이에 번지면 꼬리를 흔들 때마다 엉덩이가 흔들림
            allowed = [i for i, nm in enumerate(NAMES) if nm not in ("jaw", "earL", "earR", "tail1", "tail2", "tail3", "tail4")]
            bi, bw = DB.weights(v, allowed)
            tl = (v[:, 2] < -.106) & (v[:, 1] > .040) & (sdf_core(v) > .001)
            bt, wt = DB.weights(v[tl], tails + [IDX["root"]])
            k = ss(-v[tl, 2], .112, .130)[:, None]
            # 뿌리 쪽은 엉덩이(뿌리) 무게와 섞음: 꼬리 무게 k, 나머지는 원래 몸 무게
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
        kind = "body" if bones is None else "ear"
        L, lg, cb = DB.by_kind(fur_fields, v, n, kind, jk if kind == "body" else None)
        if name == "body":
            L = DB.mouth_fur2(M, v, L, low)
            bag = DB.mouth_fit(DB.mouth_bag2(M, v, w_jaw, low), M.closed)
        pt = DB.by_kind(pointness, v, n, kind, jk if kind == "body" else None)
        br = DB.by_kind(brightest, v, n, kind, jk if kind == "body" else None)
        # 구역 (0.14.18): 삼각형 짙음 = 꼭짓점 평균 → 사다리 여덟 단계 사이에서 무작위로 섞어 고름(디더링) — 평균 빛깔이 짙음을 그대로 따라감.
        # 가장 밝은 곳(가슴·배·목 아래)도 크림과 같은 방식으로 섞음
        tt = np.interp(np.clip(pt[t].mean(1), 0, 1), LEV_D, np.arange(NLEV))
        lvl = np.minimum(NLEV - 1, np.floor(tt + rng.random(len(t))).astype(int))
        z = 1 + lvl
        # 0.14.28: 몸 바탕이 베이지(짙음 .12)가 되어 — 밝은 크림(목·가슴·뺨 바깥)은 짙음을 0 쪽으로 낮춰 가까운 단계끼리 섞이게 하고
        # (먼 빛깔끼리 디더링하면 흰 조각이 얼룩처럼 보였음), 그 안쪽 가장 밝은 곳만 구역 0
        bm = br[t].mean(1); pm = pt[t].mean(1)
        lowp = pm * (1 - .75 * bm * (1 - np.clip((pm - .16) * 5, 0, 1)))
        tt = np.interp(np.clip(lowp, 0, 1), LEV_D, np.arange(NLEV))
        lvl = np.minimum(NLEV - 1, np.floor(tt + rng.random(len(t))).astype(int))
        z = 1 + lvl
        z = np.where((bm > .62) & (pm < .2), 0, z)
        if name == "body": z = np.where(DB.mouth_tris(M, v, t), NZ, z)         # 0.14.40 입 안 살빛 구역
        V.append(v[src]); Nn.append(n[src]); UV.append(uv + pi * .37); T.append(t2 + off); TZ.append(z)
        BI.append(bi[src]); BW.append(bw[src]); FL.append(L[src]); LG.append(lg[src]); CB.append(cb[src]); PT.append(np.full(len(src), pi))
        JK.append(jk[src] if name == "body" else np.zeros(len(src), bool))
        off += len(src)
        print(name, len(v), '→', len(src), '점', len(t), '삼각형', '구역', np.bincount(z, minlength=NZ))
    V = np.concatenate(V); Nn = np.concatenate(Nn); UV = np.concatenate(UV); T = np.concatenate(T); TZ = np.concatenate(TZ)
    BI = np.concatenate(BI); BW = np.concatenate(BW); FL = np.concatenate(FL); LG = np.concatenate(LG); CB = np.concatenate(CB); PT = np.concatenate(PT)
    JK = np.concatenate(JK)
    order = np.argsort(TZ, kind='stable')
    T = T[order]; TZ = TZ[order]
    zones = np.bincount(TZ, minlength=NZ + 1).tolist()
    # 0.14.40 빛깔 그림 (DB.paint_step): 구역 대신 점마다 빛깔 식을 그대로 — 가면 그라데이션이 계단지지 않음
    V, Nn, T, UV1, pv = DB.paint_step(V, Nn, T, dict(UV=UV, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, JK=JK),
                                      lambda P, N_, tri, young: paint_rgb(P, N_, tri, young, M, pv_part(T, PT, JK, tri)), "siamese")
    UV, BI, BW, FL, LG, CB, PT, JK = (pv[k] for k in ("UV", "BI", "BW", "FL", "LG", "CB", "PT", "JK"))
    # 0.14.43 몸 펴기·다리 줄이기 (dogrig BODY_WARP): 빚고 칠한 몸(옛 자리)을 새 자리로 — 법선·결도 같이
    V0 = V
    V = RG.warp_p(V0); Nn = RG.warp_dir(Nn, V0, True); CB = RG.warp_dir(CB, V0, False)
    ear = PT > 0                                                            # 귀 조각은 머리와 통째로 (고개 들 때 귀 아래끝만 남아 늘어나지 않게)
    V[ear] = RG.warp_p(V0[ear], rigid_head=True); Nn[ear] = RG.warp_dir(Nn[ear], V0[ear], True, rigid_head=True); CB[ear] = RG.warp_dir(CB[ear], V0[ear], False, rigid_head=True)
    nv, nt = len(V), len(T)
    lids = DB.lid_morph(V, Nn, T, PT, EYE_SP(RG.warp_p))   # 0.14.46 눈꺼풀 = 얼굴 피부 (몸 편 뒤 자리 — 앱 눈 자리와 같게)
    meta = {"v": 1, "kind": "cat", "look": "siamese", "nv": nv, "nt": nt,
            "joints": [{"n": n, "p": p, "r": list(map(float, REST[i])), "g": GROUP[i]} for i, (n, p) in enumerate(zip(NAMES, PARENT))],
            "tips": {k: list(v) for k, v in TIPS.items()}, "eye": list(EYE), "eyeR": EYE_R, "nose": list(NOSE),
            "pawFront": list(map(float, PAW_FRONT)), "pawHind": list(map(float, PAW_HIND)), "uvTile": .06,
            "noseS": [.0062, .0042, .0034], "hipY": float(REST[IDX["HL0"]][1]), "zones": zones,
            **bag,
            "fur": "siamese_fur",
            # 0.14.16 빛깔·얼굴 값 (앱이 있으면 쓰고 없으면 종류 기본값): 구역 빛깔(다 자란·새끼), 털 뿌리 그늘, 눈·코 빛깔, 눈 꼴·기울기
            "zoneRGB": [list(c) for c in ZONE_RGB] + [list(DB.MOUTH_RGB)], "zoneRGBYoung": [list(c) for c in ZONE_RGB_YOUNG] + [list(DB.MOUTH_RGB)], "rootK": .86,
            "mouthZone": NZ, "uv1": 1, "paint": "siamese_paint",
            "eyeRGB": [.40, .58, .78], "eyeRGBYoung": [.36, .52, .72], "noseRGB": [.24, .17, .15],
            "eyeShape": list(EYE_SHAPE), "eyeTilt": EYE_TILT, "lids": lids,
            "whiskers": DB.whisker_pad(M.closed, (.0052, .2075, .1415), ln=.050)}      # 0.14.44 조금 짧게 (형선님 12/24 '나이·크기에 맞게 조금만' — 전 .060; 앱이 어린 팸은 머리 배율만큼 더 늘리지 않음) ·      # 0.14.42 흰 수염 (사진 IMG_4198·측면: 얼굴 폭만큼 김)
    meta = RG.warp_meta(meta)
    js = json.dumps(meta).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(os.path.join(OUT, 'siamese.bin'), 'wb') as f:
        f.write(b'AFD1' + struct.pack('<I', len(js)) + js)
        rec = np.concatenate([V, Nn, UV, CB, FL[:, None], LG[:, None], BI.astype(float), BW], 1).astype('<f4')
        f.write(rec.tobytes())
        f.write(T.astype('<u4').tobytes())
        DB.write_uv1(f, UV1)
    np.savez(os.path.join(os.path.dirname(os.path.abspath(__file__)), '_siamese_cache.npz'), V=V, N=Nn, UV=UV, T=T, BI=BI, BW=BW, FL=FL, LG=LG, CB=CB, PT=PT, TZ=TZ, UV1=UV1)
    c, h = fur_texture()
    c.save(os.path.join(OUT, 'siamese_fur_c.png')); h.save(os.path.join(OUT, 'siamese_fur_h.png'))
    print('siamese.bin', nv, '점', nt, '삼각형', os.path.getsize(os.path.join(OUT, 'siamese.bin')) // 1024, 'KB', '구역', zones)


if __name__ == '__main__':
    main()
