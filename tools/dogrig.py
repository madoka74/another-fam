"""말티즈 뼈대·자세 계산 (도구들이 같이 씀). 앱(Swift DogRig)과 같은 식 — 여기서 그려 보고 확인한 것이 그대로 앱에서 움직임.
좌표: +Z 앞(코), +Y 위, +X 개의 왼쪽. 단위 m, 다 자란 개(성견) 크기 기준. 관절 돌림은 쉬는 자세(서 있음)에서의 차이."""
import os
import numpy as np

# 이름, 부모, 쉬는 자리 (성견)
JOINTS = [
    ("root",  None,    (0, .165, -.100)),
    ("spine", "root",  (0, .169, -.015)),
    ("chest", "spine", (0, .169,  .060)),
    ("neck",  "chest", (0, .190,  .100)),
    ("head",  "neck",  (0, .230,  .132)),
    ("jaw",   "head",  (0, .218,  .154)),
    ("earL",  "head",  ( .041, .258, .138)),
    ("earR",  "head",  (-.041, .258, .138)),
    ("tail1", "root",  (0, .189, -.148)),
    ("tail2", "tail1", (0, .223, -.171)),    # 0.14.15 꼬리: 사진(깨몽)처럼 등 위로 느슨하게 넘긴 활 모양 — 전엔 끝이 앞·아래로
    ("tail3", "tail2", (0, .254, -.158)),    #   한 바퀴 말려(꼭대기에서 고리) 짧게 말린 꼬리로 보였음. 뿌리(tail1)는 그대로
    ("tail4", "tail3", (0, .271, -.130)),
    ("FL0", "chest", ( .040, .135, .068)),
    ("FL1", "FL0",   ( .040, .085, .058)),
    ("FL2", "FL1",   ( .040, .034, .066)),
    ("FR0", "chest", (-.040, .135, .068)),
    ("FR1", "FR0",   (-.040, .085, .058)),
    ("FR2", "FR1",   (-.040, .034, .066)),
    ("HL0", "root",  ( .042, .137, -.105)),
    ("HL1", "HL0",   ( .042, .088, -.093)),   # 0.14.15 말티즈 뒷다리: 0.13.81 코카와 같은 고침을 모든 개에 — 무릎 112°·비절 120° 로
    ("HL2", "HL1",   ( .042, .052, -.118)),   #   늘 웅크린 듯 굽어 보였음(형선님 사진). 무릎을 조금 뒤·위로, 정강이를 짧게 → 서 있을 때 무릎 139°·비절 137°
    ("HR0", "root",  (-.042, .137, -.105)),
    ("HR1", "HR0",   (-.042, .088, -.093)),
    ("HR2", "HR1",   (-.042, .052, -.118)),
]
NAMES = [j[0] for j in JOINTS]
IDX = {n: i for i, n in enumerate(NAMES)}
PARENT = [(-1 if j[1] is None else IDX[j[1]]) for j in JOINTS]
REST = np.array([j[2] for j in JOINTS], dtype=np.float64)
NJ = len(JOINTS)
# 뼈 끝 (자식이 없는 뼈의 끝 자리)
TIPS = {"head": (0, .224, .205), "jaw": (0, .210, .196), "earL": (.052, .208, .136), "earR": (-.052, .208, .136),
        "tail4": (0, .274, -.100), "FL2": (.040, .010, .080), "FR2": (-.040, .010, .080), "HL2": (.042, .010, -.106), "HR2": (-.042, .010, -.106)}
PAW_FRONT = np.array([0, -.034, .012])     # 손목 → 발바닥 닿는 점
PAW_HIND = np.array([0, -.050, .010])      # 뒤꿈치(비절) → 발바닥 닿는 점 (0.14.15: 높아진 비절에 맞춤, 코카와 같음)
EYE = (0.0205, .2385, .1805)                # 왼눈 가운데 (오른눈은 x 반대)
EYE_R = .0105
NOSE = (0, .2275, .2195)
# 성장 묶음: 뼈마다 어느 비율을 따르는지 (0 몸통, 1 머리, 2 주둥이·턱, 3 귀, 4 꼬리, 5 다리)
GROUP = [0, 0, 0, 0, 1, 2, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5]

# ---------- 종 (0.12.0): AF_SPECIES=cat 이면 페르시안 친칠라 뼈대 — 뼈 이름·순서·부모는 같고(앱 코드·동작 이름 그대로) 자리·비율만 다름 ----------
import os as _os
SPECIES = _os.environ.get("AF_SPECIES", "dog")
CAT = SPECIES == "cat"
if CAT:
    # 페르시안: 짧고 굵은 다리, 넓고 깊은 가슴·짧은 허리(코비형), 짧은 목, 크고 둥근 머리에 납작한 얼굴,
    # 작고 끝이 둥근 귀가 머리 양옆 낮게, 짧고 굵게 아래로 내린 꼬리 (털이 매우 길어 실제 몸보다 훨씬 크게 보임)
    JOINTS = [
        ("root",  None,    (0, .150, -.092)),
        ("spine", "root",  (0, .157, -.014)),
        ("chest", "spine", (0, .160,  .060)),
        ("neck",  "chest", (0, .178,  .094)),
        ("head",  "neck",  (0, .206,  .120)),
        ("jaw",   "head",  (0, .182,  .112)),
        ("earL",  "head",  ( .034, .244, .121)),
        ("earR",  "head",  (-.034, .244, .121)),
        ("tail1", "root",  (0, .163, -.146)),
        ("tail2", "tail1", (0, .156, -.185)),
        ("tail3", "tail2", (0, .145, -.221)),
        ("tail4", "tail3", (0, .131, -.252)),
        ("FL0", "chest", ( .040, .126, .070)),
        ("FL1", "FL0",   ( .040, .079, .060)),
        ("FL2", "FL1",   ( .040, .031, .067)),
        ("FR0", "chest", (-.040, .126, .070)),
        ("FR1", "FR0",   (-.040, .079, .060)),
        ("FR2", "FR1",   (-.040, .031, .067)),
        ("HL0", "root",  ( .043, .128, -.098)),
        ("HL1", "HL0",   ( .043, .083, -.073)),
        ("HL2", "HL1",   ( .043, .043, -.114)),
        ("HR0", "root",  (-.043, .128, -.098)),
        ("HR1", "HR0",   (-.043, .083, -.073)),
        ("HR2", "HR1",   (-.043, .043, -.114)),
    ]
    NAMES = [j[0] for j in JOINTS]
    IDX = {n: i for i, n in enumerate(NAMES)}
    PARENT = [(-1 if j[1] is None else IDX[j[1]]) for j in JOINTS]
    REST = np.array([j[2] for j in JOINTS], dtype=np.float64)
    # 귀 끝은 위로(선 귀), 꼬리 끝은 뒤 아래로
    TIPS = {"head": (0, .200, .170), "jaw": (0, .188, .163), "earL": (.049, .268, .127), "earR": (-.049, .268, .127),
            "tail4": (0, .116, -.276), "FL2": (.040, .008, .080), "FR2": (-.040, .008, .080), "HL2": (.043, .008, -.100), "HR2": (-.043, .008, -.100)}
    PAW_FRONT = np.array([0, -.031, .012])
    PAW_HIND = np.array([0, -.043, .014])
    # 0.14.36 (형선님 12/21 7번, 모든 팸): 페르시안도 서 있을 때 뒷무릎 105°·비절 116° 로 가장 웅크림 → 품종 기준(짧고 굵지만 곧은 다리) 약 120°·132°
    for _s, _n in ((1, "L"), (-1, "R")):
        REST[IDX["H" + _n + "1"]] = (_s * .043, .0849, -.0786); REST[IDX["H" + _n + "2"]] = (_s * .043, .0421, -.1093)
    PAW_HIND = np.array([0, -.0421, .0093])
    EYE = (0.0200, .2170, .1602)             # 0.14.40c 눈을 모음 (형선님 12/23 '얼굴에 비해 작고 너무 벌어져') — z 는 cat_build 가 얼굴 겉에 맞춰 다시 셈. 전 x .0245
    _EYE0 = (0.0245, .2165, .1602)             # 0.13.81: 눈이 커진 만큼(.0115 → .0128) 1.3mm 안으로 — 얼굴 면 밖으로 튀어나오지 않게
    EYE_R = .0136                            # 0.12.6: 사진처럼 크고 둥근 눈. 0.13.81: .0115 → .0128 (사진 2장: 얼굴에서 눈이 크고 둥글며 앞을 봄)
    NOSE = (0, .2050, .1752)

elif os.environ.get("AF_LOOK") == "cocker":
    # 0.13.81 코카 뒷다리(무릎 뒤·위로, 짧은 정강이)는 0.14.15 부터 모든 개의 기본 뼈대(위 JOINTS)라 따로 바꿀 것 없음.
    # 꼬리는 말티즈만 0.14.15 에 폈으므로 코카는 전 자리 그대로 (코카 몸·움직임이 바뀌지 않게)
    for _n, _v in (("tail2", (0, .229, -.170)), ("tail3", (0, .267, -.160)), ("tail4", (0, .285, -.126))):
        REST[IDX[_n]] = _v
    TIPS = dict(TIPS, tail4=(0, .279, -.088))

LOOK = os.environ.get("AF_LOOK", "")
# 사진에 겹쳐 맞춤 (0.14.96, tools/dog_photo.py): 귀 붙는 자리(말티즈·코카)·코카 긴 꼬리. COCKER_TAIL = 0 이면 앞의 짧은 꼬리
COCKER_TAIL = 1.
if not CAT and LOOK in ("", "cocker"):
    for _s, _n in ((1, "earL"), (-1, "earR")):
        REST[IDX[_n]] = (_s * .036, .254, .132) if LOOK == "" else (_s * .027, .250, .132)
        TIPS[_n] = (_s * .054, .208, .134) if LOOK == "" else (_s * .034, .190, .132)
    if LOOK == "cocker" and COCKER_TAIL:
        for _n, _v in (("tail1", (0, .180, -.138)), ("tail2", (0, .182, -.166)), ("tail3", (0, .178, -.194)), ("tail4", (0, .172, -.221))): REST[IDX[_n]] = _v
        TIPS["tail4"] = (0, .165, -.247)
# 0.14.28 덧뼈 (EXTRA): 동작(움직임 파일)이 돌리는 24 뼈는 그대로 두고, 몸 그물만 더 잘게 따라 굽게 하는 뼈 — 앱 DogRig.fk 와 같은 식.
# 'mid': 두 뼈(a·b) 사이 t 자리의 뼈 — 두 뼈의 돌림·자리를 섞어 등뼈가 여러 마디로 부드럽게 굽음 (24 뼈의 자리는 바뀌지 않음)
# 'ear': 귀 마디 — 부모 마디에 귀 뼈(src)의 돌림을 amp 만큼 더 얹고(끝으로 갈수록 더 휨), grav 만큼 쉬는 자세의 늘어진 쪽으로 되돌림(고개를 돌려도 귀는 늘어져 흔들림)
EXTRA = []
if not CAT and LOOK == "dachshund":
    # 닥스훈트 (0.14.18, 미니어처 블랙 앤 탄): 말티즈와 같은 뼈 이름·차례(앱 코드·동작 이름 그대로), 자리만 다름.
    # 어깨 높이 약 15cm, 가슴 앞~엉덩이 뒤 약 27cm (어깨 높이의 1.8배 — 품종 기준 1.7~1.8), 땅에서 가슴 밑까지 어깨 높이의 1/3 남짓.
    # 짧은 다리(앞다리 팔꿈치 6cm·발목 살짝 바깥으로), 수평 등, 깊은 가슴, 길고 곧은 머리(이마 턱 얕음, 목을 세워 등보다 높이 듦), 머리 옆에서 늘어진 귀, 등줄을 잇는 긴 꼬리.
    # 코 z .216 · 엉덩이 뒤 −.148 — PetBody 개 값(코 .222, 엉덩이 .157) 안에 들어가 앱의 몸 치수가 그대로 맞음
    for _n, _v in (("root", (0, .112, -.105)), ("spine", (0, .116, -.020)), ("chest", (0, .116, .058)), ("neck", (0, .1509, .1036)),
                   ("head", (0, .204, .136)), ("jaw", (0, .189, .154)), ("earL", (.027, .218, .132)), ("earR", (-.027, .218, .132)),
                   ("tail1", (0, .128, -.148)), ("tail2", (0, .124, -.180)), ("tail3", (0, .116, -.208)), ("tail4", (0, .106, -.232)),
                   ("FL0", (.032, .098, .084)), ("FL1", (.035, .062, .074)), ("FL2", (.037, .027, .084)),
                   ("FR0", (-.032, .098, .084)), ("FR1", (-.035, .062, .074)), ("FR2", (-.037, .027, .084)),
                   ("HL0", (.034, .100, -.110)), ("HL1", (.036, .066, -.096)), ("HL2", (.036, .038, -.118)),
                   ("HR0", (-.034, .100, -.110)), ("HR1", (-.036, .066, -.096)), ("HR2", (-.036, .038, -.118))):
        REST[IDX[_n]] = _v
    # 0.14.28 (형선님 12/19 8번 닥스훈트 기준): 실제 크기 몸길이(가슴 앞~엉덩이) 약 0.38m · 어깨 높이 약 0.18m(몸길이 ≈ 어깨 높이 2배, 더 늘이지 않음).
    # 뼈대는 이 크기의 1/1.3 로 빚고 앱이 1.3배로 키움 (DogRig Growth.dachshundSize — 코카처럼, 몸 치수 PetBody 개 값 안에 들어가게: 코 z .214 · 엉덩이 뒤 −.155).
    # 어깨 .140 · 가슴 밑 .047(어깨 높이 1/3) · 가슴 앞 .130 · 엉덩이 뒤 −.155 → 몸길이 .285 (×1.3 = .37m, 어깨 .18m).
    # 짧고 굵은 다리(팔꿈치는 몸에 붙고 앞발은 크고 살짝 바깥으로), 둥근 넓적다리, 곧고 평평한 등, 뒤로 갈수록 살짝 올라붙는 배,
    # 길고 코끝으로 가늘어지는 머리(주둥이 = 머리 길이의 절반, 낮고 완만한 이마 턱), 눈높이 뒤에 붙어 턱선 아래까지 늘어진 넓은 귀,
    # 가늘고 긴 꼬리(몸길이의 약 2/3, 등선보다 살짝 아래로 뻗다 끝이 위로 — 형선님 꼬리 두 줄 중 자세한 둘째 줄을 따름)
    for _n, _v in (("root", (0, .100, -.108)), ("spine", (0, .104, -.022)), ("chest", (0, .104, .058)), ("neck", (0, .140, .098)),
                   ("head", (0, .192, .124)), ("jaw", (0, .178, .144)), ("earL", (.026, .200, .114)), ("earR", (-.026, .200, .114)),
                   ("tail1", (0, .116, -.150)), ("tail2", (0, .108, -.196)), ("tail3", (0, .101, -.242)), ("tail4", (0, .104, -.288)),
                   ("FL0", (.029, .100, .080)), ("FL1", (.031, .060, .070)), ("FL2", (.035, .026, .083)),
                   ("FR0", (-.029, .100, .080)), ("FR1", (-.031, .060, .070)), ("FR2", (-.035, .026, .083)),
                   ("HL0", (.031, .097, -.112)), ("HL1", (.033, .061, -.097)), ("HL2", (.033, .035, -.123)),
                   ("HR0", (-.031, .097, -.112)), ("HR1", (-.033, .061, -.097)), ("HR2", (-.033, .035, -.123))):
        REST[IDX[_n]] = _v
    # 귀 끝: 턱선 아래까지 늘어짐, 꼬리 끝: 위로 휨, 앞발 끝은 살짝 바깥으로
    TIPS = {"head": (0, .179, .214), "jaw": (0, .168, .200), "earL": (.035, .132, .124), "earR": (-.035, .132, .124),
            "tail4": (0, .118, -.318), "FL2": (.042, .007, .099), "FR2": (-.042, .007, .099), "HL2": (.033, .007, -.112), "HR2": (-.033, .007, -.112)}
    PAW_FRONT = np.array([0, -.026, .012])
    PAW_HIND = np.array([0, -.035, .010])
    # 0.14.36 (형선님 12/21 2번 '짧은 다리인데 뒷다리가 저렇게 구부려져 있는 게 맞아?'): 서 있을 때 뒷무릎 112°·비절 119° →
    # 사진(서 있는 닥스훈트 옆모습)은 뒷다리가 거의 곧게 서고 발등뼈가 섬 (무릎·비절 약 140°). 엉덩 관절·발 자리 그대로, 무릎·비절만 옮김
    for _s, _n in ((1, "L"), (-1, "R")):
        REST[IDX["H" + _n + "1"]] = (_s * .033, .0631, -.1049); REST[IDX["H" + _n + "2"]] = (_s * .033, .0343, -.1203)
    PAW_HIND = np.array([0, -.0343, .0073])
    # 덧뼈: 등뼈 7마디 (엉덩이 root · spA · spB · spine · spC · spD · 가슴 chest), 귀 좌우 3마디 (ear · ear2 · ear3)
    def _mid(n, a, b, t):
        ra, rb = REST[IDX[a]], REST[IDX[b]]
        return {"n": n, "k": "mid", "a": IDX[a], "b": IDX[b], "t": t, "r": tuple(ra + (rb - ra) * t), "g": 0}
    EXTRA = [_mid("spA", "root", "spine", 1 / 3), _mid("spB", "root", "spine", 2 / 3),
             _mid("spC", "spine", "chest", 1 / 3), _mid("spD", "spine", "chest", 2 / 3)]
    for _s, _e in ((1, "earL"), (-1, "earR")):
        _p = IDX[_e]
        for _k, (_r, _d, _amp, _gv) in enumerate((((_s * .032, .176, .119), (_s * .002, -.022, .003), .55, .30),
                                                 ((_s * .035, .154, .122), (_s * .000, -.022, .002), .60, .45))):
            EXTRA.append({"n": f"{_e}{_k + 2}", "k": "ear", "p": _p, "src": IDX[_e], "amp": _amp, "grav": _gv, "r": _r, "d": _d, "g": 3})
            _p = NJ + len(EXTRA) - 1
    EYE = (0.0134, .1955, .1500)           # 0.14.42 눈을 모음·앞으로 (형선님 12/23 사진 첨부7 '눈 사이가 너무 멀고 옆에 있음') — z 는 dachshund_build 가 얼굴 겉에 맞춰 다시 셈. 전 x .0159
    EYE_R = .0077                            # 0.14.44 조금 작게 (형선님 12/24 394 — 전 .0084) · 0.14.42 사진처럼 조금 크게 (전 .0078)
    NOSE = (0, .1765, .2125)

if CAT and LOOK == "siamese":
    # 샴 (0.14.16): 페르시안과 같은 뼈 이름·차례 — 앱 코드·동작 이름 그대로, 자리만 다름.
    # 0.14.28 (형선님 12/19 8번 샴 기준): 날씬하고 탄탄한 중간 크기 몸, 배가 살짝 올라붙음, 몸통 길이 ≈ 다리 길이(옆에서 거의 정사각형) —
    # 몸통을 앞뒤로 줄이고(가슴 앞 .090 ~ 엉덩이 뒤 −.122) 다리를 길게(등 높이 약 .21), 뒷다리가 조금 더 길어 엉덩이가 어깨보다 조금 높음.
    # 작은 머리(살짝 쐐기, 주둥이는 짧게 — 머리 길이의 1/4 아래), 크고 밑이 넓은 귀가 양옆으로 살짝 벌어짐, 몸통 길이만 한 가늘고 긴 꼬리.
    # 귀 끝 .28 · 코 z .157 · 엉덩이 뒤 −.122 — PetBody 고양이 값(키 .28, 코 .178, 엉덩이 .146) 안에 들어감
    for _n, _v in (("root", (0, .176, -.084)), ("spine", (0, .178, -.014)), ("chest", (0, .175, .050)), ("neck", (0, .198, .078)),
                   ("head", (0, .226, .098)), ("jaw", (0, .204, .118)), ("earL", (.019, .240, .103)), ("earR", (-.019, .240, .103)),   # 0.14.44 귀 뼈를 귀 밑 줄 가운데로 (siamese_build EAR_IN·EAR_OUT) — 귀를 돌리거나 줄일 때 밑이 머리에서 들뜨지 않게
                   ("tail1", (0, .180, -.126)), ("tail2", (0, .166, -.168)), ("tail3", (0, .143, -.203)), ("tail4", (0, .115, -.231)),
                   ("FL0", (.033, .150, .060)), ("FL1", (.034, .094, .050)), ("FL2", (.034, .036, .060)),
                   ("FR0", (-.033, .150, .060)), ("FR1", (-.034, .094, .050)), ("FR2", (-.034, .036, .060)),
                   ("HL0", (.036, .162, -.086)), ("HL1", (.037, .106, -.056)), ("HL2", (.037, .054, -.098)),
                   ("HR0", (-.036, .162, -.086)), ("HR1", (-.037, .106, -.056)), ("HR2", (-.037, .054, -.098))):
        REST[IDX[_n]] = _v
    # 귀 끝: 크고 밑이 넓은 귀가 머리 양옆으로 살짝 벌어짐, 꼬리 끝: 가늘게 뒤 아래로
    TIPS = {"head": (0, .2125, .1505), "jaw": (0, .2005, .1425), "earL": (.044, .276, .090), "earR": (-.044, .276, .090),
            "tail4": (0, .087, -.254), "FL2": (.034, .008, .072), "FR2": (-.034, .008, .072), "HL2": (.037, .008, -.086), "HR2": (-.037, .008, -.086)}
    PAW_FRONT = np.array([0, -.036, .012])
    PAW_HIND = np.array([0, -.054, .012])
    # 0.14.36 (형선님 12/21 7번 '뒷다리가 서 있을 때 이렇게까지 구부러져 있나'): 서 있을 때 뒷무릎 113°·비절 129° 로 웅크린 듯 굽어
    # 엉덩이가 낮고 커 보였음. 사진(서 있는 샴 옆모습)은 무릎 약 130°·비절 약 145°, 발등뼈가 거의 곧게 섬 →
    # 엉덩 관절·발 닿는 자리는 그대로 두고 무릎·비절 자리만 옮김 (넓적다리:정강이 비 그대로). 몸 그물(siamese_build)도 이 자리를 따름.
    # 검사: tools/pose_audit.py BREED 표 (선 자세 무릎·비절 각)
    for _s, _n in ((1, "L"), (-1, "R")):
        REST[IDX["H" + _n + "1"]] = (_s * .037, .1055, -.0713); REST[IDX["H" + _n + "2"]] = (_s * .037, .0500, -.0980)
    PAW_HIND = np.array([0, -.0500, .0100])
    # ↑ 0.14.43b: 다리를 .8배로 줄이는 변형(BODY_WARP sy)이 위아래만 눌러 무릎·비절이 더 굽었음 (서 있을 때 116°·124°, 사진 122~145·130~155 밖) →
    #   변형 뒤 각이 사진 가운데(무릎 133°·비절 136°)가 되게 옛 자리에서 펴 둠 (발 닿는 자리·넓적다리·정강이 길이 그대로). 비절은 여전히 엉덩 관절 뒤
    # 0.14.43 (형선님 12/23 측면 사진 '뒷다리가 저런 형태여야 높이 뛰어오름'): 비절을 엉덩 관절 뒤로(−.093 → −.101, 발등뼈가 앞으로 비스듬),
    # 발 닿는 자리는 거의 그대로 — 무릎 앞 · 비절 뒤로 접힌 Z 꼴. 꼬리는 1.25배 길게 (사진: 몸통 길이만큼)
    _t1 = np.array(REST[IDX["tail1"]], float)
    for _n in ("tail2", "tail3", "tail4"):
        REST[IDX[_n]] = tuple(_t1 + (np.array(REST[IDX[_n]]) - _t1) * 1.25)
    TIPS["tail4"] = tuple(_t1 + (np.array(TIPS["tail4"]) - _t1) * 1.25)
    EYE = (0.0120, .2290, .1315)            # 0.14.40c 눈을 크게·앞으로 (형선님 12/23 '눈이 훨씬 커야, 눈동자가 가운데') — 납작한 앱 눈의 앞면이 얼굴 겉 1mm 안, 앞에 판 아몬드 구멍(dog_build.eye_carve)으로 홍채가 다 보임. 전
    _EYE0 = (0.0136, .2290, .1290)            # 0.14.36 쐐기 얼굴에 맞춰 조금 작게·안쪽으로 (사진: 눈 바깥 꼬리가 얼굴 폭의 2/3 남짓). 큰 아몬드 눈 (앱이 eyeShape·eyeTilt 로 바깥 꼬리를 귀 쪽으로 올림) — 가운데가 얼굴 면 5mm 안 (눈꺼풀이 얼굴과 평평, 튀어나온 눈 없이)
    EYE_R = .0100                           # 0.14.40c 전 .0088
    NOSE = (0, .2125, .1505)                # 짧은 주둥이 위 작은 코 — 0.14.36 쐐기 얼굴: 6mm 낮게

if CAT and LOOK == "bengal":
    # 벵갈 (0.14.20): 고양이 뼈 이름·차례 그대로(앱 코드·동작 이름 그대로), 자리만 다름. 형선님 사진 6장 + 품종 기준:
    # 길고 탄탄한 몸(허리가 길고 근육질), 엉덩이가 어깨보다 조금 높음, 중간 길이의 굵은 다리와 크고 둥근 발, 몸에 비해 작은 머리
    # (둥근 쐐기 · 도톰한 수염 패드 · 넓은 코), 밑이 넓고 끝이 둥근 중간 크기 귀, 굵고 끝이 둥근 꼬리를 낮게 듦.
    # 귀 끝 .262 · 코 z .177 · 엉덩이 뒤 −.140 — PetBody 고양이 값(키 .28, 코 .178, 엉덩이 .146) 안에 들어감
    for _n, _v in (("root", (0, .170, -.098)), ("spine", (0, .168, -.018)), ("chest", (0, .162, .056)), ("neck", (0, .184, .088)),
                   ("head", (0, .209, .110)), ("jaw", (0, .192, .128)), ("earL", (.0191, .2303, .105)), ("earR", (-.0191, .2303, .105)),   # 0.14.44 귀 뼈를 새 세모 귀 밑 가운데로 (bengal_build EAR_IN·EAR_OUT)
                   ("tail1", (0, .176, -.142)), ("tail2", (0, .163, -.180)), ("tail3", (0, .146, -.214)), ("tail4", (0, .126, -.244)),
                   ("FL0", (.035, .138, .066)), ("FL1", (.037, .088, .054)), ("FL2", (.037, .034, .064)),
                   ("FR0", (-.035, .138, .066)), ("FR1", (-.037, .088, .054)), ("FR2", (-.037, .034, .064)),
                   ("HL0", (.040, .154, -.102)), ("HL1", (.041, .101, -.071)), ("HL2", (.041, .050, -.112)),
                   ("HR0", (-.040, .154, -.102)), ("HR1", (-.041, .101, -.071)), ("HR2", (-.041, .050, -.112))):
        REST[IDX[_n]] = _v
    # 귀 끝: 둥근 끝을 살짝 앞·바깥으로, 꼬리 끝: 굵은 꼬리를 뒤 아래로 (끝이 둥긂)
    TIPS = {"head": (0, .2035, .157), "jaw": (0, .1925, .150), "earL": (.0322, .256, .1055), "earR": (-.0322, .256, .1055),   # 0.14.42 얼굴을 짧게·귀를 곧게
            "tail4": (0, .104, -.270), "FL2": (.037, .008, .076), "FR2": (-.037, .008, .076), "HL2": (.041, .008, -.100), "HR2": (-.041, .008, -.100)}
    PAW_FRONT = np.array([0, -.034, .012])
    PAW_HIND = np.array([0, -.050, .010])
    # 0.14.36 (형선님 12/21 9번): 서 있을 때 뒷무릎 111° → 사진(벵갈 옆모습 여섯 장) 약 126°·비절 약 142° — 엉덩 관절·발 자리 그대로, 무릎·비절만 옮김
    for _s, _n in ((1, "L"), (-1, "R")):
        REST[IDX["H" + _n + "1"]] = (_s * .041, .1001, -.0848); REST[IDX["H" + _n + "2"]] = (_s * .041, .0460, -.1120)
    PAW_HIND = np.array([0, -.0460, .0100])        # 0.14.43b 샴과 같은 까닭으로 변형 뒤 무릎 132°·비절 137° 가 되게 (서 있을 때 115°·126° 였음)        # 0.14.43 비절을 뒤로 (−.109 → −.115, 사진 e867ebf1·샴과 같은 Z 꼴 뒷다리), 발 닿는 자리 그대로
    _t1 = np.array(REST[IDX["tail1"]], float)      # 0.14.43 꼬리 1.4배 (사진: 몸통 길이 가까이)
    for _n in ("tail2", "tail3", "tail4"):
        REST[IDX[_n]] = tuple(_t1 + (np.array(REST[IDX[_n]]) - _t1) * 1.4)
    TIPS["tail4"] = tuple(_t1 + (np.array(TIPS["tail4"]) - _t1) * 1.4)
    EYE = (0.0124, .2172, .1385)            # 0.14.40c 눈을 모음 (형선님 12/23 '얼굴 크기에 비해 너무 바깥') — 눈 가운데 z 는 bengal_build 가 얼굴 겉에 맞춰 다시 셈. 전 x .0158            # 0.14.28: 얼굴이 좁아진 만큼 안쪽, 면에서 5mm 안 — 눈꺼풀이 얼굴과 평평 (둥근 테·튀어나온 눈 없이)
    EYE_R = .0092                            # 0.14.24 얼굴이 짧아져 알을 조금 작게. 사진: 크지만 샴보다 둥글고 얼굴에 박힌 눈 — 고글·아이라인이 둘러 크게 보이므로 알은 조금 작게
    NOSE = (0, .2040, .1590)                # 0.14.42 3.5mm 위로 (얼굴을 짧게, 형선님 12/23). 넓은 코 (수염 패드 위) — 0.14.24 얼굴을 짧게 (bengal_build.py fz: 머리 가운데 앞을 .76배)


def qmul(a, b):
    w1, x1, y1, z1 = a; w2, x2, y2, z2 = b
    return np.array([w1*w2 - x1*x2 - y1*y2 - z1*z2, w1*x2 + x1*w2 + y1*z2 - z1*y2,
                     w1*y2 - x1*z2 + y1*w2 + z1*x2, w1*z2 + x1*y2 - y1*x2 + z1*w2])


def qaxis(ax, a):
    s = np.sin(a / 2)
    return np.array([np.cos(a / 2), ax[0]*s, ax[1]*s, ax[2]*s])


def qeuler(x, y, z):
    """Y(좌우) → X(끄덕) → Z(갸웃) 순서: q = qy * qx * qz"""
    return qmul(qmul(qaxis((0, 1, 0), y), qaxis((1, 0, 0), x)), qaxis((0, 0, 1), z))


def qmat(q):
    w, x, y, z = q
    return np.array([[1 - 2*(y*y + z*z), 2*(x*y - z*w), 2*(x*z + y*w)],
                     [2*(x*y + z*w), 1 - 2*(x*x + z*z), 2*(y*z - x*w)],
                     [2*(x*z - y*w), 2*(y*z + x*w), 1 - 2*(x*x + y*y)]])


def qnorm(q):
    return q / np.linalg.norm(q)


def qslerp(a, b, t):
    d = float(np.dot(a, b))
    if d < 0: b = -b; d = -d
    if d > 0.9995: return qnorm(a + (b - a) * t)
    th = np.arccos(d)
    return (np.sin((1 - t) * th) * a + np.sin(t * th) * b) / np.sin(th)


QI = np.array([1.0, 0, 0, 0])


def growth_dog(age_days):
    """나이(개 나이, 날) → 크기·비율. 반환 dict: g(전체), 묶음별 (가로, 세로, 앞뒤) 배율은 scale[묶음]
    말티즈: 태어날 때 약 110g·몸 10cm, 8주 0.7kg, 6달 2.4kg, 1살 3kg(다 자람). 강아지는 머리가 크고 주둥이·다리가 짧고 배가 통통"""
    a = max(0.0, age_days)
    def curve(pts):
        xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
        return float(np.interp(a, xs, ys))
    g = curve([(0, .30), (14, .36), (28, .42), (56, .52), (90, .64), (180, .86), (300, .97), (365, 1.0)])
    head = curve([(0, 1.42), (28, 1.36), (56, 1.28), (120, 1.17), (240, 1.06), (365, 1.0)])
    muz = curve([(0, .52), (28, .62), (56, .74), (120, .88), (240, .97), (365, 1.0)])
    if os.environ.get("AF_LOOK") == "cocker":      # 0.13.65: 코카 강아지 머리 (DogRig.swift cocker 와 같음)
        head = curve([(0, 1.30), (28, 1.25), (56, 1.18), (120, 1.10), (240, 1.04), (365, 1.0)])
        muz = curve([(0, .58), (28, .66), (56, .76), (120, .88), (240, .96), (365, 1.0)])
    ear = curve([(0, .42), (14, .5), (56, .78), (180, .95), (365, 1.0)])
    tail = curve([(0, .55), (56, .8), (180, .95), (365, 1.0)])
    # 0.14.43 나이별 몸 비율 (DogRig.swift Growth 와 같음 — 근거·설명은 그쪽)
    trunk = curve([(0, .82), (28, .85), (56, .89), (120, .95), (240, .99), (365, 1.0)])
    leg = curve([(0, .50), (21, .58), (56, .76), (120, .92), (180, .99), (240, 1.01), (300, 1.0), (365, 1.0)])
    girth = curve([(0, 1.12), (28, 1.16), (56, 1.12), (120, 1.0), (180, .93), (270, .96), (365, 1.0), (2900, 1.03), (3650, .97), (4745, .93)])
    girthY = curve([(0, 1.12), (28, 1.16), (56, 1.12), (120, 1.0), (180, .93), (270, .96), (365, 1.0), (2900, 1.03), (3650, .96), (4745, .91)])
    legw = curve([(0, 1.25), (56, 1.15), (120, 1.02), (180, .95), (270, .98), (365, 1.0), (3650, .98), (4745, .93)])
    sc = {0: (girth, girthY, trunk), 1: (head, head, head), 2: (head * .96, head * .96, head * muz),
          3: (ear * head, ear * head, ear * head), 4: (tail, tail, tail), 5: (legw, leg, legw)}
    return {"g": g, "scale": sc}


def growth_cat(age_days):
    """나이(고양이 나이, 날) → 크기·비율. 페르시안: 태어날 때 약 100g·몸 10cm, 8주 1kg, 4달 2kg, 6달 2.8kg, 1살 3.6kg, 2살 4.2kg(다 자람 — 페르시안은 늦게 자람).
    아기 고양이는 머리·눈이 크고 주둥이·다리·꼬리가 짧고 배가 통통"""
    a = max(0.0, age_days)
    def curve(pts):
        return float(np.interp(a, [p[0] for p in pts], [p[1] for p in pts]))
    g = curve([(0, .29), (14, .36), (28, .45), (56, .60), (90, .70), (120, .78), (180, .87), (365, .95), (548, .985), (730, 1.0)])
    head = curve([(0, 1.45), (28, 1.38), (56, 1.30), (120, 1.18), (240, 1.08), (365, 1.03), (548, 1.0)])
    muz = curve([(0, .70), (56, .85), (180, .95), (365, 1.0)])
    ear = curve([(0, .55), (14, .70), (56, .95), (180, 1.0)])
    tail = curve([(0, .50), (56, .75), (180, .92), (365, 1.0)])
    trunk = curve([(0, .82), (28, .85), (56, .89), (120, .95), (240, .99), (365, 1.0)])
    leg = curve([(0, .50), (21, .58), (56, .78), (120, .93), (180, .99), (240, 1.01), (365, 1.0)])
    girth = curve([(0, 1.12), (28, 1.15), (56, 1.10), (120, 1.0), (180, .94), (300, .97), (365, 1.0), (2920, 1.04), (4015, .98), (5110, .93)])
    girthY = curve([(0, 1.12), (28, 1.15), (56, 1.10), (120, 1.0), (180, .94), (300, .97), (365, 1.0), (2920, 1.04), (4015, .97), (5110, .90)])
    legw = curve([(0, 1.25), (56, 1.15), (120, 1.02), (180, .95), (300, .98), (365, 1.0), (4015, .98), (5110, .93)])
    sc = {0: (girth, girthY, trunk), 1: (head, head, head), 2: (head * .96, head * .96, head * muz),
          3: (ear * head, ear * head, ear * head), 4: (tail, tail, tail), 5: (legw, leg, legw)}
    return {"g": g, "scale": sc}


# 0.14.33 아기 얼굴 길이·귀 크기 (Sim.swift BabyShape 와 같음): 얼굴 길이/머리 폭, 귀 높이/머리 폭 — 얼굴이 길거나 귀가 큰 품종도 아기 땐 기준 품종(말티즈·페르시안) 비율에서 시작
BABY_ADULT = {"dog": (.9327, .4350), "cocker": (1.1042, .2912), "dachshund": (1.2188, 0.4760),        # 0.14.42 Sim.swift BabyShape 와 같게 (0.14.41 에 한쪽만 고쳐 어긋났었음)
              "cat": (0.7186, 0.3534), "siamese": (1.2842, 0.6908), "bengal": (1.2842, 0.6908)}  # 0.14.44 다시 잼 (귀가 밑에서부터 귀 뼈를 따라 귀 높이·머리 폭 재는 값이 바뀜)
# 0.14.44 갓난 아기 목표 비율 (얼굴 길이/머리 폭, 귀 높이/머리 폭) — 귀 무게를 고치며 잰 값이 바뀌어도 아기 모습은 394 와 같게
# (전엔 기준 품종 값을 그대로 썼음: 갓난 머리 앞뒤 배율 = 기준 lw / 품종 lw, 귀 = 기준 ear / 품종 ear — 그 배율을 그대로 남김)
BABY_BORN = {"dachshund": (0.5242, 0.3598), "siamese": (.8062, .3754), "bengal": (.9078, .5957)}


def baby_shape(gr, look, cat, head0):
    ref = "cat" if cat else "dog"
    if look not in BABY_ADULT or look == ref or look == "cocker":
        return gr
    b, r = BABY_ADULT[look], BABY_BORN.get(look, BABY_ADULT[ref])
    sc = dict(gr["scale"]); h = sc[1][0]; e = sc[3][0] / h
    beta = min(1., max(0., (h - 1) / (head0 - 1)))
    hz = h * (r[0] + (b[0] - r[0]) * (1 - beta)) / b[0]
    ear = h * (r[1] * e + (b[1] - r[1]) * (1 - beta)) / b[1]
    sc[1] = (sc[1][0], sc[1][1], hz); sc[2] = (sc[2][0], sc[2][1], sc[2][2] * hz / h); sc[3] = (ear, ear, ear)
    return {"g": gr["g"], "scale": sc}


def growth(age_days):
    gr = (growth_cat if CAT else growth_dog)(age_days)
    gr = baby_shape(gr, LOOK, CAT, (growth_cat if CAT else growth_dog)(0)["scale"][1][0])
    sc = dict(gr["scale"]); sc[2] = sc[1]          # 0.14.37 턱 = 머리 배율 (DogRig.swift Growth.at — 입을 갈라 아래 주둥이가 턱 조각)
    return {"g": gr["g"], "scale": sc}


def fk(rot, root_pos=(0, 0, 0), age=None, rest=None):
    """rot: 관절마다 사원수(NJ,4) → 세계 행렬 (NJ, 3x4: R|t), 성견 크기 또는 나이 비율.
    성장: 뼈마다 배율 S(가로·세로·앞뒤)를 쉬는 자세 축으로 곱함 — 자식 관절까지의 거리는 부모 뼈 배율을 따름"""
    R = np.zeros((NJ, 3, 3)); T = np.zeros((NJ, 3)); S = np.ones((NJ, 3))
    gr = growth(age) if age is not None else None
    rs = REST if rest is None else rest
    for i in range(NJ):
        if gr is not None: S[i] = gr["scale"][GROUP[i]]
        p = PARENT[i]
        m = qmat(rot[i])
        if p < 0:
            R[i] = m
            T[i] = rs[i] + np.asarray(root_pos)
            if gr is not None:                      # 뿌리 높이 = 엉덩이 관절까지(몸통 비율) + 다리 길이(다리 비율)
                hip = REST[IDX["HL0"]][1]
                ly = gr["scale"][5][1]
                T[i] = np.array([0, (rs[i][1] - hip) * S[i][1] + hip * ly, rs[i][2]]) + np.asarray(root_pos) * np.array([1, ly, 1])
        else:
            R[i] = R[p] @ m
            T[i] = T[p] + R[p] @ ((rs[i] - rs[p]) * S[p])
    return R, T, S


def q_from_to(a, b):
    a = a / (np.linalg.norm(a) + 1e-12); b = b / (np.linalg.norm(b) + 1e-12)
    c = np.cross(a, b); d = float(np.dot(a, b))
    if d < -0.9999:
        ax = np.cross(a, (1, 0, 0)) if abs(a[0]) < .9 else np.cross(a, (0, 1, 0))
        return qaxis(ax / np.linalg.norm(ax), np.pi)
    return qnorm(np.array([1 + d, c[0], c[1], c[2]]))


def extras(rot, R, T, S):
    """덧뼈 (EXTRA) 를 R·T·S 뒤에 붙임 — 앱 DogRig.swift fk 의 덧뼈 셈과 같음"""
    if not EXTRA:
        return R, T, S
    n = NJ + len(EXTRA)
    R2 = np.zeros((n, 3, 3)); T2 = np.zeros((n, 3)); S2 = np.ones((n, 3))
    R2[:NJ] = R; T2[:NJ] = T; S2[:NJ] = S
    RA = rest_all()
    for k, e in enumerate(EXTRA):
        i = NJ + k; r = np.asarray(e["r"], float)
        if e["k"] == "mid":
            a, b, t = e["a"], e["b"], e["t"]
            R2[i] = qmat(qslerp(mat_q(R2[a]), mat_q(R2[b]), t))
            pa = T2[a] + R2[a] @ ((r - RA[a]) * S2[a]); pb = T2[b] + R2[b] @ ((r - RA[b]) * S2[b])
            T2[i] = pa + (pb - pa) * t; S2[i] = S2[a] + (S2[b] - S2[a]) * t
        elif e["k"] == "toe":                     # 0.14.49 발가락 (tools/toes.py)
            import toes
            p = e["p"]
            T2[i] = T2[p] + R2[p] @ ((r - RA[p]) * S2[p]); S2[i] = S2[p]
            R2[i] = R2[p] @ qmat(rx(toes.bend(R2[p], T2[i][1] - e["sd"] * S2[p][1])))
        else:
            p = e["p"]
            R0 = R2[p] @ qmat(qslerp(QI, np.asarray(rot[e["src"]], float), e["amp"]))
            d = np.asarray(e["d"], float)
            qg = qslerp(QI, q_from_to(R0 @ d, d), e["grav"])
            R2[i] = qmat(qg) @ R0
            T2[i] = T2[p] + R2[p] @ ((r - RA[p]) * S2[p]); S2[i] = S2[p]
    return R2, T2, S2


def rest_all():
    return REST if not EXTRA else np.concatenate([REST, np.array([e["r"] for e in EXTRA], float)])


def skin_mats(R, T, S):
    """꼭짓점 = M·(쉬는 자리) : M = [R·diag(S) | T − R·diag(S)·rest]"""
    RA = rest_all()[:len(R)]
    A = R * S[:, None, :]
    b = T - np.einsum('nij,nj->ni', A, RA)
    return A, b


# ---------- 다리 풀기 (발 닿는 점 → 관절 돌림) ----------
def _ang(v):
    return np.arctan2(v[2], -v[1])


def rx(a): return qaxis((1, 0, 0), a)
def ry(a): return qaxis((0, 1, 0), a)
def rz(a): return qaxis((0, 0, 1), a)


def leg_ik(leg, Rp, Pp_joint, target, foot_pitch, foot_yaw=0.):
    """leg: 'FL' 등. Rp: 부모(가슴·골반) 세계 돌림, Pp_joint: 어깨·엉덩 관절 세계 자리, target: 손목·비절 세계 자리,
    foot_pitch: 발(손목 아래·비절 아래)의 세계 기울기, foot_yaw: 발이 바라보는 쪽(세계, 0.14.33). 반환: 관절 셋의 사원수"""
    i0 = IDX[leg + "0"]
    u = REST[i0 + 1] - REST[i0]; l = REST[i0 + 2] - REST[i0 + 1]
    a = np.linalg.norm(u); b = np.linalg.norm(l)
    t = Rp.T @ (np.asarray(target) - Pp_joint)
    d = float(np.clip(np.linalg.norm(t), abs(a - b) + .004, a + b - .0005))
    t = t / (np.linalg.norm(t) + 1e-9) * d
    phi0 = _ang(l) - _ang(u)
    phi = np.arccos(np.clip((d*d - a*a - b*b) / (2*a*b), -1, 1)) * (1 if phi0 > 0 else -1)
    delta = -(phi - phi0)
    q1 = rx(delta)
    w1 = u + qmat(q1) @ l
    # 0.10.14: 엉덩·어깨 돌림을 '앞뒤 rx · 옆 rz' 로 나눠 풀던 것(sin β = −t.x / w1.y)은 다리를 많이 접어 w1.y 가 0 에 가까워지면
    # 옆으로 벌리는 각이 ±72° 사이를 한 장 만에 뒤집혀, 제자리 돌기·몸 돌리기·뛰기에서 다리가 가운데를 축으로 휙휙 돌았음.
    # → 다리(w1)를 발 닿을 곳(t) 쪽으로 돌리되, 무릎 경첩 축(x)은 t 에 수직이면서 몸의 좌우축에 가장 가깝게 — 다리를 거의
    #   옆으로 뻗지 않는 한 늘 이어지는 하나의 답
    X = np.array([1., 0., 0.])
    a1 = w1 / np.linalg.norm(w1); a3 = np.cross(X, a1)
    tn = t / np.linalg.norm(t)
    h = X - np.dot(X, tn) * tn; h /= np.linalg.norm(h)
    b3 = np.cross(h, tn)
    A_ = np.stack([X, a1, a3], 1); B_ = np.stack([h, tn, b3], 1)
    q0 = mat_q(B_ @ A_.T)
    Rl = Rp @ qmat(q0) @ qmat(q1)
    # 발: 세계 기울기 foot_pitch (개가 보는 쪽 기준) → 아랫다리 기준으로.
    # 0.14.33 (형선님 12/21 2번 '크게 돌 때 뒷발목이 갑자기 엄청 가늘어짐'): 발이 바라보는 쪽(foot_yaw)도 넣음. 전엔 발을 늘 동작 처음 방향(세계 0°)으로
    # 두어, 몸이 돌아서는 동작(turn_l 90° · turn_back 180°)에서 몸·정강이는 돌고 발만 처음 쪽을 봐 발목이 90~180° 비틀렸고, 그 자리 살이 한 점으로
    # 꼬여(점 무게 섞기의 비틀림) 발목 둘레가 4~5% 까지 줄었음 (앱과 같은 셈으로 잰 값 — tools 측정, 코카 turn_back 50장)
    want = qmat(ry(foot_yaw)) @ qmat(rx(foot_pitch))
    m = Rl.T @ want
    q2 = mat_q(m)
    return q0, q1, q2


def mat_q(m):
    tr = m[0, 0] + m[1, 1] + m[2, 2]
    if tr > 0:
        s = np.sqrt(tr + 1) * 2
        q = np.array([s / 4, (m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s])
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = np.sqrt(1 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        q = np.array([(m[2, 1] - m[1, 2]) / s, s / 4, (m[0, 1] + m[1, 0]) / s, (m[0, 2] + m[2, 0]) / s])
    elif m[1, 1] > m[2, 2]:
        s = np.sqrt(1 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        q = np.array([(m[0, 2] - m[2, 0]) / s, (m[0, 1] + m[1, 0]) / s, s / 4, (m[1, 2] + m[2, 1]) / s])
    else:
        s = np.sqrt(1 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        q = np.array([(m[1, 0] - m[0, 1]) / s, (m[0, 2] + m[2, 0]) / s, (m[1, 2] + m[2, 1]) / s, s / 4])
    return qnorm(q)


STANCE = {"FL": np.array([.040, 0, .078]), "FR": np.array([-.040, 0, .078]), "HL": np.array([.042, 0, -.110]), "HR": np.array([-.042, 0, -.110])}
if CAT:
    STANCE = {"FL": np.array([.040, 0, .079]), "FR": np.array([-.040, 0, .079]), "HL": np.array([.043, 0, -.100]), "HR": np.array([-.043, 0, -.100])}
    if LOOK == "siamese":   # 샴: 다리가 몸 가까이 (가는 몸). 0.14.28: 몸통이 짧아져 앞뒤 발 사이도 짧게 (발목 뼈 + 발바닥 자리)
        STANCE = {"FL": np.array([.034, 0, .072]), "FR": np.array([-.034, 0, .072]), "HL": np.array([.037, 0, -.086]), "HR": np.array([-.037, 0, -.086])}
    if LOOK == "bengal":    # 벵갈 (0.14.20): 몸 가까이 곧게, 뒷발은 엉덩이 밑
        STANCE = {"FL": np.array([.037, 0, .076]), "FR": np.array([-.037, 0, .076]), "HL": np.array([.041, 0, -.100]), "HR": np.array([-.041, 0, -.100])}
elif LOOK == "dachshund":   # 닥스훈트 (0.14.28): 짧은 다리, 앞발은 가슴 앞 끝 아래·살짝 바깥 (발목 뼈 + 발바닥 자리)
    STANCE = {"FL": np.array([.035, 0, .095]), "FR": np.array([-.035, 0, .095]), "HL": np.array([.033, 0, -.113]), "HR": np.array([-.033, 0, -.113])}


# ---------------- 0.14.43 몸 비율 고치기 (형선님 12/23 '측면 사진과 1:1, 뉴 3종은 비율·길이·크기가 어색') ----------------
# 몸 모양·뼈대 값을 하나하나 옮겨 적지 않고, 다 만든 몸(그물·뼈·눈·코·입·발 자리)을 한 번에 펴고 줄이는 매끈한 변형.
#   앞뒤: 엉덩이(zh)와 어깨(zs) 사이 몸통만 k 배로 늘림 (그 앞 머리·앞다리는 앞으로, 뒤 엉덩이·뒷다리·꼬리는 뒤로 그대로 옮겨짐) — 몸 가운데(z 0)는 제자리
#   위아래: 다리 구간(y0 ~ y1)만 sy 배로 줄임 (그 위 몸통·머리는 그만큼 아래로, 발바닥은 그대로)
# 경계는 1cm 에 걸쳐 매끈하게 (꺾임 없이). 만들기 도구는 옛 자리(REST0 …)로 몸을 빚고 마지막에 warp_p 로 옮겨 적음, 동작·앱은 옮긴 자리를 씀.
# 종마다 값만 다름 (새 종도 같은 식) — BODY_WARP[LOOK]
BODY_WARP = {}


def _wtab(lo, hi, a, b, ramp=.010):
    xs = np.linspace(lo, hi, 4001)
    w = (np.clip((xs - (a - ramp)) / (2 * ramp), 0, 1) ** 2 * (3 - 2 * np.clip((xs - (a - ramp)) / (2 * ramp), 0, 1))) * \
        (1 - np.clip((xs - (b - ramp)) / (2 * ramp), 0, 1) ** 2 * (3 - 2 * np.clip((xs - (b - ramp)) / (2 * ramp), 0, 1)))
    return xs, w


def _wmap(look):
    """(z 표, z' 표, y 표, y' 표) — 표 밖은 끝 기울기 1 로 이음"""
    c = BODY_WARP[look]
    zs_, wz = _wtab(-.6, .6, c["zh"], c["zs"])
    k = c.get("k", 1.)
    dz = 1 + (k - 1) * wz
    Fz = np.concatenate([[0], np.cumsum((dz[1:] + dz[:-1]) / 2 * np.diff(zs_))])
    Fz -= np.interp(0, zs_, Fz)
    ys_, wy = _wtab(-.3, .6, c["y0"], c["y1"])
    sy = c.get("sy", 1.)
    dy = 1 + (sy - 1) * wy
    Gy = np.concatenate([[0], np.cumsum((dy[1:] + dy[:-1]) / 2 * np.diff(ys_))])
    Gy += -.3 - Gy[0]
    return zs_, Fz, dz, ys_, Gy, dy


def _sst(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def warp_p(P, look=None, rigid_head=False):
    """rigid_head: 귀처럼 머리에 붙은 따로 만든 조각 — 고개 들기를 머리와 똑같이 (목 쪽 늘어남 없이)"""
    look = LOOK if look is None else look
    P = np.array(P, float)
    if look not in BODY_WARP: return P
    c = BODY_WARP[look]
    zs_, Fz, dz, ys_, Gy, dy = _wmap(look)
    sh = P.shape; Q = P.reshape(-1, 3).copy()
    if "head" in c:
        # 고개 들기: 목 앞(머리) 쪽을 통째로 위·앞으로 옮김 — 목에서 매끈하게 늘어남 (가슴·앞다리는 그대로).
        # 머리 크기(hs): 머리 뼈 자리를 가운데로 머리만 줄이거나 키움 (몸에 견준 머리 크기 — 사진 비율)
        hy, hz, z0, z1, y0, y1 = c["head"]
        hc = np.array(REST0[IDX["head"]], float)
        # 머리 쪽: 목·머리 이음 자리(머리 뼈에서 아래 2.1cm·뒤 2.3cm)를 지나 앞·위를 보는 면의 앞 (귀·턱 포함, 목 아래·가슴은 빠짐)
        u = np.array([0, .447, .894]); p0 = hc + np.array([0, -.021, -.023])
        wh = np.ones(len(Q)) if rigid_head else _sst((Q - p0) @ u, -.004, .010)
        # 옮길 몫: 면 앞(머리)은 통째로, 그 뒤 목은 z·y 구간으로 매끈하게 (hplane: 머리 면만 — 귀가 늘어나지 않게)
        w = wh * _sst(Q[:, 2], z0, z1) if c.get("hplane") else _sst(Q[:, 2], z0, z1) * _sst(Q[:, 1], y0, y1)
        if c.get("hplane") or rigid_head: w = np.maximum(w, wh * .999)
        hs = c.get("hs", 1.)
        if hs != 1.:
            Q = hc + (Q - hc) * (1 + (hs - 1) * wh[:, None])
        Q[:, 1] += hy * w; Q[:, 2] += hz * w
    Q2 = Q.copy()
    Q2[:, 2] = np.interp(Q[:, 2], zs_, Fz); Q2[:, 1] = np.interp(Q[:, 1], ys_, Gy)
    return Q2.reshape(sh)


def warp_dir(D, P, normal, look=None, rigid_head=False):
    """법선(normal: 역전치)·결 방향을 변형의 야코비(수치)로 옮김 — 결은 길이를 지킴"""
    look = LOOK if look is None else look
    D = np.asarray(D, float).reshape(-1, 3)
    if look not in BODY_WARP: return D
    P = np.asarray(P, float).reshape(-1, 3); h = 1e-4
    J = np.stack([(warp_p(P + np.eye(3)[k] * h, look, rigid_head) - warp_p(P - np.eye(3)[k] * h, look, rigid_head)) / (2 * h) for k in range(3)], 2)   # J[:, i, k] = d out_i / d in_k
    if normal:
        out = np.einsum('nki,nk->ni', np.linalg.inv(J), D)          # J^{-T} n
        return out / (np.linalg.norm(out, axis=1, keepdims=True) + 1e-12)
    out = np.einsum('nik,nk->ni', J, D)
    return out / (np.linalg.norm(out, axis=1, keepdims=True) + 1e-12) * np.linalg.norm(D, axis=1, keepdims=True)


REST0, TIPS0 = REST.copy(), dict(TIPS)
EYE0, NOSE0, PAW_FRONT0, PAW_HIND0, STANCE0 = tuple(EYE), tuple(NOSE), PAW_FRONT.copy(), PAW_HIND.copy(), {k: v.copy() for k, v in STANCE.items()}
EXTRA0 = [dict(e) for e in EXTRA]


def apply_warp():
    """뼈·발·눈·코·덧뼈 자리를 BODY_WARP 로 옮김 (모듈을 읽을 때 한 번). 옛 자리는 REST0 … 에 남음"""
    global REST, TIPS, EYE, NOSE, PAW_FRONT, PAW_HIND, STANCE
    if LOOK not in BODY_WARP: return
    REST[:] = warp_p(REST0)
    TIPS.clear(); TIPS.update({k: tuple(warp_p(np.array(v))) for k, v in TIPS0.items()})
    EYE = tuple(warp_p(np.array(EYE0))); NOSE = tuple(warp_p(np.array(NOSE0)))
    for nm in ("FL2", "HL2"):
        pass
    fj, hj = REST0[IDX["FL2"]], REST0[IDX["HL2"]]
    PAW_FRONT = warp_p(fj + PAW_FRONT0) - warp_p(fj); PAW_HIND = warp_p(hj + PAW_HIND0) - warp_p(hj)
    STANCE = {k: warp_p(v) for k, v in STANCE0.items()}
    for e, e0 in zip(EXTRA, EXTRA0):
        if e0.get("k") == "mid":
            ra, rb = REST[e0["a"]], REST[e0["b"]]
            e["r"] = tuple(ra + (rb - ra) * e0["t"])          # 앱이 두 뼈 사이 t 자리로 셈 — 옮긴 두 뼈에서 다시
        elif "r" in e0: e["r"] = tuple(warp_p(np.array(e0["r"])))


def warp_meta(meta):
    """몸 파일 meta 의 자리 값들을 옮김 (뼈·끝·눈·코·입·발·덧뼈·수염 — 크기 값은 그대로)"""
    if LOOK not in BODY_WARP: return meta
    for k in ("eye", "nose", "mouth", "tongue", "mouthLow"):
        if k in meta: meta[k] = [float(x) for x in warp_p(np.array(meta[k]))]
    if "whiskers" in meta: meta["whiskers"]["pad"] = [round(float(x), 5) for x in warp_p(np.array(meta["whiskers"]["pad"]))]
    meta["joints"] = [dict(j, r=[float(x) for x in REST[i]]) for i, j in enumerate(meta["joints"])]
    meta["tips"] = {k: [float(x) for x in v] for k, v in TIPS.items()}
    meta["pawFront"] = [float(x) for x in PAW_FRONT]; meta["pawHind"] = [float(x) for x in PAW_HIND]
    meta["hipY"] = float(REST[IDX["HL0"]][1])
    if "extra" in meta:
        meta["extra"] = [{kk: (list(map(float, vv)) if isinstance(vv, (tuple, list, np.ndarray)) else vv) for kk, vv in e.items()} for e in EXTRA]
    return meta


# 종마다 몸 펴기·다리 줄이기 (0.14.43, 형선님 측면 사진과 1:1 — WORKLOG 0.14.43 표)
BODY_WARP.update({
    # 0.14.96 말티즈·코카 (사진에 겹쳐 잼): 다리를 줄이고 몸통을 조금 길게. 코카는 고개를 앞·위로 내밀어 목이 보이게
    "": dict(zh=-.085, zs=.050, k=1.05, y0=.024, y1=.112, sy=.80, head=(.033, .007, .080, .125, 0, 0), hplane=True),
    "cocker": dict(zh=-.085, zs=.050, k=1.08, y0=.024, y1=.112, sy=.84, head=(.008, .014, .085, .125, 0, 0), hplane=True),
    # 샴 (사진 70148fac): 몸길이/엉덩이 높이 1.47 · 배 밑 높이/엉덩이 높이 .47 — 0.14.42 는 1.02 · .63 (몸이 짧고 다리가 김 — 옆에서 네모)
    "siamese": dict(zh=-.052, zs=.042, k=1.40, y0=.025, y1=.130, sy=.80, head=(.016, .006, .060, .105, .168, .200), hs=.90),   # 고개를 1.6cm 들어 목이 보이게 (사진)
    # 벵갈 (사진 e867ebf1): 1.37 · .51 — 0.14.42 는 1.20 · .55
    # 닥스훈트 (사진 87e54ec0): 몸길이/엉덩이 높이 2.4(걷는 중 앞다리를 뻗음) · 머리를 등보다 한참 높이 듦 · 머리 길이/몸길이 .41 —
    # 0.14.42 는 2.04 · 머리가 등 높이로 앞을 봄 · .44. 품종 기준(형선님 12/19, 몸길이 ≈ 어깨 높이 2배)을 넘지 않게 2.2 로 조금만 펴고, 고개를 2.5cm 들고 머리 .95배
    "dachshund": dict(zh=-.085, zs=.065, k=1.13, y0=.018, y1=.080, sy=.93, head=(.008, -.001, .085, .125, 0, 0), hplane=True, hs=.95),   # 0.14.44 고개 들기 2.5 → 0.8cm (형선님 12/24 394 '목이 너무 길어 — 오리도 아니고')
    "bengal": dict(zh=-.060, zs=.040, k=1.22, y0=.025, y1=.120, sy=.88, head=(.015, .004, .070, .108, .160, .192)),   # 고개를 1.5cm 들어 목이 보이게
})
if CAT: BODY_WARP.pop("", None)      # 페르시안 (LOOK 이 빈 이름)
apply_warp()
if not CAT and LOOK == "dachshund":
    # 0.14.98 사진에 맞춘 몸 (dach_shape.py): 옮긴 턱·귀·꼬리 뼈와 눈·코·끝 자리는 몸 파일에서 읽음 (다리·등뼈는 그대로)
    def _photo_fit():
        import json, struct
        global EYE, NOSE, EYE_R
        d = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model', 'dachshund.bin'), 'rb').read(); m = json.loads(d[8:8 + struct.unpack('<I', d[4:8])[0]])
        if not m.get('photoFit'): return
        for j in m['joints']: REST[IDX[j['n']]] = j['r']
        TIPS.update({k: tuple(v) for k, v in m['tips'].items()}); EYE, NOSE, EYE_R = tuple(m['eye']), tuple(m['nose']), m['eyeR']
        for e, q in zip(EXTRA, m['extra']): e['r'] = tuple(q['r'])
    _photo_fit()
