"""오류 보고(.ips) 한 개를 짧게: 어느 프로그램이 왜 죽었고 어디서"""
import json, sys
f = sys.argv[1]
t = open(f, errors="replace").read()
head, _, body = t.partition("\n")
print("== IPS", f.split("/")[-1])
try:
    b = json.loads(body)
except Exception as e:
    print(t[:1500]); sys.exit()
print(" ", b.get("procName"), b.get("captureTime"), "|", b.get("exception"), "|", b.get("termination"))
for k in ("asi", "ktriageinfo", "vmSummary", "largestProcess"):
    if k in b: print("  ", k, str(b[k])[:900])
im = b.get("usedImages", [])
def nm(fr):
    i = fr.get("imageIndex", -1)
    return im[i].get("name", "?") if 0 <= i < len(im) else "?"
for key in ("lastExceptionBacktrace",):
    if key in b: print("  예외:", " < ".join(nm(x) + ":" + str(x.get("symbol", x.get("imageOffset"))) for x in b[key][:14]))
th = b.get("threads") or []
i = b.get("faultingThread")
if i is not None and i < len(th):
    print("  실:", th[i].get("name"), th[i].get("queue"))
    for fr in th[i].get("frames", [])[:28]: print("    ", nm(fr), fr.get("symbol", hex(fr.get("imageOffset", 0))))
