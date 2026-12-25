#!/usr/bin/env python3
"""sample 결과에서 스레드마다 가장 오래 머문 줄기만 (0.14.60 아이폰 넘기기 재기: 메인이 그리기 스레드를 기다릴 때 그리기 스레드가 무엇에 걸렸는지)"""
import re, sys
for fn in sys.argv[1:]:
    try: L = open(fn, encoding='utf-8', errors='replace').read().split('Call graph:')[1].split('Total number in stack')[0].split('\n')
    except (OSError, IndexError): continue
    print('-----', fn.rsplit('/', 1)[-1])
    th = []; cur = None
    for l in L:
        m = re.match(r'^    (\d+) (Thread_\S+.*)', l)
        if m: cur = [int(m[1]), m[2], []]; th.append(cur); continue
        m = re.match(r'^    ([ +!:|]*)(\d+) (.+?)  \(in ([^)]+)\)', l)
        if m and cur: cur[2].append((len(m[1]), int(m[2]), m[3], m[4]))
    for n, name, fr in th:
        path = []; depth = -1
        i = 0
        while i < len(fr):                                   # 가장 큰 가지만 따라 내려감
            kids = []; d = fr[i][0]; j = i
            while j < len(fr) and fr[j][0] >= d:
                if fr[j][0] == d: kids.append(j)
                j += 1
            k = max(kids, key=lambda q: fr[q][1]); path.append(fr[k]); i = k + 1
            if i < len(fr) and fr[i][0] <= d: break
        t = ' < '.join(f'{x[2][:70]}[{x[1]}]' for x in reversed(path[-9:]))
        if any(w in t for w in ('workq', 'mach_msg2_trap[%d] < mach_msg2' % n)) and 'RE' not in t and 're::' not in t: continue
        print(f'{n:5d} {name[:50]} | {t[:900]}')
