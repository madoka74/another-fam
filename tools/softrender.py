"""헤드리스 크롬 없이 그려 보기 (0.14.15, 도구 전용): preview.export 가 쓴 자료(PV/data/<이름>.json·.pos·.nrm)를
numba 로 짠 작은 소프트웨어 래스터라이저로 그림. preview.shot 과 같은 인자·같은 빛깔 식(말티즈·코카·고양이 구역 물듦·샴 포인트)
— 이 컨테이너엔 크롬이 없어서 만듦. 앱 화면과 똑같지는 않지만(빛·털 반짝임 다름) 몸 모양·자세·빛깔을 보기엔 충분.

쓰기:  import preview, softrender; softrender.patch()   # preview.shot 을 이것으로
       또는 softrender.shot([...], out, ...)
alpha=True 면 바탕을 투명하게 (보금자리 카드 그림, PortraitBuild)."""
import os, json, math
import numpy as np
import numba
from PIL import Image
import eyelids as EL

PV = '/home/claude/prev'
_Z2 = np.zeros((1, 2)); _Z3 = np.zeros((1, 1, 3))


@numba.njit(cache=True)
def _raster(P, N, UV, TRI, ALB, texh, texc, th, zb, cb, W, H, use_tex, Ldir, amb, dif, UV1, ATL, use_atl, fac):
    tw = texh.shape[1]; tht = texh.shape[0]
    for t in range(TRI.shape[0]):
        i0 = TRI[t, 0]; i1 = TRI[t, 1]; i2 = TRI[t, 2]
        x0 = P[i0, 0]; y0 = P[i0, 1]; z0 = P[i0, 2]
        x1 = P[i1, 0]; y1 = P[i1, 1]; z1 = P[i1, 2]
        x2 = P[i2, 0]; y2 = P[i2, 1]; z2 = P[i2, 2]
        if z0 <= 0 or z1 <= 0 or z2 <= 0:
            continue
        area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if abs(area) < 1e-9:
            continue
        mnx = max(0, int(math.floor(min(x0, min(x1, x2)))))
        mxx = min(W - 1, int(math.ceil(max(x0, max(x1, x2)))))
        mny = max(0, int(math.floor(min(y0, min(y1, y2)))))
        mxy = min(H - 1, int(math.ceil(max(y0, max(y1, y2)))))
        for y in range(mny, mxy + 1):
            py = y + 0.5
            for x in range(mnx, mxx + 1):
                px = x + 0.5
                w0 = ((x1 - px) * (y2 - py) - (x2 - px) * (y1 - py)) / area
                w1 = ((x2 - px) * (y0 - py) - (x0 - px) * (y2 - py)) / area
                w2 = 1.0 - w0 - w1
                if w0 < 0 or w1 < 0 or w2 < 0:
                    continue
                z = w0 * z0 + w1 * z1 + w2 * z2
                if z >= zb[y, x]:
                    continue
                tr = 1.0; tg = 1.0; tb = 1.0
                if use_tex:
                    u = w0 * UV[i0, 0] + w1 * UV[i1, 0] + w2 * UV[i2, 0]
                    v = w0 * UV[i0, 1] + w1 * UV[i1, 1] + w2 * UV[i2, 1]
                    tx = int(math.floor(u * tw)) % tw
                    ty = int(math.floor((1.0 - v) * tht)) % tht
                    if texh[ty, tx] < th:
                        continue
                    tr = texc[ty, tx, 0]; tg = texc[ty, tx, 1]; tb = texc[ty, tx, 2]
                ar = ALB[t, 0]; ag = ALB[t, 1]; ab = ALB[t, 2]
                if ar < 0:                    # 그림 대신 구역 빛 (입 안·입술 — 앱도 그림 재질 앞에서 고름)
                    ar = -ar; ag = -ag; ab = -ab
                elif use_atl:
                    u1 = w0 * UV1[i0, 0] + w1 * UV1[i1, 0] + w2 * UV1[i2, 0]
                    v1 = w0 * UV1[i0, 1] + w1 * UV1[i1, 1] + w2 * UV1[i2, 1]
                    aw = ATL.shape[1]; ah = ATL.shape[0]
                    ax = min(aw - 1, max(0, int((u1 % 1.0) * aw))); ay = min(ah - 1, max(0, int(((1.0 - v1) % 1.0) * ah)))
                    ar = ATL[ay, ax, 0] * fac; ag = ATL[ay, ax, 1] * fac; ab = ATL[ay, ax, 2] * fac
                nx = w0 * N[i0, 0] + w1 * N[i1, 0] + w2 * N[i2, 0]
                ny = w0 * N[i0, 1] + w1 * N[i1, 1] + w2 * N[i2, 1]
                nz = w0 * N[i0, 2] + w1 * N[i1, 2] + w2 * N[i2, 2]
                nl = math.sqrt(nx * nx + ny * ny + nz * nz) + 1e-9
                nx /= nl; ny /= nl; nz /= nl
                ld = nx * Ldir[0] + ny * Ldir[1] + nz * Ldir[2]
                if ld < 0: ld = 0.0
                hemi = 0.5 + 0.5 * ny
                sh = amb * (0.55 + 0.45 * hemi) + dif * ld
                zb[y, x] = z
                cb[y, x, 0] = ar * tr * sh
                cb[y, x, 1] = ag * tg * sh
                cb[y, x, 2] = ab * tb * sh


def _sphere(c, r, sc=(1, 1, 1), n=18):
    us = np.linspace(0, np.pi, n); vs = np.linspace(0, 2 * np.pi, 2 * n)
    U, V = np.meshgrid(us, vs, indexing='ij')
    nrm = np.stack([np.sin(U) * np.cos(V), np.cos(U), np.sin(U) * np.sin(V)], -1).reshape(-1, 3)
    p = np.asarray(c) + nrm * r * np.asarray(sc)
    nn = nrm / np.asarray(sc); nn /= np.linalg.norm(nn, axis=1, keepdims=True)
    tri = []
    for i in range(n - 1):
        for j in range(2 * n - 1):
            a = i * 2 * n + j; b = a + 1; c2 = a + 2 * n; d = c2 + 1
            tri += [(a, c2, b), (b, c2, d)]
    return p, nn, np.array(tri, dtype=np.int64)


def _srgb(c):
    return np.asarray(c, dtype=np.float64)


# 앱 DogSkin 과 같은 식의 바깥 겹 빛깔 (preview.HTML 을 옮김)
TS = [2, .70, .60, .50, 2]; TL = .30; TC = [[0, 0, 0], [.86, .82, .77], [.79, .75, .70], [.70, .66, .61], [0, 0, 0]]


def cat_color(t, z, dk):
    w = np.array([.80 + .18 * t, .76 + .21 * t, .71 + .24 * t])
    if z == 4 or t < TS[z] - .04 * dk: return w
    u = min(1, (t - TS[z] + .04 * dk) / TL)
    c = np.array(TC[z]) * (1 - .12 * dk)
    return w + (c - w) * u


def shot(names, out, az=35, el=12, d=0.75, cols=None, w=1400, h=700, cy=0.15, fit=False, sk=False, cz=0.0, ss=2, alpha=False, fov=30, bg=(0.54, 0.56, 0.59), floor=True):
    md = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model')
    cols = cols or len(names)
    rows = (len(names) + cols - 1) // cols
    W, H = w * ss, h * ss
    cw, ch = W // cols, H // rows
    img = np.zeros((H, W, 4))
    for i, nm in enumerate(names):
        name, _, azo = nm.partition('@')
        J = json.load(open(f'{PV}/data/{name}.json'))
        pre = J.get('fur', 'cat_fur' if J.get('cat') else ('cocker_fur' if J.get('cocker') else 'fur'))
        ci = np.asarray(Image.open(os.path.join(md, pre + '_c.png')).convert('RGB'), dtype=np.float64) / 255
        hi = np.asarray(Image.open(os.path.join(md, pre + '_h.png')).convert('L'), dtype=np.float64) / 255
        nsh, nv = J['nsh'], J['nv']
        pos = np.fromfile(f'{PV}/data/{name}.pos', '<f4').reshape(nsh, nv, 3).astype(np.float64)
        nrm = np.fromfile(f'{PV}/data/{name}.nrm', '<f4').reshape(nv, 3).astype(np.float64)
        uv = np.fromfile(f'{PV}/data/uv.bin', '<f4').reshape(nv, 2).astype(np.float64)
        tri = np.fromfile(f'{PV}/data/tri.bin', '<u4').reshape(-1, 3).astype(np.int64)
        g = J['g']
        a = math.radians(az + float(azo or 0)); e = math.radians(el)
        cyy = cy * g; dd = d * (g if fit else 1); czz = cz * g
        cam = np.array([math.sin(a) * math.cos(e) * dd, cyy + math.sin(e) * dd, czz + math.cos(a) * math.cos(e) * dd])
        tgt = np.array([0, cyy, czz])
        fwd = tgt - cam; fwd /= np.linalg.norm(fwd)
        rt = np.cross(fwd, [0, 1, 0]); rt /= np.linalg.norm(rt)
        up = np.cross(rt, fwd)
        f = 0.5 * ch / math.tan(math.radians(fov) / 2)

        def proj(p):
            q = (p - cam)
            x = q @ rt; y = q @ up; z = q @ fwd
            return np.stack([cw / 2 + f * x / np.maximum(z, 1e-6), ch / 2 - f * y / np.maximum(z, 1e-6), z], -1)

        zb = np.full((ch, cw), np.inf); cb = np.zeros((ch, cw, 3))
        cb[:] = bg
        L = np.array([1, 2, 1.5]) / np.linalg.norm([1, 2, 1.5])
        amb, dif = 0.62, 0.62
        # 바닥
        if floor and not alpha:
            # 0.14.49 바닥을 6cm 칸으로 잘게 — 큰 사각형 둘이면 카메라 뒤로 간 꼭짓점 하나 때문에 바닥이 통째로 안 그려져, 발이 바닥에 묻히는 것이 그림에서 안 보였음
            gx = np.linspace(-1.5, 1.5, 51); GX, GZ = np.meshgrid(gx, gx, indexing='ij')
            fl = np.stack([GX.ravel(), np.zeros(GX.size), GZ.ravel()], 1)
            q0 = (np.arange(50)[:, None] * 51 + np.arange(50)).ravel()
            ft = np.concatenate([np.stack([q0, q0 + 51, q0 + 1], 1), np.stack([q0 + 1, q0 + 51, q0 + 52], 1)]).astype(np.int64)
            _raster(proj(fl), np.tile([0, 1., 0], (len(fl), 1)), np.zeros((len(fl), 2)), ft,
                    np.tile([.60, .56, .50], (len(ft), 1)), hi, ci, 0., zb, cb, cw, ch, False, L, amb, dif, _Z2, _Z3, False, 1.0)
        zones = J.get('zones')
        # 0.14.40 빛깔 그림 (몸 파일에 uv1·paint 가 있으면): 다 자란·새끼 그림을 나이(dark)로 섞고 겹마다 뿌리 그늘
        use_atl = bool(J.get('paint')) and os.path.exists(f'{PV}/data/uv1.bin')
        if use_atl:
            uv1 = np.fromfile(f'{PV}/data/uv1.bin', '<f4').reshape(nv, 2).astype(np.float64)
            if os.environ.get('AF_UV0PAINT'): uv1 = uv.copy()          # 진단: 그림을 uv0 으로 읽으면
            if os.environ.get('AF_FLIPV'): uv1 = uv1.copy(); uv1[:, 1] = 1 - uv1[:, 1]   # 진단: 세로 뒤집힘이면
            pa = np.asarray(Image.open(os.path.join(md, J['paint'] + '.png')).convert('RGB'), dtype=np.float64) / 255
            yp = os.path.join(md, J['paint'] + '_young.png'); py = np.asarray(Image.open(yp).convert('RGB'), dtype=np.float64) / 255 if os.path.exists(yp) else pa      # 새끼 그림이 없는 몸(개)은 한 장
            dk = J.get('dark', 0); atl = pa * (1 - dk) + py * dk
        else:
            uv1 = np.zeros((nv, 2)); atl = _Z3
        rk = J.get('rootK', .85)
        for k in range(1 if os.environ.get('AF_SKIN') else nsh):      # AF_SKIN=1: 맨살(털 없이)만 — 꼴 보기용
            t = k / (nsh - 1)
            th = 0. if k == 0 else min(0.95, 0.08 + 0.84 * t * t)      # 0.14.91 앱 DogSkin.cutoff 와 같은 문턱 — 전 식(.14 + .84 t)은 바깥 겹 가닥이 앱의 1/3~1/8 이라 앱의 뻣뻣하고 굵은 털이 그림에서 안 보였음
            P = proj(pos[k] * g)
            alb = np.zeros((len(tri), 3))
            if zones and 'zcol' in J:                 # 0.14.18: 몸 파일 빛깔 값이 있으면 종류와 상관없이 (샴·닥스훈트)
                o = 0
                for z, nz in enumerate(zones):
                    alb[o:o + nz] = J['zcol'][z][k]
                    o += nz
            elif J.get('cat') and zones:
                o = 0
                for z, nz in enumerate(zones):
                    if z < 5: alb[o:o + nz] = J['zcol'][z][k] if 'zcol' in J else cat_color(t, z, J.get('dark', 0))
                    o += nz
            elif J.get('cocker') and zones:
                ZC = [[.94, .80, .58], [.90, .70, .44], [.82, .52, .25]]; fct = 0.82 + 0.18 * t; o = 0
                for z in range(3):
                    alb[o:o + zones[z]] = np.array(ZC[z]) * fct; o += zones[z]
            else:
                alb[:] = [0.80 + 0.20 * t, 0.75 + 0.24 * t, 0.70 + 0.27 * t]
            if J.get('zoneShade') and zones:                     # 0.14.42 입 둘레 구역: 본래 구역 빛깔을 입술 빛 쪽으로 (앱 DogSkin.mats 와 같은 식)
                starts = np.concatenate([[0], np.cumsum(zones)]).astype(int)
                lipc = np.array(J.get('lipRGB', [.12, .09, .08]))
                lidc = np.array(J.get('lidRGB', [.09, .07, .06]))
                for e in J['zoneShade']:
                    zz, bz, am = e[:3]
                    if zz >= len(zones) or zones[zz] == 0: continue
                    if J.get('cat') and 'zcol' not in J: bc = np.array(cat_color(t, bz, J.get('dark', 0)))
                    elif J.get('cocker') and 'zcol' not in J: bc = np.array([[.94, .80, .58], [.90, .70, .44], [.82, .52, .25]][bz]) * (0.82 + 0.18 * t)
                    elif 'zcol' in J: bc = np.array(J['zcol'][bz][k])
                    else: bc = np.array([0.80 + 0.20 * t, 0.75 + 0.24 * t, 0.70 + 0.27 * t])
                    tc = lidc if len(e) > 3 and e[3] == 1 else lipc          # 0.14.46 끝이 1 이면 눈꺼풀 가장자리 띠 (lidRGB)
                    alb[starts[zz]:starts[zz + 1]] = bc + (tc - bc) * am
            mz = J.get('mouthZone')
            if mz is not None and zones and mz < len(zones):            # 0.14.40 입 안 살빛 (앱 DogSkin 과 같은 빛, 털 없음)
                o = int(sum(zones[:mz])); alb[o:o + zones[mz]] = [-0.80, -0.50, -0.52]
            tk = tri
            if k > 0 and mz is not None and zones and mz < len(zones):  # 0.14.49 앱처럼 입 안 살은 맨살 겹만
                keep = np.ones(len(tri), bool); keep[o:o + zones[mz]] = False; tk = tri[keep]; alb = alb[keep]
            _raster(P, nrm, uv, tk, alb, hi, ci, th, zb, cb, cw, ch, True, L, amb, dif, uv1, atl, use_atl, (rk + (1 - rk) * t))
        # 눈·코 (preview 와 같은 꼴, 단순하게)
        parts = []
        cat = bool(J.get('cat'))
        eyecol = J.get("eyecol") or ([.42, .60, .74] if cat else ([.11, .06, .03] if J.get('cocker') else [.04, .03, .02]))
        for ei, ep in enumerate(J['eyes']):
            ep = np.array(ep) * g
            if cat:
                # 0.14.40c 앱 DogSkin.buildFace 와 같은 고양이 눈: 1.2mm 안, 받침 크기 (.92,.9,.92)×eyeShape, 받침 돌림 ry(s·.10)·rz(s·eyeTilt),
                # 홍채 = 반지름 R 의 공을 z 로 0.6, 동공 = z R·.52 에 (.30,.44,.16)R, 테 = z −.32R 에 1.13R 공 z 0.6
                sgn = 1 if ep[0] > 0 else -1
                R0 = J['eyeR'] * g; es3 = np.array([.92, .9, .92]) * np.array(J.get('eyeShape') or [1, 1, 1])
                a1, a2, a3 = sgn * J.get('eyeYaw', .10), sgn * J.get('eyeTilt', 0), J.get('eyePitch', 0.)      # 0.14.67 옆·위 기울기 (몸 파일 eyeYaw·eyePitch)
                Ry = np.array([[np.cos(a1), 0, np.sin(a1)], [0, 1, 0], [-np.sin(a1), 0, np.cos(a1)]])
                Rz = np.array([[np.cos(a2), -np.sin(a2), 0], [np.sin(a2), np.cos(a2), 0], [0, 0, 1]])
                Rx = np.array([[1, 0, 0], [0, np.cos(a3), np.sin(a3)], [0, -np.sin(a3), np.cos(a3)]])
                Mx = Ry @ Rx @ Rz @ np.diag(es3)
                if J.get('eyeSc'):                                  # 0.14.46 앱처럼 머리 뼈 크기(앞뒤 따로)와 돌림을 따름
                    Hr = np.array(J['headR']); Mx = Hr @ np.diag(J['eyeSc']) @ Mx
                c0 = ep + [0, 0, -.0012 * g]
                # 0.14.46 앱과 같게: 눈 뒤 검은 테 공은 뺌(눈꺼풀 가장자리 띠가 테), 동공 세로 .62
                for off, rad, scl, col in (((0, 0, 0), R0, (1, 1, .6), eyecol),
                                           ((0, 0, R0 * .52), 1., tuple(R0 * q for q in (J.get('pupil') or (.30, .62, .16))), [float(os.environ.get("AF_PUPR", ".02")), .02, .02])):
                    p0, n0, tr0 = _sphere([0, 0, 0], rad, scl)
                    Gz = EL.gaze(J.get('eyeGaze', [0, 0]), sgn) if off[2] else np.eye(3)      # 0.14.67 눈동자는 정면으로 되돌림
                    pw = c0 + (p0 + np.array(off)) @ (Mx @ Gz).T
                    nw = n0 @ np.linalg.inv(Mx @ Gz); nw /= np.linalg.norm(nw, axis=1, keepdims=True)
                    parts.append((pw, nw, tr0, col))
                continue
            op = J.get('open', 1); op = max(.12, op if op is not None else 1)
            es = .92 if cat else (.74 if J.get('cocker') else .86)      # 0.14.40c 앱(DogSkin eyeS)과 같게 — 코카 .74 (전 1 이라 렌더 눈이 앱보다 컸음)
            r = J['eyeR'] * g * es
            if J.get('eyeSc'):                                      # 0.14.46 앱처럼 머리 뼈 크기(앞뒤 따로)와 돌림을 따름
                Hr = np.array(J['headR']); Mx = Hr @ np.diag(J['eyeSc'])
                p0, n0, tr0 = _sphere([0, 0, 0], r, (1, 1, 1))
                nw = n0 @ np.linalg.inv(Mx); nw /= np.linalg.norm(nw, axis=1, keepdims=True)
                parts.append((ep + p0 @ Mx.T, nw, tr0, eyecol)); continue
            parts.append((*_sphere(ep, r, (1, 1, 1)), eyecol))      # 0.14.46 앱과 같게: 개 눈은 공 (전 그림기는 앞뒤 .6 — 앱보다 덜 튀어나옴), 검은 테 공 뺌
            if cat:
                parts.append((*_sphere(ep + [0, 0, r * .52], r, (.30, .44 * op, .16)), [.02, .02, .02]))
        ns = J['noseS'] * g
        if J.get('noseMeshW'):         # 0.14.90 몸 파일의 코 그물 (앱 DogSkin.buildFace 와 같은 자리). 0.14.98 개도, 콧구멍은 그물에 파인 구멍(s)
            import nose_mesh as NM
            nw_ = J['noseMeshW']; nc_ = J.get('nosecol', [.85, .55, .58]) if cat else NM.DOG
            for p0, n0, tr0, c0, _, _ in NM.shade(nw_, nc_): parts.append((p0 * g, n0, tr0.astype(np.int64), c0))
            for hc, hr, hR in nw_['holes']:
                p0, n0, tr0 = _sphere([0, 0, 0], 1, hr); hR = np.array(hR); parts.append(((np.array(hc) + p0 @ hR.T) * g, n0 @ hR.T, tr0, [q * .45 for q in nc_] if cat else [.004] * 3))
        elif cat:
            parts.append((*_sphere(np.array(J['nose']) * g + [0, .0015 * ns, 0], 1, (.0068 * ns, .0032 * ns, .0034 * ns)), J.get('nosecol', [.85, .55, .58])))
        else:
            nd = J.get('noseDims') or [.0125, .0095, .0085]       # 0.14.18: 몸 파일 noseS (앱과 같은 코 크기)
            parts.append((*_sphere(np.array(J['nose']) * g, 1, (nd[0] * ns, nd[1] * ns, nd[2] * ns)), [.06, .055, .055]))
        if J.get('whisk'):                     # 0.14.42 수염 (머리 뼈를 따라 — preview 가 머리 돌림·자리를 넘김)
            wp, wn, wt = whisker_mesh(J['whisk']['pad'], J['whisk']['len'], J['whisk'].get('thin', 1.))
            Rh = np.array(J['whisk']['R']); Th = np.array(J['whisk']['T']); Sh = np.array(J['whisk']['S']); Hr = np.array(J['whisk']['hr'])
            # 0.14.44 앱과 같게: 어린 팸은 머리 배율의 제곱근만큼 수염을 패드 둘레로 줄임 (DogSkin whiskerEnts)
            pad = np.array(J['whisk']['pad']); side = np.where(wp[:, :1] > 0, 1., -1.)
            o = np.concatenate([side * pad[0], np.full((len(wp), 1), pad[1]), np.full((len(wp), 1), pad[2])], 1)
            wp = o + (wp - o) / np.sqrt(max(.6, float(np.ravel(Sh)[0])))
            pw = (Th + ((wp - Hr) * Sh) @ Rh.T) * g; nw = wn @ Rh.T
            parts.append((pw, nw, wt, J['whisk']['rgb']))
        for c0, rr, M0, col in J.get('mouthParts', []):
            p0, n0, tr0 = _sphere([0, 0, 0], 1, rr)
            M0 = np.array(M0)
            parts.append((np.array(c0) * g + p0 @ M0.T * g, n0 @ M0.T, tr0, col))
        if J.get('tongueMesh'):                # 0.14.87 휘는 혀 (tools/tongue.py)
            tm = J['tongueMesh']; parts.append((np.array(tm['P']) * g, np.array(tm['N']), np.array(tm['T'], dtype=np.int64), tm['col']))
        for p, n, tr, col in parts:
            _raster(proj(p), n, np.zeros((len(p), 2)), tr, (np.asarray(col, float) if np.ndim(col) == 2 else np.tile(col, (len(tr), 1))), hi, ci, 0., zb, cb, cw, ch, False, L, amb, dif + .2, _Z2, _Z3, False, 1.0)
        x0 = (i % cols) * cw; y0 = (i // cols) * ch
        img[y0:y0 + ch, x0:x0 + cw, :3] = cb
        img[y0:y0 + ch, x0:x0 + cw, 3] = np.isfinite(zb)
    # 밝기 → sRGB 비슷하게, 줄여서 부드럽게
    rgb = np.clip(img[..., :3], 0, 1)
    if alpha:
        a = img[..., 3:4]
        out_a = np.concatenate([rgb * a, a], -1)
        im = Image.fromarray((out_a * 255).astype(np.uint8), 'RGBA').resize((w, h), Image.LANCZOS)
        arr = np.asarray(im).astype(np.float64)
        al = arr[..., 3:4] / 255
        arr[..., :3] = np.where(al > 0, arr[..., :3] / np.maximum(al, 1e-6), 0)
        Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), 'RGBA').save(out)
    else:
        Image.fromarray((rgb * 255).astype(np.uint8)).resize((w, h), Image.LANCZOS).save(out)
    return out


def whisker_lines(pad, ln, s):
    """0.14.42 수염 선 — 앱 DogSkin.whiskerLines 와 같은 식"""
    el = [.35, .08, -.22]; rowY = [.0021, 0, -.0021]; rowL = [.85, 1.0, .9]
    out = []
    for r in range(3):
        for c in range(4):
            az = .85 + .4 * c / 3
            root = np.array([s * pad[0] - s * .0007 * c, pad[1] + rowY[r], pad[2] + .0030 - .0020 * c])
            d = np.array([s * np.sin(az) * np.cos(el[r]), np.sin(el[r]), np.cos(az) * np.cos(el[r])])
            L = ln * rowL[r] * (1 - .05 * c)
            t = np.linspace(0, 1, 7)[:, None]
            out.append(root + d * (L * t) + np.array([0, -.26, -.08]) * L * t * t)
    return out


def whisker_mesh(pad, ln, thin=1.):
    P = []; N = []; T = []
    for s in (1, -1):
        for line in whisker_lines(pad, ln, s):
            b = len(P)
            for k, p in enumerate(line):
                tg = line[min(k + 1, 6)] - line[max(k - 1, 0)]; tg /= np.linalg.norm(tg)
                u = np.cross(tg, [0, 1, 0]); u /= np.linalg.norm(u); v = np.cross(tg, u)
                rad = (.00020 * (1 - k / 6) + .00004) * thin
                for a in range(3):
                    n = u * np.cos(a * 2 * np.pi / 3) + v * np.sin(a * 2 * np.pi / 3)
                    P.append(p + n * rad); N.append(n)
            for k in range(6):
                for a in range(3):
                    a0 = b + k * 3 + a; a1 = b + k * 3 + (a + 1) % 3
                    T += [[a0, a0 + 3, a1], [a1, a0 + 3, a1 + 3], [a1, a0 + 3, a0], [a1 + 3, a0 + 3, a1]]
    return np.array(P), np.array(N), np.array(T, dtype=np.int64)


def patch():
    import preview
    preview.shot = shot
