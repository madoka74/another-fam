"""털결 잔무늬와 빛깔 그림 화소 자리 (star_face.py 와 같은 셈 — 다른 종 도구가 같이 씀)"""
import numpy as np


def grain(P, D, cell=.00030, n=11, step=.00042, seed=5):
    """털 결을 따라 늘인 잔무늬 (−1~1): 결 방향으로 3차원 잡음을 이어 평균 — 그림 이음매가 생기지 않음"""
    rng = np.random.default_rng(seed); tab = rng.random(1 << 20).astype(np.float32); out = np.zeros(len(P))
    def noise(Q):
        q = Q / cell; i = np.floor(q).astype(np.int64); f = q - i; f = f * f * (3 - 2 * f); r = np.zeros(len(Q))
        for a in (0, 1):
            for b in (0, 1):
                for c in (0, 1):
                    h = ((i[:, 0] + a) * 73856093 ^ (i[:, 1] + b) * 19349663 ^ (i[:, 2] + c) * 83492791) & 0xFFFFF
                    r += tab[h] * (f[:, 0] if a else 1 - f[:, 0]) * (f[:, 1] if b else 1 - f[:, 1]) * (f[:, 2] if c else 1 - f[:, 2])
        return r
    for k in range(-n, n + 1): out += noise(P + D * (k * step))
    out /= 2 * n + 1; out -= out.mean(); return np.clip(out / (2.2 * out.std()), -1, 1)


def raster(T, UV, use, size):
    """빛깔 그림의 화소마다: 어느 삼각형의 어디인지 (가장자리 밖 2화소까지)"""
    H = np.stack([UV[:, 0] * size - .5, (1 - UV[:, 1]) * size - .5], 1); row, colm, tri, bar, inside = [], [], [], [], []
    for t in use:
        p = H[T[t]]; lo = np.floor(p.min(0) - 2).astype(int); hi = np.ceil(p.max(0) + 2).astype(int); gx, gy = np.meshgrid(np.arange(max(0, lo[0]), min(size, hi[0] + 1)), np.arange(max(0, lo[1]), min(size, hi[1] + 1))); M = np.stack([p[1] - p[0], p[2] - p[0]], 1); dt = np.linalg.det(M)
        if abs(dt) < 1e-6 or not gx.size: continue
        s = np.linalg.solve(M, np.stack([gx.ravel() - p[0, 0], gy.ravel() - p[0, 1]])); B = np.stack([1 - s[0] - s[1], s[0], s[1]], 1); e = np.array([np.linalg.norm(p[2] - p[1]), np.linalg.norm(p[0] - p[2]), np.linalg.norm(p[1] - p[0])]) / abs(dt); out = (-B / e).max(1)      # 밖으로 나간 화소 수
        ok = out < 2.; row.append(gy.ravel()[ok]); colm.append(gx.ravel()[ok]); tri.append(np.full(ok.sum(), t)); bar.append(B[ok]); inside.append(out[ok])
    row, colm, tri, bar, inside = map(np.concatenate, (row, colm, tri, bar, inside)); o = np.argsort(-inside, kind='stable'); row, colm, tri, bar = row[o], colm[o], tri[o], bar[o]      # 안쪽 화소가 나중에 (이김)
    k = np.full((size, size), -1, np.int64); k[row, colm] = np.arange(len(row)); k = k[k >= 0]; row, colm, tri, bar = row[k], colm[k], tri[k], bar[k]
    return row, colm, tri, bar
