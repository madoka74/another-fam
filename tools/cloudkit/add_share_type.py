"""개발 환경 스키마(.ckdb)에 클라우드킷 공유 기록 종류(cloudkit.share)를 더함 (0.13.39).
운영 환경에는 앱이 새 기록 종류를 만들 수 없어 '가족 초대'가 'Cannot create new type cloudkit.share in production schema' 로 막힘 →
개발 환경에 먼저 넣고, CloudKit Console 에서 운영으로 배포(Deploy Schema Changes) 해야 함. 이름에 점이 있어 따옴표로 감쌈"""
import sys

src = open(sys.argv[1]).read()
if 'cloudkit.share' in src.replace('"', ''):
    print(src, end='')
    sys.exit(0)
block = '''
    RECORD TYPE "cloudkit.share" (
        "___createTime" TIMESTAMP,
        "___createdBy"  REFERENCE,
        "___etag"       STRING,
        "___modTime"    TIMESTAMP,
        "___modifiedBy" REFERENCE,
        "___recordID"   REFERENCE QUERYABLE,
        GRANT WRITE TO "_creator",
        GRANT CREATE TO "_icloud",
        GRANT READ TO "_world"
    );
'''
s = src.rstrip()
if s.endswith(';'):
    s = s + '\n' + block
else:
    s = s + '\n' + block
print(s)
