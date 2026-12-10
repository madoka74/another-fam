#!/usr/bin/env python3
"""돌봄 소리 만들기 → ios/AnotherFam/Sounds/lather1~3.wav (0.13.81)
거품 샴푸를 손으로 문지르는 소리: 젖은 털을 문지르는 부드러운 마찰(손이 오가는 박자로 커졌다 작아짐) 위에
작은 비눗방울이 톡톡 터지는 소리를 얹음. 녹음이 아니라 직접 만든 소리 (dog_sounds.py 와 같은 방식, 다른 소리는 건드리지 않음).
사용: python3 tools/care_sounds.py"""
import os, wave
import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'ios', 'AnotherFam', 'Sounds')


def band(x, lo, hi, order=2):
    return sosfilt(butter(order, [lo, hi], 'bp', fs=SR, output='sos'), x)


def lather(seed, dur=.42):
    rng = np.random.default_rng(seed)
    n = int(dur * SR)
    t = np.arange(n) / SR
    # 젖은 마찰: 낮은 쉭쉭(400~2.5kHz) + 질척한 밑소리(150~600Hz), 손이 한 번 오가는 모양으로
    stroke = np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 1.5
    wob = 1 + .35 * np.sin(2 * np.pi * rng.uniform(7, 11) * t + rng.uniform(0, 6))
    hiss = band(rng.standard_normal(n), 400, 2500) * .55
    mush = band(rng.standard_normal(n), 150, 600) * .9
    x = (hiss + mush) * stroke * wob
    # 비눗방울 터짐: 짧게 높아지는 맑은 '톡' (1.8~5kHz) 여럿
    for _ in range(int(rng.integers(9, 15))):
        t0 = rng.uniform(.02, dur - .03)
        f = rng.uniform(1800, 5000)
        m = int(.018 * SR)
        k = int(t0 * SR)
        tt = np.arange(m) / SR
        pop = np.sin(2 * np.pi * (f * tt + 9000 * tt * tt)) * np.exp(-tt / .0035)
        x[k:k + m] += pop[:max(0, min(m, n - k))] * rng.uniform(.15, .35)
    fade = np.minimum(1, np.minimum(t / .01, (dur - t) / .03))
    x *= fade
    return x / (np.abs(x).max() + 1e-9) * .5


def trickle(seed, dur=2.0):
    """흐르는 물그릇 (0.13.84): 꼭지에서 넘친 물이 그릇에 졸졸 — 맑은 물방울 울림(600~2400Hz, 짧게 높아짐) 여럿 + 아주 옅은 물 흐름 쉬익"""
    rng = np.random.default_rng(seed)
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = band(rng.standard_normal(n), 900, 5000) * .06 * (1 + .3 * np.sin(2 * np.pi * 3.1 * t))
    for _ in range(int(rng.integers(26, 38))):
        t0 = rng.uniform(0, dur - .05)
        f = rng.uniform(600, 2400)
        m = int(.05 * SR); k = int(t0 * SR)
        tt = np.arange(m) / SR
        drop = np.sin(2 * np.pi * (f * tt + 2600 * tt * tt)) * np.exp(-tt / .012)
        x[k:k + m] += drop[:max(0, min(m, n - k))] * rng.uniform(.1, .3)
    fade = np.minimum(1, np.minimum(t / .05, (dur - t) / .08))
    x *= fade
    return x / (np.abs(x).max() + 1e-9) * .4


def save(name, x):
    y = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    with wave.open(os.path.join(OUT, name + '.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(y.tobytes())


if __name__ == '__main__':
    for i, sd in enumerate((31, 47, 83), 1):
        save(f'lather{i}', lather(sd))
    for i, sd in enumerate((11, 29), 1):
        save(f'trickle{i}', trickle(sd))
    idx = os.path.join(OUT, 'index.txt')
    names = open(idx).read().split()
    for nm in ['lather1', 'lather2', 'lather3', 'trickle1', 'trickle2']:
        if nm not in names:
            names.append(nm)
    open(idx, 'w').write('\n'.join(names) + '\n')
    print('lather1~3.wav')
