#!/usr/bin/env python3
"""입에 문 물건 검사 (0.14.51, 형선님 12/25 409 '입에 문 것도 아니고 저렇게 앞이야').
앱이 쓰는 파일(Model/*.bin)과 앱과 같은 셈(FamCore/Hold.swift — 여기 place 와 한 줄씩 같음)으로, 물 수 있는 장난감 전부 × 여섯 종 × 나이 × 자세를 잼.
 1. 닿음 — 물건 겉이 위턱·아래턱 둘 다에 닿는지 (입 앞에 떠 있으면 실패)
 2. 뚫음 — 입꼬리 뒤(볼·목·가슴)로 물건이 몸 속에 든 깊이
 3. 바닥 — 물건이 바닥 밑으로 든 깊이
종·물건마다 따로 정한 허용값 없음. 쓰기: python3 tools/hold_check.py [--looks a,b] [--items a,b] [--ages 60,a] [--clips stand,down] [--fail]"""
import os, sys, struct, argparse
import numpy as np
try:
    import numba
    njit = numba.njit(parallel=True, cache=True, fastmath=True); prange = numba.prange
except ImportError:                                            # CI(numpy 만): 느린 대신 같은 셈
    numba = None
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload, pose_audit as PA

SIZE = {"cocker": 1.55, "dachshund": 1.3}                      # Species 몸 크기 배율 (성체)
CAT_ROUND = ("ball", "ball_mini", "squeak_ball", "rope_ring", "frisbee", "antler", "chewbone")      # Dog.pawOnly: 고양이는 길쭉하지 않은 것·씹는 뼈를 물지 않음


def ball(c, r, n=14):
    k = np.arange(n * n) + .5; ph = np.arccos(1 - 2 * k / (n * n)); t = np.pi * (1 + 5 ** .5) * k
    return np.array(c) + r * np.stack([np.cos(t) * np.sin(ph), np.cos(ph), np.sin(t) * np.sin(ph)], 1)


def rod(x0, x1, r):
    a = np.linspace(0, 2 * np.pi, 20, endpoint=False)
    return np.array([(x, r * np.cos(t), r * np.sin(t)) for x in np.arange(x0, x1, .003) for t in a])


def doll():
    b = open(os.path.join(famload.MODEL, "blanky_toy.bin"), "rb").read(); nv, nt = struct.unpack("<II", b[4:12])
    v = np.frombuffer(b[12:12 + nv * 24], "<f4").reshape(-1, 6)[:, :3].astype(float) * .2 - [0, .1, 0]
    t = np.frombuffer(b[12 + nv * 24:12 + nv * 24 + nt * 12], "<u4").reshape(-1, 3)
    return v, t


def items():
    """물건 → (겉 점, 반 크기, 자루 굵기 또는 None, 고리 반지름) — Props.swift 생김새·half·biteThick 과 같은 값"""
    bone = np.concatenate([rod(-.045, .045, .009)] + [ball((s * .047, 0, z * .009), .013) for s in (1, -1) for z in (1, -1)])
    v, t = doll()
    disc = np.array([(r * np.cos(a), y, r * np.sin(a)) for r, ys in ((.092, (.006,)), (.088, (.013, .002)), (.075, (.011, .003)), (.06, (.0105, .003)), (.04, (.010, .0035)), (.02, (.0095, .004))) for y in ys for a in np.linspace(0, 2 * np.pi, 60, endpoint=False)])
    return {
        "rope": (np.concatenate([rod(-.085, .085, .011), ball((.085, 0, 0), .02), ball((-.085, 0, 0), .02)]), (.105, .02, .02), .022, 0),
        "chewbone": (bone, (.06, .013, .022), .018, 0), "squeak": (bone, (.06, .013, .022), .018, 0), "antler": (bone, (.06, .013, .022), .018, 0),
        "blanky": (np.concatenate([v, v[t].mean(1)]), None, None, 0),
        "ball": (ball((0, 0, 0), .027, 20), (.027,) * 3, .054, 0), "ball_mini": (ball((0, 0, 0), .02, 18), (.02,) * 3, .04, 0), "squeak_ball": (ball((0, 0, 0), .031, 20), (.031,) * 3, .062, 0),
        "rope_ring": (np.concatenate([ball((np.cos(a) * .055, 0, np.sin(a) * .055), .0125, 9) for a in np.linspace(0, 2 * np.pi, 16, endpoint=False)]), (.068, .0125, .068), .025, .055),
        "frisbee": (disc, (.092, .007, .092), .014, .082, .0065),
    }


def axes(h):
    """긴 축 → 고개 좌우, 가장 얇은 축 → 위아래 (Hold.turn). 반환: 회전 행렬 (물건 → 고개), 긴·얇은·남은 축 번호"""
    h = np.array(h); L = int(np.argmax(h)); rest = [i for i in range(3) if i != L]; t = rest[0] if h[rest[0]] <= h[rest[1]] + 1e-6 else rest[1]
    if abs(h[rest[0]] - h[rest[1]]) < 1e-4: t = 1 if 1 in rest else rest[0]
    f = 3 - L - t; R = np.zeros((3, 3)); R[0, L] = 1; R[1, t] = 1; R[2, f] = 1
    if np.linalg.det(R) < 0: R[0, L] = -1
    return R, L, t, f


def sections(P, h, c):
    """긴 쪽을 따라 자른 자리마다 (긴 쪽 자리, 굵기, 위아래 가운데, 앞뒤 가운데, 앞뒤 반) — Hold.sections. h 의 90% 안, 5mm 마다"""
    _, L, t, f = axes(h); out = []
    n = max(1, int(h[L] * .9 / .005))
    for k in range(-n, n + 1):
        q = P[np.abs(P[:, L] - c[L] - k * .005) < .006]
        if len(q) >= 4: out.append((k * .005, np.ptp(q[:, t]), (q[:, t].max() + q[:, t].min()) / 2, (q[:, f].max() + q[:, f].min()) / 2, np.ptp(q[:, f]) / 2))
    return out


def spec(name):
    P, h, thick, off, *cy = items()[name]; c = np.array([0, cy[0] if cy else 0., 0]); sec = None
    if h is None: c = (P.max(0) + P.min(0)) / 2; h = (P.max(0) - P.min(0)) / 2; sec = sections(P, h, c)
    h = np.array(h, float); m = h.max(); long = off == 0 and m > 1.5 * (h.sum() - m - h.min()); R = axes(h)[0] if long else np.eye(3)
    it = dict(P=P, c=c, thick=thick, h=h, off=off, long=long, R=R, sec=sec, fwd=float((np.abs(R) @ h)[2]))
    # 그물이 있는 물건: 가운데 둘레(긴 쪽 반의 45% 안)에서 얇고, 앞뒤로 몸통만큼 넓은 자리를 묾 (좁은 자리를 물면 나머지 몸통이 볼에 묻힘)
    it["s0"] = min((x for x in sec if abs(x[0]) <= .45 * m), key=lambda x: round(x[1] + 2 * (it["fwd"] - x[4]), 4))[0] if sec else 0.
    return it


def sect(it, s):
    """긴 쪽 자리 s 의 (굵기, 물건 원점에서 그 자리 가운데, 앞뒤 반)"""
    _, L, t, f = axes(it["h"]) if it["long"] else (0, 0, 1, 2); at = it["c"].copy(); at[L] += s
    if not it["sec"]: return it["thick"], at, 0.
    x = min(it["sec"], key=lambda x: abs(x[0] - s)); at[t] = x[2]; at[f] = x[3]
    return x[1], at, x[4]


def gape(thick, dc): return 2 * np.arcsin(min(.999, .85 * thick * .5 / max(.005, dc)))


def end_w(it, hq):
    """고개가 옆으로 누운 만큼 (0 = 가로로 묾, 1 = 끝을 물고 물건은 앞으로) — 옆으로 누우면 가로로 문 긴 물건이 위아래로 서 버림"""
    t = np.clip((abs(hq[1, 0]) - .35) / .4, 0, 1); return float(t * t * (3 - 2 * t)) if it["long"] else 0.


def goal(it, s, Lm, corner, cheek, w=0.):
    """물 깊이 목표: 입 길이 70%, 물건 뒤가 볼 앞 — 단 문 자리 뒤 가장자리는 늘 입술 안(딱딱한 것 88%, 볼에 눌리는 천 인형 72%)"""
    if it["off"]: return Lm * .55
    thick, _, flat = sect(it, s); r = thick / 2; d = Lm * .7
    if w > .5: return d
    if flat > 1.3 * r: d = max(d, corner + flat)
    elif it["long"]: d = max(d, corner + r)
    if it["long"]: d = max(d, min(cheek + it["fwd"], Lm * (.72 if it["sec"] else .88) + max(flat, r)))
    return d


def jaw_for(it, s, Lm, corner, cheek, w=0.):
    return min(.95, max(.12 if not it["sec"] else .06, gape(sect(it, s)[0], min(Lm, goal(it, s, Lm, corner, cheek, w)))))
def fits(it, Lm): return .85 * sect(it, it["s0"])[0] * .5 <= Lm * .4573 * 1.4


def lift(it, body): return 2 * it["h"].max() <= .75 * body          # 제 몸길이 75% 넘는 것은 물어 들지 않음 (Hold.canLift)


def rot_to(ori, a, b, w):
    """a 방향을 b 쪽으로 w 만큼 돌림"""
    ax = np.cross(a, b); n = np.linalg.norm(ax)
    return ori if n < 1e-5 else PA_rig.qmat(PA_rig.qaxis(ax / n, np.arctan2(n, a @ b) * w)) @ ori


def place(it, s, apex, bis, hq, Lm, th, corner, cheek, floor):
    """문 물건의 자리 (Hold.place) → 물건 원점, 회전, 이번에 있어야 할 긴 쪽 자리"""
    fw = hq[:, 2]; ori = PA_rig.qmat(PA_rig.q_from_to(fw, bis)) @ hq @ it["R"]
    w = end_w(it, hq); L = int(np.argmax(it["h"])); u = ori[1, L]
    if w > 0:                                            # 끝을 물고 물건은 앞으로: 고개 위아래 축 둘레로 돌림
        sg = -1. if u > 0 else 1.                        # 문 끝 (아래쪽)
        ori = rot_to(ori, -sg * ori[:, L], bis, w)
    thick, at0, flat = sect(it, s); r = thick / 2; sn, cs = np.sin(th / 2), np.cos(th / 2); rr = .85 * r
    if it["off"]: d = Lm * .55 + it["off"]
    else:
        d = min(rr / max(.05, sn), Lm * cs + np.sqrt(max(0, rr * rr - (Lm * sn) ** 2)))
        if it["long"] or flat > 1.3 * r: d = max(d, goal(it, s, Lm, corner, cheek, w))
    edge = apex + bis * (d - it["off"])                  # 실제로 이가 닿는 자리
    at = apex + bis * d - ori @ at0; mid = lambda: (at + ori @ it["c"])[1]
    # 바닥: 물건 밑이 바닥에 닿으면, 입에서 떼어 올리지 않고 긴 쪽을 따라 미끄러뜨려 문 자리를 아래쪽 끝으로 옮김 (다음 화면부터 — slide)
    want = it["s0"]
    if it["long"]:
        u = ori[1, L]; mouth = (apex + bis * d)[1]; other = np.abs(ori[1]) @ it["h"] - abs(u) * it["h"][L]
        if abs(u) > .05:
            most = it["h"][L] * .85; lim = (mouth - floor - .003 - other) / abs(u)      # 문 자리에서 아래쪽 끝까지 될 수 있는 길이
            want = max(want, it["h"][L] - lim) if u < 0 else min(want, lim - it["h"][L]); want = float(np.clip(want, -most, most))
        if w > 0: want += (sg * max(.4 * it["h"][L], it["h"][L] - max(.004, Lm * .7 - corner)) - want) * w
    # 앞으로 긴 것(고리·원반)·남은 만큼: 문 자리를 축으로 앞쪽을 들어 올림 (입에서는 떨어지지 않음)
    for _ in range(4):
        need = floor + .003 - (mid() - np.abs(ori[1]) @ it["h"]); arm = at + ori @ it["c"] - edge; fl = np.hypot(arm[0], arm[2]) + it["h"].max()
        if need <= .0005 or not (it["off"] or it["long"]): break
        ax = np.cross(arm if np.linalg.norm(arm) > .005 else bis, [0, 1., 0])
        if np.linalg.norm(ax) < 1e-4: break
        ax /= np.linalg.norm(ax); Q = PA_rig.qmat(PA_rig.qaxis(ax, min(.35, need / fl))); at = edge + Q @ (at - edge); ori = Q @ ori
    return at, ori, want


def _wind_np(P, V, T):
    out = np.zeros(len(P)); V = V.astype(np.float32); A, B, C = V[T[:, 0]], V[T[:, 1]], V[T[:, 2]]
    for i, p in enumerate(P.astype(np.float32)):
        a, b, c = A - p, B - p, C - p
        la, lb, lc = (np.sqrt(np.einsum('ij,ij->i', x, x)) for x in (a, b, c)); dot = lambda x, y: np.einsum('ij,ij->i', x, y)
        num = a[:, 0] * (b[:, 1] * c[:, 2] - b[:, 2] * c[:, 1]) + a[:, 1] * (b[:, 2] * c[:, 0] - b[:, 0] * c[:, 2]) + a[:, 2] * (b[:, 0] * c[:, 1] - b[:, 1] * c[:, 0])
        out[i] = abs(np.arctan2(num, la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb).sum()) / (2 * np.pi)
    return out


def _wind(P, V, T):
    """점이 그물 속인지 (감긴 수, 1 = 속)"""
    out = np.zeros(len(P))
    for i in prange(len(P)):
        w = 0.; p0, p1, p2 = P[i, 0], P[i, 1], P[i, 2]
        for t in range(len(T)):
            i0, i1, i2 = T[t, 0], T[t, 1], T[t, 2]
            ax, ay, az = V[i0, 0] - p0, V[i0, 1] - p1, V[i0, 2] - p2
            bx, by, bz = V[i1, 0] - p0, V[i1, 1] - p1, V[i1, 2] - p2
            cx, cy, cz = V[i2, 0] - p0, V[i2, 1] - p1, V[i2, 2] - p2
            la = np.sqrt(ax * ax + ay * ay + az * az); lb = np.sqrt(bx * bx + by * by + bz * bz); lc = np.sqrt(cx * cx + cy * cy + cz * cz)
            num = ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx)
            den = la * lb * lc + (ax * bx + ay * by + az * bz) * lc + (bx * cx + by * cy + bz * cz) * la + (cx * ax + cy * ay + cz * az) * lb
            w += np.arctan2(num, den)
        out[i] = abs(w) / (2 * np.pi)
    return out


wind = njit(_wind) if numba else _wind_np


class Body:
    def __init__(s, look):
        global PA_rig
        s.look = look; s.rig, s.M, s.A = PA.load(look); PA_rig = rig = s.rig; I = rig.IDX; s.m = s.M["meta"]; dom = PA.dominant(s.M); s.dom = dom
        legb = {I[l + str(x)] for l in PA.LEGS for x in range(3)}; ex = legb | {I["earL"], I["earR"]} | {I["tail%d" % k] for k in (1, 2, 3, 4)}
        for k, e in enumerate(getattr(rig, "EXTRA", [])):
            if e["k"] in ("ear", "toe") or e.get("g") in (4, 5): ex.add(rig.NJ + k)
        s.gr = np.array([v for v in range(0, len(dom), max(1, len(dom) // 400)) if dom[v] not in ex]); s.sq = min(.025, float(np.median(s.M["FL"][s.gr])) + .003)

        # 볼 앞: 입 너비 밖(가운데에서 입 길이 40% 너머)·입술 높이 둘레의 머리 살이 턱 관절에서 앞으로 나온 만큼 (쉬는 자세, 크기 1)
        V, jr = s.M["V"], rig.REST[I["jaw"]]; mp, ms = np.array(s.m["mouth"]), np.array(s.m["mouthS"]); L = mp[2] + ms[2] - jr[2]
        k = (dom == I["head"]) & (np.abs(V[:, 0]) > max(ms[0], .4 * L)) & (np.abs(V[:, 1] - mp[1]) < .012)
        s.cheek = float(np.percentile(V[k, 2], 98) - jr[2]) if k.any() else 0.

    def length(s, age):
        """선 몸길이 (엉덩이 끝 ~ 코끝, m) — 앱 PetBody.length 와 같게 그물에서"""
        rig = s.rig; I = rig.IDX; V = PA.skin(rig, s.M, s.A["stand"]["q"][0], s.A["stand"]["p"][0], age)[0]
        k = ~np.isin(s.dom, [I["tail%d" % i] for i in (1, 2, 3, 4)]); g = (rig.growth(age)["g"] if age else 1) * SIZE.get(s.look, 1)
        return float(np.ptp(V[k & (s.dom < rig.NJ), 2])) * g

    def sole(s, R, T, S, i, n):
        rig = s.rig; w = rig.PAW_FRONT if n < 2 else rig.PAW_HIND; e = rig.NJ + len(rig.EXTRA) - 4 + n; x = rig.EXTRA[-4 + n]
        if x.get("k") != "toe": return T[i] + R[i] @ (w * S[i])
        q = T[e] + R[e] @ ((rig.REST[i] + w - np.array(x["r"])) * S[e]); t = np.sin(np.clip(np.arctan2(R[i][1, 2], R[i][1, 1]), 0, np.pi / 2))
        q[1] = min(q[1], T[e][1] - (x["sd"] + (x["lay"] - x["sd"]) * t) * S[e][1]); return q

    def pose(s, clip, frac, age, it, sl=0.):
        """문 자세: 몸 동작 + 물기(carry) 겹침 + 물건만큼 벌린 턱. 반환 dict (실제 크기 m, 바닥 = 0)"""
        rig, I, A = s.rig, s.rig.IDX, s.A; C = A[clip]; k = int(frac * (C["n"] - 1)); q = C["q"][k].copy(); p = C["p"][k].copy()
        qc = A["carry"]["q"][-1]
        for j in ("neck", "head", "jaw", "earL", "earR"): q[I[j]] = rig.qmul(q[I[j]], qc[I[j]])
        g = (rig.growth(age)["g"] if age else 1) * SIZE.get(s.look, 1)
        R, T, S = rig.fk(q, p, age); jr = rig.REST[I["jaw"]]; mp, ms = np.array(s.m["mouth"]), np.array(s.m["mouthS"]); sh = S[I["head"]] * g
        Lm = max(.01, (mp[2] + ms[2] + .0016 - jr[2]) * sh[2]); lipY = (mp[1] - ms[1] * .5 - jr[1]) * sh[1]; corner = max(0, mp[2] - ms[2] - jr[2]) * sh[2]
        q[I["jaw"]] = rig.rx(jaw_for(it, sl, Lm, corner, s.cheek * sh[2], end_w(it, R[I["head"]]))); V, (R, T, S) = PA.skin(rig, s.M, q, p, age)
        pw = [s.sole(R, T, S, I[l + "2"], n) for n, l in enumerate(PA.LEGS)]
        lift = -min(min(x[1] for x in pw), V[s.gr, 1].min() + s.sq); up = np.array([0, lift, 0])
        hq = R[I["head"]]; fw = hq[:, 2]; jd = R[I["jaw"]][:, 2]; th = max(.05, np.arccos(np.clip(fw @ jd, -1, 1))); bis = (fw + jd) / np.linalg.norm(fw + jd)
        return dict(q=q, p=p, g=g, V=(V + up) * g, lift=lift, hq=hq, th=th, bis=bis, Lm=Lm, corner=corner, cheek=s.cheek * sh[2], apex=(T[I["jaw"]] + up) * g + hq[:, 1] * lipY)


def measure(b, it, clip, frac, age):
    if not lift(it, b.length(age)): return None
    sl = it["s0"]
    for _ in range(3):
        o = b.pose(clip, frac, age, it, sl)
        if not fits(it, o["Lm"]): return None
        *_, w = place(it, sl, o["apex"], o["bis"], o["hq"], o["Lm"], o["th"], o["corner"], o["cheek"], 0.)
        if abs(w - sl) < .002: break
        sl = w
    at, ori, _ = place(it, sl, o["apex"], o["bis"], o["hq"], o["Lm"], o["th"], o["corner"], o["cheek"], 0.)
    P = at + it["P"] @ ori.T; V, T = o["V"], b.M["T"]; I = b.rig.IDX; rel = P - o["apex"]; z = rel @ o["bis"]; x = rel @ o["hq"][:, 0]
    head = np.isin(b.dom, [I["head"]]); jaw = b.dom == I["jaw"]; zr = (V - o["apex"]) @ o["bis"]; xr = np.abs((V - o["apex"]) @ o["hq"][:, 0])
    lip = (zr > o["corner"] * .6) & (zr < o["Lm"] * 1.2) & (xr < o["Lm"])
    def gap(sel):
        q = V[sel & lip]; near = P[(z < o["Lm"] * 1.6) & (np.abs(x) < o["Lm"] * 1.5)]
        near = near[::len(near) // 800 + 1]; q = q[::len(q) // 2000 + 1]
        return 9. if not len(near) or not len(q) else float(np.sqrt(((near[:, None] - q[None]) ** 2).sum(2)).min())
    # 입꼬리 뒤 또는 입 둘레 밖에서 몸(다리 빼고) 속에 든 점
    out = np.nonzero((z < o["corner"] - .002) | (np.abs(x) > o["Lm"] * 1.2))[0]; pen = 0.
    if len(out):
        body = np.isin(b.dom, [I[n] for n in ("head", "jaw", "neck", "chest")])
        if len(out) > 200: out = out[::len(out) // 200 + 1]
        Vb = V[body][::2]; d2 = np.sqrt(((P[out][:, None] - Vb[None]) ** 2).sum(2).min(1)); c = out[d2 < .05]
        if len(c):
            w = wind(P[c], V, T) > .5; c = c[w]              # 속에 든 점에서 몸 겉(다리 포함)까지
            if len(c): pen = float(np.sqrt(((P[c][:, None] - V[None]) ** 2).sum(2).min(1)).max())
    return dict(up=gap(head), dn=gap(jaw), pen=pen, floor=max(0., -float(P[:, 1].min())), o=o, at=at, ori=ori, P=P)


def run(look):
    """한 종 전부 (pose_audit 가 CI 에서 부름) → 실패 글"""
    b = Body(look); bad = []
    for k in items():
        if b.rig.CAT and k in CAT_ROUND: continue
        it = spec(k)
        for age in (60, 120, None):
            for c in clips(b, k):
                r = measure(b, it, c.partition("@")[0], float(c.partition("@")[2] or 0), age)
                no = r and over(r)
                if no: bad.append(f"{look} {k} {age or '다큼'} {c} " + " ".join(f"{x}{r[x] * 1000:.0f}mm" for x in no))
    return bad


def clips(b, k):
    """실제로 문 채 있는 자세: 서기·걷기·앉기·엎드리기·흔들기, 엎드려 씹기(강아지 — 뼈·삑삑이·인형), 옆으로 누워 뒷발 차기(고양이). 그 밖은 앱이 내려놓음 (Hold.may)"""
    c = ["stand", "walk@.25", "walk@.75", "sit", "down", "shake_toy@.1", "shake_toy@.3"]
    if not b.rig.CAT and k in ("chewbone", "antler", "squeak", "blanky"): c.append("chew")
    if b.rig.CAT: c += ["side", "bunny_kick@.2", "bunny_kick@.5", "bunny_kick@.8"]
    return [x for x in c if x.partition("@")[0] in b.A]


def over(r):
    g = r["o"]["g"]; lim = dict(up=.004 * max(1, g), dn=.004 * max(1, g), pen=.003 + .004 * g, floor=.004)
    return [x for x in lim if r[x] > lim[x]]


def main():
    a = argparse.ArgumentParser(); a.add_argument("--looks"); a.add_argument("--items"); a.add_argument("--ages", default="60,120,a"); a.add_argument("--clips"); a.add_argument("--fail", action="store_true"); a.add_argument("-v", action="store_true")
    a.add_argument("--fixture"); a = a.parse_args()
    if a.fixture: return fixture(a.fixture)
    bad = n = skip = 0
    its = {k: spec(k) for k in (a.items.split(",") if a.items else items())}
    for lk in (a.looks.split(",") if a.looks else famload.LOOKS):
        b = Body(lk); print(lk, '볼 앞 %.1f 입꼬리 %.1f 입 끝 %.1f mm' % tuple(1000 * x for x in (lambda o: (o['cheek'], o['corner'], o['Lm']))(b.pose('stand', 0, None, its[next(iter(its))]))))
        for k, it in its.items():
            if b.rig.CAT and k in CAT_ROUND: continue
            w = dict(up=0, dn=0, pen=0, floor=0); at = dict(w); fail = []
            for ag in a.ages.split(","):
                age = None if ag == "a" else int(ag)
                for c in (a.clips.split(",") if a.clips else clips(b, k)):
                    nm, _, fr = c.partition("@")
                    if nm not in b.A: continue
                    r = measure(b, it, nm, float(fr or 0), age)
                    if r is None: skip += 1; continue
                    n += 1; no = over(r)
                    if no: bad += 1; fail.append(f"{ag}/{c} " + " ".join(f"{x}{r[x] * 1000:.0f}" for x in no))
                    for x in w:
                        if r[x] > w[x]: w[x] = r[x]; at[x] = f"{ag}/{c}"
            print(f"{lk:9s} {k:11s} 위턱 {w['up'] * 1000:4.1f} 아래턱 {w['dn'] * 1000:4.1f} 뚫음 {w['pen'] * 1000:4.1f} 바닥밑 {w['floor'] * 1000:4.1f}mm" + (f"  ✗{len(fail)}: " + " | ".join(fail if a.v else fail[:4]) if fail else ""))
    print(f"물기 검사: {n}가지 가운데 실패 {bad} (입·몸에 견줘 커서 물지 않음 {skip})")
    if a.fail and bad: sys.exit(1)


def fixture(path):
    """앱 셈(Hold.swift)이 이 파일과 같은지 볼 표본 — 종·물건·자세마다 넣은 값과 나온 값 (HoldTests)"""
    import json
    out = []; its = {k: spec(k) for k in ("blanky", "rope", "squeak", "ball", "rope_ring", "frisbee")}
    for lk in famload.LOOKS:
        b = Body(lk)
        for k, it in its.items():
            for age, c in ((None, "stand"), (120, "down"), (None, "chew"), (None, "side")):
                o = b.pose(c, 0, age, it, it["s0"]); f = lambda v: [round(float(x), 6) for x in np.ravel(v)]
                at, ori, w = place(it, it["s0"], o["apex"], o["bis"], o["hq"], o["Lm"], o["th"], o["corner"], o["cheek"], 0.)
                out.append(dict(item=k, look=lk, clip=c, apex=f(o["apex"]), bis=f(o["bis"]), hq=f(o["hq"]), m=f([o["th"], o["Lm"], o["corner"], o["cheek"]]), jaw=round(float(jaw_for(it, it["s0"], o["Lm"], o["corner"], o["cheek"], end_w(it, o["hq"]))), 5), at=f(at), ori=f(ori), want=round(float(w), 5)))
    json.dump(out, open(path, "w"), separators=(",", ":")); print(len(out), "표본", path)


if __name__ == "__main__": main()
