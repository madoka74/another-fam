#!/usr/bin/env python3
"""0.14.72 몸 그물에 구멍이 없는지 — ios/Spec MeshTests.testEveryBodyMeshIsClosed 와 같은 셈 (맥·스위프트 없이 올리기 전에 돌림). 쓰기: mesh_check.py [몸 이름…]"""
import json, os, struct, sys
import numpy as np
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'AnotherFam', 'Model'); bad = 0
for n in sys.argv[1:] or ['dog', 'cocker', 'dachshund', 'cat', 'siamese', 'bengal']:
    raw = open(os.path.join(D, n + '.bin'), 'rb').read(); jl = struct.unpack('<I', raw[4:8])[0]; m = json.loads(raw[8:8 + jl]); nv, nt = m['nv'], m['nt']; o = 8 + jl
    P = np.frombuffer(raw, '<f4', nv * 21, o).reshape(nv, 21)[:, :3]; T = np.frombuffer(raw, '<u4', nt * 3, o + nv * 84).reshape(nt, 3).astype(int)
    t = np.unique(np.round(P * np.float32(1e5)).astype(np.int64), axis=0, return_inverse=True)[1].ravel()[T]
    e = np.sort(np.r_[t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]], 1); c = np.unique(e, axis=0, return_counts=True)[1]; k = int((c == 1).sum()); bad += k > 0
    print(f'MESH {n}: ' + ('통과' if not k else f'구멍 — 가장자리 모서리 {k}개'))
sys.exit(1 if bad else 0)
