#!/usr/bin/env python3
"""아이폰 넘기기 재기 결과 표 (0.14.59): PagerProbe 가 적은 pager.log → 밀기마다 한 줄.
첫움직임 = 손가락 닿음 → 페이지가 처음 움직인 뒤 첫 화면, 옆켜짐 = 닿음 → 옆 팸이 그려지기 시작, 벌어짐 = 화면 사이 가장 긴 틈(끄는 동안 / 놓고 1.2초),
쏠림 = 끄는 동안 손가락과 페이지 거리 차(가장 큼), 끝 = 손 뗌 → 넘김 끝, 막힘 = 메인 스레드가 쉬지 못한 가장 긴 토막 (ms)"""
import sys
ev = []
for l in open(sys.argv[1], encoding='utf-8'):
    a = l.rstrip('\n').split(' ', 1)
    if len(a) == 2:
        try: ev.append((float(a[0]), a[1]))
        except ValueError: pass
ev.sort(key=lambda e: e[0])
frames = [t for t, s in ev if s == 'f']
def gap(a, b):
    f = [t for t in frames if a - .02 <= t <= b + .02]
    return max([(y - x) * 1000 for x, y in zip(f, f[1:])] or [0])
def fmt(x): return '   -' if x is None else f'{x:4.0f}'
downs = [i for i, (t, s) in enumerate(ev) if s.startswith('down')]
print('밀기 | 첫움직임 | 옆켜짐 | 벌어짐 끄는동안 | 벌어짐 놓은뒤 | 쏠림pt | 손뗌→끝 | 막힘 | 긴 일')
for n, i in enumerate(downs):
    t0 = ev[i][0]; x0 = int(ev[i][1].split()[1])
    end = ev[downs[n + 1]][0] if n + 1 < len(downs) else t0 + 4
    seg = [e for e in ev if t0 <= e[0] < end]
    up = next((t for t, s in seg if s.startswith('up')), t0)
    fx = next((t for t, s in seg if s.startswith('x ')), None)
    ff = next((t for t in frames if fx and t > fx), None)
    wake = next((t for t, s in seg if s.startswith('wake')), None)
    rel = next((t for t, s in seg if s == 'release'), None)
    done = next((t for t, s in seg if s.startswith('done')), None)
    tag = next((s for t, s in seg if s.startswith('tag')), None)
    # 쏠림: 화면마다 그때 손가락 자리와 페이지 자리
    lag = 0; fin = 0; pg = 0; started = False
    for t, s in seg:
        if t > up: break
        if s.startswith('move'): fin = int(s.split()[1]) - x0
        elif s.startswith('x '): pg = int(s[2:]); started = True
        elif s == 'f' and started: lag = max(lag, abs(fin - pg))
    busy = max([int(s.split()[-1]) for t, s in seg if s.startswith('busy') and t < up + 1.5] or [0])
    long = [f'{s[5:]}@{(t - t0) * 1000:.0f}' for t, s in seg if s.startswith('span') and int(s.split()[-1]) >= 12][:8]
    ms = lambda t: None if t is None else (t - t0) * 1000
    print(f'{n + 1:2d} {tag or "밀기"} | {fmt(ms(ff))} | {fmt(ms(wake))} | {gap(t0, up):4.0f} | {gap(up, min(end, up + 1.2)):4.0f} | {lag:3d} | {fmt(None if done is None or rel is None else (done - rel) * 1000)} | {busy:4d} | {", ".join(long)}')
mem = [s for t, s in ev if s.startswith('mem')]
print('메모리(MB):', ' '.join(s.split()[1] for s in mem[::4]))
print('화면 다시 셈(1초마다):', ' '.join(s.split()[3] for s in mem))
