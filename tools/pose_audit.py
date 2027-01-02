#!/usr/bin/env python3
"""몸 비율로 동작 전수 검사 (0.14.36, 형선님 12/21: '몸 비율로 안 되는 동작·묻힘을 하나하나 알려 줄 수 없다').
앱이 쓰는 파일(Model/<모양>.bin · <모양>_anim.bin)을 그대로 읽어, 앱과 같은 뼈 셈(dogrig.fk·extras)과 점 무게 섞기로
여섯 종 × 나이(아기·어린·다 큼) × 모든 몸 동작 × 장마다 잼. 종마다 따로 짠 검사는 없음 — 종이 다른 것은 아래 BREED 표(사진에서 잰 값) 한 줄뿐.

잼 (모두 몸 그물·뼈에서 셈):
 1. 관절 방향 — 팔꿈치·손목·무릎·비절이 꺾일 수 없는 쪽으로 꺾임 (예: 앞다리가 뒤로 접혀 들어감)
 2. 다리 살이 몸통 속으로 — 아랫다리·발 점이 몸통(엉덩이·허리·가슴 마디마다 잰 타원 기둥) 안으로 든 깊이
 3. 접은 다리끼리 — 발·정강이가 같은 다리 넓적다리 속으로 든 깊이 (앉을 때 뒷다리가 묻혀 보이는 것)
 4. 바닥 밑 — 몸 점이 바닥 아래로 든 깊이 (공중 동작 빼고)
 5. 선 자세 — 서기·걷기의 뒷무릎·비절 각, 엉덩이·어깨 높이 비, 엉덩이 폭 / 가슴 폭 을 BREED 표(사진)와 견줌
 6. 무게 — 앞발 둘 다 든 자세(뒷다리로 서기·조르기)에서 무게 중심이 받치는 곳(바닥에 닿은 발·엉덩이) 위에 있는지,
    몸길이 / 뒷다리 길이 (등이 긴 몸이 두 발로 서는 무리)
 7. 누운 몸이 뜸 (0.15.1, 형선님 1/2 '쿤스 … 잘 때 몸이 떠'): 앱처럼 몸을 바닥에 댄 뒤 앞쪽(가슴·앞다리)이나 뒤쪽(엉덩이·뒷다리) 전체가 털 길이 너머로 바닥에서 뜬 높이.
    전엔 4번(바닥 밑으로 든 깊이)만 재고 떠 있는 쪽은 안 봐서, 배 한 곳만 닿고 가슴·엉덩이·다리가 뜬 461 을 못 잡았음
쓰기: python3 tools/pose_audit.py [--looks siamese,bengal] [--ages 0,60,400] [--json out.json] [--fail]
--fail: 한도를 넘는 것이 있으면 끝 코드 1 (CI 검사 — .github/workflows/ios.yml)"""
import os, sys, json, importlib, argparse
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload

# ---------- 종별 표 (사진에서 잰 값) — 새 종은 한 줄만 더함 ----------
# knee·hock: 옆에서 본 '서 있는' 사진의 뒷무릎·비절 각 (도, 범위). rump: 엉덩 관절 높이 / 어깨 관절 높이 (범위).
# hipw: 엉덩이 가장 넓은 폭 / 가슴(어깨) 가장 넓은 폭 (위 한도). biped: 두 발로 서기·조르기를 할 수 있는 몸인지(사진·품종 기준).
# 사진: 말티즈·코카는 0.14.15 에 맞춘 값, 페르시안은 털 속 다리(품종 기준), 샴·벵갈·닥스훈트는 형선님 사진 (12/18·12/19) 의 옆모습
# 엉덩이 폭 한도: 샴·벵갈·닥스훈트는 사진(옆·앞모습)에서 어림한 값, 말티즈·코카·페르시안은 털이 길어 사진으로 잴 수 없어 0.14.36 의 지금 값을 한도로.
BREED = {
    "dog":       dict(knee=(128, 150), hock=(128, 150), rump=(.96, 1.06), hipw=1.16, biped=True),
    "cocker":    dict(knee=(128, 150), hock=(128, 150), rump=(.96, 1.06), hipw=1.16, biped=True),
    "dachshund": dict(knee=(130, 155), hock=(130, 155), rump=(.95, 1.05), hipw=1.12, biped=False),
    "cat":       dict(knee=(112, 140), hock=(120, 150), rump=(.98, 1.08), hipw=1.16, biped=True),
    "siamese":   dict(knee=(122, 145), hock=(130, 155), rump=(1.02, 1.12), hipw=1.10, biped=True),
    "bengal":    dict(knee=(118, 140), hock=(128, 152), rump=(1.04, 1.14), hipw=1.12, biped=True),
}
# 몸 꼴로 앱이 틀지 않는 동작 (FamCore Behave.isHindClip·isSitUpClip — 뒷발로 서기·앉아 몸 세우기). biped=False 인 종은 이 동작을 검사하지 않음
UPRIGHT = ("hind", "hind_paw", "swat_up", "greet_jump", "beg", "beg_paws")
def upright_clip(n, cat):
    if n in ("hind", "hind_paw", "swat_up", "beg", "beg_paws") or n.endswith(">hind") or n.endswith(">beg"): return True
    return (not cat) and (n == "greet_jump" or n.endswith(">greet_jump"))
# 반드시 0 이어야 하는 문제 (나머지는 기준 파일 tools/pose_baseline.json 의 수·크기보다 늘면 실패)
HARD = ("관절", "서 있는", "엉덩이 / 어깨", "엉덩이 폭", "두 발로", "앉은 엉덩")
AGES = (7, 60, None)
BABY_CLIPS = {"newborn", "held", "crawl", "toddle", "sleep_curl", "curl"}            # 갓난·어린·다 큼 (None = 다 자란 크기, 성장 배율 없음)
AIRBORNE = {"jump_down", "jump_up", "pounce", "hop", "greet_jump", "tumble", "bound", "run", "held", "held_wiggle", "held_calm"}
LEGS = ("FL", "FR", "HL", "HR")
# 한도: body·fold 는 그 자리 몸통·넓적다리 반지름에 대한 비율, floor 는 cm (나이 따라 몸 크기 g, 아기는 0.5 까지), hyper 는 도
LIM = dict(body=.35, fold=.6, floor=1.5, hyper=15.)
# 0.14.36 위팔이 아래에서 뒤로 돌 수 있는 한도 (도, 가슴 기준) — 개·고양이 어깨는 위팔을 뒤로 수평 조금 넘게까지만 (기지개 stretch_back 60일 -110°·7일 구르기 -112° 가 원래 동작 가운데 가장 큼 — 식빵은 -119°·식빵 → 엎드림 -154° 였음)
SHOULDER_BACK = 112.


LYING = ("down", "down_alert", "rest", "sploot", "side", "curl", "belly", "loaf", "dream", "nb_sleep")      # 과 sleep_* — 7번
FLOAT = .5          # cm (다 큰 몸): 누운 몸의 앞쪽·뒤쪽이 털 너머로 떠도 되는 높이
# 아직 고치지 않은 뜸 (458 때부터 있던 것, 고양이 모양이 확정되면 tools/lie_fit.py 로): 알리기만 하고 실패로 세지 않음. 고치면 지울 것
DOZE = ("sleep_loaf",)      # 머리를 든 채 조는 자세 (고양이는 앞발 모은 sleep_rest 도): 머리는 안 잼
FLOAT_TODO = set()      # 알고 있는 뜸 (look, 동작): 알리기만 함


def float_parts(rig, M, dom):
    """누운 몸을 앞쪽(가슴과 앞다리)·뒤쪽(엉덩이와 뒷다리) 점으로"""
    I = rig.IDX; rest = rig.rest_all(); E = getattr(rig, "EXTRA", []); nm = [n for n in I] + [None] * len(E); z = M['V'][:, 2]; zc, zh = rest[I["FL0"]][2], rest[I["HL0"]][2]; a = .22 * (zc - zh)
    def of(b, c): return b in [I[c + s + k] for s in "LR" for k in "012"] or (b >= rig.NJ and E[b - rig.NJ].get("g") == 5 and E[b - rig.NJ]["n"].replace("toe", "")[:1] == c)
    tr = np.array([b in (I["root"], I["spine"], I["chest"]) or (b >= rig.NJ and E[b - rig.NJ]["k"] == "mid" and E[b - rig.NJ].get("g") != 5) for b in range(len(rest))])[dom]
    F = np.array([of(b, "F") for b in range(len(rest))])[dom]; H = np.array([of(b, "H") for b in range(len(rest))])[dom]
    return {"앞쪽": np.nonzero((tr & (z > zc - a)) | F)[0][::3], "뒤쪽": np.nonzero((tr & (z < zh + a)) | H)[0][::3]}


def load(look):
    famload.setenv(look)
    import dogrig
    importlib.reload(dogrig)
    M = famload.model(look); A = famload.anim(look)
    return dogrig, M, A


def dominant(M):
    d = M['BI'][np.arange(len(M['BI'])), np.argmax(M['BW'], 1)]
    n = len(M['meta']['joints']) + len(M['meta'].get('extra') or [])          # 발가락 덧뼈(0.14.49)는 그 발로 셈
    for k, e in enumerate(M.get('hinges', []) + M.get('toes', [])): d[d == n + k] = e['p'] if e['k'] == 'toe' else e['b']
    return d


def torso_segments(rig, M):
    """몸통 마디: (시작 뼈, 끝 자리 뼈) 와 그 마디 점들로 잰 타원 반지름 (가로, 세로) — 쉬는 자세 기준"""
    I = rig.IDX
    rest = rig.rest_all()
    dom = dominant(M)
    names = ["root", "spine", "chest"]
    tors = set(I[n] for n in names) | set(range(rig.NJ, len(rest)))
    segs = [(I["root"], I["spine"]), (I["spine"], I["chest"]), (I["chest"], I["neck"])]
    V = M['V']
    tv = np.array([d in tors for d in dom])
    P = V[tv]
    out = []
    for a, b in segs:
        pa, pb = rest[a], rest[b]
        ax = pb - pa; L = np.linalg.norm(ax); u = ax / L
        t = (P - pa) @ u
        sel = (t > -.01) & (t < L + .01)
        q = P[sel] - pa - np.outer(t[sel], u); q = q[np.unique(np.round(P[sel], 6), axis=0, return_index=True)[1]]      # 겹친 점은 한 번만 (아래 다리와 같음)
        # 가로(x)·세로(몸 축에 수직인 위아래) 반지름: 가운데 60% 점의 75 번째 값 (털 빼고 살 기준 — 다리 뿌리 살은 바깥쪽이라 빠짐)
        up = np.cross(u, (1, 0, 0)); up /= np.linalg.norm(up)
        rx = np.percentile(np.abs(q[:, 0]), 75); ry = np.percentile(np.abs(q @ up), 75)
        off = np.median(q @ up)          # 몸통 가운데가 뼈선보다 아래(배 쪽)에 있음
        out.append(dict(a=a, b=b, L=L, rx=rx, ry=ry, off=off, up=up))
    return out


def skin(rig, M, rot, root, age, idx=None):
    R, T, S = rig.extras(rot, *rig.fk(rot, root, age))
    A, b = rig.skin_mats(R, T, S)
    V = M['V'] if idx is None else M['V'][idx]
    BI = M['BI'] if idx is None else M['BI'][idx]
    BW = M['BW'] if idx is None else M['BW'][idx]
    p = np.zeros_like(V)
    for k in range(4):
        i = BI[:, k]
        p += BW[:, k:k + 1] * (np.einsum('nij,nj->ni', A[i], V) + b[i])
    return p, (R, T, S)


def local(R, T, S, rest, j, p):
    """세계 점 p 를 뼈 j 의 쉬는 자세 좌표로 (몸 크기 배율 되돌림)"""
    return (p - T[j]) @ R[j] / S[j] + rest[j]


def joint_angles(rig, R, T, leg):
    I = rig.IDX
    paw = rig.PAW_FRONT if leg[0] == "F" else rig.PAW_HIND
    j0, j1, j2 = I[leg + "0"], I[leg + "1"], I[leg + "2"]
    pts = [T[j0], T[j1], T[j2], T[j2] + R[j2] @ paw]
    par = I["chest"] if leg[0] == "F" else I["root"]
    Rp = R[par]
    # 몸(가슴·골반) 기준 옆에서 본 각 (y 위, z 앞) — 꺾임 방향을 부호로
    loc = [Rp.T @ (p - T[par]) for p in pts]
    def seg_a(a, b):
        d = b - a
        return np.degrees(np.arctan2(d[2], -d[1]))       # 아래 = 0, 앞 = +
    a1, a2, a3 = seg_a(loc[0], loc[1]), seg_a(loc[1], loc[2]), seg_a(loc[2], loc[3])
    def wrap(x): return (x + 180) % 360 - 180
    return wrap(a2 - a1), wrap(a3 - a2), pts       # 가운데 관절(팔꿈치·무릎) 꺾임, 끝 관절(손목·비절) 꺾임 — 부호 있음


# 경첩 관절: (이름, 뼈 끝 글자, 굽힘 부호, 한도). 굽힘 부호: 그 뼈의 x 축 돌림(rx) 중 '굽힘' 쪽 (+1·−1).
# 한도 = 곧게 편 것 너머로 더 허용하는 각. 그 너머로 LIM.hyper 넘게 펴지면 실패 (팔꿈치·무릎·비절 0°, 손목은 디딜 때 발이 젖혀지므로 55°).
# rx(θ>0) 은 아래를 보던 뼈를 뒤로 돌림 → 팔꿈치 굽힘(아래팔이 앞으로) = −, 손목 굽힘(발이 뒤로 접힘) = +, 무릎 굽힘(정강이가 뒤로) = +, 비절 굽힘(발등이 앞으로) = −
HINGE = {"F": (("팔꿈치", "1", -1, 0.), ("손목", "2", 1, 55.)), "H": (("무릎", "1", 1, 0.), ("비절", "2", -1, 0.))}


def hinge(q):
    """뼈 지역 돌림 q 의 x 축(경첩) 둘레 각 (도) — 비틀림·옆 벌림 빼고"""
    w, x = q[0], q[1]
    a = 2 * np.degrees(np.arctan2(x, w))
    return (a + 180) % 360 - 180


def inner(a, b, c):
    u = a - b; v = c - b
    return float(np.degrees(np.arccos(np.clip(np.dot(u, v) / np.linalg.norm(u) / np.linalg.norm(v), -1, 1))))


def audit_look(look, ages=AGES, clip_filter=None, step=2):
    rig, M, A = load(look)
    I = rig.IDX; rest = rig.rest_all()
    dom = dominant(M)
    segs = torso_segments(rig, M)
    # 아랫다리·발 점 (팔꿈치·무릎 아래 뼈가 가장 큰 무게)
    lowv = {l: np.where((dom == I[l + "1"]) | (dom == I[l + "2"]))[0] for l in LEGS}
    footv = {l: np.where(dom == I[l + "2"])[0] for l in LEGS}
    # 앱의 땅 맞춤 점: 다리·귀·꼬리 뼈가 가장 큰 점 빼고 (DogRig ground)
    legb = set(I[l + str(k)] for l in LEGS for k in range(3))
    excl = legb | {I["earL"], I["earR"]} | set(I[t] for t in ("tail1", "tail2", "tail3", "tail4"))
    for k, e in enumerate(getattr(rig, "EXTRA", [])):
        if e["k"] in ("ear", "toe") or e.get("g") in (4, 5): excl.add(rig.NJ + k)
    ground = np.array([v for v in range(0, len(dom), max(1, len(dom) // 400)) if dom[v] not in excl])
    squash = min(.025, float(np.median(M['FL'][ground])) + .003)     # 앱 DogRig.groundSquash 와 같음
    # 넓적다리·위팔 둘레 (같은 다리 접힘 검사) — 그 뼈가 가장 큰 무게인 점들의 뼈선까지 거리 60 번째 값
    thigh = {}
    for l in LEGS:
        j0, j1 = I[l + "0"], I[l + "1"]
        P = np.unique(np.round(M['V'][dom == j0], 6), axis=0)      # 0.14.96 무늬 이음매에서 겹친 점은 한 번만 셈: 털 결만 바꿔 점이 갈려도 다리 굵기 값이 달라지지 않게
        pa, pb = rest[j0], rest[j1]; u = (pb - pa) / np.linalg.norm(pb - pa)
        t = np.clip((P - pa) @ u, 0, np.linalg.norm(pb - pa))
        r = np.linalg.norm(P - pa - np.outer(t, u), axis=1)
        thigh[l] = float(np.percentile(r, 60))
    hdix = np.nonzero(np.isin(dom, [I["head"], I["jaw"], I["neck"]]))[0][::3]; armix = np.nonzero(np.isin(dom, [I[a + k] for a in ("FL", "FR") for k in "12"]))[0][::2]
    fparts = float_parts(rig, M, dom); furm = float(np.median(M['FL'][ground]))
    # 서 있는 자세의 몸 폭 (엉덩이 / 가슴) — 쉬는 자세 그물에서
    V = M['V']
    zc, zh = rest[I["FL0"]][2], rest[I["HL0"]][2]
    def width(z0):
        s = np.abs(V[:, 2] - z0) < .012
        s &= V[:, 1] > .03
        return 2 * np.abs(V[s, 0]).max()
    hipw = width(zh) / width(zc)
    res = dict(look=look, hipw=round(hipw, 3), issues=[], stand={}, biped={})
    # 쉬는 자세(=선 자세 뼈대)의 관절 안쪽 각 — 이만큼 더 펴면 곧음
    rest_in = {}
    for l in LEGS:
        j0, j1, j2 = rest[I[l + "0"]], rest[I[l + "1"]], rest[I[l + "2"]]
        paw = j2 + (rig.PAW_FRONT if l[0] == "F" else rig.PAW_HIND)
        rest_in[l + "1"] = inner(j0, j1, j2); rest_in[l + "2"] = inner(j1, j2, paw)
    tb = BREED[look]
    # 몸길이 / 뒷다리 길이 (등 지렛대)
    trunk = np.linalg.norm(rest[I["chest"]] - rest[I["root"]]) + np.linalg.norm(rest[I["neck"]] - rest[I["chest"]])
    hl = sum(np.linalg.norm(rest[I[f"HL{k + 1}"]] - rest[I[f"HL{k}"]]) for k in range(2)) + np.linalg.norm(rig.PAW_HIND)
    res["lever"] = round(float(trunk / hl), 2)
    for age in ages:
        g = rig.growth(age)["g"] if age is not None else 1.0
        tag = "다큼" if age is None else f"{age}일"
        for name, c in A.items():
            if c['mask'] == 'head' or (clip_filter and name not in clip_filter):
                continue
            if not tb["biped"] and upright_clip(name, rig.CAT):
                continue
            # 갓 태어난 아기(3주 전)는 앱이 아기 동작만 고름 (Dog.swift baby: newborn·nb_*·wobble·안기기)
            if age is not None and age < 21 and not (c['tag'] in ("nb", "pup", "held") or name in BABY_CLIPS):
                continue
            n = c['n']
            worst = {}
            for k in range(0, n, step):
                rot, root = c['q'][k], c['p'][k]
                R, T, S = rig.extras(rot, *rig.fk(rot, root, age))
                # 1. 관절 방향 (쉬는 자세와 반대쪽으로 넘게 꺾임)
                for l in LEGS:
                    for nm, j, sgn, lim in HINGE[l[0]]:
                        f = hinge(rot[I[l + j]]) * sgn          # + = 굽힘, − = 펌 (쉬는 자세에서)
                        bad = -f - (180 - rest_in[l + j]) - lim
                        if bad > LIM['hyper']:
                            key = f"관절 {l}{nm} 꺾일 수 없는 쪽"
                            if bad > worst.get(key, (0,))[0]: worst[key] = (bad, k)
                # 1-2. 0.14.36 (형선님 12/22 '앉을 때 앞다리가 뒤로 휙 돌아 들어감'): 위팔이 어깨 뒤로 젖혀짐 — 가슴 기준 옆에서 본 위팔(어깨 → 팔꿈치)이
                # 아래에서 뒤로 SHOULDER_BACK 도 넘게 돌아감(팔꿈치가 어깨 높이 뒤 위로). 관절 방향 검사는 팔꿈치·손목 꺾인 쪽만 봐서,
                # 팔꿈치를 바른 쪽으로 접은 채 다리 전체가 어깨 뒤로 돌아 몸통 옆으로 들어간 식빵 자세(-119°)·식빵 → 엎드림(-154°)을 못 잡았음
                Rc = R[I["chest"]]
                for l in ("FL", "FR"):
                    d = Rc.T @ (T[I[l + "1"]] - T[I[l + "0"]])
                    ua = float(np.degrees(np.arctan2(d[2], -d[1])))
                    bad = -ua - SHOULDER_BACK
                    if bad > 0:
                        key = f"관절 {l}어깨 위팔이 뒤로 젖혀짐"
                        if bad > worst.get(key, (0,))[0]: worst[key] = (bad, k)
                # 2·3·4: 그물 점
                idx = np.concatenate([lowv[l] for l in LEGS])
                P, _ = skin(rig, M, rot, root, age, idx)
                off = 0
                for l in LEGS:
                    Pl = P[off:off + len(lowv[l])]; off += len(lowv[l])
                    dmax = 0.; rmin = 1.
                    for sg in segs:
                        a = sg['a']
                        q = local(R, T, S, rest, a, Pl) - rest[a]
                        u = (rest[sg['b']] - rest[a]); L = np.linalg.norm(u); u /= L
                        t = q @ u
                        inside = (t > .15 * L) & (t < .85 * L)
                        if not inside.any(): continue
                        w = q[inside] - np.outer(t[inside], u)
                        yy = w @ sg['up'] - sg['off']
                        r = np.sqrt((w[:, 0] / sg['rx']) ** 2 + (yy / sg['ry']) ** 2)
                        dep = (1 - r) * min(sg['rx'], sg['ry']) * S[a][0]
                        if float(dep.max()) > dmax:
                            dmax = float(dep.max()); rmin = min(sg['rx'], sg['ry']) * S[a][0]
                    # 한도: 몸통 반지름의 35% (아기·다 큰 몸 모두 같은 비율)
                    if dmax > LIM['body'] * rmin:
                        key = f"다리 살이 몸통 속 {l}"
                        if dmax * 100 > worst.get(key, (0,))[0]: worst[key] = (dmax * 100, k)
                    # 접힘: 발 점이 같은 다리 넓적다리 속
                    j0, j1 = I[l + "0"], I[l + "1"]
                    Pf = P[off - len(lowv[l]):off][np.isin(lowv[l], footv[l])]
                    if len(Pf):
                        q = local(R, T, S, rest, j0, Pf) - rest[j0]
                        u = rest[j1] - rest[j0]; L = np.linalg.norm(u); u /= L
                        t = q @ u
                        sel = (t > .1 * L) & (t < .9 * L)
                        if sel.any():
                            dd = thigh[l] - np.linalg.norm(q[sel] - np.outer(t[sel], u), axis=1)
                            dep = float(dd.max()) * S[j0][0]
                            if dep > LIM['fold'] * thigh[l] * S[j0][0]:
                                key = f"발이 넓적다리 속 {l}"
                                if dep * 100 > worst.get(key, (0,))[0]: worst[key] = (dep * 100, k)
                if name not in AIRBORNE:
                    # 앱의 땅 맞춤(DogRig.lowest)과 같이: 네 발바닥과 몸통·머리 겉면(2.5cm 눌림 허용)이 바닥 위가 되게 몸을 들어 올린 뒤, 다리 살이 바닥 밑으로 든 깊이
                    Pg, _ = skin(rig, M, rot, root, age, ground)
                    pw = [T[I[l + "2"]] + R[I[l + "2"]] @ ((rig.PAW_FRONT if l[0] == "F" else rig.PAW_HIND) * S[I[l + "2"]]) for l in LEGS]
                    lift = -min(min(p[1] for p in pw), float(Pg[:, 1].min()) + squash)
                    fy = -(float(P[:, 1].min()) + lift) * 100
                    if fy > LIM['floor'] * max(g, .5):
                        key = "바닥 밑"
                        if fy > worst.get(key, (0,))[0]: worst[key] = (fy, k)
                # 7. 누운 몸이 뜸 — 앞쪽·뒤쪽 가운데 하나라도 통째로 바닥에서 떨어져 있으면
                if (name in LYING or name.startswith("sleep_")) and k % (step * 10) == 0:
                    Pg, _ = skin(rig, M, rot, root, age, ground)
                    pw = [T[I[l + "2"]] + R[I[l + "2"]] @ ((rig.PAW_FRONT if l[0] == "F" else rig.PAW_HIND) * S[I[l + "2"]]) for l in LEGS]
                    lift = -min(min(p[1] for p in pw), float(Pg[:, 1].min()) + squash)
                    for nm, ix in fparts.items():
                        up = (float(skin(rig, M, rot, root, age, ix)[0][:, 1].min()) + lift - furm) * 100
                        if up > FLOAT:
                            if (look, name) in FLOAT_TODO: res.setdefault("todo", {})[f"{name}({tag}) {nm}"] = round(up, 1); continue
                            key = f"누운 몸 {nm}이 뜸"
                            if up > worst.get(key, (0,))[0]: worst[key] = (up, k)
                    if (name.startswith("sleep_") or name == "dream") and name not in DOZE and not (name == "sleep_rest" and look in ("cat", "siamese", "bengal")):      # 자는 머리: 바닥이나 그 밑의 앞발까지
                        H_ = skin(rig, M, rot, root, age, hdix)[0]; H_ = H_[H_[:, 1] < H_[:, 1].min() + .03]; A_ = skin(rig, M, rot, root, age, armix)[0]; up = 99.
                        for h_ in H_: n_ = A_[(np.abs(A_[:, 0] - h_[0]) < .01) & (np.abs(A_[:, 2] - h_[2]) < .012), 1]; up = min(up, h_[1] - max([-lift] + [float(y) for y in n_ if y < h_[1] + .004]))
                        up = (up - furm) * 100
                        if up > FLOAT and up > worst.get("자는 머리가 뜸", (0,))[0]: worst["자는 머리가 뜸"] = (up, k)
                # 6. 앞발 둘 다 든 자세 — 무게 중심과 받침
                pf = [T[I[l + "2"]] + R[I[l + "2"]] @ rig.PAW_FRONT for l in ("FL", "FR")]
                if c['tag'] == 'pose' and name not in AIRBORNE and min(p[1] for p in pf) > .03 * g:
                    Pall, _ = skin(rig, M, rot, root, age)
                    # 0.14.40c 무게 중심은 겉면 넓이로 무게를 줌 — 점 평균은 그물을 잘게 나눈 곳(입술·눈꺼풀)으로 쏠렸음 (눈꺼풀을 잘게 나누니 머리 쪽으로 2cm 옮겨 감)
                    if '_VA' not in M:
                        Tm = M['T']; V0 = M['V']; fa = np.linalg.norm(np.cross(V0[Tm[:, 1]] - V0[Tm[:, 0]], V0[Tm[:, 2]] - V0[Tm[:, 0]]), axis=1) / 6
                        va = np.zeros(len(V0)); np.add.at(va, Tm.ravel(), np.repeat(fa, 3)); M['_VA'] = va
                    com = (Pall * M['_VA'][:, None]).sum(0) / M['_VA'].sum()
                    sup = Pall[Pall[:, 1] < .008 * g]
                    if len(sup):
                        lo, hi = sup[:, 2].min(), sup[:, 2].max()
                        out = max(0., com[2] - hi - .01 * g, lo - com[2] - .01 * g)
                        key = "앞발 든 자세 무게 중심이 받침 밖"
                        if out * 100 > .5 and out * 100 > worst.get(key, (0,))[0]: worst[key] = (out * 100, k)
                    pit = np.degrees(np.arctan2((T[I["chest"]] - T[I["root"]])[1], abs((T[I["chest"]] - T[I["root"]])[2])))
                    if not tb["biped"] and pit > 40:
                        key = "두 발로 세운 몸 (이 종은 못 함)"
                        if pit > worst.get(key, (0,))[0]: worst[key] = (pit, k)
            # 7. 앉은 자세: 엉덩 관절이 넓적다리 길이의 절반보다 낮으면 엉덩이가 바닥에 눌려 다리가 뒤로 꺾임 (닥스훈트 0.14.35)
            if name in ("sit", "sit_lazy", "doze_sit", "lean", "pet_head"):
                R, T, S = rig.fk(c['q'][0], c['p'][0], age)
                th = np.linalg.norm(T[I["HL1"]] - T[I["HL0"]])
                hy = T[I["HL0"]][1] / th
                if hy < .5:
                    worst["앉은 엉덩 관절 높이 / 넓적다리 (0.5 아래)"] = (round(float(hy), 2), 0)
            for key, (v, k) in worst.items():
                res["issues"].append(dict(age=tag, clip=name, kind=key, val=round(v, 1), frame=k))
        # 5. 선 자세 (사진 표)
        for nm in ("stand", "walk"):
            c = A[nm]; kn = []; hk = []
            for k in range(0, c['n'], 2):
                R, T, S = rig.fk(c['q'][k], c['p'][k], age)
                for l in ("HL", "HR"):
                    j0, j1, j2 = I[l + "0"], I[l + "1"], I[l + "2"]
                    paw = T[j2] + R[j2] @ rig.PAW_HIND
                    kn.append(inner(T[j0], T[j1], T[j2])); hk.append(inner(T[j1], T[j2], paw))
            R, T, S = rig.fk(c['q'][0], c['p'][0], age)
            rump = T[I["HL0"]][1] / T[I["FL0"]][1]
            res["stand"][f"{tag} {nm}"] = dict(knee=round(float(np.mean(kn))), hock=round(float(np.mean(hk))), rump=round(float(rump), 3))
            if nm == "stand" and age is None:
                for key, v, (lo, hi) in (("서 있는 뒷무릎 각", np.mean(kn), tb["knee"]), ("서 있는 비절 각", np.mean(hk), tb["hock"]), ("엉덩이 / 어깨 높이", rump, tb["rump"])):
                    if not (lo <= v <= hi):
                        res["issues"].append(dict(age=tag, clip=nm, kind=key + f" (사진 {lo}~{hi})", val=round(float(v), 2), frame=0))
    if hipw > tb["hipw"]:
        res["issues"].append(dict(age="-", clip="몸", kind=f"엉덩이 폭 / 가슴 폭 (사진 {tb['hipw']} 아래)", val=round(hipw, 3), frame=0))
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--looks', default=",".join(famload.LOOKS))
    ap.add_argument('--ages', default="7,60,adult")
    ap.add_argument('--clips', default="")
    ap.add_argument('--json', default="")
    ap.add_argument('--fail', action='store_true')
    ap.add_argument('--step', type=int, default=2)
    ap.add_argument('--baseline', default="", help="기준 파일과 견줌: 반드시 0 인 문제가 있거나, 나머지 문제의 수·가장 큰 값이 기준보다 늘면 실패")
    ap.add_argument('--write-baseline', default="")
    a = ap.parse_args()
    ages = tuple(None if x == "adult" else int(x) for x in a.ages.split(","))
    allr = []
    for lk in a.looks.split(","):
        r = audit_look(lk, ages, set(a.clips.split(",")) if a.clips else None, a.step)
        allr.append(r)
        print(f"== {famload.NAMES_KO[lk]} ({lk}) · 엉덩이/가슴 폭 {r['hipw']} · 몸길이/뒷다리 {r['lever']} · 문제 {len(r['issues'])}")
        for k, v in r["stand"].items():
            print(f"   {k}: 무릎 {v['knee']}° 비절 {v['hock']}° 엉덩/어깨 {v['rump']}")
        for k, v in r.get("todo", {}).items(): print(f"   (남은 일) 누운 몸이 뜸: {k} {v}cm")
        by = {}
        for i in r["issues"]:
            by.setdefault(i["kind"], []).append(i)
        for kind, L in sorted(by.items()):
            L.sort(key=lambda i: -i["val"])
            ex = ", ".join(f"{i['clip']}({i['age']}) {i['val']}" for i in L[:6])
            print(f"   - {kind}: {len(L)}개 · {ex}")
    if a.json:
        json.dump(allr, open(a.json, 'w'), ensure_ascii=False, indent=1)
    n = sum(len(r["issues"]) for r in allr)
    print(f"POSEAUDIT 문제 {n}")
    # 종 × 문제 종류마다 (수, 가장 큰 값)
    summ = {}
    for r in allr:
        for i in r["issues"]:
            k = f"{r['look']}|{i['kind']}"
            c, m = summ.get(k, (0, 0.))
            summ[k] = (c + 1, max(m, float(i["val"])))
    if a.write_baseline:
        json.dump({k: dict(n=c, max=round(m, 2)) for k, (c, m) in sorted(summ.items())}, open(a.write_baseline, 'w'), ensure_ascii=False, indent=1)
    bad = []
    if a.baseline:
        base = json.load(open(a.baseline))
        for k, (c, m) in sorted(summ.items()):
            kind = k.split("|", 1)[1]
            if any(h in kind for h in HARD):
                bad.append(f"{k}: {c}개 (반드시 0)")
                continue
            b = base.get(k)
            if b is None: bad.append(f"{k}: 새로 생김 {c}개 · 가장 큰 값 {m:.1f}")
            elif c > b["n"] or m > b["max"] + .3: bad.append(f"{k}: {c}개·{m:.1f} (기준 {b['n']}개·{b['max']})")
        for k in sorted(base):
            if k not in summ: print(f"POSEAUDIT 나아짐 {k}: 기준 {base[k]['n']}개 → 0")
        # 0.14.51 입에 문 물건: 물 수 있는 장난감 전부가 입에 닿고 얼굴·목을 뚫지 않는지 (tools/hold_check.py) — 반드시 0
        import hold_check
        for lk in a.looks.split(","): bad += ["문 물건: " + x for x in hold_check.run(lk)]
        for x in bad: print("POSEAUDIT 늘어남 " + x)
    if (a.fail and n) or bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
