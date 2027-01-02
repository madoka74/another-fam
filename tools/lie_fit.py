#!/usr/bin/env python3
"""누운 몸이 바닥에 얹히게 (0.15.1, 형선님 1/2 01:42 '쿤스: 몸 비율이 바뀌어서 그런지 잘 때 몸이 떠').
눕는 동작은 말티즈 몸에 맞춘 각이라, 배가 깊거나 등이 긴 몸은 배 한 곳(또는 머리·발 하나)만 바닥에 닿고 가슴이나 엉덩이·다리가 떴음.
동작의 장마다 지금 몸 그물에서 가슴·배·엉덩이·머리의 가장 낮은 곳을 재어, 셋이 함께 바닥에 닿도록 등뼈(엉덩이·허리·가슴)를 몇 도씩 굽히고
눈 감고 자는 동작은 머리도 바닥까지 내림(바닥 밑이면 올림). 고침은 그 장의 자세만으로 정해져 이어지는 동작에서 튀지 않고, 몸통이 들린 장(서기·앉기)은 0.
몸을 얹는 값은 종마다 적지 않음 (엎드려 자는 모양 NAP 만). 쓰기: python3 tools/lie_fit.py dachshund [--src 본디 동작] [--dry]"""
import os, sys, json, struct
from multiprocessing import get_context
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload, pose_audit as PA

AGES = (60, None)
LOOKN = next((a for a in sys.argv[1:] if a in famload.LOOKS), '')
# 엎드려 자는 모양 (nap): CC 가슴 숙임 한도 · FD 얼굴 숙임(도) · XS 두 앞발 사이 · ZO 앞발이 턱 밑 어디까지 · RC 앞다리를 뻗는 몫 · EH 팔꿈치 높이(m) · EW 팔뚝을 바닥에 붙이는 세기 · EAR 귀를 뒤로 눕히는 각
# 쿤스: 목만 꺾지 않게 가슴과 나눠 숙이고, 모은 앞발의 팔꿈치를 조금 세워 목 밑을 메움. 도카: 다리를 뻗으면 팔 앞 긴 털이 어깨로 솟아 밝은 조각으로 보여 앞다리를 몸 밑에 접음
NAP = dict(dachshund=dict(CC=.55, FD=-4, XS=.42, ZO=.3, EH=.046, EW=.06, EAR=.42), cocker=dict(CC=.45, FD=6, ZO=-.5, RC=.1, EAR=.4), dog=dict(EAR=0.)).get(LOOKN, {})
P = lambda k, d: float(os.environ.get(k, NAP.get(k, d)))
EAR = float(sys.argv[sys.argv.index('--ear') + 1]) if '--ear' in sys.argv else P('EAR', .95)      # 늘어진 귀가 뒤로 눕는 각
CAPB, CAPN = np.radians(18.), np.radians(20.)
HEADK = 1.
EH = P('EH', 0.)
SKIP = ('stand', 'walk', 'trot', 'run', 'prance', 'bound', 'toddle', 'backup', 'stalk', 'jump', 'sit', 'hind', 'beg', 'held', 'hop', 'pounce', 'greet')


CATS = ('cat', 'siamese', 'bengal')


def asleep(n): return not (n in ('sleep_rest', 'sleep_loaf') and any(c in sys.argv for c in CATS)) and n.startswith(('sleep_', 'nb_sleep')) or n in ('dream',)


def parts(rig, M):
    """몸 점을 가슴(앞다리 뿌리 둘레) · 배 · 엉덩이 · 머리로. 덧뼈(등 마디)는 쉬는 자리의 앞뒤로 나눔"""
    I = rig.IDX; d = PA.dominant(M); V = M['V']; rest = rig.rest_all(); E = rig.EXTRA
    tr = np.array([b in (I['root'], I['spine'], I['chest']) or (b >= rig.NJ and E[b - rig.NJ]['k'] == 'mid' and E[b - rig.NJ].get('g') != 5) for b in range(len(rest))])[d]
    zc, zh = rest[I['FL0']][2], rest[I['HL0']][2]; a = .22 * (zc - zh); z = V[:, 2]
    lg = lambda c: np.isin(d, [I[c + s + k] for s in 'LR' for k in '012']) | np.array([b >= rig.NJ and E[b - rig.NJ]['n'].replace('toe', '')[:1] == c and E[b - rig.NJ].get('g') == 5 for b in range(len(rest))])[d]; hd = np.isin(d, [I['head'], I['jaw'], I['neck']])
    def few(m, n=220): i = np.nonzero(m)[0]; return i[np.linspace(0, len(i) - 1, min(n, len(i))).astype(int)]
    lF, lR = lg('F'), lg('H'); sq = min(.025, float(np.median(M['FL'][tr | hd])) + .003); G = dict(F=np.r_[few(tr & (z > zc - a)), few(lF, 240)], B=few(tr & (z <= zc - a) & (z >= zh + a)), R=np.r_[few(tr & (z < zh + a)), few(lR, 240)], H=np.union1d(few(hd, 260), np.arange(0, len(d), max(1, len(d) // 400))[hd[::max(1, len(d) // 400)]]),      # 앱이 바닥에 대는 점(DogRig ground)도 꼭 넣음
              C=few(tr & (z > zc + .004), 160))
    for k in 'FBRHC': G['o' + k] = np.where((lF | lR)[G[k]], 0., sq)
    return G


def leg_parts(rig, M, G):
    d = PA.dominant(M); I = rig.IDX; E = rig.EXTRA; n = len(rig.rest_all()); o = {}
    for l in PA.LEGS:
        for k in '12': m = np.isin(d, [I[l + k]] + [b for b in range(rig.NJ, n) if E[b - rig.NJ]['n'] == (l + 'e' if k == '1' else 'toe' + l)]); i = np.nonzero(m)[0]; o[l + k] = i[np.linspace(0, len(i) - 1, min(140, len(i))).astype(int)]
    o['all'] = np.concatenate([G[k] for k in 'FBRH']); o['off'] = np.concatenate([G['o' + k] for k in 'FBRH'])
    b = np.concatenate([G[k] for k in 'FBR']); f = np.concatenate([G['o' + k] for k in 'FBR']); k = f > 0; o['body'], o['boff'] = b[k], f[k]; return o      # 몸통만 (발·머리 빼고)


def lows(rig, M, G, q, p, age):
    idx = np.concatenate([G[k] for k in 'FBRHC']); P, (R, T, S) = PA.skin(rig, M, q, p, age, idx); o = 0; out = []
    for k in 'FBRHC':
        n = len(G[k]); y = P[o:o + n, 1]; out.append((float(y.min()), float((y + G['o' + k]).min()))); o += n      # (겉의 가장 낮은 곳, 앱이 바닥에 대는 높이: 몸통·머리는 털 눌림만큼 더함, 발은 그대로)
    return np.array(out), R, T


def turn(rig, q, R, j, par, ax, a):
    """세계 축 ax 로 a 만큼 뼈 j 를 더 돌림"""
    w = np.r_[np.cos(a / 2), np.sin(a / 2) * ax]; Rp = R[par] if par >= 0 else np.eye(3); w = np.r_[w[0], Rp.T @ w[1:]]; q[j] = rig.qmul(w, q[j]); return q


def put(rig, q, p, c, ax, axn):
    """c = (몸 전체 숙임, 허리 굽힘, 가슴 굽힘, 목). 머리는 목을 돌린 만큼 되돌려 얼굴이 보던 쪽 그대로 (목만 숙이면 코를 바닥에 박음)"""
    I = rig.IDX; z = q.copy()
    for j, a, x in ((I['root'], c[0], ax), (I['spine'], c[1], ax), (I['chest'], c[2], ax), (I['neck'], c[3], axn), (I['head'], -HEADK * c[3] if c[3] < 0 else 0., axn)):
        if abs(a) > 1e-6: R, T, S = rig.fk(z, p, None); z = turn(rig, z, R, j, rig.PARENT[j], x, a)
    return z




def solve(rig, M, G, q, p, sleep, name):
    """이 누운 자세에 더할 네 각 (몸 전체 · 허리 · 가슴 · 목)을 뼈마다 부모 기준 돌림으로 {뼈: 사원수}"""
    I = rig.IDX; R, T, S = rig.fk(q, p, None); h = T[I['chest']] - T[I['root']]; hz = np.array([h[0], 0, h[2]]); hz /= np.linalg.norm(hz) + 1e-9; ax = np.cross(hz, [0, 1., 0])
    nv = T[I['head']] - T[I['neck']]; nh = np.array([nv[0], 0, nv[2]]); nh = nh / np.linalg.norm(nh) if np.linalg.norm(nh) > .01 else hz; axn = np.cross(nh, [0, 1., 0])      # + 로 돌리면 앞끝이 올라감
    from scipy.optimize import minimize

    def cost(c):      # 앱처럼 가장 낮은 곳(털 눌림 더함)을 바닥에 대고, 가슴 쪽·엉덩이 쪽(다리까지)·(자면)머리가 바닥에서 뜬 높이(cm). 머리가 몸을 떠받치지는 않게
        c = np.clip(c, [-CAPB, -CAPB, -CAPB, -CAPN * (1.8 if sl else 1)], [CAPB, CAPB, CAPB, CAPN]); v = 0.; z = put(rig, q, p, c, ax, axn)
        for a in AGES:
            L = lows(rig, M, G, z, p, a)[0]; h = (L[:, 0] - L[:, 1].min()) * 100; f = np.maximum(h, 0); v += f[0] ** 2 + f[2] ** 2 + .3 * max(h[1], 0) ** 2 + (.25 * max(f[4] - .6, 0) ** 2 if prone else 0.) + 4 * max(L[:3, 1].min() - L[3, 1], 0) ** 2 * 1e4 * (3. if not sl else 60.) + (.4 * f[3] ** 2 if sl else 0.)
        return v + .6 * float((np.degrees(c) * [1, 1, 1, .5] / 10) ** 2 @ np.ones(4)) * .5
    sl = False; prone = R[I['root']][1, 1] > .8; c0 = cost(np.zeros(4)); best = None
    for x0 in ((0, 0, 0, 0), (.1, -.1, -.1, 0), (-.05, .05, 0, 0)):
        o = minimize(cost, x0, method='Nelder-Mead', options=dict(initial_simplex=np.r_[[x0], np.array(x0) + np.eye(4) * [.05, .06, .06, .12]], maxfev=420, xatol=2e-3, fatol=1e-3))
        if best is None or o.fun < best.fun: best = o
    c = np.clip(best.x, [-CAPB, -CAPB, -CAPB, -CAPN], [CAPB, CAPB, CAPB, CAPN])
    if c0 - best.fun < .8: c = np.zeros(4)      # 이미 얹혀 있으면 그대로
    if name not in BODY: c = np.zeros(4)      # 몸이 안 뜨는 자세는 몸은 그대로, 자는 머리만
    if sleep:      # 자면 머리도 바닥까지: 몸은 그대로 두고 목만
        sl = True; t = np.linspace(-CAPN * 1.8, c[3] if c[3] > 0 else 0., 40); v = [cost(np.r_[c[:3], x]) + .02 * (np.degrees(x - c[3]) / 10) ** 2 for x in t]; c[3] = t[int(np.argmin(v))]
    if np.abs(c).max() < np.radians(1.): return {}, c
    z = put(rig, q, p, c, ax, axn); return {j: rig.qmul(z[j], q[j] * [1, -1, -1, -1]) for j in (I['root'], I['spine'], I['chest'], I['neck'], I['head'])}, c


def legs(rig, M, GL, q, p, fwd=0.):
    """엎드린 몸의 접은 다리를 바닥에: 몸을 얹은 뒤에도 떠 있는 발·팔꿈치(무릎)를 세 마디의 앞뒤 굽힘만 조금씩 바꿔 바닥에 닿게 (바닥 밑으로는 안 가게). {뼈: 사원수}"""
    from scipy.optimize import minimize
    I = rig.IDX; out = {}; q0 = q; lifts = []
    for a in AGES: P, _ = PA.skin(rig, M, q, p, a, GL['all']); lifts.append(-float((P[:, 1] + GL['off']).min()))
    for l in PA.LEGS:
        js = [I[l + k] for k in '012']; fw = fwd if l[0] == 'H' else 0.; paw = lambda z, a: (lambda R, T, S: T[js[2]][2] / S[js[2]][0])(*rig.fk(z, p, a)); pz = {a: paw(q0, a) for a in AGES}
        def mk(c):
            z = q0.copy()
            for j, x in zip(js, c): z[j] = rig.qmul(q0[j], rig.rx(x))
            return z
        def cost(c):
            v = 0.; z = mk(c)
            for a, lf in zip(AGES, lifts):
                for g, w in ((GL[l + '2'], 1.), (GL[l + '1'], .4)): h = (float(PA.skin(rig, M, z, p, a, g)[0][:, 1].min()) + lf) * 100; v += w * (max(h - .25, 0) ** 2 + 8 * max(.1 - h, 0) ** 2)
                if fw: v += .5 * ((paw(z, a) - pz[a] - fw) * 100) ** 2      # 뒷발을 앞으로 당겨 배 뒤쪽(배가 올라가는 자리)과 바닥 사이를 가림
            return v + .05 * float((np.degrees(np.array(c)) / 10) ** 2 @ np.ones(3))
        o = minimize(cost, np.zeros(3), method='Nelder-Mead', options=dict(initial_simplex=np.r_[[np.zeros(3)], np.eye(3) * .15], maxfev=160, xatol=3e-3, fatol=2e-3)); c = np.clip(o.x, -.6, .6)
        if cost(np.zeros(3)) - cost(c) > .3: z = mk(c); out.update({j: rig.qmul(z[j], q0[j] * [1, -1, -1, -1]) for j in js})
    return out


def face_down(rig, R):
    """얼굴이 숙인 각 (0 = 수평)"""
    return float(np.arcsin(np.clip(-R[rig.IDX['head']][1, 2], -1, 1)))


def nap(rig, M, GL, q, p):
    """엎드려 자기: 앞발을 턱 밑으로 뻗어 바닥에 놓고 턱을 그 위에 얹음. 등뼈·다리 길이·턱 두께를 모두 지금 몸에서 재므로 종마다 적은 값 없음. 고친 사원수들"""
    from scipy.optimize import minimize
    I = rig.IDX; X = np.array([-1., 0, 0]); base = q.copy(); d = PA.dominant(M); V = M['V']; chin = np.nonzero(np.isin(d, [I['head'], I['jaw']]) & (np.abs(V[:, 0]) < .016))[0]; chin = chin[np.linspace(0, len(chin) - 1, min(len(chin), 260)).astype(int)]
    def lift(z, a): P, _ = PA.skin(rig, M, z, p, a, GL['body']); return -float((P[:, 1] + GL['boff']).min())
    def head(c):      # c = (가슴, 목, 얼굴 숙임 목표, 몸 전체, 허리)
        z = base.copy()
        for j, a in ((I['root'], c[3]), (I['spine'], c[4]), (I['chest'], c[0]), (I['neck'], c[1])): R, T, S = rig.fk(z, p, None); z = turn(rig, z, R, j, rig.PARENT[j], X, a)
        R, T, S = rig.fk(z, p, None); z = turn(rig, z, R, I['head'], I['neck'], X, face_down(rig, R) - c[2]); return z
    def paws(z, zt, xs):
        out = z
        for l, sx in (('FL', 1), ('FR', -1)):
            js = [I[l + k] for k in '012']; b = out.copy()
            def mk(c): w = b.copy(); w[js[0]] = rig.qmul(rig.qmul(rig.ry(sx * c[3]), rig.rz(sx * c[4])), rig.qmul(b[js[0]], rig.rx(c[0]))); w[js[1]] = rig.qmul(b[js[1]], rig.rx(c[1])); w[js[2]] = rig.qmul(b[js[2]], rig.rx(c[2])); return w
            def cost(c):
                v = 0.; w = mk(c)
                for a, lf in zip(AGES, LF):
                    R, T, S = rig.fk(w, p, a); pc = T[js[2]] + R[js[2]] @ (rig.PAW_FRONT * .5 * S[js[2]]); g = float(S[js[2]][0]); v += ((pc[2] - ZT[a]) * 100) ** 2 * .35 + ((pc[0] * sx - xs * g) * 100) ** 2 * .5
                    for grp, wt in ((GL[l + '2'], 1.), (GL[l + '1'], P('EW', .02))): h = (float(PA.skin(rig, M, w, p, a, grp)[0][:, 1].min()) + lf) * 100; v += wt * (h - .15) ** 2 if h > .15 else 6 * min(h - .05, 0) ** 2
                    if EH: v += .8 * max((EH * float(S[js[1]][0]) - (T[js[1]][1] + lf)) * 100, 0) ** 2      # 팔꿈치를 세워 팔뚝이 목 밑과 바닥 사이를 메우게
                    fw = R[js[2]] @ np.array([0, -1., 0]); v += 1.2 * (1 - fw[2] / np.linalg.norm(fw)) ** 2 * 4 + .5 * (fw[0] * sx) ** 2 * 4
                for j, lim in ((1, 2.2), (2, 1.6)): f = PA.hinge(w[js[j]]) * (-1 if j == 1 else 1); v += .02 * max(-f, 0) ** 2 * .1
                return v + .01 * float((np.degrees(np.array(c)) / 10) ** 2 @ np.array([1, 1, 1, 3, 3]))
            best = None
            for x0 in ((0, 0, 0, 0, 0), (-.5, .5, 0, 0, 0), (-.8, .9, .3, -.2, 0)):
                o = minimize(cost, x0, method='Nelder-Mead', options=dict(initial_simplex=np.r_[[x0], np.array(x0) + np.eye(5) * .2], maxfev=500, xatol=3e-3, fatol=2e-3)); best = o if best is None or o.fun < best.fun else best
            out = mk(best.x)
        return out
    xs = P('XS', .9) * float(np.ptp(V[d == I['FL2']][:, 0])) + .001; fd = np.radians(P('FD', 14)); c = np.array([0., -.3, fd, 0., 0.]); z = head(c)
    LO, HI = [-P('CC', .03), -P('NL', .95), -CAPB, -CAPB], [.1, .1, CAPB, CAPB]
    for it in range(3):
        LF = [lift(z, a) for a in AGES]; ZT = {}
        for a in AGES:
            R, T, S = rig.fk(z, p, a); ZT[a] = float(T[I['jaw']][2] + P('ZO', .6) * (T[I['head']][2] - T[I['neck']][2])); reach = sum(np.linalg.norm(x) * S[I['FL0']][0] for x in (rig.REST[I['FL1']] - rig.REST[I['FL0']], rig.REST[I['FL2']] - rig.REST[I['FL1']], .5 * rig.PAW_FRONT)); ZT[a] = min(ZT[a], float(T[I['FL0']][2] + P('RC', .97) * reach))      # 발 가운데가 턱 밑에 오게, 팔이 닿는 데까지
        w = paws(z, ZT, xs); base2 = base.copy()
        for l in ('FL', 'FR'):
            for k in '012': base2[I[l + k]] = w[I[l + k]]
        base = base2; z = head(c)
        if it == 2: break      # 마지막엔 정해진 머리 밑에 앞발만 다시 놓음
        def cost(c):
            v = 0.; y = head(np.r_[c[:2], fd, c[2:]])
            for a in AGES:
                lf = lift(y, a); P, _ = PA.skin(rig, M, y, p, a, chin); F, _ = PA.skin(rig, M, y, p, a, np.r_[GL['FL2'], GL['FR2'], GL['FL1'], GL['FR1']]); gap = 9.      # 턱 점마다 그 밑의 가장 높은 것(앞발 또는 바닥)까지
                for P0 in P[P[:, 1] < P[:, 1].min() + .012]:
                    near_ = F[(np.abs(F[:, 0] - P0[0]) < .007) & (np.abs(F[:, 2] - P0[2]) < .009)]; gap = min(gap, P0[1] + lf - (max(0., float(near_[:, 1].max()) + lf) if len(near_) else 0.))
                for k in 'FBR': m = G['o' + k] > 0; v += 4 * max(0., float((PA.skin(rig, M, y, p, a, G[k][m])[0][:, 1]).min() + lf) * 100 + float(G['o' + k][m][0]) * 100 - .1) ** 2      # 가슴을 숙인 만큼 배·엉덩이가 들리지 않게
                h = gap * 100 + .1; v += h ** 2 if h > 0 else 3 * h ** 2
            return v + .0003 * (np.degrees(c[0]) / 4) ** 2 + .1 * (np.degrees(c[1]) / 10) ** 2 + 5 * float((np.degrees(c[2:]) / 5) ** 2 @ np.ones(2))
        best = None
        for x0 in ((-.1, -.3, 0, 0), (-.3, -.3, .05, .05), (-.3, -.1, 0, .1)):
            o = minimize(lambda c: cost(np.clip(c, LO, HI)), x0, method='Nelder-Mead', options=dict(initial_simplex=np.r_[[x0], np.array(x0) + np.eye(4) * .08], maxfev=260, xatol=3e-3, fatol=2e-3)); best = o if best is None or o.fun < best.fun else best
        x = np.clip(best.x, LO, HI); c = np.r_[x[:2], fd, x[2:]]; z = head(c)
    for j, w in legs(rig, M, GL, z, p, P('HF', .02)).items():
        if j in [I[l + k] for l in ('HL', 'HR') for k in '012']: z[j] = rig.qmul(w, z[j])
    R, T, S = rig.fk(z, p, None)      # 늘어진 귀는 머리를 내려놓으면 뒤로 누워 목과 앞팔 위에 얹힘
    for e in ('earL', 'earR'):
        if e in I and V[np.isin(d, [I[e]] + [b for b in range(rig.NJ, len(rig.rest_all())) if rig.EXTRA[b - rig.NJ]['n'].startswith(e)])][:, 1].min() < rig.REST[I[e]][1] - .03:      # 선 귀(고양이)는 그대로
            z = turn(rig, z, R, I[e], rig.PARENT[I[e]], X, -EAR)
    return z, np.degrees(c)


PRONE = ('down', 'rest', 'sleep_rest')


# 몸까지 고칠 자세 (--body 이름,이름 / 없으면 모두): pose_audit 7번이 뜬다고 한 자세만. 쿤스는 모두, 말티즈·코카는 하나도 없음, 고양이는 배 보이기
BODY = sys.argv[sys.argv.index('--body') + 1].split(',') if '--body' in sys.argv else ['down', 'rest', 'sploot', 'side', 'curl', 'belly', 'loaf', 'sleep_rest', 'sleep_side', 'sleep_curl', 'sleep_belly', 'sleep_loaf', 'sleep_sploot']
LIE = ('down', 'rest', 'sploot', 'side', 'curl', 'belly', 'loaf')      # 누운 자세 (자는 자세는 그 앞 글자가 sleep_)


def ang(a, b): return 2 * np.degrees(np.arccos(np.clip(np.abs((a * b).sum(-1)), 0, 1)))


def near(rig, A, D, q, lim=14.):
    """이 장이 어느 누운 자세에서 시작(끝)하는지: 몸통·다리 뿌리 일곱 뼈의 각 차이. 누운 자세가 아니면 None"""
    js = [rig.IDX[n] for n in ('root', 'spine', 'chest', 'FL0', 'FR0', 'HL0', 'HR0')]; e = {n: float(np.sqrt((ang(A[n]['q'][0][js], q[js]) ** 2).mean())) for n in D if not n.startswith('sleep_')}
    n = min(e, key=e.get); return n if e[n] < lim else None


def apply(rig, c, d0, d1):
    """시작 자세의 고침 d0 에서 끝 자세의 고침 d1 로 매끈하게 넘어가며 더함"""
    from_, to = c['q'][0], c['q'][-1]; LEG = [rig.IDX[l + k] for l in PA.LEGS for k in '012']; Q = c['q'].copy(); n = c['n']; one = np.array([1., 0, 0, 0]); t = np.linspace(0, 1, n); t = t * t * (3 - 2 * t)
    for j in {*d0, *d1}:
        a, b = d0.get(j, one), d1.get(j, one); b = b if (a * b).sum() >= 0 else -b
        for k in range(n):
            w = a * (1 - t[k]) + b * t[k]
            if j in LEG: f = float(np.clip((40 - min(ang(c['q'][k, j], from_[j]), ang(c['q'][k, j], to[j]))) / 25, 0, 1)); w = w / np.linalg.norm(w) * (1 if w[0] >= 0 else -1); w = one * (1 - f) + w * f      # 다리를 접었다 펴는 가운데 장에는 누운 자세의 다리 고침을 안 얹음 (무릎이 거꾸로 꺾임)
            Q[k, j] = rig.qmul(w / np.linalg.norm(w), Q[k, j])
    return Q


def job(n):
    q, p = A[n]['q'][0], A[n]['p'][0]; d, c = solve(rig, M, G, q, p, asleep(n), n)
    if n in PRONE:
        z = q.copy()
        for j, w in d.items(): z[j] = rig.qmul(w, z[j])
        if n in BODY: d = {**d, **legs(rig, M, GL, z, p)}
        if n == 'sleep_rest' and asleep(n):      # 고양이가 앞발 모으고 머리 든 채 조는 것은 그대로
            z = q.copy()
            for j, w in d.items(): z[j] = rig.qmul(w, z[j])
            z[rig.IDX['neck']] = q[rig.IDX['neck']]; z[rig.IDX['head']] = q[rig.IDX['head']]; z, k = nap(rig, M, GL, z, p); c = np.r_[c[:3], k[1]]; c[2] += np.radians(k[0]); c[3] = np.radians(k[1])
            d = {j: rig.qmul(z[j], q[j] * [1, -1, -1, -1]) for j in range(len(q)) if np.abs(z[j] - q[j]).max() > 1e-6}
    return n, (d, c)


if __name__ == '__main__':
    LK = next(a for a in sys.argv[1:] if a in famload.LOOKS); OUT = os.path.join(famload.MODEL, LK + '_anim.bin'); SRC = sys.argv[sys.argv.index('--src') + 1] if '--src' in sys.argv else OUT; raw = bytearray(open(SRC, 'rb').read())
    jl = struct.unpack('<I', raw[4:8])[0]; a = json.loads(raw[8:8 + jl])
    if a.get('lieFit'): print('이미 고침'); sys.exit()
    if SRC != OUT: open(OUT, 'wb').write(raw)
    rig, M, A = PA.load(LK); G = parts(rig, M); GL = leg_parts(rig, M, G); nj, st = a['nj'], a['stride']; n = 0
    with get_context('fork').Pool() as P: R_ = dict(P.imap_unordered(job, [x for x in A if (x in LIE or x.startswith('sleep_')) and x in os.environ.get('ONLY', x).split(',')], 1))
    D = {x: r[0] for x, r in R_.items()}
    for x, r in R_.items(): print('%-12s 몸 %5.1f 허리 %5.1f 가슴 %5.1f 목 %5.1f 도' % (x, *np.degrees(r[1])))
    for c in a['clips']:
        nm = c['name']; q = A[nm]
        if q['mask'] == 'head' or c['tag'] in ('nb', 'pup', 'held', 'jump'): continue
        if nm in D: s, e = nm, nm
        elif nm == 'dream': s = e = 'sleep_side'
        else: s, e = near(rig, A, D, q['q'][0]), near(rig, A, D, q['q'][-1])
        d0, d1 = D.get(s, {}), D.get(e, {})
        if not d0 and not d1: continue
        o = 8 + jl + c['off']; F = np.frombuffer(bytes(raw[o:o + c['n'] * st * 2]), '<i2').reshape(c['n'], st).copy(); F[:, 3:3 + nj * 4] = np.rint(apply(rig, q, d0, d1) * 32767).astype('<i2').reshape(-1, nj * 4); raw[o:o + c['n'] * st * 2] = F.tobytes(); n += 1
        if '-v' in sys.argv: print('   ', nm, s, '→', e)
    a['lieFit'] = 1; js = json.dumps(a).encode(); js += b' ' * (-len(js) % 4); body = bytes(raw[8 + jl:])
    if '--dry' not in sys.argv: open(OUT, 'wb').write(bytes(raw[:4]) + struct.pack('<I', len(js)) + js + body)
    print(LK, '고친 동작', n, '/', len(a['clips']))
