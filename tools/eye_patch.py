#!/usr/bin/env python3
"""강아지 눈 둘레를 새 그물로 (0.14.67, 형선님 12/27 '코카 눈꺼풀 — 바로 위에 있는 접힌 꺼풀이 펴지는 게 아니라 저 위에서 털이 내려와서 덮히는 거 같아').
까닭: 0.14.46 눈꺼풀은 눈이 정면(+z)만 본다고 치고 잰 틀로 살을 옮겼음. 코카는 눈 자리 얼굴이 정면에서 60° 옆·36° 위로 비스듬하고 눈알이 반 넘게 얼굴 밖에
나와 있어, 눈 바로 위 살이 눈 가운데보다 1cm 뒤에 있었음 → 감으면 이마 쪽 살이 눈 지름만큼 앞으로 끌려와 덮음 (다른 종은 눈 위 살이 이미 눈알 앞).
고침: ① 얼굴이 비스듬한 만큼 눈 틀도 비스듬히 두고 눈알을 살 속으로 조금 앉힘 ② 눈 가장자리 살을 눈알에 붙임(눈꺼풀 두께만 띄움)
③ 가장자리에 접힌 눈꺼풀(살 줄 여럿)을 따로 두어, 감으면 그 줄만 눈알 겉을 따라 펴짐 — 이마·눈썹 살은 그대로.
몸 파일(.bin)의 눈 둘레만 오려 새 그물을 꿰매고 나머지 점은 그대로. 입 고치기(mouth_*.py) 다음에 한 번.
쓰기: python3 tools/eye_patch.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
from scipy.spatial import cKDTree
from scipy.interpolate import RBFInterpolator
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eyelids as EL

MODEL = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
# 눈 틀 방향(옆·위 기울기 °) · 얼굴 겉에서 눈 가운데까지 깊이(눈알 반지름) · 뜬 눈 구멍 반너비·반높이(눈알 반지름)
# 0.14.72 roll = 바깥 눈꼬리를 올림 °, alm = 아몬드 구멍 꼴 (eyelids.rim_y)
LOOKS = {'cocker': dict(inner=.5, yaw=30., pitch=20., roll=4., deep=.62, flat=.75, lidfur=.0055, comb=.9, alm=(1.0, .82, .74, -.28, .12), out=2.7, dx=.75, dy=1.05),
         'dog': dict(inner=.5, yaw=24., pitch=10., roll=5., deep=1.0, flat=.9, lidfur=.0065, comb=.9, alm=(1.0, .84, .76, -.28, .12), out=2.4, dx=.08),
         'dachshund': dict(yaw=30., pitch=14., roll=5., deep=.62, alm=(1.0, .80, .73, -.28, .12), out=2.05, dx=0., no=6)}      # 닥스훈트도 같은 까닭이지만, 이 방법은 감은 눈이 혹처럼 도드라져 넣지 않음 (형선님 '닥스는 지금 상태로')
TH = .10          # 눈꺼풀 두께 (눈알 반지름) — 뜬 눈 가장자리도, 감은 살도 눈알 겉에서 이만큼
NS = 48           # 둘레 칸
NL = 10           # 접힌 눈꺼풀 줄
MARG = .22        # 가장자리 짙은 띠(접히지 않는 곳) 폭
FOLD = .10        # 뜬 눈에서 접힌 살이 모여 있는 폭
CREASE = MARG + FOLD
ss = EL.ss


def frame(yaw, pitch, roll=0.):
    y, p = np.radians(yaw), np.radians(pitch)
    ez = np.array([np.sin(y) * np.cos(p), np.sin(p), np.cos(y) * np.cos(p)])
    ex = np.cross([0, 1, 0], ez); ex /= np.linalg.norm(ex)
    ey = np.cross(ez, ex); c, s = np.cos(np.radians(roll)), np.sin(np.radians(roll))
    return np.stack([c * ex + s * ey, c * ey - s * ex, ez], 1)          # 칸 = 축


def vnormals(V, T):
    fn = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]); n = np.zeros_like(V)
    for j in range(3): np.add.at(n, T[:, j], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-15)


def side(look, m, rec, T, Z, lid0):
    """왼눈(x > 0) 하나를 새 그물로 → (점, 삼각형, 구역, 눈꺼풀 점 번호, 감은 자리, 새 점 표시, 눈 가운데)"""
    P = LOOKS[look]; nv = len(rec); V, N = rec[:, :3], rec[:, 3:6]
    sp0 = m['lids']['spec']; r = sp0['R'] * sp0['es'][0]; old = dict(sp0, eye=np.array(sp0['eye']), es=np.array(sp0['es']))
    head = [j['n'] for j in m['joints']].index('head')
    F = frame(P['yaw'], P['pitch'], P.get('roll', 0.))
    # ── 왼눈 틀에서 얼굴 겉 (옛 눈 구멍을 뺀 둘레 점으로 매끈하게 이음)
    c0 = np.array(sp0['eye'], float); Q0 = EL._to_eye(V, old, 1); rk = np.hypot(Q0[:, 0] / old['kx'], Q0[:, 1] / old['ky'])
    q = (V - c0) @ F / r; rho = np.hypot(q[:, 0], q[:, 1]); nl = N @ F
    ear = np.isin([m['joints'][int(k)]['n'] if int(k) < len(m['joints']) else '' for k in rec[:, 13]], ['earL', 'earR'])
    s = (rk > 1.12) & (rho > .9) & (rho < 2.2) & (np.abs(q[:, 2]) < 2.6) & (V[:, 0] > 0) & (nl[:, 2] > .05) & ~ear
    H = RBFInterpolator(q[s, :2], q[s, 2], kernel='thin_plate_spline', smoothing=.02, neighbors=None)
    h0 = float(H(np.array([[P['dx'], P.get('dy', 0.)]]))[0]); shift = h0 - P['deep']         # 가운데를 축을 따라 옮겨 얼굴 겉이 deep 앞에 오게
    c = c0 + F @ np.array([P['dx'], P.get('dy', 0.), shift]) * r
    Hs = lambda x: H(x + [P['dx'], P.get('dy', 0.)]) - shift
    print(look, '눈 반지름 %.1fmm' % (r * 1e3), '얼굴 겉 높이 %.2f → %.2f' % (h0, P['deep']), '눈 옮김(mm)', np.round((c - c0) * 1e3, 1))
    q = (V - c) @ F / r; rho = np.hypot(q[:, 0], q[:, 1])
    # 안쪽 눈꼬리(코 쪽) 앞 털을 짧게 — 주둥이 털이 아몬드 끝을 덮지 않게
    qa = q; ang = np.arctan2(qa[:, 1], -qa[:, 0]); k_ = (1 - ss(np.hypot(qa[:, 0], qa[:, 1]), 1.7, 3.8)) * (1 - ss(np.abs(ang), .7, 1.5)) * (np.abs(qa[:, 2]) < 3.2) * ~ear; rec[:, 11] *= 1 - P.get('inner', 0.) * k_
    # ── 오릴 삼각형: 틀에서 out 안, 앞쪽, 이어진 덩어리
    ct = V[T].mean(1); qt = (ct - c) @ F / r; nt_ = np.cross(V[T[:, 1]] - V[T[:, 0]], V[T[:, 2]] - V[T[:, 0]]) @ F[:, 2]
    earT = ear[T].any(1)
    bad = {m.get('mouthZone', -1)}
    key = np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1]
    cut = (np.hypot(qt[:, 0], qt[:, 1]) < P['out'] - .35) & (qt[:, 2] > -3.2) & (ct[:, 0] > 0) & ~earT & ~np.isin(Z, list(bad))
    old_hole = (np.hypot(*(EL._to_eye(ct, old, 1)[:, :2].T)) < 1.02) & (np.abs(qt).max(1) < 4) & (ct[:, 0] > 0) & ~earT; cut |= old_hole
    # 눈 앞 덩어리만
    from scipy.sparse import coo_matrix; from scipy.sparse.csgraph import connected_components
    def comp(mask, seed=None):
        i = np.nonzero(mask)[0]; tt = key[T[i]]; e = np.r_[tt[:, [0, 1]], tt[:, [1, 2]]]; n_ = key.max() + 1
        lab = connected_components(coo_matrix((np.ones(len(e)), (e[:, 0], e[:, 1])), shape=(n_, n_)), directed=False)[1][tt[:, 0]]
        w = np.bincount(lab); out = np.zeros(len(T), bool); out[i[lab == w.argmax()]] = True; return out
    cut = comp(cut)
    rest = comp(~cut & ~earT); hole_in = ~cut & ~earT & ~rest & (np.hypot(qt[:, 0], qt[:, 1]) < P['out'])
    # 따로 닫힌 덩어리(닥스훈트 귀)는 통째로 눈 자리 안일 때만 지움 — 일부만 지우면 귀 뿌리에 구멍이 남음 (0.14.72 첫 빌드가 그물 검사에서 멈춘 까닭)
    tk = key[T]; e_ = np.r_[tk[:, [0, 1]], tk[:, [1, 2]]]; lb = connected_components(coo_matrix((np.ones(len(e_)), (e_[:, 0], e_[:, 1])), shape=(key.max() + 1,) * 2), directed=False)[1][tk[:, 0]]
    nl_b = np.bincount(lb); part = (np.bincount(lb[hole_in], minlength=len(nl_b)) < nl_b) & (np.arange(len(nl_b)) != nl_b.argmax()); hole_in &= ~part[lb]
    # ── 고리: 오린 자리 둘레
    def loop(cut):
        tt = key[T[cut]]; e = np.r_[tt[:, [0, 1]], tt[:, [1, 2]], tt[:, [2, 0]]]; es = set(map(tuple, e)); bd = {a: b_ for a, b_ in es if (b_, a) not in es}
        L = []; used = set()
        for a in list(bd):
            if a in used: continue
            l = [a]; used.add(a); x = bd[a]
            while x != a and x not in used: l.append(x); used.add(x); x = bd[x]
            L.append(l)
        return sorted(L, key=len)[::-1]
    LP = loop(cut); print('  오린 삼각형', cut.sum(), '둘레 고리', [len(l) for l in LP]); assert len(LP) == 1, '고리가 하나가 아님'
    first = np.full(key.max() + 1, -1); first[key[::-1]] = np.arange(nv)[::-1]
    lp = first[np.array(LP[0])]; ql = q[lp]; an = np.unwrap(np.arctan2(ql[:, 1], ql[:, 0]))
    if an[-1] < an[0]: lp = lp[::-1]; ql = ql[::-1]; an = np.unwrap(np.arctan2(ql[:, 1], ql[:, 0]))
    print('  둘레 반지름 %.2f~%.2f' % (np.hypot(ql[:, 0], ql[:, 1]).min(), np.hypot(ql[:, 0], ql[:, 1]).max()), '각 되돌림', (np.diff(an) < -.02).sum())
    # 얼굴 겉을 오린 자리의 점(옛 눈 구멍 뺌)과 둘레로 다시 이음 — 주둥이 밑처럼 틀에서 겹쳐 보이는 살이 섞이지 않게
    iv_ = np.unique(T[cut]); iv_ = iv_[(rk[iv_] > 1.12) & (nl[iv_, 2] > .05) & (rho[iv_] > .9)]; pf = np.concatenate([q[iv_], ql, ql]); pf = pf[np.unique(np.round(pf[:, :2], 3), axis=0, return_index=True)[1]]
    H2 = RBFInterpolator(pf[:, :2], pf[:, 2], kernel='thin_plate_spline', smoothing=.01); Hs = lambda x: H2(x)
    # ── 새 그물 (눈알 반지름 단위, 틀 좌표). 줄: 바깥(얼굴) → 접힌 자리(crease) → 눈꺼풀 → 가장자리 → 눈알 뒤 막음
    th = np.linspace(0, 2 * np.pi, NS, endpoint=False); ct_, st = np.cos(th), np.sin(th); a = P['alm'][0]; Rl = 1 + TH
    rimr = EL.rim_r(P['alm'], th)                 # 그 방향 구멍 반지름
    sph = lambda x, y, R_=Rl: np.sqrt(np.clip(R_ ** 2 - x ** 2 - y ** 2, .0, None))
    crr = rimr + CREASE
    rows0 = []; rows1 = []; kind = []                                  # 뜬 자리 · 감은 자리 · 줄 종류
    outr = np.interp(th, an if an[0] <= 0 else an - 2 * np.pi, np.hypot(ql[:, 0], ql[:, 1]), period=2 * np.pi)
    gh = Hs(np.stack([crr * ct_, crr * st], 1))
    fw = P.get('flat', .5)                                            # 1 에 가까울수록 접힌 자리가 얼굴 겉과 나란함 (감은 눈 둘레에 골이 없게)
    hc = (1 - fw) * (sph(np.minimum(crr, 1.02) * ct_, np.minimum(crr, 1.02) * st)) + fw * np.maximum(gh, .25)      # 접힌 자리 높이: 눈알 겉과 얼굴 사이
    hc = np.maximum(hc, .30); hc = np.real(np.fft.ifft(np.where(np.abs(np.fft.fftfreq(NS, 1 / NS)) <= 5, np.fft.fft(hc), 0)))
    NO = P.get('no', 7)                                               # 바깥 살 줄 수 (닥스훈트는 하나 적게 — 땅 맞춤이 보는 점 간격이 맞게)
    res = np.interp(th, an if an[0] <= 0 else an - 2 * np.pi, ql[:, 2] - Hs(ql[:, :2]), period=2 * np.pi)      # 매끈한 겉과 본래 둘레의 차이 (바깥 줄에서 이어 줌)
    res = (np.roll(res, 1) + 2 * res + np.roll(res, -1)) / 4
    for k in range(NO):                                                  # 바깥 살: 둘레 바로 안 → 접힌 자리
        f = (k + 1) / (NO + 1); ro = outr + (crr - outr) * f; xy = np.stack([ro * ct_, ro * st], 1); w = ss(f, .0, 1.)
        h = Hs(xy) + (hc - gh) * w + res * (1 - ss(f, 0, .8)); rows0.append(np.c_[xy, h]); rows1.append(rows0[-1]); kind.append(('skin', 1 - f))
    # 눈꺼풀: 접힌 자리(0) → 가장자리(1). 뜬 눈에선 접힌 자리 앞 FOLD 안에 모이고, 가장자리 MARG 는 펴진 채
    xr, yr = rimr * ct_, rimr * st
    mx = xr; bow = 1 - np.clip(np.abs(xr) / a, 0, 1) ** 2; ycl = -.26 * bow; upper = st > 1e-9
    my = ycl + np.where(upper, -.09, .09) * bow
    crC = np.c_[crr * ct_, crr * st, hc]; mC = np.c_[mx, my, sph(mx, my)]
    arc = np.linalg.norm(mC[:, :2] - crC[:, :2], axis=1)                 # 감은 눈에서 펴질 길이
    for k in range(NL + 1):
        s_ = k / NL                                                       # 줄 자리: 앞 절반은 접힌 살, 뒤는 가장자리 띠
        d_cl = np.where(True, arc * (1 - s_) , 0)                         # 감은 눈에서 가장자리까지
        # 뜬 눈에서 가장자리까지 거리: 띠(MARG) 안은 그대로, 그 밖은 FOLD 안으로 접힘 (폭이 좁은 눈꼬리는 그대로)
        ext = np.maximum(arc - MARG, 1e-6); d_op = np.where(d_cl < MARG, np.minimum(d_cl, MARG), MARG + FOLD * np.minimum(1, (d_cl - MARG) / ext))
        d_op = d_op * np.where(arc < CREASE, CREASE / np.maximum(arc, 1e-6), 1).clip(1, None); d_op = np.minimum(d_op, CREASE)
        ro = rimr + d_op; u = d_op / CREASE
        lift = .035 * np.sin(np.pi * u)                                  # 살짝 도톰
        h = (1 - ss(u, 0, 1)) * sph(rimr * ct_, rimr * st) + ss(u, 0, 1) * hc
        base = sph(np.minimum(ro, Rl * .985) * ct_, np.minimum(ro, Rl * .985) * st)
        h = np.maximum(h + lift, np.where(ro < Rl * .985, base, 0))
        rows0.append(np.c_[ro * ct_, ro * st, h])
        xy = crC[:, :2] + (mC[:, :2] - crC[:, :2]) * s_
        rr_ = np.hypot(xy[:, 0], xy[:, 1]); dome = sph(xy[:, 0] * np.minimum(1, Rl * .97 / np.maximum(rr_, 1e-9)), xy[:, 1] * np.minimum(1, Rl * .97 / np.maximum(rr_, 1e-9)))
        hh = (1 - ss(s_, 0, .45)) * hc + ss(s_, 0, .45) * dome; hh = np.maximum(hh, dome) + np.where(upper, .03, 0) * bow * ss(s_, .3, 1)
        if 'flat' in P: hh = np.maximum(hh, dome + np.clip(Hs(xy) - dome, 0, .35) * (1 - ss(s_, .45, 1.)))      # 감은 살을 얼굴 겉 높이까지 채움
        rows1.append(np.c_[xy, hh]); kind.append(('lid', d_cl))
    # 눈알 뒤로 말려 들어가 막음 (보이지 않음): 가장자리 안쪽 → 눈알 옆 → 뒤
    for R_, dn, rr2 in ((1.02, .0, 1.0), (1.05, None, 1.05), (.6, 'back', .6)):
        if dn == .0: xy = np.stack([rimr * 1.0 * ct_, rimr * st], 1); h = sph(xy[:, 0], xy[:, 1], 1.02); r1 = np.c_[mx, my, sph(mx, my, 1.03)]
        elif dn is None: xy = np.stack([rr2 * ct_, rr2 * st], 1); h = np.full(NS, .0); r1 = np.c_[xy, h]
        else: xy = np.stack([rr2 * ct_, rr2 * st], 1); h = np.full(NS, -1.02); r1 = np.c_[xy, h]
        rows0.append(np.c_[xy, h]); rows1.append(r1); kind.append(('in', 0))
    X0 = np.concatenate(rows0 + [np.array([[0, 0, -1.15]])]); X1 = np.concatenate(rows1 + [np.array([[0, 0, -1.15]])]); nr = len(rows0)
    # 둘레 점(본래 자리 그대로)을 앞에 붙임
    nl_ = len(lp); X0 = np.concatenate([ql, X0]); X1 = np.concatenate([ql, X1]); tri = []; row = []
    g = lambda k, j: nl_ + k * NS + j % NS
    # 고리 ↔ 첫 줄 꿰매기 (각 차례로)
    a0 = an - an[0]; t0 = np.mod(th - an[0], 2 * np.pi); o = np.argsort(t0); t0 = t0[o]; i = j = 0
    while i < nl_ or j < NS:
        ai = a0[i + 1] if i + 1 < nl_ else (2 * np.pi if i < nl_ else 9e9); aj = t0[j + 1] if j + 1 < NS else (t0[0] + 2 * np.pi if j < NS else 9e9)
        if ai <= aj and i < nl_: tri.append((i, (i + 1) % nl_, g(0, o[j % NS]))); i += 1
        else: tri.append((i % nl_, g(0, o[(j + 1) % NS]), g(0, o[j % NS]))); j += 1
        row.append(-1)
    for k in range(nr - 1):
        for j in range(NS):
            A, B, C_, D_ = g(k, j), g(k, j + 1), g(k + 1, j), g(k + 1, j + 1)
            tri += [(A, B, C_), (B, D_, C_)] if (k + j) % 2 else [(A, B, D_), (A, D_, C_)]; row += [k, k]
    for j in range(NS): tri.append((g(nr - 1, j), g(nr - 1, j + 1), len(X0) - 1)); row.append(nr - 1)
    tri = np.array(tri); row = np.array(row)
    W0 = c + X0 * r @ F.T; W1 = c + X1 * r @ F.T; W0[:nl_] = V[lp]; W1[:nl_] = V[lp]
    # ── 털·결·무게·빛깔: 감은(펴진) 자리에서 가장 가까운 본래 얼굴 살 (옛 눈 구멍 뺌)
    okv = (Q0[:, 2] > -9) & (rk > 1.15) & (V[:, 0] > 0) & ~ear & (rho > 1.15); iv = np.nonzero(okv)[0]
    dd, ii = cKDTree(V[iv]).query(W1, 6); ww = 1 / (dd + 1e-4) ** 2; ww /= ww.sum(1, keepdims=True); src_ = iv[ii]
    new = np.zeros((len(X0), 21)); new[:, :3] = W0
    for col in (8, 9, 10, 11, 12): new[:, col] = (rec[src_, col] * ww).sum(1)
    de = np.linalg.norm(X0, axis=1); isl = np.zeros(len(X0), bool); s_m = np.full(len(X0), 9.)
    for k, (kn, v_) in enumerate(kind):
        sl = slice(nl_ + k * NS, nl_ + (k + 1) * NS)
        if kn == 'lid': s_m[sl] = v_; isl[sl] = True
        if kn == 'in': s_m[sl] = 0
    fl_face = new[:, 11].copy(); near = fl_face[(~isl) & (s_m > 5)]
    L_edge = .0011; L_lid = np.percentile(fl_face[nl_ + (NO - 1) * NS: nl_ + NO * NS], 50)
    new[isl, 11] = L_edge + (np.clip(fl_face[isl], .0014, P.get('lidfur', .0036)) - L_edge) * ss(s_m[isl], .02, .45 if P.get('lidfur', 0) < .004 else .60)
    if P.get('comb'):                                                               # 긴 털: 눈꺼풀 털을 눈에서 바깥으로 눕혀 둘레 털과 이어지게 (짧게 두면 감은 눈이 하얀 혹처럼 도드라짐)
        rd = X0[:, :2] / (np.linalg.norm(X0[:, :2], axis=1, keepdims=True) + 1e-9); cb = P['comb'] * (rd[isl] @ F[:, :2].T) - .25 * F[:, 2]
        kc = ss(rd[isl, 0], -.75, -.05)[:, None] if 'flat' in P else 1.; new[isl, 8:11] = cb * kc + new[isl, 8:11] * (1 - kc)      # 코 쪽은 콧등 털 결 그대로 (맞서면 가르마처럼 골이 보임)
    new[nl_ + nr * NS - 3 * NS:, 11] = 0
    for k in range(NO):                                                  # 바깥 살 털: 접힌 자리로 갈수록 눈꺼풀 털 길이로
        sl = slice(nl_ + k * NS, nl_ + (k + 1) * NS); f = (k + 1) / (NO + 1); new[sl, 11] = fl_face[sl] * (1 - ss(f, .45, 1)) + np.clip(fl_face[sl], .0014, .0036) * ss(f, .45, 1)
    new[:, 13] = head; new[:, 14:17] = 0; new[:, 17] = 1; new[:, 18:21] = 0
    # 무게: 둘레는 본래 살, 안으로 갈수록 머리 뼈만
    acc = np.zeros((len(X0), 64))
    for k in range(6):
        for h_ in range(4): np.add.at(acc, (np.arange(len(X0)), rec[src_[:, k], 13 + h_].astype(int)), ww[:, k] * rec[src_[:, k], 17 + h_])
    hw = np.zeros(len(X0))
    hw[:] = 1
    for k in range(NO): hw[nl_ + k * NS: nl_ + (k + 1) * NS] = ss((k + 1) / (NO + 1), 0, .8)
    acc *= (1 - hw)[:, None]; acc[:, head] += hw; o4 = np.argsort(-acc, 1)[:, :4]; w4 = np.take_along_axis(acc, o4, 1); w4 /= w4.sum(1, keepdims=True)
    new[:, 13:17] = o4; new[:, 17:21] = w4; new[:nl_, 8:21] = rec[lp, 8:21]
    uvp = X1.copy(); new[:, 6:8] = uvp[:, :2] * r / m.get('uvTile', .06) + .37
    # 구역: 본래 삼각형 가운데 가까운 것(펴진 자리, 조금 섞음)의 빛깔. 가장자리는 0.14.59 와 같은 세 띠
    base_of = {z_: e[1] for e in m['zoneShade'] for z_ in [int(e[0])]}
    rng = np.random.default_rng(5); cT = np.array([base_of.get(int(z_), int(z_)) for z_ in Z]); okT = ~cut & (ct[:, 0] > 0) & ~earT & (cT != m['mouthZone'])
    okT |= cut & (np.hypot(*(EL._to_eye(ct, old, 1)[:, :2].T)) > 1.25); it = np.nonzero(okT)[0]
    cen = W1[tri].mean(1) + rng.normal(0, r * .10, (len(tri), 3)); zz = cT[it[cKDTree(ct[it]).query(cen)[1]]]
    sm = np.full(len(tri), 9.); lidk = row >= NO
    sm[lidk] = s_m[tri[lidk]].mean(1) * (r / sp0['R'])                    # 눈 반지름 R 단위 (EL.LID_BANDS 와 같게)
    band = np.select([sm < EL.LID_BANDS[0], sm < EL.LID_BANDS[1], sm < EL.LID_BANDS[2]], [0, 1, 2], -1)
    for k in range(3):
        z_ok = {bs: z_ for z_, (bs, am) in lid0.items() if abs(am - EL.LID_AMT[k]) < 1e-6}
        for t_ in np.nonzero(band == k)[0]:
            zz[t_] = z_ok.get(int(zz[t_]), z_ok[sorted(z_ok, key=lambda q_: abs(q_ - zz[t_]))[0]])
    # ── 이어 붙임: 둘레 점은 무늬 좌표가 달라 같은 자리에 새로 둠
    keep = ~(cut | hole_in); R2 = np.concatenate([rec, new]); T2 = np.concatenate([T[keep], tri + nv]); Z2 = np.concatenate([Z[keep], zz])
    lid_i = nv + np.nonzero(np.linalg.norm(W1 - W0, axis=1) > 1e-7)[0]
    newv = np.r_[np.zeros(nv, bool), np.ones(len(new), bool)]
    return R2, T2, Z2, lid_i, W1[lid_i - nv], newv, c


def fix(look, src=None, dst=None):
    path = os.path.join(MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('eyePatch'): print(look, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).astype(float).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    assert len(b) == nv * 84 + nt * 12, '빛깔 그림이 있는 몸은 안 됨'
    Z = np.repeat(np.arange(len(m['zones'])), m['zones'])
    lid0 = {int(e[0]): (int(e[1]), float(e[2])) for e in m['zoneShade'] if len(e) > 3}      # 눈꺼풀 띠 구역 → (본래 구역, 양)
    # 오른눈은 몸을 거울로 뒤집어 같은 셈으로. 왼·오른 뼈 번호도 바꿈 (무게는 가장 가까운 본래 살에서 오므로 그대로 둠)
    mir = lambda R_: R_ * np.r_[-1, 1, 1, -1, 1, 1, 1, 1, -1, 1, 1, np.ones(10)]
    n0 = nv; A = side(look, m, rec, T, Z, lid0); B = side(look, m, mir(A[0]), A[1][:, [0, 2, 1]], A[2], lid0)
    X, T, Z = mir(B[0]), B[1][:, [0, 2, 1]], B[2]
    li = np.r_[A[3], B[3]]; P1 = np.concatenate([A[4], B[4] * [-1, 1, 1]]); sd = np.r_[np.ones(len(A[3]), int), -np.ones(len(B[3]), int)]
    isnew = np.r_[A[5], np.ones(len(X) - len(A[0]), bool)]; c = A[6]
    assert np.allclose(A[6], B[6], atol=6e-4), (A[6], B[6])
    # 법선: 새 점은 새 그물에서 (같은 자리 점끼리 합침), 본래 점은 그대로
    n_ = EL._vnormals(X[:, :3], T); X[isnew, 3:6] = n_[isnew]
    d_, i_ = cKDTree(X[~isnew, :3]).query(X[isnew, :3]); same = d_ < 1e-7; j_ = np.nonzero(isnew)[0][same]; X[j_, 3:6] = X[np.nonzero(~isnew)[0][i_[same]], 3:6]
    # 안 쓰는 점을 빼고, 땅 맞춤이 보는 점(점 수 ÷ 400 마다 하나)이 전과 같은 점이 되게 차례를 맞춤
    use = np.zeros(len(X), bool); use[T] = True; N_ = int(use.sum()); so, sn = max(1, n0 // 400), max(1, N_ // 400)
    want = [v for v in range(0, n0, so) if use[v]]; slots = np.arange(0, N_, sn); order = np.full(N_, -1); k = min(len(want), len(slots)); order[slots[:k]] = want[:k]
    taken = np.zeros(len(X), bool); taken[want[:k]] = True; left = np.nonzero(use & ~taken)[0]
    # 오려 낸 자리에 있던 땅 맞춤 점은 바로 그 자리의 새 살로 갈음 (옆으로 누우면 볼·눈가가 바닥에 닿음)
    allw = list(range(0, n0, so)); lost = [v for v in allw if not use[v]]; pool = left; tr = cKDTree(X[pool, :3]); got = []
    for v in lost:
        for j in tr.query(X[v, :3], 40)[1]:
            if not taken[pool[j]]: got.append(pool[j]); taken[pool[j]] = True; break
    free = np.nonzero(order < 0)[0]; fsl = free[np.isin(free, slots)]; g = got[:len(fsl)]; order[fsl[:len(g)]] = g
    left = np.nonzero(use & ~np.isin(np.arange(len(X)), order[order >= 0]))[0]; seq = np.r_[left[isnew[left]][::-1], left[~isnew[left]]]      # 남는 칸엔 눈 안쪽 새 점 (땅에 닿지 않음)
    free = np.nonzero(order < 0)[0]; fs = np.isin(free, slots); order[np.r_[free[fs], free[~fs]]] = seq
    assert len(slots) >= len(want), (len(slots), len(want), N_)
    inv = np.full(len(X), -1); inv[order] = np.arange(N_); X = X[order]; T = inv[T]; li = inv[li]
    o = np.argsort(Z, kind='stable'); T, Z = T[o], Z[o]; m['zones'] = np.bincount(Z, minlength=len(m['zones'])).tolist()
    V, N = X[:, :3], X[:, 3:6]; sp0 = m['lids']['spec']; rr = lambda a, d=6: [round(float(x), d) for x in np.asarray(a).ravel()]
    # 앱·그림기: 눈 가운데에서 본 방향을 뜬 자리 → 감은 자리로 고르게 돌림 (눈알 겉을 따라 — 뚫지 않음)
    lids = {'spec': dict(sp0, eye=rr(c), yaw=round(float(np.radians(LOOKS[look]['yaw'])), 6), pitch=round(float(np.radians(LOOKS[look]['pitch'])), 6), tilt=round(float(np.radians(LOOKS[look].get('roll', 0.))), 6), alm=list(LOOKS[look]['alm']), arc=1), 'i': li.tolist(), 's': sd.tolist(), 'p1': rr(P1)}
    b0 = EL._vnormals(V, T)[li]; out = []
    for t in (.5, 1.):
        W = V.copy(); W[li] = EL.lid_arc(V[li], P1, sd, c, t); nk = N[li] + (EL._vnormals(W, T)[li] - b0); out.append(nk / np.linalg.norm(nk, axis=1, keepdims=True))
    lids['nm'] = rr(out[0], 4); lids['n1'] = rr(out[1], 4); m['lids'] = lids; m['eye'] = rr(c); m['nv'], m['nt'] = len(X), len(T); m['eyePatch'] = 1
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + X.astype('<f4').tobytes() + T.astype('<u4').tobytes())
    print(look, '점', n0, '→', len(X), '삼각형', nt, '→', len(T), '눈꺼풀 점', len(li))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or list(LOOKS)):
        fix(lk)
