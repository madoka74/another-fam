#!/usr/bin/env python3
"""눈꺼풀 가장자리·입술 띠의 진하기만 몸 파일에 다시 적음 (0.14.59) — 그물·구역은 그대로.
eyelids.LID_AMT · dog_build.LIP_AMT 를 바꾼 뒤 한 번. (샴·벵갈은 띠가 빛깔 그림에 있어 siamese_build · bengal_build 가 그림을 다시 구움 — 그림 두 장만 씀)
쓰기: python3 tools/line_tone.py"""
import os, sys, json, struct
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import famload, eyelids
import dog_build as DB
for look in ('dog', 'cocker', 'dachshund', 'cat'):
    path = os.path.join(famload.MODEL, look + '.bin'); raw = open(path, 'rb').read(); n = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + n])
    for lid, new in ((False, DB.LIP_AMT), (True, eyelids.LID_AMT)):
        es = [e for e in m['zoneShade'] if (len(e) > 3) == lid]; old = sorted({e[2] for e in es}, reverse=True); assert len(old) == 3, (look, old)
        for e in es: e[2] = float(new[old.index(e[2])])
        print(look, '눈꺼풀' if lid else '입', old, '→', new)
    js = json.dumps(m).encode(); js += b' ' * ((4 - len(js) % 4) % 4)
    open(path, 'wb').write(raw[:4] + struct.pack('<I', len(js)) + js + raw[8 + n:])
