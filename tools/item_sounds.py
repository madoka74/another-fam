#!/usr/bin/env python3
"""물건 소리 만들기 → ios/AnotherFam/Sounds/ (0.14.12)
글 알림을 없앤 만큼 물건을 쓸 때마다 소리로 알려 줌 (형선 원칙: 꺼낼 때·넣을 때·효과·사용 중·마침·안 될 때·휴지통·바닥에 떨어질 때).
여기서 만드는 것 (녹음이 아니라 직접 만든 소리, numpy 만 씀 — 다른 소리는 건드리지 않음):
  deny1~2   안 될 때: 낮고 부드러운 '톡톡' 두 번, 둘째가 조금 낮음 (나무를 손가락으로 두 번 두드린 듯 — 경고음처럼 날카롭지 않게)
  squirt1~3 짜거나 펌프로 눌러 나옴: 짧은 공기 '푸슉' + 질척한 물기 + 작은 방울
  drop1~3   작은 물건이 바닥에 떨어짐: 낮은 '툭' + 짧은 딸깍 (플라스틱 통·봉지가 바닥에 닿는 소리)
  stow1~2   보관함에 넣음: 짧게 미끄러지는 '스윽' 끝에 작은 닫힘 '탁'
사용: python3 tools/item_sounds.py"""
import os, wave
import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'ios', 'AnotherFam', 'Sounds')


def band(x, lo, hi):
    """주파수 띠 거르기 (FFT, 가장자리는 부드럽게)"""
    n = len(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    X = np.fft.rfft(x)
    w = np.clip((f - lo * .8) / (lo * .4 + 1e-9), 0, 1) * np.clip((hi * 1.25 - f) / (hi * .5), 0, 1)
    return np.fft.irfft(X * w, n)


def norm(x, peak):
    return x / (np.abs(x).max() + 1e-9) * peak


def fade(x, a=.004, b=.02):
    n = len(x)
    t = np.arange(n) / SR
    d = n / SR
    return x * np.minimum(1, np.minimum(t / a, np.maximum(0, d - t) / b))


def knock(f, dur, rng, bright=1.0):
    """나무를 두드린 듯한 짧은 울림: 낮은 음(f) + 두 배음, 빨리 사라짐 + 닿는 순간 짧은 잡음"""
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = (np.sin(2 * np.pi * f * t) + .45 * np.sin(2 * np.pi * f * 2.76 * t) * bright + .2 * np.sin(2 * np.pi * f * 5.4 * t) * bright)
    x *= np.exp(-t / .028)
    hit = band(rng.standard_normal(n), 800, 4000) * np.exp(-t / .004) * .35
    return x + hit


def deny(seed):
    rng = np.random.default_rng(seed)
    dur = .34
    x = np.zeros(int(dur * SR))
    f0 = rng.uniform(300, 340)
    a = knock(f0, .14, rng, .8)
    b = knock(f0 * .84, .16, rng, .7)
    x[:len(a)] += a
    k = int(.13 * SR)
    x[k:k + len(b)] += b[:len(x) - k] * .9
    return norm(fade(x), .45)


def squirt(seed):
    rng = np.random.default_rng(seed)
    dur = rng.uniform(.28, .34)
    n = int(dur * SR)
    t = np.arange(n) / SR
    env = np.exp(-((t - .05) / .06) ** 2) + .55 * np.exp(-((t - .13) / .07) ** 2)
    air = band(rng.standard_normal(n), 1200, 6000) * env * .6
    wet = band(rng.standard_normal(n), 200, 900) * env * .9
    x = air + wet
    for _ in range(int(rng.integers(5, 9))):
        t0 = rng.uniform(.06, dur - .04)
        f = rng.uniform(900, 2600)
        m = int(.02 * SR); k = int(t0 * SR)
        tt = np.arange(m) / SR
        pop = np.sin(2 * np.pi * (f * tt + 7000 * tt * tt)) * np.exp(-tt / .004)
        x[k:k + m] += pop[:max(0, min(m, n - k))] * rng.uniform(.15, .3)
    return norm(fade(x, .003, .05), .5)


def drop(seed):
    rng = np.random.default_rng(seed)
    dur = .3
    n = int(dur * SR)
    t = np.arange(n) / SR
    f = rng.uniform(110, 150)
    body = np.sin(2 * np.pi * f * t * (1 - .25 * t)) * np.exp(-t / .045)
    thud = band(rng.standard_normal(n), 60, 400) * np.exp(-t / .03) * .8
    click = band(rng.standard_normal(n), 1500, 6000) * np.exp(-t / .006) * .4
    x = body + thud + click
    # 작게 한 번 더 튐
    k = int(rng.uniform(.07, .1) * SR)
    x[k:] += (body[:n - k] * .3 + click[:n - k] * .3)
    return norm(fade(x, .001, .05), .55)


def stow(seed):
    rng = np.random.default_rng(seed)
    dur = .36
    n = int(dur * SR)
    t = np.arange(n) / SR
    slide = band(rng.standard_normal(n), 500, 3500) * np.sin(np.pi * np.clip(t / .24, 0, 1)) ** 2 * .5
    x = slide
    k = int(.24 * SR)
    c = knock(rng.uniform(420, 480), dur - .24, rng, 1.0) * .8
    x[k:k + len(c)] += c[:n - k]
    return norm(fade(x, .01, .03), .4)


def save(name, x):
    y = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    with wave.open(os.path.join(OUT, name + '.wav'), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(y.tobytes())


if __name__ == '__main__':
    made = []
    for i, sd in enumerate((5, 17), 1):
        save(f'deny{i}', deny(sd)); made.append(f'deny{i}')
    for i, sd in enumerate((3, 23, 41), 1):
        save(f'squirt{i}', squirt(sd)); made.append(f'squirt{i}')
    for i, sd in enumerate((7, 19, 37), 1):
        save(f'drop{i}', drop(sd)); made.append(f'drop{i}')
    for i, sd in enumerate((13, 31), 1):
        save(f'stow{i}', stow(sd)); made.append(f'stow{i}')
    idx = os.path.join(OUT, 'index.txt')
    names = open(idx).read().split()
    for nm in made:
        if nm not in names:
            names.append(nm)
    open(idx, 'w').write('\n'.join(names) + '\n')
    print(' '.join(made))
