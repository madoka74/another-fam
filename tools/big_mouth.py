"""크게 벌어지는 고양이 입 (0.14.102, 형선님 1/1 12:54 '입 크게 벌릴때 보면 입을 너무 작게', 15:41 '입선은 정면에서는 털에 덮여서 다 안 보이는거야 … 입선보다 더 크게 벌어짐. 아래턱도 그만큼 더 큰거야').
1) 턱 관절을 귀 앞 아래(진짜 턱관절 자리)로 물림 — 전엔 입술 바로 뒤에 있어 턱이 말려 들어가기만 하고 벌어지지 않았음
2) 앞에서 보이는 w 의 끝에서 볼 털 밑으로 입꼬리까지 그물을 가름 (변을 따라 가르므로 다문 모습은 그대로)
3) 턱 살 무게를 새 입선 아래 전체로 다시 매김: 입꼬리에서는 반반, 앞으로 올수록 위·아래가 딱 갈림
4) 입 안을 한 장의 주머니(입천장·목·입바닥)로 만들고 이빨을 심음"""
import heapq, collections, os
import numpy as np
ss = lambda x, a, b: (lambda t: t * t * (3 - 2 * t))(np.clip((np.asarray(x, float) - a) / (b - a), 0, 1))


def keys(V): return np.unique(np.round(V / 1e-6).astype(np.int64), axis=0, return_inverse=True)[1].ravel()


def ring(K):
    """열린 변들을 한 바퀴로 (그물 도는 차례)"""
    e = np.concatenate([K[:, [0, 1]], K[:, [1, 2]], K[:, [2, 0]]]); s = {(a, b) for a, b in e.tolist()}; nx = {a: b for a, b in s if (b, a) not in s}
    out = []; 
    while nx:
        a = next(iter(nx)); r = []
        while a in nx: r.append(a); a = nx.pop(a)
        out.append(r)
    return max(out, key=len)


def path(P, K, a, b, cost, ban):
    adj = collections.defaultdict(set)
    for t in K.tolist():
        for i in range(3): adj[t[i]].add(t[(i + 1) % 3]); adj[t[(i + 1) % 3]].add(t[i])
    D = {a: 0.}; pr = {}; h = [(0., a)]
    while h:
        d, x = heapq.heappop(h)
        if x == b: break
        if d > D[x]: continue
        for y in adj[x]:
            if y in ban: continue
            c = d + np.linalg.norm(P[x] - P[y]) * (1 + cost(P[y]) ** 2)
            if c < D.get(y, 1e9): D[y] = c; pr[y] = x; heapq.heappush(h, (c, y))
    r = [b]
    while r[-1] != a: r.append(pr[r[-1]])
    return r[::-1]


def cut(K, pts, n, bd):
    """길을 따라 가름: 아래쪽 삼각형은 새 점 번호를 씀. bd = 이미 열린 점 (길의 첫 점). 마지막 점은 안 가름. 돌려줌: 새 K, {옛 점: 새 점}"""
    inc = collections.defaultdict(list)
    for i, t in enumerate(K.tolist()):
        for v in t: inc[v].append(i)
    E = set(map(tuple, map(sorted, zip(pts[:-1], pts[1:])))); new = {}; K2 = K.copy()
    low = None
    for q in range(len(pts) - 1):
        v, nxt = pts[q], pts[q + 1]; f = inc[v]
        # 이 점 둘레 삼각형을 길로 나뉜 무리로
        seen = {}; gr = []
        for s in f:
            if s in seen: continue
            st = [s]; g = []
            while st:
                x = st.pop()
                if x in seen: continue
                seen[x] = len(gr); g.append(x); tx = K[x].tolist()
                for y in f:
                    if y in seen: continue
                    sh = set(tx) & set(K[y].tolist()) - {v}
                    if any(tuple(sorted((v, u))) not in E for u in sh): st.append(y)
            gr.append(g)
        # 길의 오른쪽/왼쪽: 삼각형이 (v→nxt) 변을 가지면 한쪽, (nxt→v) 면 다른 쪽
        for g in gr:
            sd = None
            for x in g:
                t = K[x].tolist(); i = t.index(v)
                if t[(i + 1) % 3] == nxt: sd = 0
                elif t[(i + 2) % 3] == nxt: sd = 1
                elif q and t[(i + 2) % 3] == pts[q - 1] and sd is None: sd = 0
                elif q and t[(i + 1) % 3] == pts[q - 1] and sd is None: sd = 1
            yield_ = (v, g, sd); 
            if sd is not None: new.setdefault(v, {})[sd] = new.get(v, {}).get(sd, []) + g
    return new


def build(rec, T, z, m, xs, L, y0, H, J, C, hinge):
    """C: 입꼬리 (x, y−y0) · 돌려줌 rec, T, z"""
    o = z != 5; T, z = T[o], z[o]; V = rec[:, :3]; key = keys(V); n = key.max() + 1; P = np.zeros((n, 3)); P[key] = V; K = key[T]
    R = ring(K); xc, yc = C; lc = lambda ax: y0 + np.interp(ax, np.r_[xs[xs < .0145], .0165, xc], np.r_[(L - y0)[xs < .0145], -.0028, yc])
    sk = (P[K][:, :, 2].min(1) > .125) & (np.abs(P[K][:, :, 1] - y0).max(1) < .03); side = {}                     # 길은 얼굴 앞에서만
    NK = K.copy(); nn = n; dup = {}; ends = []
    for sg in (1, -1):
        r = np.array(R); a = int(r[np.argmax(sg * P[r, 0])]); g = np.unique(K[sk]); g = g[~np.isin(g, r)]
        b = int(g[np.argmin((P[g, 0] - sg * xc) ** 2 + (P[g, 1] - y0 - yc) ** 2)]); ban = set(R) - {a}
        cost = lambda p: 30 if abs(p[0]) < abs(P[a, 0]) - .0005 else (p[1] - lc(abs(p[0]))) / .0012
        pt = path(P, K[sk], a, b, cost, ban); gr = cut(K, pt, n, R); ends.append(b)
        for v in pt[:-1]:
            s0, s1 = gr[v].get(0, []), gr[v].get(1, []); h = lambda s: P[K[s]][:, :, 1].mean() if s else 9
            q = s0 if h(s0) < h(s1) else s1
            if v == pt[0]: pass
            dup[v] = nn; NK[q] = np.where(K[q] == v, nn, NK[q]); nn += 1
        print('길', len(pt), (P[pt] * 1e3).round(0)[:, :2].tolist())
    return T, z, K, NK, nn, dup, ends, P, key, R, lc


LV = (.10, .27, .48, .72)                                            # 입선 그늘의 네 단계 (구역 11·10·9·8)
LVA = (.11, .27, .48, .74)
HAIR = (62, 120, 18, 130, 4)                                          # 입선 잔털 수: 선에서 나온 짙은 털 · 선을 덮는 흰 털 · 인중 · 선 아래 옅은 물 · 콧구멍 바깥 골 (한쪽)


def fold(X, T, up):
    """앞에서 본 윗입술 아랫단: x 마다 윗입술 살의 가장 낮은 높이와 그 앞뒤 자리"""
    xs = np.arange(-.0165, .01651, .0003); ye, ze = np.full(len(xs), np.nan), np.full(len(xs), np.nan); T = T[up[T].all(1) & (X[T][:, :, 2].min(1) > .160)]; A = X[T]
    for i, x in enumerate(xs):
        k = (A[:, :, 0].min(1) < x) & (A[:, :, 0].max(1) > x); B = A[k]; best = (9., 0.)
        for a, b in ((0, 1), (1, 2), (2, 0)):
            d0, d1 = B[:, a, 0] - x, B[:, b, 0] - x; q = d0 * d1 < 0; u = (d0[q] / (d0[q] - d1[q]))[:, None]; p = B[q, a] + (B[q, b] - B[q, a]) * u
            if len(p):
                j = np.argmin(p[:, 1]); best = min(best, (p[j, 1], p[p[:, 1] < p[j, 1] + .0005, 2].max()))
        if best[0] < 9: ye[i], ze[i] = best
    ok = ~np.isnan(ye); ye, ze = np.interp(xs, xs[ok], ye[ok]), np.interp(xs, xs[ok], ze[ok]); ye, ze = (ye + ye[::-1]) / 2, (ze + ze[::-1]) / 2; g = np.exp(-.5 * (np.arange(-4, 5) / 1.6) ** 2); g /= g.sum(); sm = lambda a: np.convolve(np.pad(a, 4, mode='edge'), g, 'valid'); return xs, sm(ye), sm(ze)


def paint(X, T, z, m, low, use, y0, snap):
    """입선 물들임 (형선님 1/1 '짙은 색상이 더해지는 게 맞지 않아?', 사진 1): 코 밑 인중 → 입술산 → 양 끝을 한 줄로 이은 짙은 고동. 가운데가 굵고 가장 짙으며 끝은 가늘고 옅게 흰 털로 사라짐.
    선 아래 턱 털과 콧구멍 바깥 골에도 옅게. 빛은 눈 테와 같은 lidRGB (구역 끝 표시 1) — lipRGB 는 입 안 붉은 살과 같이 쓰여 어둡게 하면 안 됨. 단계의 경계에 점을 맞춰 톱니가 없게"""
    xs, ye, ze = fold(X, T, use & ~low); ax = np.abs(X[:, 0]); fy, fz = np.interp(X[:, 0], xs, ye), np.interp(X[:, 0], xs, ze); C = np.stack([xs, ye], 1); near = use & (X[:, 2] > .158) & (ax < .0165) & (X[:, 1] > y0 - .013) & (X[:, 1] < y0 + .012); i = np.nonzero(near)[0]; d = np.full(len(X), 9.); d[i] = np.sqrt(((X[i][:, None, :2] - C[None]) ** 2).sum(2)).min(1)
    d = np.where(low, 9., np.where((X[:, 2] < fz - .0004) & (X[:, 1] < fy + .0025), 0., d)); st = 1 - .96 * ss(ax, .0020, .0120); W = .0008 + .0021 * (1 - ss(ax, .0008, .0055)); s = st * (1 - ss(d / W, 0, 1)) * near
    s = np.where(low, 0., s)                                                 # 아랫입술은 안 칠함 (벌리면 이빨처럼 보임 — 입술 테는 구역 6)
    yn = min(m['noseMesh']['p'][1::3]); ph = (1 - ss(ax, .0002, .0018)) * (~low) * near * (X[:, 1] > y0 - .003) * (1 - ss(X[:, 1], yn + .0015, yn + .0025)); s = np.maximum(s, ph)
    fx = ~near | (ax > .0145)
    for b in LV[::-1]: X2, on = snap(X, T, np.where(near, s - b, -1.), fx | (X[:, 2] < .160)); X = X2; s = np.where(on & near & (np.abs(s - b) < .25) & ~fx, b, s); fx = fx | (on & near)
    a = s[T].mean(1); k = near[T].all(1) & ((z < 5) | (z >= 8) & (z <= 11)); z = np.where(k, 0, z)
    for b, q in zip(LV, (11, 10, 9, 8)): z = np.where(k & (a > b), q, z)
    am = dict(zip((11, 10, 9, 8), LVA)); m['zoneShade'] = [[e[0], 0, am[e[0]], 1] if e[0] in am else e for e in m['zoneShade']]; return X, z


ZTOP = .1802                                                         # 코끝보다 앞으로 안 나오게
SIDEP = .0075
PLUMP, PFUR = .0085, .0095                                          # 입 옆을 앞으로 부풀리는 만큼 · 그 자리 털 길이


def plump(X, e, below):
    """윗입술 위 볼 (형선님 1/2 '코 옆으로 윗입술선 끝까지 통통해', 벌린 입 사진 2): 코 옆 볼살 공에서 입꼬리까지 윗입술선을 따라가는 긴 쿠션 하나. 앞으로 내미는 몫 (0~1).
    가장자리를 따라서는 옆 자리 x 만의 매끈한 값이라 둘레에 홈이 안 생김 (높이까지 섞으면 가장자리 점마다 달라 찢어진 듯함). 맞닿은 아랫입술 가장자리도 같은 몫 → 다물면 틈 없음. 얼굴 폭은 그대로"""
    o = np.argsort(e[:, 0]); ry = np.interp(X[:, 0], e[o, 0], np.convolve(np.pad(e[o, 1], 4, 'edge'), np.ones(9) / 9, 'valid')); ax = np.abs(X[:, 0]); h = X[:, 1] - ry; u = np.abs(h)
    f = ss(ax, .0070, .0155) * (1 - ss(ax, .0175, .0245 + .0100 * ss(u, 0, .0060)))
    v = np.where(below, .78 * (1 - ss(-h, .0005, .0150)), (.78 + .22 * ss(h, 0, .0045)) * (1 - ss(h, .0080, .0200)))
    side = np.exp(-((ax - .0128) / .0056) ** 2 - ((h - .0066) / .0062) ** 2) * ~below * ss(ax, .0062, .0095)                       # 코 바로 옆이 가장 도톰하게 (형선님 '코 옆이 통통해야 귀여워')
    return f * np.where(below & (h > 0), .78, v) * ss(X[:, 2], .125, .150), side, h, ax


def lip_hairs(rec, T, z, nt0, m, y0, low, seed=7):
    """입선 둘레의 가는 진짜 가닥 (세모 기둥, 닫힌 그물): 구역 빛깔만으로는 그은 선처럼 가장자리가 반듯해 만화 같음 → 짙은 털이 선에서 결대로 나오고 흰 털이 선을 덮어 사진처럼 흐려짐. 돌려줌: 점 · 삼각형 · 구역 · 뿌리 점"""
    r = np.random.default_rng(seed); V = rec[:, :3]; t = T[:nt0]; zt = z[:nt0]; c = V[t].mean(1); ax = np.abs(c[:, 0]); N = rec[:, 3:6]; fr = N[t].mean(1); fr /= np.linalg.norm(fr, axis=1, keepdims=True); lw = low[t].all(1); up = ~low[t].any(1); ar = np.linalg.norm(np.cross(V[t[:, 1]] - V[t[:, 0]], V[t[:, 2]] - V[t[:, 0]]), axis=1)
    yn = min(m['noseMesh']['p'][1::3]); face = (c[:, 2] > .158) & (fr[:, 2] > .15); dark = np.isin(zt, (8, 9, 10)); R, F, Z, S = [], [], [], []
    def one(k, d, L, w, bend, zn, up_=0.):
        b_ = r.dirichlet([1, 1, 1]); q = t[k]; n = b_ @ N[q]; n /= np.linalg.norm(n); p = b_ @ V[q] + n * up_; d = np.asarray(d, float); d = d - n * (d @ n); d = d / np.linalg.norm(d) + n * .16; d /= np.linalg.norm(d); a = np.cross(d, n); a /= np.linalg.norm(a); e = np.cross(a, d); P = []
        for u, f in ((0., 1.), (.5, .8)):
            for an in (np.pi / 2, np.pi / 2 + 2.094, np.pi / 2 + 4.189): P.append(p - n * .0002 + d * L * u + bend * u * u + (a * np.cos(an) + e * np.sin(an) * .6) * w * f)
        P.append(p + d * L + bend); P = np.array(P); f = np.array([(0, 2, 1)] + [x for j in range(3) for x in ((j, (j + 1) % 3, 3 + j), ((j + 1) % 3, 3 + (j + 1) % 3, 3 + j))] + [(3 + j, 3 + (j + 1) % 3, 6) for j in range(3)]); X = P[f]; g = np.cross(X[:, 1] - X[:, 0], X[:, 2] - X[:, 0]); f = f if (g * (X.mean(1) - P[:6].mean(0))).sum() > 0 else f[:, ::-1]
        h = rec[q[np.argmax(b_)]].copy(); o = np.repeat(h[None], 7, 0); o[:, :3] = P; o[:, 3:6] = n; o[:, 6:8] += r.random(2); o[:, 11] = .0001; o[:, 12] = 0; F.append(f + len(rec) + 7 * len(R)); R.append(o); Z.extend([zn] * len(f)); S.extend([q[np.argmax(b_)]] * 7)
    def some(k, n, w=None):
        k = np.nonzero(k)[0]; w = ar[k] * (1 if w is None else w[k]); return k[r.choice(len(k), n, p=w / w.sum())] if len(k) else []
    sd = np.sign(c[:, 0]); g = np.array([0, -1., 0])
    for k in some(dark & up & face & (ax < .0135) & (c[:, 1] < y0 + .0005), HAIR[0], 1 - .95 * ss(ax, .003, .0105)): q = ax[k]; one(k, [sd[k] * (.35 + 50 * q + r.normal(0, .25)), -1, 0], (.0016 + .0016 * r.random()) * (1 - .4 * ss(q, .003, .011)), (.00010 + .00006 * r.random()) * (1 - .35 * ss(q, .003, .011)), g * .0003, 8 if r.random() > ss(q, .001, .006) else 9 if r.random() > ss(q, .003, .009) else 11)
    for k in some(up & face & ~dark & (c[:, 1] < y0 + .0050) & (ax > .0015) & (ax < .0140) & (c[:, 1] > y0 - .0085), HAIR[1]): q = ax[k]; one(k, [sd[k] * (.25 + 45 * q + r.normal(0, .22)), -1, 0], .0024 + .0018 * r.random(), .00011 + .00007 * r.random(), g * .0004, 0)
    for k in some(dark & up & face & (ax < .0022) & (c[:, 1] > y0 - .0010) & (c[:, 1] < yn + .0010), HAIR[2]): one(k, [(sd[k] or 1) * (.75 + r.normal(0, .3)), -1, 0], .0011 + .0010 * r.random(), .00009 + .00005 * r.random(), g * .0002, 8 if r.random() > .4 else 9)
    for k in some(lw & face & (ax < .0110) & (c[:, 1] > y0 - .0095), HAIR[3], (1 - .8 * ss(ax, .001, .010)) * (1 - .8 * ss(y0 - c[:, 1] - 55 * ax * ax / .011, .001, .007))): q = ax[k]; one(k, [sd[k] * (.05 + 40 * q + r.normal(0, .18)), -1, 0], .0026 + .0030 * r.random(), .00016 + .00010 * r.random(), g * .0003, 11)
    for s in (1, -1):
        for n_ in range(HAIR[4]): k = np.argmin(np.where(face & up, np.linalg.norm(c[:, :2] - [s * .0056, .1972 + r.normal(0, .0001)], axis=1), 9)); one(k, [s, .24 + r.normal(0, .04), 0], .0040 - .0005 * n_, .00015 - .00002 * n_, np.array([0, .0004, -.0006]), 9, .0005)      # 콧구멍에서 이어진 골 (코 위 몫은 persian_coat.nostril)
    return np.concatenate(R), np.concatenate(F), np.array(Z), np.array(S)


def near_side(Q, K, up, lo, ends):
    adj = collections.defaultdict(set); D = {}; h = []; S = {}
    for t in K.tolist():
        for i in range(3): adj[t[i]].add(t[(i + 1) % 3]); adj[t[(i + 1) % 3]].add(t[i])
    for e, v in ((up, 0), (lo, 1)):
        for x in e:
            if x not in ends: D[x] = 0.; S[x] = v; heapq.heappush(h, (0., int(x)))
    while h:
        d, x = heapq.heappop(h)
        if d > D[x] or d > .08: continue
        for y in adj[x]:
            if y in ends: continue
            c = d + np.linalg.norm(Q[x] - Q[y])
            if c < D.get(y, 1e9): D[y] = c; S[y] = S[x]; heapq.heappush(h, (c, y))
    o = np.zeros(len(Q), bool)
    for x, v in S.items(): o[x] = v
    return o


LIPD = .0008
INS = .0030
TUCK = (.0, .0)                                               # 아랫살이 윗살 안으로 겹치는 높이 · 깊이
DROP = (.0010, .12)                                                 # 조금 벌릴 때 볼 털 밑 윗살이 따라 내려와 옆을 덮는 만큼 · 다 내려가는 각 (크게 벌려야 옆이 트임)
KC = .36                                                             # 입꼬리 무게: 입 높이의 위에서 이만큼 되는 곳이 가장 넓고, 아래는 혓바닥처럼 길게 좁아짐 (형선님 1/2 01:42)
RND = (.0050, .0010)                                                # 벌릴 때 위·아래 테두리가 휘기 시작하는 너비
LZ, LX = .1746, 22.                                                 # 아랫입술 가장자리의 앞뒤 자리 (가운데 z, 옆으로 갈수록 뒤로)
CHP = ([0, 2, 5, 8, 11, 13.5, 16], [0, .7, 1.1, .5, -1.3, -4.0, -8.5])     # 턱 옆모습: 입술 가장자리에서 아래로 mm → 앞으로 mm (둥근 턱, 밑이 모나지 않게)


def chin(Q, low, y0, rim):
    """아랫입술에서 턱 밑까지를 매끈한 둥근 면 하나로 (전엔 입술 판·턱 공이 따로라 그 사이가 톱니 그늘, 턱 밑이 칼로 자른 선). 돌려줌: 옮긴 만큼 섞인 몫"""
    ax = np.abs(Q[:, 0]); t = (y0 - LIPD - Q[:, 1]) * 1e3; p, v = (np.array(a, float) for a in CHP); g = np.linspace(0, 16, 161); k = np.exp(-.5 * (np.arange(-15, 16) / 7.) ** 2); k /= k.sum(); c = np.interp(g, p, v); c = np.convolve(np.pad(c, 15, mode='reflect', reflect_type='odd'), k, 'valid')
    w = low * (1 - ss(ax, .0120, .0190)) * (1 - ss(t, 12.5, 17.5)) * (Q[:, 2] > .145) * (t > -1.5); w = w * np.maximum(1 - ss(ax, .0110, .0145), ss(np.sqrt(((Q[:, None] - rim[None]) ** 2).sum(2)).min(1), .0002, .0050)); z = LZ - LX * ax ** 2 + np.interp(t, g, c) * 1e-3 * (1 - .5 * ss(ax, .006, .016)); Q[:, 2] += w * (z - Q[:, 2]); return w


TAPER = .36                                                         # 턱 밑으로 갈수록 좁아지는 만큼 (벌리면 네모난 판처럼 각지던 것)
FLESH = (.0022, .0004, .0019, .0)                                # 입가 살: 아래쪽 앞으로 · 위쪽 앞으로 · 옆으로 · 테를 안으로
FURK = 1.5
DEPTH = .040                                                        # 입 안 깊이
COLS = 29


def make(rec, T, z, m, xs, L, y0, H, J, C=(.0180, -.0020), hinge=(0, .182, .119)):
    T, z, K, NK, nn, dup, ends, P, key, R, lc = build(rec, T, z, m, xs, L, y0, H, J, C, hinge); xc, yc = C[0], y0 + C[1]
    # 갈린 아래쪽 점을 따로 만듦
    low = NK != K; pr = {}; T = T.copy(); add = []
    for i, j in zip(*np.nonzero(low)):
        k = (T[i, j], NK[i, j])
        if k not in pr: pr[k] = len(rec) + len(add); add.append(rec[k[0]].copy())
        T[i, j] = pr[k]
    rec = np.concatenate([rec, np.array(add)]); nv = len(rec); kv = np.full(nv, -1); kv[T.ravel()] = NK.ravel(); Q = np.zeros((nn, 3)); Q[kv[kv >= 0]] = rec[kv >= 0][:, :3]
    r = ring(NK); i0 = r.index(ends[0]); r = r[i0:] + r[:i0]; i1 = r.index(ends[1]); A, B = np.array(r[:i1 + 1]), np.array((r[i1:] + r[:1])[::-1])
    low_ = set(dup.values()); up, lo = (B, A) if low_ & set(A.tolist()) else (A, B)      # 둘 다 +x → −x
    # 갈린 선을 고르게 (털 밑이라 안 보이지만 벌리면 가장자리)
    for _ in range(70):
        for e in (up, lo):
            q = Q[e].copy(); k = np.abs(q[1:-1, 0]) > (.0085 if _ < 6 else .0120); q[1:-1][k] = (.5 * q[1:-1] + .25 * (q[:-2] + q[2:]))[k]; Q[e] = q
    for v, u_ in dup.items(): Q[v] = Q[u_] = (Q[v] + Q[u_]) / 2      # 볼 털 밑 갈린 선은 위아래가 꼭 같은 자리 (다물면 틈 없이)
    # 아랫입술 가장자리: 다물면 볼살 뒤에 숨는 높이까지 올려, 벌렸을 때 물결 없이 한 줄 (w 를 따라 파이면 양옆이 송곳니 밑에서 움푹 들어감)
    e = np.array(lo); a_ = np.abs(Q[e, 0]); f = 1 - ss(a_, .0095, .0136); Q[e, 1] += f * (y0 - LIPD - Q[e, 1]) * (Q[e, 1] < y0 - LIPD); Q[e, 2] += f * (LZ - LX * a_ ** 2 - Q[e, 2])
    for _ in range(60):
        q = Q[lo].copy(); k = (np.abs(q[1:-1, 0]) > .0070) & (np.abs(q[1:-1, 0]) < .0165); q[1:-1][k] = (.5 * q[1:-1] + .25 * (q[:-2] + q[2:]))[k]; Q[lo] = q      # 벌린 테두리의 옆 아래가 각지지 않게
    a_ = np.abs(Q[lo, 0]); k = ss(a_, .0105, .0135) * (1 - ss(a_, xc - .0030, xc - .0002)); q = Q[lo].copy(); q[:, 1] += TUCK[0] * k; q[:, 0] -= np.sign(q[:, 0]) * .6 * TUCK[1] * k; q[:, 2] -= .8 * TUCK[1] * k; Q[lo] = q      # 볼 밑에서는 아랫살이 윗살 안쪽으로 조금 겹침 (새끼는 턱과 머리가 다른 배율로 자라, 맞대기만 하면 가는 검은 줄이 벌어짐)
    # 무게: 입선에서 위 0 · 아래 1, 입꼬리로 갈수록 폭을 두고 섞임 (입꼬리는 반)
    bi = np.rint(rec[:, 13:17]).astype(int); bw = rec[:, 17:21].copy(); inl = np.zeros(nn, int); inl[up] = 1; inl[lo] = -1; inl[ends] = 0
    use = kv >= 0; X = np.zeros((nv, 3)); X[use] = Q[kv[use]]; rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); ax = np.abs(X[:, 0]); s = lc(np.minimum(ax, xc)) - X[:, 1]
    lw = np.zeros(nv); lw[use] = inl[kv[use]]
    k = np.isin(z, (8, 10)) & np.isin(NK, [x for x in lo if abs(Q[x, 0]) < .0135]).any(1); z = np.where(k, 0, z)      # 볼살 뒤로 올린 아랫입술은 털빛
    hh = .0004 + .0100 * ss(ax, xc - .0100, xc + .0015)
    # 위쪽 살인지 아래쪽 살인지: 그물을 따라 어느 입술 가장자리에서 더 가까운지 (높이만 보면 볼살 밑으로 접힌 자리에서 틀려, 위아래를 잇는 띠가 생겼음)
    oldw = (bw * (bi == J)).sum(1); gd = near_side(Q, NK, up, lo, ends); cw = np.zeros(nv); cw_ = chin(Q, gd, y0, Q[[v for v in lo if abs(Q[v, 0]) > .0110]]); tq = (y0 - Q[:, 1]) * 1e3; aq = np.abs(Q[:, 0]); tp = gd * ss(tq, 3, 11) * (1 - .6 * ss(tq, 22, 36)) * (1 - ss(aq, .019, .034)) * (Q[:, 2] > .125); tp[lo] = 0; Q[:, 0] *= 1 - TAPER * tp; Q[:, 1] += .0055 * tp * ss(aq, .004, .014); cw[use] = cw_[kv[use]]; X[use] = Q[kv[use]]; rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); below = np.zeros(nv, bool); below[use] = gd[kv[use]]; below = np.where(ax < xc - .0005, below, s > 0); 
    def rimy(e):      # 실제 입술 가장자리의 높이 (좌우 따로): 무게가 가장자리 점마다 들쭉날쭉하지 않게
        q = Q[e]; o = np.zeros(nv)
        for sg in (1, -1): p = q[sg * q[:, 0] >= 0]; p = p[np.argsort(np.abs(p[:, 0]))]; k_ = sg * X[:, 0] >= 0; o[k_] = np.interp(ax[k_], np.abs(p[:, 0]), p[:, 1])
        return o
    er = np.isin(np.where(use, kv, -1), np.r_[up, lo]); nr = use & ~er & (ax > .0085) & (ax < xc + .0002) & (X[:, 2] > .146) & (np.abs(X[:, 1] - y0) < .012); bad = nr & below & (X[:, 1] > rimy(lo) - .0006); X[bad, 1] = rimy(lo)[bad] - .0006; b2 = nr & ~below & (X[:, 1] < rimy(up) + .0006); X[b2, 1] = rimy(up)[b2] + .0006; rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); Q[kv[use]] = X[use]; print('가장자리를 넘은 점', int(bad.sum()), int(b2.sum()))      # 고르게 편 가장자리 안쪽으로 비어져 나온 점
    s = np.where(below, np.maximum(rimy(lo) - X[:, 1], 0), np.minimum(rimy(up) - X[:, 1], 0)); s = np.where(np.isin(np.where(use, kv, -1), np.r_[up, lo]), 0., s)
    tu, tl = (k_ * (1 - np.sqrt(1 - np.clip((ax - a_) / (xc - a_), 0, 1) ** p_)) for a_, p_, k_ in zip(RND, (2.4, 2.1), (KC, 1 - KC)))
    # 벌린 둘레가 꼭 매끈한 꼴이 되게: 크게 벌린 각에서 앞에서 본 높이를 먼저 정하고 (아래는 길쭉한 타원, 위는 옆만 둥글게) 가장자리 점마다 그 높이가 되는 턱 몫을 거꾸로 셈
    th_, hy, hz = .75, hinge[1], hinge[2]; rot = lambda q: hy + np.cos(th_) * (q[:, 1] - hy) - np.sin(th_) * (q[:, 2] - hz); cq = Q[ends].mean(0)[None]; yk = float(cq[0, 1] + KC * (rot(cq)[0] - cq[0, 1]))
    def solve(e, des, a0):
        q = Q[e]; a = np.abs(q[:, 0]); o_ = np.argsort(a); wv_ = np.clip((des(a) - q[:, 1]) / (rot(q) - q[:, 1]), 0, 1); g_ = np.linspace(0, xc, 120); wg = np.interp(g_, a[o_], np.convolve(np.pad(wv_[o_], 3, 'edge'), np.ones(7) / 7, 'valid')); wg[-1] = KC; return np.interp(ax, g_, np.where(g_ < a0, wg, wg))
    mid = np.abs(Q[lo][:, 0]) < .004; yb_ = float(rot(Q[lo][mid]).mean()); wl_ = solve(lo, lambda a: yk + (yb_ - yk) * (1 - np.clip(a / xc, 0, 1) ** 1.75) ** .58, 0); tl = 1 - wl_ * ss(ax, .0010, .0040) - (1 - ss(ax, .0010, .0040))
    au_ = .0050; yu_ = float(np.interp(au_, *(lambda q: (np.abs(q[:, 0])[np.argsort(np.abs(q[:, 0]))], q[np.argsort(np.abs(q[:, 0])), 1]))(Q[up]))); tu = np.minimum(solve(up, lambda a: yk + (yu_ - yk) * np.sqrt(1 - np.clip((a - au_) / (xc - au_), 0, 1) ** 1.9), 0), KC) * ss(ax, au_, au_ + .003)
    if os.environ.get('DBG'): print('둘레', yk, yb_, yu_, [(round(a * 1e3, 1), round(b * 1e3, 1), round(c * 1e3, 1)) for a, b, c in Q[lo]])
    w = np.where(below, (1 - tl) + tl * ss(s, 0, .0004 + .009 * ss(ax, .010, xc)), tu * (1 - ss(-s, 0, .0004 + .009 * ss(ax, .010, xc))))      # 벌린 테두리가 둥근 달걀꼴: 입꼬리 반반에서 타원처럼 갈라짐
    w *= 1 - ss(ax, xc - .002, xc + .032); w *= 1 - ss(y0 - X[:, 1], .018, .064); w *= ss(X[:, 2], .098, .144); near = use & (X[:, 1] < y0 + .03) & (X[:, 2] > .096); w = np.where(near, w, 0)
    er_ = Q[np.r_[up, lo]]; hk = np.zeros(nv); q_ = np.nonzero(use & (ax < xc + .02) & (np.abs(X[:, 1] - y0) < .02) & (X[:, 2] > .13))[0]; hk[q_] = 1 - ss(np.sqrt(((X[q_][:, None] - er_[None]) ** 2).sum(2)).min(1), .0015, .0120)
    for i in np.nonzero(use & ((w > 0) | (oldw > 0) | (hk > 0)))[0]:
        a = bi[i] == J; o = bw[i].copy(); o[a] = 0; t = o.sum()
        if t < 1e-6: o[:] = 0; bi[i, 0] = H; o[0] = 1; a = bi[i] == J
        else: o /= t
        if hk[i] > 0:                                                     # 입 둘레는 머리 뼈만 (목 뼈 몫이 남으면 새끼처럼 목과 머리 배율이 다를 때 입 안과 겉이 어긋나 가는 검은 줄이 생김)
            o *= 1 - hk[i]; h = np.nonzero(bi[i] == H)[0]; h = int(h[0]) if len(h) else next(int(x) for x in np.argsort(o) if bi[i, x] != J or True); r_ = o[h] if bi[i, h] != H else 0.; bi[i, h] = H; o[h] += hk[i]; o /= o.sum()
        o *= 1 - w[i]; q = np.nonzero(a)[0]; q = q[0] if len(q) else int(np.argmin(o)); o[q] = 0; bi[i, q] = J; o[q] = w[i]; bw[i] = o / o.sum()
    rec[:, 13:17], rec[:, 17:21] = bi, bw
    import persian_coat as PC; Y, z = paint(X, T, z, m, below, use, y0, PC.snap); X = np.where(use[:, None], Y, X); rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); Q[kv[use]] = X[use]
    X0 = X.copy(); pw, sd_, h_, ax_ = plump(X, Q[up], below); pw = pw * use; pr_ = np.maximum(pw, sd_) * use; cap = lambda v: np.where(v > ZTOP - .0025, ZTOP - .0025 * np.exp(-(v - ZTOP + .0025) / .0025), v); dz_ = np.maximum(cap(X[:, 2] + PLUMP * pw + SIDEP * sd_ * use) - X[:, 2], 0); pw = dz_ / PLUMP; X = X + np.stack([0 * pw, 0 * pw, PLUMP * pw], 1); n_ = PC.EL._vnormals(X, T) - PC.EL._vnormals(X0, T); k = use & (pw > .01); rec[k, 3:6] += n_[k]; rec[k, 3:6] /= np.linalg.norm(rec[k, 3:6], axis=1, keepdims=True); rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); Q[kv[use]] = X[use]; ax = np.abs(X[:, 0])
    t_ = (y0 - X[:, 1]) * 1e3; k = np.maximum(.95 * np.minimum(cw * 1.6, 1), .85 * use * (below | (t_ > 8)) * (1 - ss(ax, .016, .026)) * (X[:, 2] > .128) * ss(t_, 8, 12) * (1 - ss(t_, 24, 34))); o = np.stack([X[:, 0] * 32, .50 - .10 * ss(t_, 2, 9) + .22 * ss(t_, 11, 18), np.ones(nv)], 1); o /= np.linalg.norm(o, axis=1, keepdims=True); rec[:, 3:6] = rec[:, 3:6] * (1 - k[:, None]) + o * k[:, None]; rec[:, 3:6] /= np.maximum(np.linalg.norm(rec[:, 3:6], axis=1, keepdims=True), 1e-9)
    # 입술 가장자리 털은 0 에서 시작해 금세 길어짐 (맨살 겹도 털 길이만큼 떠 있어, 길면 겉살과 입 안 사이가 벌어져 바깥이 비침)
    i_ = np.nonzero(use & (ax < xc + .03) & (X[:, 2] > .12) & (np.abs(X[:, 1] - y0) < .04))[0]; e = Q[np.array(up + lo) if isinstance(up, list) else np.r_[up, lo]]; d = np.sqrt(((X[i_][:, None] - e[None]) ** 2).sum(2)).min(1); rec[i_, 11] = np.minimum(rec[i_, 11], .0002 - .0002 * ss(ax[i_], .0105, .0130) + (FURK + 3.0 * (~below[i_]) * ss(ax[i_], .0105, .0140)) * d); k = use & ~below & (ax > .0105) & (ax < xc + .004) & (X[:, 2] > .14) & (X[:, 1] < rimy(up) + .006); rec[k, 8:11] = rec[k, 8:11] * .4 + np.array([0, -.9, .1])      # 입꼬리 쪽 윗털은 아래로 흘러 갈린 자리를 덮음
    rec[i_, 11] = np.maximum(rec[i_, 11], np.minimum(PFUR, 1.3 * np.maximum(d - .0020, 0)) * ss(pw[i_], .15, .6))      # 부푼 자리의 털도 도톰하게 (갈린 가장자리에서는 그대로 짧게)
    ns_ = np.stack([np.sign(X[:, 0]) * (.10 + 34 * np.maximum(ax_ - .0110, -.006)), np.clip(np.where(below, .05, (h_ - .0045) / .0110), -.14, .70), np.ones(nv)], 1); ns_ /= np.linalg.norm(ns_, axis=1, keepdims=True); kn = (.80 * np.minimum(pr_ * 1.8, 1) * ss(ax_, .0060, .0120) * use)[:, None]; rec[:, 3:6] = rec[:, 3:6] * (1 - kn) + ns_ * kn; rec[:, 3:6] /= np.maximum(np.linalg.norm(rec[:, 3:6], axis=1, keepdims=True), 1e-9)      # 긴 쿠션의 둥근 법선: 위는 밝고 아래 가장자리는 살짝 그늘
    # 입가의 살: 비스듬히 보면 먼 쪽 입 안 벽이 그대로 얼굴 윤곽이 되던 것 → 입술 테 바깥 살을 도톰하게, 테는 안쪽으로 말림
    X1 = X.copy(); dr = np.full(nv, 9.)
    for e_, k_ in ((up, ~below), (lo, below)): q_ = np.nonzero(use & k_ & (ax < .034) & (X[:, 2] > .12) & (np.abs(X[:, 1] - y0) < .03))[0]; dr[q_] = np.sqrt(((X[q_][:, None] - Q[e_][None]) ** 2).sum(2)).min(1)
    isr = np.isin(np.where(use, kv, -1), np.r_[up, lo]); bp = (1 - ss(t_, 2, 9) * below) * ss(dr, .0004, .0024) * (1 - ss(dr, .0045, .0110)) * ss(ax, .0060, .0115) * (1 - ss(ax, .0220, .0300)) * use * ~isr
    # 입 옆과 턱 살을 한 덩이로 고르게 (주름진 띠가 안 생기게)
    kx_ = kv[use]; Xq = np.zeros((nn, 3)); Xq[kx_] = X[use]; mk_ = np.zeros(nn); mk_[kx_] = (below * ss(dr, .0006, .0030) * (1 - ss(dr, .018, .026)) * ss(ax, .002, .008) * (1 - ss(ax, .024, .032)))[use]; ed_ = np.concatenate([NK[:, [0, 1]], NK[:, [1, 2]], NK[:, [2, 0]]]); ed_ = np.r_[ed_, ed_[:, ::-1]]; cn = np.bincount(ed_[:, 0], minlength=nn)
    for it_ in range(36): av = np.stack([np.bincount(ed_[:, 0], Xq[ed_[:, 1], i], minlength=nn) for i in range(3)], 1) / np.maximum(cn, 1)[:, None]; Xq += (.55 if it_ % 2 == 0 else -.50) * mk_[:, None] * (av - Xq)
    X[use] = Xq[kx_]; X[:, 2] += np.where(below, FLESH[0], FLESH[1]) * bp; X[:, 0] += np.sign(X[:, 0]) * FLESH[2] * bp; X[:, 2] -= FLESH[3] * isr * ss(ax, .0060, .0115); ax = np.abs(X[:, 0]); fm = np.zeros(nv); fm[use] = mk_[kx_]; rec[:, 11] = np.maximum(rec[:, 11], fm * np.minimum(.0085, 1.7 * np.maximum(dr - .0008, 0)) * (dr < 1)); rec[:, 8:11] = rec[:, 8:11] * (1 - .6 * fm[:, None]) + .6 * fm[:, None] * np.stack([X[:, 0] * 30, np.full(nv, -.85), np.full(nv, -.15)], 1)
    vn = PC.EL._vnormals(X, T); on_ = np.stack([X[:, 0] * 26, np.full(nv, .55), np.ones(nv)], 1); on_ /= np.linalg.norm(on_, axis=1, keepdims=True); vn = .2 * vn + .8 * on_; vn /= np.linalg.norm(vn, axis=1, keepdims=True); rec[:, 3:6] = np.where(fm[:, None] > .02, rec[:, 3:6] * (1 - fm[:, None]) + vn * fm[:, None], rec[:, 3:6])
    n_ = PC.EL._vnormals(X, T) - PC.EL._vnormals(X1, T); k = use & (bp > .01) & (fm < .02); rec[k, 3:6] += n_[k]; rec[k, 3:6] /= np.linalg.norm(rec[k, 3:6], axis=1, keepdims=True); rec[:, :3] = np.where(use[:, None], X, rec[:, :3]); Q[kv[use]] = X[use]; ax = np.abs(X[:, 0])
    jf = .0110 * ss(t_, 3, 9) * (1 - .5 * ss(t_, 16, 30)) * (1 - ss(ax, .020, .032)) * (below & use) * (X[:, 2] > .120); jk = ss(jf, .0005, .006)[:, None] * .4; rec[:, 11] = np.maximum(rec[:, 11], jf); rec[:, 8:11] = rec[:, 8:11] * (1 - jk) + jk * np.stack([X[:, 0] * 14, np.full(nv, -.95), np.full(nv, -.25)], 1)      # 턱 밑 털: 좁아진 입 밑으로 맨살 턱이 각져 보이지 않게
    # 입 안 주머니
    u = np.linspace(1, -1, COLS); ed = lambda e, x: np.stack([np.interp(-x, -Q[e][np.argsort(-Q[e][:, 0]), 0], Q[e][np.argsort(-Q[e][:, 0]), i]) for i in range(3)], 1)
    PN = np.zeros(nn); PN[kv[use]] = PLUMP * pw[use]; pe = lambda e, x: np.interp(-x, -Q[e][np.argsort(-Q[e][:, 0]), 0], PN[e][np.argsort(-Q[e][:, 0])])      # 볼을 부풀린 만큼 (입 안 깊은 벽은 안 따라 나오게 — 혀 옆을 가림)
    gx = u * xc * .97; Eu, El = ed(up, gx), ed(lo, gx); Pu, Pl = pe(up, gx), pe(lo, gx); cs = np.sqrt(np.clip(1 - u ** 2, 0, 1)); rows = []
    #      뒤로, 위로, 좁히기, 턱 몫, 구역
    for bk, hi, nar, wj, src in ((.0030, .0006, .96, 0, 0), (.0100, .0030, .90, 0, 0), (.0210, .0034, .80, 0, 0), (DEPTH, .0006, .70, .35, 2), (DEPTH, -.0092, .76, 1, 2), (.0210, -.0098, .80, 1, 1), (.0100, -.0074, .87, 1, 1), (.0030, -.0014, .96, 1, 1)):
        E = Eu if src == 0 else El if src == 1 else (Eu + El) / 2; p = E.copy(); p[:, 0] *= 1 - (1 - nar) * cs; zb = E[:, 2] - (Pu if src == 0 else Pl if src == 1 else (Pu + Pl) / 2) * ss(bk, .0025, .0120) - bk * (.06 + .94 * cs); p[:, 2] = zb; p[:, 1] = E[:, 1] + hi * (.04 + .96 * cs)
        ik = ss(np.abs(u), .40, .70); p[:, 0] -= np.sign(gx) * (INS + .10 * bk) * ik; p[:, 2] -= .8 * INS * ik      # 볼 쪽은 얼굴 겉이 옆을 봄: 입 안 벽을 안쪽으로 들여 다문 입의 갈린 선으로 비치지 않게
        if src != 0 and bk > .005: f = ss(cs, 0, .8); p[:, 1] = p[:, 1] * (1 - f) + np.minimum(p[:, 1], y0 - .0042 + hi * .6) * f
        k = .5 * (1 - ss(np.sqrt(np.clip((xc - np.abs(gx)) / .0100, 0, 1)), 0, 1)); wv = wj * (1 - 2 * k) + 2 * KC * k; rows.append((p, wv))
    G = np.array([a for a, _ in rows]); W = np.array([b for _, b in rows]); nr = len(G); base = len(rec); tri = []; zn = []
    Gi = base + np.arange(nr * COLS).reshape(nr, COLS)
    for a in range(nr - 1):
        for c in range(COLS - 1): tri += [(Gi[a, c], Gi[a, c + 1], Gi[a + 1, c]), (Gi[a, c + 1], Gi[a + 1, c + 1], Gi[a + 1, c])]; zn += [6 if a in (0, nr - 2) else 7] * 2
    ex = []; ew = []
    def strip(e, row, flip, wf):
        b0 = base + nr * COLS + len(ex); ex.extend(Q[e]); ew.extend(wf); i = c = 0
        while i < len(e) - 1 or c < COLS - 1:
            if c == COLS - 1 or (i < len(e) - 1 and Q[e[i + 1], 0] > G[row, c + 1, 0]): t = (b0 + i, b0 + i + 1, Gi[row, c]); i += 1
            else: t = (b0 + i, Gi[row, c + 1], Gi[row, c]); c += 1
            tri.append(t if not flip else t[::-1]); zn.append(6)
            if not 5 < c < COLS - 6: tri.append(tri[-1][::-1]); zn.append(6)
    wk = np.zeros(nn); wk[kv[use]] = w[use]; strip(up, 0, 0, wk[up]); strip(lo, nr - 1, 1, wk[lo])
    for c in (0, COLS - 1):      # 양 끝 막기
        for a in range(1, nr - 1): t = (Gi[0, c], Gi[a, c], Gi[a + 1, c]); tri += [t, t[::-1]]; zn += [6, 6]
        q = base + nr * COLS + (0 if c == 0 else len(up) - 1); t = (q, Gi[0, c], Gi[nr - 1, c]); tri += [t, t[::-1]]; zn += [6, 6]
    Pn = np.concatenate([G.reshape(-1, 3), np.array(ex)]); Wn = np.r_[W.ravel(), ew]; tri = np.array(tri); zn = np.array(zn)
    # 법선: 벌어진 모양에서 (다문 모양은 눌려 있어 못 씀)
    op = Pn.copy(); hv = np.array(hinge); th = .55; c_, s_ = np.cos(th), np.sin(th); d = Pn - hv; rt = np.stack([d[:, 0], c_ * d[:, 1] - s_ * d[:, 2], s_ * d[:, 1] + c_ * d[:, 2]], 1) + hv; op += (rt - Pn) * Wn[:, None]
    l = tri - base; fn = np.cross(op[l[:, 1]] - op[l[:, 0]], op[l[:, 2]] - op[l[:, 0]]); cen = np.array([0, op[:, 1].mean(), .160]); fc = op[l].mean(1); print('안을 보는 면', float(((fn * (cen - fc)).sum(1) > 0).mean().round(3)))
    N = np.zeros((len(Pn), 3)); sgn = np.sign((fn * (cen - fc)).sum(1))
    for i in range(3): np.add.at(N, l[:, i], fn * sgn[:, None])
    N += (cen - op) * 1e-5
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
    def mk(P, N, W, fur=.0): q = np.zeros((len(P), rec.shape[1])); q[:, :3] = P; q[:, 3:6] = N; q[:, 6:8] = P[:, :2] / .05 + .3; q[:, 8:11] = [0, -.9, 0]; q[:, 11] = fur; q[:, 13] = H; q[:, 14] = J; q[:, 17] = 1 - W; q[:, 18] = W; return q
    nt0 = len(T); rec = np.concatenate([rec, mk(Pn, N, Wn)]); T = np.concatenate([T, tri]); z = np.r_[z, zn]
    # 이빨
    for jaw, x, ln, rd in ((0, .0086, .0052, .0014), (1, .0066, .0032, .0011)):
        for sg in (1, -1):
            e = ed(lo if jaw else up, np.array([sg * x]))[0]; b = e + [0, -.0014 if jaw else .0016, -.0078 if jaw else -.0066]; dr = np.array([0, 1 if jaw else -1, -.10 if jaw else -.16]); dr /= np.linalg.norm(dr); p = []; nn_ = []
            for t, k in ((0, 1), (.45, .86), (.78, .64), (.94, .36)):
                for q in range(8): a = q * np.pi / 4; v = np.array([np.cos(a), 0, np.sin(a)]); p.append(b + dr * ln * t + v * rd * k); nn_.append(v - dr * -.25)
            p.append(b + dr * ln); nn_.append(dr); f = []
            for a in range(3):
                for q in range(8): i, j = a * 8 + q, a * 8 + (q + 1) % 8; f += [(i, j, i + 8), (j, j + 8, i + 8)]
            f += [(24 + q, 24 + (q + 1) % 8, 32) for q in range(8)] + [(0, q, q + 1) for q in range(1, 7)]; p, f = np.array(p), np.array(f); g = np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]]); mid = p[f].mean(1) - b - dr * (((p[f].mean(1) - b) @ dr)[:, None]); f = np.where(((g * mid).sum(1) > 0)[:, None], f, f[:, ::-1])
            nn_ = np.array(nn_); nn_ /= np.linalg.norm(nn_, axis=1, keepdims=True); q = mk(p, nn_, np.full(len(p), float(jaw))); T = np.concatenate([T, f + len(rec)]); z = np.r_[z, np.zeros(len(f), int)]; rec = np.concatenate([rec, q])
    lowv = np.zeros(len(rec), bool); lowv[:nv] = below; hr_, hf, hz, hs = lip_hairs(rec, T, z, nt0, m, y0, lowv); h0 = len(rec); rec = np.concatenate([rec, hr_]); T = np.concatenate([T, hf]); z = np.r_[z, hz]
    # 조금 벌린 입(먹기·야옹)에서 옆이 먼저 검게 트이지 않게: 볼 쪽 윗살이 벌림을 따라 내려옴 (몸 파일 lipDrop — 앱 DogSkin.compute·preview.shells 와 같은 셈)
    b3 = len(Gi.ravel()) + base; dd = np.zeros(len(rec)); ud = np.zeros(nv); ry = rimy(up); kx = lambda a: ss(a, .0095, .0140) * (1 - .8 * ss(a, .0140, xc)); ud = np.where(use & (~below | (ax > xc - .0005)) & (X[:, 2] > .135), DROP[0] * kx(ax) * (1 - ss(ax, xc + .0005, xc + .0110)) * (1 - ss(np.where(ax > xc - .0005, np.abs(X[:, 1] - ry), X[:, 1] - ry), .0010, .0130)), 0); dd[:nv] = ud; e_ = np.abs(Q[up][:, 0]); dd[b3:b3 + len(up)] = DROP[0] * kx(e_); e2 = np.abs(Q[lo][:, 0]); dd[b3 + len(up):b3 + len(up) + len(lo)] = np.where(e2 > xc - .0005, DROP[0] * kx(e2), 0)      # 입꼬리 점은 위아래 같이
    dd[h0:] = dd[hs]; drop = dd
    # 안 쓰는 점 빼고 구역 차례로
    o = np.argsort(z, kind='stable'); T, z = T[o], z[o]; us = np.unique(T); mp = np.full(len(rec), -1); mp[us] = np.arange(len(us)); rec, T = rec[us], mp[T]; drop = np.r_[drop, np.zeros(max(0, len(mp) - len(drop)))][us]; i_ = np.nonzero(drop > 2e-5)[0]; m['lipDrop'] = dict(i=i_.tolist(), d=[round(float(v), 6) for v in drop[i_]], a=DROP[1]); li = mp[np.array(m['lids']['i'])]; assert (li >= 0).all(); m['lids']['i'] = li.tolist(); m['zones'] = np.bincount(z, minlength=len(m['zones'])).tolist()
    m['zoneShade'] = [[6, 0, .96] if e[0] == 6 else [7, 0, 1.] if e[0] == 7 else e for e in m['zoneShade']]
    m['joints'][J]['r'] = list(map(float, hinge)); m['mouth'] = [0., float(y0), .1584]; m['mouthS'] = [.0005, .0003, .0133]; m['mouthLow'] = [0., float(y0) - .0062, .1560]; m['mouthLowS'] = [.0005, .0003, .004]; m['mouthWall'] = .02; m['mouthBag'] = 1; m['tongueArch'] = .0095
    m['tongue'], m['tongueS'] = [0., float(y0) - .0052, .1522], [.0084, .0019, .0188]
    return rec, T
