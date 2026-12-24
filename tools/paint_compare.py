#!/usr/bin/env python3
"""빛깔 그림 칠하기 전후 견줌 (0.14.47): 앞 방식(셰이더 그래프 — 털 가닥 무늬 uv0 되풀이 × 몸 그림 uv1)과 지금 방식(DogSkin.FurPaint 가 구운 두 장, uv1 하나)을
같은 몸·같은 빛으로 나란히 그림. 쓰기: paint_compare.py 나가는곳  → <종>.png (위 = 앞, 아래 = 지금 · 왼쪽부터 다 큼, 중간 나이, 새끼, 가까이)"""
import json, math, os, struct, sys
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import softrender as SR

MD = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
N, HS, CS = 18, 4096, 2048
LUM0 = {'siamese_fur': .93, 'bengal_fur': .92}
lin = lambda c: np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)
enc = lambda c: np.where(c <= .0031308, c * 12.92, 1.055 * np.maximum(c, 1e-9) ** (1 / 2.4) - .055)


def strands(h, rep, size):
    n = math.ceil(rep); W = h.shape[1] * n
    big = np.tile(h, (n, n))
    big = np.stack([h[(W - 1 - y) % h.shape[0]] for y in range(W)])
    big = np.tile(big, (1, n)) if big.shape[1] != W else big
    s = size / (rep * h.shape[1])
    im = Image.fromarray(big)
    # 그림 왼쪽 아래가 원점 (CGContext 와 같음)
    box = (0, W - size / s, size / s, W)
    return np.asarray(im.resize((size, size), Image.LANCZOS, box=box))


def run(name, out):
    b = open(os.path.join(MD, name + '.bin'), 'rb').read(); k = struct.unpack('<I', b[4:8])[0]
    m = json.loads(b[8:8 + k]); B = b[8 + k:]; nv, nt = m['nv'], m['nt']
    V = np.frombuffer(B[:nv * 84], '<f4').reshape(nv, 21).astype(float); T = np.frombuffer(B[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(np.int64)
    U1 = np.frombuffer(B[nv * 84 + nt * 12:nv * 84 + nt * 12 + nv * 8], '<f4').reshape(nv, 2).astype(float)
    P, Nn, U0, C, fur = V[:, :3], V[:, 3:6], V[:, 6:8], V[:, 8:11], V[:, 11]
    rep = U0[:, 0].sum() / U1[:, 0].sum()
    h = np.asarray(Image.open(os.path.join(MD, m['fur'] + '_h.png')).convert('RGB'))[..., 0]
    l0 = LUM0[m['fur']]; sl = lambda x: 1 - (1 - x / 255.) * (1 - l0)
    pa = np.asarray(Image.open(os.path.join(MD, m['paint'] + '.png')).convert('RGB')) / 255.
    py = np.asarray(Image.open(os.path.join(MD, m['paint'] + '_young.png')).convert('RGB')) / 255.
    rk = m.get('rootK', .85); z = m['zones']; mz = m.get('mouthZone', -1)
    H4 = strands(h, rep, HS); H2 = strands(h, rep, CS)
    L = np.array([1, 2, 1.5]) / np.linalg.norm([1, 2, 1.5]); amb = dif = .62
    ones = np.ones((1, 1, 3))
    cols = [(0, 'full'), (.5, 'full'), (1, 'full'), (0, 'near'), (1, 'near')]
    w, ht, ss = 420, 420, 2
    rows = []
    head = P[P[:, 2] > np.quantile(P[:, 2], .9)].mean(0)
    for new in (0, 1):
        cells = []
        for dk, view in cols:
            atl = enc(lin(pa) * (1 - dk) + lin(py) * dk)
            if new:
                a8 = Image.fromarray((np.clip(atl, 0, 1) * 255 + .5).astype(np.uint8)).resize((CS, CS), Image.BICUBIC)
                atl = np.floor(np.asarray(a8) * sl(H2)[..., None]) / 255.
                th_t, tc, uv = H4 / 255., ones, U1
            else:
                th_t, tc, uv = h / 255., np.repeat(sl(h)[..., None], 3, 2), U0 * [1, -1]
            if tc.shape[:2] != th_t.shape: tc = np.broadcast_to(tc, th_t.shape + (3,)).copy()
            tgt = np.array([0, .15, .0]) if view == 'full' else head; d = .95 if view == 'full' else .28
            az, el = math.radians(52 if view == 'full' else 25), math.radians(10)
            cam = tgt + d * np.array([math.sin(az) * math.cos(el), math.sin(el), math.cos(az) * math.cos(el)])
            fw = (tgt - cam) / d; rt = np.cross(fw, [0, 1, 0]); rt /= np.linalg.norm(rt); up = np.cross(rt, fw)
            W, H = w * ss, ht * ss; f = .5 * H / math.tan(math.radians(28) / 2)
            zb = np.full((H, W), np.inf); cb = np.zeros((H, W, 3)); cb[:] = (.54, .56, .59)
            for kk in range(N):
                t = kk / (N - 1)
                dr = Nn + C * (.35 + .5 * t); dr /= np.linalg.norm(dr, axis=1, keepdims=True) + 1e-9
                p = P + dr * (fur * t)[:, None] + np.array([0, -1, 0]) * (fur * .2 * t * t)[:, None]
                q = p - cam; pr = np.stack([W / 2 + f * (q @ rt) / (q @ fw), H / 2 - f * (q @ up) / (q @ fw), q @ fw], -1)
                alb = np.ones((nt, 3))
                if 0 <= mz < len(z): o = sum(z[:mz]); alb[o:o + z[mz]] = [-.8, -.5, -.52]
                SR._raster(pr, Nn, uv, T, alb, th_t, tc, 0. if kk == 0 else min(.95, .08 + .84 * t * t), zb, cb, W, H, True, L, amb, dif, U1, atl, True, rk + (1 - rk) * t)
            cells.append(np.asarray(Image.fromarray((np.clip(cb, 0, 1) * 255).astype(np.uint8)).resize((w, ht), Image.LANCZOS)))
        rows.append(np.concatenate(cells, 1))
    d = np.abs(rows[0].astype(int) - rows[1].astype(int))
    print(f'{name}: 되풀이 {rep:.2f} · 화소 차 평균 {d.mean():.2f}/255, 빛깔 평균 차 {np.abs(rows[0].reshape(-1, 3).mean(0) - rows[1].reshape(-1, 3).mean(0)).round(2)}')
    Image.fromarray(np.concatenate(rows, 0)).save(os.path.join(out, f'{name}.png'))


for n in ('siamese', 'bengal'): run(n, sys.argv[1])
