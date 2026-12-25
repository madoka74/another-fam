"""앱이 실제로 쓰는 파일(Model/<모양>.bin · <모양>_anim.bin)을 그대로 읽어 도구에서 씀 (0.14.36).
몸 만들기 도구를 다시 돌리지 않아도 _<모양>_cache.npz (preview·softrender 가 쓰는 꼴)를 만들고, 동작의 장을 (뿌리 옮김, 관절 사원수, 덤) 으로 풂.
쓰기: AF_SPECIES·AF_LOOK 을 모양에 맞게 둔 뒤 import (setenv(look) 를 먼저 부르면 됨)."""
import os, json, struct
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = os.path.join(ROOT, 'ios', 'AnotherFam', 'Model')
LOOKS = ("dog", "cocker", "dachshund", "cat", "siamese", "bengal")
NAMES_KO = {"dog": "말티즈", "cocker": "코카스패니얼", "dachshund": "닥스훈트", "cat": "페르시안", "siamese": "샴", "bengal": "벵갈"}


def setenv(look):
    os.environ["AF_SPECIES"] = "cat" if look in ("cat", "siamese", "bengal") else "dog"
    if look in ("dog", "cat"): os.environ.pop("AF_LOOK", None)
    else: os.environ["AF_LOOK"] = look


def chunk(path, magic):
    d = open(path, 'rb').read()
    assert d[:4] == magic.encode(), path
    jl = struct.unpack('<I', d[4:8])[0]
    return json.loads(d[8:8 + jl]), d[8 + jl:]


def model(look):
    m, body = chunk(os.path.join(MODEL, look + '.bin'), 'AFD1')
    nv, nt = m['nv'], m['nt']
    rec = np.frombuffer(body[:nv * 84], '<f4').reshape(nv, 21).astype(np.float64)
    tri = np.frombuffer(body[nv * 84:nv * 84 + nt * 12], '<u4').reshape(nt, 3).astype(np.int64)
    z = m.get('zones') or [nt]
    tz = np.repeat(np.arange(len(z)), z)
    M = dict(meta=m, V=rec[:, 0:3], N=rec[:, 3:6], UV=rec[:, 6:8], CB=rec[:, 8:11], FL=rec[:, 11], LG=rec[:, 12],
                BI=np.rint(rec[:, 13:17]).astype(np.int64), BW=rec[:, 17:21], T=tri, TZ=tz)
    # 0.14.49 발가락 마디: 앱처럼 읽을 때 만듦 (toes.py) — 뼈대(dogrig.EXTRA)에도 같은 덧뼈를 넣어 fk 뒤 extras 가 같이 셈
    import dogrig as rig, toes
    rig.EXTRA[:] = [e for e in rig.EXTRA if e["n"][:2] not in ("FL", "FR", "HL", "HR") and e["k"] != "toe"]
    hj, M["BI"], M["BW"] = toes.hinges(M["V"], M["BI"], M["BW"], rig.REST, rig.IDX, rig.PAW_FRONT, rig.PAW_HIND, rig.NJ + len(rig.EXTRA))
    rig.EXTRA.extend(hj); M["hinges"] = hj
    tj, M["BI"], M["BW"] = toes.split(M["V"], M["BI"], M["BW"], rig.REST, rig.IDX, rig.PAW_FRONT, rig.PAW_HIND, rig.NJ + len(rig.EXTRA))
    rig.EXTRA.extend(tj); M["toes"] = tj
    return M


def write_cache(look):
    """preview.py 가 읽는 _<모양>_cache.npz 를 앱 파일에서 만듦"""
    M = model(look)
    name = {'dog': '_dog_cache.npz', 'cat': '_cat_cache.npz'}.get(look, f'_{look}_cache.npz')
    m = M['meta']
    extra = {}
    if 'eye' in m: extra['EYE'] = np.array(m['eye']); extra['EYER'] = np.array(m.get('eyeR', .01)); extra['NOSE'] = np.array(m['nose'])
    if m.get('uv1'):                                            # 0.14.59 빛깔 그림 좌표 (샴·벵갈 — 없으면 그림기가 구역 빛깔로만 그려 무늬가 안 나옴)
        tail = chunk(os.path.join(MODEL, look + '.bin'), 'AFD1')[1][m['nv'] * 84 + m['nt'] * 12:]; extra['UV1'] = np.frombuffer(tail, '<f4')[:m['nv'] * 2].reshape(-1, 2)
    np.savez(os.path.join(ROOT, 'tools', name), V=M['V'], N=M['N'], UV=M['UV'], T=M['T'], BI=M['BI'], BW=M['BW'], FL=M['FL'],
             LG=M['LG'], CB=M['CB'], TZ=M['TZ'], **extra)
    return M


def anim(look):
    a, blob = chunk(os.path.join(MODEL, look + '_anim.bin'), 'AFA1')
    st = a['stride']; nj = a['nj']
    fr = np.frombuffer(blob, '<i2').astype(np.float64)
    clips = {}
    for c in a['clips']:
        o = c['off'] // 2
        arr = fr[o:o + c['n'] * st].reshape(c['n'], st)
        p = arr[:, 0:3] / 20000.
        q = arr[:, 3:3 + nj * 4].reshape(-1, nj, 4) / 32767.
        q /= np.linalg.norm(q, axis=2, keepdims=True)
        e = arr[:, 3 + nj * 4:] / 8000.
        clips[c['name']] = dict(c, p=p, q=q, e=e)
    return clips
