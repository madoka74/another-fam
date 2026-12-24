#!/usr/bin/env python3
"""재질 검사 (0.14.47): 시스템의 화면 그리기 프로그램(backboardd)을 죽이는 재질이 다시 들어오지 못하게 막음.

1. 셰이더 그래프(.usda)로 털 가닥처럼 모양을 오려 내는(불투명도를 쓰는) 재질, 그런 재질을 앱 코드에서 읽는 것 → 실패.
   오려 내기는 기본 재질(PhysicallyBasedMaterial 의 blending + opacityThreshold)로 (까닭: docs/WORKLOG-0.14.md 0.14.47)
2. 빛깔 그림을 쓰는 몸 파일은 uv0(털 가닥)이 uv1(몸 그림)의 일정한 배수여야 함 — 앱(FurPaint)이 두 무늬를 한 좌표로 합쳐 굽기 때문
"""
import array, glob, json, os, re, struct, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios')
bad = []

for f in glob.glob(os.path.join(ROOT, '**', '*.usda'), recursive=True):
    s = open(f, encoding='utf8', errors='replace').read()
    if 'info:id' in s and re.search(r'inputs:(opacity|opacityThreshold)(\.connect)?\s*=', s):
        bad.append(f'{os.path.relpath(f, ROOT)}: 셰이더 그래프 재질이 불투명도를 씀')
for f in glob.glob(os.path.join(ROOT, '**', '*.swift'), recursive=True):
    for i, l in enumerate(open(f, encoding='utf8'), 1):
        if re.search(r'ShaderGraphMaterial\s*\(', l.split('//')[0]):
            bad.append(f'{os.path.relpath(f, ROOT)}:{i}: 셰이더 그래프 재질을 읽음 — 오려 내지 않는 재질인지 확인하고 이 검사에 예외를 적을 것')

n = 0
for f in sorted(glob.glob(os.path.join(ROOT, 'AnotherFam', 'Model', '*.bin'))):
    b = open(f, 'rb').read()
    if b[:4] != b'AFD1': continue
    k = struct.unpack('<I', b[4:8])[0]
    m = json.loads(b[8:8 + k]); body = b[8 + k:]
    if not m.get('paint'): continue
    n += 1
    nv, nt = m['nv'], m['nt']
    v = array.array('f'); v.frombytes(body[:nv * 84])
    u = array.array('f'); u.frombytes(body[nv * 84 + nt * 12: nv * 84 + nt * 12 + nv * 8])
    rep = sum(v[i * 21 + 6] for i in range(nv)) / sum(u[i * 2] for i in range(nv))
    err = max(max(abs(v[i * 21 + 6] - rep * u[i * 2]), abs(v[i * 21 + 7] - rep * u[i * 2 + 1])) for i in range(nv))
    ok = 1 < rep < 32 and err < 0.02
    print(f"{os.path.basename(f)}: 털 무늬 되풀이 {rep:.3f}번 · 어긋남 {err:.4f} {'통과' if ok else '실패'}")
    if not ok: bad.append(f'{os.path.basename(f)}: uv0 이 uv1 의 일정한 배수가 아님')
print(f'빛깔 그림 몸 {n}개')
for x in bad: print('실패:', x)
sys.exit(1 if bad else 0)
