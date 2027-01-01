"""몸 파일(meta)에 고양이 눈·코 모양 값 써 넣기 (0.14.90) — 앱(DogSkin.buildFace·setEyeAge)이 값이 있을 때만 씀, 없으면 전과 같음.
· iris     {r, c, y}: 가운데 0 ~ 가장자리 1 자리마다 다 자란 빛(c)·새끼 빛(y, 없으면 c). sRGB 0~1. eyeRGB 는 도구·예비용으로 남겨 둠
· irisGlow 홍채 스스로 밝기 0~.02 (앱이 .02 에서 자름 — .08 은 어두운 방에서 눈이 희게 보였음)
· pupil    [가로, 세로, 앞뒤] 반지름 (눈알 반지름 eyeR 비). 기본 [.30, .62, .16]
· noseMesh {p, n, t, holes}: 작은 둥근 역삼각형 코 (쉬는 자세 좌표). 빛깔은 noseRGB (콧구멍은 그 .45 배)
쓰기 (몸 만들기 도구 안에서):  import face_parts as FP
    FP.iris(m, [0, .3, .7, 1], [(…), …], young=[…]); FP.pupil(m, .27, .46); m['noseRGB'] = […]; FP.nose(m, V, w=4.6, h=3.7, d=3.0)"""
import numpy as np
import eyelids as EL
mm = 1e-3


def iris(m, r, c, young=None, glow=0.):
    if glow: m['irisGlow'] = float(glow)
    m['iris'] = dict(r=[float(x) for x in r], c=[[float(v) for v in q] for q in c], y=[[float(v) for v in q] for q in (young or c)])


def iris_round(m, r, flat=False):
    """0.15.0 둥근 홍채 (몸 파일 iris.round = [가로, 세로, 앞뒤] 배): 눈알을 눌러 아몬드로 만들어도 홍채는 눈동자를 가운데로 한 반지름 r mm 의 원 — 그림 자리 r = |정면에서 본 (눈알 자리 − 눈동자 자리) · round|. 앱 DogSkin.irisMesh 와 같은 셈"""
    es = np.array([.92, .9, .92]) * np.array(m['eyeShape'][:3]); m['iris']['round'] = [round(float(a), 5) for a in es * m['eyeR'] * 1e3 / r][:2 if flat else 3]      # flat: 눈알 평면에서 잼 (타샤)


def pupil(m, w, h, d=.16): m['pupil'] = [w, h, d]


def nose(m, V, w=4.6, h=3.7, d=3.0, out=1.3, hole=1.05):
    """둥근 역삼각형 코를 얼굴 겉에 앉힘. w·h: 반너비·반높이, d: 볼록한 깊이, out: 얼굴 겉에서 나온 만큼, hole: 콧구멍 반너비 (모두 mm).
    V: 몸 점들 (쉬는 자세) — m['nose'] 높이에서 가운데 얼굴 겉을 잼"""
    c = np.array(m['nose'], float); k = (np.abs(V[:, 0]) < .003) & (np.abs(V[:, 1] - c[1]) < .0025) & (V[:, 2] > c[2] - .02); c[2] = V[k, 2].max(); U, S = 9, 26

    def pt(r, t):
        x, y = np.cos(t), np.sin(t); wd = 1 - .52 * EL.ss(-y, -.25, 1.); X = w * wd * np.sign(x) * abs(x) ** .85; Y = h * y * (.72 if y > 0 else 1.05) - .10 * h * (1 - abs(x)) * max(y, 0)
        return [X * r, Y * r + .3, d * max(0., 1 - r ** 2.6) ** .5]
    P = np.array([pt(i / U, 2 * np.pi * j / S) for i in range(U + 1) for j in range(S)]); T = []
    for i in range(U):
        for j in range(S):
            p, q = i * S + j, i * S + (j + 1) % S; T += ([(p, p + S, q + S), (p, q + S, q)] if i else [(p, p + S, q + S)])
    X = c + P * mm; X[:, 2] += (out - d) * mm; n = EL._vnormals(X, np.array(T)); r = lambda a, k: [round(float(v), k) for v in np.asarray(a).ravel()]; z = c[2] + (out - .85) * mm
    m['noseMesh'] = dict(p=r(X, 6), n=r(n, 4), t=[int(v) for v in np.ravel(T)], holes=[r((c[0] + s * .435 * w * mm, c[1] - .20 * h * mm, z, hole * mm, .6 * hole * mm, .7 * hole * mm), 6) for s in (1, -1)])
