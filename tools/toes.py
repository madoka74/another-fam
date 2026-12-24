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
        s = ((q[:, 2] - zh) - (q[:, 1] - yh)) / np.sqrt(2)
        fr = ss(s, -.10 * L, .10 * L)
        slot = np.argmax((BI == j) & (BW > 0), 1); wj = BW[r, slot]; has = ((BI == j) & (BW > 0)).any(1) & (fr > .001)
        free = np.argmin(BW, 1)
        for v in np.nonzero(has)[0]:
            w = wj[v]; k = free[v]
            if k == slot[v]: continue
            lost = BW[v, k]                      # 빈 칸이 없으면 가장 작은 무게를 발에 합침
            BW[v, slot[v]] = (w + lost) * (1 - fr[v]); BI[v, k] = n0 + f; BW[v, k] = (w + lost) * fr[v]
        out.append(dict(n="toe" + nm[:2], k="toe", p=j, r=(REST[j] + np.array([0, yh, zh])).tolist(), g=5, sd=sd, heel=heel))
    return out, BI, BW


def bend(R, h):
    """발 뼈 돌림 R, 마디 높이 h(바닥에서 발가락 두께를 뺀 것) → 발가락을 되돌리는 각 (x 축, rad)"""
    t = float(np.arctan2(R[1, 2], R[1, 1]))
    d = np.degrees(t)
    return t * ss(d, 20, 45) * (1 - ss(d, 110, 150)) * (1 - ss(h, .010, .030))
