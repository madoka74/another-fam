#!/usr/bin/env python3
"""0.14.46 눈꺼풀 검사 (형선님 12/24 398 '눈꺼풀이 이상해' — 빌드 전 자동 검사, CI spec):
1. 다 감으면(t=1) 눈알·홍채·동공이 한 점도 안 보임: 눈알 앞면의 점마다 앞·옆·위아래 비스듬히 다섯 쪽으로 빛을 쏴 감은 얼굴 그물에 막히는지
2. 뜨면(t=0) 눈 가운데가 앞에서 보임 (눈꺼풀이 덮고 있지 않음)
3. 깨어 있는 동작에서 눈꺼풀(lid)이 1.5초 넘게 다 감긴 채 있지 않음 (잠·갓난·하품 같은 동작은 빼고)
몸 파일(ios/AnotherFam/Model/*.bin)과 동작 파일만 읽음. 실패하면 끝 값 1"""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eyelids as EL

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
MODELS = ['dog', 'cocker', 'dachshund', 'cat', 'siamese', 'bengal']
SLEEPY = ('sleep', 'curl', 'dream', 'newborn', 'nb_', 'wake', 'doze', 'yawn', 'blink', 'sleepy')


def load(name):
    raw = open(os.path.join(ROOT, name + '.bin'), 'rb').read()
    n = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + n])
    rec = np.frombuffer(raw, '<f4', m['nv'] * 21, 8 + n).reshape(m['nv'], 21).astype(np.float64)
    T = np.frombuffer(raw, '<u4', m['nt'] * 3, 8 + n + m['nv'] * 84).reshape(-1, 3).astype(np.int64)
    return m, rec[:, :3], rec[:, 3:6], T


def spec_of(lids):
    s = lids['spec']
    return dict(eye=np.array(s['eye']), R=s['R'], es=np.array(s['es']), tilt=s['tilt'], kx=s['kx'], ky=s['ky'], yaw=s['yaw'], zshift=s['zshift'], flat=bool(s['flat']))


def hits(O, D, A, B, C):
    """빛 O+tD (t > 0) 가 삼각형(A,B,C 여럿) 가운데 하나라도 맞으면 True — 점마다"""
    e1 = B - A; e2 = C - A
    out = np.zeros(len(O), bool)
    for i in range(len(O)):
        p = np.cross(D[i], e2); det = (e1 * p).sum(1)
        ok = np.abs(det) > 1e-14
        inv = np.where(ok, 1 / np.where(ok, det, 1), 0)
        tv = O[i] - A
        u = (tv * p).sum(1) * inv
        q = np.cross(tv, e1)
        v = (D[i] * q).sum(1) * inv
        t = (e2 * q).sum(1) * inv
        out[i] = (ok & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6) & (t > 1e-5)).any()
    return out


def eye_points(sp, s):
    g = np.linspace(-1, 1, 25)
    X, Y = np.meshgrid(g, g); X = X.ravel(); Y = Y.ravel()
    m = X ** 2 + Y ** 2 < .97 ** 2
    X, Y = X[m], Y[m]
    Z = EL.eye_front(sp, X, Y) + .004
    return X, Y, EL._from_eye(np.stack([X, Y, Z], 1), sp, s)


def dirs(sp, s):
    c, M = EL._eye_frame(sp, s)
    out = []
    for yaw, pit in ((0, 0), (.6 * s, 0), (-.35 * s, 0), (0, .45), (0, -.45)):     # 앞 · 바깥 35° · 안 20° · 위 · 아래
        d = np.array([np.sin(yaw) * np.cos(pit), np.sin(pit), np.cos(yaw) * np.cos(pit)])
        out.append(d @ np.diag([1, 1, 1]))
    return [d / np.linalg.norm(d) for d in out]          # 머리 좌표 (앞 +z)


def check_model(name):
    m, V, N, T = load(name)
    bad = []
    lids = m.get('lids')
    if not lids: return [f'{name}: 몸 파일에 눈꺼풀(lids)이 없음']
    sp = spec_of(lids)
    for t, want in ((1., 'closed'), (0., 'open')):
        W, _ = EL.lid_apply(V, N, lids, t) if t > 0 else (V, N)
        for s in (1, -1):
            X, Y, P = eye_points(sp, s)
            c = EL._eye_frame(sp, s)[0]
            near = (np.linalg.norm(W[T] - c, axis=2) < sp['R'] * 9).all(1)
            A, B, C = W[T[near, 0]], W[T[near, 1]], W[T[near, 2]]
            if want == 'closed':
                for k, d in enumerate(dirs(sp, s)):
                    h = hits(P, np.tile(d, (len(P), 1)), A, B, C)
                    miss = (~h).sum()
                    if miss > 0:
                        bad.append(f'{name} {"왼" if s > 0 else "오른"}눈 다 감음, 쪽 {k}: 눈알 앞면 {miss}/{len(P)} 점이 보임')
            else:
                cen = X ** 2 + Y ** 2 < .3 ** 2
                h = hits(P[cen], np.tile([0, 0, 1.], (cen.sum(), 1)), A, B, C)
                if h.mean() > .05:
                    bad.append(f'{name} {"왼" if s > 0 else "오른"}눈 뜬 눈: 눈 가운데 {h.mean():.0%} 가 가려짐')
    return bad


def check_anim(name):
    path = os.path.join(ROOT, name + '_anim.bin')
    if not os.path.exists(path): return []
    raw = open(path, 'rb').read(); n = struct.unpack('<I', raw[4:8])[0]; a = json.loads(raw[8:8 + n])
    fr = np.frombuffer(raw, '<i2', -1, 8 + n).astype(np.float64)
    st, nj = a['stride'], a['nj']; bad = []
    for c in a['clips']:
        if any(k in c['name'] for k in SLEEPY) or c.get('tag') in ('sleep', 'nb'): continue
        o = c['off'] // 2
        lid = fr[o:o + c['n'] * st].reshape(c['n'], st)[:, 3 + nj * 4] / 8000.
        run = best = 0
        for v in lid:
            run = run + 1 if v >= .95 else 0; best = max(best, run)
        if best / c.get('fps', 30) > 1.5:
            bad.append(f"{name}: 깨어 있는 동작 '{c['name']}' 에서 눈이 {best / c.get('fps', 30):.1f}초 다 감김")
    return bad


if __name__ == '__main__':
    bad = []
    for nm in MODELS:
        b = check_model(nm) + check_anim(nm); bad += b
        print(f'LIDCHECK {nm}: ' + ('통과' if not b else f'{len(b)}개'))
    for x in bad: print('LIDCHECK 실패 ' + x)
    sys.exit(1 if bad else 0)
