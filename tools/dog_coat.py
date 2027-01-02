"""말티즈·코카의 가는 털 (0.14.96): 타샤(persian_coat.py)와 같은 방식 — 겹마다 무늬 한 장, 바깥 겹은 투명 섞기 (몸 파일 furVol). dog_photo.py 가 부름.
무늬 그림은 cat_fur_v 를 같이 쓰고 빛 그림은 dog_fur_c (타샤 것과 따로). 빛깔: 말티즈는 흰 털, 코카는 지금의 세 빛(크림·황금·짙은 황금)을 여러 단계로 매끈하게 —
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


def rim_dist(V, m, s, out=0):
    """눈 구멍 가장자리에서 겉으로 잰 거리 (m, 안쪽은 음수): 눈 크기·꼴이 달라도 털이 같은 폭만큼 떨어져 나게"""
    sp = m['lids']['spec']; sp = dict(sp, es=np.array(sp['es']), eye=np.array(m['eye']), zshift=sp.get('zshift', 0.)); R = sp['R'] * sp['es'][0]; q = EL._to_eye(V, sp, s); rho = np.hypot(q[:, 0], q[:, 1]); a = EL.rim_r(sp['alm'], np.arctan2(q[:, 1], s * q[:, 0]))
    d = np.linalg.norm(V - np.array(m['eye']) * [s, 1, 1], axis=1); return np.where((rho < 1.6) & (q[:, 2] > -.3), np.hypot(np.maximum(rho - a, 0), np.maximum(np.abs(q[:, 2] - .55) - .6, 0)), np.maximum(d / R - .85, .6)) * R


BAND = dict(dog=(.0003, .0009, .0017), cocker=(.0003, .0010, .0020))      # 눈 둘레 짙은 띠 셋의 바깥 끝 (눈 가장자리에서 m)
FRINGE = dict(dog=.0100, cocker=.0118)      # 입선 위에서 아래턱 옆으로 덮여 내리는 볼 털 (m)
CHEEK = dict(dog=(.0150, .0052), cocker=(.0140, .0080))      # 입꼬리 뒤 볼 아래 털 · 아래턱 옆 털 길이 (m)
MUST = dict(to=.0160, sl=1.1, ov=.0125, amt=1.5)      # 깨몽 콧수염: 입선을 지나는 자리(가운데에서 m) · 가장 큰 기울기 · 입선 아래로 내려오는 길이 (형선 1/2 00:37 '코 옆쪽 털이 길게 내려와야지')
RIM = dict(dog=.45, cocker=.45)      # 입 둘레에서 1mm 멀어질 때 길어지는 털 (mm)


def maltese(V, N, V0, ear, jaw, m, FL):
    LK_ = 'dog'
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
    hl = .0060 + .0085 * ss(r, .010, .026) + .012 * ss(ax, .022, .040)
    crown = ss(y, eye[1] + .008, eye[1] + .026); hl = hl * (1 - crown) + .020 * crown
    cheek = ss(ax, .018, .032) * (1 - ss(y, eye[1] - .012, eye[1] + .004)) * (1 - ss(z, eye[2] - .002, eye[2] + .012)); hl = hl + .011 * cheek
    must = np.exp(-((ax - .013) / .008) ** 2 - ((y - nose[1] + .004) / .010) ** 2) * ss(z, eye[2] - .012, eye[2] + .004); hl = hl + .012 * must      # 콧수염: 코 양옆에서 옆·아래로 도톰하게
    beard = ss(nose[1] - .012 - y, 0, .010) * (1 - ss(ax, .022, .044)) * ss(z, .128, .150); hl = hl + .010 * beard
    f2 = unit(rad); f2 = f2 + np.stack([np.sign(x) * .5 * must, -np.maximum(.95 * cheek, .55 * np.maximum(beard, must)), -.35 * (1 - ss(z, .150, .185)) + .06 * beard], 1)
    f2 = f2 * (1 - crown[:, None]) + np.stack([np.sign(x) * .55 * ss(ax, .004, .026), np.full(n, .5), np.full(n, .05)], 1) * crown[:, None]      # 정수리: 위로 폭신하게 섬
    fr_ = ss(N[:, 2], .45, .8) * crown * ss(ax, -.01, .0); hl = hl * (1 - .08 * fr_); f2 = f2 * (1 - .8 * fr_[:, None]) + np.stack([np.sign(x) * .7 * ss(ax, .002, .016), np.full(n, .25), np.full(n, .15)], 1) * (.8 * fr_)[:, None]
    lo_ = np.exp(-(x / .012) ** 2) * ss(y, eye[1] - .002, eye[1] + .006) * (1 - ss(y, eye[1] + .020, eye[1] + .034)); hl = hl * (1 - .35 * lo_); f2 = f2 * (1 - lo_[:, None]) + np.stack([np.sign(x) * .7 * ss(ax, .002, .012), np.full(n, .35), np.full(n, -.55)], 1) * lo_[:, None]      # 눈 사이: 옆에서 뿔처럼 서지 않게 눕힘
    stop = np.exp(-(x / .013) ** 2) * ss(y, eye[1] - .010, eye[1]) * (1 - ss(y, eye[1] + .012, eye[1] + .026)); f2 = f2 + np.array([0, .30, -.3]) * stop[:, None]; hl = hl + .002 * stop; stand = crown
    br = np.exp(-(x / .013) ** 4) * ss(y, nose[1] + .004, nose[1] + .010) * (1 - ss(y, eye[1] - .014, eye[1] + .002)) * ss(z, eye[2] - .004, eye[2] + .008); hl = hl * (1 - br) + .0055 * br; f2 = f2 * (1 - br[:, None]) + np.stack([.5 * np.tanh(x / .008), np.full(n, -.1), np.full(n, -1.)], 1) * br[:, None]      # 콧등: 뒤로 누운 짧은 털
    L = L * (1 - head) + hl * head; lg = lg * (1 - head) + .15 * head; flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + (1.35 - .75 * stand) * head
    er = .0069 * .86
    dt = np.hypot(x, (y - nose[1] - .0105) * .8); L = np.where((head > .3) & (z > nose[2] - .05), np.minimum(L, .0026 + .75 * np.maximum(dt - .005, 0)), L)      # 콧등과 이마가 만나는 가운데: 짧게 (흰 세모로 삐죽 서던 털)
    for s in (1, -1):
        de = rim_dist(V, m, s) / er + (1.36 if LK_ == 'dog' else 1.28); de = np.where(np.sign(x) == s, de * (1 - .22 * ss((eye[0] - ax) / m['eyeR'], .2, 1.2) * (z > eye[2] - .004)), de); L = np.where(de < 4.8, np.minimum(L, .0010 + .030 * ss(de, 1.5, 4.8)), L); rd_ = rim_dist(V, m, s); w_i = (1 - ss(rd_, .013, .024)) * (np.sign(x) == s) * ss(eye[1] + .006 - y, 0, .008) * ss(eye[0] + .004 - ax, 0, .006) * (head > .5); L = L * (1 - w_i) + np.minimum(L, np.clip(FL * .6, .0009, .0024)) * w_i; flow = flow + np.stack([-.2 * np.sign(x), np.full(n, -.9), np.full(n, -.3)], 1) * w_i[:, None]      # 눈 안쪽 아래(콧등 옆) 털은 458 처럼 짧게: 정면에서 눈을 덮지 않게
    dn = np.linalg.norm((V - nose) * [1, 1.15, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0008 + .010 * ss(dn, .0085, .024) + .05 * ss(dn, .022, .05) + (dn > .05)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.6, 1.4, 1.], axis=1); L = np.where(dm < .016, np.minimum(L, np.maximum(np.minimum(FL, .0085) * .9, 0) + .016 * ss(dm, .008, .016)), L)
    side = ss(ax, .006, .012) * (y < nose[1] - .004) * ~jaw * (z > .140); L = np.where(FL < .0012, FL + .006 * ss(ax, .009, .013) * (y < nose[1] - .004) * (1 - side) + .003 * side, L); q = ~jaw & (head > .3) & (dm < .060) & (y < nose[1] - .002); q_ = q & (FL < .0012) & (ax > .004)
    if q_.any(): from scipy.spatial import cKDTree; d_ = cKDTree(V[q_]).query(V[q])[0]; L[q] = np.minimum(L[q], .0016 + .50 * d_); flow[q] += np.array([0, -.5, -.9]) * (side[q] * (1 - ss(d_, .004, .012)))[:, None]      # 윗입술 가장자리 털은 짧게 뒤로 누워 서서히 길어짐 (벌린 입에서 톱니처럼 뜯겨 보이지 않게)
    q = jaw & (head > .3) & (V[:, 2] > mo[2] - .045); q_ = q & (FL < .0025)
    if q_.any(): d_ = cKDTree(V[q_]).query(V[q])[0]; L[q] = np.minimum(L[q], .0008 + (.50 + .55 * ss(-N[q, 1], .1, .7)) * d_)      # 아래턱 가장자리 털도 서서히 길게 (입선을 들쭉날쭉 덮지 않게)
    th_ = ~jaw * np.exp(-((z - (mo[2] - .050)) / .020) ** 2) * (1 - ss(y, mo[1] - .012, mo[1] - .002)) * (1 - ss(ax, .020, .040)) * ss(y, .135, .155); L = L * (1 - .10 * th_)      # 턱과 목 사이 털을 짧게 눌러 턱이 목 털과 나뉘어 보이게
    bd_ = jaw * (head > .3) * ss(-N[:, 1], -.1, .5); flow = flow * (1 - .8 * bd_[:, None]) + np.array([0, -1., .12]) * (.8 * bd_)[:, None]; L = np.where(jaw & (head > .3), np.minimum(L, .0080), L)      # 턱수염: 아래로 도톰하게, 길이는 458 만큼 (더 길면 염소수염)
    # 귀: 도톰하게, 아래·바깥으로 부채처럼
    e = ear > 0; s = np.where(ear == 1, 1., -1.); t = ss(np.where(e, V[e, 1].max() - y if e.any() else 0, 0), 0, .045); L = np.where(e, .019 + .022 * t, L); lg = np.where(e, .5, lg)
    fr = ss(z - .134, .006, .022); fe = np.stack([s * (1.0 - .85 * t) * (1 - fr) - s * .35 * fr, np.full(n, -1.), .25 * np.sign(z - .134) * ss(np.abs(z - .134), 0, .02) - .05 + .75 * fr], 1)      # fr: 귀 앞 가장자리는 볼 쪽으로 덮음
    L = np.where(e, L - .006 * fr, L); flow = np.where(e[:, None], fe, flow); amt = np.where(e, 1.25, amt)
    return L, lg, flow, amt


def cocker(V, N, V0, ear, jaw, m, FL):
    LK_ = 'cocker'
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
    puf = ss(ax, .010, .022) * ss(z, eye[2] - .006, eye[2] + .010) * (1 - ss(y, nose[1] + .002, nose[1] + .012)) * ss(y, nose[1] - .030, nose[1] - .016); hl = hl + .0060 * puf      # 통통한 주둥이 (458 폭)
    f2 = unit(rad) + np.array([0, 0, -.35]); L = L * (1 - head) + hl * head; lg = lg * (1 - head) + .1 * head; flow = flow * (1 - head[:, None]) + f2 * head[:, None]; amt = amt * (1 - head) + 1.7 * head
    er = .0075 * .74
    for s in (1, -1): de = rim_dist(V, m, s) / er + (1.10 if LK_ == 'dog' else 1.28); de = np.where(np.sign(x) == s, de * (1 - .30 * ss((eye[0] - ax) / m['eyeR'], .2, 1.2) * (z > eye[2] - .004)), de); L = np.where(de < 7, np.minimum(L, .0009 + .045 * ss(de, 1.25, 7.)), L)
    dn = np.linalg.norm((V - nose) * [1, 1.15, 1], axis=1); L = np.where(head > .5, np.minimum(L, .0006 + .0085 * ss(dn, .0085, .020) + .05 * ss(dn, .03, .06) + (dn > .06)), L)
    mo = np.array(m['mouth']) + [0, 0, m['mouthS'][2]]; dm = np.linalg.norm((V - mo) * [.6, 1.4, 1.], axis=1); L = np.where((dm < .018) & (head > .3), np.minimum(L, np.minimum(FL, .0045) + .006 * ss(ax, .009, .014)), L); L = np.where(FL < .0012, FL + .004 * ss(ax, .0095, .0118) * (y < nose[1] - .004), L); L = np.where(jaw, np.minimum(L + .003 * ss(-N[:, 1], .1, .7), .0065 + .0035 * ss(-N[:, 1], .0, .6)), L); L = np.where(jaw & (FL < .0025), np.minimum(L, .0012), L); q = jaw & (head > .3); q_ = q & (FL < .0025)
    if q_.any(): from scipy.spatial import cKDTree; L[q] = np.minimum(L[q], .0008 + (.36 + 1.3 * ss(mo[1] - .0035 - y[q], 0, .0035)) * cKDTree(V[q_]).query(V[q])[0])      # 아래턱 가장자리 털은 안쪽으로 갈수록 서서히 길게 (벌린 입 둘레가 울퉁불퉁하지 않게)
    hd_ = jaw & (head > .3); bd_ = hd_ * ss(-N[:, 1], -.25, .45) * ss(mo[1] - .003 - y, 0, .006); L = np.where(hd_, L + .0060 * np.maximum(bd_, hd_ * ss(mo[1] - .0035 - y, 0, .004) * ss(z, mo[2] - .016, mo[2] - .006)) * (.75 + .5 * hashv(V)), L); L = np.where(hd_, np.minimum(L, .0088 - .0022 * ss(mo[2] - z, .010, .028)), L); flow = flow * (1 - .8 * bd_[:, None]) + np.array([0, -1., -.10]) * (.8 * bd_)[:, None]; amt = np.where(hd_, amt * (1 - bd_) + 1.25 * bd_, amt)      # 턱 밑 짧은 털: 아래로 결이 보이게, 겉이 매끈한 상자 같지 않게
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
    h = h * (1 - np.maximum(np.maximum(.95 * muz, .78 * blaze), .85 * lo)); a = a * (1 - hd) + h * hd; my = m['mouth'][1]; zc = m['mouth'][2] + m['mouthS'][2]; ax_ = np.abs(V[:, 0]); lk_ = np.cos(2 * np.pi * (z / .0062 + .7 * np.sin(y / .009 + 3 * ax_ / .02)) + 2.2 * np.sin(ax_ / .005)); a = np.where(jaw, .05 + (.13 + .10 * lk_) * ss(my - .003 - y, 0, .010), a); b_ = ~jaw * hd * ss(my + .002 - y, 0, .008) * (1 - ss(z, zc - .030, zc - .018)) * ss(z, zc - .070, zc - .050); a = a + .07 * lk_ * b_      # 입술선 아래 털: 다발마다 빛이 조금 다르게 (매끈한 턱받이처럼 보이지 않게)
    e = ear > 0
    if e.any(): yt = V[e, 1].max(); u, d = DP.curl(V, yt); a = np.where(e, .90 - .42 * ss(yt - y, .025, .072) + (.17 * np.cos(u * 2 * np.pi) + .13 * np.sin(d)) * ss(yt - y, .008, .03), a)
    return np.clip(a, 0, 1)


def coat(LK, m, rec, T, ear, V0):
    V, N = rec[:, :3], rec[:, 3:6]; bi, bw = np.rint(rec[:, 13:17]).astype(int), rec[:, 17:21]; jaw = (bw * (bi == RG.IDX['jaw'])).sum(1) > .5; FL = rec[:, 11].copy(); fv = FV[LK]
    Zc = np.repeat(np.arange(len(m['zones'])), m['zones']); b_ = {int(e[0]): (int(e[1]), e[2]) for e in m['zoneShade'] if len(e) > 3}; kz = sorted(b_, key=lambda k: -b_[k][1])      # 눈 둘레 띠: 눈 가장자리에서 잰 거리로 다시 나눔 — 삼각형마다 가장 가까운 점으로 재어 한 고리의 두 삼각형이 같은 띠에 (톱니가 안 보이게)
    rv_ = np.minimum(rim_dist(V, m, 1), rim_dist(V, m, -1)); dm_ = rv_[T].min(1); ez_ = np.minimum(*[np.linalg.norm(V[T].mean(1) - np.array(m['eye']) * [s_, 1, 1], axis=1) for s_ in (1, -1)]) < 1.7 * m['eyeR']
    if '--ring' in sys.argv: print(np.round(np.unique(np.round(rv_[np.unique(T[np.isin(Zc, kz)])] * 1e4))[:60] / 10, 1))
    lim_ = BAND[LK]; old_ = np.isin(Zc, kz); near_ = ez_ & (dm_ < lim_[2]) & (Zc != m['mouthZone']); am_ = sorted({a for _, a in b_.values()}, reverse=True); lv_ = np.select([dm_ < lim_[0], dm_ < lim_[1], dm_ < lim_[2]], [0, 1, 2], 3); bs_ = np.array([b_[z][0] if z in b_ else z for z in range(len(m['zones']))])[Zc]; to_ = {(b, am_.index(a)): z for z, (b, a) in b_.items()}
    for i_ in np.nonzero(old_ | near_)[0]: Zc[i_] = to_.get((int(bs_[i_]), int(lv_[i_])), bs_[i_])
    o_ = np.argsort(Zc, kind='stable'); T = T[o_]; m['zones'] = np.bincount(Zc, minlength=len(m['zones'])).tolist()
    L, lg, flow, amt = (maltese if LK == 'dog' else cocker)(V, N, V0, ear, jaw, m, FL)
    # 귀 밑에 깔린 머리·목 털은 짧게 (귀를 뚫고 나오지 않게)
    from scipy.spatial import cKDTree
    e_ = ear > 0; d_ = cKDTree(V[e_]).query(V)[0]; L = np.where(~e_ & (d_ < .022) & ~((LK == 'dog') & (V[:, 2] > m['eye'][2] - .034) & (V[:, 1] > m['mouth'][1] - .012)), np.minimum(L, .005 + .028 * ss(d_, .004, .018) + .06 * ss(d_, .014, .022)), L); se = np.where(ear == 1, 1., -1.); inw = ss(-se * N[:, 0], .05, .5) * e_; L = L * (1 - .82 * inw)
    if LK == 'dog':      # 귀 앞 가장자리 털: 옆에서 눈을 가리지 않게 짧게, 뒤·아래로
        zf_ = V[e_, 2].max(); fe_ = e_ * ss(V[:, 2], zf_ - .030, zf_ - .010) * ss(V[:, 1], m['eye'][1] - .034, m['eye'][1] - .018); L = L * (1 - fe_) + np.minimum(L, .0075) * fe_; flow = flow * (1 - fe_[:, None]) + np.stack([.15 * se, 0 * se - 1, 0 * se - .55], 1) * fe_[:, None]; amt = amt * (1 - fe_) + 1.5 * fe_
    if LK == 'cocker':      # 귀 뿌리: 짧은 털이 아래로 누워 머리털과 이어지게, 머리털은 귀 뿌리 위로 덮이게
        yt_ = V[e_, 1].max(); ro_ = e_ * (1 - ss(yt_ - V[:, 1], .004, .040)); L = L * (1 - ro_) + .0055 * ro_; flow = flow * (1 - ro_[:, None]) + np.stack([.25 * se, 0 * se - 1, 0 * se - .12], 1) * ro_[:, None]; amt = amt * (1 - ro_) + 1.9 * ro_
        ov_ = ~e_ * (1 - ss(d_, .010, .024)) * ss(V[:, 1], yt_ - .016, yt_ - .002) * (V[:, 2] > .10); L = L * (1 - ov_) + .0115 * ov_; flow = flow * (1 - ov_[:, None]) + np.stack([1. * np.sign(V[:, 0]), 0 * se - .8, 0 * se - .15], 1) * ov_[:, None]; amt = amt * (1 - ov_) + 1.7 * ov_
    # 입 둘레 선에서 잰 거리로 털 길이를 한 번 더 눌러 가장자리가 매끈하게 (윗입술·아래턱 모두)
    z_ = np.repeat(np.arange(len(m['zones'])), m['zones']); mo_ = np.array(m['mouth']); k_ = lambda X: np.round(X * 1e5).astype(int); pi = np.unique(T[z_ == m['mouthZone']]); ps = np.unique(T[z_ != m['mouthZone']]); pi = pi[np.abs(V[pi] - mo_).max(1) < .05]; st = set(map(tuple, k_(V[ps]))); rv = np.array([i for i, c in zip(pi, map(tuple, k_(V[pi]))) if c in st])
    d_ = cKDTree(V[rv]).query(V)[0]; up_ = ~jaw * ss(np.abs(V[:, 0]), .007, .012) * ss(-N[:, 1], -.3, .3)      # up_: 윗입술 옆 가장자리 (아래로 드리워 벌린 입을 들쭉날쭉 덮던 털)
    q = (d_ < .016) & ~e_ & (L > .0009); L = np.where(q, np.minimum(L, .0007 + RIM[LK] * (1 - (.55 if LK == 'cocker' else .30) * up_) * d_ + (1.4 + 1.2 * (LK == 'cocker') * jaw) * np.maximum(d_ - .005 + .0030 * (LK == 'cocker') * jaw * ss(mo_[1] - .002 - V[:, 1], 0, .002) - .002 * up_, 0)), L)
    L = L * (1 + .30 * (hashv(V) - .5) * ss(L, .010, .025)); flow = np.where(((LK == 'dog') & (np.abs(x_ := V[:, 0]) < .012) & (V[:, 1] > m['nose'][1] + .004) & (V[:, 1] < m['eye'][1] + .006) & (V[:, 2] > m['eye'][2] - .006))[:, None], np.stack([.45 * np.tanh(x_ / .008), 0 * x_ - .05, 0 * x_ - 1.], 1) * np.linalg.norm(flow, axis=1, keepdims=True), flow)      # 콧등 가운데: 결이 한가운데서 갑자기 갈라져 세모 조각으로 보이지 않게
    # 입술선 아래: 볼 털이 입꼬리 뒤에서 아래턱·턱 밑까지 이어져 내려오게, 아래턱 옆은 다발지게 도톰하게 (형선 1/1 22:27 '아래쪽이 털이 없어서 휑해 보이고 합죽이 같아')
    x_, y_, z_v = V.T; ax_ = np.abs(x_); CL, JL = CHEEK[LK]; zc, my = mo_[2], mo_[1]; hw_ = (bw * np.isin(bi, [RG.IDX[q] for q in ('head', 'jaw', 'neck')])).sum(1)
    lk_ = (1. if LK == 'dog' else .6) * np.cos(2 * np.pi * (z_v / .0062 + .7 * np.sin(y_ / .009 + 3 * ax_ / .02)) + 2.2 * np.sin(ax_ / .005))      # 다발
    ch_ = ~jaw * ~e_ * ss(hw_, .3, .8) * ss(z_v, zc - .066, zc - .044) * (1 - ss(z_v, zc - .022, zc - .010)) * (1 - ss(y_, my + .003, my + .016)) * ss(y_, my - .050, my - .030) * ss(ax_, .006, .014)
    lim_c = np.minimum(CL * (1 + .34 * lk_), .0025 + 1.1 * d_); L = np.where(ch_ > 0, L * (1 - ch_) + np.maximum(L, lim_c) * ch_, L); flow = flow * (1 - ch_[:, None]) + np.stack([.30 * np.sign(x_), 0 * x_ - 1, 0 * x_ - .12], 1) * ch_[:, None]; amt = amt * (1 - ch_) + .95 * ch_
    fr_ = ~jaw * ~e_ * ss(hw_, .3, .8) * ss(ax_, *((.0045, .0165) if LK == 'dog' else (.0075, .0125))) * ss(z_v, zc - .060, zc - .046) * (1 - ss(z_v, zc + m['mouthS'][2] - .015, zc + m['mouthS'][2] - .005)) * ss(y_, my - .004, my + .001) * (1 - ss(y_, my + .010, my + .022))      # 입선 위 볼 털: 선에서 끊기지 않고 아래턱 옆을 덮으며 내려옴
    fr_ = fr_ * (1 - ss(z_v, *((zc + .006, zc + .017) if LK == 'dog' else (zc - .014, zc - .002))))      # 앞쪽 입선은 458 처럼 입꼬리까지 드러나게
    L = L * (1 - fr_) + np.minimum((FRINGE[LK] if LK == 'cocker' else .0066 + .0028 * (1 - ss(z_v, zc - .005, zc + .003)) + .0015 * (1 - ss(z_v, zc - .030, zc - .018))) * (1 + (.42 if LK == 'dog' else .30) * lk_), .0006 + (2.6 if LK == 'cocker' else 2.6 + 1.6 * (1 - ss(z_v, zc - .003, zc + .005))) * np.maximum(d_ - .0012, 0)) * fr_; flow = flow * (1 - fr_[:, None]) + np.stack([.10 * np.sign(x_), 0 * x_ - 1, 0 * x_ - .30], 1) * fr_[:, None]; amt = amt * (1 - fr_) + 1.9 * fr_
    mu_ = np.zeros(len(V))
    if LK == 'dog':      # 콧수염: 윗입술 위 털이 가운데는 짧게 몇 올, 바깥으로 갈수록 길게 입선을 넘어 입꼬리와 아랫볼까지 (형선 1/1 23:49·23:50, 기준 사진)
        up = y_ - my; nz_ = np.array(m['nose']); dn_ = np.linalg.norm((V - nz_) * [1, 1, .7], axis=1); mu_ = ~jaw * ~e_ * ss(hw_, .3, .8) * ss(z_v, zc - .030, zc - .018) * ss(up, -.006, -.001) * (1 - ss(up, .013, .020)) * ss(ax_, .0020, .0050) * ss(rv_, .004, .010) * ss(dn_, .0105, .0145)
        sl = np.clip((MUST['to'] - ax_) / np.maximum(up, .0035), .10, MUST['sl']); xc = ax_ + sl * np.maximum(up, 0)      # 코 옆에서 난 털이 입꼬리 바깥을 지나게 벌어지는 기울기, 입선 높이를 지나는 자리
        ov = -.0010 + .0078 * np.exp(-((ax_ - .0140) / .0017) ** 2) * (.62 + .38 * np.cos(2 * np.pi * (x_ / .0017 + .6 * np.sin(y_ / .003)))); ov = np.maximum(ov, -.0010 + MUST['ov'] * ss(xc, MUST['to'] - .0050, MUST['to'] + .0030))
        Lm = np.clip((np.maximum(up, 0) + ov) * np.sqrt(1 + sl ** 2) * (1 + .17 * lk_), .0008, .0280); Lm = np.minimum(Lm, .0005 + 5. * np.maximum(d_ - .0006, 0))
        L = L * (1 - mu_) + Lm * mu_; flow = flow * (1 - mu_[:, None]) + np.stack([sl * np.sign(x_), 0 * x_ - 1, .10 - .42 * ss(zc + m['mouthS'][2] - .004 - z_v, 0, .016)], 1) * mu_[:, None]; amt = amt * (1 - mu_) + MUST['amt'] * mu_
        fr_ = np.maximum(fr_, mu_)
        lo_ = ~jaw * ~e_ * ss(hw_, .3, .8) * ss(z_v, .098, .118) * (1 - ss(y_, my - .002, my + .008)) * ss(y_, my - .054, my - .026); L = L * (1 - lo_) + np.minimum(L, .0125 * (1 + .22 * lk_)) * lo_; flow = flow * (1 - .6 * lo_[:, None]) + np.stack([.05 * np.sign(x_), 0 * x_ - 1, 0 * x_ - .15], 1) * (.6 * lo_)[:, None]      # 아랫볼과 목 위쪽: 수염처럼 길게 삐져나오지 않고 둥글게 끝나게
    js_ = jaw * ss(hw_, .3, .8) * ss(my - .0015 - y_, 0, .005) * ss(zc + .016 - z_v, 0, .010); sd_ = js_ * ss(ax_, .003, .009); lim_j = np.minimum(JL * (1 + .42 * lk_), .0008 + 1.3 * d_); L = np.where(js_ > 0, L * (1 - js_) + np.maximum(L * (1 + .30 * lk_), lim_j * (.75 + .25 * sd_)) * js_, L); L = np.where(js_ > 0, L * (1 - (.45 if LK == 'cocker' else .20) * js_ * ss(zc - .016 - z_v, 0, .016) * ss(my - .006 - y_, 0, .008)), L); flow = flow * (1 - .7 * sd_[:, None]) + np.stack([(.20 if LK == 'dog' else .55) * np.sign(x_), 0 * x_ - 1, 0 * x_ - .05], 1) * (.7 * sd_)[:, None]; amt = amt * (1 - sd_) + .80 * sd_
    if LK == 'dog':      # 턱 털 아래 끝: 일자로 잘린 토막이 아니라 다발마다 길이가 달라 들쭉날쭉 부드럽게
        bt_ = js_ * ss(-N[:, 1], -.15, .45); l2_ = .6 * np.cos(2 * np.pi * (z_v / .0092 + .5 * np.sin(x_ / .006)) + 1.7 * np.sin(x_ / .0042)) + .5 * (hashv(V) - .5); L = L * (1 - bt_) + (.0030 + .0034 * np.exp(-(x_ / .0085) ** 2)) * (1 + .45 * l2_) * bt_; flow = flow + np.stack([.25 * np.sin(z_v / .0031), 0 * x_, .30 * np.cos(z_v / .0044 + x_ / .004)], 1) * bt_[:, None]
    tan = flow - N * (flow * N).sum(1, keepdims=True); fl = np.linalg.norm(tan, axis=1) / np.linalg.norm(flow, axis=1); cb = unit(tan) * (amt * np.clip(fl * 1.3, 0, 1))[:, None]
    z = np.repeat(np.arange(len(m['zones'])), m['zones']); sh = {int(e[0]): e for e in m['zoneShade']}; lip = np.isin(z, [k for k, e in sh.items() if len(e) < 4]); k = np.zeros(len(V), bool); k[T[lip]] = True; k &= V[:, 2] > m['mouth'][2] - (.0135 if LK == 'cocker' else .022); L = np.where(k, np.minimum(L, np.minimum(FL, .0035)) * (1 - fr_ * (LK == 'cocker')) + L * fr_ * (LK == 'cocker'), L); L = np.where(k & (LK == 'dog'), np.minimum(L, .0012), L);      # 짙은 입술 띠에서 난 털은 짧게 (길면 입꼬리에서 검은 줄로 처져 보임)
    L = np.where(k & (LK == 'dog') & jaw & (np.abs(V[:, 0]) > .0140) & (V[:, 2] > m['mouth'][2] - .022), np.minimum(L, .0014), L); pk = np.zeros(len(V), bool); pk[T[z == m['mouthZone']]] = True; bh = ~pk & (np.abs(V[:, 1] - m['mouth'][1]) < .010) & (V[:, 2] < m['mouth'][2] - .0135) & (V[:, 2] > m['mouth'][2] - .034) & (np.abs(V[:, 0]) > .008); L = np.where(bh, np.maximum(L, .0045), L)
    pw = (1 - ss(V0[:, 1], .030, .055)) * ss(N[:, 1], .1, .7); N2 = N.copy(); N2[:, 1] *= 1 - .75 * pw; out_ = V - np.stack([np.sign(V[:, 0]) * .030, V[:, 1], np.where(V[:, 2] > 0, .078, -.108)], 1); N2 += .5 * pw[:, None] * unit(out_ * [1, 0, 1]); N2 = np.where(e_[:, None], np.stack([se * (np.abs(N[:, 0]) + .12 + .3 * inw), N[:, 1] * np.where(N[:, 1] < 0, .5, 1) + .08, N[:, 2]], 1), N2); tp = .75 * ss(V[e_, 1].max() - V[:, 1], .035, .065)[:, None] * e_[:, None] * (LK == 'cocker'); N2 = N2 * (1 - tp) + tp * unit(np.stack([se, 0 * se + .25, 0 * se + .25], 1)); dn = ~e_ & (N2[:, 1] < 0); N2[dn, 1] *= .55; ch = (LK == 'dog') * jaw * ss(V[:, 2], .105, .135) * (1 - ss(V[:, 1], m['mouth'][1] - .002, m['mouth'][1] + .006)) * (V[:, 1] > .13) * ~e_; N2[:, 1] *= 1 - .45 * ch * (N2[:, 1] < 0); N2[:, 2] += .15 * ch; tr = ~jaw * ~e_ * np.exp(-((V[:, 2] - m['mouth'][2] + .045) / .022) ** 2) * (1 - ss(V[:, 1], m['mouth'][1] - .010, m['mouth'][1])) * ss(V[:, 1], m['mouth'][1] - .075, m['mouth'][1] - .030) * (1 - ss(np.abs(V[:, 0]), .022, .045)); N2 = unit(N2); sn_ = (.65 * np.maximum(jaw * ss(hw_, .3, .8) * ss(ax_, .005, .012) * (1 - ss(my - y_, .006, .018)), ch_))[:, None]; N2 = N2 * (1 - sn_) + unit(np.stack([np.sign(x_), 0 * x_ + .05, 0 * x_ + .30], 1)) * sn_; N2[:, 1] -= (.55 if LK == 'dog' else .85) * tr; N2[:, 1] += (np.maximum(N2[:, 1], .10) - N2[:, 1]) * .9 * np.minimum(1.6 * mu_, 1) * (LK == 'dog')
    if LK == 'dog':      # 콧수염 다발의 결(다발마다 밝고 어두움)과 다발 안쪽 가장자리가 턱에 드리우는 옅은 그늘
        N2 = unit(N2); N2[:, 1] += .34 * mu_ * ss(up, -.002, .004) * np.cos(2 * np.pi * xc / .0058 + 1.3 * np.sin(up / .004)); N2[:, 1] -= .38 * jaw * np.exp(-((ax_ - .0165) / .0040) ** 2) * ss(my - .002 - y_, 0, .003) * (1 - ss(my - .012 - y_, 0, .008)) * ss(z_v, zc - .020, zc - .008)
    rec[:, 3:6] = unit(N2)      # tr: 턱 밑 그늘 (턱이 목 털에 묻혀 작아 보이지 않게). 발등 빛을 다리와 이어지게
    if LK == 'cocker':      # 입꼬리 곁 아래턱: 위를 보는 법선이 다문 입 틈에서 흰 점으로 빛나던 것
        q = jaw & ~pk & (d_ < .007) & (V[:, 2] < mo_[2] + .002) & (np.abs(V[:, 0]) > .008); N3 = rec[:, 3:6]; N3[q, 1] = np.minimum(N3[q, 1], -.05); N3[q] /= np.linalg.norm(N3[q], axis=1, keepdims=True); rec[:, 3:6] = N3
    for e_2 in m['zoneShade']:      # 눈 둘레 띠: 눈 쪽 가는 선만 짙고 바깥은 털로 번지게 (네모 조각이 보이던 것)
        if len(e_2) > 3: e_2[2] = ({.58: .58, .32: .36, .11: .13} if LK == 'dog' else {.58: .52, .32: .17, .11: .04}).get(round(e_2[2], 2), e_2[2])
    rec[:, 11], rec[:, 12], rec[:, 8:11] = L, lg, cb; 
    if LK == 'dog':      # 입 둘레에서 같은 자리인 점은 털 길이·결·법선도 같게 (겹마다 밀려나는 거리가 달라 벌린 입 테에 가는 흰 금이 벌어지던 것)
        i_ = np.nonzero((np.abs(V - mo_) < [.030, .020, .040]).all(1))[0]; g2 = np.unique(np.round(V[i_] * 2e5).astype(int), axis=0, return_inverse=True)[1].ravel(); n2 = np.bincount(g2); mL = np.full(len(n2), 9.); np.minimum.at(mL, g2, rec[i_, 11]); rec[i_, 11] = mL[g2]
        for c_ in (8, 9, 10, 3, 4, 5): rec[i_, c_] = (np.bincount(g2, rec[i_, c_]) / n2)[g2]
        rec[i_, 3:6] = unit(rec[i_, 3:6])
    rec[:, 6:8] *= m['uvTile'] / fv['tile']; m['uvTile'] = fv['tile']
    m['furVol'] = dict(PC.FV, blendFrom=12, root=fv['root'], tip=fv['tip'], rootP=fv['rootP'], rough=fv['rough'], spec=fv['spec'], silverAmt=[]); m['fur'] = 'dog_fur'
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
        for b in np.unique(g[s]): z2[s & (g == b)] = nxt; shade.append([nxt, int(b), {.46: .56, .27: .34, .1: .13}.get(round(amt_, 2), amt_) if LK == 'dog' and not lid else amt_] + ([1] if lid else [])); nxt += 1
    m['zoneShade'] = shade; m['mouthZone'] = nl; o = np.argsort(z2, kind='stable'); T = T[o]; m['zones'] = np.bincount(z2, minlength=nxt).tolist()
    if LK == 'dog':      # 콧등 가운데: 무늬 조각이 잘게 갈려 한 삼각형만 결이 가로로 누워 흰 세모로 보이던 곳 → 한 장으로 펴서 다시 깖
        P = rec[:, :3]; c = P[T].mean(1); nz = np.array(m['nose']); ey = np.array(m['eye']); zz = np.repeat(np.arange(len(m['zones'])), m['zones'])
        q = (np.abs(c[:, 0]) < .0125) & (c[:, 1] > nz[1] + .004) & (c[:, 1] < ey[1] + .010) & (c[:, 2] > ey[2] - .012) & (zz < nl); e = lambda A, a, b: np.linalg.norm(A[T[q][:, a]] - A[T[q][:, b]], axis=1)
        k = float(np.median(e(rec[:, 6:8], 0, 1) / np.maximum(e(P, 0, 1), 1e-9))); u, inv = np.unique(T[q], return_inverse=True); r = rec[u].copy(); d = np.array([0, .60, -.80]); r[:, 6] = r[:, 0] * k; r[:, 7] = -(r[:, :3] @ d) * k
        T[q] = len(rec) + inv.reshape(-1, 3); rec = np.concatenate([rec, r])
    li = m['lids']; p = np.array(li['p1']).reshape(-1, 3); li['q'] = np.c_[p, np.zeros(len(p))].ravel().tolist(); rec, T, m['zones'] = PC.align(rec, T, m); li['p1'] = np.array(li.pop('q')).reshape(-1, 4)[:, :3].ravel().tolist()
    return rec, T
