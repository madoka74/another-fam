"""자세를 그려 보기 (도구 전용): 뼈 돌림 → 껍데기 겹 → three.js(헤드리스 크롬)로 그림. 앱 DogSkin 과 같은 식"""
import os, sys, json, numpy as np, subprocess, time, http.server, threading, functools
from dogrig import *
LOOK = os.environ.get("AF_LOOK", "")        # 'cocker' = 코카스패니얼 (개 뼈대에 다른 모양·빛깔, 0.12.6)
# 0.14.16: AF_LOOK=siamese → _siamese_cache.npz (몸 만들기 도구가 쓴 이름 = 모양 이름)
C = np.load(os.path.join(os.path.dirname(os.path.abspath(__file__)), f'_{LOOK}_cache.npz' if LOOK and LOOK != 'cocker' else ('_cat_cache.npz' if CAT else ('_cocker_cache.npz' if LOOK == 'cocker' else '_dog_cache.npz'))))
PV = '/home/claude/prev'
NSH = 18
# 0.14.46 눈 감은 정도 (0 뜸 ~ 1 감음) — 몸 파일 "lids" 로 눈 둘레 얼굴 점을 옮김 (앱 DogSkin.compute 와 같은 셈). AF_LIDV 또는 export(extra={"lid": …})
LIDV = float(os.environ.get('AF_LIDV', '0'))
_META = None
def _meta():
    global _META
    if _META is None:
        md = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
        mname = {'': ('cat' if CAT else 'dog'), 'cocker': 'cocker'}.get(LOOK, LOOK)
        raw = open(os.path.join(md, mname + '.bin'), 'rb').read(); _META = json.loads(raw[8:8 + int.from_bytes(raw[4:8], 'little')])
    return _META

def coat(age):
    if CAT:
        b = float(np.interp(age, [0, 14, 28, 56, 120, 180, 365, 730, 4380, 5110], [.15, .22, .32, .45, .60, .72, .88, 1.0, 1.0, .90]))
        l = float(np.interp(age, [0, 28, 56, 180, 365, 730], [.08, .14, .25, .50, .75, 1.0]))
        return b, l
    if LOOK == 'cocker':
        b = float(np.interp(age, [0, 14, 28, 56, 120, 180, 365, 3650, 4745], [.12, .18, .28, .45, .65, .80, 1.0, 1.0, .92]))
        l = float(np.interp(age, [0, 28, 56, 120, 180, 365, 548, 730], [.06, .10, .18, .30, .42, .70, .88, 1.0]))
        return b, l
    b = float(np.interp(age, [0, 14, 28, 56, 180, 365, 3650, 4745], [.10, .16, .27, .46, .80, 1.0, 1.0, .92]))
    l = float(np.interp(age, [0, 28, 56, 180, 365, 540], [.07, .14, .26, .60, .88, 1.0]))
    return b, l


def hinge_pairs(BI, BW):
    """0.14.40b 다리 경첩 둘레 점: 무게 큰 두 뼈가 다리의 부모·자식(어깨~팔꿈치~손목, 엉덩이~무릎~발목)이면 (부모 칸, 자식 칸, 자식 뼈) — 앱 DogData.hinge 와 같은 셈"""
    o = np.argsort(-BW, 1)
    k1, k2 = o[:, 0], o[:, 1]
    r = np.arange(len(BI))
    b1, b2 = BI[r, k1], BI[r, k2]
    w12 = BW[r, k1] + BW[r, k2]
    lo, hi = IDX["FL0"], IDX["HR2"]
    P = np.array(PARENT)
    leg = (b1 >= lo) & (b1 <= hi) & (b2 >= lo) & (b2 <= hi)
    c1 = leg & (P[np.clip(b2, 0, len(P) - 1)] == b1)          # b2 가 자식
    c2 = leg & (P[np.clip(b1, 0, len(P) - 1)] == b2)          # b1 이 자식
    ok = (c1 | c2) & (w12 > .85) & (BW[r, k2] > .04)
    pa = np.where(c1, k1, k2); pc = np.where(c1, k2, k1)
    child = np.where(c1, b2, b1)
    return ok, pa, pc, child


def hinge_arc(p, V, BI, BW, A, b, T):
    """0.14.40b 경첩 둘레 살을 관절 둘레 호로 섞음 (선형 섞기는 굽힐수록 바깥이 납작하게 꺼져 '종이 접힘'): 부모·자식 뼈로 옮긴 두 자리를
    자식 관절에서 본 방향으로 구면 보간, 길이는 선형. 나머지 무게(작음)는 선형 그대로"""
    ok, pa, pc, child = hinge_pairs(BI, BW)
    if not ok.any(): return p
    idx = np.nonzero(ok)[0]
    r = idx
    ia, ic = BI[r, pa[r]], BI[r, pc[r]]
    wa, wc = BW[r, pa[r]], BW[r, pc[r]]
    Va = np.einsum('nij,nj->ni', A[ia], V[r]) + b[ia]
    Vc = np.einsum('nij,nj->ni', A[ic], V[r]) + b[ic]
    lin = wa[:, None] * Va + wc[:, None] * Vc
    J = T[child[r]]
    va, vc = Va - J, Vc - J
    la, lc = np.linalg.norm(va, axis=1), np.linalg.norm(vc, axis=1)
    t = (wc / (wa + wc))[:, None]
    ua, uc = va / (la[:, None] + 1e-9), vc / (lc[:, None] + 1e-9)
    th = np.arccos(np.clip((ua * uc).sum(1), -1, 1))[:, None]
    st = np.sin(th)
    dirv = np.where(st > 1e-3, (np.sin((1 - t) * th) * ua + np.sin(t * th) * uc) / np.maximum(st, 1e-3), (1 - t) * ua + t * uc)
    arc = J + dirv * ((1 - t) * la[:, None] + t * lc[:, None])
    out = p.copy()
    out[r] = p[r] - lin + (wa + wc)[:, None] * arc
    return out


BREATH = ((.045, .030), (.070, .050))          # 0.14.87 갈비·배 (옆, 위아래) — 앱 SkinK.ribs·gut


def breathe(S):
    """0.14.87 숨: 환경값 AF_BREATH='가슴,배' (−1~1) 만큼 갈비·배 살을 부풀림 (앱 DogSkin.compute 와 같은 셈, 뼈 자리는 그대로)"""
    v = os.environ.get('AF_BREATH')
    if not v: return S
    a, g = map(float, v.split(',')); S = S.copy(); one = np.ones(3)
    k = {IDX['chest']: one + [BREATH[0][0] * a, BREATH[0][1] * a, 0], IDX['spine']: one + [BREATH[1][0] * g, BREATH[1][1] * g, 0]}
    from dogrig import EXTRA
    for i, m in k.items(): S[i] = S[i] * m
    for j, e in enumerate(EXTRA):
        if e['k'] == 'mid' and e.get('g') == 0: S[NJ + j] = S[NJ + j] * (k.get(e['a'], one) * (1 - e['t']) + k.get(e['b'], one) * e['t'])
    return S


def shells(rot, root_pos=(0, 0, 0), age=None, grav=(0, -1, 0), floor=None, nsh=NSH):
    R, T, S = extras(rot, *fk(rot, root_pos, age))      # 0.14.28 덧뼈 (닥스훈트 등뼈 7마디·귀 3마디) — 앱 DogRig.fkAll 과 같음
    A, b = skin_mats(R, T, breathe(S))
    V, N, CB, BI, BW = C['V'], C['N'], C['CB'], C['BI'], C['BW']
    rig = None; ldp = _meta().get('lipDrop')
    if ldp:                                                       # 0.15.0 벌리면 아랫입술 가운데가 곧게 내려감 (앱 DogSkin.compute 와 같은 셈)
        Rj = R[IDX['head']].T @ R[IDX['jaw']]; V = V.copy(); V[np.array(ldp['i']), 1] -= np.array(ldp['d']) * min(1., abs(float(np.arctan2(Rj[2, 1], Rj[1, 1]))) / ldp['a'])
    if LIDV > 0 and _meta().get('lids'):
        import eyelids as _DB
        V0 = V
        V, N = _DB.lid_apply(V, N, _meta()['lids'], LIDV)
        rig = (np.array(_meta()['lids']['i']), _DB.lid_rigid(_meta()['lids'], V0, V))
    p = np.zeros_like(V); n = np.zeros_like(V); cb = np.zeros_like(V)
    for k in range(4):
        i = BI[:, k]; w = BW[:, k:k+1]
        p += w * (np.einsum('nij,nj->ni', A[i], V) + b[i])
        n += w * np.einsum('nij,nj->ni', R[i], N)
        cb += w * np.einsum('nij,nj->ni', R[i], CB)
    if os.environ.get('AF_ARC', '1') != '0':
        p = hinge_arc(p, V, BI, BW, A, b, T)
    if rig is not None:
        # 0.14.46 감을 때 움직인 눈꺼풀 살은 머리 뼈 쪽으로 (eyelids.lid_rigid — 앱 DogSkin.compute 와 같은 셈)
        li, wr = rig; hd = IDX['head']
        ph = V[li] @ A[hd].T + b[hd]; nh = N[li] @ R[hd].T
        p[li] = p[li] + wr[:, None] * (ph - p[li])
        n[li] = n[li] + wr[:, None] * (nh - n[li])
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    d = n + cb; d /= np.linalg.norm(d, axis=1, keepdims=True)
    g = growth(age)['g'] if age is not None else 1.0
    cbd, cl = coat(age if age is not None else 1000)
    L = C['FL'] * (cbd + (cl - cbd) * C['LG']) / g
    droop = (.20 + .12 * C['LG'])[:, None] * np.asarray(grav)
    out = []
    for k in range(nsh):
        t = k / (nsh - 1)
        q = p + L[:, None] * (d * t + droop * t * t)
        if floor is not None: q[:, 1] = np.maximum(q[:, 1], floor + .0015 * t)
        out.append(q)
    return np.array(out), n, (R, T, S), g

def mouth_parts(m, R, T, S):
    """앱 DogSkin 과 같은 입 안 덩어리 (가운데, 반지름, 돌림, 빛깔) — 세계 좌표"""
    hd, jw = IDX['head'], IDX['jaw']
    hr, jr = REST[hd], REST[jw]
    def W(j, q, rs=None):
        return T[j] + R[j] @ ((np.asarray(q, float) - REST[j]) * S[j])
    out = []
    if m.get('mouthBag'): return out                              # 0.15.0 입 안이 몸 그물에 다 있음 (tools/cat_mouth.py)
    mP = np.array(m.get('mouth', [0, .2165, .176])); mS = np.array(m.get('mouthS', [.0135, .0055, .017]))
    # 0.14.53 입을 다물면 입천장·목구멍 덩어리를 위로 접음 (입술 사이로 비치지 않게) — 앱 DogSkin 과 같은 셈
    Rr = R[hd].T @ R[jw]; ko = float(np.clip(abs(np.arctan2(Rr[2, 1], Rr[1, 1])) / .12, .05, 1)); up = np.array([0, mS[1] * (1 - ko), 0])
    out.append((W(hd, mP + up), mS * [1, ko, 1] * S[hd], R[hd], [.62, .32, .34]))
    out.append((W(hd, mP + up - [0, 0, mS[2] * .62]), np.array([mS[0] * .6, mS[1] * 1.08 * ko, mS[2] * .36]) * S[hd], R[hd], [.20, .06, .07]))
    if 'mouthLow' in m:
        out.append((W(jw, m['mouthLow']), np.array(m['mouthLowS']) * S[jw], R[jw], [.48, .21, .23]))
    tP = np.array(m.get('tongue', [0, .2215, .176])); tS = np.array(m.get('tongueS', [.0078, .0028, .014]))
    # 입 안 벽 (DogSkin.apply): 머리 기준 턱 돌림 a 가 0.06 넘을 때
    Rrel = R[hd].T @ R[jw]
    a = np.arctan2(Rrel[2, 1], Rrel[1, 1])
    if abs(a) >= .06:
        lipY = mP[1] - mS[1] * .5
        Lm = max(.005, mP[2] + mS[2] + .0016 - jr[2]); dd = Lm * .30 * m.get('mouthWall', 1.)   # 0.14.44 앱과 같게
        U = np.array([0, lipY, jr[2] + dd]); Lw = jr + Rrel @ (U - jr)
        gap = np.linalg.norm(U - Lw)
        wv = max(mS[0], np.array(m.get('mouthLowS', [0, 0, 0]))[0])
        c, s_ = np.cos(a / 2), np.sin(a / 2); Rh = np.array([[1, 0, 0], [0, c, -s_], [0, s_, c]])
        out.append((W(hd, (U + Lw) / 2), np.array([wv * .92, max(.0006, gap * .62), dd * .95]) * S[hd], R[hd] @ Rh, [.24, .09, .10]))
    return [[list(map(float, c)), list(map(float, r)), np.asarray(M).tolist(), col] for c, r, M, col in out]


def _lowered(m):
    V = np.array(C['V']); d = m.get('lipDrop')
    if d: V[np.array(d['i']), 1] -= np.array(d['d'])
    return V


def tongue_mesh(m, R, T, S):
    """0.14.87 혀 (앱 FamCore/Tongue 와 같은 셈, tools/tongue.py) — 세계 좌표 점·법선·삼각형. 혀 내민 값은 AF_TONGUE (0~1)"""
    import tongue
    hd, jw = IDX['head'], IDX['jaw']
    tP, tS = np.array(m.get('tongue', [0, .2215, .176])), np.array(m.get('tongueS', [.0078, .0028, .014]))
    mP, mS = np.array(m.get('mouth', [0, .2165, .176])), np.array(m.get('mouthS', [.0135, .0055, .017]))
    Rr = R[hd].T @ R[jw]; a = abs(float(np.arctan2(Rr[2, 1], Rr[1, 1])))
    ft = m['mouthLow'][1] + m['mouthLowS'][1] if 'mouthLow' in m else tP[1]
    P, N, tri = tongue.shape(tP, tS, ft, mP[2] + mS[2] + .0016, tongue.rim(_lowered(m), C['BI'], C['BW'], jw, tP, tS), float(os.environ.get('AF_TONGUE', '0')), a, m.get('tongueArch', 0.))
    return dict(P=(T[jw] + ((P - REST[jw]) * S[jw]) @ R[jw].T).tolist(), N=(N @ R[jw].T).tolist(), T=tri.tolist(), col=[.92, .50, .55])


def export(name, rot, root_pos=(0, 0, 0), age=None, extra=None):
    global LIDV
    if extra and 'lid' in extra: LIDV = float(extra['lid'])
    sh, n, (R, T, S), g = shells(rot, root_pos, age, floor=0.0)
    hd = IDX['head']
    sc = S[hd]
    EY = tuple(C['EYE']) if 'EYE' in C.files else ((0.0215, .2375, .1772) if LOOK == 'cocker' else EYE)
    NS = tuple(C['NOSE']) if 'NOSE' in C.files else NOSE
    def hp(q): return (T[hd] + R[hd] @ ((np.array(q) - REST[hd]) * sc)).tolist()
    d = {"nsh": len(sh), "nv": sh.shape[1], "g": g, "eyeR": (float(C['EYER']) if 'EYER' in C.files else (.0102 if LOOK == "cocker" else EYE_R)) * sc[0],
         "eyes": [hp(EY), hp((-EY[0], EY[1], EY[2]))], "nose": hp(NS), "noseS": float(sc[0]), "joints": T.tolist(),
         "eyeSc": (np.asarray(sc) / sc[0]).tolist(), "headR": np.asarray(R[hd]).tolist(), "eyeYaw": _meta().get("eyeYaw", .10), "eyePitch": _meta().get("eyePitch", 0.), "eyeGaze": _meta().get("eyeGaze", [0, 0])}      # 0.14.46 앱처럼 눈도 머리 뼈 크기(가로·세로·앞뒤 따로)와 돌림을 따름
    if CAT:
        d["cat"] = 1; d["zones"] = np.bincount(C['TZ'], minlength=5).tolist()
        for k in ("eyeShape", "eyeTilt"):                       # 0.14.77 페르시안도 앱처럼 몸 파일의 눈 꼴로 (전엔 기본 꼴이라 줄인 눈알이 그림에서만 크게 남았음)
            if _meta().get(k): d[k] = _meta()[k]
        if _meta().get("pupil"): d["pupil"] = _meta()["pupil"]       # 0.14.90 동공 크기·코 그물 (앱 DogSkin.buildFace 와 같은 값)
        d["age"] = age; d["dark"] = float(np.interp(age if age is not None else 400, [0, 90, 365], [1, .5, 0]))
    if _meta().get("noseMesh"):      # 코 그물은 개·고양이 모두 (0.14.98 파인 콧구멍: s = 점마다 밝기)
        q = _meta()["noseMesh"]; P_ = np.array(q["p"]).reshape(-1, 3); N_ = np.array(q["n"]).reshape(-1, 3); wp = lambda a: (T[hd] + ((np.asarray(a) - REST[hd]) * sc) @ R[hd].T)
        d["noseMeshW"] = {"p": wp(P_).tolist(), "n": (N_ @ R[hd].T).tolist(), "t": np.array(q["t"]).reshape(-1, 3).tolist(), "s": q.get("s"), "holes": [[wp(np.array(h[:3])).tolist(), (np.array(h[3:]) * sc).tolist(), np.asarray(R[hd]).tolist()] for h in q["holes"]]}
    if LOOK == 'cocker':
        d["cocker"] = 1; d["zones"] = np.bincount(C['TZ'], minlength=3).tolist()
    if LOOK and LOOK != 'cocker':
        # 0.14.16: .bin 의 빛깔 값(zoneRGB·zoneRGBYoung·eyeRGB·noseRGB)으로 — 앱과 같은 식 (겹마다 뿌리 그늘 rootK → 1)
        md = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
        raw = open(os.path.join(md, LOOK + '.bin'), 'rb').read(); m = json.loads(raw[8:8 + int.from_bytes(raw[4:8], 'little')])
        dk = d.get("dark", 0); rk = m.get("rootK", .85)
        zc = [[[(a * (1 - dk) + b * dk) * (rk + (1 - rk) * k / (NSH - 1)) for a, b in zip(m["zoneRGB"][z], m["zoneRGBYoung"][z])] for k in range(NSH)] for z in range(len(m["zoneRGB"]))]
        d.update({"fur": m["fur"], "zcol": zc, "zones": m["zones"], "open": m.get("eyeShape", [1, 1])[1], "eyeShape": m.get("eyeShape"), "eyeTilt": m.get("eyeTilt", 0)})
        # 0.14.18: 눈·코 빛깔이 없는 몸 파일(닥스훈트 — 개 기본 빛깔)도 그릴 수 있게, 개 코 크기는 몸 파일의 noseS 로
        if "eyeRGB" in m: d["eyecol"] = [a * (1 - dk) + b * dk for a, b in zip(m["eyeRGB"], m.get("eyeRGBYoung", m["eyeRGB"]))]
        if "noseRGB" in m: d["nosecol"] = m["noseRGB"]
        if not CAT and "noseS" in m: d["noseDims"] = m["noseS"]
    # 0.14.40: 입 안 (앱 DogSkin.buildFace·apply 와 같은 덩어리 — 입천장·목구멍·입 안 벽은 머리, 입바닥·혀는 턱). 그림으로 벌린 입을 보려고
    try:
        md = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
        mname = {'': ('cat' if CAT else 'dog'), 'cocker': 'cocker'}.get(LOOK, LOOK)
        raw = open(os.path.join(md, mname + '.bin'), 'rb').read(); mm = json.loads(raw[8:8 + int.from_bytes(raw[4:8], 'little')])
        d["mouthParts"] = mouth_parts(mm, R, T, S); d["tongueMesh"] = tongue_mesh(mm, R, T, S)
        if "mouthZone" in mm: d["mouthZone"] = mm["mouthZone"]; d["zones"] = mm["zones"]
        if mm.get("zoneShade"): d["zoneShade"] = mm["zoneShade"]; d["lipRGB"] = mm.get("lipRGB", [.12, .09, .08]); d["lidRGB"] = mm.get("lidRGB", [.09, .07, .06])     # 0.14.42 입 둘레 구역 · 0.14.46 눈꺼풀 띠
        if mm.get("whiskers"):                                                       # 0.14.42 수염 (머리 뼈 돌림·자리·크기)
            d["whisk"] = {"pad": mm["whiskers"]["pad"], "len": mm["whiskers"]["len"], "thin": mm["whiskers"].get("thin", 1.), "rgb": mm["whiskers"].get("rgb", [.95, .94, .90]),
                          "R": R[hd].tolist(), "T": T[hd].tolist(), "S": sc.tolist(), "hr": REST[hd].tolist()}
        if mm.get("paint") and 'UV1' in C.files:
            d["paint"] = mm["paint"]; d["rootK"] = mm.get("rootK", .85)
            os.makedirs(PV + '/data', exist_ok=True); C['UV1'].astype('<f4').tofile(f'{PV}/data/uv1.bin')
    except Exception as ex:
        print('입 안 덩어리 없음:', ex)
    if extra: d.update(extra)
    os.makedirs(PV + '/data', exist_ok=True)
    sh.astype('<f4').tofile(f'{PV}/data/{name}.pos'); n.astype('<f4').tofile(f'{PV}/data/{name}.nrm')
    C['UV'].astype('<f4').tofile(f'{PV}/data/uv.bin'); C['T'].astype('<u4').tofile(f'{PV}/data/tri.bin')
    json.dump(d, open(f'{PV}/data/{name}.json', 'w'))

HTML = r'''<!doctype html><html><body style="margin:0;background:#777"><script type="importmap">{"imports":{"three":"./node_modules/three/build/three.module.js"}}</script>
<script type="module">
import * as THREE from 'three';
const q=new URLSearchParams(location.search); const names=q.get('n').split(','); const az=parseFloat(q.get('az')||'35'), el=parseFloat(q.get('el')||'12'), dist=parseFloat(q.get('d')||'0.75');
const cols=parseInt(q.get('cols')||names.length); const W=innerWidth,H=innerHeight;
const r=new THREE.WebGLRenderer({antialias:true}); r.setSize(W,H); document.body.appendChild(r.domElement); r.setScissorTest(true);
const fur=await new THREE.TextureLoader().loadAsync('fur.png'); fur.wrapS=fur.wrapT=THREE.RepeatWrapping; fur.colorSpace=THREE.SRGBColorSpace;
const ab=async u=>await (await fetch(u)).arrayBuffer();
const uv=new Float32Array(await ab('data/uv.bin')), tri=new Uint32Array(await ab('data/tri.bin'));
const scenes=[];
// 앱 DogSkin.catShell 과 같은 식 (털 끝 물듦: 구역마다 시작 높이와 빛깔)
const TS=[2,.70,.60,.50,2], TL=.30, TC=[[0,0,0],[.86,.82,.77],[.79,.75,.70],[.70,.66,.61],[0,0,0]];
function catColor(t,z,dk){ dk=dk||0; const w=[.80+.18*t,.76+.21*t,.71+.24*t]; if(z==4) return new THREE.Color().setRGB(...w); if(t<TS[z]-.04*dk) return new THREE.Color().setRGB(...w);
  const u=Math.min(1,(t-TS[z]+.04*dk)/TL); const c=TC[z].map(v=>v*(1-.12*dk)); return new THREE.Color().setRGB(w[0]+(c[0]-w[0])*u,w[1]+(c[1]-w[1])*u,w[2]+(c[2]-w[2])*u); }
for(const nm of names){ const [name,azo]=nm.split('@'); const s=new THREE.Scene(); s.background=new THREE.Color(0x8a8f96);
 s.add(new THREE.HemisphereLight(0xffffff,0x555a60,1.6)); const dl=new THREE.DirectionalLight(0xfff4e0,1.6); dl.position.set(1,2,1.5); s.add(dl);
 const J=await (await fetch('data/'+name+'.json')).json(); const pos=new Float32Array(await ab('data/'+name+'.pos')), nrm=new Float32Array(await ab('data/'+name+'.nrm'));
 const grp=new THREE.Group(); grp.scale.setScalar(J.g); s.add(grp);
 for(let k=0;k<J.nsh;k++){ const g=new THREE.BufferGeometry(); g.setAttribute('position',new THREE.BufferAttribute(pos.subarray(k*J.nv*3,(k+1)*J.nv*3),3));
  g.setAttribute('normal',new THREE.BufferAttribute(nrm,3)); g.setAttribute('uv',new THREE.BufferAttribute(uv,2)); g.setIndex(new THREE.BufferAttribute(tri,1));
  const t=k/(J.nsh-1);
  if(J.cat){ const mats=[]; let o=0; for(let z=0;z<J.zones.length;z++){ g.addGroup(o*3,J.zones[z]*3,z); o+=J.zones[z];
     const c=catColor(t,z,J.dark); mats.push(new THREE.MeshStandardMaterial({map:fur,color:c,roughness:0.9,alphaTest:k==0?0:Math.min(0.97,0.14+0.84*t),side:THREE.FrontSide})); }
   grp.add(new THREE.Mesh(g,mats)); continue; }
  if(J.cocker){ const ZC=[[.94,.80,.58],[.90,.70,.44],[.82,.52,.25]]; const mats=[]; let o=0; for(let z=0;z<3;z++){ g.addGroup(o*3,J.zones[z]*3,z); o+=J.zones[z];
     const f=0.82+0.18*t; mats.push(new THREE.MeshStandardMaterial({map:fur,color:new THREE.Color().setRGB(ZC[z][0]*f,ZC[z][1]*f,ZC[z][2]*f),roughness:0.9,alphaTest:k==0?0:Math.min(0.97,0.14+0.84*t),side:THREE.FrontSide})); }
   grp.add(new THREE.Mesh(g,mats)); continue; }
  const c=new THREE.Color().setRGB(0.80+0.20*t,0.75+0.24*t,0.70+0.27*t);
  const m=new THREE.MeshStandardMaterial({map:fur,color:c,roughness:0.9,alphaTest:k==0?0:Math.min(0.97,0.14+0.84*t),side:THREE.FrontSide});
  grp.add(new THREE.Mesh(g,m)); }
 const em=new THREE.MeshStandardMaterial({color:J.cat?(J.age!==null&&J.age<50?0x5478a8:0x6b99bd):(J.cocker?0x1c0f08:0x0b0705),roughness:0.08});
 for(const e of J.eyes){ const op=J.open===undefined?1:Math.max(.12,J.open); const eg=new THREE.Group(); eg.position.fromArray(e); if(J.cat){ eg.position.z-=.0012*J.noseS; } const es=J.cat?.92:(J.cocker?1:.86); eg.scale.set(es,op*es*(J.cat?.98:1),es); grp.add(eg);
  if(J.cat){ const ir=new THREE.Mesh(new THREE.SphereGeometry(J.eyeR,24,16),em); ir.scale.set(1,1,.6); eg.add(ir);
   const pu=new THREE.Mesh(new THREE.SphereGeometry(1,16,12),new THREE.MeshStandardMaterial({color:0x050505,roughness:.1})); pu.position.z=J.eyeR*.52; pu.scale.set(J.eyeR*.30,J.eyeR*.44,J.eyeR*.16); eg.add(pu);
   const rim=new THREE.Mesh(new THREE.SphereGeometry(J.eyeR*1.13,24,16),new THREE.MeshStandardMaterial({color:0x151313,roughness:.5})); rim.position.z=-J.eyeR*.32; rim.scale.set(1,1,.6); eg.add(rim); }
  else { const m=new THREE.Mesh(new THREE.SphereGeometry(J.eyeR,24,16),em); eg.add(m);
   const rim=new THREE.Mesh(new THREE.SphereGeometry(J.eyeR*1.16,24,16),new THREE.MeshStandardMaterial({color:J.cocker?0x1a0f0a:0x0e0c0c,roughness:.6})); rim.position.z=-J.eyeR*.30; rim.scale.set(1,1,.65); eg.add(rim); } }
 const nm2=new THREE.Mesh(new THREE.SphereGeometry(1,24,16),new THREE.MeshStandardMaterial({color:J.cat?0xc98a88:0x080808,roughness:0.25})); nm2.position.fromArray(J.nose); if(J.cat){ J.noseS*=.8; nm2.scale.set(.0085*J.noseS,.0040*J.noseS,.0042*J.noseS); nm2.position.y+=.0019*J.noseS; nm2.material.color.setHex(0xd98c94);
   const lo=new THREE.Mesh(new THREE.SphereGeometry(1,20,14),nm2.material); lo.position.fromArray(J.nose); lo.position.y-=.0021*J.noseS; lo.position.z-=.0004*J.noseS; lo.scale.set(.0047*J.noseS,.0040*J.noseS,.0036*J.noseS); grp.add(lo);
   const nmat=new THREE.MeshStandardMaterial({color:0x8a4a52,roughness:.5});
   for(const sx of [1,-1]){ const ns=new THREE.Mesh(new THREE.SphereGeometry(1,12,8),nmat); ns.position.fromArray(J.nose); ns.position.x+=sx*.0034*J.noseS; ns.position.y-=.0006*J.noseS; ns.position.z+=.0030*J.noseS; ns.scale.set(.0017*J.noseS,.0011*J.noseS,.0012*J.noseS); grp.add(ns); }
   const ph=new THREE.Mesh(new THREE.SphereGeometry(1,10,8),nmat); ph.position.fromArray(J.nose); ph.position.y-=.0068*J.noseS; ph.position.z-=.0010*J.noseS; ph.scale.set(.0007*J.noseS,.0032*J.noseS,.0010*J.noseS); grp.add(ph); } else { nm2.scale.set(.0125*J.noseS,.0095*J.noseS,.0085*J.noseS); nm2.material.roughness=.48; nm2.material.color.setRGB(.06,.055,.055);
   const hm=new THREE.MeshStandardMaterial({color:0x010101,roughness:.95}); const sx0=.0125*J.noseS, sy0=.0095*J.noseS, sz0=.0085*J.noseS;
   for(const sx of [1,-1]){ const h=new THREE.Mesh(new THREE.SphereGeometry(1,12,8),hm); h.position.fromArray(J.nose); h.position.x+=sx*sx0*.42; h.position.y-=sy0*.12; h.position.z+=sz0*.78; h.scale.set(sx0*.24,sy0*.20,sz0*.26); h.rotation.z=sx*.5; grp.add(h); }
   const gg=new THREE.Mesh(new THREE.SphereGeometry(1,10,8),hm); gg.position.fromArray(J.nose); gg.position.y-=sy0*.62; gg.position.z+=sz0*.62; gg.scale.set(sx0*.06,sy0*.40,sz0*.12); grp.add(gg); } grp.add(nm2);
 const fl=new THREE.Mesh(new THREE.PlaneGeometry(3,3),new THREE.MeshStandardMaterial({color:0x9a8f80,roughness:1})); fl.rotation.x=-Math.PI/2; s.add(fl);
 if(q.get('sk')){ for(const p of J.joints){const m=new THREE.Mesh(new THREE.SphereGeometry(.004),new THREE.MeshBasicMaterial({color:0xff0000,depthTest:false})); m.position.fromArray(p); m.renderOrder=9; grp.add(m);} }
 const cam=new THREE.PerspectiveCamera(30,1,0.01,10); const a=(az+parseFloat(azo||0))*Math.PI/180,e=el*Math.PI/180; const cy=parseFloat(q.get('cy')||'0.15')*J.g, dd=dist*(q.get('fit')?J.g:1), cz=parseFloat(q.get('cz')||'0')*J.g;
 cam.position.set(Math.sin(a)*Math.cos(e)*dd,cy+Math.sin(e)*dd,cz+Math.cos(a)*Math.cos(e)*dd); cam.lookAt(0,cy,cz); scenes.push([s,cam]); }
const rows=Math.ceil(names.length/cols), cw=W/cols, ch=H/rows;
scenes.forEach(([s,c],i)=>{const x=(i%cols)*cw,y=H-ch*(Math.floor(i/cols)+1); c.aspect=cw/ch; c.updateProjectionMatrix(); r.setViewport(x,y,cw,ch); r.setScissor(x,y,cw,ch); r.render(s,c);});
document.title='done';
</script></body></html>'''

_srv = None
def shot(names, out, az=35, el=12, d=0.75, cols=None, w=1400, h=700, cy=0.15, fit=False, sk=False, cz=0.0):
    global _srv
    open(PV + '/view.html', 'w').write(HTML)
    # 털 무늬: 색 + 높이(알파) — 앱처럼 겹마다 문턱으로 가닥을 오려 냄
    from PIL import Image
    md = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
    pre = 'cat_fur' if CAT else ('cocker_fur' if LOOK == 'cocker' else 'fur')
    ci = Image.open(os.path.join(md, pre + '_c.png')).convert('RGB'); hi = Image.open(os.path.join(md, pre + '_h.png')).convert('L')
    if os.path.lexists(PV + '/fur.png'): os.remove(PV + '/fur.png')
    Image.merge('RGBA', (*ci.split(), hi)).save(PV + '/fur.png')
    if _srv is None:
        h_ = functools.partial(http.server.SimpleHTTPRequestHandler, directory=PV)
        class Q(http.server.ThreadingHTTPServer):
            pass
        _srv = Q(('127.0.0.1', 8765), h_); _srv.RequestHandlerClass.log_message = lambda *a: None
        threading.Thread(target=_srv.serve_forever, daemon=True).start()
    from playwright.sync_api import sync_playwright
    with sync_playwright() as p:
        b = p.chromium.launch(args=['--use-gl=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'])
        pg = b.new_page(viewport={'width': w, 'height': h})
        url = f"http://127.0.0.1:8765/view.html?n={','.join(names)}&az={az}&el={el}&d={d}&cols={cols or len(names)}&cy={cy}&cz={cz}" + ('&fit=1' if fit else '') + ('&sk=1' if sk else '')
        pg.on('console', lambda m: print('JS:', m.text) if m.type == 'error' else None)
        pg.goto(url); pg.wait_for_function("document.title=='done'", timeout=120000); pg.wait_for_timeout(300)
        pg.screenshot(path=out); b.close()

if __name__ == '__main__':
    rot = np.tile(QI, (NJ, 1))
    export('rest', rot)
    shot(['rest@0', 'rest@40', 'rest@90', 'rest@200'], '/home/claude/prev/rest.png', az=0, cols=4, w=1600, h=520, d=0.95)
    shot(['rest@0', 'rest@35'], '/home/claude/prev/face.png', az=0, el=5, cols=2, w=1200, h=600, d=0.36, cy=0.225)
    ages = [0, 10, 21, 56, 120, 365]
    for a in ages: export(f'age{a}', rot, age=a, extra={"open": 0.01 if a < 12 else 1})
    shot([f'age{a}@40' for a in ages], '/home/claude/prev/ages.png', az=0, cols=6, w=1800, h=420, d=0.95)
    shot([f'age{a}@30' for a in ages[:4]], '/home/claude/prev/ages_fit.png', az=0, cols=4, w=1600, h=500, d=0.95, fit=True)
