#!/usr/bin/env python3
"""고양이 눈 구멍을 아몬드 꼴로 (0.14.72, 형선님 12/28 '실제 동물들의 눈은 좌우 끝쪽이 가파르게 모이는 아몬드, 안쪽이 약간 내려가는 배치, 감았을 때는 약간 사선').
eye_fit.py 다음에 한 번. 눈알(홍채·동공)은 그대로 두고 눈 둘레 살의 자리만 옮김: 옛 타원 구멍의 가장자리 점을 같은 각의 아몬드 가장자리로, 바깥 눈꼬리가 올라가게 돌리며,
바깥으로 갈수록 덜. 가장자리 높이는 새 자리의 눈알 겉에 맞춤. 점·삼각형·빛깔 그대로. 강아지 셋은 eye_patch.py 가 처음부터 이 꼴로 만듦.
쓰기: python3 tools/eye_almond.py [모양 …]   (이미 고친 파일은 그대로)"""
import os, sys, json, struct
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eyelids as EL
import eye_fit as EF
MODEL = EF.MODEL
# roll: 바깥 눈꼬리 올림(°, 모두 합쳐) · alm: eyelids.rim_y · bow: 감은 선이 가운데에서 내려온 만큼 · old: 옛 바깥 눈꼬리 늘임(eye_fit corner)
# 0.14.75 (형선님 12/28 04:44 '바깥쪽 꼬리를 조금만 더, 세로 길이를 조금 더 동그랗게' · 샴·벵갈 '가로를 조금 줄이는데 안쪽을 바깥쪽으로'):
# h: 눈알 세로 (받침 es.y 배율) · w: 눈알 가로 배율 — 바깥 눈꼬리 자리는 두고 안쪽 끝만 바깥으로
# 0.14.77 (형선님 12/28 13:23 '안쪽을 조금만 더 바깥쪽으로 · 지금의 센터를 중심으로 10~15% 줄이도록'): w .86 → .79, k: 눈 가운데를 두고 전체 배율
# 0.14.79 (형선님 12/29 '샴하고 벵갈은 눈을 가운데로 조금만 모아주고 · 고양이들 전부 눈 크기를 조금만 줄여줘'): k .87 → .80, dx: 꼴은 그대로 두고 눈 자리만 코 쪽으로 (mm)
LOOKS = {'cat': dict(roll=11., alm=(.94, .84, .76, 0., .06), bow=.24, old=0., h=1.13, w=1., k=.80),
         'siamese': dict(roll=14., alm=(.95, .83, .76, 0., .06), bow=.22, old=0., h=1.12, w=.79, k=.80, dx=1.5),
         'bengal': dict(roll=13., alm=(.95, .83, .76, 0., .06), bow=.22, old=.42, h=1.07, w=.79, k=.80, dx=1.5)}
OUT = 2.1


def fix(look, src=None, dst=None):
    P = LOOKS[look]; path = os.path.join(MODEL, look + '.bin'); raw = open(src or path, 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); b = raw[8 + jl:]
    if m.get('eyeAlmond'): print(look, '이미 고침'); return
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21).copy(); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    V, N = rec[:, :3].astype(float), rec[:, 3:6].astype(float); V0 = V.copy(); nm = [j['n'] for j in m['joints']]; ear = np.isin(np.rint(rec[:, 13]).astype(int), [nm.index('earL'), nm.index('earR')])
    s0 = m['lids']['spec']; old = dict(s0, eye=np.array(s0['eye']), es=np.array(s0['es']), flat=True); dr = float(np.radians(P['roll'])) - old['tilt']; alm = P['alm']
    ex, ey = old['es'][:2]; K = P.get('k', 1.); e2 = old['es'] * [P['w'] * K, P['h'] * K, K]; cx = alm[0] * (1 - P['w']) - P.get('dx', 0.) * 1e-3 / (ex * old['R'])          # 새 눈알 가운데 (옛 정규 가로, 바깥 +)
    new = dict(old, tilt=old['tilt'] + dr, kx=alm[0], ky=max(alm[1], alm[2]), alm=alm, bow=P['bow'], es=e2)
    M1 = EL._eye_frame(new, 1)[1]; new['eye'] = old['eye'] + M1 @ [cx * ex * old['R'], 0, 0]; fr_ = lambda r, k: .6 * k * np.sqrt(np.clip(1 - r * r, 0, None)) * old['es'][2]; cz = float(fr_(.82, 1.) - fr_(.82, K)); new['eye'] = new['eye'] + M1 @ [0, 0, cz * old['R']]      # 작아진 눈알도 가장자리 높이가 얼굴 겉에 맞게
    front = lambda r: fr_(r, 1.)
    # 새 가장자리를 옛 정규 좌표의 닫힌 줄로 (가운데에서 본 각 → 거리)
    t_ = np.linspace(0, 2 * np.pi, 721)[:-1]; rr = EL.rim_r(alm, t_); px, py = cx + rr * np.cos(t_) * P['w'] * K, rr * np.sin(t_) * P['h'] * K; pa = np.arctan2(py, px); o_ = np.argsort(pa)
    rim_old = lambda th: np.interp(th, pa[o_], np.hypot(px, py)[o_], period=2 * np.pi)
    for s in (1, -1):
        Q = EL._to_eye(V0, old, s); x, y = s * Q[:, 0], Q[:, 1]; rho = np.hypot(x, y); th = np.arctan2(y, x)
        co = P['old'] * np.maximum(0, np.cos(th)) ** 6; r0 = 1 / np.sqrt((np.cos(th) / (old['kx'] * (1 + co))) ** 2 + (np.sin(th) / old['ky']) ** 2)
        r1 = rim_old(th); rq = np.hypot((r1 * np.cos(th) - cx) / (P['w'] * K), r1 * np.sin(th) / (P['h'] * K)); k = rho / r0; w = 1 - EL.ss(rho, r0, np.maximum(r0 + .75, OUT - .4))
        rn = np.where(k < 1, rho * r1 / r0, rho + (r1 - r0) * w); zr = cz + fr_(np.minimum(rq, .985), K) - front(np.minimum(r0, .985))
        zin = np.clip((Q[:, 2] + .05) / .45, 0, 1)                                  # 구멍 벽: 바닥은 그대로, 가장자리만 새 높이
        z = Q[:, 2] + zr * np.where(k < 1, zin, w)
        sel = (np.sign(V0[:, 0]) == s) & (rho < 3.0) & (Q[:, 2] > -1.) & (Q[:, 2] < 2.2) & ~ear & (N[:, 2] > -.5)
        # 새 틀(더 돌린 눈 받침)에서 같은 자리 = 바깥으로 갈수록 덜 돌림: 미터 자리에서 눈 축 둘레로 돌림
        L = np.stack([s * rn * np.cos(th) * ex, rn * np.sin(th) * ey], 1); a = s * dr * (1 - EL.ss(rho, 1.0, 3.0)); c, si = np.cos(a), np.sin(a)
        # 타원 받침 안에서는 (새 받침 좌표가 그대로) — 받침이 새 각으로 돌아가므로 정규 좌표를 새 틀로 읽은 것과 같음
        L = np.stack([c * L[:, 0] - si * L[:, 1], si * L[:, 0] + c * L[:, 1]], 1)
        X = EL._from_eye(np.stack([L[:, 0] / ex, L[:, 1] / ey, z], 1), old, s); V[sel] = X[sel]
        # 눈 둘레 살은 머리 뼈만 따르게: 새끼는 목·머리 크기가 달라, 목 무게가 있는 바깥 눈꼬리가 눈알보다 덜 커져 끝이 둥글게 보였음
        k = np.where(sel, 1 - EL.ss(rho, r0 + .3, r0 + 1.1), 0.); hd = nm.index('head')
        for i in np.nonzero(k > .01)[0]:
            W = np.zeros(64); np.add.at(W, np.rint(rec[i, 13:17]).astype(int), rec[i, 17:21]); W *= 1 - k[i]; W[hd] += k[i]; o = np.argsort(-W)[:4]; q = W[o]; rec[i, 13:17] = o; rec[i, 17:21] = q / q.sum()
    d = np.linalg.norm(V - V0, axis=1); n0, n1 = EL._vnormals(V0, T), EL._vnormals(V, T); mv = d > 1e-7; N[mv] += n1[mv] - n0[mv]; N /= np.linalg.norm(N, axis=1, keepdims=True)
    rec[:, :3] = V; rec[:, 3:6] = N; m['lids'] = EL.lid_morph(rec[:, :3].astype(float), N, T, np.where(ear, 1, 0), new)
    m['eyeGaze'] = [round(float(q), 6) for q in EF.gaze_mid(new)]; m['eye'] = [round(float(q), 6) for q in new['eye']]; m['eyeShape'] = [round(float(q), 6) for q in e2 / [.92, .9, .92]]
    m['eyeTilt'] = round(float(new['tilt']), 6); m['eyeAlmond'] = 1
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4); open(dst or path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + rec.astype('<f4').tobytes() + b[nv * 84:])
    print(look, '눈꼬리 올림 %.0f° → %.0f°' % (np.degrees(old['tilt']), P['roll']), '· 옮긴 점', int(mv.sum()), '가장 크게 %.1fmm' % (d.max() * 1e3))


if __name__ == '__main__':
    for lk in (sys.argv[1:] or list(LOOKS)): fix(lk)
