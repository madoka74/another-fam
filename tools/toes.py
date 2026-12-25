"""발가락 마디 (0.14.49, 형선님 12/25 400 '샴 앉거나 엎드린 자세인데 앞뒤 발이 다 이상해') — 앱 DogRig.swift `Toes` 와 같은 셈.
발(손목·비절 아래)이 뼈 하나로 통째라, 엎드리거나 앉아 발등을 바닥에 눕히면 발가락이 위로 젖혀져 섰음(동그란 덩어리). 실제 개·고양이는 발등이 누워도
발가락은 발바닥을 바닥에 대고 앞을 봄. → 몸 파일은 그대로 두고, 읽을 때 발마다 덧뼈 하나(k 'toe')를 발 살 모양에서 만들어 발가락 살 무게를 나눠 줌.
발가락은 발등이 누운 만큼(20° 부터) 되돌려 바닥과 평평하게 — 바닥 가까이 있을 때만. 서기·걷기는 그대로. 종마다 적은 값 없음."""
import numpy as np

FEET = ("FL2", "FR2", "HL2", "HR2")
SOLE = .30          # 발가락 마디 높이 / 발 높이


def ss(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


CHAINS = (("FL", 0), ("FR", 0), ("HL", 1), ("HR", 1))


def hinges(V, BI, BW, REST, IDX, PAW_FRONT, PAW_HIND, n0):
    """0.14.49 굽힌 다리가 납작해지던 것: 몸 파일의 다리 무게가 관절에서 멀리까지 번져(아래팔 한가운데 살의 33%가 위팔·발을 따라감)
    팔꿈치·손목을 접으면 살이 두 뼈 사이로 끌려가 굵기가 절반이 됨 → 다리 무게를 살 굵기만큼만 번지게 다시 나누고, 관절마다 반만 도는 덧뼈를 둠.
    (덧뼈 목록, 새 뼈 번호, 새 무게) — 다리에 실린 무게의 합과 몸통 무게는 그대로. 종마다 적은 값 없음"""
    nj = max(int(BI.max()) + 1, n0) + 8
    W = np.zeros((len(V), nj)); r = np.arange(len(V))
    for k in range(4): np.add.at(W, (r, BI[:, k]), BW[:, k])
    dom = BI[r, np.argmax(BW, 1)]; out = []
    for c, (leg, hind) in enumerate(CHAINS):
        j = [IDX[leg + str(i)] for i in range(3)]; P = [REST[a] for a in j] + [REST[j[2]] + (PAW_HIND if hind else PAW_FRONT)]
        ax = [(P[i + 1] - P[i]) / np.linalg.norm(P[i + 1] - P[i]) for i in range(3)]
        near = np.full(len(V), 9.)                       # 다리 뼈선까지 거리 (어깨·엉덩이 위는 뺌)
        for i in range(3):
            q = V - P[i]; t = np.clip(q @ ax[i], 0, np.linalg.norm(P[i + 1] - P[i])); near = np.minimum(near, np.linalg.norm(q - np.outer(t, ax[i]), axis=1))
        x = []; rad = []
        for h in (1, 2):                                 # 팔꿈치·손목 (무릎·비절): 두 뼈 가운데 방향으로 잰 자리 / 살 굵기
            n = ax[h - 1] + ax[h]; n = n / np.linalg.norm(n); d = (V - P[h]) @ n
            b = float(np.median(near[np.isin(dom, (j[h - 1], j[h])) & (np.abs(d) < .15 * np.linalg.norm(P[h] - P[h - 1]))]))
            x.append(d / b); rad.append(b)
        s = W[:, j].sum(1)
        lim = np.where(x[0] < 0, 2.6 * rad[0], np.where(x[1] < 0, rad[0] + .8 * rad[1], 3. * rad[1]))
        k = (1 - ss(near / lim, .8, 1.)) * (s > 0)      # 다리 뼈선에서 먼 살(가슴·배)은 전 무게 그대로
        a = ss(x[0], -1, 0); b = ss(x[0], 0, 1); e = ss(x[1], -1, 0); f = ss(x[1], 0, 1)
        new = ((1 - a), a * (1 - b), a * b * (1 - e), a * b * e * (1 - f), a * b * e * f)
        old = W[:, j].copy()
        for i, w in zip((0, 1, 2), (new[0], new[2], new[4])): W[:, j[i]] = old[:, i] * (1 - k) + s * k * w
        for h, w in ((0, new[1]), (1, new[3])):
            W[:, n0 + 2 * c + h] = s * k * w
            out.append(dict(n=leg + ("e" if h == 0 else "w"), k="mid", a=j[h], b=j[h + 1], t=.5, r=tuple(map(float, P[h + 1])), g=5))
    o = np.argsort(-W, axis=1)[:, :4]; w = np.take_along_axis(W, o, 1)
    return out, o.astype(BI.dtype), w / np.maximum(w.sum(1, keepdims=True), 1e-9)


def split(V, BI, BW, REST, IDX, PAW_FRONT, PAW_HIND, n0):
    """(덧뼈 목록, 새 뼈 번호, 새 무게) — n0: 첫 발가락 뼈 번호"""
    BI, BW = BI.copy(), BW.copy()
    r = np.arange(len(V)); dom = BI[r, np.argmax(BW, 1)]
    out = []
    for f, nm in enumerate(FEET):
        j = IDX[nm]; q = V - REST[j]; L = -(PAW_FRONT if nm[0] == "F" else PAW_HIND)[1]
        own = dom == j
        sd = SOLE * L
        shank = own & (q[:, 1] > -.7 * L) & (q[:, 1] < -.4 * L)
        zh = float(q[shank, 2].mean())
        # 손목·비절 자리 굵기: 바로 위 뼈(아래팔·정강이) 아래쪽 1/4 살의 뼈선까지 거리 가운데값 — 발등을 눕혔을 때 바닥에서 뼈까지 높이
        up = j - 1; A = REST[up]; ax = REST[j] - A; La = np.linalg.norm(ax); ax = ax / La
        qq = V[dom == up] - A; t = qq @ ax; near = (t > .7 * La) & (t < La)
        heel = 1.05 * float(np.median(np.linalg.norm(qq[near] - np.outer(t[near], ax), axis=1)))
        yh = -L + sd
        # 마디 자리 발바닥 쪽 살 두께 (눕힌 발등에서 바닥에 닿는 쪽) — 큰 쪽 10% 는 뺌
        bk = np.sort(zh - q[own & (np.abs(q[:, 1] - yh) < .25 * L), 2]); lay = max(sd, float(bk[int(.9 * (len(bk) - 1))]))
        s = ((q[:, 2] - zh) - (q[:, 1] - yh)) / np.sqrt(2)
        fr = ss(s, -.10 * L, .10 * L)
        slot = np.argmax((BI == j) & (BW > 0), 1); wj = BW[r, slot]; has = ((BI == j) & (BW > 0)).any(1) & (fr > .001)
        free = np.argmin(BW, 1)
        for v in np.nonzero(has)[0]:
            w = wj[v]; k = free[v]
            if k == slot[v]: continue
            lost = BW[v, k]                      # 빈 칸이 없으면 가장 작은 무게를 발에 합침
            BW[v, slot[v]] = (w + lost) * (1 - fr[v]); BI[v, k] = n0 + f; BW[v, k] = (w + lost) * fr[v]
        out.append(dict(n="toe" + nm[:2], k="toe", p=j, r=(REST[j] + np.array([0, yh, zh])).tolist(), g=5, sd=sd, heel=heel, lay=lay))
    return out, BI, BW


def bend(R, h):
    """발 뼈 돌림 R, 마디 높이 h(바닥에서 발가락 두께를 뺀 것) → 발가락을 되돌리는 각 (x 축, rad)"""
    t = float(np.arctan2(R[1, 2], R[1, 1]))
    d = np.degrees(t)
    return t * ss(d, 20, 45) * (1 - ss(d, 110, 150)) * (1 - ss(h, .010, .030))
