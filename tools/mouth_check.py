#!/usr/bin/env python3
"""먹기·마시기·간식 매트·바닥 간식에서 고개를 숙였을 때 입이 먹을 것 높이까지 닿는지 (12/25, 0.14.56).
앱이 쓰는 동작·몸 파일 그대로 여섯 종 × 나이. 앱 Dog 의 고개 높이 맞추기(anim.dip, 입 점으로 잼)와 DogAnimator 의 땅 맞춤(머리가 바닥 밑이면 목을 듦)을
1/60초마다 옮겨 셈. 점 = 앱이 입으로 치는 점(Dog.mouthWorld), 입술 = 실제 입 그물의 앞 끝, 살 = 머리·턱 겉면에서 가장 낮은 곳(귀 뺌).
쓰기: python3 tools/mouth_check.py [--looks dog,cat] [--ages 60,120,999] [-v]"""
import os, sys, argparse, importlib
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload
# 자리: (동작, 디딘 면에서 먹을 것까지 높이 m) — 매트 술 속 간식 2.1~4.7cm, 매트(1cm)를 디디면 그만큼 낮음
PLACES = {"매트 간식·발 바닥": ("sniff_ground", .035), "매트 간식·앞발 매트": ("sniff_ground", .025), "바닥 간식": ("sniff_ground", .012),
          "밥그릇 가득": ("eat", .048), "밥그릇 조금": ("eat", .020), "물그릇 조금": ("drink", .020), "줍기": ("pick_up", .012)}
# 그릇 (바깥 반지름, 테두리 높이, 입이 가운데에서 물러난 만큼, 앞발이 닿지 않는 가장 가까운 자리, 안쪽 벽 반지름 — Prop.bowlR)
BOWL = (.080, .046, .05, .075, lambda y: .060 + np.clip((y - .008) / .036, 0, 1) * .017)
CAP = 1.1                                                  # 가슴도 턱도 벽에 닿을 때 낮춤을 줄이는 아래 한도
REACH = .6                                                 # 그릇 벽에 걸릴 때 앞으로 뻗느라 더 낮추는 한도
DIP0 = -.8                                                 # 고개를 드는 한도 (그릇 벽에 턱이 닿을 때, 먹고 마실 때만 — 다른 일은 앱에서 -.25)
EDGE = .003
CROUCH = float(os.environ.get("CROUCH", 1.8))              # DogAnimator.crouchMax
SIZE = {"cocker": 1.55, "dachshund": 1.3}


def gsize(look, age, g):
    if look == "cocker": return 1.55 * float(np.interp(age, [0, 14, 28, 56, 90, 120, 180, 270, 365, 450], [.27, .33, .40, .50, .60, .68, .82, .93, .98, 1.]))
    return g * SIZE.get(look, 1.)


class Body:
    def __init__(s, look):
        famload.setenv(look); import dogrig; importlib.reload(dogrig); s.rig = dogrig; s.look = look
        s.M = famload.model(look); s.A = famload.anim(look); I = s.I = dogrig.IDX; NJ = dogrig.NJ; m = s.M["meta"]
        V, BI, BW = s.M["V"], s.M["BI"], s.M["BW"]; dom = BI[np.arange(len(V)), BW.argmax(1)]
        s.nv = m["nv"]; st = max(1, s.nv // 400); pick = np.arange(0, s.nv, st)
        hj = [I["head"], I["neck"], I["jaw"]]
        grp = np.array(dogrig.GROUP)
        s.head = np.array([v for v in pick if dom[v] < NJ and grp[dom[v]] in (1, 2)])
        s.trunk = np.array([v for v in pick if dom[v] < NJ and grp[dom[v]] == 0])
        s.over = np.r_[s.head, s.trunk]
        s.fl = float(min(.025, np.median(s.M["FL"][[v for v in pick if dom[v] < NJ and not (I["FL0"] <= dom[v] <= I["HR2"]) and grp[dom[v]] not in (3, 4)]]) + .003))
        s.full = np.where((dom == I["head"]) | (dom == I["jaw"]))[0]
        s.lip = np.array(m["mouth"], float) + [0, 0, m["mouthS"][2]]; rj = np.array([j['r'] for j in m['joints'] if j['n'] == 'jaw'][0], float); s.bite = s.lip + [0, -.003, .010] - rj if m.get('mouthBag') else np.array([0, -.004, .04])      # 앱 DogData.bitePoint

    def pts(s, R, T, S, idx):
        rig = s.rig; A, b = rig.skin_mats(R, T, S); V, BI, BW = s.M["V"][idx], s.M["BI"][idx], s.M["BW"][idx]; p = np.zeros((len(idx), 3))
        for k in range(4): p += BW[:, k:k + 1] * (np.einsum("nij,nj->ni", A[BI[:, k]], V) + b[BI[:, k]])
        return p

    def fk(s, q, p, age):
        return s.rig.extras(q, *s.rig.fk(q, p, age))


def rx(a): return np.array([np.cos(a / 2), np.sin(a / 2), 0, 0])                                  # wxyz


def qm(a, b):
    aw, ax, ay, az = a; bw, bx, by, bz = b
    return np.array([aw * bw - ax * bx - ay * by - az * bz, aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw])


def low_pose(B):
    c = B.A["pick_up"]; k = min(c["n"] - 1, round(.36 * 30)); return c["q"][k], c["p"][k]


def mix(q, lo, u):
    """DogAnimator 몸 낮추기: 귀·꼬리·턱을 뺀 관절을 줍기 자세 쪽으로 (1 넘으면 더)"""
    o = q.copy()
    for j in range(len(q)):
        if 5 <= j < 12: continue
        b = lo[j] if q[j] @ lo[j] >= 0 else -lo[j]; v = q[j] + (b - q[j]) * u; o[j] = v / np.linalg.norm(v)
    return o


def feed(B, age, clip, y, secs=4., after=False, keep=None, rim=None, lag=0, bouts=False):
    """after = 0.14.56 (실제 입술 높이로 재고, 모자라면 몸을 낮춤). → 마지막 1초 동안의 (점 높이, 입술 높이, 살 높이, 숙임, 더 못 내려감, 목 든 각) 표"""
    rig, I = B.rig, B.I; g = gsize(B.look, age, rig.growth(age)["g"]); c = B.A[clip]; dip = u = up_ = 0.; y0 = y; cz = None; umin = 0.; ucap = CROUCH; dmin = DIP0 if rim and after else -.25; hist = []; out = []; lo_q, lo_p = low_pose(B); at = None
    pf, ph = np.asarray(rig.PAW_FRONT, float), np.asarray(rig.PAW_HIND, float); nk, hd, jw = I["neck"], I["head"], I["jaw"]
    for n in range(int(secs * 60)):
        lifting = bouts and n % 326 >= 220                     # 3.7초 먹고 고개 들어 씹기(eat_lift 1.8초)를 되풀이
        if bouts: c = B.A["eat_lift" if lifting else clip]; n_ = (n % 326 - 220) if lifting else n
        else: n_ = n
        k = min(c["n"] - 1, int(n_ / 2)) if lifting else int(n_ / 2) % c["n"] if clip != "pick_up" else min(c["n"] - 1, int(c["n"] * .55))
        q, p = c["q"][k].copy(), c["p"][k]
        if u > 1e-3: q, p = mix(q, lo_q, u), p + (lo_p - p) * u
        q[nk] = qm(q[nk], rx(dip * .55)); q[hd] = qm(q[hd], rx(dip * .45)); up = 0.
        R, T, S = B.fk(q, p, age)
        lo = min((T[I[l + "2"]] + R[I[l + "2"]] @ ((pf if l[0] == "F" else ph) * S[I[l + "2"]]))[1] for l in ("FL", "FR", "HL", "HR")); want = -lo
        hi = max((T[I[l + "2"]] + R[I[l + "2"]] @ ((pf if l[0] == "F" else ph) * S[I[l + "2"]]))[1] for l in ("FL", "FR", "HL", "HR")) - lo
        for _ in range(3):
            P = B.pts(R, T, S, B.head); h = P[:, 1].min() + B.fl; v = B.head[P[:, 1].argmin()]
            if -(h + want) <= .002: break
            d = B.M["V"][v] - rig.REST[nk]; a = min(.6, -(h + want) / max(.03, np.hypot(d[1], d[2])) * 1.15); up += a
            q[nk] = qm(q[nk], rx(-a)); R, T, S = B.fk(q, p, age)
        lip = T[jw] + R[jw] @ (S[jw] * (B.lip - rig.REST[jw])); jl = lip if after else T[jw] + R[jw] @ (S[jw] * B.bite); my = (jl[1] + want) * g
        if rim and after:                              # Dog.mealStep 그릇 벽 비켜 먹기 (0.14.57): 몸통은 뒤로, 머리는 가운데 쪽으로 — 몸이 더 못 다가갈 때만 입 높이를 올림
            rr, top, back, r0, rin = rim; mz = (T[jw] + R[jw] @ (S[jw] * B.bite))[2] * g; mind = r0 + .1 * g
            if cz is None: cz = r0 + .01 + .1 * g; deep = 0.
            P = (B.pts(R, T, S, B.over) + [0, want, 0]) * g; h = P[:, 1]; d = np.hypot(P[:, 0], P[:, 2] - cz); isH = np.arange(len(P)) < len(B.head); low = h < top + .001
            inn = rin(h); tk = low & ~isH; hh = low & isH & (d > inn - EDGE) & (d < rr + .001)
            slack = min((d[tk] - rr).min() if tk.any() else .05, cz - mind); need = (top + .001 - h[hh]).max() if hh.any() else -.01
            und = low & isH & (d < inn - EDGE); need = max(need, (.007 - h[und]).max() if und.any() else -.01)
            deep = float(np.clip(deep + (.03 if hh.any() else -.01) / 60, 0, .03))                 # 머리가 벽에 닿으면 입을 더 안쪽으로
            e = (mz + back - deep) - cz                                                               # + 면 물러남
            mv = .05 / 60
            if slack < 0: cz += min(mv, -slack)
            elif e > .003 or e < -.003: cz += min(mv, e) if e > 0 else -min(mv, -e, slack)
            stuck = deep > .029 or slack < .002
            # 몸이 더 못 다가가는데 턱이 가까운 벽에 닿으면 가슴을 낮추며 앞으로 뻗음 (낮춤 1 에 입이 2.7cm 앞으로)
            umin = float(np.clip(umin + (.6 if hh.any() and stuck and my - y0 > .001 else -.6 if my - y0 < -.003 else -.05) / 60, 0, REACH))
            # 가슴도 턱도 닿으면(더 낮추면 가슴이 앞으로 나와 몸이 밀려나고 입이 다시 벽에 걸림 → 들었다 내렸다) 낮춤을 조금 줄여 멈춤
            ucap = max(CAP, min(ucap, u) - .3 / 60) if hh.any() and slack < .001 else min(CROUCH, ucap + .03 / 60)
            up_ = float(np.clip(up_ + np.clip((need if (stuck and (umin > REACH - .01 or my - y0 < .001 or not hh.any())) or need < 0 else 0) * 6, -.03, .08) / 60, 0, .06)); y = y0 + up_
        dn = np.cross(R[nk][:, 0], jl - T[nk]); dh = np.cross(R[hd][:, 0], jl - T[hd]); sl = (dn * .55 + dh * .45)[1]; real = my
        if lag:                                        # 몸 그물(skin)이 늦게 오는 것 (시뮬레이션 0.3초 = 18장)
            hist.append((my, sl)); my, sl = hist[max(0, len(hist) - 1 - lag)]
        if lifting:                                    # 고개 들고 씹는 동안 숙임·낮춤이 초당 5 로 풀림
            f = max(0, 1 - 5 / 60); dip *= f; u *= f; continue
        dip = float(np.clip(dip + (my - (y + .004)) * 9 / 60 * (-sl / max(abs(sl), .03)), dmin, .9))
        low = my > y + .009 and (abs(sl) < .012 or (dip > .89 and sl < 0) or (dip < dmin + .01 and sl > 0))
        if after:
            e = my - y - .004
            if e < 0 or abs(sl) < .03 or (dip > .89 and sl < 0) or (dip < dmin + .01 and sl > 0): u = float(np.clip(u + np.clip(e * 20, -1.2, 1.2) / 60, 0, CROUCH))
            u = min(max(u, umin), ucap)
            if at is None and my < y + .025: at = n / 60
            if u < CROUCH - .01 and e > .008: low = False
        if keep is not None and n >= (secs - 1) * 60: keep.append((q, p, want, cz))
        if n >= (secs - (10 if secs > 6 else 1)) * 60:
            lp = lip; fl = B.pts(R, T, S, B.full)[:, 1].min() if n % 6 == 0 else np.nan
            out.append((real, (lp[1] + want) * g, (fl + want) * g, dip, low, up, sl, jl[2] * g, lp[2] * g, u, hi * g, at if at is not None else np.nan))
    return np.array(out, float)


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--looks", default="dog,cocker,dachshund,cat,siamese,bengal"); ap.add_argument("--ages", default="60,120,999")
    ap.add_argument("--fail", action="store_true", help="뒤에도 입술이 먹을 것 위 2.5cm 넘게 뜬 자리가 있으면 끝 코드 1"); a = ap.parse_args(); bad = 0
    print("종 나이 | 자리 (먹을 것 높이) | 입술이 뜬 높이 전→뒤 (cm, 가장 낮을 때) | 살 가장 낮은 곳 뒤 | 몸 낮춤 | 닿기까지 초 | 발 뜸 | 입 앞으로 전→뒤")
    for look in a.looks.split(","):
        B = Body(look)
        for age in map(int, a.ages.split(",")):
            for n, (clip, y) in PLACES.items():
                if clip == "pick_up": continue
                rim = None if clip == "sniff_ground" else BOWL
                o, w = feed(B, age, clip, y), feed(B, age, clip, y, after=True, rim=rim); f = lambda x: x[:, 1].min() - y
                bad += f(w) > .025
                print(f"{famload.NAMES_KO[look]} {age} | {n} ({y*100:.1f}) | {f(o)*100:.1f}→{f(w)*100:.1f} | {np.nanmin(w[:,2])*100:.1f} | {w[:,9].mean():.2f} | {w[-1,11]:.1f} | {w[:,10].max()*100:.1f} | {o[-1,8]*100:.1f}→{w[-1,8]*100:.1f}", flush=True)
    print("2.5cm 넘게 뜬 자리:", bad)
    if a.fail and bad: sys.exit(1)


if __name__ == "__main__": main()
