#!/usr/bin/env python3
"""자세를 바꿔 일어서는 동작(…>stand)에서 낮은 물건(방석·담요·스크래처·캣타워 받침)에 걸쳐 선 발이 면 속에 드는 깊이 (12/25).
앱이 쓰는 동작 파일 그대로, 여섯 종 × 나이(60일·120일·다 큼) × 물건 둘레 여러 자리. 앱 Dog.bodyRest(몸 높이·기울기)와 plantFeet(발 면 맞춤)·
FootLock.solve(다리가 닿는 데까지, 두 마디 IK)를 옮겨 셈. '전' = 일어서는 동안 발 맞춤을 끔(0.14.54 까지), '뒤' = 그동안에도 면 맞춤.
쓰기: python3 tools/rise_check.py [--looks dog,cat] [--fail]   (--fail: 뒤에 2.5cm 넘게 0.3초 이상 묻힌 자리가 남으면 끝 코드 1)"""
import os, sys, argparse, importlib
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
LEGS = ("FL", "FR", "HL", "HR")
# 이름: (반폭 x, 반폭 z, 높이) — Props.top 과 같은 값
ITEMS = dict(cushion=(.27, .22, .034), scratcher=(.11, .225, .05), cattower=(.25, .25, .03), house=(.27, .25, .035))
SINK = .025                                               # AnomalyWatch.sinkDepth
FOLD = 35.                                                # 이보다 좁게는 더 접지 않음 (이미 더 접힌 자세면 그대로)
unit = lambda v: v / max(1e-9, np.linalg.norm(v))


def two_bone(T0, T1, T2, t):
    L1, L2 = np.linalg.norm(T1 - T0), np.linalg.norm(T2 - T1); v = t - T0; lv = np.linalg.norm(v)
    d = min(max(lv, abs(L1 - L2) + 1e-4), L1 + L2 - 1e-4); ah = v / lv
    e = T1 - T0; ph = unit(e - (e @ ah) * ah); x = (L1 * L1 - L2 * L2 + d * d) / (2 * d)
    return T0 + ah * x + ph * np.sqrt(max(0, L1 * L1 - x * x)), T0 + ah * d


def inner(a, b, c): return np.degrees(np.arccos(np.clip(unit(a - b) @ unit(c - b), -1, 1)))


def reach(T0, T1, T2, o):
    v = T2 - T0; full = np.linalg.norm(T1 - T0) + np.linalg.norm(T2 - T1); dm = max(np.linalg.norm(v), .995 * full)
    if np.linalg.norm(v + o) <= dm: return o
    A, B, C = o @ o, 2 * v @ o, v @ v - dm * dm
    return o * np.clip((-B + np.sqrt(max(0, B * B - 4 * A * C))) / (2 * A), 0, 1) if A > 1e-12 else o * 0


def room(T0, T1, T2):
    """FootLock.foldRoom: 발을 곧장 위로(세계 위쪽 ≈ fk 위쪽) 얼마까지 올려도 무릎·팔꿈치 안쪽 각이 FOLD 아래로 접히지 않는지"""
    L1, L2 = np.linalg.norm(T1 - T0), np.linalg.norm(T2 - T1); v = T2 - T0; d0 = np.linalg.norm(v)
    dm = min(d0, np.sqrt(L1 * L1 + L2 * L2 - 2 * L1 * L2 * np.cos(np.radians(FOLD))))
    D = v[1] ** 2 - (d0 * d0 - dm * dm)
    return max(0., -v[1] - np.sqrt(D)) if D > 0 and v[1] < 0 else (np.inf if v[1] >= 0 or D <= 0 else 0.)


def places(item, n=24):
    hx, hz, h = ITEMS[item]; r = np.random.default_rng(7)
    return [(r.uniform(-hx - .12, hx + .12), r.uniform(-hz - .12, hz + .12), r.uniform(-np.pi, np.pi)) for _ in range(n)]


def run(look, ages=(60, 120, None)):
    famload.setenv(look); import dogrig; importlib.reload(dogrig); rig = dogrig
    famload.model(look); A = famload.anim(look); I = rig.IDX; rest = rig.REST
    pf, ph_ = np.asarray(rig.PAW_FRONT, float), np.asarray(rig.PAW_HIND, float)
    zf, zb = rest[I["FL2"]][2] + pf[2], -(rest[I["HL2"]][2] + ph_[2])
    out = []
    for age in ages:
        gr = rig.growth(age) if age is not None else None; g = gr["g"] if gr else 1.; ly = gr["scale"][5][1] if gr else 1.
        for name, c in A.items():
            if not (name.endswith(">stand") or name == "senior_rise"): continue
            if rig.CAT and name.startswith(("hind", "beg")) or name.startswith(("hind", "beg", "newborn", "held")): continue
            dur = c.get("dur") or c["n"] / 30.; ks = np.arange(0, dur, 1 / 60)
            F = []
            for t in ks:
                k = min(c["n"] - 1, int(t / dur * c["n"]))
                R, T, S = rig.fk(c["q"][k], c["p"][k], age)
                P = np.array([T[I[l + "2"]] + R[I[l + "2"]] @ ((pf if l[0] == "F" else ph_) * S[I[l + "2"]]) for l in LEGS])
                lift = -P[:, 1].min(); T = T + [0, lift, 0]; P = P + [0, lift, 0]
                F.append((T, P))
            for item in ITEMS:
                hx, hz, h = ITEMS[item]
                top = lambda x, z: np.where((np.abs(x) < hx) & (np.abs(z) < hz), h, 0.)
                for px, pz, yaw in places(item):
                    fw = np.array([np.sin(yaw), np.cos(yaw)]); Lf, Lb = max(.04, zf) * g, max(.04, zb) * g
                    yf, yb = top(px + fw[0] * Lf, pz + fw[1] * Lf), top(px - fw[0] * Lb, pz - fw[1] * Lb)
                    sl = (yf - yb) / (Lf + Lb); tilt = np.clip(np.arctan(sl), -.45, .45); base = yb + sl * Lb
                    cy, sy = np.cos(yaw), np.sin(yaw); ct, st = np.cos(tilt), np.sin(tilt)
                    Rq = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]) @ np.array([[1, 0, 0], [0, ct, st], [0, -st, ct]])
                    lift = 0.; tr = np.zeros(4); cap = .09 * g * ly
                    m = np.zeros((2, 2)); fl = [0., 0.]; run_ = np.zeros((2, 4)); knee = [180., 180.]
                    for T, P in F:
                        W0 = np.array([px, base, pz]) + (P * g) @ Rq.T
                        need = 0.
                        for k, l in enumerate(LEGS):
                            u = float(top(W0[k, 0], W0[k, 2])) + max(0, P[k, 1]) * g - W0[k, 1]
                            if u > 0: need = max(need, u - min(cap, room(*[T[I[l + str(i)]] for i in range(3)]) * g))
                        lift += (min(need, .06) - lift) * min(1, 10 / 60)              # 몸 높이는 앱처럼 천천히 (초당 10)
                        pos = np.array([px, base + lift, pz]); W = pos + (P * g) @ Rq.T; s = top(W[:, 0], W[:, 2])
                        rm = np.array([room(*[T[I[l + str(i)]] for i in range(3)]) * g for l in LEGS])
                        want = np.minimum(rm, s + np.maximum(0, P[:, 1]) * g - W[:, 1]).clip(-cap, cap)
                        tr += (want - tr) * np.minimum(1, (1 / 60) * np.where(want > tr, 30, 14))
                        tr = np.minimum(tr, rm)
                        for w in (0, 1):
                            Q = W.copy() if w else W0.copy()
                            if w:
                                for k, l in enumerate(LEGS):
                                    j = [T[I[l + str(i)]] for i in range(3)]
                                    o = reach(*j, Rq.T @ [0, tr[k], 0] / g)
                                    E, H = two_bone(*j, j[2] + o); Q[k] = pos + Rq @ ((P[k] + H - j[2]) * g)
                                    if np.linalg.norm(o) > .003: knee = [min(knee[0], inner(*j)), min(knee[1], inner(j[0], E, H))]
                            fl[w] = max(fl[w], (Q[:, 1] - top(Q[:, 0], Q[:, 2]) - np.maximum(0, P[:, 1]) * g).max())
                            deep = top(Q[:, 0], Q[:, 2]) - Q[:, 1]; deep[top(Q[:, 0], Q[:, 2]) < .005] = 0
                            m[w, 0] = max(m[w, 0], deep.max()); run_[w] = np.where(deep > SINK, run_[w] + 1 / 60, 0); m[w, 1] = max(m[w, 1], run_[w].max())
                    out.append((age or 999, name, item, m[0, 0], m[0, 1], m[1, 0], m[1, 1], knee[0], knee[1], *fl))
    return out


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--looks", default="dog,cocker,dachshund,cat,siamese,bengal"); ap.add_argument("--fail", action="store_true")
    a = ap.parse_args(); left = 0
    print("종 | 자리 수 | 0.3초 넘게 묻힌 자리 전→뒤 | 가장 깊이 전→뒤(cm) | 가장 길게 전→뒤(초) | 굽힌 관절 가장 좁은 각 전→뒤 | 뜬 발 전→뒤(cm)")
    for look in a.looks.split(","):
        r = run(look); d = np.array([x[3:] for x in r]); b, c = (d[:, 1] >= .3), (d[:, 3] >= .3); left += int(c.sum())
        print(f"{famload.NAMES_KO[look]} | {len(r)} | {b.sum()}→{c.sum()} | {d[:,0].max()*100:.1f}→{d[:,2].max()*100:.1f} | {d[:,1].max():.2f}→{d[:,3].max():.2f} | {d[:,4].min():.0f}→{d[:,5].min():.0f}° | {d[:,6].max()*100:.1f}→{d[:,7].max()*100:.1f} (평균 {d[:,6].mean()*100:.1f}→{d[:,7].mean()*100:.1f})", flush=True)
        for x in sorted((x for x in r if x[6] >= .3), key=lambda x: -x[6])[:4]: print("   남음", x[:3], f"{x[5]*100:.1f}cm {x[6]:.2f}초")
    if a.fail and left: sys.exit(1)


if __name__ == "__main__": main()
