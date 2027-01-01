#!/usr/bin/env python3
"""보금자리 카드 그림 만들기 (0.14.15) → ios/AnotherFam/Model/portrait_<종 id>.png
다 자란 몸(.bin 과 같은 몸·털 겹)을 선 자세로, 비스듬히 앞에서 본 모습을 바탕 없이(투명) 한 장으로 미리 그려 둠.
전엔 카드마다 공간 속 팸과 같은 3D 몸(털 겹 18장)을 RealityView 로 띄워, 비전에선 창 밖으로 튀어나와 엉뚱한 자리·크기로 보이고
(페르시안은 털 덩어리만), 보금자리를 열 때마다 몸 세 개를 새로 지어 느렸음 (형선님 1번).
새 종: 아래 BREEDS 에 한 줄 (종 id, dog_anim 인자) — 그 종의 _..._cache.npz(만들기 도구가 씀)가 있어야 함.
사용: python3 tools/portraits.py            (모든 종)
      python3 tools/portraits.py maltese    (하나만)
      python3 tools/portraits.py --check    (CI: 그림이 지금 몸 파일로 그린 것인지 — 아니면 실패)
0.14.36 (형선님 12/22 '얼굴과 외형을 수정했는데 보금자리 이미지는 예전 모습 그대로'): 몸 파일(.bin)을 고쳐도 그림을 다시 그리지 않아
보금자리 카드가 예전 몸이었음. 그림에 그린 때 몸 파일의 지문(sha256)을 적어 두고(PNG 글 칸 'model-sha'), ios.yml spec 일이 --check 로
지금 몸 파일과 견줌 — 몸을 바꾸고 그림을 다시 그리지 않으면 빌드가 멈춤."""
import os, sys, subprocess
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'ios', 'AnotherFam', 'Model')
# 종 id (Sim.swift Breeds.all) → dog_anim.py 인자 (뼈대·움직임 고르기)
BREEDS = {"maltese": [], "cocker": ["--cocker"], "persian_chinchilla": ["--cat"], "siamese": ["--siamese"], "dachshund": ["--dachshund"], "bengal": ["--bengal"]}
# 종 id → 몸 파일 (Model/<모양>.bin — 그림이 따라야 하는 것)
MODEL = {"maltese": "dog", "cocker": "cocker", "persian_chinchilla": "cat", "siamese": "siamese", "dachshund": "dachshund", "bengal": "bengal"}


def model_sha(bid):
    import hashlib
    with open(os.path.join(OUT, MODEL[bid] + '.bin'), 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


def pink(fn):
    """입 안 분홍처럼 보이는 불투명한 화소 수 — 선 자세(입 다묾)에선 고양이 코(열두엇)뿐이어야 함"""
    from PIL import Image
    a = np.asarray(Image.open(fn).convert('RGBA')).astype(float); r, g, b, al = (a[..., i] for i in range(4))
    return int(((al > 200) & (r > 90) & (r > 1.25 * g) & (b > .95 * g)).sum())


PINK_MAX = {"persian_chinchilla": 20, "siamese": 20, "bengal": 20}         # 고양이 코 몫. 개는 5 (0.14.59 — 얼룩졌던 그림: 말티즈 15 · 페르시안 33 · 코카 189 · 닥스 481)


def check():
    from PIL import Image
    bad = []
    for bid in BREEDS:
        fn = os.path.join(OUT, f'portrait_{bid}.png'); n = pink(fn) if os.path.exists(fn) else 0
        if n > PINK_MAX.get(bid, 5):
            bad.append(bid); print(f"PORTRAIT 보금자리 그림에 분홍 얼룩: portrait_{bid}.png 분홍 {n}화소")
    for bid in BREEDS:
        fn = os.path.join(OUT, f'portrait_{bid}.png')
        got = Image.open(fn).text.get('model-sha', '') if os.path.exists(fn) else ''
        if got != model_sha(bid):
            bad.append(bid)
            print(f"PORTRAIT 보금자리 그림이 지금 몸과 다름: portrait_{bid}.png — python3 tools/portraits.py {bid} 로 다시 그리기")
    print("PORTRAIT", "통과" if not bad else f"실패 {len(set(bad))}종")
    return not bad
# 카드 그림 칸 (HomeView AdoptTab: 212×92pt) 의 2배 픽셀
W, H = 424, 184


def one(bid):
    sys.argv = [sys.argv[0]] + BREEDS[bid]
    sys.path.insert(0, HERE)
    # 0.14.59: 그릴 몸 자료(_<모양>_cache.npz)를 늘 지금 몸 파일에서 새로 만듦 — 옛 자료와 새 몸 파일의 구역 번호가 어긋나 입 안 분홍이 다리·가슴에 칠해졌음 (415~418)
    import famload
    famload.setenv(MODEL[bid]); famload.write_cache(MODEL[bid])
    from PIL import Image
    if famload.model(MODEL[bid])['meta'].get('furVol'):          # 0.14.91 가는 털(투명 섞기)로 그리는 종
        if MODEL[bid] in ('dog', 'cocker'): os.environ['LK'] = MODEL[bid]; import dogrender as SR          # 0.14.96 강아지 눈·코·크기
        else: import shellrender as SR
        return card(bid, SR.cut(SR.Model(os.path.join(HERE, '..')), 'stand', 0, 1000, az=52, el=11, d=1.05, w=1000, h=800, at=[0, .14, 0], ss=3, fov=24))
    import dog_anim as A
    import preview, softrender
    p, q, e = A.frame("stand", 0)
    preview.export('portrait', q, p, extra={"open": 1})
    tmp = os.path.join(preview.PV, 'portrait_raw.png')
    # 비스듬히 앞에서 (머리가 보는 사람 왼쪽 앞), 조금 위에서
    softrender.shot(['portrait'], tmp, az=52, el=11, d=1.05, w=1000, h=800, cy=.14, fit=True, ss=3, alpha=True, fov=24)
    card(bid, Image.open(tmp))


def card(bid, im):
    from PIL import Image
    a = np.asarray(im)[..., 3]
    ys, xs = np.nonzero(a > 8)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    im = im.crop((x0, y0, x1, y1))
    bw, bh = im.size
    s = min(W * .94 / bw, H * .93 / bh)
    im = im.resize((max(1, round(bw * s)), max(1, round(bh * s))), Image.LANCZOS)
    out = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    out.paste(im, ((W - im.size[0]) // 2, H - round(H * .03) - im.size[1]), im)
    fn = os.path.join(OUT, f'portrait_{bid}.png')
    from PIL import PngImagePlugin
    meta = PngImagePlugin.PngInfo()
    meta.add_text('model-sha', model_sha(bid))
    out.save(fn, optimize=True, pnginfo=meta)
    print(fn, os.path.getsize(fn) // 1024, 'KB')


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == '--check':
        sys.exit(0 if check() else 1)
    if len(sys.argv) > 2 and sys.argv[1] == '--one':
        one(sys.argv[2])
    else:
        for bid in (sys.argv[1:] or BREEDS):
            # 종마다 따로 (뼈대 dogrig 는 불러올 때 종을 정함)
            subprocess.run([sys.executable, __file__, '--one', bid], check=True, env=dict(os.environ, AF_SPECIES='dog', AF_LOOK=''))
