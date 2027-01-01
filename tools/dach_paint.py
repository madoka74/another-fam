"""닥스훈트 빛깔 그림 (0.14.98, dach_shape.py 가 부름): 삼각형마다 한 단계이던 검정·황갈색(톱니 경계)을 몸에 펼친 그림으로.
무늬는 형선님 사진 1~4: 눈썹 두 점, 콧등은 검고 주둥이 옆·볼·턱 밑만 황갈색, 목 가운데는 검고 가슴에 두 점, 다리 아래와 발(발가락 사이 짙은 줄·검은 발톱), 꼬리 뿌리 밑. 털 빛깔은 전과 같음"""
import os
import numpy as np
from PIL import Image
import famload
import eyelids as EL
from star_noise import grain, raster
ss = EL.ss; mm = 1e-3; SIZE = 2048; TILE = .043          # 털 무늬 한 장의 크기 (전 6cm — 가까이서 비늘처럼 굵어 보였음)
BLACK = np.array((.040, .043, .054)); MIDC = np.array((.30, .165, .080)); TAN = np.array((.62, .36, .17)); LIGHT = np.array((.70, .44, .235))


def tan(P, P0, n, eye, nose, ear, j1, j2, jaw):
    """황갈색 정도 0~1. P 새 자리 · P0 옛 자리(다리·몸) mm, j1·j2 털결 잔무늬 (경계를 털 따라 흩뜨림)"""
    x, y, z = P.T; ax = np.abs(x); X, Y, Zz = P0.T; aX = np.abs(X); j = 1.1 * j1 + 1.5 * j2; f = lambda d, s=1.1: 1 - ss(d + j * .75, -s, s)       # d < 0 안쪽 (mm)
    t = np.zeros(len(P)); head = ss(z, 112, 124) * ss(y, 150, 156)
    # 주둥이 옆: 콧등에서 옆으로 갈수록 (코 쪽은 좁은 콧등, 눈 쪽은 넓게 검음), 눈 아래로 올라가지 않음
    s = np.clip((nose[2] - z) / (nose[2] - eye[2]), -.2, 1.6)
    yt = np.interp(s, [-.2, 0, .25, .6, 1., 1.3, 1.6], [nose[1] + 2, nose[1] + 3.2, nose[1] + 6., nose[1] + 5.6, nose[1] + 5., nose[1] + 4., nose[1] + 2]); xs = np.interp(s, [-.2, 0, .25, .6, 1., 1.3, 1.6], [5.5, 5.8, 6.4, 7.4, 8.6, 12., 15.])
    t = np.maximum(t, f(np.maximum(y - yt, (xs - ax) * np.where(y > nose[1] - 9, 1, 0) - 99 * (y <= nose[1] - 9)), 1.3) * head * f(146.5 - .16 * (182 - y) - z + 1.5 * j2, 3.6))
    # 볼: 눈꼬리 아래 바깥으로 올라가는 혀 꼴
    q = np.stack([(z - 150) / 7.5, (y - 178) / 9.], 1); t = np.maximum(t, f((np.hypot(*q.T) - 1) * 8, 1.4) * ss(ax, 11, 14))
    q = np.stack([(z - (eye[2] - 7.)) / 2.8, (y - (eye[1] - 13.)) / 4.5], 1); t = np.maximum(t, f((np.hypot(*q.T) - 1) * 4, 1.2) * ss(ax, 13, 16) * .85)
    t *= 1 - ss(ax - np.interp(y, [151, 155, 159, 163, 167, 172], [0, 7., 12.5, 16.5, 21., 40]), -1.5, 2.5) * (z > 120)          # 목 쪽은 둥글게 좁아지게
    t = np.maximum(t, jaw * .98)
    # 턱 밑 ~ 목 위쪽 (사진 3·4: 목 1/3 까지, 아래는 삐죽하게 검정으로)
    t = np.maximum(t, f(np.maximum(np.maximum(155 + .04 * ax ** 2 - y, 126 + .03 * ax ** 2 + .30 * (y - 155) - z), ax - 17), 2.2) * (1 - ss(y, 176, 184)) * ss(z, 120, 126))
    # 눈썹 점 (겉면을 따라 잰 거리 — 옆에서 보아도 둥긂)
    bx, by = 7.2, eye[1] + 8.4; k = head > .5; i = np.argmin(np.where(k, np.hypot(ax - bx, y - by) - .02 * z, 99)); c0 = np.array([bx, y[i], z[i]]); up = np.array([.12, .62, -.77]); r = np.stack([ax, y, z], 1) - c0; a_ = r @ up; t = np.maximum(t, f((np.sqrt((a_ / 3.3) ** 2 + (np.linalg.norm(r - np.outer(a_, up), axis=1) / 2.45) ** 2) - 1) * 3. - (1.1 * j1 + 1.5 * j2) * .45, .8))
    # 가슴 두 점
    dx, dy = (ax - 17.5) / 11.5, (y - (99 - .45 * (ax - 17.5))) / 9.5; t = np.maximum(t, .9 * (1 - ss((np.hypot(dx, dy) ** 1.3 - 1) * 8 + 2.6 * j2 + 1.2 * j1, -3.6, 3.2)) * ss(z, 96, 108) * ss(ax, 3., 9.))
    inner, back = np.clip(-n[:, 0] * np.sign(x), 0, 1), np.clip(-n[:, 2], 0, 1); io = np.maximum(inner, .7 * back)
    fl = (Zz > 40) & (aX > 15) & (Y < 92); t = np.where(fl, np.maximum(t, f(Y - (43 + 13 * io + 5 * (n[:, 2] < -.2) * inner), 2.4)), t)
    hl = (Zz < -75) & (aX > 12) & (Y < 95); t = np.where(hl, np.maximum(t, f(Y - (40 + 24 * io + 9 * ss(n[:, 2], .3, .9)), 2.4)), t)
    # 꼬리 뿌리 밑 · 항문 둘레
    t = np.maximum(t, .9 * f(np.linalg.norm((P0 - [0, 101, -166]) / [1, 1, 1], axis=1) - 11, 2.)); t = np.maximum(t, .85 * f((-Zz - 205) * .3, 3.) * ss(-Zz, 168, 178) * ss(-n[:, 1], .35, .75))
    # 배 뒤쪽 옅은 털
    t = np.maximum(t, .45 * f(np.hypot(X / 16, (Zz + 92) / 26) * 9 - 9, 2.5) * ss(-n[:, 1], .55, .9))
    return np.clip(t, 0, 1) * (1 - ear)


def unwrap(V, T):
    """dog_build.unwrap 과 같음: (새 점 → 옛 점 번호, 새 삼각형, uv1)"""
    f = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'dach_uv.npz')          # 한 번 펼친 자리를 그대로 씀 (삼각형 차례가 같으면): 모양을 조금 고쳐도 그림 자리가 안 바뀜
    if os.path.exists(f):
        C = np.load(f)['uv'].astype(float)
        if len(C) == len(T):
            q = np.c_[T.ravel(), np.round(C.reshape(-1, 2) * SIZE * 8)].astype(np.int64); _, i, j = np.unique(q, axis=0, return_index=True, return_inverse=True); return T.ravel()[i], j.ravel().reshape(-1, 3), C.reshape(-1, 2)[i]
    if os.environ.get('UV_DUMP'): np.savez(os.environ['UV_DUMP'], V=V, T=T); raise SystemExit('펼칠 몸 저장')
    import xatlas
    at = xatlas.Atlas(); at.add_mesh(V.astype(np.float32), T.astype(np.uint32)); po = xatlas.PackOptions(); po.resolution = SIZE; po.padding = 8; po.bilinear = True; po.bruteForce = False; co = xatlas.ChartOptions(); co.max_cost = 20.; co.max_iterations = 2; co.normal_seam_weight = 1.; at.generate(co, po)
    vm, it, uv = at[0]; return np.asarray(vm, int), np.asarray(it, int).reshape(-1, 3), np.asarray(uv, float)


def run(m, rec, T, E, V0):
    names = [j['n'] for j in m['joints']]; nz = m['zones']; Z = np.repeat(np.arange(len(nz)), nz); mz = m['mouthZone']; nv0 = len(rec); base = {e[0]: e for e in m['zoneShade']}
    # 입 둘레 짙은 띠 (옛 구역) → 점마다 양
    amt = np.zeros(nv0); cnt = np.zeros(nv0); a = np.array([base[k][2] if k in base and len(base[k]) < 4 else 0. for k in range(len(nz))])[Z]
    for k in range(3): np.add.at(amt, T[:, k], a); np.add.at(cnt, T[:, k], 1)
    key = np.unique(np.round(rec[:, :3] / 2e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel(); s = np.bincount(key, amt); c = np.bincount(key, cnt); amt = (s / np.maximum(c, 1))[key]
    cz = rec[T, 2].mean(1) / mm; Z = Z.copy(); jv = (rec[:, 17:21] * (np.rint(rec[:, 13:17]) == names.index('jaw'))).sum(1)[T]; Z[(Z == mz) & ((cz < 165.5) | (np.ptp(jv, 1) > .05))] = int(np.argmax(np.bincount(Z[(Z != mz)])))          # 목구멍 쪽은 분홍 살이 아니라 짙게 칠하는 살
    # 입 안 살 구역에서 떨어진 외톨이 삼각형(턱 앞 분홍 점)은 겉 털로
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    ik = np.nonzero(Z == mz)[0]; tk = key[T[ik]]; u_, inv = np.unique(tk, return_inverse=True); inv = inv.reshape(-1, 3); cc = connected_components(coo_matrix((np.ones(len(ik) * 2), (np.r_[inv[:, 0], inv[:, 1]], np.r_[inv[:, 1], inv[:, 2]])), shape=(len(u_),) * 2), False)[1][inv[:, 0]]; sz = np.bincount(cc)[cc]; Z = Z.copy(); Z[ik[sz < 6]] = 0; print('입 안 외톨이 삼각형', int((sz < 6).sum()), '묶음', np.bincount(cc))
    # 옛 무늬 이음 때문에 갈라져 있던 같은 점을 하나로 (점 수를 줄임)
    L = m['lids']; li = np.array(L['i']); lp1 = np.zeros((nv0, 3)); lp1[li] = np.array(L['p1']).reshape(-1, 3) / 2e-6; lp1[li, 0] += 1e7; at_ = np.delete(rec, [6, 7], 1); at_ = np.c_[at_[:, :3] / 2e-6, at_[:, 3:9] * 200, at_[:, 9:11] / 2e-5, at_[:, 11:] * 500, lp1]; _, f_, iv = np.unique(np.round(at_).astype(np.int64), axis=0, return_index=True, return_inverse=True); iv = iv.ravel()
    print('같은 점 합침', nv0, '→', len(f_)); lk = np.zeros(nv0, int) - 1; lk[li] = np.arange(len(li)); kq = lk[f_]; qi = np.nonzero(kq >= 0)[0]; kq = kq[qi]
    for k, w in (('s', 1), ('p1', 3), ('nm', 3), ('n1', 3)): L[k] = np.array(L[k]).reshape(-1, w)[kq].ravel().tolist()
    L['i'] = qi.tolist(); nb = len(V0); V0 = np.r_[V0, rec[nb:, :3]][f_]; rec, E, amt, T = rec[f_], E[f_], amt[f_], iv[T]; nv0 = len(rec)
    VU = rec[:, :3].copy(); VU[np.array(L['i'])] = np.array(L['p1']).reshape(-1, 3)          # 눈꺼풀은 다 감아 펴진 자리로 펼침 (접혀 있을 땐 넓이가 없어 그림 자리를 못 받음)
    vm, T2, uv = unwrap(VU, T); R = rec[vm].copy(); ear = E[vm, 0] < 5; V00 = V0[vm] / mm; amt = amt[vm]
    # 그림 자리가 없는 가는 삼각형: 가운데에서 가장 가까운 살 한 점의 자리로 (새 점 셋)
    from scipy.spatial import cKDTree
    a1, a2 = uv[T2[:, 1]] - uv[T2[:, 0]], uv[T2[:, 2]] - uv[T2[:, 0]]; bad = np.nonzero((np.abs(a1[:, 0] * a2[:, 1] - a1[:, 1] * a2[:, 0]) * SIZE ** 2 < .02) & (Z != mz))[0]; good = np.unique(np.delete(T2, bad, 0)); T2 = T2.copy(); oi = T2[bad].ravel(); near = good[cKDTree(VU[vm[good]]).query(np.round(VU[vm[T2[bad]]].mean(1), 4))[1]]; nn_ = len(R)
    R = np.r_[R, R[oi]]; uv = np.r_[uv, np.repeat(uv[near], 3, 0)]; ear = np.r_[ear, ear[oi]]; V00 = np.r_[V00, V00[oi]]; amt = np.r_[amt, amt[oi]]; vm = np.r_[vm, vm[oi]]; T2[bad] = np.arange(nn_, nn_ + len(oi)).reshape(-1, 3); print('그림 자리 없는 가는 삼각형', len(bad))
    k_ = np.unique(np.c_[vm, np.round(uv * SIZE * 8)].astype(np.int64), axis=0, return_index=True, return_inverse=True); T2 = k_[1][k_[2].ravel()][T2]          # 같은 살·같은 그림 자리의 점은 하나로 (점 수를 줄임)
    used = np.unique(T2); ren = np.full(len(R), -1); ren[used] = np.arange(len(used)); R, uv, ear, V00, amt, vm = (A[used] for A in (R, uv, ear, V00, amt, vm)); T2 = ren[T2]          # 안 쓰는 점 빼기
    # 눈꺼풀 점 번호: 펼치며 갈라진 점마다
    L = m['lids']; old = np.array(L['i']); where = {}
    for k, o in enumerate(vm): where.setdefault(int(o), []).append(k)
    src = [(q, n) for q, o in enumerate(old) for n in where.get(int(o), [])]; q = np.array([a_ for a_, _ in src]); L['i'] = [int(n) for _, n in src]
    for k, w in (('s', 1), ('p1', 3), ('nm', 3), ('n1', 3)): L[k] = np.array(L[k]).reshape(-1, w)[q].ravel().tolist()
    L['s'] = [int(a_) for a_ in L['s']]
    e = np.concatenate([T2[:, [0, 1]], T2[:, [1, 2]]]); k = np.median(np.linalg.norm(R[e[:, 0], :3] - R[e[:, 1], :3], axis=1) / (np.linalg.norm(uv[e[:, 0]] - uv[e[:, 1]], axis=1) + 1e-12)); R[:, 6:8] = uv * k / TILE; print('펼침: 점', nv0, '→', len(R), '되풀이', round(k / TILE, 2))
    use = np.nonzero(Z != mz)[0]; row, colm, tri, bar = raster(T2, uv, use, SIZE); at = lambda A: (A[T2[tri]] * bar[..., None]).sum(1) if A.ndim > 1 else (A[T2[tri]] * bar).sum(1)
    P, n, cb, P0 = at(R[:, :3]), at(R[:, 3:6]), at(R[:, 8:11]), at(V00); n /= np.linalg.norm(n, axis=1, keepdims=True); d = cb - (cb * n).sum(1)[:, None] * n; d /= np.linalg.norm(d, axis=1, keepdims=True) + 1e-9
    er = at(ear.astype(float)) > .5; jw = at((R[:, 17:21] * (np.rint(R[:, 13:17]) == names.index('jaw'))).sum(1)); lp = at(amt)
    g = grain(P, d); g2 = grain(P, d, cell=.0009, n=9, step=.0009, seed=9); eye, nose = np.array(m['eye']) / mm, np.array(m['nose']) / mm
    # 눈꺼풀 살은 감은 자리에서 본 빛깔로 (접힌 살에 눈썹 점이 묻어 감으면 흘러내려 보이지 않게)
    VC = R[:, :3].copy(); li = np.array(L['i']); VC[li] = np.array(L['p1']).reshape(-1, 3); PC = at(VC); lm = np.zeros(len(R), bool); lm[li] = True; lw = np.clip((at(lm.astype(float)) - .1) / .6, 0, 1); ld = lw > .3
    PL = at(E[vm, 3:6]); Po = P + (PL - P) * np.minimum(1, lw * 3)[:, None]; t = tan((Po + (PC - Po) * lw[:, None]) / mm, P0, n, eye, nose, er, g, g2, ss(jw, .45, .8))
    ks = [0, .45, 1.]; C = np.stack([BLACK, MIDC, TAN]); c = np.stack([np.interp(t, ks, C[:, i]) for i in range(3)], 1)
    pal = t * ss(-n[:, 1], .1, .8) * .35 + t * ss(P[:, 1] / mm, 14, 6) * .2; c += (LIGHT - c) * pal[:, None]                     # 아래쪽 털은 조금 밝게
    lum = c @ [.3, .59, .11]; bl = 1 - t
    c = c * (1 + (.12 * g + .08 * g2) * (.45 + .55 * t))[:, None] + ((.030 * np.clip(g, 0, 1) ** 2 + .012 * np.clip(g2, 0, 1)) * bl)[:, None] * np.array([.92, .97, 1.12])      # 검은 털: 결을 따라 푸르스름한 윤기 가닥
    c += ((.020 + .016 * g2 + .014 * g) * ss(n[:, 1], .35, .95) * bl * ~er)[:, None] * np.array([.85, .95, 1.2])          # 등·정수리에 길게 흐르는 윤기
    px, py, pz = np.abs(P[:, 0]) / mm, P[:, 1] / mm, P[:, 2] / mm; c *= (1 - .42 * (1 - ss(jw, .3, .7)) * ss(py, 140, 153) * (1 - ss(py, 164, 169)) * (1 - ss(px, 11, 18)) * ss(pz, 130, 138) * (1 - ss(pz, 158, 164)))[:, None]          # 턱 밑 그늘 (턱과 목이 한 덩어리로 보이지 않게)
    # 귀 안쪽(볼 쪽)은 조금 옅은 밤색 살
    fr = at(np.where(ear, E[vm, 2] * ss(E[vm, 0], .08, .28), 0)); inn = er * ss(-fr, .1, .6); c += (np.array((.115, .085, .080)) - c) * (inn * .6)[:, None]; c *= (1 - .25 * er * at(np.where(ear, ss(E[vm, 0], .08, .28), 1)) * (1 - inn))[:, None]
    # 발가락 사이 짙은 줄 · 발톱
    for zc, zt, xc in ((97., 112.5, 38.5), (-126., -109.5, 33.5)):
        X, Y, Zz = np.abs(P0[:, 0]), P0[:, 1], P0[:, 2]; ft = (np.abs(Zz - zc) < 22) & (Y < 17) & (X > 14); u = (X - xc) / 6.4
        gap = sum(np.exp(-((u - c_) / .12) ** 2) for c_ in (-1., 0., 1.)) * ss(Zz, zc + 2, zc + 9) * (1 - ss(Y, 12, 16)); claw = sum(np.exp(-((u - c_) / .19) ** 2) for c_ in (-1.45, -.5, .5, 1.45)) * ss(Zz, zt - 5., zt - 3.) * (1 - ss(Y, 5.5, 7.5))
        c += (np.array((.10, .055, .035)) - c) * (np.clip(gap, 0, 1) * ft * .9 * ss(n[:, 1], -.45, .05))[:, None]; c += (np.array((.045, .035, .032)) - c) * (np.clip(claw * 1.3, 0, 1) * ft * .95 * ss(n[:, 1], -.75, -.35))[:, None]
    # 입술 · 눈꺼풀 가장자리
    # 다문 입 줄: 그린 검은 선이 아니라 접힌 틈의 그늘 — 털빛보다 어두운 밤색이 가운데에서 또렷하고 입꼬리로 갈수록 털에 묻힘 (형선님 1/1 17:31)
    SH = np.array((.190, .100, .055)); az = ss(P[:, 2] / mm, 156, 178); c += (SH - c) * (np.clip(lp * 1.5, 0, .85) * (.15 + .65 * az))[:, None]
    qh = (R[:, 11] < .0003) & ~ear & (np.abs(R[:, 0]) < .012) & (R[:, 1] > .160) & (R[:, 1] < .184) & (R[:, 2] > .150); kq = np.nonzero((np.abs(P[:, 0]) < .014) & (P[:, 1] > .160) & (P[:, 1] < .186) & (P[:, 2] > .148) & ~er)[0]
    dq = cKDTree(R[qh, :3]).query(P[kq])[0] / mm; c[kq] += (c[kq] * np.array((.42, .36, .34)) - c[kq]) * (np.exp(-(dq / 1.7) ** 2) * (.12 + .58 * az[kq]))[:, None]
    cq = np.linalg.norm((np.abs(P / mm * [1, 0, 0]) + P / mm * [0, 1, 1]) - np.array([10.5, 172., 158.5]), axis=1); ci = np.exp(-(cq / 5.5) ** 4) * ss(-n[:, 0] * np.sign(P[:, 0]), .25, .6); c += (SH - c) * (ci * .30)[:, None]          # 입꼬리 안쪽 막은 짙은 입술 살
    x_, y_, z_ = P.T / mm; fl = at(R[:, 11]); inm = (1 - ss(fl, .0001, .0005)) * (1 - ss(np.abs(x_), 8., 10.5) * (1 - jw)) * (np.abs(x_) < 12) * ss(z_, 149, 154) * (1 - ss(z_, 193, 197)) * ss(y_, 150, 153) * (1 - ss(y_, 181, 184))
    c += (np.array((.050, .034, .032)) - c) * (inm * np.where(jw > .5, .92, .92 - .45 * ss(np.abs(x_), 5.5, 8.)))[:, None]; c += (np.array((.022, .010, .011)) - c) * (inm * (1 - ss(z_, 160, 166)) * (np.abs(x_) < 10))[:, None]          # 입술 안쪽은 검은 입술 살, 목구멍 쪽은 거의 검게
    sp = m['lids']['spec']; sp = dict(sp, eye=np.array(sp['eye']), es=np.array(sp['es'])); lid = np.zeros(len(P)); pale = np.zeros(len(P))
    for s_ in (1, -1):
        Q = EL._to_eye(PL, sp, s_); dd = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0])); ok = (Q[:, 2] > -.9) & (Q[:, 2] < 1.4) & (np.sign(P[:, 0]) == s_); lid = np.maximum(lid, np.where(ok, 1 - ss(dd, .04, .20), 0)); pale = np.maximum(pale, np.where(ok, ss(dd, .14, .22) * (1 - ss(dd, .42, .95)), 0))
    rm_ = []
    for s_ in (1, -1): Q = EL._to_eye(E[vm[li], 3:6], sp, s_); dd = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0])); rm_.append(VC[li[(np.array(L['s']) == s_) & (np.abs(dd) < .05) & (Q[:, 2] > .3)]])
    Dl = np.full(len(P), 9.); Dl[ld] = cKDTree(np.concatenate(rm_)).query(PC[ld])[0] / mm; lid = np.where(ld, lid * (1 - ss(Dl, .5, 1.5)), lid); pale = np.where(ld, .25 * pale, pale)          # 접힌 눈꺼풀 살은 얼굴 털빛, 가장자리만 짙게
    c += (np.array((.016, .016, .019)) * (1 + .4 * g)[:, None] - c) * (pale * .7 * bl)[:, None]; c += (np.array((.010, .008, .008)) - c) * (lid * .97)[:, None]
    # 감은 눈: 두 꺼풀이 만나는 자리를 따라 부드러운 짙은 줄 하나
    LN = []
    for s_ in (1, -1):
        Q = EL._to_eye(E[vm[li], 3:6], sp, s_); dd = np.hypot(Q[:, 0], Q[:, 1]) - EL.rim_r(sp['alm'], np.arctan2(Q[:, 1], s_ * Q[:, 0])); rm = li[(np.array(L['s']) == s_) & (np.abs(dd) < .05) & (Q[:, 2] > .3)]
        cl = np.asarray(VC[rm]); LN.append(cl); k = ld & (np.sign(PC[:, 0]) == s_); D_ = cKDTree(cl).query(PC[k])[0] / mm; print('눈 줄 점', len(rm), '너비 안', int((D_ < .5).sum())); w_ = np.zeros(len(P)); w_[k] = 1 - ss(D_, .34, .85); c += (np.array((.008, .006, .006)) - c) * (w_ * .97)[:, None]; hs = np.zeros(len(P)); hs[k] = ss(D_, .55, 1.) * (1 - ss(D_, 1.4, 3.6)); c += (np.array((.088, .088, .096)) * (1 + .5 * g)[:, None] - c) * (hs * .6 * bl)[:, None]
    im = np.zeros((SIZE, SIZE, 3)) + BLACK; im[row, colm] = np.clip(c, 0, 1); Image.fromarray((im * 255 + .5).astype(np.uint8)).save(os.path.join(famload.MODEL, 'dachshund_paint.png'), optimize=True)
    # 구역 (그림이 구워지기 전 잠깐): 삼각형 평균 빛에 가장 가까운 단계
    tone = np.stack([np.bincount(tri, c[:, i], len(T2)) for i in range(3)], 1) / np.maximum(np.bincount(tri, minlength=len(T2)), 1)[:, None]; zc = np.array(m['zoneRGB'][:mz]); Z2 = np.linalg.norm(tone[:, None] - zc[None], axis=2).argmin(1); Z2[Z == mz] = mz; o = np.argsort(Z2, kind='stable'); T2 = T2[o]
    m['zones'] = np.bincount(Z2, minlength=mz + 1).tolist(); m['zoneRGB'] = m['zoneRGB'][:mz + 1]; m['zoneRGBYoung'] = m['zoneRGBYoung'][:mz + 1]; m['zoneShade'] = []
    # 짧고 몸에 붙은 털
    hl = R[:, 11]; body = ~ear; R[:, 11] = np.where(body, np.minimum(hl, .0024 * ss(hl, 0, .0024) + .0002), hl); q = (hl < .0003) & body & (np.abs(R[:, 0]) < .012) & (R[:, 1] > .160) & (R[:, 1] < .184) & (R[:, 2] > .150); k = body & ~q & (R[:, 2] > .146) & (R[:, 1] > .150) & (R[:, 1] < .190); R[k, 11] = np.minimum(R[k, 11], .0006 + .42 * cKDTree(R[q, :3]).query(R[k, :3])[0])          # 입 줄 둘레는 털을 짧게 (입 줄이 털에 묻혀 사라지지 않게)
    li = np.unique(L['i']); R[li, 11] = np.maximum(R[li, 11], .0008)
    R[li, 11] = np.minimum(R[li, 11], .0011 * ss(cKDTree(np.concatenate(LN)).query(VC[li])[0] / mm, .35, 1.5) + .0001)          # 감은 줄 위에는 털이 덮이지 않게
    m['furRough'] = .64
    m['uv1'] = 1; m['paint'] = 'dachshund_paint'; m['nv'] = len(R); m['nt'] = len(T2); return m, R, T2, uv
