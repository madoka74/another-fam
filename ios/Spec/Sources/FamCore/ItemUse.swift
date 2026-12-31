import Foundation

/// 0.14.89 사물을 쓰는 방식 고르기 (형선님 12/31 '너무 정해진대로만 동작하고 사용하니까 자유도가 없어보여 … 계단만 얘기하는게 아니야').
///
/// 전엔 사물마다 순서가 하나로 정해져 있었음 (강아지는 뛸 수 있는 높이여도 늘 계단 아랫칸 → 윗칸 → 소파, 캣타워는 늘 맨 아래 발판부터 …).
/// 이제 '무엇을 할 수 있나'(뛰는 높이·길이 트였나)로 후보를 추리고, 까닭(몸·나이·기운·서두름·버릇·다가온 쪽)으로 무게를 매겨 고름.
/// 까닭 없이 확률만 흩뿌리지 않음: 같은 까닭이면 같은 쪽으로 기울고, 작은 몸·새끼·노년은 저절로 계단을 주로 씀. 종 이름으로 나눈 규칙 없음.
/// 앱(Dog)과 자동 검사(ItemUseTests)가 같은 함수를 씀. 배변·사료·소모품 규칙은 여기 들어오지 않음 (자유도 대상이 아님)
enum ItemUse {
    /// 고르는 까닭
    struct Why: Sendable, Equatable {
        var cat = false
        var kid = false                  // 새끼·어린 팸
        var senior = false
        var longBack = false             // 긴 허리·짧은 다리 (Proportion.hindOK 가 아닌 몸) — 높이 뛰기를 덜 고름
        var energy: Float = 0.7
        var sick = false
        var hurry: Float = 0             // 서두르는 정도 0~1 (부름·배고픔·볼일)
        var habit: Float = 0.5           // 그 팸이 그 사물을 쓰는 버릇 0~1 (팸·사물마다 정해짐)
        /// 몸을 사리는 정도
        var frail: Float { senior ? 1 : (sick ? 0.6 : (energy < 0.2 ? 0.4 : 0)) }
        var tired: Bool { energy < 0.4 || sick }
        /// 뛰고 싶은 정도
        var spring: Float { (0.35 + 0.65 * energy) * (1 - 0.9 * frail) * (kid ? 0.6 : 1) * (0.6 + 0.8 * habit) * (1 + 0.6 * hurry) }
    }

    /// 그 높이가 얼마나 쉬운지: 한도의 65% 까지는 1, 한도에서 0
    static func ease(_ h: Float, leap: Float) -> Float { leap < 0.01 ? 0 : max(0, min(1, (1 - h / leap) / 0.35)) }

    /// 버릇: 팸 이름표 + 사물로 정해지는 0~1 값 (켤 때마다 같음)
    static func habit(_ pid: String, _ key: String) -> Float {
        var h: UInt32 = 2166136261
        for c in (pid + "|" + key).unicodeScalars { h = (h ^ c.value) &* 16777619 }
        h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15
        return Float(h % 1000) / 999
    }

    /// 무게로 하나 (r 0~1). 고를 것이 없으면 nil
    static func pick<T>(_ list: [(T, Float)], _ r: Float) -> T? {
        let l = list.filter { $0.1 > 0 }
        var x = r * l.reduce(Float(0)) { $0 + $1.1 }
        for o in l { x -= o.1; if x <= 0 { return o.0 } }
        return l.last?.0
    }

    // MARK: 계단
    /// step 한 칸씩 · top 윗칸만 딛기 · low 아랫칸만 딛기 · leap 계단 없이
    enum Stair: String, CaseIterable, Sendable { case step, top, low, leap }
    /// 계단이 붙은 면을 오르내리는 방식의 무게.
    /// h 바닥 ↔ 면, lo·hi 계단 칸 높이(바닥에서), leap 한 번에 뛰는 높이(오를 땐 뛰어오르는, 내릴 땐 뛰어내리는), far 계단에서 떨어진 정도 0(바로 앞)~1
    static func stairs(h: Float, lo: Float, hi: Float, leap: Float, far: Float, _ y: Why) -> [(Stair, Float)] {
        let eh = ease(h, leap: leap)
        let spry: Float = 0.55 * y.spring * (y.longBack ? 0.7 : 1) * (1 - 0.6 * eh)
        let skip = { (hop: Float) -> Float in spry * ease(hop, leap: leap) }
        var step: Float = 0.3 + 1.3 * y.frail + 0.9 * (1 - eh)
        step += 0.3 * (1 - y.energy) + (y.kid ? 0.4 : 0)
        if y.cat && y.frail == 0 { step *= 0.4 + 0.6 * (1 - eh) }
        var jump: Float = eh * y.spring * (0.5 + far)
        if y.longBack { jump *= 0.35 }
        if y.cat { jump *= 1.6 } else if y.senior { jump = 0 }
        return [(.step, step), (.top, skip(max(hi, h - hi))), (.low, skip(max(lo, h - lo))), (.leap, jump)]
    }

    // MARK: 층층이 오르기 (캣타워)
    /// 발판 높이(바닥에서, 낮은 차례) 가운데 target 까지 밟을 발판 번호들 — 쉬운 높이는 건너뛰기도 하고 바로 뛰기도 함.
    /// 80cm 넘게 한 번에 뛰는 일은 드묾 (형선님 12/22 '한 번에 너무 높이 뜀')
    static func ladder(_ ys: [Float], to target: Int, leap: Float, _ y: Why, _ rnd: () -> Float) -> [Int] {
        var out: [Int] = [], cur: Float = 0, i = -1
        let next: Float = 0.45 + 0.8 * y.frail + (y.kid ? 0.6 : 0) + 0.5 * (1 - y.energy)
        while i < target {
            var c: [(Int, Float)] = [(i + 1, next)]
            for j in (i + 1)...target where j > i + 1 {
                let r = ys[j] - cur
                let w: Float = ease(r, leap: leap) * y.spring
                c.append((j, r > 0.8 ? 0.2 * w : w))
            }
            i = pick(c, rnd()) ?? (i + 1)
            cur = ys[i]
            out.append(i)
        }
        return out
    }

    // MARK: 쉬는 자세 · 머무는 시간
    /// 올라가 쉴 때: 고단하면 말고 눕고, 말똥하면 앉아 둘러봄
    static func restPose(_ y: Why, look: Bool) -> [(String, Float)] {
        let t: Float = y.tired ? 1 : min(1, max(0, 1.2 - 1.3 * y.energy))
        let sit: Float = (look ? 1.0 : 0.6) * (1.1 - t)
        if y.cat { return [("curl", 0.2 + 1.2 * t), ("loaf", 0.8), ("sit", sit), ("down", 0.4)] }
        return [("curl", 0.2 + t), ("rest", 0.5 + 0.5 * t), ("sit", sit), ("sploot", y.senior ? 0.1 : 0.4)]
    }
    /// 머무는 시간 배수 (고단할수록 오래, 기운이 넘치면 잠깐)
    static func stay(_ y: Why) -> Double {
        let k: Float = 1.7 - 1.3 * y.energy + (y.senior ? 0.3 : 0)
        return Double(max(0.35, min(1.6, k)))
    }

    // MARK: 터널 · 하우스 · 캣닢 · 스크래처
    enum Tunnel: String, CaseIterable, Sendable { case dash, walk, hide, peek }
    static func tunnel(_ y: Why, fresh: Float) -> [(Tunnel, Float)] {
        let walk: Float = 0.35 + 0.5 * y.frail + 0.4 * (1 - y.energy)
        let hide: Float = (y.kid ? 0.7 : 0.35) * (1.4 - 0.8 * y.habit)
        let peek: Float = 0.12 + 0.25 * (1 - fresh) + 0.2 * (1 - y.energy)
        return [(.dash, y.spring), (.walk, walk), (.hide, hide), (.peek, peek)]
    }
    /// 하우스: 들어가 쉼 rest · 들여다보고 감 peek. 고단·아픔·낯가림이면 들어가 쉼
    static func housePeek(_ y: Why, shy: Bool) -> Float { y.tired || y.senior || shy ? 0.04 : 0.15 + 0.3 * y.energy * (0.5 + y.habit) }
    /// 캣닢에 취하는 세기 0~1: 대개 타고남(버릇) + 그날그날 (실제로 고양이 셋에 하나는 거의 반응 없음)
    static func catnip(_ y: Why, _ r: Float) -> Float {
        let less: Float = (y.senior ? 0.15 : 0) + (y.sick ? 0.3 : 0)
        return max(0, min(1, 0.7 * y.habit + 0.3 * r - less))
    }
    /// 스크래처에서 긁는 시간(초)
    static func scratch(_ y: Why, woke: Bool, _ r: Float) -> Double {
        let base: Float = woke ? 4 : 2.2, more: Float = 4.5 * r * (0.4 + 0.6 * y.energy)
        return Double(base + more + 1.5 * y.habit)
    }
}
