#!/usr/bin/env python3
"""종마다 목소리 (0.14.36, 형선님 12/21 6번 — '지금 방식으로 종마다'):
지금 쓰는 소리(Sounds/*.wav 강아지, Sounds/cat/*.wav 고양이 — 형선님이 Freesound 에서 받아 올린 일반 강아지·고양이의 상황·나이별 녹음)를
상황·나이 이름은 그대로 두고 그 종의 실제 소리 특징에 맞게 다듬어 Sounds/voice/<종 id>/ 에 둠.
새 녹음·바깥 서비스 없이 지금 소리에서 만듦. 앱(Dog.say)은 그 종 폴더에 같은 이름 소리가 있으면 그것을, 없으면 지금 소리를 씀.
높낮이(몸 크기)는 앱이 종의 voice 배율(Breed.voice)로 소리 빠르기를 바꿔 냄 — 여기서는 높이를 바꾸지 않고, 울림·거친 정도·길이·크기만 바꿈.

종마다 (견주어 본 특징):
 말티즈    지금 소리 그대로 (기본)
 코카      중간 높이, 가슴 울림이 있는 짖음 — 낮은 소리 울림 +3dB
 닥스훈트  몸에 비해 낮고 크고 굵은 짖음(사냥개), 끝이 조금 길게 울림 — 낮은 울림 +6dB, 거친 떨림, 끝 울림 길게
 페르시안  조용하고 짧고 부드러운 야옹 — 길이 60%, 높은 소리 줄임, 작게
 샴        크고 낮고 거칠게 길게 우는 야옹('아기 울음' 같은) — 높이 그대로 1.5배 길게, 거친 떨림, 콧소리 울림 +5dB
 벵갈      짧고 밝게 끊어 우는 소리, 짹짹·트릴이 많음 — 야옹 길이 55%·밝게, 야옹 자리 절반을 짹짹·트릴로
사용: python3 tools/breed_voices.py"""
import os, wave
import numpy as np
from scipy.signal import butter, sosfilt, lfilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SND = os.path.join(ROOT, 'ios', 'AnotherFam', 'Sounds')
OUT = os.path.join(SND, 'voice')
SR = 44100
rng = np.random.default_rng(36)


def load(path):
    with wave.open(path, 'rb') as w:
        assert w.getsampwidth() == 2 and w.getnchannels() == 1
        sr = w.getframerate()
        x = np.frombuffer(w.readframes(w.getnframes()), '<i2').astype(np.float64) / 32767
    assert sr == SR, path
    return x


def save(path, x, peak):
    x = np.asarray(x, float)
    x = x - x.mean()
    m = np.max(np.abs(x)) + 1e-9
    x = x / m * peak
    f = int(.004 * SR)
    x[:f] *= np.linspace(0, 1, f); x[-f:] *= np.linspace(1, 0, f)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype('<i2').tobytes())


def peak_of(x):
    return float(np.max(np.abs(x - x.mean())))


def shelf(x, f, db, low=True):
    """낮은(또는 높은) 소리 울림을 db 만큼"""
    sos = butter(2, f, 'lp' if low else 'hp', fs=SR, output='sos')
    return x + (10 ** (db / 20) - 1) * sosfilt(sos, x)


def peak_eq(x, f, db, q=1.5):
    w = 2 * np.pi * f / SR; A = 10 ** (db / 40); al = np.sin(w) / (2 * q)
    b = [1 + al * A, -2 * np.cos(w), 1 - al * A]; a = [1 + al / A, -2 * np.cos(w), 1 - al / A]
    return lfilter(np.array(b) / a[0], np.array(a) / a[0], x)


def lowpass(x, f):
    return sosfilt(butter(2, f, 'lp', fs=SR, output='sos'), x)


def rasp(x, rate=38., depth=.25, drive=1.6):
    """거친 목소리: 성대가 고르지 않게 떨리는 것처럼 빠른 크기 떨림 + 살짝 찌그러짐"""
    t = np.arange(len(x)) / SR
    jit = np.cumsum(rng.normal(0, 1, len(x))) / SR * 40
    am = 1 - depth * (.5 + .5 * np.sin(2 * np.pi * rate * t + jit))
    y = x * am
    return np.tanh(drive * y) / np.tanh(drive)


def tail(x, sec=.12, decay=.06):
    """끝 울림을 조금 길게 (가슴 울림이 남는 것처럼) — 소리 뒤에 짧게 사라지는 울림을 더함"""
    n = int(sec * SR)
    h = np.exp(-np.arange(n) / (decay * SR)) * rng.normal(0, 1, n) * .02
    y = np.convolve(np.concatenate([x, np.zeros(n)]), np.concatenate([[1.], h]))[:len(x) + n]
    return y


def stretch(x, k, win=2048, hop=512):
    """높이는 그대로 길이만 k 배 (위상 보코더)"""
    w = np.hanning(win)
    n = len(x)
    xs = np.concatenate([np.zeros(win), x, np.zeros(win)])
    steps = np.arange(0, len(xs) - win - hop, hop / k)
    out = np.zeros(int(len(steps) * hop + win))
    phase = None
    prev = None
    omega = 2 * np.pi * hop * np.arange(win // 2 + 1) / win
    for i, s in enumerate(steps):
        p = int(s)
        a = np.fft.rfft(w * xs[p:p + win]); b = np.fft.rfft(w * xs[p + hop:p + hop + win])
        if phase is None: phase = np.angle(a)
        mag = np.abs(b)
        dphi = np.angle(b) - np.angle(a) - omega
        dphi -= 2 * np.pi * np.round(dphi / (2 * np.pi))
        phase = phase + omega + dphi
        o = i * hop
        out[o:o + win] += w * np.fft.irfft(mag * np.exp(1j * phase), win)
    out = out[win:win + int(n * k)]
    return out


def shorten(x, k):
    """뒤를 잘라 k 배 길이로 (끝은 부드럽게 사라지게)"""
    n = max(int(len(x) * k), int(.08 * SR))
    y = x[:n].copy()
    f = int(min(.12, n / SR * .4) * SR)
    y[-f:] *= np.linspace(1, 0, f) ** 1.5
    return y


def files(sub, base):
    d = os.path.join(SND, sub) if sub else SND
    out = []
    for f in sorted(os.listdir(d)):
        if not f.endswith('.wav'): continue
        name = f[:-4]
        b = name.rstrip('0123456789')
        if b == base: out.append(os.path.join(d, f))
    return out


def make(breed, sub, base, fn, louder=1., src_base=None, start=1):
    """지금 소리(sub/src_base*)를 fn 으로 다듬어 voice/breed/base{n}.wav 로. 크기는 원래 소리의 봉우리 × louder"""
    n = start
    for p in files(sub, src_base or base):
        x = load(p)
        pk = min(.95, peak_of(x) * louder)
        save(os.path.join(OUT, breed, f'{base}{n}.wav'), fn(x), pk)
        n += 1
    return n


def main():
    # 강아지 — 짖음 무리 (bark·bark_double·woof·growl)
    for base in ('bark', 'bark_double', 'woof'):
        make('cocker', '', base, lambda x: shelf(x, 300, 3))
        make('dachshund', '', base, lambda x: tail(rasp(shelf(peak_eq(x, 450, 3, 1.2), 250, 6), 42, .18, 1.4), .14, .05), louder=1.1)
    make('dachshund', '', 'growl', lambda x: rasp(shelf(x, 220, 5), 30, .2, 1.3))
    # 다 큰 강아지의 다른 상황 소리 (낑낑·끙끙·장난 으르렁) — 같은 울림만 (닥스훈트는 굵게, 거친 떨림은 짖음보다 약하게)
    for base in ('whine', 'whimper', 'growl_play'):
        make('cocker', '', base, lambda x: shelf(x, 300, 3))
        make('dachshund', '', base, lambda x: rasp(shelf(x, 250, 5), 36, .1, 1.2))
    # 고양이
    make('persian_chinchilla', 'cat', 'meow', lambda x: lowpass(shorten(x, .6), 3000), louder=.6)
    make('persian_chinchilla', 'cat', 'trill', lambda x: lowpass(x, 3200), louder=.6)
    make('siamese', 'cat', 'meow', lambda x: rasp(peak_eq(stretch(x, 1.5), 2200, 5, 1.1), 34, .22, 1.8), louder=1.15)
    make('siamese', 'cat', 'trill', lambda x: rasp(peak_eq(x, 2200, 4, 1.1), 34, .12, 1.4), louder=1.1)
    make('siamese', 'cat', 'growl', lambda x: rasp(peak_eq(x, 2200, 3, 1.1), 30, .15, 1.4))
    make('persian_chinchilla', 'cat', 'chirp', lambda x: lowpass(x, 3200), louder=.6)
    nb = make('bengal', 'cat', 'meow', lambda x: shelf(shorten(x, .55), 2500, 3, low=False), louder=.9, src_base='meow')
    # 벵갈: 야옹 자리 절반을 짹짹·트릴로 (같은 이름 무리에 넣어 고를 때 섞이게)
    nb = make('bengal', 'cat', 'meow', lambda x: x, src_base='chirp', start=nb)
    make('bengal', 'cat', 'meow', lambda x: x, src_base='trill', start=nb)
    tot = 0
    for b in sorted(os.listdir(OUT)):
        fs = sorted(os.listdir(os.path.join(OUT, b)))
        tot += len(fs)
        print(b, len(fs), ' '.join(f[:-4] for f in fs))
    print('종 목소리', tot, '개 →', OUT)


if __name__ == '__main__':
    main()
