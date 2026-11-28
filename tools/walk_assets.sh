#!/bin/bash
# 산책 환경 그림·소리 재료 (0.13.0) — 빌드(GitHub Actions)할 때 돎.
# 어나더 스페이스의 그림 만들기(tools/as = madoka74/another-space 의 tools 그대로)를 써서
# Poly Haven(CC0) 실사 하늘·무늬를 받고 띠·울타리·나무·바다 그림을 만든 뒤, 산책에 쓰는 것만 ios/AnotherFam/WalkAssets 에 담음.
# 받지 못한 실사 재료는 make_assets 가 직접 그린 그림으로 대신함 (빌드는 멈추지 않음).
set -e
PY="${1:-python3}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"
mkdir -p "$W/tools" "$W/ios/AnotherSpace/Resources"
cp "$ROOT"/tools/as/* "$W/tools/"
(cd "$W" && "$PY" tools/make_assets.py env sky bands barriers trees floors sfx realsfx)
R="$W/ios/AnotherSpace/Resources"
OUT="$ROOT/ios/AnotherFam/WalkAssets"
rm -rf "$OUT"; mkdir -p "$OUT/tex" "$OUT/sky" "$OUT/sfx"
for n in sidewalk city_ground asphalt concrete brick house_stucco house_plaster house_stone house_wood roof_tile townhouse moss grass dirt planks rock water sand sand_wet; do
  for e in jpg png; do [ -f "$R/tex/$n.$e" ] && cp "$R/tex/$n.$e" "$OUT/tex/"; done
done
for n in scan_grid barrier_village barrier_forest barrier_sea tree_broad tree_pine water_swell surf_foam far_city near_broad pano_hills far_islands mid_village mid_village_night; do
  for f in "$n" "${n}_a"; do for e in png jpg; do [ -f "$R/tex/$f.$e" ] && cp "$R/tex/$f.$e" "$OUT/tex/"; done; done
done
# 흐르는 구름(0.13.10, 어나더 스페이스와 같은 구름 여섯 가지)·달 모양 일곱 가지
for i in 0 1 2 3 4 5; do for f in "cloud_$i" "cloud_${i}_a"; do cp "$R/sky/$f.png" "$OUT/sky/" 2>/dev/null || true; done; done
for k in 0 1 2 3 4 5 6; do for f in "moon_ph$k" "moon_ph${k}_a"; do cp "$R/tex/$f.png" "$OUT/tex/" 2>/dev/null || true; done; done
for t in dawn morning afternoon dusk night; do for w in clear cloudy overcast storm; do cp "$R/sky/sky_${t}_${w}.jpg" "$OUT/sky/" 2>/dev/null || true; done; done
for n in scan gull_call1 gull_call2 gull_call3 gull_call4; do cp "$R/sfx/$n.wav" "$OUT/sfx/" 2>/dev/null || true; done
echo "산책 재료: tex $(ls "$OUT/tex" | wc -l)개, sky $(ls "$OUT/sky" | wc -l)개, sfx $(ls "$OUT/sfx" | wc -l)개"
du -sh "$OUT"
rm -rf "$W"
