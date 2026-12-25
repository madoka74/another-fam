#!/usr/bin/env python3
"""입 안 살 구역 바로잡기 (0.14.49, 형선님 12/25 400 '타샤 입 벌릴 때 좌우로 흰 공백이 보이네') — 몸 파일(.bin)을 읽어 고쳐 씀.
전엔 입 안 살(mouthZone — 털 없는 분홍)을 '세 점이 모두 다문 몸 속 0.9mm 안'인 삼각형으로만 골라(dog_build.mouth_tris), 입꼬리 안쪽 벽처럼 한 점이라도
겉에 걸친 삼각형이 털빛(페르시안은 흰색)으로 남아 벌리면 흰 조각으로 보였음.
→ 실제로 보이는지로 고름: 다물면 앞·옆 어느 쪽에서도 거의 안 보이고 벌리면(0.35·0.7 rad) 보이는 삼각형 = 입 안 살. 그런 삼각형에만 속한 점은 털도 없앰.
종마다 적은 값 없음. 쓰기: python3 tools/mouth_inside.py [모양 …] (몸 만들기 도구를 다시 돌린 뒤 한 번 — 이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
import numba
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload


@numba.njit(parallel=True, cache=True)
def _vis(a, e1, e2, n, idx, D, pts, reach):
    out = np.zeros(len(idx))
    for w in numba.prange(len(idx)):
        i = idx[w]; c = 0
        for p in range(len(pts)):
            o = a[i] + e1[i] * pts[p, 0] + e2[i] * pts[p, 1] + n[i] * 2e-4
            for k in range(len(D)):
                d0, d1, d2 = D[k, 0], D[k, 1], D[k, 2]
                if n[i, 0] * d0 + n[i, 1] * d1 + n[i, 2] * d2 <= .05: continue
                hit = False
                for t in range(len(a)):
                    hx = d1 * e2[t, 2] - d2 * e2[t, 1]; hy = d2 * e2[t, 0] - d0 * e2[t, 2]; hz = d0 * e2[t, 1] - d1 * e2[t, 0]
                    det = e1[t, 0] * hx + e1[t, 1] * hy + e1[t, 2] * hz
                    if abs(det) < 1e-14: continue
                    s0 = o[0] - a[t, 0]; s1 = o[1] - a[t, 1]; s2 = o[2] - a[t, 2]
                    u = (s0 * hx + s1 * hy + s2 * hz) / det
                    if u < 0 or u > 1: continue
                    qx = s1 * e1[t, 2] - s2 * e1[t, 1]; qy = s2 * e1[t, 0] - s0 * e1[t, 2]; qz = s0 * e1[t, 1] - s1 * e1[t, 0]
                    v = (d0 * qx + d1 * qy + d2 * qz) / det
                    if v < 0 or u + v > 1: continue
                    r = (e2[t, 0] * qx + e2[t, 1] * qy + e2[t, 2] * qz) / det
                    if 1e-5 < r < reach: hit = True; break
                if not hit: c += 1
        out[w] = c / (len(pts) * len(D))
    return out


def visible(P, T, idx, D, reach=.05):
    """삼각형 idx 마다 보이는 정도: 앞면을 보는 방향 가운데 다른 삼각형에 안 가리는 것 (방향 수로 나눔)"""
    a = P[T[:, 0]].copy(); e1 = P[T[:, 1]] - a; e2 = P[T[:, 2]] - a
    n = np.cross(e1, e2); n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-15
    return _vis(a, e1, e2, n, idx, D, np.array([(1 / 3, 1 / 3), (.15, .15), (.7, .15), (.15, .7)]), reach)


def fix(look, write=True):
    famload.setenv(look)
    import importlib, dogrig, pose_audit as PA
    importlib.reload(dogrig); rig = dogrig
    path = os.path.join(famload.MODEL, look + '.bin')
    raw = open(path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); body = bytearray(raw[8 + jl:])
    M = famload.model(look); V, T, TZ = M['V'], M['T'], M['TZ']; mz = m['mouthZone']
    mp, ms = np.array(m['mouth']), np.array(m['mouthS']); I = rig.IDX
    ce = V[T].mean(1)
    near = (np.abs(ce[:, 0]) < .035) & (ce[:, 2] > mp[2] - ms[2] - .014) & (np.abs(ce[:, 1] - mp[1]) < .030)
    cand = (np.abs(ce[:, 0]) < .025) & (ce[:, 2] > mp[2] - ms[2] - .008) & (ce[:, 1] - mp[1] < .008) & (ce[:, 1] - mp[1] > -.018)
    sub = np.nonzero(near)[0]; Ts = T[sub]; ci = np.nonzero(cand[sub])[0]
    D = np.array([[np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)] for a in np.radians([-75, -50, -25, 0, 25, 50, 75]) for e in np.radians([-35, -10, 15, 40])])
    def pose(th):
        q = np.tile(rig.QI, (rig.NJ, 1)); q[I['jaw']] = rig.rx(th)
        return PA.skin(rig, M, q, np.zeros(3), None)[0]
    vis = {th: visible(pose(th), Ts, ci, D) for th in (0., .35, .7)}
    op = np.maximum(vis[.35], vis[.7])
    tri = sub[ci]
    ins = (vis[0.] < .10) & (vis[0.] < .35 * op) & (op > .02) & (TZ[tri] != mz)
    # 입보다 옆으로 3mm 넘게(입이 작은 고양이는 가운데에서 1.3cm 넘게) 벗어난 것은 그대로 (주둥이가 넓은 코카의 볼 접힘 — 분홍으로 칠하면 입 밖에 떨어진 살점처럼 보임)
    ax = np.abs(ce[:, 0]); ins &= ax[tri] < max(.013, np.percentile(ax[TZ == mz], 95) + .003)
    new = tri[ins]
    print(look, '입 안 살', int((TZ == mz).sum()), '→ +', len(new))
    if not len(new) or not write: return new
    TZ2 = TZ.copy(); TZ2[new] = mz
    o = np.argsort(TZ2, kind='stable'); T2 = T[o]
    zones = np.bincount(TZ2, minlength=len(m['zones'])).tolist()
    nv, nt = m['nv'], m['nt']
    inside = np.zeros(nv, bool); inside[T[TZ2 == mz].ravel()] = True
    outer = np.zeros(nv, bool); outer[T[TZ2 != mz].ravel()] = True
    rec = np.frombuffer(bytes(body[:nv * 84]), '<f4').reshape(nv, 21).copy()
    rec[inside & ~outer, 11] = 0
    body[:nv * 84] = rec.tobytes(); body[nv * 84:nv * 84 + nt * 12] = T2.astype('<u4').tobytes()
    m['zones'] = zones; m['mouthInside'] = 1
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + bytes(body))
    return new


if __name__ == '__main__':
    for lk in (sys.argv[1:] or famload.LOOKS): fix(lk)
