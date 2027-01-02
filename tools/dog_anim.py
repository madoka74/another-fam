#!/usr/bin/env python3
"""말티즈 움직임 만들기 → ios/AnotherFam/Model/dog_anim.bin
자세(몸 높이·기울기, 등·목·머리, 발 닿는 점)를 적으면 다리는 풀어서(IK) 관절 돌림으로 바꾸고, 동작마다 초당 30장으로 구워 담음.
앱은 이 동작들을 나이에 맞게 골라 이어 붙이고(몸 전체 동작 + 머리 동작 겹치기), 그 위에 숨·눈 깜빡임·꼬리 흔들기·귀 출렁임·바라보기·소리 맞춘 입을 얹음.
사용: python3 tools/dog_anim.py [--sheet] [--cat]
--cat: 페르시안 친칠라 → cat_anim.bin (같은 뼈 이름·같은 동작 이름 + 고양이다운 자세·고양이만의 동작, 0.12.0)"""
import os, sys, json, struct, copy
if '--cat' in sys.argv: os.environ["AF_SPECIES"] = "cat"
# --siamese (0.14.16): 샴 — 고양이 뼈대 이름·고양이 동작 그대로, 샴 뼈 자리(dogrig AF_LOOK=siamese) → siamese_anim.bin
if '--siamese' in sys.argv: os.environ["AF_SPECIES"] = "cat"; os.environ["AF_LOOK"] = "siamese"
# --bengal (0.14.20): 벵갈 — 고양이 뼈대 이름·고양이 동작 그대로, 벵갈 뼈 자리(dogrig AF_LOOK=bengal) + 벵갈만의 유연한 걸음 → bengal_anim.bin
BENGAL = '--bengal' in sys.argv
if BENGAL: os.environ["AF_SPECIES"] = "cat"; os.environ["AF_LOOK"] = "bengal"
# --cocker (0.12.6): 코카스패니얼 — 말티즈 뼈대·동작 그대로, 꼬리만 곧은 꼬리에 맞게 (말티즈 꼬리 각은 등 위로 말린 꼬리 기준)
COCKER = '--cocker' in sys.argv
if COCKER: os.environ["AF_LOOK"] = "cocker"     # 0.13.81: 코카 뒷다리 뼈 (dogrig)
# --dachshund (0.14.18): 닥스훈트 — 말티즈 뼈 이름·동작 그대로, 닥스훈트 뼈 자리(dogrig AF_LOOK=dachshund) → dachshund_anim.bin
DACH = '--dachshund' in sys.argv
if DACH: os.environ["AF_LOOK"] = "dachshund"
import numpy as np
from dogrig import *

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'ios', 'AnotherFam', 'Model')
FPS = 30
LEGS = ("FL", "FR", "HL", "HR")
TWIN = LOOK in ("siamese", "bengal")                          # 한 몸인 두 팸
# 몸 높이(dy)는 말티즈 다리 길이(엉덩 관절 높이 .137)로 적었음 — 다리 길이가 다른 종은 그 비율만큼 (고양이 .128 → 0.93)
DYK = REST[IDX["HL0"]][1] / .137
# 0.14.18 발 자리(디딤 앞뒤·드는 높이·걸음 보폭)도 다리 길이 비율만큼 — 닥스훈트만 (말티즈·코카·고양이는 1, 지금 동작 그대로)
LK = 1. if CAT else DYK      # 0.14.96 말티즈·코카도 (다리를 사진만큼 줄임)
# 0.14.43 몸을 앞으로 숙이는 각(pitch > 0)은 어깨 높이 / 엉덩이~가슴 거리 비로 — 몸이 길고 다리가 짧으면 같은 각에도 가슴이 더 많이 내려가
# 앞다리가 받을 수 없을 만큼 접힘 (닥스훈트 몸을 사진대로 늘리자 뛰어내리기 착지에서 손목이 뒤로 젖혀짐). 말티즈(.843)·페르시안(.827)이 기준,
# 그보다 몸이 긴 종은 가슴이 내려가는 깊이가 어깨 높이에 대해 같도록 각을 줄임 (sin 비) — 종마다 값 없이 몸 모양에서
_PREF = .827 if CAT else .843
PK = min(1., (REST[IDX["FL0"]][1] / np.linalg.norm(REST[IDX["chest"]][1:] - REST[IDX["root"]][1:])) / _PREF)
D = dict(dx=0., dy=0., dz=0., pitch=0., yaw=0., roll=0., sp=(0., 0., 0.), ch=(0., 0., 0.), nk=(0., 0., 0.), hd=(0., 0., 0.),
         jaw=0., ear=(0., 0.), tail=(0., 0.), FL=(0., 0., 0., 0.), FR=(0., 0., 0., 0.), HL=(0., 0., 0., 0.), HR=(0., 0., 0., 0.),
         lid=0., tongue=0., wag=.3, sq=0., tailY=0., raw=0.)


def S(base=None, **kw):
    s = copy.deepcopy(base if base is not None else D)
    s.update(kw)
    return s


def lerp(a, b, t):
    if isinstance(a, tuple):
        # 둘 다 직접 꺾는 다리('a')면 각을 이어서 섞음 — 반에서 툭 바뀌면 그 장에 다리가 휙 움직임.
        # 0.13.33: 고양이만 그러던 것을 모든 종에 (말티즈·코카는 옆으로 눕기↔배 보이기·구르기·하이파이브·옆 기지개에서 다리가 한 장 만에 150° 휙 돌았음)
        if a and b and a[0] == 'a' and b[0] == 'a': return ('a',) + tuple(x + (y - x) * t for x, y in zip(a[1:], b[1:]))
        if a and a[0] == 'a' or b and b[0] == 'a': return a if t < .5 else b
        return tuple(x + (y - x) * t for x, y in zip(a, b))
    return a + (b - a) * t


def mix(a, b, t):
    return {k: lerp(a[k], b[k], t) for k in a}


# ---------- 0.14.36 관절이 꺾일 수 있는 쪽 (형선님 12/21: '앞다리가 어떻게 뒤로 접혀 들어가지?') ----------
# 다리를 각으로 바로 적는 자세('a': 어깨, 벌림, 가운데 관절, 끝 관절)는 가운데 관절 값을 '+ = 접음'으로 적어 왔는데,
# rx(+) 는 아래를 보던 뼈를 뒤로 돌림 — 앞다리에선 아래팔이 위팔 뒤로 넘어가는 쪽(팔꿈치가 거꾸로 꺾임)이고 뒷다리에선 무릎을 접는 쪽.
# 그래서 식빵 자세·웅크리기·배 보이기·뒷다리로 서기·조르기·안기·얼굴 씻기에서 앞다리가 뒤로 접혀 가슴·옆구리 속으로 들어갔음 (여섯 종 모두).
# 실제 개·고양이 앞다리는 팔꿈치가 뒤에 있고 아래팔이 앞으로 접힘(손목은 발이 뒤로 접힘), 뒷다리는 무릎이 앞·정강이가 뒤로, 비절은 발등이 앞으로 접힘.
# → 각으로 적은 다리의 관절이 곧게 편 것 너머로 꺾이면, 그 다리의 손목·비절 자리와 발 기울기는 그대로 두고 다리를 풀기(IK)로 다시 풂 —
#   풀기는 늘 쉬는 자세와 같은 쪽으로만 굽힘(leg_ik). 끝 관절(손목·비절)도 꺾일 수 있는 범위 안으로. 자세마다 고칠 것 없이 모든 동작·모든 종에 같은 셈.
# 검사: tools/pose_audit.py '관절 … 꺾일 수 없는 쪽'
def _hinge(qq):
    return float(np.degrees(2 * np.arctan2(qq[1], qq[0])) + 180) % 360 - 180


def _inner(a, b, c):
    u = a - b; w = c - b
    return float(np.degrees(np.arccos(np.clip(u @ w / np.linalg.norm(u) / np.linalg.norm(w), -1, 1))))


REST_IN = {}
for _l in LEGS:
    _p = REST[IDX[_l + "2"]] + (PAW_FRONT if _l[0] == "F" else PAW_HIND)
    REST_IN[_l + "1"] = _inner(REST[IDX[_l + "0"]], REST[IDX[_l + "1"]], REST[IDX[_l + "2"]])
    REST_IN[_l + "2"] = _inner(REST[IDX[_l + "1"]], REST[IDX[_l + "2"]], _p)
# 굽힘 부호 (rx 의 어느 쪽이 굽힘인가): 팔꿈치 −, 손목 +, 무릎 +, 비절 −. 펴는 쪽 한도 = 곧게 편 것 + 5°. 손목은 발을 앞으로 젖히는 것 70° 까지
FLEX = {"F": (-1, 1), "H": (1, -1)}


def anat_fix(q, leg, Rp, pj):
    i0 = IDX[leg + "0"]
    sm, se = FLEX[leg[0]]
    fm = _hinge(q[i0 + 1]) * sm; fe = _hinge(q[i0 + 2]) * se
    lim_m = 180 - REST_IN[leg + "1"] + 5
    lim_e = 70. if leg[0] == "F" else 180 - REST_IN[leg + "2"] + 5
    if -fm <= lim_m and -fe <= lim_e:
        return
    if leg[0] == "F" and -fm > lim_m:
        # 0.14.36 (형선님 12/22 '앉을 때 앞다리가 뒤로 휙 돌아 들어간다 — 그대로'): 앞다리는 손목 자리를 지키며 다시 풀면 안 됨.
        # 각으로 적은 앞다리의 손목 자리 자체가 '팔꿈치를 거꾸로 접은' 그림에서 나온 자리(어깨 뒤 위쪽, 몸통 옆)라, 팔꿈치만 바른 쪽으로 다시 풀면
        # 위팔이 어깨 뒤로 120~150° 젖혀져(팔꿈치가 어깨보다 높이 뒤로) 다리가 몸통 뒤로 돌아 들어갔음 — 식빵 자세와 식빵 → 엎드림 → 앉기 길.
        # 적을 때 뜻은 '가운데 관절 + = 접음' → 팔꿈치는 접는 쪽(아래팔이 앞으로)으로 같은 크기만큼 접음. 어깨·손목 값은 그대로
        q[i0 + 1] = rx(np.radians(abs(_hinge(q[i0 + 1])) * sm))
        e = max(_hinge(q[i0 + 2]) * se, -lim_e)
        q[i0 + 2] = rx(np.radians(e * se))
        return
    R0 = Rp @ qmat(q[i0]); mid = pj + R0 @ (REST[i0 + 1] - REST[i0])
    R1 = R0 @ qmat(q[i0 + 1]); end = mid + R1 @ (REST[i0 + 2] - REST[i0 + 1])
    q0, q1, _ = leg_ik(leg, Rp, pj, end, 0.)
    # 끝 관절: 적은 값이 굽히는 쪽이면 그대로, 펴는 쪽으로 넘으면 한도까지
    e = _hinge(q[i0 + 2]) * se
    e = max(e, -lim_e)
    q[i0], q[i0 + 1], q[i0 + 2] = q0, q1, rx(np.radians(e * se))


def end_clamp(q, leg):
    """0.14.36: 풀기(IK)로 둔 다리도 끝 관절(손목·비절)이 꺾일 수 없는 쪽으로 넘지 않게 — 발 기울기를 적은 대로 맞추느라
    비절이 곧게 편 것 너머로 젖혀지던 것(놀라 물러서기 63°·기어가기·뛰어내리기)"""
    i2 = IDX[leg + "0"] + 2
    se = FLEX[leg[0]][1]
    lim = 70. if leg[0] == "F" else 180 - REST_IN[leg + "2"] + 5
    e = _hinge(q[i2]) * se
    if -e > lim:
        w, x, y, z = q[i2]
        # 경첩(x) 둘레만 한도로 되돌림 — 옆 기울기·비틀림은 그대로
        dq = rx(np.radians((-lim - e) * se))
        q[i2] = qnorm(qmul(q[i2], dq))


# ---------- 0.14.49 바닥에 눕힌 발 (형선님 12/25 400 '샴 앉거나 엎드린 자세인데 앞뒤 발이 다 이상해') ----------
# 엎드림·앉기·기지개처럼 발등을 눕힌 발(기울기 −1 rad 너머)은 발 자리를 '뼈'로 적어, 손목이 바닥 밑 0.6cm·비절이 바닥 위 0.2cm — 아래팔·발 살(반지름 0.8~2cm)이
# 통째로 바닥 밑이라 앱이 바닥에 눌러 납작한 띠가 됐음(여섯 종 모두, 다리가 가늘고 짙은 샴에서 가장 뚜렷). → 손목·비절이 그 종 살 두께만큼 바닥 위에 오게 올리고,
# 발가락 마디(toes.py)가 발바닥 두께 높이에 오게 발 기울기를 셈. 자세마다·종마다 적은 값 없이 몸 그물에서.
import famload
_TOE = {}
for _e in famload.model(LOOK or ('cat' if CAT else 'dog'))["toes"]:
    _leg = _e["n"][3:]
    _h = np.asarray(_e["r"]) - REST[_e["p"]]
    _hw = _e["heel"]                                             # 손목·비절 높이 = 그 자리 살 두께 (털 겹 5% 더)
    _ps = np.linspace(-1.75, -.9, 400)
    _ys = np.array([_hw + (qmat(rx(a)) @ _h)[1] for a in _ps])
    _TOE[_leg] = (_hw, float(_ps[int(np.argmin(np.abs(_ys - _e["lay"])))]))


def lay_foot(leg, v1, v3, paw):
    """발 자리 높이·기울기 (v1, v3) → 살이 바닥 위에 놓이는 (높이, 기울기). 세운 발(−.9 앞)·든 발은 그대로"""
    w = min(1., max(0., (-v3 - .9) / .35)) * min(1., max(0., (.035 - v1) / .015))
    if w <= 0: return v1, v3
    hw, p = _TOE[leg]
    p = v3 + (p - v3) * w
    ankle0 = v1 - (qmat(rx(v3)) @ paw)[1]                        # 전 손목·비절 높이
    ankle = ankle0 + (max(hw, ankle0) - ankle0) * w
    return ankle + (qmat(rx(p)) @ paw)[1], p


def solve(s, pre=0., skip={}):
    """자세 → (뿌리 옮김 3, 관절 사원수 NJ×4, 덤 4). 디딘 발이 땅에 못 닿으면(다리가 다 펴짐) 몸을 그만큼 내림.
    pre: 미리 내려 둘 몸 높이 (clip 이 앞뒤 장과 이어지게 고른 값)"""
    q = np.tile(QI, (NJ, 1))
    q[IDX["root"]] = qeuler(s["pitch"] if s["pitch"] <= 0 else float(np.arcsin(min(1., np.sin(s["pitch"]) * PK))), s["yaw"], s["roll"])
    for n, k in (("spine", "sp"), ("chest", "ch"), ("neck", "nk"), ("head", "hd")):
        q[IDX[n]] = qeuler(*s[k])
    q[IDX["jaw"]] = rx(s["jaw"])
    eo, eb = s["ear"]
    L, C = s["tail"]
    if CAT:
        # 말티즈 자세값을 고양이에: 선 귀는 덜 젖히고(늘어진 귀처럼 크게 돌리면 비행기 귀가 됨),
        # 꼬리는 말티즈(등 위로 말린 꼬리) 기준 각이라 반쯤만 (아래로 내린 꼬리가 바닥을 뚫지 않게).
        # raw=1 은 고양이를 위해 적은 값 그대로 — 둘 사이를 잇는 동작에서 꼬리가 툭 바뀌지 않게 이어서 섞음
        k = 1 - min(1., max(0., s["raw"]))
        eo *= 1 - .65 * k; eb *= 1 - .5 * k; L *= 1 - .55 * k; C *= 1 - .5 * k
    if COCKER or DACH:
        # 말티즈 꼬리는 쉴 때 등 위로 말려 있어 '+' 가 꼬리를 내리는 쪽. 코카의 곧은 꼬리는 쉴 때 수평이라 같은 '+' 가 꼬리를 쳐들게 됨
        # → 반대쪽으로, 작게 (엎드리면 바닥에 살짝 내려놓고, 겁먹으면 다리 사이로 내림)
        L = float(np.clip(-.4 * L, -.7, .4)); C = 0.
    q[IDX["earL"]] = qmul(rz(eo), rx(eb)); q[IDX["earR"]] = qmul(rz(-eo), rx(eb))
    for n, a in (("tail1", L), ("tail2", C * .5), ("tail3", C * .3), ("tail4", C * .2)): q[IDX[n]] = rx(a)
    # 꼬리를 옆으로 (0.10.15): 누워 잘 때 꼬리를 바닥에 몸 옆으로 내려놓게 — 전엔 위아래로만 굽어 자는 동안에도 꼬리가 공중에 서 있었음
    if s["tailY"]:
        kt = (.72, .58, .36, .24) if TWIN else (1, .4, .3, .2)                                # 0.14.98 샴·벵갈: 뿌리에서 한 번에 꺾지 않고 마디마다 나눠 둥글게
        q[IDX["tail1"]] = qmul(ry(s["tailY"] * kt[0]), q[IDX["tail1"]]); q[IDX["tail2"]] = qmul(ry(s["tailY"] * kt[1]), q[IDX["tail2"]])
        if CAT: q[IDX["tail3"]] = qmul(ry(s["tailY"] * kt[2]), q[IDX["tail3"]]); q[IDX["tail4"]] = qmul(ry(s["tailY"] * kt[3]), q[IDX["tail4"]])
    if "tw" in s:                                                # 0.14.87 걸음 따라 꼬리가 마디마다 늦게 출렁임 (위아래, 옆) — 모든 종 같은 각
        for n, (a, b) in zip(("tail1", "tail2", "tail3", "tail4"), s["tw"]): q[IDX[n]] = qmul(qmul(ry(b), rx(a)), q[IDX[n]])
    pos = np.array([s["dx"], s["dy"] * DYK, s["dz"]])
    far = {}; E0 = {}; last = None
    for it in range(24):
        R, T, _ = fk(q, pos)
        for leg in LEGS:
            side = 1 if leg[1] == "L" else -1
            i0 = IDX[leg + "0"]; par = PARENT[i0]
            v = s[leg]
            if v[0] == 'a':
                q[i0] = qmul(rz(side * v[2]), rx(v[1])); q[i0 + 1] = rx(v[3]); q[i0 + 2] = rx(v[4])
                anat_fix(q, leg, R[par], T[par] + R[par] @ (REST[i0] - REST[par]))
            else:
                paw = PAW_FRONT if leg[0] == "F" else PAW_HIND
                v = (v[0], *lay_foot(leg, v[1] * LK, v[3], paw)[:1], v[2], lay_foot(leg, v[1] * LK, v[3], paw)[1])
                c = STANCE[leg] + np.array([side * v[0], v[1], v[2] * LK])
                # 0.14.33: 발이 바라보는 쪽 — 몸이 보는 쪽 (전엔 늘 0° 라 돌아서는 동작에서 발목이 비틀렸음).
                # 디딘 채 몸이 도는 동작(plant_turn)은 디딜 때 쪽과 그 다리가 붙은 어깨·골반이 보는 쪽의 가운데 — 어긋남의 반은 다리 위쪽이 돌고
                # 반은 발바닥이 바닥에서 비틀어 돎(실제 개·고양이처럼). 한 관절(발목)에 몰리지 않게
                fyaw = s["yaw"]
                if leg + "_fy" in s:
                    pyaw = np.arctan2(R[par][0, 2], R[par][2, 2])
                    dd = (s[leg + "_fy"] - pyaw + np.pi) % (2 * np.pi) - np.pi
                    fyaw = pyaw + .5 * dd
                tgt = c - qmat(ry(fyaw)) @ qmat(rx(v[3])) @ paw
                pj = T[par] + R[par] @ (REST[i0] - REST[par])
                q[i0], q[i0 + 1], q[i0 + 2] = leg_ik(leg, R[par], pj, tgt, v[3], fyaw)
                end_clamp(q, leg)
                far[leg] = np.linalg.norm(tgt - pj) > LEGLEN[leg] - .001
        R, T, _ = fk(q, pos)
        err = 0.
        for leg in LEGS:
            v = s[leg]
            # 0.13.34: 다 펴져도 못 닿는 다리만 몸을 내림 — 엉덩이가 발 가까이 내려와 다리를 더 접지 못하는 경우까지 내려서
            # (뒷다리로 서기로 넘어갈 때) 내릴수록 더 못 닿아 골반이 바닥 밑 17cm 까지 들어갔다가 한 장 만에 튀어 올랐음.
            # 발을 드는 중(높이 0.5 ~ 2.1cm)·떼어 드는 다리는 그 비율(w)만큼만 내림 — 처음 모자란 만큼(E0)의 (1−w) 는 남겨 둠.
            # 전엔 '내릴지 말지'가 장마다 갈려 몸이 한 장 만에 1~3cm 툭 오르내렸고(뛰어오르기 박차기·기지개),
            # 세 번째로 내린 뒤엔 다리를 다시 풀지 않아 그만큼 발이 바닥 밑으로 들어갔음
            if v[0] != 'a' and v[1] <= .021:
                # 바닥에 누운 몸(dy −0.10 아래 — 엎드리기·옆으로·웅크리기)은 내리지 않음: 접어 둔 발에 닿으려 몸을 끝까지 내리면
                # 웅크려 자기가 4cm 더 가라앉아 몸이 바닥에 파묻힘 (−0.095 ~ −0.10 사이 서서히). 앉은 자세(−0.088)는 그대로 내림
                w = min(1., max(0., (.021 - v[1]) / .016)) * skip.get(leg, 1) * min(1., max(0., (s["dy"] + .10) / .005))
                if w <= 0: continue
                i2 = IDX[leg + "0"] + 2
                cy = (T[i2] + R[i2] @ (PAW_FRONT if leg[0] == "F" else PAW_HIND))[1]
                e = cy - v[1] if far.get(leg) else 0.
                if it == 0: E0[leg] = max(0., e)
                err = max(err, e - (1 - w) * E0.get(leg, 0.))
        # 미리 내려 둘 몸(pre)은 첫 재기(E0, 안 내린 자리) 다음에 — 내린 자리에서 재면 남겨 둘 몫까지 더 내려 1cm 툭 떨어졌음
        if it == 0 and pre > 0: err = max(err, pre)
        if err < .0003 or it == 23: break
        # 몸을 내린 만큼 발이 다 내려오지 않으므로(다리가 비스듬) 지난번 비율로 나눠 한 번에 더 가깝게 — 세 번 만에 멈춰 덜 내린 채 끝나던 것
        step = err
        if last is not None and last[0] - err > 1e-5: step = err * min(4., last[1] / (last[0] - err))
        last = (err, step)
        pos[1] -= step
    return pos, q, np.array([s["lid"], s["tongue"], s["wag"], s["sq"]])





def tail_floor(p, q):
    """0.14.98 바닥에 놓인 꼬리가 반쯤 묻혀 종잇장처럼 보이던 것: 마디 끝이 살 두께 밑으로 내려가면 그 마디만 바닥에 나란하게 (마디의 세계 방향은 그대로, 높이만)"""
    R, T, _ = fk(q, p); n = [IDX[f"tail{k}"] for k in (1, 2, 3, 4)]; E = [T[n[1]], T[n[2]], T[n[3]], T[n[3]] + R[n[3]] @ (np.array(TIPS["tail4"]) - REST[n[3]])]
    P = T[n[0]].copy(); q0 = q; q = q.copy(); par = R[PARENT[n[0]]]; hit = False; start = T[n[0]]
    for k in range(4):
        d = E[k] - start; start = E[k]; L = np.linalg.norm(d); y = P[1] + d[1]; Rk = R[n[k]]
        if y < TAIL_R[k]:
            dy = float(np.clip(TAIL_R[k] - P[1], -L * .98, L * .98)); h = np.array([d[0], 0, d[2]]); h = h / max(np.linalg.norm(h), 1e-6); d2 = h * np.sqrt(L * L - dy * dy) + np.array([0, dy, 0])
            ax = np.cross(d, d2); sn = np.linalg.norm(ax)
            if sn > 1e-9: Rk = qmat(qaxis(ax / sn, float(np.arctan2(sn, d @ d2)))) @ Rk; hit = True
            d = d2
        q[n[k]] = mat_q(par.T @ Rk); par = Rk; P = P + d
    return q if hit else q0


TAIL_R = (.0105, .0100, .0085, .0060)                        # tail2·3·4·끝에서 꼬리 살 반지름 + 털 (m, 샴·벵갈)
CLIPS = []
# 0.14.87 --only=walk,trot: 그 동작만 다시 구워 지금 파일에 끼움 (나머지 동작은 한 바이트도 안 바뀜). 모두 굽는 데 종마다 몇 분
ONLY = set(next((a[7:] for a in sys.argv if a.startswith('--only=')), '').split(',')) - {''}
LEGLEN = {l: float(np.linalg.norm(REST[IDX[l + "1"]] - REST[IDX[l + "0"]]) + np.linalg.norm(REST[IDX[l + "2"]] - REST[IDX[l + "1"]])) for l in LEGS}


def deflip(fr, loop, fps, lim_s=20.):
    n = len(fr); lim = lim_s / fps
    if n < 4: return fr
    fr = [(p, q.copy(), e) for p, q, e in fr]
    for leg in LEGS:
        for jj in range(3):
            j = IDX[leg + "0"] + jj
            for _ in range(8):
                st = [2 * np.arccos(min(1., abs(float(np.dot(fr[f - 1][1][j], fr[f][1][j]))))) for f in range(1, n)]
                f = int(np.argmax(st)) + 1
                if st[f - 1] <= lim: break
                k = 1
                while k < 8:
                    a, b = max(0, f - 1 - k), min(n - 1, f + k)
                    d = 2 * np.arccos(min(1., abs(float(np.dot(fr[a][1][j], fr[b][1][j])))))
                    if d / (b - a) <= lim or (a == 0 and b == n - 1): break
                    k += 1
                a, b = max(0, f - 1 - k), min(n - 1, f + k)
                qa, qb = fr[a][1][j], fr[b][1][j]
                for g in range(a + 1, b):
                    fr[g][1][j] = qslerp(qa, qb, ease((g - a) / (b - a)))
    return fr


AIRBORNE = {"jump_down"}
FLOOR_LIFT = {"knee": -.03, "wrist": -.015, "paw": 0.}   # 누운 몸은 팔꿈치·손목 관절이 바닥에 눌려 있음 (바닥 아래는 가려져 안 보이고, 들어 올리는 축이 발 쪽이라 팔꿈치까지 맞추면 다리가 휙 돌았음)


def leg_low(p, q, leg):
    R, T, _ = fk(q, p)
    i0 = IDX[leg + "0"]; i2 = i0 + 2
    paw = (T[i2] + R[i2] @ (PAW_FRONT if leg[0] == "F" else PAW_HIND))[1]
    return min(T[i0 + 1][1] - FLOOR_LIFT["knee"] - (KNEE_MORE if leg[0] == "F" else 0.), T[i2][1] - FLOOR_LIFT["wrist"], paw - FLOOR_LIFT["paw"])


def leg_apply(q, leg, x):
    side = 1 if leg[1] == "L" else -1
    i0 = IDX[leg + "0"]
    qq = q.copy()
    qq[i0] = qmul(qmul(rz(side * x[1]), rx(x[0])), q[i0])
    qq[i0 + 1] = qmul(q[i0 + 1], rx(x[2])); qq[i0 + 2] = qmul(q[i0 + 2], rx(x[3]))
    return qq


def leg_lift(p, q, leg, x):
    """돌림 x(앞뒤·옆·무릎·발목)에서 시작해 다리가 바닥 위로 올 때까지 가장 작게 더 돌림 (가우스-뉴턴, 어깨·엉덩 쪽에 무게)"""
    Wt = np.array([1., 1., .5, .35])
    for it in range(30):
        h = leg_low(p, leg_apply(q, leg, x), leg)
        if h >= -.0005: break
        g = np.zeros(4)
        for k in range(4):
            d = np.zeros(4); d[k] = .01
            g[k] = (leg_low(p, leg_apply(q, leg, x + d), leg) - h) / .01
        gg = float(g @ (Wt * g))
        if gg < 1e-8: break
        dx = Wt * g * (-h + .0005) / gg
        x = x + dx * min(1., .2 / max(1e-9, np.abs(dx).max()))
    return x


def leg_turn(p, q, leg, th, axw=None):
    """다리를 어깨·엉덩 관절에서 세계 축 axw 둘레로 th 만큼 돌림. axw 가 없으면 '발 쪽 방향을 위로 세우는' 축
    (어깨→발 방향 × 위, 몸 바깥쪽으로 조금 기울여 다리가 곧게 아래를 볼 때도 바깥으로 들게) — 반환 (사원수, 축)"""
    R, T, _ = fk(q, p)
    i0 = IDX[leg + "0"]; i2 = i0 + 2; par = PARENT[i0]
    if axw is None:
        side = 1 if leg[1] == "L" else -1
        paw = T[i2] + R[i2] @ (PAW_FRONT if leg[0] == "F" else PAW_HIND)
        d = paw - T[i0]; d = d / (np.linalg.norm(d) + 1e-9) + .25 * (R[par] @ np.array([side, 0., 0.]))
        axw = np.cross(d, np.array([0., 1., 0.]))
        axw = axw / (np.linalg.norm(axw) + 1e-9)
    qp = mat_q(R[par])
    qq = q.copy()
    qq[i0] = qmul(qmul(qmul(qconj(qp), qaxis(axw, th)), qp), q[i0])
    return qq, axw


def qconj(a):
    return np.array([a[0], -a[1], -a[2], -a[3]])


LOW_CLIPS = ('curl>down', 'down>curl', 'down>side', 'side>down')
KNEE_MORE = 0.                                    # 팔꿈치 살이 뼈보다 더 두꺼운 만큼 (m, 샴·벵갈의 위 동작에서만)


def floor_fix(fr, loop, fps):
    """0.13.35: 다리 관절·발이 바닥 밑이면 그 다리를 어깨·엉덩에서 들어 올림 (누운 몸이 구를 때 아래쪽 다리가 몸에 깔려 4~9cm 묻혔음 —
    엎드리기 ↔ 옆으로 눕기, 구르기, 넘어지기, 갓난아기, 고양이 식빵).
    도는 축은 늘 '발 쪽 방향을 위로 세우는' 하나(자세 따라 이어서 바뀜)라 답이 갈리지 않음. 드는 각은 장마다 구해 앞뒤 0.1초로 고르게 펴고,
    그래도 모자란 장만 더 들어 올림 — 전엔 장마다 앞뒤로 들지 옆으로 들지가 갈려 다리가 한 장 만에 휙 돌았음"""
    n = len(fr)
    W = max(1, int(round(.1 * fps)))
    ix = (lambda f: f % n) if loop else (lambda f: min(n - 1, max(0, f)))

    def need(p, q, leg, axw=None):
        # 3mm 안쪽은 털·바닥에 가려 안 보임 — 그만큼을 메우려고 축이 맞지 않는 다리를 크게 돌리던 것 (엎드리기 → 웅크리기 앞발)
        if leg_low(p, q, leg) >= -.003: return 0.
        lo, hi = 0., 1.6
        if leg_low(p, leg_turn(p, q, leg, hi, axw)[0], leg) < -.0005:
            # 이 축으로는 다 못 메움 (팔꿈치가 가장 낮을 때 등) — 가장 높이 드는 각까지만, 그것도 나아지지 않으면 그대로
            # (전엔 끝값 1.6rad 를 그대로 써 다리가 휙 돌고 오히려 더 묻혔음)
            ths = np.linspace(0, 1.6, 17)
            lows = [leg_low(p, leg_turn(p, q, leg, t, axw)[0], leg) for t in ths]
            k = int(np.argmax(lows))
            return float(ths[k]) if lows[k] > lows[0] + .002 else 0.
        for _ in range(14):
            m = (lo + hi) / 2
            if leg_low(p, leg_turn(p, q, leg, m, axw)[0], leg) >= -.0005: hi = m
            else: lo = m
        return hi
    for leg in LEGS:
        th = np.array([need(p, q, leg) for p, q, e in fr])
        if th.max() <= 0: continue
        env = np.array([max(th[ix(f + k)] for k in range(-W, W + 1)) for f in range(n)])
        wts = np.array([W + 1 - abs(k) for k in range(-W, W + 1)], float)
        ts = np.array([sum(wts[k + W] * env[ix(f + k)] for k in range(-W, W + 1)) / wts.sum() for f in range(n)])
        for f in range(n):
            if ts[f] <= 1e-5: continue
            p, q, e = fr[f]
            qq, axw = leg_turn(p, q, leg, ts[f])
            if leg_low(p, qq, leg) < -.0005: qq, _ = leg_turn(p, q, leg, ts[f] + need(p, qq, leg, axw), axw)
            fr[f] = (p, qq, e)
    return fr


def ease(t):
    return t * t * (3 - 2 * t)


FOLD = not CAT and LOOK in ("", "cocker") and not os.environ.get("NOFOLD")
_FM = {}


def _fold_mesh():
    """접힘을 잴 다리 자료 (몸 파일): 다리마다 위팔·넓적다리 굵기와 발 점, 나이마다 마디 배율 — pose_audit '발이 넓적다리 속' 과 같은 잣대"""
    import struct
    raw = open(os.path.join(OUT, ("cocker" if LOOK == "cocker" else "dog") + ".bin"), "rb").read(); jl = struct.unpack("<I", raw[4:8])[0]; m = json.loads(raw[8:8 + jl])
    r = np.frombuffer(raw, "<f4", m["nv"] * 21, 8 + jl).reshape(-1, 21); V = r[:, :3].astype(float); dom = np.rint(r[np.arange(len(r)), 13 + r[:, 17:21].argmax(1)]).astype(int); nb = len(m["joints"]) + len(m.get("extra") or [])
    for k, e in enumerate(m.get("extra") or []):
        if e.get("k") == "toe": dom[dom == len(m["joints"]) + k] = e["p"]
    idq = np.tile([1., 0, 0, 0], (NJ, 1)); S_ = [fk(idq, (0, 0, 0), a)[2] for a in (7, 60, None)]
    for l in LEGS:
        j0, j1, j2 = (IDX[l + str(k)] for k in range(3)); u = REST[j1] - REST[j0]; L = np.linalg.norm(u); u = u / L
        P = np.unique(np.round(V[dom == j0], 6), axis=0) - REST[j0]; t = np.clip(P @ u, 0, L); rad = float(np.percentile(np.linalg.norm(P - np.outer(t, u), axis=1), 60)); F = np.unique(np.round(V[dom == j2], 5), axis=0) - REST[j2]
        _FM[l] = dict(u=u, L=L, r=rad, F=F[::max(1, len(F) // 260)], k=[(S[j0], S[j1], S[j2]) for S in S_])


def fold_fix(fr, loop, fps, name=""):
    """0.14.96 다리를 짧게 한 말티즈·코카: 깊이 접은 발이 제 넓적다리·위팔 살에 파묻히면 팔꿈치·무릎을 그만큼(많아야 FOLD_MAX 도) 펴 줌. 앞뒤 0.1초에 걸쳐 이음"""
    if not _FM: _fold_mesh()
    n = len(fr); W = max(1, int(round(.1 * fps))); out = [(p, q.copy(), e) for p, q, e in fr]; cand = np.radians(np.arange(0, FOLD_MAX + .1, 1.5)); ix = lambda f: f % n if loop else min(n - 1, max(0, f))
    rest_ = name.split(">")[0] in ("sit", "down", "rest", "curl") or name.startswith(("pet_", "sleep_", "doze", "down_", "wake", "curl", "roll", "tumble", "crawl"))      # 앉고 누운 자세의 뒷다리는 땅에 놓인 자리라 안 건드림
    for l in LEGS:
        if rest_ and l[0] == "H": continue
        d = _FM[l]; j0, j1, j2 = (IDX[l + str(k)] for k in range(3)); sg = 1. if l[0] == "F" else -1.; a1, a2 = REST[j1] - REST[j0], REST[j2] - REST[j1]; need = np.zeros(n)
        for f in range(n):
            M1, M2 = qmat(fr[f][1][j1]), qmat(fr[f][1][j2])
            for s0, s1, s2 in d["k"]:
                for c in cand:
                    X = a1 + (a2 * s1 + (d["F"] * s2) @ M2.T) @ (qmat(rx(c * sg)) @ M1).T / s0
                    t = X @ d["u"]; k = (t > .1 * d["L"]) & (t < .9 * d["L"]); x = (d["r"] - np.linalg.norm(X[k] - np.outer(t[k], d["u"]), axis=1)).max() / d["r"] if k.any() else 0.
                    if c == 0 and x > FOLD_DEEP: break          # 앉거나 엎드려 늘 깊이 접은 다리는 그대로 (발이 땅에 놓인 자리라)
                    need[f] = max(need[f], c)
                    if x <= FOLD_LIM: break
        if need.max() <= 0: continue
        env = [max(need[ix(f + k)] for k in range(-W, W + 1)) for f in range(n)]
        for f in range(n):
            c = float(np.mean([env[ix(f + k)] for k in range(-W, W + 1)]))
            c = min(c, .5 * 2 * np.arccos(min(1., abs(out[f][1][j1][0]))))      # 이미 편 관절은 안 건드림 (거꾸로 꺾이지 않게)
            if c > 1e-4: q = out[f][1]; q[j1] = qmul(rx(c * sg), q[j1])
    return wrist_fix(out, ix, n, W)


def wrist_fix(fr, ix, n, W):
    """팔꿈치를 편 뒤에도 접은 앞발이 위팔 살에 닿으면 발목을 조금 돌려(많아야 24도) 발을 떼어 냄"""
    A_ = np.radians(np.arange(3, WRIST_MAX + .1, 3)); A_ = np.r_[0., np.stack([A_, -A_], 1).ravel()]
    for l in ("FL", "FR"):
        d = _FM[l]; j0, j1, j2 = (IDX[l + str(k)] for k in range(3)); a1, a2 = REST[j1] - REST[j0], REST[j2] - REST[j1]; E = np.zeros((n, len(A_)))
        for f in range(n):
            M1, M2 = qmat(fr[f][1][j1]), qmat(fr[f][1][j2])
            for i, a in enumerate(A_):
                for s0, s1, s2 in d["k"]:
                    X = a1 + (a2 * s1 + (d["F"] * s2) @ (qmat(rx(a)) @ M2).T) @ M1.T / s0; t = X @ d["u"]; k = (t > .1 * d["L"]) & (t < .9 * d["L"])
                    if k.any(): E[f, i] = max(E[f, i], (d["r"] - np.linalg.norm(X[k] - np.outer(t[k], d["u"]), axis=1)).max() / d["r"])
        if E[:, 0].max() <= .6: continue
        best = []
        for g in (1, -1):                      # 한 동작 안에서는 한 쪽으로만 돌림 (흔들리지 않게)
            k = [0] + [i for i in range(1, len(A_)) if A_[i] * g > 0]; w = np.array([next((abs(A_[i]) for i in k if E[f, i] <= FOLD_LIM), abs(A_[k[int(np.argmin(E[f, k]))]])) if E[f, 0] > .6 else 0. for f in range(n)])
            best.append((sum(min(E[f, i] for i in k if abs(A_[i]) <= w[f] + 1e-9) for f in range(n)) + .2 * w.sum(), g, w))
        _, g, w = min(best, key=lambda x: x[0]); env = [max(w[ix(f + k)] for k in range(-W, W + 1)) for f in range(n)]
        for f in range(n):
            a = g * float(np.mean([env[ix(f + k)] for k in range(-W, W + 1)]))
            if abs(a) > 1e-4: q = fr[f][1]; q[j2] = qmul(rx(a), q[j2])
    return fr


WRIST_MAX = 24.
# 뒷다리를 통째로 조금 돌림 (옆으로 벌림, 앞뒤 — 도): 다리를 줄인 코카가 웅크리거나 길 때 살이 몸통에 파묻히던 자세. 이어지는 동작에서는 서서히
SPREAD = {"cocker": {"curl": (0., 10.), "sleep_curl": (0., 10.), "roll_over": (-10., 0.), "crawl": (0., 10.)}}


def spread_fix(fr, name, fps):
    t = SPREAD.get(LOOK, {}); a, b = (name.split(">") + [""])[:2]; n = len(fr)
    if name in t: v = t[name]; w = np.ones(n) if name != "roll_over" else np.array([ease(min(1., min(f, n - 1 - f) / (.25 * fps))) for f in range(n)])
    elif b and (a in t) != (b in t): v = t.get(a) or t[b]; u = np.array([ease(f / max(1, n - 1)) for f in range(n)]); w = 1 - u if a in t else u
    else: return fr
    for (p, q, e), k in zip(fr, w):
        for l in ("HL", "HR"): i = IDX[l + "0"]; q[i] = qmul(qmul(rz(np.radians(v[0]) * k * np.sign(REST[i][0])), rx(np.radians(v[1]) * k)), q[i])
    return fr


FOLD_LIM, FOLD_MAX, FOLD_DEEP = .57, 18., 1.


# 0.15.0 큰 입 (샴·벵갈): 턱 관절이 귀 밑으로 물러나 같은 각에서 두 배 벌어짐 → 야옹·먹기·헐떡임은 각을 줄여 알맞게. 하품·하악은 활짝 그대로,
# 장난감을 무는 동작은 앱이 물건 크기로 각을 셈하며 아래 값을 빼므로(Dog.swift jawFor) 그대로
JAW_K = .62 if LOOK in ("siamese", "bengal") else 1.
JAW_FULL = ("yawn", "hiss", "carry", "pick_up", "drop_toy", "tug", "shake_toy", "squeak_bite", "bunny_kick")


def clip(name, keys, loop=False, speed=0., mod=None, events=(), mask=None, tag="", lin=False, fps=FPS):
    """keys: [(시각, 자세)]. mod(자세, t) → 자세 (걸음처럼 식으로 만드는 움직임). mask='head' 면 머리 겹치기 동작.
    fps: 동작마다 장 수 (0.13.34 — 한 바퀴 0.3초 남짓인 빠른 걸음은 30장/초로는 장 사이 발이 반 바퀴 넘게 돌아 앱이 잇는 길이 거꾸로였음)"""
    if ONLY and name not in ONLY: return
    dur = keys[-1][0]
    n = max(2, int(round(dur * fps)) + (0 if loop else 1))
    fr = []; st = []
    for f in range(n):
        t = f / fps
        k = 0
        while k < len(keys) - 2 and t >= keys[k + 1][0]: k += 1
        t0, a = keys[k]; t1, b = keys[k + 1]
        u = 0 if t1 <= t0 else min(1, max(0, (t - t0) / (t1 - t0)))
        s = mix(a, b, u if lin else ease(u))
        # 0.14.36: 열쇠 자세에 적은 몸 옮김(dx·dz)도 다리 길이 비율(LK)만큼 — 발 자리는 LK 를 곱하는데 몸 옮김은 말티즈 크기 그대로라,
        # 다리가 짧은 닥스훈트는 놀라 물러설 때(몸 6cm 뒤로) 뒷발이 엉덩이보다 한참 앞에 남아 비절이 거꾸로 94° 꺾이고 몸이 바닥 밑으로 내려앉았음.
        # 동작 식(mod: 돌기·걸음)이 더하는 옮김은 이미 다리 길이를 따르므로 그 앞에서만
        if LK != 1.: s = dict(s, dx=s["dx"] * LK, dz=s["dz"] * LK)
        if mod: s = mod(copy.deepcopy(s), t)
        if JAW_K != 1. and name not in JAW_FULL: s = dict(s, jaw=s["jaw"] * JAW_K)
        # 다리 방식(풀기/직접)이 바뀌는 구간은 양 끝을 풀어 사원수로 섞음
        swap = [l for l in LEGS if (a[l][0] == 'a') != (b[l][0] == 'a')]
        # 0.13.34: 바닥에서 떼어 드는 다리(풀기 ↔ 직접 꺾기로 바뀌는 다리)는 아래에서 사원수로 섞으므로 '발이 땅에 닿게 몸 내리기'에서 서서히 뺌 (0.1초에 걸쳐)
        # — 뒷다리로 서며 몸이 서는 동안 앞발을 땅에 붙이려고 몸을 내려 골반이 바닥 밑 16cm 까지 들어갔다가 한 장 만에 튀어 올랐음
        # 0.13.36: 0.1초(구간이 짧으면 다리 방식이 바뀌는 반 전까지)에 걸쳐 서서히 — 구간의 30% 로는 짧은 구간(뛰어내리기 0.2초)에서 0.06초라 몸이 툭 튐
        span = min(.5, .1 / max(1e-6, t1 - t0))
        p, q, e = solve(s, skip={l: 1 - ease(min(1., u / span)) for l in swap} if 0 < u < 1 else {})
        if swap and 0 < u < 1:
            _, qa, _ = solve(mix(a, b, 0)); _, qb, _ = solve(mix(a, b, 1))
            for l in swap:
                for j in range(3):
                    i = IDX[l + "0"] + j
                    q[i] = qslerp(qa[i], qb[i], ease(u))
        fr.append((p, q, e)); st.append((s, swap, u, a, b))
    # 0.10.14: 디딘 발이 못 닿아 몸을 내린 만큼(solve)이 장마다 따로라, 걸음마다 몸이 1~2cm 내려갔다가 한 장 만에 툭 올라왔음
    # (걷기·종종걸음·몸 돌리기에서 덜컥거림) → 앞뒤 0.1초 안에서 가장 많이 내린 만큼을 고르게 이어 다시 풂 (발은 늘 땅에 닿음)
    drop = np.array([st[f][0]["dy"] * DYK - fr[f][0][1] for f in range(n)])
    if drop.max() > 5e-4:
        W = max(1, int(round(.1 * fps)))
        idx = lambda f: f % n if loop else min(n - 1, max(0, f))
        env = np.array([max(drop[idx(f + k)] for k in range(-W, W + 1)) for f in range(n)])
        sm = np.array([np.mean([env[idx(f + k)] for k in range(-W, W + 1)]) for f in range(n)])
        # 선 몸이고 네 다리 모두 발 닿을 곳으로 푸는 장만 (누운·웅크린 자세는 더 내리면 다리가 접혀 뒤집히고,
        # 다리를 직접 꺾는 장('a')은 몸만 내려가 발이 바닥 아래로 들어감).
        # 0.13.34: 고르기를 하는 장 ↔ 안 하는 장 경계에서 몸이 한 장 만에 2cm 툭 오르내렸음(놀라 물러서기·덮치기·뒷다리로 서기 —
        # 웅크리며 dy 가 −0.03 을 지나는 장, 다리 방식이 바뀌는 장) → 웅크림은 −0.03 ~ −0.05 사이에서 서서히, 경계 앞뒤는 0.1초에 걸쳐 서서히
        ok = [not (st[f][1] or any(st[f][0][l][0] == 'a' for l in LEGS)) for f in range(n)]
        for f in range(n):
            s, swap, u, a, b = st[f]
            if not ok[f]: continue
            k = 1
            while k <= W and ok[idx(f - k)] and ok[idx(f + k)]: k += 1
            w = min(1., k / (W + 1)) * min(1., max(0., (s["dy"] + .05) / .02))
            if (sm[f] - drop[f]) * w < 2e-4: continue
            fr[f] = solve(s, pre=drop[f] + (sm[f] - drop[f]) * w)
    # 0.13.35: 다리 관절·발이 바닥 밑이면 그 다리만 가장 적게 들어 올림 (어깨·엉덩 앞뒤·옆, 무릎, 발목 순으로 가볍게) —
    # 옆으로 눕기 전환·구르기·갓난아기·고양이 식빵 전환에서 아래쪽 발이 바닥에 4~9cm 묻혔음. 공중 동작(뛰어내리기)은 땅 높이가 달라 뺌
    # 0.13.36: 다리 풀기(IK)가 두 답(팔꿈치 위·아래) 사이를 한 장 만에 건너뛰면(누운 몸이 낮아 앞발이 어깨 높이일 때 — 엎드리기 ↔ 웅크리기)
    # 그 둘레 장들에 나눠 이어 줌 (1초에 20rad 넘게 도는 관절만, 걸음은 빼고)
    if tag != "loco":
        fr = deflip(fr, loop, fps)
    if FOLD and tag != "loco" and name != "turn_back": fr = fold_fix(fr, loop, fps, name)
    if FOLD: fr = spread_fix(fr, name, fps)
    if name not in AIRBORNE and os.environ.get('NOFLOOR') is None:
        global KNEE_MORE
        KNEE_MORE = .0055 if TWIN and name in LOW_CLIPS else 0.
        fr = floor_fix(fr, loop, fps)
        KNEE_MORE = 0.
        if TWIN and name not in ("held",): fr = [(p, tail_floor(p, q), e) for p, q, e in fr]
    if FOLD and name in ("run", "prance", "stalk", "army", "toddle"): fr = fold_fix(fr, loop, fps)      # 걸음은 바닥 맞춤 뒤에 (어깨가 뒤로 더 돌지 않게)
    CLIPS.append(dict(name=name, n=n, fps=fps, loop=loop, speed=speed, events=[[round(float(t), 3), e] for t, e in events], mask=mask or "", tag=tag, fr=fr))


def hold(name, s, dur=2.0, mod=None, **kw):
    clip(name, [(0, s), (dur, s)], loop=True, mod=mod, **kw)


def seq(name, steps, **kw):
    """steps: [(걸리는 시간, 자세)] — 첫 항목의 시간은 0"""
    t = 0; ks = []
    for dt, s in steps:
        t += dt; ks.append((t, s))
    clip(name, ks, **kw)


# ---------------- 기본 자세 ----------------
STAND = S()
SIT = S(dy=-.088, pitch=-.62, dz=.03, sp=(.10, 0, 0), ch=(.22, 0, 0), nk=(.14, 0, 0), hd=(.16, 0, 0), tail=(-.15, 0),
        HL=(.014, .012, .112, -1.3), HR=(.014, .012, .112, -1.3))
# 0.14.40b 엎드림 다리 (형선님 12/23 '앞발이 계속 종이 접히듯'): 0.14.37 발 자리는 뒷발을 몸 밑 앞쪽(z .080)에 둬, 비절이 엉덩이 바로 밑으로 와
# 넓적다리·정강이가 좁은 틈에 접히느라 무릎이 엉덩이보다 3cm 위로 솟았음(샴 — 종이를 접은 꼴), 앞발은 손목이 어깨 앞이라 팔꿈치가 바닥 밑(−0.3cm).
# → 뒷발은 비절이 엉덩이 뒤 바닥에 닿고 발등이 앞으로 눕게(무릎이 엉덩이 아래·앞, 실제 엎드린 개·고양이), 정강이가 긴 고양이는 조금 더 뒤로.
#   앞발은 손목을 어깨 밑 가까이 — 위팔이 뒤로 누워 팔꿈치가 몸 옆 바닥 위, 아래팔이 바닥을 따라 앞으로
_HZ = float(os.environ.get("HZ", ".045" if CAT else ".058")); _FZ = float(os.environ.get("FZ", ".030")); _HP = float(os.environ.get("HP", "-1.4")); _FY = float(os.environ.get("FY", ".002")); _HY = float(os.environ.get("HY", ".004"))
DOWN = S(dy=-.101, pitch=-.03, nk=(-.25, 0, 0), hd=(.22, 0, 0), tail=(-.25, -.1),
         FL=(.004, _FY, _FZ, -1.45), FR=(.004, _FY, _FZ, -1.45), HL=(.026, _HY, _HZ, _HP), HR=(.026, _HY, _HZ, _HP))
# 굴러 넘어가는 중간 자세(엎드림에서 옆으로·웅크리기·구르기·몸 핥기)는 0.14.37 발 자리 그대로 — 몸을 굴린 채 새 발 자리(발등을 바닥에 눕힘)를 쓰면
# 발목·손목이 117~160° 비틀렸음(검사 한도 90°, AnimTwistTests). 가만히 엎드린 자세만 새 자리
LEGS37 = dict(FL=(.004, .012, .042, -1.45), FR=(.004, .012, .042, -1.45), HL=(.026, .014, .080, -1.3), HR=(.026, .014, .080, -1.3))
def DOWNR(**kw):
    return S(DOWN, **dict(LEGS37, **kw))
# 코카(0.13.9): 다리가 말티즈보다 굵어(반지름 ~3.5cm) 같은 높이로 엎드리면 접은 팔꿈치 겉이 바닥 밑 4.4cm까지 들어가 납작하게 눌렸음
# → 몸을 1.3cm(몸 단위) 덜 내림: 가슴은 바닥에 닿고(−0.4cm) 팔꿈치는 2~3cm만 눌림 (말티즈 2cm와 비슷)
if COCKER: DOWN = S(DOWN, dy=-.088)
MALT = not (CAT or COCKER or DACH)
if MALT: DOWN = S(DOWN, dy=-.109)      # 0.15.1 다리를 458 길이로 되돌린 만큼 몸을 더 내림 (그대로 두면 접은 다리 살이 바닥 밑으로 2.1cm 까지 묻힘)
def _loaf_fit(d):
    """0.14.49 식빵 자세: 손목이 어깨 바로 밑이면 위팔이 어깨 위로 뒤집히고(벵갈 130°), 너무 앞이면 팔꿈치가 어깨보다 앞으로 나와
    앞발이 앞에서 들려 보임(페르시안) → 위팔이 뒤로 60~78° 누운 채 팔꿈치가 바닥에 얹히는(살 두께 1.5배, 적어도 1.6cm) 가장 가까운 자리.
    발은 0.8rad 만 접되, 바닥 밑이면(floor_fix 가 다리째 들어 올려 팔이 뒤집힘 — 벵갈) 더 접음. 종마다 셈"""
    el = max(.016, 1.5 * _TOE["FL"][0]); best = None; f = d["FL"]
    t0 = STANCE["FL"] + np.array(f[:3]) * LK - qmat(rx(f[3])) @ PAW_FRONT          # 손목 자리
    def at(x, y, z, k):
        t = t0 + np.array([0, y, z]) * LK + qmat(rx(k)) @ PAW_FRONT
        return (x, float(t[1]) / LK, float(t[2] - STANCE["FL"][2]) / LK, k)
    for k in (.8, 1.0, 1.2, 1.4):
        for dy in np.arange(.012, -.0121, -.004):
            for dz in np.arange(-.01, .0301, .002):
                g = at(f[0], dy, dz, k); e = S(d, FL=g, FR=g)
                p_, q_, _ = solve(e); R_, T_, _s = fk(q_, p_); u = R_[IDX["chest"]].T @ (T_[IDX["FL1"]] - T_[IDX["FL0"]])
                a = -np.degrees(np.arctan2(u[2], -u[1])); lo = min(leg_low(p_, q_, "FL"), leg_low(p_, q_, "FR"))
                c = abs(T_[IDX["FL1"]][1] - el) + .001 * max(0., 60 - a, a - 78) + .2 * abs(dy) + .1 * abs(dz) + 2 * max(0., -.002 - lo) + .004 * (k - .8)
                if best is None or c < best[0]: best = (c, e)
    # 손목을 가운데로 모을수록 접힌 발이 제 축으로 돌아감(페르시안 95°) → 70° 안에 드는 만큼만 모음
    e = best[1]; ax = PAW_FRONT / np.linalg.norm(PAW_FRONT)
    for _ in range(8):
        q_ = solve(e)[1]; tw = max(np.degrees(2 * np.arctan2(abs(q_[IDX[n]][1:] @ ax), abs(q_[IDX[n]][0]))) for n in ("FL2", "FR2"))
        if tw < 70: break
        g = e["FL"]; g = (g[0] + .002, *g[1:]); e = S(e, FL=g, FR=g)
    return e


def _elbow_fit(d):
    """0.14.49 엎드림 앞다리: 손목을 바닥 위로 올려도 팔꿈치가 바닥 밑이면(샴 0.3cm — 살 반지름 0.9cm) 손목을 앞뒤로 옮겨
    팔꿈치가 살 두께의 85% 높이에 오는 가장 가까운 자리 — 종마다 셈"""
    M_ = famload.model(LOOK or ('cat' if CAT else 'dog'))
    i1 = IDX["FL1"]; dm = M_["BI"][np.arange(len(M_["BI"])), np.argmax(M_["BW"], 1)]
    ax = REST[i1 + 1] - REST[i1]; La = np.linalg.norm(ax); ax = ax / La
    qq = M_["V"][dm == i1] - REST[i1]; t = qq @ ax; near = (t > .05 * La) & (t < .35 * La)
    want = .85 * float(np.median(np.linalg.norm(qq[near] - np.outer(t[near], ax), axis=1)))
    # 몸 높이: 앱의 땅 맞춤(DogRig lowestParts)은 몸통 겉이 털 눌림(groundSquash)만큼 바닥에 눌린 높이로 몸을 올림 — 자세를 처음부터 그 높이에 둬야
    # 다리가 같이 떠오르지 않음 (닥스훈트 1.3cm)
    ex = set(IDX[n] for n in ("earL", "earR", "tail1", "tail2", "tail3", "tail4")) | set(range(IDX["FL0"], IDX["HR2"] + 1)) | \
        set(NJ + k for k, x in enumerate(EXTRA) if x.get("g") != 0)
    gv = np.array([v for v in range(0, len(dm), max(1, len(dm) // 400)) if dm[v] not in ex])
    sq = min(.025, float(np.sort(M_["FL"][gv])[len(gv) // 2]) + .003)
    for _ in range(3):
        p_, q_, _e = solve(d); A_, b_ = skin_mats(*extras(q_, *fk(q_, p_)))
        y = sum(M_["BW"][gv, k] * (np.einsum('nij,nj->ni', A_[M_["BI"][gv, k]], M_["V"][gv]) + b_[M_["BI"][gv, k]])[:, 1] for k in range(4))
        if y.min() < -sq: d = S(d, dy=d["dy"] - (float(y.min()) + sq) / DYK)          # 올리기만 (내리면 발·다리가 묻힘)
    best = None
    for dz in np.arange(-.030, .0301, .002):
        f = d["FL"]; e = S(d, FL=(f[0], f[1], f[2] + dz, f[3]), FR=(f[0], f[1], f[2] + dz, f[3]))
        p_, q_, _ = solve(e); T_ = fk(q_, p_)[1]
        c = (round(max(0., want - T_[i1][1]), 4), abs(dz))
        if best is None or c < best[0]: best = (c, e)
    return best[1]


DOWN = _elbow_fit(DOWN)

def twin_fold(d, fx, fy, fz, hx=0., hz=0.):
    """0.14.98 샴·벵갈: 다리를 사진만큼 굵게 한 만큼 접은 뒷발을 넓적다리에서 조금 떼어 놓음 (바깥·앞 1cm). 앞발은 그대로 — 옮기면 팔꿈치가 바닥에 묻히거나 식빵 자세에서 팔이 뒤집힘"""
    g = lambda v, x, y, z: (v[0] + x, v[1] + y, v[2] + z, v[3]); return S(d, FL=g(d["FL"], fx, fy, fz), FR=g(d["FR"], fx, fy, fz), HL=g(d["HL"], hx, 0., hz), HR=g(d["HR"], hx, 0., hz))
if TWIN: DOWN = twin_fold(DOWN, 0., 0., 0., 0., .012)
REST_ = S(DOWN, nk=(.42, 0, 0), hd=(.2, 0, 0), ear=(.15, 0), lid=.25, wag=0)
SPLOOT = S(DOWN, dy=-.109 if MALT else -.104, HL=('a', 1.45, .35, -.5, .9), HR=('a', 1.45, .35, -.5, .9), tail=(-.5, -.2))
# 옆으로 눕기 (0.13.8): 다리를 뻣뻣하게 앞뒤로 뻗어 달리는 모양으로 굳어 있던 것을, 무릎·발목을 굽혀 힘 빠진 채 겹쳐 놓고
# (위쪽 다리가 아래쪽 다리 위에 얹힘), 말티즈의 말린 꼬리는 펴서 바닥 뒤로 내려놓음 — 전엔 꼬리가 공중에 서 있었음
SIDE = S(dy=-.108, roll=1.42, dx=-.02, sp=(0, 0, 0), nk=(.1, 0, -.1), hd=(.1, 0, 0), tail=(1.6, .4), wag=0,
         FL=('a', -.45, .05, 1.0, .5), FR=('a', -.3, -.12, 1.2, .5), HL=('a', -.25, .05, .9, -.3), HR=('a', -.1, -.12, 1.0, -.3))
# 0.10.15: 웅크려 자기 — 머리를 들어 허공에 둔 채, 꼬리는 공중에 세운 채 자서 어색했음 → 턱을 뒷다리 쪽 바닥에 내려놓고
# 꼬리는 머리 쪽으로 몸에 붙여 바닥에 (도넛처럼 말린 모습)
# 0.13.36: 엎드린 몸(roll .35)에서 등뼈를 옆으로만 휘어, 등이 솟은 채 머리만 뒤로 돌린 덩어리처럼 보였음 (실제로 그렇게 자는 동물 없음) →
# 실제 '도넛 자세': 옆으로 누워(roll 1.3) 등을 둥글게 말아(등뼈를 배 쪽으로 굽힘) 코가 뒷다리·꼬리 쪽에 닿고, 네 다리는 배 안쪽으로 접음
CURL = S(SIDE, roll=1.3, sp=(.75, .1, 0), ch=(.7, .1, 0), nk=(.9, .25, 0), hd=(.6, 0, .3), tail=(1.8, 1.2), lid=1, wag=0,
         FL=('a', -1.0, .05, 1.6, .9), FR=('a', -.8, -.12, 1.8, .9), HL=('a', -1.2, .05, 1.5, -.1), HR=('a', -1.0, -.12, 1.6, -.1))
# 배 보이기 (0.10.0): 완전히 뒤집혀 목을 세운 채 버티던 자세(0.9) → 등을 대고 한쪽으로 살짝 기운 채 몸을 C자로 휘고,
# 머리는 옆얼굴을 바닥에 툭 내려놓고, 앞발은 가슴 위로 접고, 뒷다리는 벌려 무릎을 굽힘 (실제 강아지가 배를 내보이며 늘어진 모습)
# 0.13.81: 목을 뒤로 젖히고(nk -.55) 꼬리를 등 쪽으로 둬, 뒤집힌 몸에선 머리·꼬리가 등보다 아래(바닥 쪽)로 내려가 —
# 앱이 가장 낮은 곳(머리·꼬리)을 바닥에 맞추면 등이 7~9cm 떠 '머리만 바닥에 대고 몸은 공중에 뒤집힌' 자세가 됐음 (사용자 사진).
# 목을 가슴 쪽으로(nk +.5) 당겨 옆얼굴을 바닥에 두고 귀는 늘어뜨리고(코카 귀가 머리 아래로 처져 몸을 받쳤음) 꼬리는 바닥 뒤로 펴서, 등이 바닥에 닿게 (등 뜸: 개 1cm·코카 0.3cm)
BELLY = S(dy=-.106, roll=2.6, sp=(0, .22, 0), ch=(0, .16, 0), nk=(.5, .25, -.35), hd=(0, .2, -.3), tail=(1.2, 0), ear=(0, 0), jaw=.12, tongue=.3, lid=.35, wag=.3,
          FL=('a', -1.15, .25, 1.9, 1.3), FR=('a', -1.4, .2, 2.0, 1.2), HL=('a', -.6, .9, -.9, .9), HR=('a', -.45, .7, -1.6, .8))   # 0.13.39 뒷무릎 -1.5 → -.9: 다리를 차올릴 때 발목이 배 속으로 들어갔음
BOW = S(pitch=.42, dy=-.012, dz=-.01, sp=(-.1, 0, 0), ch=(-.1, 0, 0), nk=(-.45, 0, 0), hd=(.05, 0, 0), tail=(.25, .1), wag=1,
        FL=(.012, .014, .10, -1.3), FR=(.012, .014, .10, -1.3))
BEG = S(SIT, dy=-.082, pitch=-1.2, dz=.055, sp=(.1, 0, 0), ch=(.25, 0, 0), nk=(.45, 0, 0), hd=(.5, 0, 0),
        FL=('a', -.9, .05, 1.5, 1.1), FR=('a', -.9, .05, 1.5, 1.1), HL=(.02, .012, .10, -1.3), HR=(.02, .012, .10, -1.3))
# 두 발로 서기 (0.13.6): 몸을 거의 곧추 세우고(84°) 뒷다리를 펴서 키를 높임, 엉덩이가 뒷발 바로 위에 오게(균형),
# 앞발은 가슴 앞에 모아 들고 고개는 들어 올려다봄 — 0.13.5 까지는 66° 만 기울고 뒷다리를 구부려 웅크린 채 앞으로 쏠려
# '애교(앉아서 두 손 들기)'와 거의 같아 보였음
HIND = S(dy=.06, pitch=-1.45, dz=-.03, sp=(0, 0, 0), ch=(0, 0, 0), nk=(.6, 0, 0), hd=(.6, 0, 0), wag=1,
         FL=('a', -1.4, .05, 1.9, 1.4), FR=('a', -1.4, .05, 1.9, 1.4), HL=(.012, 0, -.01, -.05), HR=(.012, 0, -.01, -.05))
CROUCH = S(dy=-.04, pitch=.05, nk=(-.1, 0, 0), FL=(.01, 0, .02, 0), FR=(.01, 0, .02, 0), HL=(.01, 0, .02, 0), HR=(.01, 0, .02, 0))
HELD = S(dy=.0, pitch=-.35, sp=(.15, 0, 0), ch=(.1, 0, 0), nk=(.1, 0, 0), tail=(-.9, -.4), wag=.2,
         FL=('a', -.35, .05, .5, .5), FR=('a', -.3, .05, .6, .5), HL=('a', -.5, .1, -.5, .2), HR=('a', -.4, .1, -.6, .2))
NEWBORN = S(DOWN, dy=-.10, nk=(.3, 0, 0), hd=(.25, 0, 0), lid=1, wag=0, tail=(-.3, 0),
            FL=('a', -.9, .7, .9, .2), FR=('a', -.9, .7, .9, .2), HL=('a', 1.0, .6, -.6, .5), HR=('a', 1.0, .6, -.6, .5))
if MALT: NEWBORN = S(NEWBORN, dy=-.108)

if not CAT and LOOK in ("", "cocker"):      # 0.14.96 머리·귀 털이 풍성해져 무게 중심이 옮겨 간 만큼 몸을 맞춤 (앞발 든 자세가 넘어질 듯 보이지 않게)
    if LOOK == "cocker": BEG = S(BEG, raw=1, dz=.047)
    else: HIND = S(HIND, raw=1, dz=-.024)

if LOOK == "cocker" and COCKER_TAIL:      # 0.14.96 긴 꼬리: 웅크려 잘 때 몸 앞쪽으로 둘러 감쌈 (짧은 꼬리 값이면 뒤로 뻗어 나옴)
    CURL = S(CURL, raw=1, tail=(-.2, .4), tailY=-1.9)

if CAT:
    # 고양이 앉기: 앞다리는 곧게, 꼬리는 몸 옆으로 둘러 바닥에 (앉은 채 꼬리를 뒤로 내리면 바닥을 뚫음)
    SIT = S(SIT, raw=1, nk=(.10, 0, 0), hd=(.10, 0, 0), tail=(-.7, .2), tailY=-1.6)
    # 0.14.40b (형선님 12/23 '뒷다리 구부렸을 때'): 정강이가 긴 고양이는 개 앉기 발 자리(z .112)면 비절이 엉덩이보다 2cm 앞에 와
    # 무릎이 엉덩이보다 높이 솟고 발등·정강이가 ㄹ 꼴로 꺾여 보였음(샴) → 비절이 엉덩이 밑 바닥에, 무릎이 엉덩이 아래 앞으로 (실제 앉은 고양이)
    SIT = S(SIT, HL=(.014, .012, float(os.environ.get("SZ", ".090")), -1.35), HR=(.014, .012, float(os.environ.get("SZ", ".090")), -1.35))
    BEG = S(BEG, raw=1, tail=(-.7, .2), tailY=-1.6)
    # 엎드리기·쉬기: 꼬리를 몸 왼쪽 바닥에 둘러 놓음 (오른쪽으로 눕는 옆으로 눕기·웅크리기와 같은 쪽이라 굴러도 꼬리가 몸 밑에 깔리지 않음)
    DOWN = S(DOWN, raw=1, tail=(-.4, .5), tailY=-1.7)
    REST_ = S(REST_, raw=1, tail=(-.4, .5), tailY=-1.7)
    SPLOOT = S(SPLOOT, raw=1, tail=(-.1, 0))
    # 뒷다리로 서기: 몸이 서면 꼬리가 바닥을 뚫으므로 꼬리를 들어 뒤 바닥에 눕힘
    HIND = S(HIND, raw=1, tail=(1.0, .3))
    if TWIN: BEG = S(BEG, pitch=BEG['pitch'] - .14, dz=BEG['dz'] + .02); HIND = S(HIND, dz=HIND['dz'] + .012)          # 0.14.98 목·가슴이 굵어져 새끼 무게가 앞으로 쏠린 만큼 더 곧게
    # 웅크려 자기: 꼬리를 몸 앞쪽으로 둘러 감쌈
    CURL = S(CURL, raw=1, tail=(-.2, .4), tailY=-1.9)
    # 옆으로 눕기: 꼬리를 몸 뒤 바닥에 길게 (0.13.8 — 말티즈 값이 반쯤 들어가 꼬리가 공중에 섰음)
    SIDE = S(SIDE, raw=1, tail=(-.3, 0))
    # 배 보이고 눕기 (0.13.42): 강아지 값 그대로면 네 다리를 공중으로 접어 든 채 뒤집혀 있어 어색했음 (사용자 사진) →
    # 등을 바닥에 대고 한쪽으로 기울어(roll 2.0) 힘이 빠진 모습: 위쪽 앞·뒷다리는 배 위로 축 늘어져 넘어오고, 아래쪽 다리는 바닥 옆으로 벌어짐
    BELLY = S(BELLY, raw=1, roll=2.0, sp=(0, .3, 0), tail=(-.3, 0), nk=(-.55, .25, -.35), hd=(-.25, .2, -.7), ear=(.6, .2),   # 목·귀는 0.13.80 그대로 (고양이는 등이 닿아 있었음)
              # 0.14.42 (형선님 12/23 '샴이 저렇게 자는데 가능한 동작이야?'): 배를 보이고 자는 건 고양이도 하는 자세(편히 믿을 때)지만, 뒷무릎 값 −1.0 이
              # 곧게 편 것 너머(꺾일 수 없는 쪽)라 다리 풀기가 뒷다리를 뒤로 쭉 뻗어 공중에 세운 채 굳어 보였음(다리가 긴 샴·벵갈에서 뚜렷) →
              # 무릎을 접는 쪽(+)으로: 넓적다리는 배 쪽으로, 정강이·발은 힘없이 늘어짐 (고양이 세 종 같은 값)
              FL=('a', -.6, -.8, 1.6, 1.2), FR=('a', -.7, .5, 1.7, 1.2), HL=('a', -.5, -.7, 1.2, -.6), HR=('a', -.3, .8, 1.0, -.6))
    # 식빵 자세: 앞발을 가슴 밑으로 접어 넣고 꼬리를 옆에 둘러 엎드림
    # 0.14.49: 전엔 앞다리를 각으로 적어(팔꿈치를 접은 채 앞으로 든 꼴) 가슴 앞 허공에 ㄱ 자로 꺾인 발이 매달려 보였음(샴·벵갈 그림) →
    # 아래팔을 가슴 밑 바닥에 두고 발만 손목에서 뒤로 접어 넣음 (실제 식빵 자세 — 앞에서 접힌 손목만 보임). 손목 높이 = 접힌 발 위에 얹힌 아래팔
    _wr = (STANCE["FL"] + np.array([0, 0, DOWN["FL"][2] * LK]) - qmat(rx(_TOE["FL"][1])) @ PAW_FRONT)[2]      # 엎드림의 손목 z
    _lk = .8       # 1.45 까지 접으면 손목이 162° 꺾여 살이 얇은 날처럼 뾰족하게 접혔음(샴) → 앞에서 둥근 발등이 보이는 만큼만
    _lp = qmat(rx(_lk)) @ PAW_FRONT
    _lp = np.array([0, max(2.3 * _TOE["FL"][0], -_lp[1] + .3 * _TOE["FL"][0]), _wr - .006]) + _lp
    _lf = (-.010, float(_lp[1]) / LK, float(_lp[2] - STANCE["FL"][2]) / LK, _lk)
    LOAF = S(DOWN, raw=1, nk=(-.15, 0, 0), hd=(.15, 0, 0), tail=(-.4, .5), tailY=-1.7, wag=.1, FL=_lf, FR=_lf)
    LOAF = _loaf_fit(LOAF)


# 0.14.36 앉기 기울기를 몸 비율로 (형선님 12/21 4번 '뒷다리로 앉을 때 저렇게 묻히고 구부러지는 게 정상이야?'):
# 앉기는 몸을 35°(.62) 세우는데, 몸통이 긴 닥스훈트는 그만큼 세우면 가슴이 높아져 짧은 앞다리가 바닥에 못 닿고 → 몸 전체가 앞발이 닿을 때까지
# 내려가 엉덩 관절이 바닥(0.2cm)까지 내려앉았음 — 넓적다리가 엉덩이 뒤로 꺾여 올라가고 발이 꼬리 옆으로 삐져나와 묻혀 보였음.
# 실제 앉은 개·고양이는 엉덩 관절이 넓적다리 길이쯤 위에 있고 앞다리는 거의 곧게 섬 → 앞다리 길이·넓적다리 길이·어깨~엉덩이 길이로
# 그 둘이 맞는 기울기를 셈 (말티즈 비율을 기준 1 — 말티즈·코카·샴·벵갈은 그대로, 페르시안 0.96, 닥스훈트 0.69). 종마다 따로 적은 값 없음
_THIGH = float(np.linalg.norm(REST[IDX["HL1"]] - REST[IDX["HL0"]]))
_SPAN = float(REST[IDX["FL0"]][2] - REST[IDX["HL0"]][2])
SIT_FIT = min(1., float(np.arcsin(np.clip((REST[IDX["FL0"]][1] * .95 - _THIGH) / _SPAN, -1, 1)) / np.arcsin(.450)))
if SIT_FIT < .999:
    SIT = S(SIT, pitch=SIT["pitch"] * SIT_FIT, ch=(SIT["ch"][0] * SIT_FIT, 0, 0))


def sway(a=.01, f=.5, k="roll"):
    def m(s, t):
        s[k] += a * np.sin(2 * np.pi * f * t); return s
    return m


def chain(*ms):
    def m(s, t):
        for x in ms: s = x(s, t)
        return s
    return m


def osc(key, amp, f, ph=0., idx=None):
    def m(s, t):
        v = amp * np.sin(2 * np.pi * (f * t + ph))
        if idx is None: s[key] += v
        else:
            l = list(s[key]); l[idx] += v; s[key] = tuple(l)
        return s
    return m


for nm, p in (("stand", STAND), ("sit", SIT), ("down", DOWN), ("rest", REST_), ("sploot", SPLOOT), ("side", SIDE), ("curl", CURL),
              ("belly", BELLY), ("beg", BEG), ("held", HELD), ("newborn", NEWBORN)):
    hold(nm, p, 2.0, tag="pose")
# 두 발로 서 있는 동안: 균형을 잡느라 몸이 앞뒤로 살짝 흔들리고 앞발이 까딱임 (2초에 두 번 — 이어 돌려도 끊기지 않음)
hold("hind", HIND, 2.0, tag="pose", mod=lambda s, t: dict(s, pitch=s["pitch"] + .035 * np.sin(2 * np.pi * t), dz=s["dz"] + .006 * np.sin(2 * np.pi * t),
     FL=('a', -1.4 + .12 * np.sin(2 * np.pi * t), .05, 1.9, 1.4), FR=('a', -1.4 + .12 * np.sin(2 * np.pi * t), .05, 1.9, 1.4)))
hold("sit_lazy", S(SIT, roll=.16, dx=-.012, sp=(.1, .12, 0), HL=(.05, .012, .13, -1.3), HR=(-.01, .012, .10, -1.3)), tag="pose")
hold("down_alert", S(DOWN, nk=(-.45, 0, 0), hd=(.3, 0, 0), ear=(.25, -.1), wag=.2), tag="pose")
hold("sleep_side", S(SIDE, lid=1, hd=(.2, 0, 0)), 4.0, tag="pose")
hold("sleep_belly", S(BELLY, lid=1, jaw=.08), 4.0, tag="pose")


def trans(a, b, pa, pb, dur, mids=(), ev=()):
    ks = [(0, pa)] + [(dur * f, m) for f, m in mids] + [(dur, pb)]
    clip(f"{a}>{b}", ks, events=ev, tag="trans")


trans("stand", "sit", STAND, SIT, .7, [(.45, S(SIT, dy=-.05, pitch=-.4, dz=.02))])
trans("sit", "stand", SIT, STAND, .6, [(.5, S(STAND, dy=-.03, pitch=-.2, dz=.015))])
trans("sit", "down", SIT, DOWN, .8, [(.5, S(DOWN, dy=-.085, pitch=-.3, dz=.01, FL=(.004, .0, .05, -.6), FR=(.004, .0, .05, -.6), HL=LEGS37["HL"], HR=LEGS37["HR"]))], [(.7, "thump")])
trans("down", "sit", DOWN, SIT, .8, [(.5, S(SIT, dy=-.09, pitch=-.3, dz=.015))])
trans("stand", "down", STAND, DOWN, .9, [(.4, S(BOW, pitch=.3, wag=.3, nk=(-.3, 0, 0))), (.75, S(DOWN, dy=-.07, pitch=.1))], [(.8, "thump")])
trans("down", "stand", DOWN, STAND, .8, [(.4, S(DOWN, dy=-.06, pitch=-.2, FL=(0, 0, .02, 0), FR=(0, 0, .02, 0))), (.75, S(STAND, dy=-.02, pitch=.06))])
trans("down", "rest", DOWN, REST_, .8)
trans("rest", "down", REST_, DOWN, .6)
# 0.13.33: 엎드림 ↔ 뒷다리 쭉 뻗기 — 접힌 뒷다리(무릎이 배 옆 앞쪽)에서 뒤로 뻗은 다리까지 곧장 섞으면 넓적다리가 엉덩이 위(등 쪽)로
# 넘어가며 돌아 로봇 다리처럼 보였음(무릎 높이 +5.1cm, 거꾸로 도는 꼴). 실제 개처럼 다리를 옆으로 벌려 바닥을 따라 뒤로 미끄러뜨림
# (가운데 자세: 넓적다리를 옆으로 2.2rad 벌리고 무릎을 편 채 바닥 가까이 — 무릎이 엉덩이보다 높아지지 않음, 장마다 0.28rad 안)
# 0.13.72: 전환 중간 자세가 다리를 옆으로 2.2rad 벌려(바닥 밑으로 들어간 다리를 floor_fix가 옆으로 들어올려) 90° 옆으로 휘둘렀음
# → 뒷다리를 접어 배 밑에 모은 뒤(SM1), 엉덩이를 살짝 들고 다리를 뒤아래로 뻗고(SMR), 내려앉으며 뒤로 미끄러뜨림(SM2).
#   세 중간 자세 모두 발이 바닥 위(leg_low ≥ 0)라 floor_fix가 다리를 옆으로 꺾지 않음
# 0.14.8: 그래도 가운데서 발이 바닥 밑 6~8cm 로 내려갔음 — SM1 은 무릎을 엎드림(+1.0)과 반대쪽(−2.2)으로 접은 자세라
#   엎드림 → SM1, SM1 → SMR 로 섞을 때 다리가 한가운데서 펴졌고, floor_fix 가 그 다리를 몸 바깥쪽으로 기운 축으로 들어 올려
#   뒷발이 옆으로 11cm 벌어졌다 모였음 (도카·깨몽·타샤 — "바깥쪽으로 벌리면서 모음").
# → 엎드린 다리 각(풀어 둔 IK 를 앞뒤·옆·무릎·발목 각으로 읽음)에서 뻗은 다리 각까지 곧게 잇고, 가운데서 무릎을 더 접고 발목을 세워
#   발이 바닥을 따라 뒤로 미끄러지게 (엉덩이는 전처럼 살짝 듦). 세 종 모두 다리가 바닥 밑 3mm 안이라 floor_fix 가 건드리지 않고
#   뒷발은 옆으로 2.6cm 안 (전 11cm). 무릎은 늘 앞→뒤 한쪽으로만 돌아 되돌아가지 않음
def leg_angles(s, leg):
    """자세 s 를 풀었을 때 다리 leg 의 관절을 직접 꺾는 다리 ('a', 앞뒤, 옆, 무릎, 발목) 로 읽음 (발목 비틀림은 버림)"""
    p, q, e = solve(s)
    side = 1 if leg[1] == "L" else -1
    i0 = IDX[leg + "0"]
    M = qmat(q[i0]); th = np.arctan2(M[1, 0], M[0, 0])
    N = np.array([[np.cos(th), np.sin(th), 0.], [-np.sin(th), np.cos(th), 0.], [0., 0., 1.]]) @ M
    w = lambda a: float((a + np.pi) % (2 * np.pi) - np.pi)      # 0.14.96: 돌림 부호가 뒤집혀 한 바퀴 더 센 값이 나오면(다리를 줄인 말티즈·코카) 발목이 거꾸로 돌았음
    return ('a', float(np.arctan2(N[2, 1], N[1, 1])), float(side * th),
            w(2 * np.arctan2(q[i0 + 1][1], q[i0 + 1][0])), w(2 * np.arctan2(q[i0 + 2][1], q[i0 + 2][0])))


def sploot_mid(u, dleg, sleg, more):
    """엎드림(u=0) ↔ 뒷다리 뻗기(u=1) 사이 u 의 자세. more: 곧게 이은 각에 더할 (앞뒤, 무릎, 발목)"""
    b = np.sin(np.pi * u)
    L = [a + (c - a) * u for a, c in zip(dleg[1:], sleg[1:])]
    L = ('a', L[0] + more[0], L[1], L[2] + more[1], L[3] + more[2])
    return S(SPLOOT, dy=DOWN["dy"] + (SPLOOT["dy"] - DOWN["dy"]) * u + .046 * b, pitch=.245 * b, HL=L, HR=L)


_dl = leg_angles(DOWN, "HL")
SM1 = sploot_mid(.25, _dl, SPLOOT["HL"], (-.2, 1.04, -.94))
SMR = sploot_mid(.5, _dl, SPLOOT["HL"], (0., 1.0, -.39))
SM2 = sploot_mid(.75, _dl, SPLOOT["HL"], (0., .18, -.01))
# 0.13.75: 1.2초는 접고 펴는 게 너무 빨랐음 → 2초
trans("down", "sploot", DOWN, SPLOOT, 2.0, [(.25, SM1), (.5, SMR), (.75, SM2)])
trans("sploot", "down", SPLOOT, DOWN, 2.0, [(.25, SM2), (.5, SMR), (.75, SM1)])
trans("down", "side", DOWN, SIDE, 1.0, [(.5, DOWNR(roll=.7, dy=-.104, dx=-.01))], [(.75, "thump")])
trans("side", "down", SIDE, DOWN, 1.0, [(.5, DOWNR(roll=.7, dy=-.104, dx=-.01))])
trans("down", "curl", DOWN, CURL, 1.4, [(.45, DOWNR(roll=.7, dy=-.104, dx=-.01))])   # 0.13.36: 옆으로 눕기처럼 굴러 누운 뒤 말기
trans("curl", "down", CURL, DOWN, 1.2, [(.55, DOWNR(roll=.7, dy=-.104, dx=-.01))])
trans("side", "belly", SIDE, BELLY, .9, [(.5, S(BELLY, roll=2.2))])
trans("belly", "side", BELLY, SIDE, .8, [(.5, S(SIDE, roll=2.2))])
trans("sit", "beg", SIT, BEG, .6)
trans("beg", "sit", BEG, SIT, .5)
# 0.13.72: 서기(앞다리 IK 값) ↔ 뒷발로 서기(앞다리 직접 각 'a') 사이를 섞으면 lerp 가 반에서 한 장 만에 바꿔(형식이 달라 이어 섞지 못함)
# 일어서는 중간에 앞다리가 툭 튀었음 → 서기·웅크림의 앞다리를 같은 모양의 'a' 값(수치로 맞춘 값)으로 적어 처음부터 끝까지 이어 섞음
FA_ST = ('a', 0, 0, 0, 0)                       # 서기 앞다리와 같음 (오차 0)
FA_CR = ('a', .41, .164, -1.595, 1.185)         # 웅크림 앞다리와 거의 같음
STAND_A = S(STAND, FL=FA_ST, FR=FA_ST)
HIND_MID = S(CROUCH, pitch=-.3, FL=FA_CR, FR=FA_CR)
trans("stand", "hind", STAND_A, HIND, .65, [(.35, HIND_MID)])
trans("hind", "stand", HIND, STAND_A, .55, ev=[(.46, "step")])
trans("stand", "bow", STAND, BOW, .35)
trans("bow", "stand", BOW, STAND, .35)


# ---------------- 걸음 ----------------
def sway(T, duty, offs, bob=0., twist=0., bend=0., nod=0., tail=0., tside=0., lag=.10, spring=True, k2=2):
    """0.14.87 걸음에 맞춰 몸이 마디마다 따로 움직임 (형선님 12/31 '몸통들이 다들 통나무같아 — 그림이 옆으로 움직이는 거처럼').
    전엔 종종걸음에서 엉덩이·가슴·머리·꼬리가 같은 때에 같은 만큼(12mm) 오르내리고 기울기는 1.4° 뿐이라 한 덩어리로 보였음.
    모두 발이 닿는 때(offs·duty)에서 셈 — 걸음마다 때를 따로 적지 않음:
    · 어깨와 엉덩이가 저마다 제 두 발에 맞춰 오르내림 (bob). spring: 종종걸음은 디딘 다리가 눌려 가운데서 가장 낮고, 걷기는 다리를 넘어가며 가장 높음.
      어깨는 엉덩이보다 lag 만큼 늦음 → 등이 앞뒤로 흔들림
    · 디딘 쪽 어깨·엉덩이가 올라가고 든 쪽은 내려감 (twist) — 어깨와 엉덩이가 서로 반대로 비틀림
    · 앞으로 뻗는 다리 쪽 어깨·엉덩이가 앞으로 나감 (bend) — 등이 옆으로 물결침
    · 머리는 가슴을 조금 늦게 따라 끄덕이고(nod) 비틀림·옆 돌림은 목에서 풀어 앞을 봄. 꼬리는 엉덩이보다 늦게, 끝으로 갈수록 더.
    k2: 한 걸음(네 발)에 몇 번 출렁이는지 — 걷기·종종걸음 2, 뛰기 1"""
    sg = -1 if spring else 1
    tdF, tdH = (1 - offs["FL"]) % 1, (1 - offs["HL"]) % 1          # 왼 앞·뒷발이 닿는 때
    mF, mH = tdF + duty / 2, tdH + duty / 2                          # 왼발 디딤 가운데
    span = float(REST[IDX["chest"]][2] - REST[IDX["root"]][2])
    def m(s, t):
        u = t / T; c = lambda k, x: np.cos(2 * np.pi * k * (u - x))
        hF, hH = sg * bob * c(2, mF + lag / 2), sg * bob * .85 * c(2, mH - lag / 2)
        s["dy"] += hH
        p = -(hF - hH) * DYK / span                                    # + 가 앞으로 숙임
        s["pitch"] += p * .55
        rF, rH = twist * c(1, mF), twist * .85 * c(1, mH)
        yF, yH = -bend * c(1, tdF), -bend * c(1, tdH)
        s["roll"] += rH; s["yaw"] += yH
        sp, ch, nk, hd = s["sp"], s["ch"], s["nk"], s["hd"]
        s["sp"] = (sp[0] + p * .25, sp[1] + (yF - yH) * .5, sp[2] + (rF - rH) * .5)
        s["ch"] = (ch[0] + p * .20, ch[1] + (yF - yH) * .5, ch[2] + (rF - rH) * .5)
        n1, n2 = nod * c(k2, mF + lag / 2 + .18 / k2), nod * c(k2, mF + lag / 2 + .30 / k2)
        s["nk"] = (nk[0] + n1 - p * .6, nk[1] - yF * .55, nk[2] - rF * .6)
        s["hd"] = (hd[0] - n2 * .75, hd[1] - yF * .35, hd[2] - rF * .3)
        s["tw"] = [(tail * w * c(k2, mH + (.48 + .10 * k) / k2), tside * w * c(1, tdH + .15 + .06 * k)) for k, w in enumerate((.55, .6, .7, .8))]
        return s
    return m


def gait(T, stride, duty, offs, lift, bob=0., pitchA=0., rollA=0., spineA=0., fp=.55, yawA=0., headA=0., nb=2, wide=0.):
    def m(s, t):
        for leg in LEGS:
            ph = (t / T + offs[leg]) % 1
            base = s[leg]
            if ph < duty:
                z = stride / 2 - stride * ph / duty; y = 0; p = .12 * (ph / duty - .5)
            else:
                u = (ph - duty) / (1 - duty)
                z = -stride / 2 + stride * (.5 - .5 * np.cos(np.pi * u)); y = lift * np.sin(np.pi * u) ** .8
                p = fp * np.sin(2 * np.pi * u) * (1 if u < .5 else .45)
            s[leg] = (base[0] + wide, base[1] + y, base[2] + z, base[3] + p)
        w = 2 * np.pi * t / T
        s["dy"] += bob * np.cos(nb * w)
        s["pitch"] += pitchA * np.sin(w * (nb / 2) + .6)
        s["roll"] += rollA * np.sin(w)
        s["yaw"] += yawA * np.sin(w)
        s["sp"] = (s["sp"][0] + spineA * np.sin(w * (nb / 2)), s["sp"][1] - yawA * 1.5 * np.sin(w), s["sp"][2])
        s["nk"] = (s["nk"][0] - pitchA * .8 * np.sin(w * (nb / 2) + .6), s["nk"][1], s["nk"][2] - rollA * .6 * np.sin(w))
        s["hd"] = (s["hd"][0] + headA * np.sin(nb * w + 1.), s["hd"][1], s["hd"][2])
        return s
    return m


def steps(T, offs, n=1):
    ev = []
    for k in range(n):
        for leg in LEGS:
            ev.append((((1 - offs[leg]) % 1 + k) * T % (T * n), "step"))
    return sorted(ev)


LAT = dict(HL=0, FL=.25, HR=.5, FR=.75)
TROT = dict(FL=0, HR=.03, FR=.5, HL=.53)
GAL = dict(HL=0, HR=.13, FL=.45, FR=.58)   # 0.13.35: 좌우 발 사이를 벌림 (.09 로는 디딘 시간이 짧아지자 두 발로 동시에 뛰는 것처럼 보였음)
BND = dict(HL=0, HR=.03, FL=.45, FR=.48)


def loco(name, base, T, stride, duty, offs, **kw):
    # 0.13.34: 디딘 발이 한 걸음에 쓸고 가는 길(stride)을 다리 길이(성견 10cm)로 닿을 수 있는 만큼으로 — 뛰기는 30cm 를 쓸게 해
    # 발을 땅에 붙이려 몸을 내려(solve) 가슴이 바닥 1.7cm 까지 내려앉은 채 달렸고(종종걸음도 3cm), 너무 접힌 다리가 한 장 만에 뒤집혔음.
    # 0.13.35: 걸음 박자는 예전 그대로(빨라 보였음) 두고 빠르기를 조금 낮춤 (뛰기 3.45→2.0m/s, 종종걸음 1.0→0.9). 걸음은 60장/초 (빠른 걸음의 장 사이가 너무 벌어지지 않게)
    g = gait(T, stride, duty, offs, **{k: v for k, v in kw.items() if k not in ("tag", "extra", "fps", "body")})
    m = chain(g, kw["extra"]) if "extra" in kw else g
    if "body" in kw: m = chain(m, sway(T, duty, offs, **kw["body"]))      # 0.14.87
    clip(name, [(0, base), (T, base)], loop=True, speed=stride * LK / (duty * T), mod=m, events=steps(T, offs), tag="loco", lin=True, fps=kw.get("fps", 60))


# 0.14.87 몸 마디 움직임 세기 (sway): 강아지는 위아래로 통통, 고양이는 위아래는 작고 옆으로 부드럽게
WALK_B = dict(bob=.0022, twist=.035, bend=.045, nod=.030, tail=.05, tside=.10, lag=0., spring=False) if CAT else \
    dict(bob=.0028, twist=.045, bend=.040, nod=.045, tail=.07, tside=.08, lag=0., spring=False)
TROT_B = dict(bob=.0070, twist=.050, bend=.055, nod=.050, tail=.12, tside=.12) if CAT else \
    dict(bob=.0080, twist=.052, bend=.050, nod=.070, tail=.16, tside=.10)
RUN_B = dict(twist=.035, bend=.030, nod=.05, tail=.20, tside=.08, k2=1)       # 뛰기는 등을 접었다 펴는 큰 움직임이 이미 있어 비틀림·머리·꼬리만 더함
loco("walk", S(tail=(.05, 0), wag=.35), .46, .105, .62, LAT, lift=.018, body=WALK_B)
# 제자리에서 몸 돌리기 걸음 (0.10.13): 앞으로 나가는 보폭 없이 앞발은 도는 쪽, 뒷발은 반대쪽으로 한 발씩 옮겨 디딤
# (0.10.12 까지 제자리에서 돌 땐 '걷기' 동작을 틀어 발이 앞뒤로 미끄러지며 스케이트 타듯 돌았음)
# 0.13.45: 디딘 발이 땅에 붙어 있게 — 몸이 PIVOT_W(라디안/초, 앱 Dog.pivotW 와 같은 값)로 도는 만큼 디딘 발이 몸에 대해 반대로 돌아감
# (발 자리 STANCE 를 몸 가운데 둘레로 돌림). 0.13.44 까지는 발을 옆으로 2.2cm 만 옮겨(초당 약 0.9 라디안 몫) 앱이 초당 2.4~2.8 라디안으로 돌리면
# 디딘 발이 3배 넘게 옆으로 미끄러졌음 (돌 때 발 미끄러짐이 가장 심했던 까닭)
# 0.13.81: 2.0 → 3.2 라디안/초, 한 박자 .36 → .44초 — 크게 돌 때 제자리에서 잔걸음을 1.5~2.5초 넘게 굴러(3~4번 동동) 머뭇거려 보였음.
# 발을 덜 자주·크게 옮기며 빨리 돎 (반 바퀴 ≈ 1초)
PIVOT_W = 3.2
def pivot(name, sgn, T=.44):
    duty = .6
    TH = PIVOT_W * duty * T                                           # 디딘 동안 몸이 도는 각
    def rot(v, a):                                                    # 몸 기준 (x 왼쪽, z 앞) 을 a 만큼 (앞→왼쪽이 +)
        c, sn = np.cos(a), np.sin(a)
        return np.array([v[0] * c + v[1] * sn, -v[0] * sn + v[1] * c])
    def m(s, t):
        for leg in LEGS:
            ph = (t / T + LAT[leg]) % 1
            side = 1 if leg[1] == "L" else -1
            p0 = np.array([STANCE[leg][0], STANCE[leg][2]])
            if ph < duty:
                th = sgn * TH * (.5 - ph / duty); y = 0                   # 디딘 발: 몸에 대해 도는 반대쪽으로 (땅에서는 그대로)
            else:
                u = (ph - duty) / (1 - duty)
                th = sgn * TH * (-.5 + (.5 - .5 * np.cos(np.pi * u))); y = .016 * np.sin(np.pi * u) ** .8
            d = rot(p0, th) - p0
            b = s[leg]
            s[leg] = (b[0] + d[0] * side, b[1] + y, b[2] + d[1] / LK, b[3])     # 도는 발 자리는 실제 거리 (LK 로 다시 곱해짐)
        s["sp"] = (s["sp"][0], sgn * .08, s["sp"][2]); s["nk"] = (s["nk"][0], sgn * .18, s["nk"][2])
        return s
    clip(name, [(0, S(wag=.35)), (T, S(wag=.35))], loop=True, speed=0., mod=m, events=steps(T, LAT), tag="loco", lin=True)


pivot("pivot_l", 1); pivot("pivot_r", -1)
loco("walk_sniff", S(pitch=.1, nk=(.75, 0, 0), hd=(.5, 0, 0), tail=(-.2, 0), wag=.25), .56, .085, .66, LAT, lift=.014, body=dict(WALK_B, nod=.02),
     extra=osc("hd", .12, 3.2, idx=1))
loco("walk_senior", S(dy=-.006, pitch=.04, nk=(.22, 0, 0), sp=(.06, 0, 0), tail=(-.7, -.3), wag=.12), .68, .075, .7, LAT, lift=.01, fp=.3, body=dict(WALK_B, bob=.002, nod=.035, tail=.04))
loco("stalk", S(dy=-.035, pitch=.06, nk=(.1, 0, 0), hd=(-.1, 0, 0), tail=(-.6, -.2), wag=.1, ear=(.2, -.1)), 1.1, .07, .78, LAT, lift=.012, rollA=.01)
loco("backup", S(dy=-.008, nk=(-.1, 0, 0), tail=(-.4, 0)), .5, -.06, .64, LAT, lift=.014, bob=.002, rollA=.02)
loco("trot", S(nk=(-.06, 0, 0), tail=(.1, 0), wag=.5), .33, .11, .38, TROT, lift=.024, body=TROT_B)
loco("prance", S(nk=(-.3, 0, 0), hd=(.18, 0, 0), tail=(.25, .1), wag=1, ear=(.2, 0)), .36, .10, .37, TROT, lift=.04, fp=.9, body=dict(TROT_B, twist=.035, bend=.035))
loco("run", S(dy=-.008, nk=(.1, 0, 0), hd=(-.12, 0, 0), tail=(-.5, -.3), ear=(.5, .5), wag=.2), .29, .13, .22, GAL, lift=.03, bob=.014, pitchA=.11, spineA=.22, nb=1, fp=.9, body=RUN_B)
loco("bound", S(nk=(-.1, 0, 0), tail=(.1, 0), ear=(.4, .3), wag=.7), .36, .11, .30, BND, lift=.03, bob=.014, pitchA=.10, spineA=.16, nb=1, fp=.8, body=RUN_B)
loco("toddle", S(dy=-.012, nk=(.1, 0, 0), tail=(-.3, 0), wag=.5), .6, .06, .7, LAT, lift=.012, bob=.004, rollA=.07, yawA=.07, headA=.06, wide=.01,
     extra=chain(osc("roll", .03, .7), osc("yaw", .05, .45, .3)))
loco("crawl", S(NEWBORN, lid=0, dy=-.10,   # 0.14.46 눈은 나이(앱 eyeOpen)가 감김 — 갓난 자세의 lid 1 을 그대로 물려 2~3주(눈 뜬 뒤)에 기면 눈을 감았음
      FL=(.035, .012, .04, -1.2), FR=(.035, .012, .04, -1.2), HL=(.04, .012, .09, -1.2), HR=(.04, .012, .09, -1.2)),
     1.5, .028, .7, LAT, lift=.006, rollA=.06, yawA=.14, wide=0., extra=chain(osc("hd", .25, .66, idx=1), osc("nk", .12, 1.33, idx=0)))
loco("army", S(DOWN, dy=-.096, FL=(.004, .012, .070, -1.45), FR=(.004, .012, .070, -1.45), HL=(.016, .014, .10, -1.3), HR=(.016, .014, .10, -1.3), nk=(-.2, 0, 0), wag=.8, tail=(-.3, 0)), .7, .05, .7, LAT, lift=.008, rollA=.05, yawA=.06)


# 제자리에서 몸을 돌리기 (0.10.13): 몸통 한가운데를 축으로 돌고, 네 발은 땅을 디딘 채로 한 발씩 들어 옮겨 디딤.
# 0.10.12 까지: 뿌리(엉덩이)를 축으로 몸만 돌리고 발 자리는 그대로 둬서 ① 엉덩이·뒷발은 제자리에 박힌 채 머리·앞몸만 360° 빙빙 돌고
# ② 뒷다리가 구부러진 채 제 축으로 비틀려 돌았음 (로봇 다리처럼)
BODY_C = np.array([0., 0., (STANCE["FL"][2] + STANCE["HL"][2]) / 2])
STEP_ORDER = dict(FL=0., HR=.25, FR=.5, HL=.75)


# 0.14.34: 몸이 돌면 디딘 발은 다음 걸음까지 (발과 몸 가운데 사이 거리 × 돈 각)만큼 몸에서 어긋남. 다리가 짧고 몸이 긴 닥스훈트(엉덩이 높이 / 몸 반 길이
# 0.93, 말티즈 1.46 · 페르시안 1.43)는 같은 걸음 주기면 어긋남이 다리 길이에 견줘 커서 다리가 닿지 않아 몸이 주저앉고 발목이 꺾임 →
# 걸음 주기를 이 비율만큼 줄임(잦은 잔걸음, 실제 다리 짧은 개처럼). 비율이 1.43 이상인 종(말티즈·코카·고양이 셋)은 그대로
# 0.14.43b: 기준 1.43 → 1.52 — 벵갈을 사진대로 늘리고 서 있는 다리를 사진 각으로 펴자(다리에 남는 여유가 줄어) 뒤돌기에서 몸이 3.07cm 주저앉음
# (검사 AnimTwistTests 3cm). 모든 종이 같은 식으로 조금 더 잦은 잔걸음 (말티즈·코카 .96, 고양이 셋 .95, 닥스 .54)
STEP_K = min(1., (REST[IDX["HL0"]][1] / ((STANCE["FL"][2] - STANCE["HL"][2]) / 2)) / 1.52)


def plant_turn(yaw_fn, T, P, lift=.022):
    """yaw_fn(t): 몸이 바라보는 쪽 (0 → 끝). P: 한 발이 한 번 옮겨 디디는 주기. 발은 디딘 자리에 머물다가 차례가 되면 들어서
    몸이 조금 뒤 바라볼 쪽으로 미리 옮겨 디딤 (몸이 따라옴)"""
    P = P * STEP_K
    r0 = REST[IDX["root"]]
    def foot_yaw(t, leg):
        off = STEP_ORDER[leg]
        x = t / P - off
        n = np.floor(x); u = x - n
        # k 번째 걸음으로 디딜 곳: 발을 내려놓는 때(.5P)보다 반 걸음(.5P) 뒤 몸이 바라볼 쪽 → 디딘 동안 몸이 발 위를 지나가
        # 발과 몸 사이 비틀림이 ±반 걸음 몫으로 고르게 (0.10.13 은 .75 라 한쪽으로 치우쳐 더 비틀렸음)
        tgt = lambda k: yaw_fn((k + off + 1.0) * P)
        prev = tgt(n - 1) if n >= 0 else yaw_fn(0)
        if n < 0: return yaw_fn(0), 0.
        if u < .5:
            k = ease(u / .5)
            return prev + (tgt(n) - prev) * k, lift * np.sin(np.pi * u / .5) * (1 if abs(tgt(n) - prev) > 1e-3 else 0)
        return tgt(n), 0.
    def m(s, t):
        y = yaw_fn(t)
        Ry = qmat(qeuler(0, y, 0))
        c = BODY_C
        nr = c + Ry @ (np.array([r0[0], 0, r0[2]]) - c)
        s["dx"] += nr[0] - r0[0]; s["dz"] += nr[2] - r0[2]
        s["yaw"] = y
        for leg in LEGS:
            side = 1 if leg[1] == "L" else -1
            fy, h = foot_yaw(t, leg)
            # 0.14.34 (형선님 12/21 2번 — 닥스훈트만 빙글 돌 때 발목이 여전히 가늘어짐): solve 는 발 앞뒤 값(v[2])에 다리 길이 비율 LK 를 곱함
            # (걸음 보폭을 다리 길이에 맞추려고 — 닥스훈트만 0.71, 다른 종 1). 여기서 몸을 돌린 발 자리는 실제 자리라 LK 를 빼고 적어야 하는데 그대로 적어,
            # 닥스훈트는 돌아간 발이 앞뒤로만 71% 로 줄어 다리가 닿지 않고 몸이 4~5cm 주저앉으며 발목·손목이 90~105° 꺾였음 (말티즈 32~40°)
            st = STANCE[leg] + np.array([side * s[leg][0], 0, s[leg][2] * LK])
            w = c + qmat(qeuler(0, fy, 0)) @ (st - c)
            v = s[leg]
            s[leg] = ((w[0] - STANCE[leg][0]) * side, v[1] + h, (w[2] - STANCE[leg][2]) / LK, v[3] - .25 * np.sin(np.pi * min(1, h / max(1e-6, lift))))
            # 0.14.33: 디딘 발이 보는 쪽 (solve 가 어깨·골반이 보는 쪽과 섞음). 전엔 발이 늘 동작 처음 쪽(0°)을 봐 돌아서기·빙글 돌기에서 발목이 180° 비틀렸음
            s[leg + "_fy"] = fy
        return s
    return m


def turn(name, ang):
    # 0.10.14: 한 걸음에 몸이 40° 넘게 돌지 않게 (전에는 90° 를 0.55초 두 걸음에 돌아 디딘 다리가 크게 비틀렸음)
    P = .26
    T = abs(ang) * .55 + .1
    yaw_fn = lambda t: ang * ease(min(1, max(0, t / T)))
    m0 = plant_turn(yaw_fn, T, P, lift=.018)
    def m(s, t):
        s = m0(s, t)
        k = np.sin(np.pi * min(1, t / T))
        s["nk"] = (0, ang * .25 * (1 - ease(min(1, t / T))), 0); s["sp"] = (0, -ang * .1 * k * STEP_K, 0)
        return s
    D_ = T + P * 1.6                                              # 몸이 다 돈 뒤 남은 발을 마저 디딤
    clip(name, [(0, STAND), (D_, STAND)], mod=m, events=[(P * (i + .45), "step") for i in range(int(D_ / P * 2))], tag="turn", lin=True)


turn("turn_l", np.pi / 2); turn("turn_r", -np.pi / 2); turn("turn_back", np.pi)


# ---------------- 서서 하는 동작 ----------------
# 0.10.14: 털기를 초당 7.5~8번으로 흔들었더니 앱이 몸을 다시 그리는 빠르기(초당 수십 번, 일정하지 않음)와 맞물려
# 머리·몸·다리가 한쪽으로 빙글빙글 도는 것처럼 보였음(마차 바퀴 착시). 화면에서 흔들림으로 읽히는 초당 4번 안쪽으로 — 다른 흔들기도 같음
def shake_mod(amp=.22, f=4.0, dur=1.3):
    def m(s, t):
        k = np.sin(np.pi * min(1, t / dur)) ** .7
        a = amp * k * np.sin(2 * np.pi * f * t)
        s["roll"] += a * .35; s["sp"] = (s["sp"][0], 0, a * .8); s["ch"] = (s["ch"][0], 0, a * 1.2 * np.sin(2 * np.pi * f * t + .8) / max(1e-3, abs(np.sin(2 * np.pi * f * t)) + .3))
        s["hd"] = (s["hd"][0], 0, 1.6 * amp * k * np.sin(2 * np.pi * f * t + 1.2)); s["ear"] = (.9 * k, 0); s["lid"] = .8 * k; s["tail"] = (s["tail"][0], s["tail"][1])
        return s
    return m


clip("shake", [(0, STAND), (.15, S(dy=-.008, FL=(.012, 0, 0, 0), FR=(.012, 0, 0, 0), HL=(.012, 0, 0, 0), HR=(.012, 0, 0, 0))), (1.3, S(dy=-.008, FL=(.012, 0, 0, 0), FR=(.012, 0, 0, 0), HL=(.012, 0, 0, 0), HR=(.012, 0, 0, 0))), (1.6, STAND)],
     mod=shake_mod(), events=[(.2, "shake")], tag="act")
clip("shake_sit", [(0, SIT), (1.3, SIT), (1.5, SIT)], mod=shake_mod(.18, 4.0, 1.3), events=[(.1, "shake")], tag="act")
seq("stretch_front", [(0, STAND), (.7, S(BOW, pitch=.5, wag=.2, nk=(-.6, 0, 0), FL=(.0, .014, .13, -1.35), FR=(.0, .014, .13, -1.35), jaw=.0)), (1.2, S(BOW, pitch=.52, wag=.2, nk=(-.7, 0, 0), jaw=.5, lid=.9, FL=(.0, .014, .135, -1.35), FR=(.0, .014, .135, -1.35))), (.6, STAND)], tag="act")
seq("stretch_back", [(0, STAND), (.7, S(pitch=-.22, dz=.04, dy=-.004, nk=(-.3, 0, 0), HL=(0, .0, -.075, .75), HR=(0, 0, -.06, .5), tail=(-.6, -.3))), (.9, S(pitch=-.25, dz=.045, nk=(-.4, 0, 0), HL=(0, .008, -.085, .9), HR=(0, 0, -.06, .5), tail=(-.6, -.3))), (.5, STAND)], tag="act")
clip("bow_wiggle", [(0, BOW), (1.6, BOW)], loop=True, mod=chain(osc("sp", .14, 3.2, idx=1), osc("yaw", .05, 3.2, .25), osc("hd", .12, 1.6, idx=2)), tag="act")
# 0.13.45: 몸이 앞으로 나가는 것(옛 dz .06→.12)은 앱이 실제 자리로 옮김(Dog 덮치기 — 뛰어오르는 .38~.56초 동안). 동작 안에서 몸을 12cm 내밀었다가
# 끝나며 선 자세로 되돌아가, 30cm 쯤 뛰는 것처럼 보이고는 몸이 뒤로 미끄러져 5cm 앞에 내려앉았음 → 동작은 제자리 기준(발 자리도 몸 기준으로 그만큼 뺌)
seq("pounce", [(0, CROUCH), (.22, S(CROUCH, dy=-.055, pitch=.12, wag=.8)), (.16, S(dy=.05, pitch=-.3, FL=(0, .07, .02, -.5), FR=(0, .07, .02, -.5), HL=(0, .02, -.10, .6), HR=(0, .02, -.10, .6), ear=(.5, .4))),
               (.16, S(dy=.01, pitch=.35, FL=(0, 0, .02, -.1), FR=(0, 0, .02, -.1), HL=(0, .04, -.10, .5), HR=(0, .04, -.10, .5))), (.18, S(BOW, HL=(0, 0, 0, 0), HR=(0, 0, 0, 0), FL=(.012, .014, .10, -1.3), FR=(.012, .014, .10, -1.3)))],
    events=[(.38, "step"), (.56, "thump")], speed=0, tag="act")
seq("hop", [(0, STAND), (.14, S(CROUCH, dy=-.03)), (.14, S(dy=.05, FL=(0, .03, 0, .3), FR=(0, .03, 0, .3), HL=(0, .035, 0, .4), HR=(0, .035, 0, .4), ear=(.5, 0))), (.16, S(CROUCH, dy=-.02)), (.14, STAND)], events=[(.42, "step")], tag="act")
# 0.13.46: 뛰어오르기·내리기의 몸 높이·앞으로 나감은 앱이 실제 자리로 옮김(Dog 높은 곳 오르기 .3~.7초). 동작에도 20cm 올리기·14cm 내밀기가 있어
# 둘이 겹쳐 너무 높이 확 솟았다가 동작이 끝나며 몸이 툭 떨어져 급히 착지하는 것처럼 보였음 → 동작은 제자리 기준 (도약 때 몸 펴기 3cm 만)
# 0.13.81: 뛰기 전 웅크려 힘 모으기·내려앉은 뒤 웅크려 힘 죽이기 — 전엔 웅크림이 짧고 얕아(0.2초, 6cm) 내려앉을 땐 아예 없어,
# 그 모습 그대로 쓱 올라가고 내려오는 가벼운 느낌이었음. (앱: 오르기 몸 옮김 .34~.78초, 내리기 .36초부터 떨어짐 — Dog 와 맞춤)
# 오르기: 엉덩이를 낮춰 뒷다리에 힘(.3초) → 폭발하듯 펴며 앞발 뻗음 → 공중에서 뒷다리 끌어올림 → 앞발부터 닿고 → 깊게 웅크려 받음 → 일어섬
seq("jump_up", [(0, STAND), (.30, S(CROUCH, dy=-.085, pitch=-.14, nk=(-.45, 0, 0), hd=(.1, 0, 0), HL=(.01, 0, .035, 0), HR=(.01, 0, .035, 0))),
               (.12, S(dy=.04, pitch=-.8, FL=('a', -1.0, .05, 1.2, .6), FR=('a', -1.0, .05, 1.2, .6), HL=(0, .03, -.08, .9), HR=(0, .03, -.08, .9), ear=(.4, .4))),
               (.22, S(dy=.03, pitch=-.25, FL=('a', -.7, .05, .6, .2), FR=('a', -.7, .05, .6, .2), HL=('a', .2, .1, -1.2, .4), HR=('a', .2, .1, -1.2, .4))),
               (.14, S(CROUCH, dy=-.045, pitch=.12, nk=(-.2, 0, 0))),
               (.20, S(CROUCH, dy=-.075, pitch=.04, nk=(-.3, 0, 0), HL=(.01, 0, .03, 0), HR=(.01, 0, .03, 0))),
               (.22, STAND)], events=[(.3, "step"), (.78, "thump"), (.98, "step")], tag="jump")
# 내리기: 내려다보며 앞으로 숙이고 뒷다리에 힘(.25초) → 밀어 나감 → 공중 → 앞발부터 닿고 → 깊게 웅크려 받음 → 일어섬
seq("jump_down", [(0, STAND), (.25, S(CROUCH, pitch=.38, dy=-.06, nk=(-.4, 0, 0), FL=(0, 0, .03, 0), FR=(0, 0, .03, 0), HL=(.01, 0, .03, 0), HR=(.01, 0, .03, 0))),
                  (.15, S(pitch=.55, dy=.02, FL=('a', -1.0, .05, .4, .2), FR=('a', -1.0, .05, .4, .2), HL=(0, .02, -.06, .8), HR=(0, .02, -.06, .8), ear=(.6, 0))),
                  (.20, S(pitch=.3, dy=-.02, nk=(-.3, 0, 0), HL=('a', .3, .1, -1.0, .4), HR=('a', .3, .1, -1.0, .4))),
                  (.14, S(CROUCH, pitch=.25, dy=-.05, nk=(-.35, 0, 0))),
                  (.22, S(CROUCH, pitch=.06, dy=-.08, nk=(-.25, 0, 0), HL=(.01, 0, .03, 0), HR=(.01, 0, .03, 0))),
                  (.24, STAND)], events=[(.74, "thump"), (.96, "step")], tag="jump")
# 0.13.83 계단 한 칸 (14cm) 디뎌 오르내리기 — 뛰어오르기처럼 깊게 웅크리지 않고, 앞발을 윗칸에 올린 뒤 뒷발로 밀어 올라섬 (.55초).
# 앱(Dog.playHop): 몸 옮김 .10~.32초, .55초에 끝
seq("step_up", [(0, STAND), (.10, S(dy=-.025, pitch=.06, nk=(-.15, 0, 0), HL=(.005, 0, .02, 0), HR=(.005, 0, .02, 0))),
                (.12, S(dy=.0, pitch=-.38, FL=('a', -.55, .05, .5, .3), FR=('a', -.3, .05, .3, .2), nk=(-.25, 0, 0))),
                (.12, S(dy=.01, pitch=-.12, HL=(0, .02, -.05, .5), HR=(0, .02, -.05, .5))),
                (.21, STAND)], events=[(.22, "step"), (.34, "step")], tag="jump")
seq("step_down", [(0, STAND), (.10, S(pitch=.22, dy=-.015, nk=(-.3, 0, 0), HL=(.005, 0, .02, 0), HR=(.005, 0, .02, 0))),
                  (.12, S(pitch=.38, dy=-.01, FL=('a', -.5, .05, .2, .1), FR=('a', -.3, .05, .1, .1), nk=(-.35, 0, 0))),
                  (.12, S(pitch=.12, dy=-.02, HL=('a', .2, .1, -.5, .2), HR=('a', .1, .1, -.3, .2))),
                  (.21, STAND)], events=[(.22, "step"), (.34, "step")], tag="jump")
def _gj(s, t): return dict(s, dy=s["dy"] + .03 * abs(np.sin(np.pi * t / .3)), FL=('a', -.7 + .5 * np.sin(2 * np.pi * t / .3), .05, 1.2, .8), FR=('a', -.7 + .5 * np.sin(2 * np.pi * t / .3 + 2.2), .05, 1.2, .8))
clip("greet_jump", [(0, HIND), (.9, HIND)], loop=True, mod=chain(_gj, osc("sp", .08, 3.3, idx=1)),
     events=[(.3, "step"), (.6, "step"), (.89, "step")], tag="act")
# 0.13.72: 서기 → 뒷발로 서서 반기기 사이 이음 (stand>hind 와 같은 길: 웅크렸다 일어섬). 전엔 0.3초 섞기로 몸이 83° 곧장 젖혀지며
# 뒷다리가 바닥을 뚫었다 튀어 끊기듯 일어섰음. 앱(DogAnimator.hold/stop)이 이 이음이 있으면 먼저 틂
GJ0 = _gj(HIND, 0)
trans("stand", "greet_jump", STAND_A, GJ0, .65, [(.35, HIND_MID)])
trans("greet_jump", "stand", GJ0, STAND_A, .55, ev=[(.46, "step")])
clip("hind_paw", [(0, HIND), (1.2, HIND)], loop=True, mod=lambda s, t: dict(s, FL=('a', -.9 + .45 * np.sin(2 * np.pi * t / .4), .05, 1.2, .8), FR=('a', -.9 + .45 * np.sin(2 * np.pi * t / .4 + np.pi), .05, 1.2, .8), dx=.006 * np.sin(2 * np.pi * t / 1.2)), tag="act")
clip("dig", [(0, S(BOW, pitch=.3, wag=.5, nk=(.2, 0, 0), hd=(.3, 0, 0))), (1.2, S(BOW, pitch=.3, wag=.5, nk=(.2, 0, 0), hd=(.3, 0, 0)))], loop=True,
     mod=lambda s, t: dict(s, FL=(.0, .02 + .02 * max(0, np.sin(2 * np.pi * t / .24)), .05 + .04 * np.cos(2 * np.pi * t / .24), -.6), FR=(.0, .02 + .02 * max(0, np.sin(2 * np.pi * t / .24 + np.pi)), .05 + .04 * np.cos(2 * np.pi * t / .24 + np.pi), -.6)),
     events=[(i * .12, "scratch") for i in range(10)], tag="act")
hold("sniff_ground", S(pitch=.12, nk=(.85, 0, 0), hd=(.55, 0, 0), tail=(-.2, 0), wag=.3), 2.4, mod=chain(osc("hd", .16, 1.25, idx=1), osc("nk", .05, 3.3, idx=0), osc("dz", .004, .8)), events=[(.3, "sniff"), (1.1, "sniff"), (1.9, "sniff")], tag="act")
# 0.13.96 바구니에 고개 넣기: 앞가슴을 바구니 벽에 대고 목을 앞으로 길게 빼 벽 너머로 넘긴 뒤 코를 바구니 바닥 쪽으로 (머리는 말아 넣지 않음 —
# sniff_ground·pick_up 처럼 머리를 말면 입이 가슴 밑으로 와 벽 너머에 닿지 않음). 앱이 입 높이를 장난감까지 더 숙임(dip) — 머리·목이 벽에 닿으면 멈춤
hold("box_reach", S(pitch=.25, dy=-.01, nk=(.7, 0, 0), hd=(0., 0, 0), raw=1, tail=(-.1, 0), wag=.3) if CAT else S(pitch=.15, dy=-.025, nk=(1.0, 0, 0), hd=(.05, 0, 0), tail=(-.1, 0), wag=.3),
     2.0, mod=osc("nk", .03, 1.6, idx=0), events=[(.5, "sniff"), (1.4, "sniff")], tag="act")
# 0.13.98 바구니 안쪽 멀리: 가슴을 벽에 댄 채 목을 앞으로 길게 뻗고 머리는 들어(코가 앞을 향함) 벽에서 5~7cm 안쪽 장난감까지 — 뼈로 잰 자세
hold("box_far", S(pitch=.3, dy=-.02, nk=(.4, 0, 0), hd=(-.35, 0, 0), tail=(-.1, 0), wag=.3) if CAT else S(pitch=.3, dy=-.02, nk=(.6, 0, 0), hd=(-.35, 0, 0), tail=(-.1, 0), wag=.3),
     2.0, mod=osc("nk", .025, 1.6, idx=0), events=[(.6, "sniff")], tag="act")
EAT = S(pitch=.1, nk=(.8, 0, 0), hd=(.42, 0, 0), tail=(-.1, 0), wag=.5)
# 0.12.8: 먹는 모습이 소리 말고는 거의 안 보였음(고개 끄덕임 ±5°·하나뿐이라 그릇 테두리·볼 털에 가려짐) →
# 한 입마다 고개를 크게 숙였다 들고(±9°, 목도 함께), 씹을 땐 고개를 옆으로 기울이며(어금니 쪽으로 씹음) 귀·꼬리도 따라 움직임
hold("eat", EAT, 1.6, mod=chain(osc("hd", .16, 1.875, idx=0), osc("nk", .06, 1.875, .1, idx=0), osc("hd", .11, .625, idx=2), osc("jaw", .34, 3.75, .25),
                                lambda s, t: dict(s, jaw=abs(s["jaw"])), osc("dz", .004, 1.875, .3), osc("ear", .08, .625, idx=0)),
     events=[(.0, "chomp"), (.533, "chomp"), (1.067, "chomp")], tag="act")
# 몇 입 먹고 고개를 들어 씹기 / 물 마시다 고개 들고 입맛 다시기 (0.10.0)
seq("eat_lift", [(0, EAT), (.35, S(nk=(.15, 0, 0), hd=(.12, 0, 0), wag=.5, jaw=.1)), (1.0, S(nk=(.12, 0, 0), hd=(.15, 0, 0), wag=.5, jaw=.1)), (.4, EAT)],
    mod=lambda s, t: dict(s, jaw=s["jaw"] + (abs(.22 * np.sin(2 * np.pi * 3.2 * t)) if .35 < t < 1.35 else 0)), events=[(.45, "chew"), (.75, "chew"), (1.05, "chew")], tag="act")
seq("drink_lift", [(0, S(EAT, nk=(.86, 0, 0), wag=.2)), (.3, S(nk=(.2, 0, 0), hd=(.15, 0, 0), wag=.3)), (.7, S(nk=(.2, 0, 0), hd=(.15, 0, 0), wag=.3)), (.35, S(EAT, nk=(.86, 0, 0), wag=.2))],
    mod=lambda s, t: dict(s, tongue=(.9 if .45 < t < .65 else 0), jaw=(.12 if .45 < t < .65 else 0)), events=[(.5, "lick")], tag="act")
# 장난감 물기·내려놓기: 고개를 바닥까지 숙여 입을 벌렸다 다물고 듦 / 숙여서 입을 벌려 놓음
# 0.14.11 (27) 물기: 목을 앞아래로 뻗고 머리는 조금 들어(코가 앞아래) 몸 앞 바닥에 입이 닿게 — box_reach·box_far 와 같은 꼴. 전엔 머리를
# 가슴 쪽으로 말아(목 1.12·머리 .55) 입이 몸 가운데 앞 8~11cm·바닥 위 8cm 에 왔는데, 장난감과 부딪히는 몸 상자 앞끝은 15cm 라 상자 앞에 놓인
# 공에 입이 닿을 수 없었음(시뮬레이션 물어 오기 12번 중 0~2번). 뼈로 잰 입: 말티즈 앞 17.7cm·바닥 위 4.4cm, 고양이 15.6·3.5cm (숙임 0)
seq("pick_up", [(0, STAND), (.3, S(pitch=.2, dy=-.03, dz=.02, nk=(.9, 0, 0), hd=(-.1, 0, 0), jaw=.38, wag=.6)), (.08, S(pitch=.2, dy=-.03, dz=.02, nk=(.9, 0, 0), hd=(-.1, 0, 0), jaw=.2, wag=.6)), (.37, S(jaw=.22, wag=.7))], tag="act")
seq("drop_toy", [(0, S(jaw=.22)), (.32, S(pitch=.12, nk=(.95, 0, 0), hd=(.5, 0, 0), jaw=.22)), (.1, S(pitch=.12, nk=(.95, 0, 0), hd=(.5, 0, 0), jaw=.45)), (.38, STAND)], tag="act")
# 0.12.8: 혀로 떠 마실 때마다 고개가 까딱(±6°)하고 혀가 더 나왔다 들어감 — 예전엔 ±1.7° 라 가만히 있는 것처럼 보였음
hold("drink", S(EAT, nk=(.86, 0, 0), wag=.2), 1.2, mod=lambda s, t: dict(s, jaw=.22 + .08 * max(0, np.sin(2 * np.pi * t / .3)), tongue=.55 + .45 * np.sin(2 * np.pi * t / .3),
     hd=(s["hd"][0] + .10 * np.sin(2 * np.pi * t / .3), 0, 0), nk=(s["nk"][0] + .03 * np.sin(2 * np.pi * t / .3 - .6), 0, 0)), events=[(.075 + i * .3, "lap") for i in range(4)], tag="act")
hold("pee_squat", S(dy=-.045, pitch=-.28, dz=.01, nk=(-.1, 0, 0), tail=(.35, 0), wag=0, HL=(.03, 0, .02, -.3), HR=(.03, 0, .02, -.3)), 2.0, tag="act")
hold("pee_leg", S(roll=-.12, yaw=.0, tail=(.2, 0), wag=0, HL=('a', -.5, 1.0, -.9, .3)), 2.0, tag="act")
hold("poop", S(dy=-.04, pitch=-.42, dz=.03, sp=(.45, 0, 0), ch=(.2, 0, 0), nk=(-.2, 0, 0), tail=(.5, .2), wag=0, HL=(.03, 0, .06, -.4), HR=(.03, 0, .06, -.4), ear=(.2, .2)), 2.0, mod=osc("dy", .003, 1.), tag="act")
clip("kick_back", [(0, STAND), (1.2, STAND)], mod=lambda s, t: dict(s, HL=(0, .02 * max(0, np.sin(2 * np.pi * t / .3)), -.05 * np.sin(2 * np.pi * t / .3) ** 2, .5 * max(0, np.sin(2 * np.pi * t / .3))),
     HR=(0, .02 * max(0, np.sin(2 * np.pi * t / .3 + np.pi)), -.05 * np.sin(2 * np.pi * t / .3 + np.pi) ** 2, .5 * max(0, np.sin(2 * np.pi * t / .3 + np.pi))), tail=(.2, 0)), events=[(i * .15 + .07, "scratch") for i in range(8)], tag="act")
seq("startle", [(0, STAND), (.1, S(dy=.02, dz=-.03, pitch=-.1, nk=(-.3, 0, 0), ear=(.5, -.2), tail=(-.8, -.4), wag=0)), (.15, S(CROUCH, dz=-.06, nk=(-.25, 0, 0), ear=(.3, .3), tail=(-1.2, -.6), wag=0)), (.6, S(CROUCH, dy=-.02, dz=-.06, tail=(-.9, -.4), wag=0)), (.4, STAND)], events=[(.25, "step")], tag="act")
hold("cower", S(dy=-.05, pitch=.05, nk=(.25, 0, 0), hd=(-.25, 0, 0), ear=(.1, .5), tail=(-2.3, -.6), wag=.05, lid=.2), 2.0, mod=osc("dy", .0015, 9), tag="act")
hold("alert", S(dy=.004, nk=(-.3, 0, 0), hd=(.2, 0, 0), ear=(.35, -.2), tail=(.3, .15), wag=.05), 2.0, tag="act")
seq("bark_body", [(0, STAND), (.08, S(dz=.012, pitch=-.05, FL=(0, .012, .01, 0), FR=(0, .012, .01, 0), tail=(.25, 0))), (.1, S(dz=.004)), (.2, STAND)], events=[(.1, "step")], tag="act")
seq("paw_at", [(0, STAND), (.2, S(roll=.06, FR=(.0, .06, .06, -.7))), (.14, S(roll=.06, FR=(.0, .02, .10, -.2))), (.14, S(roll=.06, FR=(0, .06, .06, -.7))), (.14, S(roll=.06, FR=(0, .02, .10, -.2))), (.2, STAND)], events=[(.34, "pat"), (.62, "pat")], tag="act")
seq("nose_push", [(0, STAND), (.25, S(pitch=.12, nk=(.8, 0, 0), hd=(.3, 0, 0))), (.12, S(pitch=.14, dz=.02, nk=(.7, 0, 0), hd=(.1, 0, 0))), (.3, STAND)], events=[(.37, "pat")], tag="act")
clip("shake_toy", [(0, S(nk=(.2, 0, 0), jaw=.25, ear=(.5, 0), wag=.8)), (1.2, S(nk=(.2, 0, 0), jaw=.25, ear=(.5, 0), wag=.8))], loop=True, mod=chain(osc("nk", .3, 2.5, idx=1), osc("hd", .3, 2.5, .2, idx=2), osc("ch", .08, 2.5, .4, idx=1)), events=[(.0, "shake")], tag="act")
clip("tug", [(0, S(CROUCH, dz=-.03, pitch=-.12, nk=(.15, 0, 0), jaw=.22, wag=.6, tail=(.1, 0))), (1.0, S(CROUCH, dz=-.03, pitch=-.12, nk=(.15, 0, 0), jaw=.22, wag=.6, tail=(.1, 0)))], loop=True, mod=chain(osc("dz", .012, 3), osc("nk", .22, 4, idx=1), osc("hd", .2, 4, .25, idx=2)), tag="act")
clip("wiggle", [(0, S(wag=1)), (1.2, S(wag=1))], loop=True, mod=chain(osc("sp", .2, 3.3, idx=1), osc("yaw", .07, 3.3, .5), osc("ch", .1, 3.3, .25, idx=1), osc("hd", .1, 3.3, idx=2)), tag="act")
seq("look_back", [(0, STAND), (.4, S(sp=(0, .25, 0), ch=(0, .3, 0), nk=(0, .8, 0), hd=(0, .7, 0))), (.9, S(sp=(0, .25, 0), ch=(0, .3, 0), nk=(0, .8, 0), hd=(0, .7, .1))), (.4, STAND)], tag="act")


def spin(name, sgn):
    # 제자리에서 한 바퀴 (꼬리 쫓기·볼일 전 맴돌기·'돌아' 재주): 몸 한가운데를 축으로 2.6초에 한 바퀴,
    # 네 발로 잔걸음으로 돌듯 (한 발이 한 바퀴에 10번 옮겨 디딤). 고개는 도는 쪽으로 조금 앞서 봄
    # 0.10.13 은 1.8초에 5걸음이라 디딘 발 위로 몸이 한 걸음에 75° 가까이 돌아, 다리가 엉덩이를 축으로 크게 비틀려 빙글 돌았음
    T = 2.6
    P = T / 10
    yaw_fn = lambda t: sgn * 2 * np.pi * ease(min(1, max(0, t / T))) ** 1 if t < T else sgn * 2 * np.pi
    lin_yaw = lambda t: sgn * 2 * np.pi * (min(1, max(0, t / T)) * .9 + .1 * ease(min(1, max(0, t / T))))
    m0 = plant_turn(lin_yaw, T, P, lift=.024)
    def m(s, t):
        s = m0(s, t)
        k = np.sin(np.pi * min(1, t / T)) ** .5
        s["sp"] = (0, sgn * .22 * k, 0); s["ch"] = (0, sgn * .14 * k, 0); s["nk"] = (.08, sgn * .35 * k, 0); s["hd"] = (.08, sgn * .2 * k, 0)
        return s
    D_ = T + P * 1.6
    clip(name, [(0, S(wag=.6)), (D_, S(wag=.6))], mod=m, events=[(P * (i + .45), "step") for i in range(int(D_ / P * 2))], tag="act", lin=True)


spin("spin_l", 1); spin("spin_r", -1)
# 강아지 (3~7주): 비틀거림·넘어짐
seq("wobble", [(0, S(dy=-.012, wag=.4)), (.5, S(dy=-.014, roll=.12, yaw=.08, FL=(.012, 0, 0, 0), HR=(.012, 0, 0, 0))), (.5, S(dy=-.012, roll=-.1, yaw=-.06, FR=(.014, 0, .01, 0))), (.5, S(dy=-.012, wag=.4))], loop=True, tag="pup")
seq("tumble", [(0, S(dy=-.012)), (.25, S(dy=-.03, pitch=.3, roll=.15, FL=(.02, 0, -.02, 0), FR=(0, .01, .03, -.4))), (.3, DOWNR(roll=.9, pitch=.2, dy=-.10, dx=-.02, FL=(.004, .012, .070, -1.45), FR=(.004, .012, .070, -1.45))), (.35, S(SIDE, roll=1.5)), (.5, S(SIDE)), (.5, DOWNR(roll=.7, dy=-.104, dx=-.01)), (.3, DOWN), (.45, S(dy=-.012))], events=[(.5, "thump")], tag="pup")   # 0.13.39: 옆으로 누운 데서 바로 엎드리며(고양이) 들린 뒷발이 배 밑을 가로질러 배 속을 지나갔음 → 옆으로 눕기→엎드리기와 같은 길로 엎드렸다 일어섬
seq("plop", [(0, S(dy=-.012)), (.35, S(SIT, dy=-.08, roll=.1)), (.2, S(SIT, dy=-.092, roll=.14, nk=(.3, 0, 0))), (.6, S(SIT, roll=.12))], events=[(.5, "thump")], tag="pup")
# 갓난 강아지 (0~2주): 눈 감고 꼬물거림
hold("nb_squirm", NEWBORN, 2.4, mod=chain(osc("yaw", .12, .42), osc("hd", .35, .83, idx=1), osc("nk", .15, 1.25, idx=0), osc("roll", .06, .6, .3),
     lambda s, t: dict(s, FL=('a', -.9 + .3 * np.sin(2 * np.pi * t / 1.2), .7, .9, .2), HR=('a', 1.0 + .25 * np.sin(2 * np.pi * t / 1.2 + 1), .6, -.6, .5))), tag="nb")
hold("nb_root", S(NEWBORN, nk=(-.1, 0, 0), hd=(-.1, 0, 0)), 1.6, mod=chain(osc("hd", .45, 1.25, idx=1), osc("nk", .22, 2.5, idx=0), osc("jaw", .06, 5)), tag="nb")
hold("nb_nurse", S(NEWBORN, nk=(-.35, 0, 0), hd=(-.3, 0, 0), jaw=.1), 1.2, mod=chain(osc("nk", .05, 3.33, idx=0), lambda s, t: dict(s, jaw=.08 + .05 * np.sin(2 * np.pi * t / .3),
     FL=('a', -.9 + .35 * np.sin(2 * np.pi * t / .6), .6, .9, .2), FR=('a', -.9 + .35 * np.sin(2 * np.pi * t / .6 + np.pi), .6, .9, .2))), events=[(i * .3, "suck") for i in range(4)], tag="nb")
# 갓난 강아지 잠: 옆으로 완전히 누워 몸 옆면이 바닥에 닿음 (0.4.0 까지: 엎드린 자세를 0.5만 굴려 몸 반쪽·뒷다리가 공중에 뜸)
NB_SLEEP = S(SIDE, dy=-.112, lid=1, wag=0, tail=(-.4, 0), nk=(.2, 0, -.12), hd=(.15, 0, -.05),
             FL=('a', -.6, .10, .45, .35), FR=('a', -.45, -.18, .6, .35), HL=('a', -.35, .10, .45, -.1), HR=('a', -.25, -.18, .55, -.1))
hold("nb_sleep", NB_SLEEP, 4.0, mod=lambda s, t: dict(s, HL=('a', -.35 + (.22 * np.sin(2 * np.pi * t / .25) if 1.2 < t < 1.7 else 0), .10, .45, -.1), jaw=(.06 if 2.6 < t < 2.9 else 0)), tag="nb")
# 노견
seq("senior_rise", [(0, DOWN), (.9, S(DOWN, dy=-.085, pitch=-.25, FL=(0, 0, .03, 0), FR=(0, 0, .03, 0))), (.7, S(DOWN, dy=-.08, pitch=-.3, FL=(0, 0, .02, 0), FR=(0, 0, .02, 0))), (1.0, S(dy=-.03, pitch=.1, HL=(0, 0, .03, 0), HR=(.01, 0, .02, 0))), (.6, S(dy=-.006, nk=(.2, 0, 0)))], tag="senior")
seq("senior_down", [(0, STAND), (.8, S(dy=-.03, pitch=.15, nk=(.2, 0, 0))), (.9, S(DOWN, dy=-.07, pitch=.22, HL=(0, 0, .03, 0), HR=(0, 0, .03, 0))), (.9, DOWN)], events=[(2.2, "thump")], tag="senior")
hold("doze_sit", S(SIT, lid=.85), 4.0, mod=lambda s, t: dict(s, nk=(.14 + .45 * ease(min(1, t / 2.6)) * (1 if t < 2.7 else max(0, 1 - (t - 2.7) / .25)), 0, 0), lid=.85 if t < 2.7 or t > 3.3 else .2), tag="senior")

# ---------------- 앉아서 ----------------
def scratch(name, sgn):
    leg = "HL" if sgn > 0 else "HR"
    # 0.10.14: 긁는 다리를 들어 올리는 동안(.4초)도 그 자세로 이어지게 'a' 자세를 base 에 넣음 — 전에는 .4초에 앉은 다리에서
    # 긁는 다리로 한 장 만에 휙 바뀌었음. 긁기는 초당 7번 → 4번 (털기와 같은 까닭: 화면에서 다리가 빙글 도는 것처럼 보였음)
    base = S(SIT, roll=sgn * .1, sp=(.1, sgn * .2, 0), nk=(.3, sgn * .5, 0), hd=(.3, sgn * .3, sgn * .5), lid=.6, ear=(.3, 0), wag=0)
    # 0.13.39: 다리를 앞으로만 크게 들어(−1.9) 옆으로 덜 벌려(.55) 발이 배·가슴 속 3~4cm 를 지나며 긁었음 → 다리를 옆으로 활짝 벌려(1.4)
    # 몸 바깥을 따라 올려 어깨·목 옆을 긁음 (긁는 내내 몸통 살갗 안으로 들어가는 깊이 0 — 도구로 잼)
    # 0.13.44: 무릎을 거의 편 채(−.2) 옆으로 80° 벌려(1.4) 엉덩이 관절째 앞뒤로 휘둘러, 다리가 막대처럼 위로 빙글 도는 로봇 같았음 (사용자) →
    # 실제 고양이처럼 무릎·발목을 접어(−1.0, 1.4) 발이 목 옆(6cm)에 오고 옆 벌림은 57°(1.0). 긁기는 엉덩이가 아니라 무릎·발목으로 빠르게 (엉덩이는 ±.05)
    # (강아지는 다리 비율이 달라 이 자세면 무릎이 배 속으로 들어가 0.13.39 자세 그대로)
    base[leg] = ('a', -1.3, 1.0, -1.0, 1.4) if CAT else ('a', -1.2, 1.4, -.2, .4)
    def m(s, t):
        k = min(1, (t - .4) / .15, (2.1 - t) / .15)
        w = np.sin(2 * np.pi * (t - .4) / .25)
        if CAT: s[leg] = ('a', -1.3 + .05 * k * w, 1.0, -1.0 + .22 * k * w, 1.4 - .3 * k * w)
        else: s[leg] = ('a', -1.2 + .2 * k * w, 1.4, -.2, .4 + .3 * k * w)
        s["hd"] = (s["hd"][0], s["hd"][1], s["hd"][2] + .05 * k * np.sin(2 * np.pi * (t - .4) / .25))
        return s
    seq(name, [(0, SIT), (.4, base), (1.7, base), (.4, SIT)], mod=lambda s, t: m(s, t) if .4 < t < 2.1 else s, events=[(.46 + i * .25, "scratch") for i in range(7)], tag="act")


scratch("scratch_l", 1); scratch("scratch_r", -1)
clip("beg_paws", [(0, BEG), (1.0, BEG)], loop=True, mod=lambda s, t: dict(s, FL=('a', -.9 + .35 * np.sin(2 * np.pi * t / .5), .05, 1.5, 1.1), FR=('a', -.9 + .35 * np.sin(2 * np.pi * t / .5 + .6), .05, 1.5, 1.1), dy=s["dy"] + .004 * np.sin(2 * np.pi * t)), tag="act")
for nm, leg, sgn in (("paw_l", "FL", 1), ("paw_r", "FR", -1)):
    up = S(SIT, roll=-sgn * .07, wag=.6, **{leg: ('a', -1.25, .05, .55, .5)})
    seq(nm, [(0, SIT), (.35, up), (1.2, S(up, hd=(.1, 0, 0))), (.35, SIT)], tag="trick")
    hi = S(BEG, roll=-sgn * .05, wag=.8, **{leg: ('a', -1.75, .35, .5, -.3)})
    seq("five_" + nm[-1], [(0, SIT), (.35, BEG), (.2, hi), (.5, hi), (.2, BEG), (.3, SIT)], events=[(.6, "pat")], tag="trick")
hold("lean", S(SIT, roll=.2, dx=.015, nk=(.1, 0, .25), hd=(.1, 0, .2), lid=.5, wag=.5, **(dict(HL=(.014, .012, .112, -1.3), HR=(.014, .012, .112, -1.3)) if CAT else {})), 2.0, tag="pet")   # 0.14.40b 몸을 기울인 앉기는 전 뒷발 자리 (비틀림)
# ---------------- 엎드려·누워서 ----------------
hold("chew", S(DOWN, nk=(.25, 0, 0), hd=(.4, 0, .25), FL=(-.012, .02, .085, -1.45), FR=(-.012, .02, .085, -1.45), wag=.3), 1.6, mod=chain(osc("jaw", .16, 2.5, .25), lambda s, t: dict(s, jaw=abs(s["jaw"])), osc("hd", .1, 1.25, idx=2), osc("hd", .04, 2.5, idx=0)),
     events=[(.0, "chew"), (.4, "chew"), (.8, "chew"), (1.2, "chew")], tag="act")
hold("lick_paw", S(DOWN, nk=(.4, -.25, 0), hd=(.45, -.1, 0), FR=(-.01, .03, .075, -1.3), jaw=.1, wag=0), 1.2, mod=lambda s, t: dict(s, tongue=.5 + .5 * np.sin(2 * np.pi * t / .4), hd=(.45 + .08 * np.sin(2 * np.pi * t / .4), -.1, 0)), events=[(.1, "lick"), (.5, "lick"), (.9, "lick")], tag="act")
seq("roll_over", [(0, DOWN), (.3, DOWNR(roll=.9, dx=-.01)), (.25, S(SIDE)), (.3, S(BELLY, roll=3.14)), (.3, S(SIDE, roll=4.86, dx=.02)), (.25, DOWNR(roll=5.5)), (.25, S(DOWN, roll=6.283))], events=[(.5, "thump")], tag="trick")
hold("belly_wriggle", BELLY, 1.6, mod=chain(osc("sp", .22, 1.25, idx=1), osc("roll", .16, 1.25, .25), osc("hd", .12, 1.25, .5, idx=2),
     lambda s, t: dict(s, HL=('a', -.6 + .35 * np.sin(2 * np.pi * t / .8), .9, -.9, .9), HR=('a', -.45 + .35 * np.sin(2 * np.pi * t / .8 + 2), .7, -1.6, .8),
                       FL=('a', -1.15 + .2 * np.sin(2 * np.pi * t / .8 + 1), .25, 1.9, 1.3), jaw=.2, tongue=.4, wag=.8)), tag="act")
# 배를 쓰다듬으면: 눈을 가늘게 뜨고 뒷다리 하나를 톡톡 차며(긁어 주는 곳을 따라) 앞발을 오므림
hold("belly_rub", S(BELLY, lid=.7, jaw=.15, tongue=.45, wag=.6), 1.2, mod=lambda s, t: dict(s, HL=('a', -.6 + .45 * np.sin(2 * np.pi * t / .22), .9, -.9 - .3 * np.sin(2 * np.pi * t / .22), .9),
     FL=('a', -1.15, .25, 1.9 + .12 * np.sin(2 * np.pi * t / .6), 1.3), hd=(-.25, .2, -.7 + .05 * np.sin(2 * np.pi * t / 1.2))), tag="pet")
hold("dream", S(SIDE, lid=1), 3.0, mod=lambda s, t: dict(s, FL=('a', -.75 + (.22 * np.sin(2 * np.pi * t / .22) if .6 < t < 1.5 else 0), .1, .5, .3 + (.3 * np.sin(2 * np.pi * t / .22 + 1) if .6 < t < 1.5 else 0)),
     HL=('a', -.55 + (.2 * np.sin(2 * np.pi * t / .22 + 2) if .8 < t < 1.7 else 0), .1, .5, -.2), jaw=(.07 if 1.0 < t < 1.2 or 1.4 < t < 1.55 else 0), ear=(.15 * (1 if 2.0 < t < 2.1 else 0), 0), lid=1 - (.12 if 1.1 < t < 1.6 else 0)), events=[(1.0, "whimper")], tag="sleep")
seq("side_stretch", [(0, SIDE), (.8, S(SIDE, sp=(-.2, 0, 0), nk=(-.3, 0, -.1), FL=('a', -1.2, .1, .1, -.3), FR=('a', -1.0, .05, .1, -.3), HL=('a', .25, .1, .1, .5), HR=('a', .4, .05, .1, .5), jaw=.3, lid=1)), (.9, S(SIDE, sp=(-.22, 0, 0), nk=(-.35, 0, -.1), FL=('a', -1.25, .1, .05, -.3), FR=('a', -1.05, .05, .05, -.3), HL=('a', .3, .1, .05, .5), HR=('a', .45, .05, .05, .5), jaw=.45, lid=1)), (.7, SIDE)], tag="act")
seq("wake", [(0, S(REST_, lid=1)), (.6, S(REST_, lid=.5)), (.6, S(DOWN, lid=.3, nk=(-.1, 0, 0))), (.5, S(DOWN, lid=0))], tag="sleep")
# 0.10.15: 엎드려 자기 — 고개를 든 채(눈만 감고) 꼬리도 세운 채라 어색했음 → 턱을 앞발 위 바닥에 내려놓고 꼬리는 엉덩이 옆 바닥에
# 엎드려 자기: 고양이는 쉬기 자세의 꼬리(몸 옆 바닥에 두름)를 그대로 — 0.13.7 까지 말티즈 꼬리 값을 덮어써 고양이 꼬리가 하늘로 섰음
# 턱을 앞발 위에 얹고 코는 앞으로, 고개는 살짝 옆으로 기울임 (0.13.8 — 전엔 코를 바닥에 처박은 모양)
hold("sleep_rest", S(REST_, lid=1, nk=(.5, 0, 0), hd=(-.1, .15, .2), ear=(.05, 0)) if CAT else
     S(REST_, lid=1, nk=(.5, 0, 0), hd=(-.1, .15, .2), ear=(.05, 0), tail=(1.3, .3), tailY=.9), 4.0, tag="pose")
hold("sleep_curl", CURL, 4.0, tag="pose")
# 안겼을 때 버둥
hold("held_wiggle", HELD, 1.2, mod=lambda s, t: dict(s, HL=('a', -.5 + .35 * np.sin(2 * np.pi * t / .4), .1, -.5, .2), HR=('a', -.4 + .35 * np.sin(2 * np.pi * t / .4 + np.pi), .1, -.6, .2), sp=(.15, .1 * np.sin(2 * np.pi * t / .6), 0), wag=.9), tag="held")
hold("held_calm", S(HELD, lid=.4, nk=(.2, 0, 0), wag=.4), 2.0, tag="held")
# 쓰다듬을 때
hold("pet_head", S(SIT, nk=(.0, 0, 0), hd=(-.12, 0, 0), lid=.75, ear=(.1, .3), wag=.8), 2.0, mod=osc("hd", .05, .8, idx=0), tag="pet")
hold("pet_back", S(dy=-.01, sp=(-.08, 0, 0), nk=(-.2, 0, 0), hd=(.1, 0, 0), lid=.5, tail=(.25, .1), wag=.9), 2.0, mod=chain(osc("sp", .05, 1., idx=1), osc("dy", .003, 1.)), tag="pet")
hold("pet_chin", S(SIT, nk=(-.35, 0, 0), hd=(-.3, 0, 0), lid=.8, wag=.7), 2.0, mod=osc("hd", .05, .7, idx=2), tag="pet")
hold("pet_down", S(DOWN, nk=(.1, 0, 0), hd=(.15, 0, .15), lid=.8, wag=.5), 2.0, tag="pet")
# 옆으로 툭 누워 쓰다듬기를 즐김 (0.10.1): 눈을 가늘게, 꼬리를 바닥에 살랑, 숨에 따라 배가 오르내림
hold("pet_side", S(SIDE, lid=.75, wag=.35, hd=(.1, 0, .05)), 2.4, mod=chain(osc("dy", .002, .45), osc("tail", .25, 1.1, idx=1)), tag="pet")
# 앉아서 손에 머리를 기댐 (고개를 손 쪽으로 밀며 눈을 감음)
hold("pet_sit_lean", S(SIT, nk=(.05, .18, .12), hd=(-.05, .25, .25), lid=.85, ear=(.05, .35), wag=.7), 2.2, mod=osc("hd", .06, .9, idx=1), tag="pet")

# ---------------- 머리 겹치기 동작 (서 있는 자세 기준 차이만 씀) ----------------
def head(name, steps, loop=False, mod=None, events=()):
    t = 0; ks = []
    for dt, kw in steps:
        t += dt; ks.append((t, S(**kw)))
    clip(name, ks, loop=loop, mod=mod, events=events, mask="head", tag="head")


head("look_l", [(0, {}), (.3, dict(nk=(0, .45, 0), hd=(0, .4, 0))), (1.0, dict(nk=(0, .45, 0), hd=(0, .4, 0))), (.35, {})])
head("look_r", [(0, {}), (.3, dict(nk=(0, -.45, 0), hd=(0, -.4, 0))), (1.0, dict(nk=(0, -.45, 0), hd=(0, -.4, 0))), (.35, {})])
head("look_up", [(0, {}), (.3, dict(nk=(-.35, 0, 0), hd=(-.4, 0, 0))), (1.2, dict(nk=(-.35, 0, 0), hd=(-.4, 0, 0))), (.35, {})])
head("look_down", [(0, {}), (.3, dict(nk=(.4, 0, 0), hd=(.35, 0, 0))), (.9, dict(nk=(.4, 0, 0), hd=(.35, 0, 0))), (.35, {})])
head("tilt_l", [(0, {}), (.22, dict(hd=(0, 0, .5), ear=(.3, -.1))), (1.1, dict(hd=(0, 0, .5), ear=(.3, -.1))), (.3, {})])
head("tilt_r", [(0, {}), (.22, dict(hd=(0, 0, -.5), ear=(.3, -.1))), (1.1, dict(hd=(0, 0, -.5), ear=(.3, -.1))), (.3, {})])
head("tilt_lr", [(0, {}), (.2, dict(hd=(0, 0, .45), ear=(.3, 0))), (.6, dict(hd=(0, 0, .45), ear=(.3, 0))), (.3, dict(hd=(0, 0, -.45), ear=(.3, 0))), (.7, dict(hd=(0, 0, -.45), ear=(.3, 0))), (.3, {})])
head("yawn", [(0, {}), (.5, dict(nk=(-.2, 0, 0), hd=(-.25, 0, 0), jaw=.55, lid=.9, tongue=.25, ear=(.1, .3))), (.7, dict(nk=(-.3, 0, 0), hd=(-.35, 0, .08), jaw=.85, lid=1, tongue=.5, ear=(.1, .4))), (.35, dict(nk=(-.1, 0, 0), jaw=.1, lid=.6)), (.3, {})], events=[(.4, "yawn")])
head("lick_lips", [(0, {}), (.12, dict(jaw=.12, tongue=.9)), (.14, dict(jaw=.1, tongue=1, hd=(0, 0, .06))), (.12, dict(jaw=.05, tongue=.2)), (.12, dict(jaw=.12, tongue=.9)), (.14, dict(jaw=.0, tongue=0))], events=[(.1, "lick")])
head("pant", [(0, dict(jaw=.32, tongue=.8, lid=.15)), (.4, dict(jaw=.32, tongue=.8, lid=.15))], loop=True, mod=chain(osc("jaw", .05, 5), osc("tongue", .1, 5, .2), osc("nk", .015, 5, idx=0)))
head("bark", [(0, {}), (.06, dict(nk=(-.18, 0, 0), hd=(-.2, 0, 0), jaw=.5, ear=(.3, .1))), (.1, dict(nk=(-.1, 0, 0), hd=(-.1, 0, 0), jaw=.35)), (.14, {})])
head("bark2", [(0, {}), (.06, dict(nk=(-.18, 0, 0), hd=(-.2, 0, 0), jaw=.5, ear=(.3, .1))), (.1, dict(nk=(-.08, 0, 0), jaw=.1)), (.07, dict(nk=(-.2, 0, 0), hd=(-.22, 0, 0), jaw=.55, ear=(.3, .1))), (.1, dict(jaw=.3)), (.14, {})])
head("howl", [(0, {}), (.4, dict(nk=(-.55, 0, 0), hd=(-.6, 0, 0), jaw=.3, lid=.7, ear=(0, .4))), (1.4, dict(nk=(-.6, 0, 0), hd=(-.65, 0, 0), jaw=.22, lid=.8, ear=(0, .4))), (.4, {})])
head("whine", [(0, {}), (.3, dict(nk=(.15, 0, 0), hd=(-.25, 0, .1), ear=(0, .4), jaw=.06)), (1.0, dict(nk=(.15, 0, 0), hd=(-.25, 0, -.1), ear=(0, .4), jaw=.08)), (.3, {})])
head("sniff_air", [(0, {}), (.3, dict(nk=(-.3, 0, 0), hd=(-.3, 0, 0))), (1.2, dict(nk=(-.3, 0, 0), hd=(-.3, 0, 0))), (.3, {})], mod=chain(osc("hd", .04, 6, idx=0), osc("hd", .1, .8, idx=1)), events=[(.4, "sniff"), (.9, "sniff")])
head("sneeze", [(0, {}), (.25, dict(nk=(-.2, 0, 0), hd=(-.2, 0, 0), lid=.6)), (.07, dict(nk=(.35, 0, 0), hd=(.4, 0, 0), lid=1, jaw=.2)), (.2, dict(nk=(.1, 0, 0), lid=.5)), (.25, {})], events=[(.25, "sneeze")])
head("nod", [(0, {}), (.18, dict(hd=(.3, 0, 0))), (.18, dict(hd=(-.1, 0, 0))), (.18, dict(hd=(.25, 0, 0))), (.2, {})])
head("shake_head", [(0, {}), (.9, {}), (.1, {})], mod=lambda s, t: dict(s, hd=(0, 0, .4 * np.sin(np.pi * min(1, t / .9)) * np.sin(2 * np.pi * 3.5 * t)), ear=(.9 * np.sin(np.pi * min(1, t / .9)), 0), lid=.8 * np.sin(np.pi * min(1, t / .9))), events=[(.05, "flap")])
head("ear_perk", [(0, {}), (.12, dict(ear=(.4, -.25), nk=(-.1, 0, 0))), (.9, dict(ear=(.4, -.25), nk=(-.1, 0, 0))), (.3, {})])
head("ear_back", [(0, {}), (.2, dict(ear=(.05, .5), lid=.3)), (.9, dict(ear=(.05, .5), lid=.3)), (.3, {})])
head("chew_head", [(0, dict(jaw=.05)), (.8, dict(jaw=.05))], loop=True, mod=chain(osc("jaw", .12, 2.5), lambda s, t: dict(s, jaw=abs(s["jaw"])), osc("hd", .04, 1.25, idx=2)), events=[(.1, "chomp"), (.5, "chomp")])
head("lick", [(0, dict(jaw=.12)), (.6, dict(jaw=.12))], loop=True, mod=lambda s, t: dict(s, tongue=.55 + .45 * np.sin(2 * np.pi * t / .3), hd=(-.06 * np.sin(2 * np.pi * t / .3), 0, 0)), events=[(.07, "lick"), (.37, "lick")])
head("growl", [(0, {}), (.2, dict(nk=(.15, 0, 0), hd=(.05, 0, 0), jaw=.14, ear=(0, .35), lid=.2)), (1.2, dict(nk=(.15, 0, 0), hd=(.05, 0, 0), jaw=.16, ear=(0, .35), lid=.2)), (.3, {})])
head("sleepy", [(0, {}), (.8, dict(lid=.75, nk=(.12, 0, 0))), (1.0, dict(lid=.9, nk=(.25, 0, 0))), (.2, dict(lid=.3, nk=(.0, 0, 0))), (.4, {})])
head("blink_slow", [(0, {}), (.35, dict(lid=1)), (.3, dict(lid=1)), (.4, {})])
head("sniff_hand", [(0, {}), (.25, dict(nk=(-.1, 0, 0), hd=(-.1, 0, 0))), (1.2, dict(nk=(-.1, 0, 0), hd=(-.1, 0, 0))), (.3, {})], mod=chain(osc("hd", .05, 5, idx=0), osc("hd", .08, 1.1, idx=1)), events=[(.3, "sniff"), (.8, "sniff"), (1.3, "sniff")])
head("nuzzle", [(0, {}), (.3, dict(nk=(.1, 0, .2), hd=(.15, 0, .3), lid=.8)), (.5, dict(nk=(.1, 0, -.2), hd=(.15, 0, -.3), lid=.8)), (.5, dict(nk=(.1, 0, .2), hd=(.15, 0, .3), lid=.8)), (.4, {})])
head("carry", [(0, dict(jaw=.24, nk=(-.05, 0, 0))), (1.0, dict(jaw=.24, nk=(-.05, 0, 0)))], loop=True)
head("squeak_bite", [(0, dict(jaw=.3)), (.12, dict(jaw=.12)), (.14, dict(jaw=.3)), (.12, dict(jaw=.12)), (.14, dict(jaw=.26))], events=[(.12, "squeak"), (.38, "squeak")])
head("nibble", [(0, dict(jaw=.1)), (.6, dict(jaw=.1))], loop=True, mod=chain(osc("jaw", .1, 6), lambda s, t: dict(s, jaw=abs(s["jaw"])), osc("hd", .06, 3, idx=2)))
# 0.12.8: 젖병을 빨 때 고개를 들고 빠는 박자마다 젖병 쪽으로 밀며(아기들이 젖을 빨 때 하듯) 턱이 크게 움직임
head("suckle", [(0, dict(jaw=.08, nk=(-.2, 0, 0), hd=(-.2, 0, 0))), (.6, dict(jaw=.08, nk=(-.2, 0, 0), hd=(-.2, 0, 0)))], loop=True,
     mod=chain(osc("jaw", .07, 3.33), osc("nk", .06, 1.667, idx=0), osc("hd", .05, 1.667, .25, idx=0)), events=[(0, "suck"), (.3, "suck")])
head("confused", [(0, {}), (.5, dict(nk=(0, .3, 0), hd=(.1, .2, .2))), (.8, dict(nk=(0, -.3, 0), hd=(.1, -.2, -.15))), (.7, dict(nk=(.1, 0, 0), hd=(.1, 0, .25))), (.5, {})])


# ---------------- 고양이만의 동작 (0.12.0, --cat) ----------------
# 같은 이름의 동작은 고양이다운 것으로 바꿔 끼움 (앱이 부르는 이름은 같음): bow_wiggle = 덮치기 전 엉덩이 씰룩,
# greet_jump = 다리에 몸 비비기, wiggle = 꼬리 세우고 머리 비비기, kick_back = 모래 덮기, ear_perk·ear_back = 선 귀
if CAT:
    def drop(*names):
        CLIPS[:] = [c for c in CLIPS if c["name"] not in names]

    hold("loaf", LOAF, 2.0, tag="pose")
    # 달리기: 페르시안은 다리가 짧고 몸이 무거워 보폭을 줄임 (말티즈 보폭이면 몸이 바닥까지 내려앉음)
    drop("run", "bound")
    loco("bound", S(nk=(-.1, 0, 0), tail=(.1, 0), ear=(.4, .3), wag=.7), .36, .09, .32, BND, lift=.032, bob=.014, pitchA=.10, spineA=.12, nb=1, fp=.7, body=RUN_B)
    loco("run", S(dy=-.008, nk=(.1, 0, 0), hd=(-.12, 0, 0), tail=(-.5, -.3), ear=(.5, .5), wag=.2), .30, .12, .24, GAL, lift=.028, bob=.012, pitchA=.09, spineA=.18, nb=1, fp=.9, body=RUN_B)
    # 0.13.35: 가운데 자세의 앞발이 바닥 밑 9cm 를 지나갔음 → 앞발을 살짝 들어 손목을 말아 가슴 밑으로 (두 발 엇갈려)
    # 0.14.49 엎드림 ↔ 식빵: 손목이 바닥 위로 살짝 들려 가슴 밑으로 들어가며 발을 뒤로 접음 (가운데 자세는 손목 자리로 적음 — 발끝 자리를 곧장 섞으면
    # 손목이 파이고 팔이 뒤집혔음)
    def _mid(u, lift, dy):
        w = lambda f: STANCE["FL"] + np.array(f[:3]) * LK - qmat(rx(f[3])) @ PAW_FRONT
        a, b, k = w(DOWN["FL"]), w(LOAF["FL"]), DOWN["FL"][3] + (LOAF["FL"][3] - DOWN["FL"][3]) * u
        t = a + (b - a) * u + np.array([0, lift, 0]) + qmat(rx(k)) @ PAW_FRONT
        f = (LOAF["FL"][0] * u + DOWN["FL"][0] * (1 - u), float(t[1]) / LK, float(t[2] - STANCE["FL"][2]) / LK, k)
        return S(DOWN, dy=DOWN["dy"] + dy, FL=f, FR=f)
    trans("down", "loaf", DOWN, LOAF, .8, [(.35, _mid(.35, .012, .03)), (.65, _mid(.65, .012, .03))])
    trans("loaf", "down", LOAF, DOWN, .7, [(.35, _mid(.65, .012, .03)), (.65, _mid(.35, .012, .03))])
    hold("sleep_loaf", S(LOAF, lid=1, nk=(.25, 0, 0), hd=(.25, 0, 0)), 4.0, tag="pose")
    # 얼굴 씻기: 앉아서 앞발을 핥고 그 발로 얼굴·귀 뒤를 쓸어내림 (두 번)
    lick_up = S(SIT, nk=(.35, -.25, 0), hd=(.35, -.15, .1), lid=.7, jaw=.1, FR=('a', -1.75, -.15, 2.1, 1.3))
    wipe_a = S(SIT, nk=(.45, -.2, 0), hd=(.55, -.35, .45), lid=.9, FR=('a', -2.5, -.45, 2.2, 1.2))
    wipe_b = S(SIT, nk=(.45, -.2, 0), hd=(.55, -.35, .45), lid=.9, FR=('a', -2.7, -.6, 1.9, 1.0))
    def lickmod(t0, t1):
        def m(s, t):
            if t0 < t < t1: s["tongue"] = .5 + .5 * np.sin(2 * np.pi * (t - t0) / .35); s["hd"] = (s["hd"][0] + .05 * np.sin(2 * np.pi * (t - t0) / .35), s["hd"][1], s["hd"][2])
            return s
        return m
    seq("groom_face", [(0, SIT), (.45, lick_up), (1.2, lick_up), (.35, wipe_a), (.35, wipe_b), (.3, wipe_a), (.35, wipe_b), (.3, lick_up), (.8, lick_up), (.45, SIT)],
        mod=chain(lickmod(.45, 1.65), lickmod(3.15, 3.95)), events=[(.6, "lick"), (1.0, "lick"), (3.3, "lick")], tag="act")
    # 몸 핥기: 엎드려 고개를 뒤로 돌려 옆구리를 핥음
    hold("groom_body", DOWNR(roll=.25, FR=(.004, .012, .095, -1.45), sp=(.05, .35, 0), ch=(.05, .3, 0), nk=(.45, 1.0, .1), hd=(.5, .55, .35), lid=.75, jaw=.12, wag=0), 1.4,
         mod=lambda s, t: dict(s, tongue=.5 + .5 * np.sin(2 * np.pi * t / .35), nk=(.45 + .06 * np.sin(2 * np.pi * t / .7), 1.0, .1)), events=[(.1, "lick"), (.8, "lick")], tag="act")
    # 꾹꾹이: 선 채로 앞발을 번갈아 눌렀다 뗌 (눈은 반쯤 감고)
    hold("knead", S(dy=-.012, pitch=-.06, nk=(.05, 0, 0), hd=(.05, 0, 0), lid=.6, wag=.1, HL=(0, 0, .01, 0), HR=(0, 0, .01, 0)), 1.6,
         mod=lambda s, t: dict(s, FL=(0, .016 * max(0, np.sin(2 * np.pi * t / .8)), .012 * np.sin(2 * np.pi * t / .8), -.5 * max(0, np.sin(2 * np.pi * t / .8))),
                               FR=(0, .016 * max(0, np.sin(2 * np.pi * t / .8 + np.pi)), .012 * np.sin(2 * np.pi * t / .8 + np.pi), -.5 * max(0, np.sin(2 * np.pi * t / .8 + np.pi)))), tag="act")
    # 스크래처 긁기: 앞으로 쭉 늘인 자세에서 앞발을 번갈아 뒤로 당겨 긁음 (초당 2.5번)
    # 0.13.44: 앞발을 몸 쪽으로 7.3cm 까지 당겨 팔꿈치가 1.9cm 까지 내려가 판을 끌었음 → 가슴을 조금 들고(.38→.30) 당기는 끝을 9.4cm 로: 팔꿈치 4.4cm 위
    SCR = S(BOW, raw=1, pitch=.30, nk=(-.4, 0, 0), hd=(.1, 0, 0), tail=(.4, .3), wag=.2, FL=(.0, .02, .12, -1.2), FR=(.0, .02, .12, -1.2))
    hold("scratch_pad", SCR, 1.6, mod=lambda s, t: dict(s, FL=(0, .02 + .006 * max(0, np.sin(2 * np.pi * t / .4)), .11 + .016 * np.cos(2 * np.pi * t / .4), -1.2),
                                                          FR=(0, .02 + .006 * max(0, np.sin(2 * np.pi * t / .4 + np.pi)), .11 + .016 * np.cos(2 * np.pi * t / .4 + np.pi), -1.2)),
         events=[(i * .2, "scratch") for i in range(8)], tag="act")
    # 등 세우기(놀람·다툼): 등을 둥글게 솟구치고 다리를 곧게, 꼬리를 세움, 귀는 납작
    ARCH = S(raw=1, dy=.018, pitch=-.32, sp=(.42, 0, 0), ch=(.38, 0, 0), nk=(-.35, 0, 0), hd=(.25, 0, 0), ear=(1.0, .55), tail=(1.7, -.4), wag=0, lid=0,
             FL=(.0, 0, -.01, 0), FR=(.0, 0, -.01, 0), HL=(0, 0, .02, 0), HR=(0, 0, .02, 0))
    hold("arch", ARCH, 2.0, mod=osc("dy", .0015, 4), tag="act")
    seq("arch_hop", [(0, STAND), (.18, S(ARCH, dy=.03)), (.3, S(ARCH, dx=.03, dy=.04)), (.3, S(ARCH, dx=.05)), (.5, ARCH), (.4, STAND)], events=[(.48, "step")], tag="act")
    # 덮치기 전 엉덩이 씰룩 (말티즈 '같이 놀자' 엎드려 엉덩이 들기 자리)
    drop("bow_wiggle")
    CROUCHC = S(raw=1, dy=-.055, pitch=.10, nk=(-.25, 0, 0), hd=(.05, 0, 0), ear=(-.1, -.2), tail=(-.3, .2), wag=.6,
                FL=(.004, 0, .03, 0), FR=(.004, 0, .03, 0), HL=(.012, 0, .03, -.3), HR=(.012, 0, .03, -.3))
    clip("bow_wiggle", [(0, CROUCHC), (1.6, CROUCHC)], loop=True, mod=chain(osc("yaw", .05, 1.6), osc("roll", .05, 1.6, .25), osc("sp", .08, 1.6, idx=1)), tag="act")
    # 반기기: 다리에 몸 옆을 비비며 지나가듯 (꼬리는 세움 — 앱이 세움)
    drop("greet_jump", "wiggle", "stand>greet_jump", "greet_jump>stand")
    clip("greet_jump", [(0, STAND), (2.0, STAND)], loop=True, mod=lambda s, t: dict(s, roll=.12 * np.sin(2 * np.pi * t / 2.0), yaw=.18 * np.sin(2 * np.pi * t / 2.0),
         sp=(0, -.2 * np.sin(2 * np.pi * t / 2.0), .05), nk=(.05, -.3 * np.sin(2 * np.pi * t / 2.0), .3 * np.sin(2 * np.pi * t / 2.0)), hd=(0, 0, .35 * np.sin(2 * np.pi * t / 2.0)), lid=.4), tag="act")
    clip("wiggle", [(0, STAND), (1.6, STAND)], loop=True, mod=chain(osc("hd", .25, .62, idx=2), osc("nk", .12, .62, idx=1), osc("roll", .04, .62)), tag="act")
    # 모래 덮기: 고개를 숙여 냄새를 맡으며 앞발로 모래를 앞에서 뒤로 긁어 덮음
    drop("kick_back")
    clip("kick_back", [(0, S(pitch=.1, nk=(.6, 0, 0), hd=(.4, 0, 0))), (1.6, S(pitch=.1, nk=(.6, 0, 0), hd=(.4, 0, 0)))],
         mod=lambda s, t: dict(s, FL=(0, .012 * max(0, np.sin(2 * np.pi * t / .5)), .06 * np.cos(2 * np.pi * t / .5) ** 2 - .01, -.5),
                               FR=(0, .012 * max(0, np.sin(2 * np.pi * t / .5 + np.pi)), .06 * np.cos(2 * np.pi * t / .5 + np.pi) ** 2 - .01, -.5)),
         events=[(i * .25 + .1, "scratch") for i in range(6)], tag="act")
    # 옆으로 누워 장난감을 앞발로 끌어안고 뒷발로 차기 (토끼 차기)
    hold("bunny_kick", S(SIDE, raw=1, nk=(.3 if LOOK not in ("siamese", "bengal") else .2, 0, -.1), hd=(.35 if LOOK not in ("siamese", "bengal") else .22, 0, 0), jaw=.2, wag=.6, tail=(-.2, .3),
                         FL=('a', -1.35, .15, 1.6, 1.0), FR=('a', -1.2, -.2, 1.7, 1.0)), 1.2,
         mod=lambda s, t: dict(s, HL=('a', -.9 + .45 * np.sin(2 * np.pi * t / .4), .15, .3 + .4 * np.sin(2 * np.pi * t / .4), .2),
                               HR=('a', -.8 + .45 * np.sin(2 * np.pi * t / .4 + 1.2), -.2, .35 + .4 * np.sin(2 * np.pi * t / .4 + 1.2), .2)), tag="act")
    # 앞발로 톡톡 (공·낚싯대): 선 채로 한 발을 들어 빠르게 두 번 침
    seq("bat", [(0, STAND), (.15, S(roll=.08, pitch=-.08, FR=(0, .07, .07, -.9))), (.1, S(roll=.08, pitch=-.08, FR=(-.01, .03, .12, -.3))), (.1, S(roll=.08, pitch=-.08, FR=(0, .07, .08, -.9))),
                (.1, S(roll=.08, pitch=-.08, FR=(-.01, .03, .12, -.3))), (.25, STAND)], events=[(.25, "pat"), (.45, "pat")], tag="act")
    # 뒷다리로 서서 앞발로 허공을 잡음 (낚싯대 깃털을 쫓아)
    seq("swat_up", [(0, STAND), (.25, S(HIND, FL=('a', -1.9, .1, .8, .4), FR=('a', -1.6, .1, 1.0, .5))), (.15, S(HIND, FL=('a', -2.1, .15, .8, .2), FR=('a', -2.0, .15, .7, .3))),   # 0.13.39: 앞발(-2.3)이 얼굴·가슴 속을 지나갔음
                    (.15, S(HIND, FL=('a', -1.7, .05, 1.2, .8), FR=('a', -1.9, .05, 1.0, .6))), (.35, STAND)], events=[(.75, "step")], tag="act")
    # 움츠리기: 꼬리를 다리 사이 대신 몸 옆에 바짝 붙임 (말티즈처럼 다리 사이로 말면 바닥을 뚫음)
    drop("cower")
    hold("cower", S(dy=-.05, pitch=.05, nk=(.25, 0, 0), hd=(-.25, 0, 0), ear=(.9, .45), raw=1, tail=(-.3, .6), tailY=1.4, wag=.05, lid=.2), 2.0, mod=osc("dy", .0015, 9), tag="act")
    # 선 귀 머리 동작 (같은 이름 바꿔 끼움) + 고양이 목소리·하악·채터링
    drop("ear_perk", "ear_back")
    head("ear_perk", [(0, {}), (.12, dict(raw=1, ear=(-.12, -.25), nk=(-.1, 0, 0))), (.9, dict(raw=1, ear=(-.12, -.25), nk=(-.1, 0, 0))), (.3, dict(raw=1))])
    head("ear_back", [(0, {}), (.2, dict(raw=1, ear=(.9, .45), lid=.3)), (.9, dict(raw=1, ear=(.9, .45), lid=.3)), (.3, dict(raw=1))])
    head("meow", [(0, {}), (.08, dict(nk=(-.12, 0, 0), hd=(-.18, 0, 0), jaw=.32)), (.35, dict(nk=(-.12, 0, 0), hd=(-.2, 0, 0), jaw=.4)), (.2, {})])
    head("hiss", [(0, {}), (.15, dict(raw=1, nk=(.2, 0, 0), hd=(-.2, 0, 0), jaw=.55, tongue=.2, ear=(1.1, .5), lid=.0)), (1.0, dict(raw=1, nk=(.2, 0, 0), hd=(-.2, 0, 0), jaw=.5, tongue=.2, ear=(1.1, .5))), (.3, dict(raw=1))])
    head("chatter", [(0, dict(raw=1, nk=(-.2, 0, 0), hd=(-.15, 0, 0), ear=(-.1, -.2))), (1.2, dict(raw=1, nk=(-.2, 0, 0), hd=(-.15, 0, 0), ear=(-.1, -.2)))], loop=True,
         mod=lambda s, t: dict(s, jaw=.08 + .06 * np.sin(2 * np.pi * 4 * t)))
    head("purr", [(0, dict(lid=.6)), (1.0, dict(lid=.6))], loop=True, mod=osc("hd", .015, 1.2, idx=2))



if BENGAL:
    # 0.14.20 벵갈: 몸이 길고 가늘어 걸을 때 등뼈가 좌우로 물결치듯 휘고(어깨가 먼저, 허리가 뒤따름) 머리는 그 반대로 돌아 앞을 똑바로 봄.
    # 몸 위아래 출렁임은 작게(발을 부드럽게 내려놓음), 달릴 땐 등을 크게 접었다 폄. 빠르기: 걷기는 다른 고양이와 비슷, 종종걸음·뛰기는 조금 빠름.
    def flex(T, a, nb=1):
        def m(s, t):
            w = 2 * np.pi * nb * t / T
            sp, ch, nk, hd = s["sp"], s["ch"], s["nk"], s["hd"]
            s["sp"] = (sp[0], sp[1] + a * np.sin(w), sp[2] + .25 * a * np.sin(w))
            s["ch"] = (ch[0], ch[1] - .7 * a * np.sin(w + .8), ch[2])
            s["nk"] = (nk[0], nk[1] + .45 * a * np.sin(w + 1.6), nk[2])
            s["hd"] = (hd[0], hd[1] - .35 * a * np.sin(w + 2.2), hd[2])
            return s
        return m
    drop("walk", "trot", "run", "bound")
    loco("walk", S(tail=(.15, 0), wag=.3), .48, .108, .63, LAT, lift=.019, extra=flex(.48, .07), body=dict(WALK_B, bend=.015))
    loco("trot", S(nk=(-.06, 0, 0), tail=(.15, 0), wag=.4), .32, .12, .40, TROT, lift=.024, extra=flex(.32, .045), body=dict(TROT_B, bend=.025))
    loco("bound", S(nk=(-.1, 0, 0), tail=(.1, 0), ear=(.4, .3), wag=.6), .34, .10, .30, BND, lift=.032, bob=.012, pitchA=.10, spineA=.16, nb=1, fp=.7, extra=flex(.34, .03), body=dict(RUN_B, bend=.01))
    loco("run", S(dy=-.008, nk=(.1, 0, 0), hd=(-.12, 0, 0), tail=(-.4, -.2), ear=(.5, .5), wag=.2), .28, .13, .22, GAL, lift=.030, bob=.010, pitchA=.08, spineA=.24, nb=1, fp=.9, body=RUN_B)


def splice():
    """--only: 다시 구운 동작을 지금 _anim.bin 의 같은 자리에 (장 수가 같아야 함)"""
    path = os.path.join(OUT, (LOOK or ('cat' if CAT else 'dog')) + '_anim.bin')
    d = bytearray(open(path, 'rb').read()); jl = struct.unpack('<I', d[4:8])[0]; js = json.loads(d[8:8 + jl])
    at = {c["name"]: c for c in js["clips"]}; st = js["stride"]
    for c in CLIPS:
        m = at[c["name"]]
        assert m["n"] == c["n"] and m["fps"] == c["fps"] and abs(m["speed"] - c["speed"]) < 1e-3 and [list(e) for e in c["events"]] == m["events"], (c["name"], '장 수·빠르기·사건이 달라 끼울 수 없음 — 모두 다시 굽기')
        o = 8 + jl + m["off"]
        for k, (p, q, e) in enumerate(c["fr"]):
            a = np.concatenate([np.clip(p * 20000, -32767, 32767), np.clip(q.reshape(-1) * 32767, -32767, 32767), np.clip(e * 8000, -32767, 32767)])
            d[o + k * st * 2:o + (k + 1) * st * 2] = np.round(a).astype('<i2').tobytes()
    open(path, 'wb').write(d)
    print('끼움', os.path.basename(path), [c["name"] for c in CLIPS])


def write():
    if ONLY: return splice()
    meta = []; blob = bytearray()
    for c in CLIPS:
        meta.append(dict(name=c["name"], n=c["n"], fps=c["fps"], loop=c["loop"], speed=round(float(c["speed"]), 4), events=c["events"], mask=c["mask"], tag=c["tag"], off=len(blob)))
        for p, q, e in c["fr"]:
            a = np.concatenate([np.clip(p * 20000, -32767, 32767), np.clip(q.reshape(-1) * 32767, -32767, 32767), np.clip(e * 8000, -32767, 32767)])
            blob += np.round(a).astype('<i2').tobytes()
    js = json.dumps(dict(v=1, fps=FPS, nj=NJ, stride=3 + NJ * 4 + 4, clips=meta)).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    fn = (LOOK or ('cat' if CAT else 'dog')) + '_anim.bin'      # 0.14.16: 모양 이름 그대로 (cocker·siamese)
    with open(os.path.join(OUT, fn), 'wb') as f:
        f.write(b'AFA1' + struct.pack('<I', len(js)) + js + bytes(blob))
    nf = sum(c["n"] for c in CLIPS)
    print(f"동작 {len(CLIPS)}개 (몸 {sum(1 for c in CLIPS if not c['mask'])}, 머리 {sum(1 for c in CLIPS if c['mask'])}) · {nf}장 · {os.path.getsize(os.path.join(OUT, fn)) // 1024} KB")
    json.dump([c["name"] for c in CLIPS], open(os.path.join(os.path.dirname(__file__), '_clips.json'), 'w'))


def frame(name, t=0.):
    c = next(c for c in CLIPS if c["name"] == name)
    return c["fr"][min(c["n"] - 1, int(t * c["fps"]))]


if __name__ == '__main__':
    write()
    if '--sheet' in sys.argv:
        import preview
        def sheet(items, out, **kw):
            nm = []
            for i, (c, t) in enumerate(items):
                p, q, e = frame(c, t)
                preview.export(f's{i}', q, p, extra={"open": 1 - e[0]})
                nm.append(f's{i}')
            preview.shot(nm, out, **kw)
        k = dict(az=50, cols=6, w=1800, h=640, d=1.0, cy=.12)
        sheet([("stand", 0), ("sit", 0), ("down", 0), ("rest", 0), ("sploot", 0), ("side", 0), ("curl", 0), ("belly", 0), ("beg", 0), ("hind", 0), ("stand>bow", .34), ("newborn", 0)], '/home/claude/prev/poses.png', **k)
        sheet([("walk", i * .46 / 6) for i in range(6)] + [("trot", i * .33 / 6) for i in range(6)], '/home/claude/prev/gait1.png', **dict(k, az=90))
        sheet([("run", i * .29 / 6) for i in range(6)] + [("stand>sit", .35), ("sit>down", .4), ("stand>down", .5), ("down>side", .5), ("scratch_l", 1.0), ("paw_l", .8)], '/home/claude/prev/gait2.png', **dict(k, az=90))
        sheet([("eat", .2), ("pee_leg", 0), ("poop", 0), ("stretch_front", 1.2), ("stretch_back", 1.2), ("jump_up", .5), ("pounce", .45), ("cower", 0), ("chew", .3), ("five_l", .8), ("dream", 1.0), ("held", 0)], '/home/claude/prev/acts.png', **k)
