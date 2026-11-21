#!/usr/bin/env python3
"""고양이 소리 만들기 → ios/AnotherFam/Sounds/cat/*.wav (0.12.0, 페르시안 친칠라)
녹음이 아니라 직접 만든 소리 (dog_sounds.py 와 같은 방식: 성대 떨림 + 입 울림 + 숨). 앱은 'cat/이름' 으로 부르고 나이에 맞춰 높이를 바꿈.
마음에 들지 않으면 같은 이름(meow1.wav …)의 녹음 파일로 바꿔 올리면 그대로 쓰임 (끝 번호만 다르게 올리면 고를 소리가 늘어남).
 meow  다 자란 고양이 야옹 (미-아-우: 입 모양이 바뀜)   mew   아기 고양이의 가늘고 짧은 울음
 trill 반가울 때 '므르릅' (혀 떨림 + 올라가는 높이)       chirp 창밖 새를 볼 때 짧게 올라가는 '깩'
 purr  골골송 (초당 25번 떨림, 들숨·날숨)                  hiss  하악 (센 숨소리)        growl 낮은 으르렁
사용: python3 tools/cat_sounds.py"""
import os
import numpy as np
import dog_sounds as D
from dog_sounds import SR, env, bp, filt, norm

OUT = os.path.join(D.OUT, 'cat')
rng = np.random.default_rng(23)


def save(name, x, peak=.8):
    D.OUT, old = OUT, D.OUT
    try: D.save(name, x, peak)
    finally: D.OUT = old


def src(f0, amp, breath=.12, jitter=.008):
    n = len(f0)
    f = f0 * (1 + jitter * filt(rng.normal(0, 1, n), None, 40))
    ph = np.cumsum(f) / SR
    s = 2 * (ph % 1) - 1
    s = s - .3 * (2 * ((ph * 2) % 1) - 1)
    return s * amp + breath * amp * rng.normal(0, 1, n)


def vowels(x, keys):
    """입 모양을 시간에 따라 바꿈: keys = [(시각 0~1, [(포먼트, Q, 세기)…])…] 사이를 섞음"""
    n = len(x); t = np.linspace(0, 1, n)
    outs = [sum(g * bp(x, f, q) for f, q, g in fm) for _, fm in keys]
    ts = [k[0] for k in keys]
    y = np.zeros(n)
    for i, o in enumerate(outs):
        w = np.interp(t, ts, [1. if j == i else 0. for j in range(len(keys))])
        y += w * o
    return y


I = [(650, 6, 1.0), (2700, 9, .6), (4300, 9, .25)]      # 미 (입 좁게)
A = [(1150, 5, 1.0), (1900, 7, .6), (4000, 8, .25)]     # 아 (입 크게)
U = [(750, 6, 1.0), (1300, 7, .45), (3600, 8, .15)]     # 우 (입 오므림)


def meow(dur=.75, f_a=520, f_peak=720, f_end=460, shape=.35):
    n = int(dur * SR); t = np.linspace(0, 1, n)
    f0 = np.interp(t, [0, shape, 1], [f_a, f_peak, f_end]) * (1 + .012 * np.sin(2 * np.pi * 5.5 * t * dur))
    a = env(n, .05, dur * .45, dur * .4, 1.4)
    x = src(f0, a, breath=.10)
    return vowels(x, [(0, I), (.25, I), (.55, A), (1, U)])


def mew(dur=.32, f_a=900, f_peak=1250, f_end=1000):
    n = int(dur * SR); t = np.linspace(0, 1, n)
    f0 = np.interp(t, [0, .4, 1], [f_a, f_peak, f_end])
    a = env(n, .025, dur * .5, dur * .3, 1.5)
    x = src(f0, a, breath=.18, jitter=.015)
    return vowels(x, [(0, I), (.5, A), (1, A)])


def trill(dur=.42, f_a=480, f_b=780):
    n = int(dur * SR); t = np.linspace(0, 1, n)
    f0 = np.interp(t, [0, .7, 1], [f_a, f_b, f_b * .95])
    roll = .55 + .45 * np.sin(2 * np.pi * 27 * t * dur)            # 혀 떨림 '르르'
    a = env(n, .03, dur * .35, dur * .5, 1.3) * roll
    x = src(f0, a, breath=.08)
    return vowels(x, [(0, U), (.6, U), (1, A)]) * .9


def chirp(dur=.16, f_a=620, f_b=1350):
    n = int(dur * SR); t = np.linspace(0, 1, n)
    f0 = f_a + (f_b - f_a) * t ** .7
    a = env(n, .008, dur * .6, dur * .15, 1.8)
    x = src(f0, a, breath=.2, jitter=.02)
    return vowels(x, [(0, A), (1, I)])


def purr(dur=2.1, rate=25.5):
    """들숨(조금 높고 약하게)·날숨(낮고 크게)이 번갈아 — 후두 근육이 초당 25번 성대를 열고 닫음"""
    n = int(dur * SR); t = np.arange(n) / SR
    out = np.zeros(n)
    pulses = np.zeros(n)
    k = 0
    tt = 0.
    while tt < dur:
        i = int(tt * SR)
        if i < n: pulses[i] = 1
        tt += 1 / (rate * (1 + .04 * rng.normal()))
    # 한 번 떨림 = 짧게 울리는 낮은 소리 + 숨결
    body = np.convolve(pulses, np.exp(-np.arange(int(.012 * SR)) / (.003 * SR)) * np.sin(2 * np.pi * 140 * np.arange(int(.012 * SR)) / SR), 'same')
    breath = filt(rng.normal(0, 1, n), 120, 900)
    x = body + .25 * breath * np.convolve(pulses, np.hanning(int(.02 * SR)), 'same')
    # 숨 주기 (약 0.95초: 날숨 0.6 · 들숨 0.35)
    ph = (t / .95) % 1
    exh = ph < .62
    cyc = np.where(exh, np.clip(np.sin(np.pi * ph / .62), 0, 1) ** .5, .6 * np.clip(np.sin(np.pi * (ph - .62) / .38), 0, 1) ** .5)
    x = filt(x, 40, 1400) * (.25 + .75 * cyc)
    return x * env(n, .12, .15, dur - .3, 1)


def hiss(dur=.9):
    n = int(dur * SR)
    x = filt(rng.normal(0, 1, n), 2500, 9000, order=4)
    x = .7 * x + .3 * bp(rng.normal(0, 1, n), 5200, 3)
    return x * env(n, .02, dur * .5, dur * .35, 1.2)


def growl(dur=1.2, f=95):
    n = int(dur * SR); t = np.linspace(0, 1, n)
    f0 = f * (1 + .06 * np.sin(2 * np.pi * 3 * t * dur))
    a = env(n, .12, dur * .4, dur * .45, 1.3) * (.7 + .3 * np.abs(np.sin(2 * np.pi * 11 * t * dur)))
    x = src(f0, a, breath=.35, jitter=.05)
    return vowels(x, [(0, U), (1, U)]) + .2 * filt(rng.normal(0, 1, n), 200, 1600) * a


def main():
    os.makedirs(OUT, exist_ok=True)
    save('meow1', meow())
    save('meow2', meow(.62, 560, 760, 520, .45))
    save('meow3', meow(.95, 480, 650, 380, .3))
    save('meow4', np.concatenate([meow(.38, 600, 720, 560, .4), np.zeros(int(.02 * SR))]))        # 짧은 '먀'
    save('mew1', mew())
    save('mew2', mew(.26, 1000, 1350, 1150))
    save('mew3', mew(.4, 850, 1150, 900))
    save('trill1', trill())
    save('trill2', trill(.35, 520, 860))
    save('chirp1', chirp())
    save('chirp2', np.concatenate([chirp(.12, 650, 1200), np.zeros(int(.06 * SR)), chirp(.14, 700, 1400)]))
    save('purr1', purr(), .6)
    save('purr2', purr(2.0, 24), .6)
    save('hiss1', hiss(), .7)
    save('hiss2', hiss(.6), .7)
    save('growl1', growl())
    print('cat sounds →', OUT, sorted(os.listdir(OUT)))


if __name__ == '__main__':
    main()
