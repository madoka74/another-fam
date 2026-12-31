// 앱(RealityKit)이 털 겹을 그리는 방식을 그대로 흉내 낸 그리기 (tools/shellrender.py 가 부름, 0.14.91)
// 겹마다 무늬를 밉맵으로 줄여 읽고, 오려 내기(cutout: 평균 0.5 문턱) 또는 투명 섞기(blend: 깊이는 재기만)로 그림. 뒷면은 버림.
#include <cmath>
#include <algorithm>
#include <vector>
#include <cstdint>
using std::min; using std::max;
struct Tex { const float* d; int n; int ch; };                 // 정사각 밉맵 사슬 (n², (n/2)², … 이어 붙임)
static inline void samp(const Tex& t, int lv, float u, float v, float* o) {
    int n = t.n; const float* p = t.d; for (int i = 0; i < lv; i++) { p += (size_t)n * n * t.ch; n >>= 1; }
    float x = u * n - .5f, y = (1 - v) * n - .5f; float fx = floorf(x), fy = floorf(y); float a = x - fx, b = y - fy;
    int m = n - 1; int x0 = ((int)fx) & m, x1 = (x0 + 1) & m, y0 = ((int)fy) & m, y1 = (y0 + 1) & m;
    for (int c = 0; c < t.ch; c++) {
        float q = (p[(y0 * n + x0) * t.ch + c] * (1 - a) + p[(y0 * n + x1) * t.ch + c] * a) * (1 - b) + (p[(y1 * n + x0) * t.ch + c] * (1 - a) + p[(y1 * n + x1) * t.ch + c] * a) * b;
        o[c] = q; }
}
static inline void tri3(const Tex& t, float lod, float u, float v, float* o) {
    int mx = (int)log2f((float)t.n); lod = max(0.f, min(lod, (float)mx)); int l = (int)lod; float f = lod - l; float a[4], b[4];
    samp(t, l, u, v, a); if (f > 0 && l < mx) { samp(t, l + 1, u, v, b); for (int c = 0; c < t.ch; c++) a[c] += (b[c] - a[c]) * f; }
    for (int c = 0; c < t.ch; c++) o[c] = a[c];
}
extern "C" void layer(const double* P, const double* N, const double* UV, const int64_t* T, int nt, const float* ALB, const float* TA,
                      const float* at, int an, const float* ct, int cn, int mode, int cull, float* zb, float* cb, int W, int H,
                      const float* L, const float* amb, const float* sun, const float* gnd, float spec, float shin, const float* V, int wz, float glass) {
    for (int t = 0; t < nt; t++) {
        if (TA && TA[t] <= 0) continue;
        int64_t i0 = T[t * 3], i1 = T[t * 3 + 1], i2 = T[t * 3 + 2];
        double x0 = P[i0 * 3], y0 = P[i0 * 3 + 1], z0 = P[i0 * 3 + 2], x1 = P[i1 * 3], y1 = P[i1 * 3 + 1], z1 = P[i1 * 3 + 2], x2 = P[i2 * 3], y2 = P[i2 * 3 + 1], z2 = P[i2 * 3 + 2];
        if (z0 <= .01 || z1 <= .01 || z2 <= .01) continue;
        double A = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
        if (fabs(A) < 1e-9 || (cull && A > 0)) continue;
        float ua = 0;
        if (at || ct) ua = fabs((UV[i1 * 2] - UV[i0 * 2]) * (UV[i2 * 2 + 1] - UV[i0 * 2 + 1]) - (UV[i2 * 2] - UV[i0 * 2]) * (UV[i1 * 2 + 1] - UV[i0 * 2 + 1]));
        float base = ua > 0 ? .5f * log2f(max(1e-12f, (float)(ua / fabs(A)))) : -20;
        int ax = max(0, (int)floor(min(x0, min(x1, x2)))), bx = min(W - 1, (int)ceil(max(x0, max(x1, x2)))), ay = max(0, (int)floor(min(y0, min(y1, y2)))), by = min(H - 1, (int)ceil(max(y0, max(y1, y2))));
        for (int y = ay; y <= by; y++) for (int x = ax; x <= bx; x++) {
            double px = x + .5, py = y + .5;
            double w0 = ((x1 - px) * (y2 - py) - (x2 - px) * (y1 - py)) / A, w1 = ((x2 - px) * (y0 - py) - (x0 - px) * (y2 - py)) / A, w2 = 1 - w0 - w1;
            if (w0 < 0 || w1 < 0 || w2 < 0) continue;
            double iz = w0 / z0 + w1 / z1 + w2 / z2, z = 1 / iz; int o = y * W + x;
            if (z >= zb[o]) continue;
            double q0 = w0 / z0 * z, q1 = w1 / z1 * z, q2 = w2 / z2 * z;
            float al = 1, c[3] = {1, 1, 1};
            if (at || ct) {
                float u = q0 * UV[i0 * 2] + q1 * UV[i1 * 2] + q2 * UV[i2 * 2], v = q0 * UV[i0 * 2 + 1] + q1 * UV[i1 * 2 + 1] + q2 * UV[i2 * 2 + 1];
                u -= floorf(u); v -= floorf(v);
                if (at) { Tex tx{at, an, 1}; tri3(tx, base + log2f((float)an), u, v, &al); if (mode == 1) { if (al < .5f) continue; al = 1; } }
                if (ct) { Tex tx{ct, cn, 3}; tri3(tx, base + log2f((float)cn), u, v, c); }
            }
            if (TA) al *= TA[t];
            if (al < .004f && glass <= 0) continue;
            float n[3]; for (int k = 0; k < 3; k++) n[k] = q0 * N[i0 * 3 + k] + q1 * N[i1 * 3 + k] + q2 * N[i2 * 3 + k];
            float nl = sqrtf(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]) + 1e-9f; for (int k = 0; k < 3; k++) n[k] /= nl;
            float ld = max(0.f, n[0] * L[0] + n[1] * L[1] + n[2] * L[2]), hemi = .5f + .5f * n[1];
            float h[3] = {L[0] + V[0], L[1] + V[1], L[2] + V[2]}; float hl = sqrtf(h[0] * h[0] + h[1] * h[1] + h[2] * h[2]); float s = max(0.f, (n[0] * h[0] + n[1] * h[1] + n[2] * h[2]) / hl); s = spec * powf(s, shin);
            for (int k = 0; k < 3; k++) { float li = gnd[k] + (amb[k] - gnd[k]) * hemi + sun[k] * ld; float r = ALB[t * 3 + k] * c[k] * li + s * sun[k]; cb[o * 3 + k] += (r - cb[o * 3 + k]) * al; }
            // 앱의 투명 재질: 반사광은 비치는 만큼 줄지 않고 겹마다 더해짐 (비낄수록 셈) — 455 에서 볼 아래가 번쩍인 것
            if (glass > 0) { float nv = min(1.f, fabsf(n[0] * V[0] + n[1] * V[1] + n[2] * V[2])), fr = glass * (.04f + .96f * powf(1 - nv, 5.f)); for (int k = 0; k < 3; k++) cb[o * 3 + k] += fr * (gnd[k] + (amb[k] - gnd[k]) * hemi + sun[k] * .5f); }
            if (wz) zb[o] = z;
        }
    }
}
// 털 겹 무늬 굽기: 가닥마다 (자리·끝 높이·굵기·무리·휨) → 겹마다 덮은 만큼 (여러 가닥은 1 − Π(1 − a)).
// 겹 하나에 가닥을 점이 아니라 결 방향(세로)으로 len 만큼 누운 가는 선으로 그림 — 겹 사이가 벌어져도 가닥이 끊긴 점줄로 보이지 않게
extern "C" void strands(const float* S, int n, int m, int size, int nk, const float* tk, const float* len, float* out) {
    for (int k = 0; k < nk; k++) { float t = tk[k]; float* o = out + (size_t)k * size * size; for (int i = 0; i < size * size; i++) o[i] = 0;
        for (int i = 0; i < n; i++) { const float* s = S + i * m;       // x y h r cx cy(무리 가운데까지) lx ly(휨) 기울기 모임
            float h = s[2]; if (t >= h) continue; float u = t / h, p = s[9] * u * u, w = u * u;
            float x = (s[0] + s[4] * p + s[6] * w) * size, y = (s[1] + s[5] * p * .35f + s[7] * w) * size;
            float r = s[3] * size * (1 - .70f * powf(u, 1.3f)), a = 1 - .70f * max(0.f, (u - .4f) / .6f), hl = .5f * len[k] * size * (1 - .4f * u), sl = s[8] + 2 * s[6] * u * 1.2f;
            int Rx = (int)ceilf(r + fabsf(sl) * hl + 1.5f), Ry = (int)ceilf(r + hl + 1.5f), cx = (int)floorf(x), cy = (int)floorf(y);
            for (int yy = cy - Ry; yy <= cy + Ry; yy++) for (int xx = cx - Rx; xx <= cx + Rx; xx++) {
                float dy = yy + .5f - y, dx = xx + .5f - x; float q = max(-hl, min(hl, dy)); float e = fabsf(q) / max(hl, 1e-3f);
                float d = hypotf(dx - sl * q, dy - q); float c = min(1.f, max(0.f, r - d + .5f)); if (c <= 0) continue; c *= 1 - .75f * e * e;
                float& g = o[(yy & (size - 1)) * size + (xx & (size - 1))]; g = 1 - (1 - g) * (1 - c * a); } } }
}
