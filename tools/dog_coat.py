"""말티즈·코카의 가는 털 (0.14.96): 타샤(persian_coat.py)와 같은 방식 — 겹마다 무늬 한 장, 바깥 겹은 투명 섞기 (몸 파일 furVol). dog_photo.py 가 부름.
무늬 그림은 cat_fur_v·cat_fur_c 를 같이 씀(새 그림 없음). 빛깔: 말티즈는 흰 털, 코카는 지금의 세 빛(크림·황금·짙은 황금)을 여러 단계로 매끈하게 —
앱 FurVol.color 의 'earZones' (구역마다 섞는 몫) 로 하므로 앱 코드는 바뀌지 않음."""
import numpy as np
import eyelids as EL, persian_coat as PC, dogrig as RG, sys
DP = sys.modules.get('dog_photo') or sys.modules['__main__']
ss = EL.ss
unit = lambda a: a / np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
LEVD = [0., .25, .5, .75, 1.]
LEV = [0., .10, .20, .30, .40, .50, .60, .70, .80, .90, 1.]      # 한 단계 차이가 눈에 안 띄게 (전 .16~.18 은 삼각형 조각이 보임)
FV = {'dog': dict(root=[.875, .845, .81], tip=[1., .99, .972], rootP=.5, pink=[.975, .925, .845], rough=.62, spec=.10, tile=.05),
      'cocker': dict(root=[.86, .725, .52], tip=[.965, .855, .665], rootP=.6, rough=.60, spec=.10, tile=.040, pink=[.81, .525, .265])}


def hashv(V):
    q = np.round(V / 1e-6).astype(np.int64); return ((q[:, 0] * 73856093) ^ (q[:, 1] * 19349663) ^ (q[:, 2] * 83492791)) % 9973 / 9973.


def common(V, N, V0, m):
    x0, y0, z0 = V0.T; leg = (1 - ss(y0, .078, .116)) * ss(np.abs(x0), .010, .016); paw = 1 - ss(y0, .016, .036)
    return x0, y0, z0, leg, paw


def maltese(V, N, V0, ear, jaw, m, FL):
    n = len(V); x0, y0, z0, leg, paw = common(V, N, V0, m); eye, nose = np.array(m['eye']), np.array(m['nose']); x, y, z = V.T; ax = np.abs(x)
    L = np.full(n, .034); lg = np.full(n, .25); flow = np.tile([0, -1., -.55], (n, 1)); amt = np.full(n, 1.45)
    top = ss(N[:, 1], .45, .9); flow = flow * (1 - top[:, None]) + np.stack([np.sign(x) * .35, np.full(n, -.4), np.full(n, -1.)], 1) * top[:, None]; L = L * (1 - .35 * top)
    belly = ss(-N[:, 1], .3, .9) * (y0 < .135); amt = amt * (1 - .55 * belly); L = L * (1 - .25 * belly)
    ruff = ss(z0, .04, .065) * (1 - ss(z0, .128, .142)) * ss(y0, .100, .125) * (1 - ss(y0, .205, .225)); L = L * (1 - ruff) + .026 * ruff; lg = lg * (1 - ruff) + .5 * ruff
    flow = flow * (1 - ruff[:, None]) + np.stack([np.sign(x) * .2, np.full(n, -1.), np.full(n, -.05)], 1) * ruff[:, None]
    L = L * (1 - leg) + (.036 - .006 * ss(y0, .06, .11)) * leg; hk = leg * (z0 < -.05) * ss(-N[:, 2], -.2, .5) * (1 - ss(y0, .050, .085)); L = L * (1 - .55 * hk); flow = flow * (1 - leg[:, None]) + np.stack([np.zeros(n), np.full(n, -1.), -.10 + .75 * hk], 1) * leg[:, None]; amt = amt * (1 - leg) + (1.25 + .5 * hk) * leg
    L = L * (1 - paw) + (.008 + .026 * ss(V[:, 1], .010, .030) * (1 - .45 * (z0 < -.05))) * paw; flow = flow * (1 - paw[:, None]) + np.array([0, -.9, .35]) * paw[:, None]
    # 꼬리: 등 위로 넘겨 양옆·뒤로 풍성하게 흘러내림
    tail = ss(-z0, .138, .150) * ss(y0, .182, .196) ; tail = np.maximum(tail, ss(y0, .228, .24) * (z0 < -.05)); tl = ss(y0, .19, .25); L = L * (1 - tail) + (.038 + .016 * tl) * tail; lg = lg * (1 - tail) + .7 * tail
    flow = flow * (1 - tail[:, None]) + np.stack([np.sign(x) * .35 + 14 * x, np.full(n, -.55), np.full(n, -.35)], 1) * tail[:, None]; amt = amt * (1 - tail) + 1.25 * tail
    # 머리: 코에서 바깥으로
    head = ss(z0, .100, .122) * ss(y0, .182, .200); rad = V - (nose + [0, .002, -.022]); rad[:, 2] *= .7; r = np.hypot(x, (y - nose[1]) * 1.0)
    hl = .0060 + .0085 * ss(r, .010, .026) + .004 * ss(ax, .022, .036)
    crown = ss(y, eye[1] + .008, eye[1] + .026); hl = hl * (1 - crown) + .017 * crown
    cheek = ss(ax, .018, .032) * (1 - ss(y, eye[1] - .012, eye[1] + .004)) * (1 - ss(z, eye[2] - .002, eye[2] + .012)); hl = hl + .014 * cheek
    must = np.exp(-((ax - .013) / .008) ** 2 - ((y - nose[1] + .004) / .010) ** 2) * ss(z, eye[2] - .012, eye[2] + .004); hl = hl + .009 * must      # 콧수염: 코 양옆에서 옆·아래로 도톰하게
    beard = ss(nose[1] - .012 - y, 0, .010) * (1 - ss(ax, .022, .044)) * ss(z, .128, .150); hl = hl + .007 * beard
    f2 = unit(rad); f2 = f2 + np.stack([np.sign(x) * .5 * must, -.55 * np.maximum(cheek, np.maximum(beard, must)), -.35 * (1 - ss(z, .150, .185))], 1)
    f2 = f2 * (1 - crown[:, None]) + np.stack([np.sign(x) * .55 * ss(ax, .004, .026), np.full(n, .5), np.full(n, .05)], 1) * crown[:, None]      # 정수리: 위로 폭신하게 섬
    fr_ = ss(N[:, 2], .45, .8) * crown * ss(ax, -.01, .0); hl = hl * (1 - .40 * fr_); f2 = f2 * (1 - .8 * fr_[:, None]) + np.stack([np.sign(x) * .7 * ss(ax, .002, .016), np.full(n, .25), np.full(n, .15)], 1) * (.8 * fr_)[:, None]
    stop = np.exp(-(x / .013) ** 2) * ss(y, eye[1] - .010, eye[1]) * (1 - ss(y, eye[1] + .012, eye[1] + .026)); f2 = f2 + np.array([0, .8, .1]) * stop[:, None]; hl = hl + .007 * stop; stand = crown
    br = np.exp(-(x / .013) ** 4) * ss(y, nose[1] + .004, nose[1] + .010) * (1 - ss(y, eye[1] - .014, eye[1] + .002)) * ss(z, eye[2] - .004, eye[2] + .008); hl = hl * (1 - br) + .0055 * br; f2 = f2 * (1 - br[:, None]) + np.stack([np.sign(x) * .5, np.full(n, -.1), np.full(n, -1.)], 1) * br[:, None]      # 콧등: 뒤로 누운 짧은 털
    L = L * (1 - head) + hl * head; lg = lg * (1 - head) + .15 * head; flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + (1.35 - .75 * stand) * head
    er = m['eyeR'] * .86
    for s in (1, -1):
        de = np.linalg.norm(V - eye * [s, 1, 1], axis=1) / er; de = np.where(np.sign(x) == s, de * (1 - .30 * ss((eye[0] - ax) / er, .2, 1.4) * (z > eye[2] - .004)), de); L = np.where(de < 4.8, np.minimum(L, .0010 + .030 * ss(de, 1.5, 4.8)), L); 
    dn = np.linalg.norm((V - nose) * [1, 1.15, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0008 + .010 * ss(dn, .0085, .024) + .05 * ss(dn, .022, .05) + (dn > .05)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.6, 1.4, 1.], axis=1); L = np.where(dm < .016, np.minimum(L, np.maximum(np.minimum(FL, .0085) * .9, 0) + .016 * ss(dm, .008, .016)), L)
    L = np.where(FL < .0012, FL + .006 * ss(ax, .009, .013) * (y < nose[1] - .004), L)
    # 귀: 도톰하게, 아래·바깥으로 부채처럼
    e = ear > 0; s = np.where(ear == 1, 1., -1.); t = ss(np.where(e, V[e, 1].max() - y if e.any() else 0, 0), 0, .045); L = np.where(e, .018 + .003 * t, L); lg = np.where(e, .5, lg)
    fr = ss(z - .134, .006, .022); fe = np.stack([s * (1.0 - .85 * t) * (1 - fr) - s * .35 * fr, np.full(n, -1.), .25 * np.sign(z - .134) * ss(np.abs(z - .134), 0, .02) - .05 + .75 * fr], 1)      # fr: 귀 앞 가장자리는 볼 쪽으로 덮음
    L = np.where(e, L - .006 * fr, L); flow = np.where(e[:, None], fe, flow); amt = np.where(e, 1.25, amt)
    return L, lg, flow, amt


def cocker(V, N, V0, ear, jaw, m, FL):
    n = len(V); x0, y0, z0, leg, paw = common(V, N, V0, m); eye, nose = np.array(m['eye']), np.array(m['nose']); x, y, z = V.T; ax = np.abs(x)
    # 등·옆: 짧고 매끈하게 뒤로 누운 털 (사진)
    L = np.full(n, .012); lg = np.full(n, .10); flow = np.tile([0, -.55, -1.], (n, 1)); amt = np.full(n, 1.7)
    top = ss(N[:, 1], .5, .9); flow = flow * (1 - top[:, None]) + np.array([0, -.05, -1.]) * top[:, None]
    # 배·가슴 장식털
    under = ss(.142 - y0, 0, .022) * (1 - leg) * (z0 > -.10); L = L + .085 * under; lg = np.maximum(lg, .8 * under); amt = amt * (1 - under) + .9 * under; flow = flow * (1 - under[:, None]) + np.array([0, -1., -.35]) * under[:, None]
    chest = ss(z0, .070, .092) * (1 - ss(z0, .125, .14)) * ss(y0, .098, .12) * (1 - ss(y0, .165, .195)) * ss(N[:, 2], -.1, .5); L = L * (1 - chest) + .080 * chest; lg = np.maximum(lg, .7 * chest); flow = flow * (1 - chest[:, None]) + np.array([0, -1., .05]) * chest[:, None]
    neck = ss(z0, .085, .105) * (1 - chest) * ss(y0, .16, .19); L = L * (1 - neck) + .013 * neck
    # 다리: 앞은 짧고 뒤·옆은 장식털
    bk = ss(-N[:, 2], -.45, .5); hind = leg * (z0 < -.05); ll = .015 + .070 * bk * ss(y0, .010, .055); ll = np.where(hind > .2, .020 + .072 * np.maximum(bk, .35 * ss(np.abs(N[:, 0]), .3, .8)) * ss(y0, .008, .05), ll)
    hk = leg * (z0 < -.05) * ss(-N[:, 2], -.2, .5) * (1 - ss(y0, .060, .115)); ll = ll * (1 - .66 * hk - .14 * hk * (1 - ss(y0, .045, .070)))
    L = L * (1 - leg) + ll * leg; lg = lg * (1 - leg) + (.2 + .6 * bk) * leg; flow = flow * (1 - leg[:, None]) + np.stack([np.zeros(n), np.full(n, -1.), -.18 + .75 * hk], 1) * leg[:, None]; amt = amt * (1 - leg) + (1.2 + .5 * hk) * leg
    but = ss(-z0, .105, .13) * ss(-N[:, 2], .1, .6) * (y0 < .165) * (1 - leg); L = L * (1 - but) + .075 * but; lg = np.maximum(lg, .7 * but); flow = flow * (1 - but[:, None]) + np.array([0, -1., -.2]) * but[:, None]
    L = np.maximum(L, .024 * leg * np.exp(-((y0 - .046) / .016) ** 2)); L = L * (1 - paw) + (.008 + .024 * ss(V[:, 1], .010, .030)) * paw; flow = flow * (1 - paw[:, None]) + np.array([0, -.95, .25]) * paw[:, None]
    # 꼬리: 위는 짧고 아래로 장식털
    zt = V0[:, 2]; tail = ss(-zt, .138, .150) * (y0 > .15); dn_ = ss(-N[:, 1], -.3, .6); L = L * (1 - tail) + (.016 + .075 * dn_) * tail; lg = lg * (1 - tail) + (.2 + .6 * dn_) * tail
    flow = flow * (1 - tail[:, None]) + (np.array([0, -.15, -1.]) * (1 - dn_[:, None]) + np.array([0, -.9, -.75]) * dn_[:, None]) * tail[:, None]
    # 머리: 매끈하고 짧게
    head = ss(z0, .104, .124) * ss(y0, .182, .202); rad = V - (nose + [0, .004, -.030]); rad[:, 2] *= .8; r = np.hypot(x, y - nose[1])
    hl = .0036 + .0034 * ss(r, .014, .034); crown = ss(y, eye[1] + .012, eye[1] + .028); hl = hl * (1 - crown) + .010 * crown; back = 1 - ss(z, eye[2] - .045, eye[2] - .018); hl = hl + .004 * back
    f2 = unit(rad) + np.array([0, 0, -.35]); L = L * (1 - head) + hl * head; lg = lg * (1 - head) + .1 * head; flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + 1.7 * head
    er = m['eyeR'] * .74
    for s in (1, -1): de = np.linalg.norm(V - eye * [s, 1, 1], axis=1) / er; de = np.where(np.sign(x) == s, de * (1 - .30 * ss((eye[0] - ax) / er, .2, 1.4) * (z > eye[2] - .004)), de); L = np.where(de < 7, np.minimum(L, .0009 + .045 * ss(de, 1.25, 7.)), L)
    dn = np.linalg.norm((V - nose) * [1, 1.15, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0006 + .006 * ss(dn, .009, .028) + .05 * ss(dn, .03, .06) + (dn > .06)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.6, 1.4, 1.], axis=1); L = np.where((dm < .018) & (head > .3), np.minimum(L, np.minimum(FL, .0045) + .006 * ss(ax, .009, .014)), L); L = np.where(FL < .0012, FL + .004 * ss(ax, .0095, .0118) * (y < nose[1] - .004), L); L = np.where(jaw, np.minimum(L, .0065), L); L = np.where(jaw & (FL < .0025), np.minimum(L, .0012), L)
    # 귀: 붙는 곳은 매끈, 아래로 길고 물결지게
    e = ear > 0; s = np.where(ear == 1, 1., -1.); yt = V[e, 1].max(); t = ss(yt - y, .006, .060); L = np.where(e, .012 + .034 * t, L); lg = np.where(e, .2 + .5 * t, lg)
    u, d = DP.curl(V, yt); w = np.sin(d); fr = ss(z - .134, .004, .020)      # fr: 귀 앞 가장자리 — 볼 쪽으로 덮음
    fe = np.stack([s * (.10 + .16 * np.cos(d) * t) - s * .30 * fr, np.full(n, -1.), .95 * w * t + .10 + .55 * fr], 1); flow = np.where(e[:, None], fe, flow); amt = np.where(e, 1.25, amt); L = np.where(e, L * (1 + .14 * np.cos(u * 2 * np.pi) * t) + .008 * fr * (1 - t), L)
    return L, lg, flow, amt


def level(LK, V, N, V0, ear, jaw, m, hind):
    """코카 빛 (0 크림 ~ 1 짙은 황금) — 지금 구역(cocker_build.zone)과 같은 자리·같은 빛, 경계만 매끈하게"""
    x0, y0, z0 = V0.T; up = np.clip(N[:, 1], -1, 1); eye, nose = np.array(m['eye']), np.array(m['nose']); y, z = V[:, 1], V[:, 2]
    a = .42 + .56 * ss(y0 + .03 * up, .168, .212) * (1 - ss(z0, .10, .12)); a = a * (1 - .70 * ss(.150 - y0, 0, .04) * ss(-N[:, 1], -.1, .7))
    leg = 1 - ss(y0, .06, .12); a = a * (1 - .30 * leg); th = ss(hind, .15, .6) * ss(y0, .030, .095); a = np.maximum(a, .66 * th)      # 넓적다리도 황금빛으로: 웅크리거나 기면 다리가 등 쪽으로 올라와 크림빛이 오려 붙인 듯 보였음
    chest = ss(z0, .06, .09) * (1 - ss(y0, .15, .19)) * ss(N[:, 2], 0, .7); a = a * (1 - .6 * chest)
    hd = ss(z0, .104, .124) * ss(y0, .182, .202); h = .46 + .46 * ss(y, eye[1] - .004, eye[1] + .026) + .30 * np.exp(-((np.abs(V[:, 0]) - eye[0]) / .009) ** 2 - ((y - eye[1] - .012) / .008) ** 2)
    muz = ss(z, eye[2] - .004, eye[2] + .014) * (1 - ss(y, eye[1] - .010, eye[1] - .001)); blaze = np.exp(-(V[:, 0] / .0095) ** 2) * ss(z, eye[2] - .040, eye[2] - .004); lo = 1 - ss(y, nose[1] - .024, nose[1] - .004)
    h = h * (1 - np.maximum(np.maximum(.95 * muz, .78 * blaze), .85 * lo)); a = a * (1 - hd) + h * hd; a = np.where(jaw, .05, a)
    e = ear > 0
    if e.any(): yt = V[e, 1].max(); u, d = DP.curl(V, yt); a = np.where(e, .90 - .42 * ss(yt - y, .025, .072) + (.17 * np.cos(u * 2 * np.pi) + .13 * np.sin(d)) * ss(yt - y, .008, .03), a)
    return np.clip(a, 0, 1)


def coat(LK, m, rec, T, ear, V0):
    V, N = rec[:, :3], rec[:, 3:6]; bi, bw = np.rint(rec[:, 13:17]).astype(int), rec[:, 17:21]; jaw = (bw * (bi == RG.IDX['jaw'])).sum(1) > .5; FL = rec[:, 11].copy(); fv = FV[LK]
    L, lg, flow, amt = (maltese if LK == 'dog' else cocker)(V, N, V0, ear, jaw, m, FL)
    # 귀 밑에 깔린 머리·목 털은 짧게 (귀를 뚫고 나오지 않게)
    from scipy.spatial import cKDTree
    e_ = ear > 0; d_ = cKDTree(V[e_]).query(V)[0]; L = np.where(~e_ & (d_ < .022) & ~((LK == 'dog') & (V[:, 2] > m['eye'][2] - .034) & (V[:, 1] > m['mouth'][1] - .012)), np.minimum(L, .005 + .028 * ss(d_, .004, .018) + .06 * ss(d_, .014, .022)), L); se = np.where(ear == 1, 1., -1.); inw = ss(-se * N[:, 0], .05, .5) * e_; L = L * (1 - .82 * inw)
    L = L * (1 + .30 * (hashv(V) - .5) * ss(L, .010, .025)); tan = flow - N * (flow * N).sum(1, keepdims=True); fl = np.linalg.norm(tan, axis=1) / np.linalg.norm(flow, axis=1); cb = unit(tan) * (amt * np.clip(fl * 1.3, 0, 1))[:, None]
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); sh = {int(e[0]): e for e in m['zoneShade']}; lip = np.isin(z, [k for k, e in sh.items() if len(e) < 4]); k = np.zeros(len(V), bool); k[T[lip]] = True; k &= V[:, 2] > m['mouth'][2] - .0135; L = np.where(k, np.minimum(L, np.minimum(FL, .0035)), L); pk = np.zeros(len(V), bool); pk[T[z == m['mouthZone']]] = True; bh = ~pk & (np.abs(V[:, 1] - m['mouth'][1]) < .010) & (V[:, 2] < m['mouth'][2] - .0135) & (V[:, 2] > m['mouth'][2] - .034) & (np.abs(V[:, 0]) > .008); L = np.where(bh, np.maximum(L, .0045), L)
    pw = (1 - ss(V0[:, 1], .030, .055)) * ss(N[:, 1], .1, .7); N2 = N.copy(); N2[:, 1] *= 1 - .75 * pw; out_ = V - np.stack([np.sign(V[:, 0]) * .030, V[:, 1], np.where(V[:, 2] > 0, .078, -.108)], 1); N2 += .5 * pw[:, None] * unit(out_ * [1, 0, 1]); N2 = np.where(e_[:, None], np.stack([se * (np.abs(N[:, 0]) + .12 + .3 * inw), N[:, 1] * np.where(N[:, 1] < 0, .5, 1) + .08, N[:, 2]], 1), N2); tp = .75 * ss(V[e_, 1].max() - V[:, 1], .035, .065)[:, None] * e_[:, None] * (LK == 'cocker'); N2 = N2 * (1 - tp) + tp * unit(np.stack([se, 0 * se + .25, 0 * se + .25], 1)); dn = ~e_ & (N2[:, 1] < 0); N2[dn, 1] *= .55; ch = (LK == 'dog') * ss(V[:, 2], .105, .135) * (1 - ss(V[:, 1], m['mouth'][1] - .002, m['mouth'][1] + .006)) * (V[:, 1] > .13) * ~e_; N2[:, 1] *= 1 - .8 * ch * (N2[:, 1] < 0); N2[:, 2] += .5 * ch; rec[:, 3:6] = unit(N2)      # 발등 빛을 다리와 이어지게
    rec[:, 11], rec[:, 12], rec[:, 8:11] = L, lg, cb; rec[:, 6:8] *= m['uvTile'] / fv['tile']; m['uvTile'] = fv['tile']
    m['furVol'] = dict(PC.FV, blendFrom=12, root=fv['root'], tip=fv['tip'], rootP=fv['rootP'], rough=fv['rough'], spec=fv['spec'], silverAmt=[]); m['fur'] = 'cat_fur'
    for q in ('earPink', 'earAmt', 'earFade'): m['furVol'].pop(q, None)
    # 구역: 빛 단계 + 입 안 + 입술·눈꺼풀 띠
    if LK == 'dog':
        x0, y0, z0 = V0.T; e = ear > 0; a = .16 + .36 * ss(y0 + .02 * N[:, 1], .12, .22) * (1 - ss(z0, .06, .12)); a = np.where(e, .30 + .35 * ss(V[e, 1].max() - V[:, 1], .01, .05), a); a = np.maximum(a, .22 * ss(V[:, 1], m['eye'][1] + .01, m['eye'][1] + .035) * (z0 > .1)); a = np.maximum(a, .42 * ss(-z0, .14, .16)); a = a[T].mean(1)
        rnd = np.random.default_rng(3).random(len(T)); f = np.interp(a, LEVD, np.arange(5)); lv = np.clip(np.floor(f + rnd), 0, 4).astype(int); near = np.zeros(len(T), int); nl = 5
        m['furVol'].update(earZones=[1, 2, 3, 4], earAmt=LEVD[1:], earPink=fv['pink'], earFade=[2., 3.])
    elif LK == 'cocker':
        a = level(LK, V, N, V0, ear, jaw, m, (bw * np.isin(bi, [RG.IDX[q] for q in ('HL0', 'HR0', 'HL1', 'HR1')])).sum(1))[T].mean(1); rnd = np.random.default_rng(3).random(len(T)); f = np.interp(a, LEV, np.arange(len(LEV))); lv = np.clip(np.floor(f + rnd), 0, len(LEV) - 1).astype(int); near = np.clip(np.round(f), 0, len(LEV) - 1).astype(int); nl = len(LEV)
        m['furVol'].update(earZones=list(range(1, nl)), earAmt=LEV[1:], earPink=fv['pink'], earFade=[2., 3.])
    else: lv = near = np.zeros(len(T), int); nl = 1
    jt = jaw[T].all(1); lv = np.where(jt, near if LK == 'cocker' else lv, lv)
    lim = .0095 if LK == 'dog' else .0115; cz = m['mouth'][2] - (.0165 if LK == 'dog' else .0135); far = (np.abs(V[T].mean(1)[:, 0]) > lim) | (V[T].mean(1)[:, 2] < cz) | (jt & (LK == 'cocker'))
    z2 = lv.copy(); z2[z == m['mouthZone']] = nl; nxt = nl + 1; shade = []
    for amt_, lid in sorted({(e[2], len(e) > 3) for e in sh.values()}, key=lambda q: (q[1], -q[0])):
        s = np.isin(z, [k for k, e in sh.items() if e[2] == amt_ and (len(e) > 3) == lid]); g = np.minimum(near // 3 * 3, 6)
        for b in np.unique(g[s]): z2[s & (g == b)] = nxt; shade.append([nxt, int(b), amt_] + ([1] if lid else [])); nxt += 1
    m['zoneShade'] = shade; m['mouthZone'] = nl; o = np.argsort(z2, kind='stable'); T = T[o]; m['zones'] = np.bincount(z2, minlength=nxt).tolist()
    li = m['lids']; p = np.array(li['p1']).reshape(-1, 3); li['q'] = np.c_[p, np.zeros(len(p))].ravel().tolist(); rec, T, m['zones'] = PC.align(rec, T, m); li['p1'] = np.array(li.pop('q')).reshape(-1, 4)[:, :3].ravel().tolist()
    return rec, T
