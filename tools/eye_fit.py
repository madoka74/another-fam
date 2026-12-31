#!/usr/bin/env python3
"""고양이 눈알과 눈 둘레 살 사이 빈 곳 없애기 (0.14.67, 형선님 12/27 '타샤 눈알의 아래쪽이 안쪽으로 푹 들어가서 바깥쪽과 공간이 크게 있어 … 눈 사이 간격을 조금만 넓혀줘').
까닭: 앞뒤로 납작한 눈알을 정면으로 똑바로 세웠는데, 눈 자리 얼굴은 위·바깥으로 비스듬함 (페르시안 옆 22°·위 14°). 눈 구멍 위쪽 살은 눈알 겉과 나란한데
아래·안쪽 살은 눈 반지름의 절반(6~7mm) 앞에 있어, 위에서 보면 그 사이가 빈 구덩이로 보였음.
고침: ① 눈을 얼굴이 비스듬한 쪽으로 조금 기울이고(정면을 보는 느낌이 남게 다는 아님) ② 구멍 가장자리 높이의 평균이 눈알 겉과 맞게 눈을 앞으로
③ 남은 차이는 가장자리 살을 눈알에 붙이며 바깥 살로 매끈하게 이음. 점·삼각형·빛깔은 그대로, 눈 둘레 점의 자리만 바뀜.
쓰기: python3 tools/eye_fit.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eyelids as EL
MODEL = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
# 눈 틀 방향(옆·위 °) · 눈을 바깥으로 옮김(m, 한쪽)
LOOKS = {'cat': dict(yaw=14., pitch=10., dx=.0012), 'siamese': dict(yaw=13., pitch=8., dx=0.), 'bengal': dict(yaw=14., pitch=9., dx=0., corner=.42)}
TH = .07           # 가장자리 살이 홍채 겉보다 앞인 만큼 (눈 반지름)
BAND = .95         # 감을 때 펴지는 살의 폭 (눈 반지름) — 눈두덩·이마 살은 두고 눈 바로 둘레만 (전 1.4)
OUT = 2.3          # 이 밖(눈알 반지름)의 살은 그대로


def edge_height(V, T, sp, s, k=1.07, n=64):
    """눈 구멍 가장자리(구멍 꼴의 k 배)에서 얼굴 겉 높이를 둘레 각마다 (눈 틀 정규 좌표 nz) — 매끈하게"""
    c, M = EL._eye_frame(sp, s); near = (np.linalg.norm(V[T] - c, axis=2) < sp['R'] * 5).all(1); A, B, C = (V[T[near, i]] for i in range(3))
    e1, e2 = B - A, C - A; D = -M[:, 2]; p = np.cross(D, e2); det = (e1 * p).sum(1); ok = np.abs(det) > 1e-15; inv = np.where(ok, 1 / np.where(ok, det, 1), 0); out = []
    for a in np.linspace(0, 2 * np.pi, n, endpoint=False):
        rr = float(EL.rim_r(sp['alm'], a)) * k if sp.get('alm') else 1.; ax_, ay_ = (s * rr * np.cos(a), rr * np.sin(a)) if sp.get('alm') else (sp['kx'] * k * np.cos(a), sp['ky'] * k * np.sin(a))      # 0.14.72 아몬드 구멍이면 그 꼴로 (a = 바깥 0)
        P = EL._from_eye(np.array([[ax_, ay_, 4.]]), sp, s)[0]; tv = P - A; u = (tv * p).sum(1) * inv; q = np.cross(tv, e1); v = (q @ D) * inv; t = (e2 * q).sum(1) * inv
        h = ok & (u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9) & (t > 0); out.append(4 - t[h].min() / sp['R'])
    F = np.fft.fft(out); F[np.abs(np.fft.fftfreq(n, 1 / n)) > 5] = 0; return np.real(np.fft.ifft(F))


at = lambda e, th: np.interp(th, np.linspace(0, 2 * np.pi, len(e), endpoint=False), e, period=2 * np.pi)


def pupil_lean(sp, g, n=161):
    """앞에서 본 눈동자(홍채 위로 드러난 부분)의 기울기: 높이에 따라 옆으로 밀리는 만큼 (0 = 곧음). 왼눈"""
    Mh = EL._eye_frame(sp, 1)[1] @ np.diag(sp['es']); x = np.linspace(-1.1, 1.1, n); X, Y = np.meshgrid(x, x)

    def front(A, c):
        """앞(+z)에서 본 타원체 겉 높이: 단위 공을 A 로 늘이고 c 로 옮긴 것"""
        B = np.linalg.inv(A); o = np.stack([X - c[0], Y - c[1], np.full_like(X, -c[2])], -1) @ B.T; d = B[:, 2]; qa = d @ d; qb = o @ d; D = qb ** 2 - qa * ((o ** 2).sum(-1) - 1)
        return np.where(D > 0, (-qb + np.sqrt(np.maximum(D, 0))) / qa, -9)
    G = EL.gaze(g, 1); pu = front(Mh @ G @ np.diag([.30, .62, .16]), Mh @ G @ [0, 0, .52]) > front(Mh @ np.diag([1, 1, .6]), np.zeros(3)); px, py = X[pu], Y[pu]
    return float(np.cov(px, py)[0, 1] / py.var())


def gaze_mid(sp, el=20., n=161):
    """눈동자가 눈 구멍 한가운데에 곧게 보이게 하는 눈동자 돌림 (옆·위·구름) — 머리 앞에서 el° 위에서 봄 (사람은 팸을 위에서 봄). 0.14.75 형선님 '항상 가운데 있어야지':
    전엔 눈알을 기울인 만큼 눈동자를 아래로 되돌린 데다 구멍 위쪽이 더 넓어, 크게 뜨면 눈동자가 아래에 있었음"""
    e = np.radians(el); Rv = np.array([[1, 0, 0], [0, np.cos(e), -np.sin(e)], [0, np.sin(e), np.cos(e)]]); M = Rv @ EL._eye_frame(sp, 1)[1] @ np.diag(sp['es'])
    t = np.linspace(0, 2 * np.pi, 361)[:-1]; r = EL.rim_r(sp['alm'], t); rim = np.stack([r * np.cos(t), r * np.sin(t), .6 * np.sqrt(np.clip(1 - r * r, 0, None))], 1) @ M.T
    up = M @ [0, 1, 0]; mid = (rim.max(0) + rim.min(0)) / 2

    def f(g):
        # 눈동자(납작한 타원체)의 앞 가운데와 세로축
        G = M @ EL.gaze(g, 1); c = G @ [0, 0, .62]; a = G @ [0, 1, 0]; return [c[0] - mid[0], c[1] - mid[1], .3 * a[0]]
    g = np.zeros(3)                                              # 식 셋·모르는 값 셋 → 뉴턴 (0.14.91 scipy 없이)
    for _ in range(30):
        y = np.array(f(g)); g = g - np.linalg.solve(np.stack([(np.array(f(g + d)) - y) / 1e-6 for d in np.eye(3) * 1e-6], 1), y)
    return g


def iris_edge(sp):
    k = max(sp['kx'], sp['ky']); return .6 * np.sqrt(max(0, 1 - k * k)) * sp['es'][2]


def fix(look, src=None, dst=None):
    P = LOOKS[look]; path = os.path.join(MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('eyeFit'): print(look, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); tail = b[nv * 84 + nt * 12:]
    V, N = rec[:, :3].astype(float), rec[:, 3:6].astype(float); V0 = V.copy(); nm = [j['n'] for j in m['joints']]; b1 = np.rint(rec[:, 13]).astype(int); ear = np.isin(b1, [nm.index('earL'), nm.index('earR')])
    Z = np.repeat(np.arange(len(m['zones'])), m['zones']); s0 = m['lids']['spec']; old = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True)
    new = dict(old, yaw=float(np.radians(P['yaw'])), pitch=float(np.radians(P['pitch'])), eye=old['eye'] + [P['dx'], 0, 0], band=BAND); zt = iris_edge(old) + TH; R = old['R']
    mouth = np.zeros(nv, bool); mouth[T[Z == m.get('mouthZone', -1)]] = True
    # 옛 가장자리 높이 (구멍 벽을 줄일 때), 눈을 앞뒤로 얼마나
    E0 = {s: edge_height(V, T, old, s) for s in (1, -1)}

    def lateral(new):
        """눈을 옆으로 옮긴 만큼 둘레 살도 (바깥으로 갈수록 덜) → 새 틀에서 자리"""
        W = V0.copy()
        for s in (1, -1):
            Q = EL._to_eye(V0, old, s); rho = np.hypot(Q[:, 0], Q[:, 1]); w = (1 - EL.ss(rho, 1., 2.9)) * (np.sign(V0[:, 0]) == s) * (np.abs(Q[:, 2]) < 2.6) * ~ear
            W += w[:, None] * (np.array([s, 1, 1]) * (P['dx'], 0, 0))
        return W
    ANG = np.linspace(0, 2 * np.pi, 64, endpoint=False)

    def rim_in(new, s):
        """옛 가장자리 점들이 새 틀에서 놓이는 높이 (기울인 틀로 다시 쏘면 옛 구멍 안에 떨어지는 쪽이 있어, 점을 따라감)"""
        q = np.stack([old['kx'] * 1.07 * np.cos(ANG), old['ky'] * 1.07 * np.sin(ANG), E0[s]], 1); return EL._to_eye(EL._from_eye(q, old, s) + [s * P['dx'], 0, 0], new, s)[:, 2]
    W = lateral(new); f = np.mean([rim_in(new, s).mean() for s in (1, -1)]) - zt
    ax = EL._eye_frame(new, 1)[1][:, 2]; new['eye'] = new['eye'] + ax * f * R
    gap0 = max((E0[s] - iris_edge(old)).max() for s in (1, -1)) * R
    for s in (1, -1):
        Q0 = EL._to_eye(V0, old, s); Q1 = EL._to_eye(W, new, s); rk = np.hypot(Q0[:, 0] / old['kx'], Q0[:, 1] / old['ky']); rho = np.hypot(Q0[:, 0], Q0[:, 1]); th = np.arctan2(Q0[:, 1] / old['ky'], Q0[:, 0] / old['kx'])
        sel = (np.sign(V0[:, 0]) == s) & (rho < OUT) & (Q0[:, 2] > -1.) & (Q0[:, 2] < 2.2) & ~ear & (N[:, 2] > -.5)
        e1 = at(rim_in(new, s), th); e0 = at(E0[s], th); k0 = max(old['kx'], old['ky']); w = 1 - EL.ss(rho, k0 * 1.06, OUT)
        # 바깥 눈꼬리를 뾰족하게 늘임 (벵갈: 전엔 눈알 바깥 끝이 얼굴 밖으로 나와 아몬드 꼴로 보였음 — 틈을 없애도 그 꼴이 남게)
        co = P.get('corner', 0.) * np.maximum(0, np.cos(np.arctan2(Q0[:, 1], Q0[:, 0] * s))) ** 6; kk = np.minimum(.99, k0 * (1 + co)); zt = .6 * np.sqrt(1 - kk ** 2) * old['es'][2] + TH
        tgt = Q0.copy(); tgt[:, 0] *= 1 + co; tgt[:, 2] = Q1[:, 2] + (zt - e1)
        # 구멍 안(벽·바닥): 바닥은 눈알 뒤 그대로, 벽은 새 가장자리 높이까지로 줄임
        u = np.clip((Q0[:, 2] + .05) / (e0 + .05), 0, 1.15); wall = -.05 + u * (zt + .05); inside = 1 - EL.ss(rk, .98, 1.10)
        tgt[:, 2] = tgt[:, 2] * (1 - inside) + wall * inside
        Q = Q1 + w[:, None] * (tgt - Q1); X = EL._from_eye(Q, new, s); V[sel] = X[sel]
        oth = (np.sign(V0[:, 0]) == s) & ~sel; V[oth] = W[oth]
    d = np.linalg.norm(V - V0, axis=1); n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = d > 1e-7; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    rec[:, :3] = V; rec[:, 3:6] = N; m['lids'] = EL.lid_morph(rec[:, :3].astype(float), N, T, np.where(ear, 1, 0), new)
    r = lambda a: [round(float(x), 6) for x in a]
    m['eye'] = r(new['eye']); m['eyeYaw'] = round(new['yaw'], 6); m['eyePitch'] = round(new['pitch'], 6); m['eyeFit'] = 1
    # 눈알을 기울인 만큼 눈동자는 되돌려 정면을 보게 (받침 안에서 돌림, 옆·위·구름 라디안)
    g = [-1. * (new['yaw'] - old['yaw']), -.6 * new['pitch'], 0.]; cs = np.linspace(-.6, .6, 61); g[2] = float(np.interp(0, *zip(*sorted((pupil_lean(new, [g[0], g[1], x]), x) for x in cs))))      # 동공이 앞에서 곧게 서게
    m['eyeGaze'] = r(g)
    E1 = [edge_height(V, T, new, s) for s in (1, -1)]; ie = iris_edge(old)
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + b[nv * 84:])
    print(look, '눈 가운데', np.round(old['eye'] * 1e3, 1), '→', np.round(new['eye'] * 1e3, 1), 'mm · 눈알 겉 ↔ 가장자리 살 가장 큰 틈 %.1f → %.1fmm' % (gap0 * 1e3, max((e - ie).max() for e in E1) * R * 1e3), '· 옮긴 점', int(mv.sum()), '가장 크게 %.1fmm' % (d.max() * 1e3), '· 코·입 안 옮김', round(d[mouth].max() * 1e3, 2))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or list(LOOKS)): fix(lk)
