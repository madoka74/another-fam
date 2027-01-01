#!/usr/bin/env python3
"""고양이 셋의 다문 입 선을 똑같은 얕은 W 로 (0.14.92, 형선님 12/31 22:44 '입꼬리는 지금보다 살짝 덜 올라가게요, 이건 샴과 타샤까지 모든 고양이 동일하게').
재서 본 까닭: 가운데 봉우리에서 양쪽 처진 곳까지가 2.3~3.3mm 로 깊고, 입꼬리는 거기서 다시 3.1~3.5mm(얼굴 폭 5~6%) 올라감. 입꼬리는 주둥이 옆으로 돌아가 있어 앞에서는 가운데만 보여 '∧' (처진 입),
비스듬히·위에서는 치켜 올라간 웃는 입으로 보임. 깊이와 올라감을 함께 줄여야 어느 쪽에서도 같은 인상.
고침 (셋이 같은 값): 봉우리 ↔ 처진 곳 D mm, 입꼬리는 처진 곳에서 그 K 배 올라감 (1.3mm 쯤, 전 2.7~3.5 — 부드럽게 웃는 듯하지만 전보다 덜. .6mm 는 시무룩해 보였음).
윗입술이 이 W 를 따르고, 아랫입술은 0.14.77 처럼 윗입술 뒤에 물린 고른 선 그대로 (가운데도 처진 곳만큼 함께 올려 벌렸을 때 물결지지 않게). 점·삼각형·무게·빛깔 그대로, 자리와 법선만.
얼굴 꼴을 고친 다음 한 번. 쓰기: python3 tools/mouth_corner.py [모양 …]   (이미 고친 파일은 그대로) · --measure 는 재기만"""
import os, sys, json, struct, importlib
import numpy as np
from scipy.ndimage import gaussian_filter1d
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
import eyelids as EL
ss = EL.ss
D = 1.2                                      # 가운데 봉우리에서 양쪽 처진 곳까지 (mm)
UP = {'siamese': 1.0}                         # 0.15.0 (형선님 1/1 16:40 '입선 가운데 가장 높은 부분이 코에 더 가깝고, 입꼬리도 더 올라가는거'): 봉우리를 코 쪽으로 mm
DL = {'siamese': 2.6}                        # 봉우리 ↔ 처진 곳 mm — 사진 2mm 에 털에 덮이는 몫을 더함 (다른 고양이는 D)
PL = {'siamese': 1.0}
KL = {'siamese': .95}                       # 0.14.98 샴·벵갈(한 몸): 굵은 목 위에서 끝이 처져 보여 살짝 더
K = 1.1                                      # 입꼬리: 처진 곳 0 ~ 봉우리 높이 1. D 와 함께 정함 — D 만 줄이고 K 를 키우면 입꼬리가 전보다 높아짐
EXT = 3.                                     # 입꼬리 바깥 입술 선 끝도 이만큼(mm)은 입꼬리 높이로 (전엔 그 끝이 3mm 아래로 떨어져, 입꼬리를 올려도 앞에서 처져 보였음)
P = 1.3                                      # 오르는 꼴 (1 곧게 ~ 2 끝에서만): 입꼬리는 주둥이 옆으로 돌아가 앞에서 안 보이므로, 앞에서 보이는 데까지 이미 올라와 있어야 처져 보이지 않음
XL = {'cat': 4.4, 'siamese': 4.2, 'bengal': 3.3}       # 처진 곳 자리 (|x| mm)
XC = {'cat': 13., 'siamese': 10.5, 'bengal': 8.}       # 입꼬리 자리
# 0.14.101 타샤만: 입은 선이 아니라 둥근 볼살 둘과 턱 사이의 그늘 (persian_coat.lips 가 입체로 만듦) — 여기서는 볼살 아랫면이 그리는 둥근 w 의 자리만
OWN = {'cat': dict(D=5.4, K=.75, XL=8.5, XC=14.5, P=2.0, it=5, low=1, up=1.6)}


def lip_line(V, T, w, m, xs, S=8.):
    """앞에서 본 다문 입 선: |x| 마다 겉으로 보이는 아래턱 살의 윗 가장자리 (m). 앞에서 곧게 쏜 빛"""
    mo = np.array(m['mouth']); s = np.nonzero((np.linalg.norm(V[T].mean(1) - mo, axis=1) < .05))[0]; A, B, C = (V[T[s, i]] for i in range(3)); wt = w[T[s]].mean(1)
    ar = (B[:, 0] - A[:, 0]) * (C[:, 1] - A[:, 1]) - (C[:, 0] - A[:, 0]) * (B[:, 1] - A[:, 1]); f = ar > 1e-12; A, B, C, ar, wt = A[f], B[f], C[f], ar[f], wt[f]; ys = np.arange(mo[1] - .014, mo[1] + .010, .0001); out = []
    for x in xs:
        r = []
        for sg in (1, -1):
            X = sg * x; k = (np.minimum(np.minimum(A[:, 0], B[:, 0]), C[:, 0]) <= X) & (np.maximum(np.maximum(A[:, 0], B[:, 0]), C[:, 0]) >= X); a, b, c, d = A[k], B[k], C[k], ar[k]; Y = ys[:, None]
            w0 = ((b[:, 0] - X) * (c[:, 1] - Y) - (c[:, 0] - X) * (b[:, 1] - Y)) / d; w1 = ((c[:, 0] - X) * (a[:, 1] - Y) - (a[:, 0] - X) * (c[:, 1] - Y)) / d; w2 = 1 - w0 - w1
            z = np.where((w0 >= 0) & (w1 >= 0) & (w2 >= 0), w0 * a[:, 2] + w1 * b[:, 2] + w2 * c[:, 2], -9.); j = z.argmax(1); jaw = (z.max(1) > -1) & (wt[k][j] > .5)
            if jaw.any(): r.append(ys[jaw].max())
        out.append(np.mean(r) if r else np.nan)
    return np.array(out)


def fix(look, src=None, dst=None, measure=False):
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('mouthCorner') and not measure: print(look, '이미 고침'); return
    famload.setenv(look); import dogrig; importlib.reload(dogrig); J = dogrig.IDX['jaw']; nv, nt = m['nv'], m['nt']
    rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int); V, N = rec[:, :3].astype(float), rec[:, 3:6].astype(float)
    bi = np.rint(rec[:, 13:17]).astype(int); w = (rec[:, 17:21] * (bi == J)).sum(1).astype(float); hw = (rec[:, 17:21] * np.isin(bi, [J, dogrig.IDX['head'], dogrig.IDX['neck']])).sum(1)
    o = OWN.get(look, {}); D, K, P = o.get('D', globals()['D']), o.get('K', globals()['K']), o.get('P', globals()['P']); xc, xl = o.get('XC', XC[look]) * 1e-3, o.get('XL', XL[look]) * 1e-3; xs = np.arange(0, xc + EXT * 1e-3 + .0001, .0005)

    def meas(V):
        L = lip_line(V, T, w, m, xs); ok = ~np.isnan(L); L = np.interp(xs, xs[ok], L[ok]); y0 = L[:3].mean(); lo = L[(xs > .5 * xl) & (xs < 1.5 * xl)].min(); hc = L[np.abs(xs - xc) < .0011].mean(); return L, y0, lo, hc
    L, y0, lo, hc = meas(V); say = lambda y0, lo, hc: '봉우리에서 처진 곳 -%.1f · 입꼬리 %+.1fmm (처진 곳에서 +%.1f)' % ((y0 - lo) * 1e3, (hc - y0) * 1e3, (hc - lo) * 1e3); print(look, say(y0, lo, hc))
    if measure: return
    X = V.copy(); ax = np.abs(V[:, 0]); y0 += UP.get(look, 0.) * 1e-3; D_, P_ = DL.get(look, D), PL.get(look, P)
    for it in range(o.get('it', 3)):                                          # 재고 옮기기를 되풀이 (그물이 성겨 한 번에 꼭 맞지 않음)
        L, y0_, lo, hc = meas(X); g = np.r_[L[::-1], L[1:]]; g = gaussian_filter1d(g, 1.6, mode='nearest')[len(L) - 1:]
        tgt = y0 + o.get('up', 0) * 1e-3 + np.where(xs < xl, -D_ * (1 - ((xs - xl) / xl) ** 2), -D_ + D_ * KL.get(look, K) * (np.clip(np.minimum(xs, xc) - xl, 0, None) / (xc - xl)) ** P_) * 1e-3; dl = np.clip(tgt - g, -.0025, .0025)
        k = (w > .3) & (np.abs(ax - xc) < .002) & (np.abs(X[:, 1] - hc) < .003); zc = float(X[k, 2].max()) if k.any() else m['mouth'][2] - .006
        up = np.interp(ax, xs, dl); dn = up if o.get('low') else np.where(ax < xl, np.interp(xl, xs, dl), up) if it == 0 else up * ss(ax, .3 * xl, xl)      # 아랫입술: 가운데도 처진 곳만큼
        e = X[:, 1] - np.interp(ax, xs, g); fade = np.where(e > 0, 1 - ss(e, .0015, .010), 1 - ss(-e, .0015, .011)); d = (up + (dn - up) * ss(w, .3, .7)) * fade * ss(V[:, 2], zc - .016, zc - .003) * ss(hw, .3, .8); X[:, 1] += d
    d = X[:, 1] - V[:, 1]; n0, n1 = EL._vnormals(V, T), EL._vnormals(X, T); mv = np.linalg.norm(n1 - n0, axis=1) > 1e-6; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True); rec[:, :3] = X; rec[:, 3:6] = N
    m['mouthCorner'] = 1; js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + b[nv * 84:])
    print('   →', say(*meas(X)[1:]), '· 옮긴 점', int((np.abs(d) > 1e-6).sum()), '가장 크게 %.1fmm' % (np.abs(d).max() * 1e3))


if __name__ == '__main__':
    a = [x for x in sys.argv[1:] if x[0] != '-']
    for lk in a or list(XC): fix(lk, measure='--measure' in sys.argv)
