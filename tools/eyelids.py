"""0.14.46 눈꺼풀 = 얼굴 피부 (형선님 12/24 398 기기 화면): 몸 만들기(*_build.py)·그림기(preview)·검사(lid_check.py)가 같이 씀.
앱 DogSkin.swift 의 lidPos·lidDome·eyeFront 와 같은 식 — 고치면 둘 다"""
import numpy as np


def ss(x, a, b):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


# ───────────────────────── 0.14.46 눈꺼풀 = 얼굴 피부 (형선님 12/24 398 기기 화면) ─────────────────────────
# 눈을 감으면 눈 둘레 얼굴 그물(털·무늬 그대로)이 위아래에서 펴져 눈 앞을 덮고 가운데(조금 아래)에서 만남. 뜨면 그 살이 위아래로 접혀 물러남.
# 쉬는 자세 그물 점을 감은 정도 t(0~1)에 따라 옮김 — 점마다 t = .5 · 1 자리·법선을 몸 파일에 적고 앱(DogSkin.compute)·그림기(preview)가 2차 곡선으로 이음.
# 눈 받침(앱 DogSkin.buildFace 와 같은 자리·돌림·크기)을 기준으로 정규 좌표 (nx, ny = 눈알 테두리가 반지름 1, nz = 눈 반지름 단위 앞뒤)

def eye_spec(eye, R, shape=(1, 1, 1), tilt=0., k=.78, yaw=.10, base=(.92, .9, .92), zshift=.0012, flat=True, warp=None):
    """눈 받침 하나 꼴 (eye_carve 와 같은 값) — flat: 고양이 눈(앞뒤 .6 납작한 홍채 + 동공), 아니면 개 눈(공).
    warp: 몸을 적을 때 옮기는 함수(dogrig warp_p — 샴·벵갈·닥스 몸 펴기·머리 크기). 주면 눈 가운데를 옮기고, 눈 구멍 가로·세로 반지름에
    그 자리의 늘어남(앱 눈 크기는 그대로)을 곱함"""
    eye = np.asarray(eye, float); kx = ky = float(k)
    if warp is not None:
        c0 = np.array([eye[0], eye[1], eye[2]]); h = 1e-4
        f = lambda q: np.asarray(warp(np.array([q])), float)[0]
        kx *= (f(c0 + [h, 0, 0])[0] - f(c0 - [h, 0, 0])[0]) / (2 * h)
        ky *= (f(c0 + [0, h, 0])[1] - f(c0 - [0, h, 0])[1]) / (2 * h)
        eye = f(c0)
    return dict(eye=eye, R=float(R), es=np.asarray(base, float) * np.asarray(shape, float), tilt=float(tilt), k=float(k), kx=kx, ky=ky,
                yaw=float(yaw), zshift=float(zshift), flat=bool(flat))


# 0.14.72 아몬드 눈 (형선님 12/28 '실제 동물 눈은 좌우 끝이 가파르게 모이는 아몬드, 안쪽이 약간 내려간 배치'): 눈 구멍 꼴 = 두 눈꺼풀 호가 눈꼬리에서 만남.
# alm = [반너비, 윗높이, 아랫높이, 윗꼭대기 자리, 아랫꼭대기 자리] (눈알 반지름 단위, 자리는 반너비 비율로 바깥 +) — 없으면 옛 타원(kx, ky)
def rim_y(alm, x, up):
    """눈 구멍 가장자리 높이 (x: 바깥 + 정규 좌표). 위아래 모두 둥근 호 (윗호가 코 쪽으로 곧게 내려오면 노려보는 눈이 됨)"""
    a, hu, hd, pu, pd = alm[:5]; e = alm[5] if len(alm) > 5 else .92; e = np.where(up, e, alm[6]) if len(alm) > 6 else e           # 일곱째 = 아래 둥글기 (없으면 위와 같음)
    #          # 0.14.90 여섯째 = 둥글기 (.5 타원 ~ .92 아몬드, 없으면 .92)
    u = np.clip(np.asarray(x, float) / a, -1, 1); p = np.where(up, pu, pd)
    v = np.where(u > p, (u - p) / (1 - p), (u - p) / (1 + p))
    return np.where(up, hu, -hd) * (1 - v * v) ** e


def rim_r(alm, th):
    """가운데에서 th(바깥 0, 위 +) 쪽 구멍 가장자리까지 거리"""
    th = np.asarray(th, float); c, s = np.cos(th), np.sin(th); lo = np.zeros_like(th); hi = np.full_like(th, 1.5)
    for _ in range(40):
        m = (lo + hi) / 2; x, y = m * c, m * s
        ins = (np.abs(x) < alm[0]) & np.where(s >= 0, y <= rim_y(alm, x, True), y >= rim_y(alm, x, False))
        lo = np.where(ins, m, lo); hi = np.where(ins, hi, m)
    return lo


def _eye_frame(sp, s):
    """눈 받침 틀: 가운데, 축 (칸). 0.14.67 pitch = 위로 기울기 (얼굴이 비스듬한 만큼 — 없으면 0)"""
    c = np.array([s * sp['eye'][0], sp['eye'][1], sp['eye'][2] - sp['zshift']])
    a1, a2 = s * sp['yaw'], s * sp['tilt']; a3 = sp.get('pitch', 0.)
    Ry = np.array([[np.cos(a1), 0, np.sin(a1)], [0, 1, 0], [-np.sin(a1), 0, np.cos(a1)]])
    Rz = np.array([[np.cos(a2), -np.sin(a2), 0], [np.sin(a2), np.cos(a2), 0], [0, 0, 1]])
    Rx = np.array([[1, 0, 0], [0, np.cos(a3), np.sin(a3)], [0, -np.sin(a3), np.cos(a3)]])
    return c, Ry @ Rx @ Rz


def _to_eye(P, sp, s):
    c, M = _eye_frame(sp, s)
    L = (P - c) @ M
    R, es = sp['R'], sp['es']
    return np.stack([L[:, 0] / (es[0] * R), L[:, 1] / (es[1] * R), L[:, 2] / R], 1)


def _from_eye(Q, sp, s):
    c, M = _eye_frame(sp, s)
    R, es = sp['R'], sp['es']
    L = np.stack([Q[:, 0] * es[0] * R, Q[:, 1] * es[1] * R, Q[:, 2] * R], 1)
    return c + L @ M.T


def eye_front(sp, nx, ny):
    """앱 눈알 앞면 (정규 좌표 nz): 고양이 = 홍채(반지름 1, 앞뒤 .6)와 동공(z .52 에 .30·.62·.16), 개 = 공 — 받침 크기 es_z 곱함"""
    ez = sp['es'][2]
    r2 = nx ** 2 + ny ** 2
    if sp['flat']:
        f = .6 * np.sqrt(np.clip(1 - r2, 0, None))
        pu = 1 - (nx / .30) ** 2 - (ny / .62) ** 2
        f = np.where(pu > 0, np.maximum(f, .52 + .16 * np.sqrt(np.clip(pu, 0, None))), f)
        f = np.where(r2 < 1, f, -9.)
    else:
        f = np.where(r2 < 1, np.sqrt(np.clip(1 - r2, 0, None)), -9.)
    return f * ez


def gaze(g, s):
    """0.14.67 눈동자 돌림 (몸 파일 eyeGaze = 옆·위·구름 라디안): 받침을 기울인 만큼 되돌려 정면을 보고, 세로 동공이 앞에서 곧게 섬 — 앱 DogSkin.buildFace 와 같음"""
    a, b, c = s * g[0], g[1], s * (g[2] if len(g) > 2 else 0.)
    return np.array([[np.cos(a), 0, np.sin(a)], [0, 1, 0], [-np.sin(a), 0, np.cos(a)]]) @ np.array([[1, 0, 0], [0, np.cos(b), np.sin(b)], [0, -np.sin(b), np.cos(b)]]) \
        @ np.array([[np.cos(c), -np.sin(c), 0], [np.sin(c), np.cos(c), 0], [0, 0, 1]])


def lid_dome(sp, nx, ny):
    """감은 살이 지나는 매끈한 둥근 면 (정규 nz): 눈알 앞면(동공 볼록 포함)보다 늘 LID_GAP 넘게 앞 — 동공 둘레 좁은 볼록을 따라가면
    그물 삼각형이 그 사이로 처져 동공 끝이 뚫고 나왔음"""
    zmax = (.68 if sp['flat'] else 1.0) * sp['es'][2] + LID_GAP
    return zmax * np.sqrt(np.clip(1 - (nx ** 2 + ny ** 2) / LID_DOME_R ** 2, 0, None))


LID_DOME_R = 1.5       # 덮개면 둘레 (눈알 테두리 반지름 단위) — 눈알 옆이 얼굴 밖으로 나온 개(코카·닥스) 눈도 옆까지 덮게
LID_OV = .14           # 다 감으면 윗눈꺼풀이 아랫눈꺼풀을 덮는 만큼 (틈 없게)
LID_GAP = .10          # 감은 살이 눈알 앞면에서 떨어진 거리 (눈 반지름 단위, ≈ 1.2mm)
LID_BAND = 1.4         # 눈 구멍 가장자리에서 펴지는 살의 폭 (눈알 반지름 단위) — 이 밖은 그대로


def lid_line(sp, nx, s=1):
    """감은 눈꺼풀이 만나는 높이. 0.14.72 아몬드 눈은 눈꼬리(0)에서 가운데로 갈수록 살짝 내려온 부드러운 선 (bow) — 앱 LidSet.pos 와 같은 식"""
    b = sp.get('bow', 0.)
    if b <= 0: return np.full_like(nx, -.15 * sp['ky'])
    u = np.clip(s * nx / sp['kx'], -1, 1); return -(b + sp.get('lean', 0.) * u) * (1 - u * u)          # 0.15.0 lean: 기울기 큰 눈이 감길 때 노려보지 않게, 만나는 선의 바깥쪽을 내리고 안쪽을 올림


def lid_time(sp, nx, s, up, t):
    """0.14.99 (반쯤 감으면 노려보던 것 — 고양이만 켜는 값 sp['doze']): 반쯤 감을 때 윗눈꺼풀이 먼저, 바깥쪽은 더 먼저 내려오고 아랫눈꺼풀은 거의 다 감길 때 올라옴.
    뜬 눈(0)과 다 감은 눈(1)은 그대로, 값이 없으면(개) 옛 식 그대로 — 앱 LidSet.pos 와 같은 식"""
    if not sp.get('doze'): return t
    out = np.clip(s * nx / sp['kx'], -1, 1)               # 바깥 눈꼬리 1 · 안쪽 −1
    k = sp.get('lean', 0.); o2 = np.clip(out, -1, 1 - k); return np.where(up, t + t * (1 - t) * (-.20 + 1.0 * o2 + .6 * o2 ** 2 - .44 * k * (1 - out)), np.clip(t, 0, 1) ** (4 + 4.4 * k * out))


def lid_pos(Q, sp, t, s=1):
    """정규 좌표 점들 Q (nx, ny, nz, ye — ye: 그 점 쪽 눈꺼풀 가장자리 높이, 위 + · 아래 −)를 감은 정도 t 로 옮긴 자리 (정규 nx, ny, nz).
    가장자리에서 LID_BAND 안의 살을 만나는 선(yc)까지 늘여 펴고, 지나는 자리의 매끈한 덮개면(lid_dome)보다 늘 앞에 둠"""
    if sp.get('lead'): return lid_soft(Q, sp, t, s)
    nx, ny, nz, ye = Q[:, 0], Q[:, 1], Q[:, 2], Q[:, 3]
    kx, ky = sp['kx'], sp['ky']
    wx = 1 - ss(np.abs(nx), kx * .95, max(kx, 1.) + .55)   # 눈꼬리 밖으로 갈수록 덜 움직임
    yc = lid_line(sp, nx, s)                                 # 만나는 선: 가운데보다 조금 아래 (윗눈꺼풀이 더 많이 내려옴)
    ov = LID_OV * (1 - .6 * np.clip(nx / kx, -1, 1) ** 4 if sp.get('lean') else 1.)          # 기울기 큰 눈은 눈꼬리에서 선을 넘어 덮지 않게 (넘으면 눈꼬리에 살 조각이 섬)
    up = ye > yc                                          # 위·아래 눈꺼풀 (lid_morph 가 가장자리를 yc 위·아래로 갈라 둠 — 눈꼬리 가까이 윗살 가장자리가 0 아래일 수 있음)
    bd = sp.get('band', LID_BAND)                         # 0.14.67 고양이는 짧게 (eye_fit.py)
    ym = ye + np.where(up, bd, -bd)
    f = np.clip((ym - ny) / (ym - ye), 0, 1)              # 가장자리 1 → 띠 끝 0 (가장자리 안쪽 벽은 1)
    tgt = np.where(up, yc - ov, yc + LID_OV)
    y1 = ny + f * (tgt - ye)
    y1 = np.where(up, np.maximum(y1, tgt), np.minimum(y1, tgt))   # 가장자리보다 안쪽(구멍 벽·눈꼬리) 살은 만나는 선에 모임 — 넘어가지 않음
    wz = 1 - ss(nz, 1.0, 1.6)                            # 눈알보다 한참 앞 살(주둥이 옆·볼)은 안 끌어옴
    y1 = ny + wx * wz * (y1 - ny)
    t = lid_time(sp, nx, s, up, t)
    yt = ny + t * (y1 - ny)
    cov = lid_dome(sp, nx, yt) + np.where(up, .03, 0) * t
    if sp.get('lean'):          # 0.15.0 구멍 벽 살(가장자리보다 깊은 점)은 눈꺼풀 살보다 뒤에: 같은 덮개면에 놓이면 겹쳐서 가장자리에 검은 조각이 섞여 톱니로 보임 (앱 LidSet.pos 와 같은 식)
        nr = .6 * sp['es'][2] * np.sqrt(np.clip(1 - np.minimum(np.hypot(nx, ny), .985) ** 2, 0, None)); cov = cov - .08 * (1 - t ** 4) * np.clip((nr - .02 - nz) / .08, 0, 1)
    bl = np.clip(np.abs(yt - ny) / .04, 0, 1)            # 조금 움직인 점은 조금만 앞으로 (뜬 눈에서 튀지 않게)
    # 눈알 바로 둘레(눈알 테두리 반지름 1.12 안) 살은 감는 만큼 덮개면까지 — 코카처럼 눈알 옆이 얼굴 밖으로 나온 눈도 옆까지 덮이게
    bl = np.maximum(bl, t * (1 - ss(np.hypot(nx, yt), 1.15, LID_DOME_R)))
    zt = nz + bl * np.maximum(0, cov - nz)
    return np.stack([nx, yt, zt], 1)


def lid_soft(Q, sp, t, s=1):
    """0.15.0 부드러운 눈꺼풀 (spec lead = [가운데, 바깥으로, 양끝, 처짐] 이 있는 몸만 — 타샤): lid_pos 와 같은 좌표. 앱 LidSet.soft 와 같은 식
    · 윗선은 양끝이 먼저 내려와 반쯤 감아도 둥근 호, 아랫눈꺼풀은 t .6 부터
    · 눈꼬리 점은 안 움직이고, 가장자리에서 멀어질수록 가로로 넓게 편 움직임(Ds)을 써서 눈꼬리 옆 털이 뚝 끊겨 집히지 않음
    · 짙은 테(가장자리 .12)는 늘어나지 않고 그대로 내려와 감은 선이 가늚. 눈꼬리 밖 테는 만나는 선으로 모여 끝이 가늘게 사라짐
    · 덮개면은 눈알 바로 앞까지만, 구멍 벽 살은 눈꺼풀 살보다 뒤에 (눈꺼풀-방법 11: 겹치면 톱니)"""
    nx, ny, nz, ye = Q[:, 0], Q[:, 1], Q[:, 2], Q[:, 3]; ld = sp['lead']; a = np.abs(nx / sp['kx']); o = np.clip(s * nx / sp['kx'], -1, 1); b = sp['bow']
    yc = -(b + ld[3] * o) * (1 - o * o); up = ye > yc; sg = np.where(up, 1., -1.); h = (ny - ye) * sg; bd = sp.get('band', LID_BAND)
    ov = LID_OV * np.where(up, 1 - o * o, 1 - ss(a, .85, 1.05)); near = 1 - ss(a, 1., 1.2)
    D = ((ye - yc) * sg + ov) * near; D0 = D; Ds = (np.where(up, sp['alm'][1], sp['alm'][2]) + LID_OV + sg * b) * (1 - ss(a, .35, 1.45)); D = D + (Ds - D) * ss(h, 0., .25)
    y1 = ny - sg * D * (1 - ss(h, .12, bd)) * (1 - ss(nz, 1.0, 1.6)); y1 = yc + sg * (np.maximum(sg * (y1 - yc) + ov, np.minimum(.15 * np.maximum(h, 0), sg * (ny - yc) + ov)) - ov)
    tt = np.where(up, np.minimum(t + t * (1 - t) * (ld[0] + ld[1] * o + ld[2] * o * o), 1.), max(0., (t - .6) / .4) ** 2); yt = ny + tt * (y1 - ny)
    yt = np.where(h < 0, ye - sg * tt * D0 + sg * h * (1 - ss(tt, 0., .25)), yt)      # 구멍 벽 살은 감기 시작하면 곧 가장자리 줄 뒤로 모임 (가장자리 아래로 삐져나와 톱니로 보이던 것)
    cov = (.68 * sp['es'][2] + LID_GAP) * np.sqrt(np.clip(1 - (nx ** 2 + yt ** 2) / 1.25 ** 2, 0, None)) + np.where(up, .04, -.05) * tt
    nr = .6 * sp['es'][2] * np.sqrt(np.clip(1 - np.minimum(np.hypot(nx, ny), .985) ** 2, 0, None)); cov = cov - .08 * (1 - t ** 4) * np.clip((nr - .02 - nz) / .08, 0, 1)
    return np.stack([nx, yt, nz + np.clip(np.abs(yt - ny) / .10, 0, 1) * np.maximum(0, cov - nz)], 1)


def _vnormals(V, T):
    fn = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]])
    n = np.zeros_like(V)
    for j in range(3): np.add.at(n, T[:, j], fn)
    # 무늬 이음매로 갈린 같은 자리 점끼리 법선을 합침
    key = np.round(V / 1e-6).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    acc = np.zeros((inv.max() + 1, 3)); np.add.at(acc, inv, n)
    n = acc[inv]
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def lid_morph(V, N, T, PT, sp):
    """몸 그물(조각 0)의 눈 둘레 점 → 몸 파일 "lids": 눈 받침 꼴(spec)·점 번호(i)·쪽(s, 1 왼 −1 오)·정규 좌표와 가장자리 높이(q: nx ny nz ye)·
    감은 정도 .5 · 1 의 법선(nm·n1). 자리는 앱(DogSkin)·그림기(preview)가 lid_pos 와 같은 식으로 매 화면 셈.
    눈꺼풀 가장자리 높이(ye)는 그물에서 잼: 눈 구멍 바닥(앞을 보는 평평한 곳)을 뺀 위쪽 살 가운데 가장 낮은 곳·아래쪽 살 가운데 가장 높은 곳
    (가로 칸마다) — 코카처럼 눈 위 살이 눈 가운데보다 뒤로 물러난 얼굴도 같은 식으로"""
    idx, side, Qs = [], [], []
    body = (PT == 0)
    kx, ky = sp['kx'], sp['ky']
    for s in (1, -1):
        c, M = _eye_frame(sp, s)
        Q = _to_eye(V, sp, s)
        nl = N @ M                                         # 받침 좌표 법선
        rk = np.hypot(Q[:, 0], Q[:, 1]) / rim_r(sp['alm'], np.arctan2(Q[:, 1], s * Q[:, 0])) if sp.get('alm') else np.hypot(Q[:, 0] / kx, Q[:, 1] / ky)
        floor = (rk < .93) & (Q[:, 2] > -.12) & (Q[:, 2] < .02)   # 눈 구멍 바닥 (눈알 뒤 — 그대로)
        cand = body & (np.sign(V[:, 0]) == s) & ~floor & (np.hypot(Q[:, 0], Q[:, 1]) < max(kx, ky) + LID_BAND + .6) & (Q[:, 2] > -3.) & (Q[:, 2] < 1.6)
        i = np.nonzero(cand)[0]; q = Q[i]
        yc = lid_line(sp, q[:, 0], s); up = q[:, 1] > yc
        # 가장자리 높이 = 구멍 꼴(타원) + 가로 칸마다 그물이 그보다 안쪽(가운데 쪽)에 있는 만큼 (코카: 눈 위 살이 눈 가운데 가까이서 뒤로 물러남)
        ana = lambda x: ky * np.sqrt(np.clip(1 - (x / kx) ** 2, 0, None))
        a0 = ana(q[:, 0]); lo_ = a0
        if sp.get('alm'): a0 = rim_y(sp['alm'], s * q[:, 0], True); lo_ = -rim_y(sp['alm'], s * q[:, 0], False)
        ye = np.where(up, a0, -lo_)                          # 가장자리 = 구멍 꼴(타원). 그보다 안쪽 살은 lid_pos 가 만나는 선에 모음
        ye = np.where(up, np.maximum(ye, yc + .02), np.minimum(ye, yc - .02))
        q4 = np.concatenate([q, ye[:, None]], 1)
        q1 = lid_pos(q4, sp, 1., s)
        moved = np.abs(q1 - q).max(1) > 1e-5
        idx.append(i[moved]); side.append(np.full(moved.sum(), s)); Qs.append(q4[moved])
    idx = np.concatenate(idx); side = np.concatenate(side); Qs = np.concatenate(Qs)
    n0 = _vnormals(V, T)[idx]
    ns = []
    for t in (.5, 1.):
        W = V.copy()
        for sd in (1, -1):
            m = side == sd
            W[idx[m]] = _from_eye(lid_pos(Qs[m], sp, t, sd), sp, sd)
        nk = N[idx] + (_vnormals(W, T)[idx] - n0)        # 갈린 같은 자리 점은 원래 법선의 갈림을 그대로, 바뀐 만큼만 더함
        ns.append(nk / np.linalg.norm(nk, axis=1, keepdims=True))
    r = lambda a, d=6: [round(float(x), d) for x in np.asarray(a).ravel()]
    spec = {"eye": r(sp['eye']), "R": sp['R'], "es": r(sp['es']), "tilt": sp['tilt'], "kx": round(sp['kx'], 5), "ky": round(sp['ky'], 5), "yaw": sp['yaw'], "pitch": sp.get('pitch', 0.), "zshift": sp['zshift'],
            "flat": int(sp['flat']), "gap": LID_GAP, "band": sp.get('band', LID_BAND), "domeR": LID_DOME_R, "ov": LID_OV, "rigid": LID_RIGID}
    if sp.get('alm'): spec["alm"] = [round(float(x), 5) for x in sp['alm']]; spec["bow"] = sp.get('bow', 0.)
    if sp.get('doze'): spec["doze"] = 1
    if sp.get('lead'): spec["lead"] = [float(x) for x in sp['lead']]
    if sp.get('lean'): spec["lean"] = sp['lean']
    return {"spec": spec, "i": [int(x) for x in idx], "s": [int(x) for x in side], "q": r(Qs, 5), "nm": r(ns[0], 4), "n1": r(ns[1], 4)}


LID_RIGID = .30        # 감을 때 이만큼(눈 반지름 단위) 움직인 눈꺼풀 살은 머리 뼈만 따름 — 새끼는 목·머리 크기가 달라, 목 무게가 있는 눈 둘레 살이
                       # 눈알(머리를 따름)보다 덜 커져 다 감아도 눈이 반쯤 보였음. 뜬 눈(움직임 0)은 원래 무게 그대로라 튀지 않음


def arc_time(P0, P1, s, eye, t, doze):
    """접힌 눈꺼풀 줄(강아지)을 반쯤 감을 때: 윗눈꺼풀이 먼저 둥글게 내려오고 아랫눈꺼풀은 거의 다 감길 때 올라옴 — 강아지만 켜는 값 spec['dozeArc'] =
    [가운데가 먼저 내려오는 몫, 양 끝에 더하는 몫, 바깥쪽에 더하고 안쪽에서 빼는 몫, 눈 반 폭 m] (세 몫의 합은 1 아래). 뜬 눈(0)과 다 감은 눈(1)은 그대로, 값이 없으면 옛 식 — 앱 LidSet.pos 와 같은 식"""
    if not doze: return t
    s = np.asarray(s, float); x = np.clip(s * (P1[:, 0] - s * eye[0]) / doze[3], -1, 1)[:, None]; up = (P0[:, 1] > P1[:, 1])[:, None]
    return np.where(up, t + t * (1 - t) * (doze[0] + doze[1] * x * x + doze[2] * x), t ** 4)


def lid_arc(P0, P1, s, eye, t, doze=None):
    """0.14.67 접힌 눈꺼풀 줄 (tools/eye_patch.py): 눈 가운데에서 본 방향을 뜬 자리 P0 → 감은 자리 P1 로 고르게 돌리고 거리는 이어서 — 앱 LidSet.pos 와 같은 셈"""
    t = arc_time(P0, P1, s, eye, t, doze); c = np.asarray(s, float)[:, None] * [1, 0, 0] * eye[0] + np.array([0, eye[1], eye[2]])
    a, b = P0 - c, P1 - c; la = np.linalg.norm(a, axis=1, keepdims=True); lb = np.linalg.norm(b, axis=1, keepdims=True); a = a / la; b = b / lb
    th = np.arccos(np.clip((a * b).sum(1, keepdims=True), -1, 1)); st = np.sin(th); f = st > 1e-3; sd = np.where(f, st, 1)
    d = np.where(f, (np.sin((1 - t) * th) * a + np.sin(t * th) * b) / sd, (1 - t) * a + t * b)
    return c + d * ((1 - t) * la + t * lb)


def lid_rigid(lids, V, W):
    """눈꺼풀 점마다 머리 뼈만 따를 몫 (0 원래 무게 ~ 1 머리만): 쉬는 자리에서 움직인 거리 / (LID_RIGID × 눈 반지름) — 앱 DogSkin.compute 와 같은 셈"""
    i = np.array(lids['i']); R = lids['spec']['R']
    return np.clip(np.linalg.norm(W[i] - V[i], axis=1) / (LID_RIGID * R), 0, 1)


def lid_apply(V, N, lids, t):
    """몸 파일 "lids" 로 쉬는 자세 점·법선을 감은 정도 t 로 (그림기 — 앱 DogSkin.compute 와 같은 셈)"""
    if not lids or t <= 1e-4: return V, N
    sp = lids['spec']; sp = dict(eye=np.array(sp['eye']), R=sp['R'], es=np.array(sp['es']), tilt=sp['tilt'], kx=sp['kx'], ky=sp['ky'], yaw=sp['yaw'], pitch=sp.get('pitch', 0.), arc=sp.get('arc', 0), doze=sp.get('doze', 0), lead=sp.get('lead'), lean=sp.get('lean', 0.), band=sp.get('band', LID_BAND), alm=sp.get('alm'), bow=sp.get('bow', 0.), zshift=sp['zshift'], flat=bool(sp['flat']))
    i = np.array(lids['i']); s = np.array(lids['s'])
    nm = np.array(lids['nm']).reshape(-1, 3); n1 = np.array(lids['n1']).reshape(-1, 3)
    V = V.copy(); N = N.copy()
    if sp['arc']: V[i] = lid_arc(V[i], np.array(lids['p1']).reshape(-1, 3), s, sp['eye'], t, lids['spec'].get('dozeArc'))
    else:
        Q = np.array(lids['q']).reshape(-1, 4)
        for sd in (1, -1):
            m = s == sd
            V[i[m]] = _from_eye(lid_pos(Q[m], sp, t, sd), sp, sd)
    n0 = N[i]
    n = n0 + t * (4 * nm - 3 * n0 - n1) + t * t * (2 * n1 + 2 * n0 - 4 * nm)
    N[i] = n / np.linalg.norm(n, axis=1, keepdims=True)
    return V, N


def lid_dist(sp, P):
    """눈꺼풀 가장자리(구멍 테)에서 바깥으로의 거리 (눈알 반지름 단위, 두 눈 중 가까운 것). 구멍 안(벽·바닥)은 0"""
    out = np.full(len(P), 9.)
    for s in (1, -1):
        Q = _to_eye(P, sp, s)
        d = (np.hypot(Q[:, 0] / sp['kx'], Q[:, 1] / sp['ky']) - 1) * min(sp['kx'], sp['ky'])
        # 앞뒤로는 눈알 둘레 살만 (덮개면 높이 + .1 까지): 개 둘은 눈 구멍 둘레 바로 앞에 주둥이 옆·눈썹 살(눈알보다 1~3 반지름 앞)이 있어
        # 가로 거리만 보면 그 넓은 살까지 짙게 칠해져 털 없는 맨살처럼 보였음 (말티즈 6.9cm² · 코카 2.8cm²)
        ztop = (.68 if sp['flat'] else 1.0) * sp['es'][2] + LID_GAP + .1
        d = np.where((Q[:, 2] > -.6) & (Q[:, 2] < ztop) & (np.sign(P[:, 0]) == s), np.maximum(d, 0), 9.)
        out = np.minimum(out, d)
    return out


LID_BANDS = (.07, .15, .26)           # 눈꺼풀 가장자리 짙은 띠 (눈알 반지름 단위)
LID_AMT = (.58, .32, .11)             # 0.14.59 (형선님 12/26 '눈과 입의 검은 테두리를 지금보다 조금만 더 흐리게'): .78·.42·.14 → ×.75.
# 띠마다 짙은 빛(lidRGB) 섞는 양 — 가장자리에서 바깥 털빛으로 옅어짐


def lid_zones(sp, v, t, z, nxt, skip=None, keep=()):
    """lip_zones 와 같은 식: 눈꺼풀 가장자리 둘레 삼각형을 새 구역으로 → (새 z, [[새 구역, 본래 구역, 섞는 양, 1], ...]) — 끝 1 = 눈꺼풀 빛(lidRGB)"""
    c = v[t].mean(1)
    d = lid_dist(sp, c)
    b = np.select([d < LID_BANDS[0], d < LID_BANDS[1], d < LID_BANDS[2]], [1, 2, 3], 0)
    for k_ in keep: b = np.where(z == k_, 0, b)
    if skip is not None: b = np.where(skip, 0, b)
    z = z.copy(); shade = []
    for k in (1, 2, 3):
        s = (b == k)
        if not s.any(): continue
        cnt = np.bincount(z[s]); top = np.argsort(-cnt)[:3]; top = top[cnt[top] > 0]
        base_of = top[np.argmin(np.abs(z[s][:, None] - top[None, :]), 1)]
        idx = np.nonzero(s)[0]
        for base in top:
            sel = idx[base_of == base]
            z[sel] = nxt; shade.append([int(nxt), int(base), float(LID_AMT[k - 1]), 1]); nxt += 1
    return z, shade


def lid_amount(sp, P):
    """빛깔 그림(샴·벵갈)용: 눈꺼풀 가장자리 짙은 빛 섞는 양"""
    d = lid_dist(sp, P)
    return np.interp(d, [0, LID_BANDS[0] * .6, LID_BANDS[1], LID_BANDS[2] * 1.1], [LID_AMT[0], LID_AMT[0], LID_AMT[1] * .9, 0])
