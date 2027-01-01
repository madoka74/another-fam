"""0.14.87 혀 모양 — 앱 FamCore/Tongue.swift 와 같은 셈 (preview.mouth_parts 가 씀, 검사: python3 tools/tongue.py).
전엔 납작한 공 하나를 입바닥 높이에 눕혀 앞으로만 밀어, 내민 혀가 아랫입술 테두리(입바닥보다 2~5mm 높음) 속을 뚫고 지나가 테두리가 혀 위로 겹쳐 보였음.
이제 혀는 휘는 판: 입 안에선 입바닥에 누웠다가 아랫입술 테두리를 타고 넘어, 나온 끝은 아래로 처짐. 테두리 높이는 종마다 몸 그물에서 잼 (적어 둔 값 없음).
좌표는 모두 쉬는 자세 턱 뼈 좌표 (턱과 같이 돌아감)."""
import numpy as np
NS, NC = 22, 16                                                    # 길이 마디, 둘레 점


def rim(V, BI, BW, jaw, tP, tS):
    """아랫입술 테두리 옆모습: (z 시작, 칸 넓이, 높이들). 혀 폭 안, 혀 가운데보다 앞의 턱 살에서 칸마다 가장 높은 점"""
    w = (BW * (BI == jaw)).sum(1)
    s = (w > .5) & (np.abs(V[:, 0]) < tS[0] * 1.1) & (V[:, 2] > tP[2]) & (V[:, 1] > tP[1] - tS[1] * 2)
    if not s.any(): return tP[2], .001, []
    z0 = float(tP[2]); dz = float(tS[2]) * .12
    n = int((V[s][:, 2].max() - z0) / dz) + 1
    h = np.full(n, -9.)
    k = ((V[s][:, 2] - z0) / dz).astype(int)
    np.maximum.at(h, k, V[s][:, 1])
    return z0, dz, [float(x) for x in h]


def shape(tP, tS, floor_top, lip_front, rm, tv, jaw, arch=0.):
    """혀 값 tv(0~1)·턱 벌림 jaw(라디안) → (점, 법선, 삼각형)"""
    W, H, L = map(float, tS)
    out = max(0., tv - .4) / .6
    up = min(1., tv * 2)
    z0, dz, hs = rm
    base = tP[1] + max(0., floor_top + H * .3 - tP[1]) * up
    back = tP[2] - L
    front = lip_front                                                # 끝 자리는 입술 앞에서, 처지기 시작하는 곳은 테두리 살 끝에서
    tip0 = tP[2] + L
    reach = max(0., front + L * .75 - tip0) * out                   # 끝이 입술 앞 제 반 길이의 75% 까지
    total = tip0 + reach - back
    m = H * .15
    # 가운데 선 높이: 입바닥, 테두리가 있는 곳은 테두리 위 (둘레는 완만한 비탈 .45 로 이어 오름)
    tops = [(z0 + dz * (i + .5), h + H + m) for i, h in enumerate(hs) if h > -1]
    def yc(z):
        y = base
        for zz, t in tops: y = max(y, t - .45 * max(0., abs(z - zz) - dz * .5))
        return base + (y - base) * up + arch * max(0., min(1., (back + L * 1.3 - z) / (L * 1.3))) ** 2
    bend = out * min(.95, .35 + 1.2 * max(0., jaw))                  # 입술을 넘은 끝이 처지는 각
    n = NS * 4
    P = np.zeros((n + 1, 2)); P[0] = [back, yc(back)]                # (z, y) — 작은 걸음으로 걸어 길이가 total 이 되게
    ds = total / n
    over = z0 + dz * len(hs) if hs else front
    ang = 0.; free = max(1e-6, L * .75)
    for i in range(n):
        z, y = P[i]
        if z < over:
            sl = (yc(z + ds) - y) / ds
            a = np.arctan(sl); P[i + 1] = [z + ds * np.cos(a), y + ds * np.sin(a)]; ang = a
        else:
            ang -= bend * ds / free * 1.6
            ang = max(ang, -bend)
            P[i + 1] = [z + ds * np.cos(ang), y + ds * np.sin(ang)]
    # 모난 곳 고르기
    for _ in range(3):
        Q = P.copy(); Q[1:-1] = (P[:-2] + 2 * P[1:-1] + P[2:]) / 4; P = Q
    pts = []
    for i in range(NS + 1):
        u = .5 - .5 * np.cos(np.pi * i / NS)                         # 양 끝에 촘촘히
        f = u * n; k = min(n - 1, int(f)); c = P[k] + (P[k + 1] - P[k]) * (f - k)
        a0, a1 = max(0, k - 2), min(n, k + 3); t = P[a1] - P[a0]; t = t / np.linalg.norm(t)
        x = 2 * u - 1
        e = (5. if arch > 0 else 2.) if x < 0 else 2. + 1.2 * out                          # 나온 혀 끝은 뾰족하지 않고 둥글넓적하게
        w = max(0., 1 - abs(x) ** e) ** (1 / e)
        th = max(0., 1 - x * x) ** .5
        for j in range(NC):
            q = 2 * np.pi * j / NC
            cx, sy = np.cos(q), np.sin(q)
            yy = H * th * sy
            if sy > 0: yy -= H * .30 * out * th * np.exp(-(cx / .22) ** 2)     # 가운데 얕은 골
            pts.append([W * w * cx, c[1] + yy * t[0], c[0] - yy * t[1]])
    pts = np.array(pts)
    tri = []
    for i in range(NS):
        for j in range(NC):
            a = i * NC + j; b = i * NC + (j + 1) % NC; c, d = a + NC, b + NC
            tri += [[a, b, c], [b, d, c]]
    tri = np.array(tri)
    N = np.zeros_like(pts)
    fn = np.cross(pts[tri[:, 1]] - pts[tri[:, 0]], pts[tri[:, 2]] - pts[tri[:, 0]])
    for k in range(3): np.add.at(N, tri[:, k], fn)
    l = np.linalg.norm(N, axis=1, keepdims=True)
    N = np.where(l > 1e-14, N / np.maximum(l, 1e-14), np.array([0, 0, 1.]))
    N[:NC] = [0, 0, -1.]
    return pts, N, tri


BASE, GROOVE, ROOT = np.array([.69, .39, .41]), np.array([.46, .23, .26]), np.array([.25, .085, .09])


def tint(u, c):
    """0.15.0 혀 빛 (u: 뿌리 0 ~ 끝 1, c: 옆 자리 −1~1, 윗면): 은은한 분홍, 가운데 얕은 홈은 짙고 뿌리로 갈수록 어둡고, 잔돌기 결. 앱 DogSkin.tongueTexture 와 같은 셈"""
    u, c = np.asarray(u, float), np.asarray(c, float); g = .75 * np.exp(-(c / .085) ** 2) * np.clip(u / .15, 0, 1) * np.clip((.96 - u) / .14, 0, 1); r = np.clip((.62 - u) / .55, 0, 1) ** 1.3
    f = 1 + .045 * np.sin(u * 95 + 3 * np.sin(c * 9)) * np.cos(c * 41) + .03 * np.sin(u * 61 + c * 23); e = 1 - .12 * np.clip((np.abs(c) - .6) / .4, 0, 1)
    q = BASE + (GROOVE - BASE) * g[..., None]; q = q + (ROOT - q) * r[..., None]; return np.clip(q * (f * e)[..., None], 0, 1)


def fine(P, N, k=4):
    """그림 도구용: 혀 그물을 k 배로 잘게 나누고 세모마다 빛깔 → (점, 법선, 세모, 세모 빛)"""
    A, B = P.reshape(NS + 1, NC, 3), N.reshape(NS + 1, NC, 3); A, B = (np.concatenate([q, q[:, :1]], 1) for q in (A, B)); ui, vi = np.linspace(0, NS, NS * k + 1), np.linspace(0, NC, NC * k + 1)
    def up(Q):
        a = np.minimum(ui.astype(int), NS - 1); f = (ui - a)[:, None, None]; Q = Q[a] * (1 - f) + Q[a + 1] * f; b = np.minimum(vi.astype(int), NC - 1); g = (vi - b)[None, :, None]; return Q[:, b] * (1 - g) + Q[:, b + 1] * g
    A, B = up(A), up(B); n, w = A.shape[:2]; i, j = np.meshgrid(np.arange(n - 1), np.arange(w - 1), indexing='ij'); a = (i * w + j).ravel(); T = np.concatenate([np.stack([a, a + 1, a + w], 1), np.stack([a + 1, a + w + 1, a + w], 1)]); uu = (i.ravel() + .5) / (n - 1); q = 2 * np.pi * (j.ravel() + .5) / (w - 1); u = .5 - .5 * np.cos(np.pi * uu)
    col = tint(u, np.cos(q)); col = np.where((np.sin(q) < 0)[:, None], np.array([.30, .115, .12]), col); return A.reshape(-1, 3), B.reshape(-1, 3), T, np.r_[col, col]


def of(look):
    import famload
    M = famload.model(look); m = M['meta']
    import dogrig as rig
    tP, tS = np.array(m['tongue']), np.array(m['tongueS'])
    if m.get('lipDrop'): M['V'] = M['V'].copy(); M['V'][np.array(m['lipDrop']['i']), 1] -= np.array(m['lipDrop']['d'])
    rm = rim(M['V'], M['BI'], M['BW'], rig.IDX['jaw'], tP, tS)
    global ARCH; ARCH = m.get('tongueArch', 0.)
    return M, tP, tS, m['mouthLow'][1] + m['mouthLowS'][1], m['mouth'][2] + m['mouthS'][2] + .0016, rm


def check(look):
    """내민 혀 폭 안에서 아랫입술·턱 살이 혀 윗면보다 위로 올라온 곳 (mm, 0 이 정상) · 턱 살이 혀 속을 뚫은 점 · 삼각형 방향"""
    import dogrig as rig
    M, tP, tS, fl, lf, rm = of(look)
    V = M['V']; w = (M['BW'] * (M['BI'] == rig.IDX['jaw'])).sum(1); V = V[(w > .5) & (np.abs(V[:, 0]) < tS[0] * .85)]
    res = []
    for tv, jaw in ((.25, .5), (.5, .85), (.8, .32), (.9, .1), (1., .12), (1., .3)):
        P, N, T = shape(tP, tS, fl, lf, rm, tv, jaw, ARCH)
        R = P.reshape(NS + 1, NC, 3)
        top, bot = R[:, NC // 4], R[:, 3 * NC // 4]
        cover = 0.; under = 0.
        for v in V:
            if v[2] < tP[2] or v[2] > P[:, 2].max(): continue
            i = int(np.argmin(np.abs(top[:, 2] - v[2])))
            k = int(np.argmin(np.abs(bot[:, 2] - v[2])))
            if v[1] > top[i, 1] and v[1] < top[i, 1] + .02: cover = max(cover, v[1] - top[i, 1])
        # 턱 밑으로 삐져나옴: 혀 점이 턱 살 가장 앞보다 뒤인데 턱 살 밑
        for p in P:
            if p[2] < V[:, 2].max():
                c = V[np.abs(V[:, 2] - p[2]) < .006]
                if len(c) and p[1] < c[:, 1].min(): under = max(under, c[:, 1].min() - p[1])
        res.append((tv, jaw, round(float(cover) * 1000, 2), round(float(under) * 1000, 2)))
    return res


if __name__ == '__main__':
    import sys, subprocess, os
    import famload
    if len(sys.argv) > 1:
        famload.setenv(sys.argv[1]); r = check(sys.argv[1]); bad = any((c > .15 and t >= .5) or u > 0 for t, _, c, u in r)
        print(famload.NAMES_KO[sys.argv[1]], '(혀, 턱, 입술이 혀 위로 mm, 턱 밑으로 mm)', r, '✗' if bad else 'ok'); sys.exit(bad)
    sys.exit(max(subprocess.call([sys.executable, __file__, l]) for l in famload.LOOKS))
