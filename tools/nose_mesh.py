"""코 그물 하나 (0.14.98): 콧구멍은 검은 공이 아니라 그물 점을 안으로 눌러 판 구멍 — 안쪽은 둥글고 깊고, 바깥 옆으로 트인 쉼표 꼴. 가운데 얕은 세로 홈도 그물.
몸 파일 noseMesh = {p, n, t, s, holes: []}. s = 점마다 밝기 (1 = 코 빛 그대로 ~ 0 = 구멍 속 어둠). 앱(DogSkin.noseMesh·noseTexture)과 그림 도구(shade)가 같은 값을 씀
쓰기:  import nose_mesh as NM;  NM.put(m, 'dog'|'cat', c, w, h, d, out)   (c: 코 가운데 얼굴 겉 (m), w·h 반너비·반높이, d 볼록한 깊이, out 얼굴 겉에서 나온 만큼 (mm))"""
import numpy as np
import eyelids as EL
ss = EL.ss; mm = 1e-3
# 콧구멍 길 (u = |x|/w, v = y/h, 반지름) 안쪽 둥근 끝 → 바깥 옆 꼬리 · 깊이(d 비) · 꼬리 깊이 비
HOLE = {'dog': ([(.37, .02, .185), (.44, -.04, .185), (.53, -.15, .145), (.63, -.25, .105), (.74, -.30, .075), (.85, -.29, .055)], .62, .30),
        'cat': ([(.34, -.20, .120), (.42, -.18, .130), (.54, -.20, .105), (.68, -.27, .070), (.82, -.33, .050)], .52, .40)}
LIP = {'dog': .10, 'cat': .05}; GROOVE = {'dog': (.050, .17, .30), 'cat': (.060, .10, -.05)}


def edge(kind, t):
    """코 둘레 (각 t → u, v 단위)"""
    x, y = np.cos(t), np.sin(t)
    if kind == 'dog': wd = 1 - .40 * ss(-y, -.10, 1.); return wd * np.sign(x) * np.abs(x) ** .84, np.sign(y) * np.abs(y) ** .90 * np.where(y > 0, .92, 1.)
    wd = 1 - .52 * ss(-y, -.25, 1.); return wd * np.sign(x) * np.abs(x) ** .85, y * np.where(y > 0, .72, 1.05) - .10 * (1 - np.abs(x)) * np.maximum(y, 0)


def field(kind, U, V, w, h):
    """콧구멍 가장자리에서 잰 자리 q (1 = 가장자리, 0 = 길 가운데) 와 길을 따라간 몫"""
    C = np.array(HOLE[kind][0]); s = np.linspace(0, 1, 60); k = np.linspace(0, 1, len(C)); c = np.stack([np.interp(s, k, C[:, i]) for i in range(3)], 1); a = h / w
    d = np.hypot(np.abs(U)[..., None] - c[:, 0], (V[..., None] - c[:, 1]) * a) / c[:, 2]; i = d.argmin(-1); return np.take_along_axis(d, i[..., None], -1)[..., 0], s[i]


def height(kind, U, V, w, h):
    """앞으로 나온 높이 (d 비) 와 밝기"""
    t = np.arctan2(V, U); tt = np.linspace(-np.pi, np.pi, 721); eu, ev = edge(kind, tt); ta = np.arctan2(ev, eu); o = np.argsort(ta); R = np.interp(t, ta[o], np.hypot(eu, ev)[o], period=2 * np.pi); r = np.hypot(U, V) / np.maximum(R, 1e-9); r = np.minimum(r, 1)
    z = (1 - r ** 2.8) ** .5; u = np.abs(U); q, s = field(kind, U, V, w, h); inn = 1 - ss(r, .80, 1.)
    z = z + 1.3 * LIP[kind] * np.exp(-((u - .62) / .26) ** 2 - ((V - .10) / .36) ** 2) * inn                     # 콧방울
    z = z + LIP[kind] * .55 * np.exp(-((q - 1.30) / .34) ** 2) * (1 - .7 * s) * inn                              # 구멍 둘레 도톰한 가장자리
    gw, gd, gt = GROOVE[kind]; g = np.exp(-(U / gw) ** 2) * ss(gt - V, 0, .35); z = z - gd * g * (1 - .5 * ss(r, .9, 1.))
    D, tail = HOLE[kind][1:]; dp = D * (1 - (1 - tail) * ss(s, .25, .95)); cut = 1 - ss(q, .10, 1.10); dp = np.minimum(dp, np.maximum(z - .34, 0) * .92); z = z - dp * cut      # 옆 꼬리는 얼굴 살 밑으로 내려가지 않게
    sh = 1 - (1 - ss(q, .42, 1.10)) * (1 - .25 * ss(s, .55, 1.)) * .97; sh = sh * (1 - .38 * g); return z, np.clip(sh, .02 if kind == 'dog' else .30, 1), r, q


def build(kind, w, h, d):
    from scipy.spatial import Delaunay
    from skimage import measure
    a = h / w; P = [np.zeros((1, 2))]; U_, S_ = 11, 60
    for i in range(1, U_ + 1):
        t = 2 * np.pi * (np.arange(S_) + .5 * (i % 2)) / S_ if i < U_ else 2 * np.pi * np.arange(S_) / S_; n = max(8, round(S_ * min(1, i / 5))); t = t if n == S_ else 2 * np.pi * np.arange(n) / n; e = np.stack(edge(kind, t), 1); P.append(e * (1 - (1 - i / U_) ** 1.35))
    P.append(np.array([(x * k, y) for y in np.linspace(-.90, GROOVE[kind][2], 13) for x in (-1, 0, 1) for k in (GROOVE[kind][0] * 1.1,)])); P = np.concatenate(P); q, _ = field(kind, P[:, 0], P[:, 1], w, h); P = P[q > 1.62]
    gx, gy = np.meshgrid(np.linspace(0, 1.02, 340), np.linspace(-1, 1, 400)); Q, _ = field(kind, gx, gy, w, h); R = height(kind, gx, gy, w, h)[2]; H = []
    for lv, n in ((.24, 12), (.46, 18), (.66, 24), (.84, 28), (1.00, 30), (1.20, 28), (1.46, 22)):
        c = max(measure.find_contours(Q, lv), key=len)[:, ::-1] * [1.02 / 339, 2 / 399] + [0, -1]; l = np.r_[0, np.cumsum(np.hypot(np.diff(c[:, 0]), np.diff(c[:, 1]) * a))]; x = np.linspace(0, l[-1], n + 1)[:-1]; H.append(np.stack([np.interp(x, l, c[:, 0]), np.interp(x, l, c[:, 1])], 1))
    H.append(np.array(HOLE[kind][0])[:, :2]); H = np.concatenate(H); rr = height(kind, H[:, 0], H[:, 1], w, h)[2]; H = H[(rr < .965) & (H[:, 0] > GROOVE[kind][0] * 1.6)]; P = np.concatenate([P, H, H * [-1, 1]])
    T = Delaunay(P * [1, a]).simplices; c = P[T]; ar = (c[:, 1, 0] - c[:, 0, 0]) * (c[:, 2, 1] - c[:, 0, 1]) - (c[:, 1, 1] - c[:, 0, 1]) * (c[:, 2, 0] - c[:, 0, 0]); T = np.where((ar < 0)[:, None], T[:, ::-1], T)[np.abs(ar) > 1e-5]
    z, sh, r, q = height(kind, P[:, 0], P[:, 1], w, h); e = 2e-3; f = lambda du, dv: height(kind, P[:, 0] + du, P[:, 1] + dv, w, h)[0]; X = np.stack([P[:, 0] * w, P[:, 1] * h, z * d], 1)
    if kind == 'dog': X[:, 2] -= .07 * d * ss(-P[:, 1], .3, 1.) * r
    N = EL._vnormals(X, T); G = np.stack([-(f(e, 0) - f(-e, 0)) * d / (2 * e * w), -(f(0, e) - f(0, -e)) * d / (2 * e * h), np.ones(len(X))], 1); G /= np.linalg.norm(G, axis=1, keepdims=True); k = ss(r, .75, .92)[:, None]; N = G * (1 - k) + N * k; N /= np.linalg.norm(N, axis=1, keepdims=True); return X, N, T, sh, (q < 1.7) & (np.abs(P[:, 0]) > .12), r


def put(m, kind, c, w, h, d, out, dy=0., V=None, fur=1.1):
    """V: 몸 점 (주면 구멍 바닥이 얼굴 살·털(fur mm) 밑으로 내려가지 않게 막음 — 안 막으면 털이 구멍으로 비침)"""
    X, N, T, s, cut, rr = build(kind, w, h, d); X = np.array(c, float) + (X + [0, dy, out - d]) * mm
    if V is not None:
        from scipy.spatial import cKDTree
        k = V[(np.abs(V - c) < [.022, .018, .018]).all(1)]; dd, i = cKDTree(k[:, :2]).query(X[:, :2], 14); wt = np.exp(-(dd / .0022) ** 2) + 1e-9; zf = (k[i, 2] * wt).sum(1) / wt.sum(1) + fur * mm
        z0 = X[:, 2].copy(); k_ = .0004; X[:, 2] = np.where(True, zf + np.logaddexp(0, (X[:, 2] - zf) / k_) * k_, X[:, 2]); N2 = EL._vnormals(X, T); w_ = ss(X[:, 2] - z0, 0, .0004)[:, None]; N = N * (1 - w_) + N2 * w_; N /= np.linalg.norm(N, axis=1, keepdims=True)
    # 둘레 치마: 테두리에서 뒤로 접어 넣어, 윤곽이 털과 만나 뜯기지 않고 코 자신의 둥근 선이 되게
    e = np.nonzero(rr > .999)[0]; e = e[np.argsort(np.arctan2(X[e, 1] - c[1], X[e, 0] - c[0]))]; k1 = np.array(c, float); R_ = [e]
    for q_, b_ in ((1.012, .9), (.985, 3.2)): Y = X[e].copy(); Y[:, :2] = k1[:2] + (Y[:, :2] - k1[:2]) * q_; Y[:, 2] -= b_ * mm; o = np.c_[X[e, :2] - k1[:2], np.zeros(len(e))]; o /= np.linalg.norm(o, axis=1, keepdims=True); R_.append(len(X) + np.arange(len(e))); X = np.concatenate([X, Y]); N = np.concatenate([N, o]); s = np.r_[s, np.full(len(e), .9)]
    N[e] = N[e] + .8 * np.c_[X[e, :2] - k1[:2], np.zeros(len(e))] / np.linalg.norm(X[e, :2] - k1[:2], axis=1, keepdims=True); N[e] /= np.linalg.norm(N[e], axis=1, keepdims=True); Q = []
    for a_, b_ in zip(R_[:-1], R_[1:]): a2, b2 = np.roll(a_, -1), np.roll(b_, -1); Q += [np.stack([a_, b_, b2], 1), np.stack([a_, b2, a2], 1)]
    T = np.concatenate([T] + Q)
    r = lambda a, k: [round(float(v), k) for v in np.asarray(a).ravel()]
    m['noseMesh'] = dict(p=r(X, 6), n=r(N, 3), t=[int(v) for v in np.ravel(T)], s=r(s, 3), holes=[])


DOG = [.085, .078, .076]      # 개 코 빛 (앱 DogSkin.noseBlack 과 같은 값): 검은 코 그대로, 구멍이 구분될 만큼만 밝음


def shade(q, col, spec=.16, shin=18.):
    """그림 도구용: 몸 파일 noseMesh → [(점, 법선, 삼각형, 삼각형마다 빛깔, 번들거림, 날카로움)]. 구멍 속은 번들거리지 않음"""
    P, N, T = (np.array(q[k]).reshape(-1, 3) for k in 'pnt'); s = np.array(q.get('s') or np.ones(len(P)))[T].mean(1); return [(P, N, T[k], np.asarray(col, float) * s[k][:, None], sp, shin) for k, sp in ((s > .93, spec), (s <= .93, .03)) if k.any()]
