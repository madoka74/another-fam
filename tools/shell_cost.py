"""털 겹 그리는 무게 셈 (0.14.102): 몸 파일 그대로 종마다 점·삼각형·드로 콜·화면마다 옮기는 양. 앱 ShellCut(DogRig.swift)과 같은 식 — 고치면 둘 다.
쓰기: python3 tools/shell_cost.py [다른 저장소 길 …]   (기기 속도가 아니라 개수를 셈)"""
import json, os, struct, sys
import numpy as np

LOOKS = ("dog", "cocker", "dachshund", "cat", "siamese", "bengal")
NEED = [0 if k == 0 else 4 if k in (1, 3) else 1 if k in (6, 11, 15, 17) else 2 if k in (2, 4, 9, 13) else 3 for k in range(18)]
BARE, SHORT, LONG = 1e-6, 4e-4, 4e-3


def levels(fur, T, zones, mouth):
    m = fur[T].max(1); s = (m > BARE).astype(int) + (m >= SHORT) + (m >= LONG)
    if mouth >= 0: a = sum(zones[:mouth]); s[a:a + zones[mouth]] = 0
    return s


def cost(root, look):
    d = open(os.path.join(root, 'ios/AnotherFam/Model', look + '.bin'), 'rb').read(); n = struct.unpack('<I', d[4:8])[0]; m = json.loads(d[8:8 + n]); b = d[8 + n:]
    nv, nt = m['nv'], m['nt']; rec = np.frombuffer(b[:nv * 84], '<f4').reshape(nv, 21); T = np.frombuffer(b[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(int)
    z = m.get('zones') or [nt]; mz = m.get('mouthZone', -1); Z = np.repeat(np.arange(len(z)), z); s = levels(rec[:, 11], T, z, mz); v = np.zeros(nv, int); np.maximum.at(v, T.ravel(), np.repeat(s, 3))
    used = lambda q: len(set(q) - {mz}) and 1 if m.get('uv1') else len(set(q) - {mz})      # 빛깔 그림 몸은 입 안만 빼고 한 덩어리
    old = np.array([nv * 18, nt * 18, 18 * sum(1 for q in z if q), nv * 18 * 48 / 1e6])
    new = np.array([sum((v >= k).sum() for k in NEED), sum((s >= k).sum() for k in NEED), sum(used(Z[s >= k]) + (k == 0 and mz >= 0 and z[mz] > 0) for k in NEED), sum((v >= k).sum() for k in NEED) * 20 / 1e6])
    return old, new


if __name__ == '__main__':
    for root in sys.argv[1:] or [os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')]:
        print(root); S = np.zeros((2, 4))
        for l in LOOKS + ('합',):
            o, n = cost(root, l) if l != '합' else S
            if l != '합': S += [o, n]
            print(f'  {l:10s} 점 {o[0]:9.0f} → {n[0]:8.0f}  삼각형 {o[1]:9.0f} → {n[1]:8.0f}  드로 콜 {o[2]:5.0f} → {n[2]:4.0f}  옮기는 양 {o[3]:5.1f} → {n[3]:4.1f}MB')
