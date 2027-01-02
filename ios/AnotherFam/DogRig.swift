import Foundation
import simd

/// 말티즈 뼈대·그물·움직임 자료 (Model/dog.bin, dog_anim.bin — tools/dog_build.py, dog_anim.py 가 만듦).
/// 좌표: +Z 앞(코), +Y 위, +X 개의 왼쪽. 단위 m, 다 자란 개 크기 기준 — 나이에 따른 크기·비율은 Growth 가 뼈마다 배율로 줌.
/// 도구(tools/dogrig.py)와 같은 식이라 도구에서 그려 확인한 자세가 그대로 나옴. 식을 바꾸면 양쪽을 같이 바꿀 것

enum Q {
    static func rx(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: SIMD3<Float>(1, 0, 0)) }
    static func ry(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0)) }
    static func rz(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: SIMD3<Float>(0, 0, 1)) }
    static let id = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    static func ss(_ t: Float) -> Float { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
    static func adiff(_ a: Float, _ b: Float) -> Float {
        var d = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }
    /// 꺾은선 표 읽기 (xs 오름차순)
    static func interp(_ x: Float, _ xs: [Float], _ ys: [Float]) -> Float {
        if x <= xs[0] { return ys[0] }
        let n = xs.count
        if x >= xs[n - 1] { return ys[n - 1] }
        var i = 1
        while i < n - 1 && x > xs[i] { i += 1 }
        let t = (x - xs[i - 1]) / max(1e-6, xs[i] - xs[i - 1])
        return ys[i - 1] + (ys[i] - ys[i - 1]) * t
    }
    static func nlerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
        let d = simd_dot(a.vector, b.vector)
        let bv = d < 0 ? -b.vector : b.vector
        let v = a.vector + (bv - a.vector) * t
        let l = simd_length(v)
        return l > 1e-6 ? simd_quatf(vector: v / l) : a
    }
}

/// 뼈 번호 (tools/dogrig.py JOINTS 순서)
enum J {
    static let root = 0, spine = 1, chest = 2, neck = 3, head = 4, jaw = 5, earL = 6, earR = 7
    static let tail1 = 8, tail2 = 9, tail3 = 10, tail4 = 11
    static let FL0 = 12, FL2 = 14, FR0 = 15, FR2 = 17, HL0 = 18, HL2 = 20, HR0 = 21, HR2 = 23
    static let count = 24
    static let paws = [14, 17, 20, 23]
}

/// 나이(개 나이, 날)에 따른 크기·비율·털. 표는 tools/dogrig.py growth(), tools/preview.py coat() 와 같음
struct Growth: Sendable {
    var g: Float                        // 전체 크기 (성견 1)
    var scale: [SIMD3<Float>]           // 묶음(0 몸통 1 머리 2 주둥이 3 귀 4 꼬리 5 다리)마다 가로·세로·앞뒤
    var coatBody: Float, coatLong: Float
    var legY: Float { scale[5].y }

    /// 나이 듦 정도 (강아지 7살부터 서서히 0 → 13살 1, 고양이 10살 → 14살): 자세·눈·털·움직임에 씀
    static func old(_ age: Float, _ k: Kind = .dog) -> Float {
        k == .cat ? Q.interp(age, [3650, 4380, 5110], [0, 0.55, 1]) : Q.interp(age, [2555, 3650, 4745], [0, 0.55, 1])
    }

    /// look: 품종 모양 ("dog" 말티즈 · "cocker" 코카스패니얼 · "cat"). 코카스패니얼은 말티즈 뼈대 크기로 빚어 품종 크기(1.55배)를 곱함
    /// 0.14.37: 턱(묶음 2)은 머리와 같은 배율 — 입을 입술 선에서 갈라 아래 주둥이 전체가 턱 조각이 되어(tools/dog_build.py mouth_split),
    /// 턱만 짧고 작게 줄이면(아기 주둥이 muz) 다문 입에서 턱 조각이 위 주둥이보다 짧고 낮아 입천장이 드러났음
    static func at(_ age: Float, _ k: Kind = .dog, look: String = "") -> Growth {
        var r = atRaw(age, k, look: look)
        r.scale[2] = r.scale[1]
        return r
    }

    private static func atRaw(_ age: Float, _ k: Kind = .dog, look: String = "") -> Growth {
        if k == .cat { var c = cat(age); c.baby(look, cat: true, head0: cat(0).scale[1].x); return c }
        if look == "cocker" { return cocker(age) }
        if look == "dachshund" { var d = atRaw(age, .dog); d.g *= dachshundSize; d.baby(look, cat: false, head0: atRaw(0, .dog).scale[1].x); return d }
        let a = max(0, age)
        let g = Q.interp(a, [0, 14, 28, 56, 90, 180, 300, 365], [0.30, 0.36, 0.42, 0.52, 0.64, 0.86, 0.97, 1.0])
        let head = Q.interp(a, [0, 28, 56, 120, 240, 365], [1.42, 1.36, 1.28, 1.17, 1.06, 1.0])
        let muz = Q.interp(a, [0, 28, 56, 120, 240, 365], [0.52, 0.62, 0.74, 0.88, 0.97, 1.0])
        let ear = Q.interp(a, [0, 14, 56, 180, 365], [0.42, 0.5, 0.78, 0.95, 1.0])
        let tail = Q.interp(a, [0, 56, 180, 365], [0.55, 0.8, 0.95, 1.0])
        // 0.14.43 나이별 몸 비율 (형선님 12/23 '아이·청년·성년·노년 때는 비율조차 달라짐 — 찾아보고 기준을 만들어'). 근거: 비글 성장 연구
        // (Helmsmüller 외 2013, Ontogenetic allometry of the Beagle — 몸통 길이·어깨 높이는 몸무게보다 빨리 자라고(기울기 .42~.43), 머리 길이·발은 느리게,
        // 다리 뼈는 6~7달에 95%, 몸무게는 9달에 95%) · 노년 근육 감소(등뼈 옆 근육부터, 그다음 뒷다리 — 고양이 근육 점수표).
        // → 아기: 머리가 크고 몸통도 다리도 짧음(몸통 .82) · 청년(4~8달): 다리가 먼저 다 자라 길쭉하고 몸통 굵기·다리 굵기는 덜 차서 홀쭉
        // · 성년: 1 · 노년: 몸통 굵기가 줄고(등 쪽 근육 — 세로가 더) 다리가 가늘어짐. 고양이도 같은 꼴 (시간만 고양이 표)
        let trunk = Q.interp(a, [0, 28, 56, 120, 240, 365], [0.82, 0.85, 0.89, 0.95, 0.99, 1.0])
        let leg = Q.interp(a, [0, 21, 56, 120, 180, 240, 300, 365], [0.50, 0.58, 0.76, 0.92, 0.99, 1.01, 1.0, 1.0])
        let girth = Q.interp(a, [0, 28, 56, 120, 180, 270, 365, 2900, 3650, 4745], [1.12, 1.16, 1.12, 1.0, 0.93, 0.96, 1.0, 1.03, 0.97, 0.93])
        let girthY = Q.interp(a, [0, 28, 56, 120, 180, 270, 365, 2900, 3650, 4745], [1.12, 1.16, 1.12, 1.0, 0.93, 0.96, 1.0, 1.03, 0.96, 0.91])
        let legw = Q.interp(a, [0, 56, 120, 180, 270, 365, 3650, 4745], [1.25, 1.15, 1.02, 0.95, 0.98, 1.0, 0.98, 0.93])
        let sc: [SIMD3<Float>] = [SIMD3<Float>(girth, girthY, trunk), SIMD3<Float>(head, head, head), SIMD3<Float>(head * 0.96, head * 0.96, head * muz),
                                  SIMD3<Float>(repeating: ear * head), SIMD3<Float>(repeating: tail), SIMD3<Float>(legw, leg, legw)]
        let cb = Q.interp(a, [0, 14, 28, 56, 180, 365, 3650, 4745], [0.10, 0.16, 0.27, 0.46, 0.80, 1.0, 1.0, 0.92])
        let cl = Q.interp(a, [0, 28, 56, 180, 365, 540], [0.07, 0.14, 0.26, 0.60, 0.88, 1.0])
        return Growth(g: g, scale: sc, coatBody: cb, coatLong: cl)
    }

    /// 0.14.33 아기 얼굴 길이·귀 크기를 기준 품종 아기 쪽으로 (Sim.swift BabyShape). 코카는 0.13.65 사진으로 맞춘 자기 곡선을 그대로 씀
    /// (코카 사진 곡선은 머리 전체를 작게 — 이 규칙과 다른 방식이라 섞지 않음)
    private mutating func baby(_ look: String, cat: Bool, head0: Float) {
        let h = scale[1].x
        let e = scale[3].x / h
        let s = BabyShape.scale(look: look, cat: cat, head: h, head0: head0, ear: e)
        scale[1].z = s.headZ
        scale[2].z *= s.headZ / h
        scale[3] = SIMD3<Float>(repeating: s.ear)
        scale[5].x *= s.legW                       // 0.14.98 다리를 굵게 한 종은 새끼 때 더하는 굵기를 줄임
        scale[5].z *= s.legW
    }

    /// 코카스패니얼 (0.12.6, tools/preview.py coat 와 같음): 태어날 때 약 250g → 6달 9kg → 1살 12kg·어깨 37cm (중형견이라 말티즈보다 늦게,
    /// 15달쯤 다 자람). 비율(머리·주둥이·귀·다리)은 말티즈 강아지와 같은 곡선. 긴 장식털(귀·가슴·다리)은 2살이 되어야 다 자람
    static let cockerSize: Float = 1.55
    /// 닥스훈트 (0.14.28): 형선님 기준 실제 크기 몸길이 약 38cm · 어깨 높이 약 18cm — 뼈대는 1/1.3 로 빚어(몸 치수가 PetBody 개 값 안) 1.3배로 키움
    static let dachshundSize: Float = 1.3
    private static func cocker(_ age: Float) -> Growth {
        var d = at(age, .dog)
        let a = max(0, age)
        d.g = cockerSize * Q.interp(a, [0, 14, 28, 56, 90, 120, 180, 270, 365, 450], [0.27, 0.33, 0.40, 0.50, 0.60, 0.68, 0.82, 0.93, 0.98, 1.0])
        d.coatBody = Q.interp(a, [0, 14, 28, 56, 120, 180, 365, 3650, 4745], [0.12, 0.18, 0.28, 0.45, 0.65, 0.80, 1.0, 1.0, 0.92])
        d.coatLong = Q.interp(a, [0, 28, 56, 120, 180, 365, 548, 730], [0.06, 0.10, 0.18, 0.30, 0.42, 0.70, 0.88, 1.0])
        // 0.13.65 사진: 코카 강아지는 말티즈 강아지만큼 머리가 크지 않음(주둥이도 일찍 길어짐) — 말티즈 곡선을 쓰니 어릴수록 머리가 지나치게 컸음
        let head = Q.interp(a, [0, 28, 56, 120, 240, 365], [1.30, 1.25, 1.18, 1.10, 1.04, 1.0])
        let muz = Q.interp(a, [0, 28, 56, 120, 240, 365], [0.58, 0.66, 0.76, 0.88, 0.96, 1.0])
        let ear = Q.interp(a, [0, 14, 56, 180, 365], [0.42, 0.5, 0.78, 0.95, 1.0])
        d.scale[1] = SIMD3<Float>(head, head, head)
        d.scale[2] = SIMD3<Float>(head * 0.96, head * 0.96, head * muz)
        d.scale[3] = SIMD3<Float>(repeating: ear * head)
        return d
    }

    /// 페르시안 친칠라 (tools/dogrig.py growth_cat, preview.py coat 와 같음): 태어날 때 100g → 2살 4.2kg.
    /// 아기 고양이는 머리·눈이 크고 주둥이·다리·꼬리가 짧음. 긴 털은 2살이 되어야 다 자람
    private static func cat(_ age: Float) -> Growth {
        let a = max(0, age)
        let g = Q.interp(a, [0, 14, 28, 56, 90, 120, 180, 365, 548, 730], [0.29, 0.36, 0.45, 0.60, 0.70, 0.78, 0.87, 0.95, 0.985, 1.0])
        let head = Q.interp(a, [0, 28, 56, 120, 240, 365, 548], [1.45, 1.38, 1.30, 1.18, 1.08, 1.03, 1.0])
        let muz = Q.interp(a, [0, 56, 180, 365], [0.70, 0.85, 0.95, 1.0])
        let ear = Q.interp(a, [0, 14, 56, 180], [0.55, 0.70, 0.95, 1.0])
        let tail = Q.interp(a, [0, 56, 180, 365], [0.50, 0.75, 0.92, 1.0])
        // 0.14.43 나이별 몸 비율 (개 표 위 설명과 같은 꼴, 고양이 시간)
        let trunk = Q.interp(a, [0, 28, 56, 120, 240, 365], [0.82, 0.85, 0.89, 0.95, 0.99, 1.0])
        let leg = Q.interp(a, [0, 21, 56, 120, 180, 240, 365], [0.50, 0.58, 0.78, 0.93, 0.99, 1.01, 1.0])
        let girth = Q.interp(a, [0, 28, 56, 120, 180, 300, 365, 2920, 4015, 5110], [1.12, 1.15, 1.10, 1.0, 0.94, 0.97, 1.0, 1.04, 0.98, 0.93])
        let girthY = Q.interp(a, [0, 28, 56, 120, 180, 300, 365, 2920, 4015, 5110], [1.12, 1.15, 1.10, 1.0, 0.94, 0.97, 1.0, 1.04, 0.97, 0.90])
        let legw = Q.interp(a, [0, 56, 120, 180, 300, 365, 4015, 5110], [1.25, 1.15, 1.02, 0.95, 0.98, 1.0, 0.98, 0.93])
        let sc: [SIMD3<Float>] = [SIMD3<Float>(girth, girthY, trunk), SIMD3<Float>(head, head, head), SIMD3<Float>(head * 0.96, head * 0.96, head * muz),
                                  SIMD3<Float>(repeating: ear * head), SIMD3<Float>(repeating: tail), SIMD3<Float>(legw, leg, legw)]
        let cb = Q.interp(a, [0, 14, 28, 56, 120, 180, 365, 730, 4380, 5110], [0.15, 0.22, 0.32, 0.45, 0.60, 0.72, 0.88, 1.0, 1.0, 0.90])
        let cl = Q.interp(a, [0, 28, 56, 180, 365, 730], [0.08, 0.14, 0.25, 0.50, 0.75, 1.0])
        return Growth(g: g, scale: sc, coatBody: cb, coatLong: cl)
    }
}

/// 한 순간의 자세
struct Pose: Sendable {
    var root = SIMD3<Float>(0, 0, 0)                      // 쉬는 자리에서 옮긴 만큼 (성견 크기)
    var q = [simd_quatf](repeating: Q.id, count: J.count)
    var lid: Float = 0, tongue: Float = 0, wag: Float = 0.3, sq: Float = 0
    /// 0.14.87 배 숨 (−1 ~ 1, 가슴 숨 sq 보다 조금 늦음) — 몸통 살만 부풀림 (DogSkin.compute), 뼈·발은 그대로
    var belly: Float = 0

    static func mix(_ a: Pose, _ b: Pose, _ t: Float) -> Pose {
        if t <= 0 { return a }
        if t >= 1 { return b }
        var o = a
        o.root = a.root + (b.root - a.root) * t
        for i in 0..<J.count { o.q[i] = Q.nlerp(a.q[i], b.q[i], t) }
        o.lid = a.lid + (b.lid - a.lid) * t
        o.tongue = a.tongue + (b.tongue - a.tongue) * t
        o.wag = a.wag + (b.wag - a.wag) * t
        o.sq = a.sq + (b.sq - a.sq) * t
        o.belly = a.belly + (b.belly - a.belly) * t
        return o
    }
}

struct Clip: Sendable {
    var name: String
    var n: Int
    var loop: Bool
    var speed: Float
    var events: [(t: Float, name: String)]
    var mask: Bool
    var tag: String
    var off: Int
    /// 장/초 (0.13.34 — 걸음은 60, 나머지 30. 빠른 걸음을 30장으로 담으면 장 사이 발이 반 바퀴 넘게 돌았음)
    var fps: Float = DogData.fps
    var dur: Float { Float(loop ? n : max(1, n - 1)) / fps }
}

/// 품종 빛깔·얼굴 값 (0.14.16): 몸 파일(.bin)에 있으면 그 값을, 없으면 종류 기본값을 씀 — 말티즈·코카·페르시안 파일엔 없어 지금 그대로.
/// 새 종은 만들기 도구가 이 값을 써 넣으면 앱 코드를 종마다 따로 고치지 않아도 됨 (샴이 처음)
struct DogPaint: Sendable {
    /// 구역마다 다 자란 털 빛깔 (zones 와 같은 차례) · 새끼 때 빛깔 (나이에 따라 섞음, 없으면 다 자란 빛깔)
    var zoneRGB: [SIMD3<Float>] = []
    var zoneRGBYoung: [SIMD3<Float>] = []
    /// 털 뿌리 그늘 (겹 0 에서 이만큼 어둡고 끝으로 갈수록 제 빛깔)
    var rootK: Float = 0.85
    /// 눈 빛깔 (다 자란·새끼) · 코 빛깔
    var eyeRGB: SIMD3<Float>?, eyeRGBYoung: SIMD3<Float>?, noseRGB: SIMD3<Float>?
    /// 눈 꼴 (가로·세로·깊이 비 — 고양이 기본 눈 크기에 곱함) · 눈꼬리 올림 (라디안, 바깥이 위로)
    var eyeShape: SIMD3<Float>?
    var eyeTilt: Float = 0
    /// 0.14.67 눈 받침 옆·위 기울기 (형선님 12/27 '타샤 눈알 아래쪽이 푹 들어가' — 얼굴이 비스듬한 만큼 눈도), 눈동자를 정면으로 되돌리는 돌림 (옆·위·구름 라디안)
    var eyeYaw: Float = 0.10
    var eyePitch: Float = 0
    var eyeGaze = SIMD3<Float>(0, 0, 0)
    /// 0.14.90 홍채 그라데이션 (몸 파일 iris = {r, c, y}): 가운데 0 ~ 가장자리 1 의 자리(r)마다 다 자란 빛(c)·새끼 빛(y). 없으면 eyeRGB 한 빛깔
    var irisR: [Float] = [], irisC: [SIMD3<Float>] = [], irisY: [SIMD3<Float>] = []
    /// 0.15.0 둥근 홍채 (몸 파일 iris.round): 눈알이 아몬드로 눌려도 홍채는 눈동자를 가운데로 한 원. 없으면 눈알과 같은 꼴
    var irisRound: SIMD3<Float>? = nil
    /// 0.15.0 눈 속 반사빛 (몸 파일 glint 가 점 목록일 때): 동공 가운데에서 mm 로 가로·세로·반지름 둘, 진하기. 두 눈 같은 쪽. 없으면 빈 배열
    var glintDots: [[Float]] = []
    var irisStreak: Float = 0.2          // 홍채 결 세기 (몸 파일 iris.streak, 없으면 .2)
    /// 0.14.90 홍채 스스로 밝기 (몸 파일 irisGlow, 0 = 없음): 어두운 방에서도 눈 빛깔이 잿빛으로 죽지 않을 만큼만
    var irisGlow: Float = 0
    /// 0.14.90 벌린 입 안쪽 벽의 깊이 비 (몸 파일 mouthWall, 없으면 1): 주둥이가 짧은 얼굴(샴)에서 벽이 혀 위로 둥글게 튀어나와 짙은 덩어리로 보이던 것
    var mouthWall: Float = 1
    /// 0.14.90 동공 반지름 (눈알 반지름 비 — 가로·세로·앞뒤)
    var pupil = SIMD3<Float>(0.30, 0.62, 0.16)
    /// 0.15.0 가장자리가 흐린 반짝임 (몸 파일 glintSoft = [[x, y, 앞, 반너비, 반높이, 짙기], …], 눈알 반지름 몫): 있으면 glint 대신
    var glintSoft: [[Float]] = []
    var glint: SIMD4<Float>? = nil                              // 0.14.101 눈 반짝임 점 (x, y, 앞, 크기 — 눈알 반지름 몫)
    /// 0.14.90 코 그물 (몸 파일 noseMesh = {p, n, t, holes}, 쉬는 자세 좌표): 있으면 둥근 공 둘 대신 이 그물. holes = 콧구멍 [x, y, z, 반지름 셋]
    var nosePos: [SIMD3<Float>] = [], noseNrm: [SIMD3<Float>] = [], noseIdx: [UInt32] = [], noseHoles: [[Float]] = []
    /// 0.14.98 코 그물 점마다 밝기 (몸 파일 noseMesh.s, 1 = 코 빛 ~ 0 = 콧구멍 속): 콧구멍은 공이 아니라 그물에 파인 구멍. 이때 holes 는 비어 있음
    var noseShade: [Float] = []
    /// 털 겉 거칠기 (0.14.28 — 없으면 0.92): 짧고 매끈한 털의 윤기 (닥스훈트·벵갈)
    var furRough: Float?
    /// 털 끝 빛 (0.14.28): 털 끝으로 갈수록 이 빛을 곱함 — 닥스훈트 푸르스름한 광택, 벵갈 금빛 글리터
    var tipTint: SIMD3<Float>?
    /// 0.14.91 가는 털 (몸 파일 furVol, tools/persian_coat.py): 있는 종만 이 방식으로 그림
    var vol: FurVol?
}

/// 0.14.91 보송한 긴 털 (형선님 12/31 타샤 '가시처럼 보여요 … 더 가늘고 많게, 끝은 가늘어지면서 살짝 투명하게'):
/// 털 무늬를 문턱으로 자르는 대신 겹마다 그린 무늬 한 장씩(위로 갈수록 가늘고 옅어지며 휨)을 쓰고, blendFrom 겹부터는 투명 섞기로 그림
struct FurVol: Sendable {
    var tex = "", size = 512, cols = 4, n = 17, blendFrom = 5
    /// 겹 0 ~ 맨 바깥이 놓이는 털 높이 (0 뿌리 ~ 1 끝): 늘 꽉 찬 속과 거의 빈 맨 끝에 쓸 겹을 가운데로 모아 겹 사이를 좁힘 (가장자리 줄무늬가 덜 보이게)
    var span = SIMD2<Float>(0, 1)
    var droop = SIMD2<Float>(0.20, 0.12), keep: Float = 0          // 처짐 (바탕, 긴 털 몫) · 살 속으로 눌리는 처짐을 덜어 내는 몫
    var root = SIMD3<Float>(1, 1, 1), tip = SIMD3<Float>(1, 1, 1), rootP: Float = 1
    var silver = SIMD3<Float>(1, 1, 1), silverAt: Float = 1, silverAmt: [Float] = [], rough: Float = 0.92
    var earZones: [Int] = [], earAmt: [Float] = [], earPink = SIMD3<Float>(1, 1, 1), earFade = SIMD2<Float>(0, 1)

    init?(_ m: [String: Any]?) {
        guard let m, let t = m["tex"] as? String else { return nil }
        func f(_ k: String, _ d: Float) -> Float { (m[k] as? NSNumber)?.floatValue ?? d }
        func a(_ k: String) -> [Float] { ((m[k] as? [NSNumber]) ?? []).map(\.floatValue) }
        func c(_ k: String) -> SIMD3<Float> { let v = a(k); return v.count == 3 ? SIMD3<Float>(v[0], v[1], v[2]) : SIMD3<Float>(1, 1, 1) }
        tex = t
        size = (m["size"] as? NSNumber)?.intValue ?? 512; cols = (m["cols"] as? NSNumber)?.intValue ?? 4
        n = (m["n"] as? NSNumber)?.intValue ?? 17; blendFrom = (m["blendFrom"] as? NSNumber)?.intValue ?? 5
        let d = a("droop"); if d.count == 2 { droop = SIMD2<Float>(d[0], d[1]) }
        let sp = a("t"); if sp.count == 2 { span = SIMD2<Float>(sp[0], sp[1]) }
        keep = f("keep", 0)
        root = c("root"); tip = c("tip"); rootP = f("rootP", 1)
        silver = c("silver"); silverAt = f("silverAt", 1); silverAmt = a("silverAmt"); rough = f("rough", 0.92)
        earZones = a("earZones").map { Int($0) }; earAmt = a("earAmt"); earPink = c("earPink")
        let e = a("earFade"); if e.count == 2 { earFade = SIMD2<Float>(e[0], e[1]) }
        guard size > 0, cols > 0, n > 0 else { return nil }
    }

    private static func ss(_ x: Float, _ a: Float, _ b: Float) -> Float { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

    func height(_ k: Int, of n: Int) -> Float { span.x + (span.y - span.x) * Float(k) / Float(n - 1) }

    /// 겹 높이 t(0 뿌리 ~ 1 끝)·구역의 털빛 (도구 그림 tools/shellrender.py 와 같은 식)
    func color(_ t: Float, zone: Int, dark: Float) -> SIMD3<Float> {
        let w: SIMD3<Float> = root + (tip - root) * powf(t, rootP)
        if let j = earZones.firstIndex(of: zone), j < earAmt.count {
            let k: Float = earAmt[j] * (1 - FurVol.ss(t, earFade.x, earFade.y))
            return w + (earPink - w) * k
        }
        guard !silverAmt.isEmpty else { return w }
        let a: Float = silverAmt[max(0, min(silverAmt.count - 1, zone))] * (1 + 0.4 * dark) * FurVol.ss(t, silverAt, 1)
        return w + (silver - w) * min(1, a)
    }
}

/// 덧뼈 (0.14.28, tools/dogrig.py EXTRA 와 같은 셈): 동작 파일이 돌리는 24 뼈는 그대로 두고 몸 그물만 더 잘게 따라 굽게 하는 뼈.
/// mid: 두 뼈(a·b) 사이 t 자리 — 돌림·자리를 섞음 (닥스훈트 등뼈 7마디)
/// ear: 부모 마디(p)에 귀 뼈(src)의 돌림을 amp 만큼 더 얹고, grav 만큼 쉬는 자세의 늘어진 쪽(d)으로 되돌림 (귀 3마디)
struct ExtraJoint: Sendable {
    var mid: Bool
    var a = 0, b = 0, t: Float = 0
    var p = 0, src = 0, amp: Float = 0, grav: Float = 0
    var r = SIMD3<Float>(0, 0, 0), d = SIMD3<Float>(0, -1, 0)
    var group = 0
    /// 0.14.49 발가락 마디 (Toes.split 이 만듦 — 몸 파일엔 없음): p = 발 뼈, sole = 마디에서 발바닥까지, heel = 발등을 눕혔을 때 손목·비절 뼈의 바닥에서 높이
    var toe = false, sole: Float = 0, heel: Float = 0
    /// 발등을 눕혔을 때 발가락 마디에서 바닥까지 (발바닥 쪽 살 두께)
    var lay: Float = 0
}

/// 0.14.49 발가락 마디 (형선님 12/25 400 '샴 앉거나 엎드린 자세인데 앞뒤 발이 다 이상해') — tools/toes.py 와 같은 셈 (고치면 둘 다).
/// 발이 뼈 하나로 통째라 엎드리거나 앉아 발등을 바닥에 눕히면 발가락이 위로 젖혀져 섰음. 실제 개·고양이는 발등이 누워도 발가락은 발바닥을 바닥에 대고 앞을 봄
/// → 몸 파일은 그대로 두고 읽을 때 발마다 덧뼈 하나를 발 살 모양에서 만들어 발가락 살 무게를 나눔. 종마다 적은 값 없음 (새 종도 그대로)
enum Toes {
    static func ss(_ x: Float, _ a: Float, _ b: Float) -> Float { Q.ss((x - a) / (b - a)) }

    /// 0.14.49 굽힌 다리가 납작해지던 것 (tools/toes.py hinges 와 같은 셈): 몸 파일의 다리 무게가 관절에서 멀리까지 번져 있어(아래팔 한가운데 살의 33%가
    /// 위팔·발을 따라감) 팔꿈치·손목을 접으면 굵기가 절반이 됐음 → 다리 무게를 살 굵기만큼만 번지게 다시 나누고, 관절마다 반만 도는 덧뼈(mid)를 둠
    static func hinges(pos: [SIMD3<Float>], bi: inout [Int32], bw: inout [Float], rest: [SIMD3<Float>], pawFront: SIMD3<Float>, pawHind: SIMD3<Float>, first n0: Int) -> [ExtraJoint] {
        let nv = pos.count
        var out: [ExtraJoint] = []
        var dom = [Int](repeating: 0, count: nv)
        for v in 0..<nv {
            var best: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > best { best = bw[v * 4 + k]; dom[v] = Int(bi[v * 4 + k]) }
        }
        // 점마다 (뼈, 무게) — 네 다리를 차례로 고친 뒤 큰 것 넷만 남김
        var ws: [[(Int, Float)]] = []
        ws.reserveCapacity(nv)
        for v in 0..<nv {
            var o: [(Int, Float)] = []
            for k in 0..<4 where bw[v * 4 + k] > 0 { o.append((Int(bi[v * 4 + k]), bw[v * 4 + k])) }
            ws.append(o)
        }
        for (c, j0) in [J.FL0, J.FR0, J.HL0, J.HR0].enumerated() {
            let P: [SIMD3<Float>] = [rest[j0], rest[j0 + 1], rest[j0 + 2], rest[j0 + 2] + (c < 2 ? pawFront : pawHind)]
            var len: [Float] = [], ax: [SIMD3<Float>] = []
            for i in 0..<3 {
                let d: SIMD3<Float> = P[i + 1] - P[i], l: Float = max(1e-6, simd_length(d))
                len.append(l); ax.append(d / l)
            }
            var near = [Float](repeating: 9, count: nv)
            for v in 0..<nv {
                for i in 0..<3 {
                    let q: SIMD3<Float> = pos[v] - P[i]
                    let t: Float = max(0, min(len[i], simd_dot(q, ax[i])))
                    near[v] = min(near[v], simd_length(q - ax[i] * t))
                }
            }
            var nrm: [SIMD3<Float>] = [], rad: [Float] = []
            for h in 1...2 {
                let n: SIMD3<Float> = simd_normalize(ax[h - 1] + ax[h])
                var r: [Float] = []
                for v in 0..<nv where dom[v] == j0 + h - 1 || dom[v] == j0 + h {
                    if abs(simd_dot(pos[v] - P[h], n)) < 0.15 * len[h - 1] { r.append(near[v]) }
                }
                r.sort()
                let m = r.count / 2
                nrm.append(n)
                rad.append(r.isEmpty ? 0.01 : (r.count % 2 == 1 ? r[m] : (r[m - 1] + r[m]) / 2))
            }
            for v in 0..<nv {
                var o: [Float] = [0, 0, 0]
                for (b, w) in ws[v] where b >= j0 && b <= j0 + 2 { o[b - j0] += w }
                let s = o[0] + o[1] + o[2]
                if s <= 0 { continue }
                let x0: Float = simd_dot(pos[v] - P[1], nrm[0]) / rad[0]
                let x1: Float = simd_dot(pos[v] - P[2], nrm[1]) / rad[1]
                var lim: Float = 3 * rad[1]
                if x0 < 0 { lim = 2.6 * rad[0] } else if x1 < 0 { lim = rad[0] + 0.8 * rad[1] }
                let k: Float = 1 - ss(near[v] / lim, 0.8, 1)
                if k <= 0 { continue }
                let a: Float = ss(x0, -1, 0), b: Float = ss(x0, 0, 1), e: Float = ss(x1, -1, 0), f: Float = ss(x1, 0, 1)
                let low: Float = a * b, sk: Float = s * k, r: Float = 1 - k
                let w0: Float = o[0] * r + sk * (1 - a)
                let w1: Float = o[1] * r + sk * low * (1 - e)
                let w2: Float = o[2] * r + sk * low * e * f
                let m0: Float = sk * a * (1 - b)
                let m1: Float = sk * low * e * (1 - f)
                var w: [(Int, Float)] = []
                for q in ws[v] where q.0 < j0 || q.0 > j0 + 2 { w.append(q) }
                w.append((j0, w0)); w.append((j0 + 1, w1)); w.append((j0 + 2, w2))
                w.append((n0 + 2 * c, m0)); w.append((n0 + 2 * c + 1, m1))
                ws[v] = w
            }
            for h in 1...2 {
                var e = ExtraJoint(mid: true)
                e.a = j0 + h - 1; e.b = j0 + h; e.t = 0.5; e.r = P[h]; e.group = 5
                out.append(e)
            }
        }
        for v in 0..<nv {
            var w: [(Int, Float)] = []
            for q in ws[v] where q.1 > 0 { w.append(q) }
            w.sort { (x: (Int, Float), y: (Int, Float)) -> Bool in x.1 > y.1 }
            if w.count > 4 { w.removeLast(w.count - 4) }
            var sum: Float = 0
            for x in w { sum += x.1 }
            if sum <= 0 { continue }
            for k in 0..<4 {
                if k < w.count { bi[v * 4 + k] = Int32(w[k].0); bw[v * 4 + k] = w[k].1 / sum } else { bi[v * 4 + k] = 0; bw[v * 4 + k] = 0 }
            }
        }
        return out
    }

    static func split(pos: [SIMD3<Float>], bi: inout [Int32], bw: inout [Float], rest: [SIMD3<Float>], pawFront: SIMD3<Float>, pawHind: SIMD3<Float>, first n0: Int) -> [ExtraJoint] {
        let nv = pos.count
        var dom = [Int](repeating: 0, count: nv)
        for v in 0..<nv {
            var best: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > best { best = bw[v * 4 + k]; dom[v] = Int(bi[v * 4 + k]) }
        }
        var out: [ExtraJoint] = []
        for (f, j) in J.paws.enumerated() {
            let L: Float = -(f < 2 ? pawFront : pawHind).y
            let sd = 0.30 * L, yh = -L + sd
            var zs: Float = 0, zn: Float = 0
            let up = rest[j - 1], ab = rest[j] - up, la = max(1e-5, simd_length(ab)), ax = ab / la
            var rad: [Float] = []
            for v in 0..<nv {
                if dom[v] == j {
                    let q = pos[v] - rest[j]
                    if q.y > -0.7 * L && q.y < -0.4 * L { zs += q.z; zn += 1 }
                } else if dom[v] == j - 1 {
                    let q = pos[v] - up, t = simd_dot(q, ax)
                    if t > 0.7 * la && t < la { rad.append(simd_length(q - ax * t)) }
                }
            }
            let zh = zn > 0 ? zs / zn : 0
            rad.sort()
            var back: [Float] = []
            for v in 0..<nv where dom[v] == j {
                let q = pos[v] - rest[j]
                if abs(q.y - yh) < 0.25 * L { back.append(zh - q.z) }
            }
            back.sort()
            for v in 0..<nv {
                guard let sl = (0..<4).first(where: { Int(bi[v * 4 + $0]) == j && bw[v * 4 + $0] > 0 }) else { continue }
                let q = pos[v] - rest[j]
                let s = ((q.z - zh) - (q.y - yh)) / Float(2).squareRoot()
                let fr = ss(s, -0.10 * L, 0.10 * L)
                if fr <= 0.001 { continue }
                var fk = 0
                for k in 1..<4 where bw[v * 4 + k] < bw[v * 4 + fk] { fk = k }
                if fk == sl { continue }
                let w = bw[v * 4 + sl] + bw[v * 4 + fk]
                bw[v * 4 + sl] = w * (1 - fr)
                bi[v * 4 + fk] = Int32(n0 + f); bw[v * 4 + fk] = w * fr
            }
            var e = ExtraJoint(mid: false)
            e.toe = true; e.p = j; e.r = rest[j] + SIMD3<Float>(0, yh, zh); e.group = 5
            e.sole = sd; e.lay = back.isEmpty ? sd : max(sd, back[Int(0.9 * Float(back.count - 1))]); e.heel = rad.isEmpty ? 0.008 : 1.05 * rad[rad.count / 2]
            out.append(e)
        }
        return out
    }

    /// 발 뼈 돌림 R, 발가락 밑 높이 h → 발가락을 되돌리는 각 (바닥과 평평하게 — 발등이 20° 넘게 눕고 바닥 가까이일 때만)
    static func bend(_ R: simd_float3x3, _ h: Float) -> Float {
        let t = atan2(R[2].y, R[1].y), d = t * 180 / .pi
        return t * ss(d, 20, 45) * (1 - ss(d, 110, 150)) * (1 - ss(h, 0.010, 0.030))
    }
}

/// 읽기 전용 자료 (다른 스레드에서도 씀)
/// 0.14.46 눈꺼풀 = 얼굴 피부: 몸 파일 "lids" (tools/eyelids.py lid_morph). 점마다 눈 받침 정규 좌표 (nx, ny, nz) 와 그 점 쪽 눈꺼풀 가장자리 높이 ye,
/// 감은 정도 .5 · 1 의 법선. 자리는 매 화면 pos(t) 로 셈 — tools/eyelids.py lid_pos 와 같은 식 (고치면 둘 다)
struct LidSet: Sendable {
    let eye: SIMD3<Float>, R: Float, es: SIMD3<Float>, tilt: Float, kx: Float, ky: Float, yaw: Float, pitch: Float, zshift: Float, flat: Bool
    let gap: Float, band: Float, domeR: Float, ov: Float, rigid: Float
    /// 0.14.72 아몬드 눈: 감은 선이 눈꼬리에서 가운데로 갈수록 내려온 만큼 (0 = 옛 곧은 선)
    let bow: Float
    /// 0.14.99 고양이: 반쯤 감을 때 윗눈꺼풀이 먼저(바깥쪽은 더 먼저) 내려오고 아랫눈꺼풀은 거의 다 감길 때 올라옴 (tools/eyelids.py lid_time). 없으면 옛 식
    let doze: Bool
    /// 강아지(접힌 눈꺼풀 줄): 반쯤 감을 때 윗눈꺼풀이 먼저 둥글게 — [가운데, 양 끝에 더함, 바깥쪽에 더함, 눈 반 폭 m] (tools/eyelids.py arc_time). 비어 있으면 옛 식
    let dozeArc: [Float]
    /// 0.15.0 부드러운 눈꺼풀 [가운데, 바깥으로, 양끝, 처짐] 과 구멍 꼴 윗·아랫높이 (tools/eyelids.py lid_soft — 타샤). 없으면 옛 식
    let lead: SIMD4<Float>?
    let almH: SIMD2<Float>
    /// 0.15.0 기울기 큰 눈(샴·벵갈)이 감길 때 노려보지 않게: 만나는 선의 바깥쪽을 내리고 안쪽을 올림 (tools/eyelids.py lid_line · lid_time)
    let lean: Float
    let vid: [Int32], side: [Float], q: [SIMD4<Float>], nm: [SIMD3<Float>], n1: [SIMD3<Float>]
    /// 0.14.67 접힌 눈꺼풀 줄 (형선님 12/27 '바로 위에 있는 접힌 꺼풀이 펴지면서 덮여지는 게 아니라 저 위에서 털이 내려와서'): 코카 —
    /// 눈 가장자리에 접힌 살 줄을 몸 그물에 따로 두고(tools/eye_patch.py), 감으면 점마다 감은 자리(p1)까지 눈알 겉을 따라 돌림. 비어 있으면 옛 식(q)
    let p1: [SIMD3<Float>]
    /// 점 번호 → lids 안 번호 (−1 = 눈꺼풀 아님)
    let of: [Int32]

    init?(_ l: [String: Any], nv: Int) {
        guard let sp = l["spec"] as? [String: Any] else { return nil }
        func f(_ k: String, _ d: Float) -> Float { (sp[k] as? NSNumber)?.floatValue ?? d }
        func a3(_ k: String) -> SIMD3<Float>? {
            guard let a = sp[k] as? [NSNumber], a.count == 3 else { return nil }
            return SIMD3<Float>(a[0].floatValue, a[1].floatValue, a[2].floatValue)
        }
        guard let e = a3("eye"), let es = a3("es"), let ii = l["i"] as? [NSNumber], let ss = l["s"] as? [NSNumber],
              let mm = l["nm"] as? [NSNumber], let oo = l["n1"] as? [NSNumber] else { return nil }
        let n = ii.count
        let qq = l["q"] as? [NSNumber] ?? [], pp = l["p1"] as? [NSNumber] ?? []
        guard n > 0, ss.count == n, qq.count == n * 4 || pp.count == n * 3, mm.count == n * 3, oo.count == n * 3 else { return nil }
        eye = e; self.es = es; R = f("R", 0.01); tilt = f("tilt", 0); kx = f("kx", 0.8); ky = f("ky", 0.8); yaw = f("yaw", 0); pitch = f("pitch", 0); zshift = f("zshift", 0)
        flat = f("flat", 0) > 0.5; gap = f("gap", 0.10); band = f("band", 1.4); domeR = f("domeR", 1.5); ov = f("ov", 0.14); rigid = max(0.05, f("rigid", 0.3)); bow = f("bow", 0); doze = f("doze", 0) > 0.5; lean = f("lean", 0)
        let da = (sp["dozeArc"] as? [NSNumber])?.map { $0.floatValue } ?? []
        dozeArc = da.count == 4 && da[3] > 1e-5 ? da : []
        let al = sp["alm"] as? [NSNumber] ?? []
        almH = al.count > 2 ? SIMD2<Float>(al[1].floatValue, al[2].floatValue) : SIMD2<Float>(ky, ky)
        if let a = sp["lead"] as? [NSNumber], a.count == 4, al.count > 2 { lead = SIMD4<Float>(a[0].floatValue, a[1].floatValue, a[2].floatValue, a[3].floatValue) } else { lead = nil }
        var of = [Int32](repeating: -1, count: nv)
        var vid: [Int32] = [], side: [Float] = [], q: [SIMD4<Float>] = [], p1: [SIMD3<Float>] = [], nm: [SIMD3<Float>] = [], n1: [SIMD3<Float>] = []
        for j in 0..<n {
            let v = ii[j].intValue
            guard v >= 0, v < nv else { return nil }
            of[v] = Int32(j)
            vid.append(Int32(v)); side.append(ss[j].floatValue < 0 ? -1 : 1)
            if pp.count == n * 3 { p1.append(SIMD3<Float>(pp[j * 3].floatValue, pp[j * 3 + 1].floatValue, pp[j * 3 + 2].floatValue)) }
            else { q.append(SIMD4<Float>(qq[j * 4].floatValue, qq[j * 4 + 1].floatValue, qq[j * 4 + 2].floatValue, qq[j * 4 + 3].floatValue)) }
            nm.append(SIMD3<Float>(mm[j * 3].floatValue, mm[j * 3 + 1].floatValue, mm[j * 3 + 2].floatValue))
            n1.append(SIMD3<Float>(oo[j * 3].floatValue, oo[j * 3 + 1].floatValue, oo[j * 3 + 2].floatValue))
        }
        self.of = of; self.vid = vid; self.side = side; self.q = q; self.p1 = p1; self.nm = nm; self.n1 = n1
    }

    private static func ss(_ x: Float, _ a: Float, _ b: Float) -> Float {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// 감은 살이 지나는 매끈한 둥근 면 (정규 nz) — 눈알 앞면(고양이 동공 볼록 포함)보다 늘 gap 넘게 앞
    func dome(_ nx: Float, _ ny: Float) -> Float {
        let zmax = (flat ? 0.68 : 1.0) * es.z + gap
        return zmax * max(0, 1 - (nx * nx + ny * ny) / (domeR * domeR)).squareRoot()
    }

    /// 0.15.0 부드러운 눈꺼풀 (tools/eyelids.py lid_soft 와 같은 식): 정규 좌표 (ny, nz)
    private func soft(_ Q: SIMD4<Float>, _ s: Float, _ t: Float, _ ld: SIMD4<Float>) -> SIMD2<Float> {
        let nx = Q.x, ny = Q.y, nz = Q.z, ye = Q.w
        let a: Float = abs(nx / kx), o: Float = max(-1, min(1, s * nx / kx)), oo: Float = 1 - o * o
        let yc: Float = -(bow + ld.w * o) * oo
        let up = ye > yc
        let sg: Float = up ? 1 : -1
        let h: Float = (ny - ye) * sg
        let ovl: Float = ov * (up ? oo : 1 - LidSet.ss(a, 0.85, 1.05))
        let d0: Float = ((ye - yc) * sg + ovl) * (1 - LidSet.ss(a, 1, 1.2))                       // 가장자리가 움직이는 거리
        let wide: Float = ((up ? almH.x : almH.y) + ov + sg * bow) * (1 - LidSet.ss(a, 0.35, 1.45))      // 멀어질수록 가로로 넓게 편 움직임
        let d: Float = d0 + (wide - d0) * LidSet.ss(h, 0, 0.25)
        var y1: Float = ny - sg * d * (1 - LidSet.ss(h, 0.12, band)) * (1 - LidSet.ss(nz, 1, 1.6))
        let lim: Float = min(0.15 * max(h, 0), sg * (ny - yc) + ovl)
        y1 = yc + sg * (max(sg * (y1 - yc) + ovl, lim) - ovl)
        let k: Float = ld.x + ld.y * o + ld.z * o * o
        let low: Float = max(0, (t - 0.6) / 0.4)
        let tt: Float = up ? min(1, t + t * (1 - t) * k) : low * low
        var yt: Float = ny + tt * (y1 - ny)
        if h < 0 { yt = ye - sg * tt * d0 + sg * h * (1 - LidSet.ss(tt, 0, 0.25)) }               // 구멍 벽 살은 곧 가장자리 줄 뒤로 모임
        let zm: Float = 0.68 * es.z + gap
        var cov: Float = zm * max(0, 1 - (nx * nx + yt * yt) / 1.5625).squareRoot() + (up ? 0.04 : -0.05) * tt
        let r0: Float = min((nx * nx + ny * ny).squareRoot(), 0.985)
        let nr: Float = 0.6 * es.z * (1 - r0 * r0).squareRoot()
        cov -= 0.08 * (1 - t * t * t * t) * max(0, min(1, (nr - 0.02 - nz) / 0.08))
        return SIMD2<Float>(yt, nz + max(0, min(1, abs(yt - ny) / 0.10)) * max(0, cov - nz))
    }

    /// lids 안 j 번 점의 감은 정도 t 쉬는 자세 자리 (tools/eyelids.py lid_pos · _from_eye, 접힌 줄은 lid_arc). p0 = 그 점의 뜬 눈 자리
    func pos(_ j: Int, _ p0: SIMD3<Float>, _ t0: Float) -> SIMD3<Float> {
        var t = t0
        if !p1.isEmpty {
            if !dozeArc.isEmpty {
                let x: Float = max(-1, min(1, side[j] * (p1[j].x - side[j] * eye.x) / dozeArc[3]))
                let lead: Float = dozeArc[0] + dozeArc[1] * x * x + dozeArc[2] * x
                t = p0.y > p1[j].y ? t0 + t0 * (1 - t0) * lead : t0 * t0 * t0 * t0
            }
            let c = SIMD3<Float>(side[j] * eye.x, eye.y, eye.z)
            let a = p0 - c, b = p1[j] - c
            let la = max(1e-6, simd_length(a)), lb = max(1e-6, simd_length(b))
            let ua = a / la, ub = b / lb
            let th = acos(max(-1, min(1, simd_dot(ua, ub)))), st = sin(th)
            let d: SIMD3<Float> = st > 1e-3 ? (ua * sin((1 - t) * th) + ub * sin(t * th)) / st : ua * (1 - t) + ub * t
            return c + d * ((1 - t) * la + t * lb)
        }
        let Q = q[j], nx = Q.x, ny = Q.y, nz = Q.z, ye = Q.w
        let wx = 1 - LidSet.ss(abs(nx), kx * 0.95, max(kx, 1) + 0.55)
        let out: Float = max(-1, min(1, side[j] * nx / kx))
        let yc: Float = bow > 0 ? -(bow + lean * out) * (1 - out * out) : -0.15 * ky
        let up = ye > yc
        let ym = ye + (up ? band : -band)
        let f = max(0, min(1, (ym - ny) / (ym - ye)))
        let o4: Float = out * out * out * out
        let ovl: Float = lean > 0 ? ov * (1 - 0.6 * o4) : ov          // 기울기 큰 눈은 눈꼬리에서 선을 넘어 덮지 않게
        let tgt = up ? yc - ovl : yc + ov
        var y1 = ny + f * (tgt - ye)
        y1 = up ? max(y1, tgt) : min(y1, tgt)
        let wz = 1 - LidSet.ss(nz, 1.0, 1.6)
        y1 = ny + wx * wz * (y1 - ny)
        if doze {
            let o2: Float = min(out, 1 - lean)
            let lead: Float = -0.20 + o2 + 0.6 * o2 * o2 - 0.44 * lean * (1 - out)
            let late: Float = pow(max(0, min(1, t0)), 4 + 4.4 * lean * out)
            t = up ? t0 + t0 * (1 - t0) * lead : late
        }
        let yt = ny + t * (y1 - ny)
        var cov: Float = dome(nx, yt) + (up ? 0.03 : 0) * t
        if lean > 0 {       // 구멍 벽 살은 눈꺼풀 살보다 뒤에 (겹치면 가장자리가 톱니로 보임)
            let rr: Float = min((nx * nx + ny * ny).squareRoot(), 0.985)
            let nr: Float = 0.6 * es.z * (1 - rr * rr).squareRoot()
            cov -= 0.08 * (1 - t * t * t * t) * max(0, min(1, (nr - 0.02 - nz) / 0.08))
        }
        var bl = max(0, min(1, abs(yt - ny) / 0.04))
        bl = max(bl, t * (1 - LidSet.ss((nx * nx + yt * yt).squareRoot(), 1.15, domeR)))
        let zt = nz + bl * max(0, cov - nz)
        let s = side[j]
        let c = SIMD3<Float>(s * eye.x, eye.y, eye.z - zshift)
        let yz: SIMD2<Float> = lead.map { soft(Q, s, t0, $0) } ?? SIMD2<Float>(yt, zt)
        let L = SIMD3<Float>(nx * es.x * R, yz.x * es.y * R, yz.y * R)
        // M = Ry(s·yaw) · Rx(위로 pitch) · Rz(s·tilt)
        let a1 = s * yaw, a2 = s * tilt
        let rz = SIMD3<Float>(cos(a2) * L.x - sin(a2) * L.y, sin(a2) * L.x + cos(a2) * L.y, L.z)
        let rx = SIMD3<Float>(rz.x, cos(pitch) * rz.y + sin(pitch) * rz.z, -sin(pitch) * rz.y + cos(pitch) * rz.z)
        let ry = SIMD3<Float>(cos(a1) * rx.x + sin(a1) * rx.z, rx.y, -sin(a1) * rx.x + cos(a1) * rx.z)
        return c + ry
    }

    /// 감은 정도 t 법선: 뜬 눈(n0)·.5(nm)·1(n1) 을 지나는 2차 곡선
    func normal(_ j: Int, _ n0: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        let a = nm[j], b = n1[j]
        let k1: SIMD3<Float> = 4 * a - 3 * n0 - b
        let k2: SIMD3<Float> = 2 * b + 2 * n0 - 4 * a
        let n: SIMD3<Float> = n0 + t * k1 + (t * t) * k2
        let l = simd_length(n)
        return l > 1e-6 ? n / l : n0
    }
}

/// 0.14.102 털 겹 덜기 (형선님 1/2 '털때문에 속도가 좀 느려진것같아'): 얼굴을 곱게 만든 잔삼각형(눈꺼풀·입술·입 안)은 털이 없거나 1.5mm 도 안 되는데
/// 몸의 긴 털과 똑같이 18겹씩 그리고 있었음. 삼각형마다 가장 긴 털 길이로 겹 수를 정함 — 겹 사이는 긴 털보다 늘 촘촘함 (종마다 적은 값 없음).
/// 털 없음: 맨살 겹만 · 0.4mm 미만: 5겹 · 4mm 미만(짧은 털 셋의 온몸, 긴 털 셋의 얼굴·발끝): 9겹 · 그 위: 16겹 (거의 꽉 찬 맨 안쪽 1·3겹은 가려서 안 보임). 점은 겹이 많은 것부터 늘어놓아, 겹마다 앞에서부터 몇 개만 셈하고 옮김.
/// 재는 도구 tools/shell_cost.py 가 같은 식 (고치면 둘 다)
struct ShellCut: Sendable {
    /// 겹마다 그리는 데 필요한 단계 (0 맨살 ~ 3 긴 털, 4 = 안 그림). 겹 수를 줄여 그리는 먼 거리(12·9겹)에서도 단계마다 겹이 남는 번호로 고름
    static let need: [Int] = (0..<18).map { (k: Int) -> Int in
        if k == 0 { return 0 }
        if k == 1 || k == 3 { return 4 }
        if [6, 11, 15, 17].contains(k) { return 1 }
        return [2, 4, 9, 13].contains(k) ? 2 : 3
    }
    static let long: Float = 0.004, short: Float = 0.0004, bare: Float = 0.000001
    /// 끄면 전처럼 모든 삼각형을 모든 겹에 (견줌 그림·시험만)
    nonisolated(unsafe) static var on = true
    nonisolated(unsafe) static var tryv = 1
    var order: [Int32] = []          // 놓는 차례 → 몸 그물 점
    var lev: [UInt8] = []            // 그 점의 단계 (큰 것부터)
    var count = [0, 0, 0, 0]         // 단계 s 이상인 점 수
    var idx: [UInt32] = []           // 삼각형 (새 점 번호, 본래 차례)
    var triLev: [UInt8] = []
    private var cut = ShellCut.on

    init() {}
    init(nv: Int, idx t: [UInt32], fur: [Float], zones: [Int], mouthZone: Int) {
        let nt = t.count / 3
        var tl = [UInt8](repeating: 3, count: nt), vl = [UInt8](repeating: 0, count: nv)
        var mouth = 0..<0
        if mouthZone >= 0, mouthZone < zones.count { let a = zones[..<mouthZone].reduce(0, +); mouth = a..<(a + zones[mouthZone]) }
        for i in 0..<nt {
            if ShellCut.on {
                let m: Float = max(fur[Int(t[i * 3])], fur[Int(t[i * 3 + 1])], fur[Int(t[i * 3 + 2])])
                tl[i] = m <= ShellCut.bare ? 0 : (m < ShellCut.short ? 1 : (m < ShellCut.long ? 2 : 3))
                if mouth.contains(i) { tl[i] = ShellCut.tryv == 2 ? 3 : 0 }
                if ShellCut.tryv == 4 { tl[i] = 3 }                       // 입 안은 털 겹에서 전에도 안 보이게 그렸음 (DogSkin.mouthMat)
            }
            for k in 0..<3 { let v = Int(t[i * 3 + k]); vl[v] = max(vl[v], tl[i]) }
        }
        var place = [UInt32](repeating: 0, count: nv)
        order.reserveCapacity(nv); lev.reserveCapacity(nv)
        for s in stride(from: 3, through: 0, by: -1) {
            for v in 0..<nv where Int(vl[v]) == s { place[v] = UInt32(order.count); order.append(Int32(v)); lev.append(UInt8(s)) }
            count[s] = order.count
        }
        idx = t.map { place[Int($0)] }
        triLev = tl
    }
    /// 겹 k 를 그리는지 · 그 겹의 점 수
    private var v = ShellCut.tryv
    func draws(_ k: Int) -> Bool { ShellCut.need[k] <= 3 || !cut || v == 3 }
    func need(_ k: Int) -> Int { cut ? min(3, ShellCut.need[k]) : 0 }
    func verts(_ k: Int) -> Int { draws(k) ? count[need(k)] : 0 }
}

final class DogData: @unchecked Sendable {
    /// 0.14.102 겹마다 그릴 점과 삼각형 (파일을 읽을 때 한 번 셈)
    fileprivate(set) var cut = ShellCut()
    static let fps: Float = 30
    let kind: Kind
    /// 품종 모양 (0.12.6): "dog" 말티즈 · "cocker" 코카스패니얼 · "cat" 페르시안 — 빛깔·크기·성장을 가름
    let look: String
    /// 털 끝 빛깔 구역마다 삼각형 수 (차례로 담김) — 말티즈는 하나, 친칠라는 넷(흰색 ~ 진한 팁)
    let zones: [Int]
    /// 입 안·혀 자리와 크기 (머리·턱 뼈 기준이 아닌 쉬는 자세 자리)
    let mouthP: SIMD3<Float>, mouthS: SIMD3<Float>, tongueP: SIMD3<Float>, tongueS: SIMD3<Float>
    /// 입바닥 (0.14.37, 턱 뼈): 입을 가른 몸 파일에만 — 벌리면 턱 조각 윗면을 짙은 붉은색으로 덮음
    var mouthLow: (p: SIMD3<Float>, s: SIMD3<Float>)? = nil
    /// 0.14.40 빛깔 그림 (샴·벵갈): 몸을 펼친 두 번째 무늬 좌표(uv1, 점마다)와 그림 이름 (Model/<이름>.png · <이름>_young.png).
    /// 있으면 털 빛깔을 구역(삼각형마다 한 빛깔) 대신 이 그림으로 칠함 (DogSkin · FurPaint). 없거나 그림을 못 구우면 구역 빛깔
    var uv1: [SIMD2<Float>]? = nil
    var paintTex: String? = nil
    /// 0.14.40 입 안 살빛 구역 (구역 번호, 없으면 -1): 털 없이 분홍 살빛 — 벌린 입 안(입천장·입바닥)이 털빛(짙은 갈색·흰색)으로 보였음
    var mouthZone = -1
    /// 0.15.0 입 안이 몸 그물에 다 있음 (몸 파일 mouthBag, tools/cat_mouth.py): 입천장·목구멍·입바닥·벽 덩어리를 붙이지 않음
    var mouthBag = false
    /// 0.15.0 무는 점 (턱 관절 기준): 전엔 모든 종이 관절 앞 4cm. 큰 입(mouthBag)은 관절이 귀 밑으로 물러나 그 값이면 입 안 3cm 뒤가 됨 → 입 그물의 앞 끝에서 셈 (페르시안은 전과 같은 자리)
    var bitePoint: SIMD3<Float> {
        guard mouthBag else { return SIMD3<Float>(0, -0.004, 0.04) }
        return mouthP + SIMD3<Float>(0, -0.003, mouthS.z + 0.010) - rest[J.jaw]
    }
    var tongueArch: Float = 0
    /// 0.15.0 입을 벌리면 아랫입술 가운데가 곧게 내려감 (몸 파일 lipDrop): 점마다 내릴 만큼 (m, 없으면 빈 배열), 턱이 lipDropA 라디안 벌어질 때 다 내려감
    var lipDrop: [Float] = []
    var lipDropA: Float = 0.22
    /// 0.14.42 입 둘레 짙은 빛 (형선님 12/23 '사진은 입 자체가 약간 어둡고 바깥으로 살짝 그라데이션'): 입술 선·인중에 가까운 삼각형을 따로 둔 구역.
    /// 구역 번호 → (본래 구역, lipRGB 로 섞는 양). 그 구역 빛깔을 본래 구역 재질 그대로 만든 뒤 lipRGB 쪽으로 섞음 (빛깔 그림이 있는 샴·벵갈은 그림에 그려 넣어 이 값이 없음)
    var zoneShade: [Int: (base: Int, amt: Float, lid: Bool)] = [:]
    var lipRGB = SIMD3<Float>(0.12, 0.09, 0.08)
    /// 0.14.46 눈꺼풀 가장자리 짙은 빛 (zoneShade 끝 값 1 인 구역이 이 빛 쪽으로 섞음)
    var lidRGB = SIMD3<Float>(0.10, 0.08, 0.08)
    /// 0.14.46 눈꺼풀 = 얼굴 피부 (형선님 12/24 398 '눈꺼풀은 얼굴 피부가 접혀 있다가 펴지면서 눈을 덮는 거잖아'): 몸 파일 "lids" —
    /// 눈 둘레 몸 그물 점을 감은 정도에 따라 옮김 (DogSkin.compute, tools/eyelids.py lid_pos 와 같은 식). 없으면 옛 방식 (눈 받침을 위아래로 누름)
    var lids: LidSet? = nil
    /// 0.14.42 수염 (형선님 12/23 '수염은 어딨어?'): 몸 파일 "whiskers" — 왼쪽 수염 패드 겉 한 점(쉬는 자세, 오른쪽은 x 반대)·가장 긴 수염 길이·빛깔.
    /// 없으면 수염 없음. 모양은 DogSkin.whiskerLines (tools/softrender.py whisker_lines 와 같은 식)
    var whisker: (pad: SIMD3<Float>, len: Float, rgb: SIMD3<Float>, thin: Float)? = nil      // thin: 굵기 배율 (0.14.98, 없으면 1)
    /// 털 무늬 그림 이름 앞부분 (fur → fur_c.png·fur_h.png)
    let furTex: String
    let nv: Int, nt: Int
    let pos: [SIMD3<Float>], nrm: [SIMD3<Float>], comb: [SIMD3<Float>]
    let uv: [SIMD2<Float>]
    let fur: [Float], lng: [Float]
    let bi: [Int32]                    // 점마다 뼈 4
    let bw: [Float]                    // 점마다 무게 4
    /// 0.14.40b 다리 경첩 둘레 점 (DogSkin 호 섞기): −1 이 아니면 부모 뼈 칸 | 자식 뼈 칸 << 4 | 자식 뼈 << 8 — tools/preview.py hinge_pairs 와 같은 셈
    let hinge: [Int32]
    let idx: [UInt32]
    let parent: [Int], rest: [SIMD3<Float>], group: [Int]
    /// 덧뼈 (없으면 빈 목록) · 24 뼈 + 덧뼈 쉬는 자리 (점 무게의 뼈 번호가 덧뼈를 가리킬 수 있음 — 몸을 옮길 땐 fkAll 을 씀)
    private(set) var extras: [ExtraJoint] = []
    private(set) var restAll: [SIMD3<Float>] = []
    let eye: SIMD3<Float>, eyeR: Float, nose: SIMD3<Float>, noseS: SIMD3<Float>
    let pawFront: SIMD3<Float>, pawHind: SIMD3<Float>, hipY: Float
    /// 0.14.36 선 자세 발바닥 앞뒤 자리 (앞발 · 뒷발, 몸 자리에서 앞(+)·뒤(−), 성견 단위). 몸을 얹는 높이·기울기를 실제 발 자리 높이로 잼
    let pawZ: SIMD2<Float>
    let stride: Int
    let frames: [Int16]
    let clips: [String: Clip]

    /// 모델마다 한 벌 (읽기 전용이라 여러 팸이 같이 씀). 처음 쓸 때 읽음 (메인에서만 부름)
    nonisolated(unsafe) private static var cache: [String: DogData] = [:]
    static func of(_ b: Breed) -> DogData? {
        if let d = cache[b.model] { return d }
        guard let d = load(b.model, b.kind) else { return nil }
        cache[b.model] = d
        return d
    }

    /// 새로 읽은 한 벌 (화면 찍기의 전후 견줌만)
    static func fresh(_ b: Breed) -> DogData? { load(b.model, b.kind) }

    /// 0.14.60 (아이폰): 파일 읽기를 메인 스레드 밖에서
    @MainActor static func later(_ b: Breed) async -> DogData? {
        if let d = cache[b.model] { return d }
        let name = b.model, kind = b.kind
        guard let d = await Task.detached(priority: .userInitiated, operation: { DogData.load(name, kind) }).value else { return nil }
        if let c = cache[name] { return c }
        cache[name] = d
        return d
    }

    private init(kind: Kind, look: String, zones: [Int], mouthP: SIMD3<Float>, mouthS: SIMD3<Float>, tongueP: SIMD3<Float>, tongueS: SIMD3<Float>, furTex: String, nv: Int, nt: Int, pos: [SIMD3<Float>], nrm: [SIMD3<Float>], comb: [SIMD3<Float>], uv: [SIMD2<Float>], fur: [Float], lng: [Float],
                 bi: [Int32], bw: [Float], idx: [UInt32], parent: [Int], rest: [SIMD3<Float>], group: [Int], eye: SIMD3<Float>, eyeR: Float,
                 nose: SIMD3<Float>, noseS: SIMD3<Float>, pawFront: SIMD3<Float>, pawHind: SIMD3<Float>, hipY: Float, stride: Int, frames: [Int16], clips: [String: Clip],
                 extras: [ExtraJoint] = []) {
        self.extras = extras
        self.restAll = rest + extras.map(\.r)
        self.nv = nv; self.nt = nt; self.pos = pos; self.nrm = nrm; self.comb = comb; self.uv = uv; self.fur = fur; self.lng = lng
        self.bi = bi; self.bw = bw; self.idx = idx; self.parent = parent; self.rest = rest; self.group = group
        self.eye = eye; self.eyeR = eyeR; self.nose = nose; self.noseS = noseS; self.pawFront = pawFront; self.pawHind = pawHind; self.hipY = hipY
        self.pawZ = SIMD2<Float>(rest[J.FL2].z + pawFront.z, rest[J.HL2].z + pawHind.z)
        self.stride = stride; self.frames = frames; self.clips = clips
        self.kind = kind; self.look = look; self.zones = zones; self.mouthP = mouthP; self.mouthS = mouthS; self.tongueP = tongueP; self.tongueS = tongueS; self.furTex = furTex
        // 땅 맞춤용 겉면 점 (약 400개, 고르게) — 0.13.9: 다리·귀에 붙은 점은 뺌. 다리는 발바닥 자리(pawFront/pawHind)로만 맞추고,
        // 엎드릴 때 접힌 앞다리 팔꿈치나 바닥까지 늘어진 긴 귀가 바닥 밑으로 조금 내려가는 것은 털 껍질이 바닥에 눌려 납작해지게 둠.
        // 전엔 접힌 앞다리(코카는 가슴이 깊어 5cm)·가슴을 바닥 위로 올리려고 몸 전체를 들어 올려 반대쪽 발이 공중에 떴음
        var g: [Int] = []
        var gh: [Bool] = []
        let step = max(1, nv / 400)
        var v = 0
        while v < nv {
            var best = 0, bw0: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > bw0 { bw0 = bw[v * 4 + k]; best = Int(bi[v * 4 + k]) }
            let earX = best >= J.count && best - J.count < extras.count && (!extras[best - J.count].mid || extras[best - J.count].group == 5)     // 귀 마디·다리 관절 덧뼈·발가락
            // 0.14.32: 꼬리 점도 뺌 — 꼬리는 바닥에 닿으면 바닥을 따라 눕고(tailRest) 몸을 들어 올리지 않음. 전엔 닥스훈트처럼 꼬리가 길고
            // 뒤로 곧게 뻗은 종이 앉으면(말티즈 동작: 몸을 35° 세움) 꼬리 끝이 바닥 밑 9cm 로 가서, 그만큼 몸 전체를 들어 올려 네 발이 7cm 떴음(공중부양).
            // 말티즈는 꼬리가 등 위로 말려 있어 드러나지 않았음
            let tailX = best < J.count ? group[best] == 4 : (best - J.count < extras.count && extras[best - J.count].group == 4)
            if !(best >= J.FL0 && best <= J.HR2) && best != J.earL && best != J.earR && !earX && !tailX {
                g.append(v)
                gh.append(best < J.count && (group[best] == 1 || group[best] == 2))
            }
            v += step
        }
        // 0.14.51 볼 앞: 입 너비 밖(가운데에서 입 길이 40% 너머)·입술 높이 둘레의 머리 살이 턱 관절에서 앞으로 나온 만큼 (쉬는 자세, 크기 1) — 문 물건이 볼에 묻히지 않게
        let jr0 = rest[J.jaw], mlen: Float = mouthP.z + mouthS.z - jr0.z
        let side: Float = max(mouthS.x, 0.4 * mlen)
        var ck: [Float] = []
        for v in 0..<nv where abs(pos[v].x) > side && abs(pos[v].y - mouthP.y) < 0.012 {
            var best = 0, bw0: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > bw0 { bw0 = bw[v * 4 + k]; best = Int(bi[v * 4 + k]) }
            if best == J.head { ck.append(pos[v].z) }
        }
        ck.sort()
        self.cheekZ = ck.isEmpty ? 0 : ck[min(ck.count - 1, Int(Float(ck.count) * 0.98))] - jr0.z
        self.ground = g
        self.groundHead = gh
        // 0.14.36 (형선님 12/21 '뒷다리가 너무 자주 묻혀', 쿠션·바닥에 몸이 묻힘): 바닥에 눌려도 되는 깊이를 그 종의 털 길이로 —
        // 전엔 모든 종 2.5cm(말티즈·코카·페르시안의 긴 털 기준)라, 털이 2~4mm 인 샴·벵갈·닥스훈트는 엎드리면 몸통이 바닥 속 2.5cm,
        // 접힌 다리는 4~5cm 까지 들어가 묻혀 보였음 (tools/pose_audit.py '바닥 밑'). 땅 맞춤 점들의 털 길이 가운데값 + 살 눌림 3mm, 2.5cm 넘지 않게
        var fl = g.map { fur[$0] }.sorted()
        if fl.isEmpty { fl = [0.022] }
        self.groundSquash = min(0.025, fl[fl.count / 2] + 0.003)
        // 0.14.40b 다리 경첩: 무게 큰 두 뼈가 다리의 부모·자식이고 둘의 무게가 85% 넘고 작은 쪽이 4% 넘으면
        var hg = [Int32](repeating: -1, count: nv)
        for v in 0..<nv {
            var k1 = 0, k2 = 1
            if bw[v * 4 + k2] > bw[v * 4 + k1] { swap(&k1, &k2) }
            for k in 2..<4 {
                let w = bw[v * 4 + k]
                if w > bw[v * 4 + k1] { k2 = k1; k1 = k } else if w > bw[v * 4 + k2] { k2 = k }
            }
            let b1 = Int(bi[v * 4 + k1]), b2 = Int(bi[v * 4 + k2])
            guard b1 >= J.FL0, b1 <= J.HR2, b2 >= J.FL0, b2 <= J.HR2, b1 < parent.count, b2 < parent.count,
                  bw[v * 4 + k1] + bw[v * 4 + k2] > 0.85, bw[v * 4 + k2] > 0.04 else { continue }
            if parent[b2] == b1 { hg[v] = Int32(k1 | (k2 << 4) | (b2 << 8)) }
            else if parent[b1] == b2 { hg[v] = Int32(k2 | (k1 << 4) | (b1 << 8)) }
        }
        self.hinge = hg
        // 꼬리 끝(쉬는 자세)과 꼬리 굵기 반지름: 꼬리 마디 뼈에 붙은 점들로 잼 — 종마다 따로 적은 값 없음
        let tails = [J.tail1, J.tail2, J.tail3, J.tail4]
        var tip = rest[J.tail4], far: Float = 0
        var radii: [Float] = []
        for v in 0..<nv {
            var best = 0, bw0: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > bw0 { bw0 = bw[v * 4 + k]; best = Int(bi[v * 4 + k]) }
            guard let ti = tails.firstIndex(of: best) else { continue }
            if best == J.tail4 {
                let d = simd_distance(pos[v], rest[J.tail3])
                if d > far { far = d; tip = pos[v] }
            }
            if ti + 1 < tails.count {
                let a = rest[best], b = rest[tails[ti + 1]], ab = b - a
                let t = max(0, min(1, simd_dot(pos[v] - a, ab) / max(1e-8, simd_dot(ab, ab))))
                radii.append(simd_distance(pos[v], a + ab * t))
            }
        }
        radii.sort()
        // 0.14.36 손이 닿는 몸통·머리 굵기 (FamCore TouchZone.measure) — 점마다 무게가 가장 큰 뼈로 나눔. 등 덧뼈(닥스훈트 등뼈 마디)도 몸통
        var dom = [Int](repeating: 0, count: nv)
        for v in 0..<nv {
            var best = 0, bw0: Float = -1
            for k in 0..<4 where bw[v * 4 + k] > bw0 { bw0 = bw[v * 4 + k]; best = Int(bi[v * 4 + k]) }
            dom[v] = best
        }
        self.touch = TouchZone.measure(pos: pos, fur: fur, dom: dom,
                                       torso: { j in j == J.root || j == J.spine || j == J.chest || (j >= J.count && j - J.count < extras.count && extras[j - J.count].mid && extras[j - J.count].group != 5) },
                                       head: J.head, root: rest[J.root], chest: rest[J.chest], headP: rest[J.head])
        self.tailTip = tip
        self.tailR = radii.isEmpty ? 0.008 : max(0.003, min(0.03, radii[radii.count * 3 / 4]))
    }

    /// 0.14.32 앱 땅 맞춤(DogAnimator)과 같은 셈을 한 장에: 몸 맞춤(lowest) → 꼬리 눕히기(tailRest) → 발바닥 넷 높이·꼬리(둘째 마디~끝) 가장 낮은 곳.
    /// 자동 검사가 모든 종·모든 동작에서 '몸이 떠 있음'·'꼬리가 바닥 속'을 봄 (FamSimTests.testBodyOnGroundAllBreeds). 성견 단위
    /// 0.14.36 body: 몸통·머리 겉면 가장 낮은 곳 + 털 눌림 (0 이면 몸이 바닥에 얹힘 — 다리가 짧은 종이 구르기·옆으로 누울 때 발은 떠도 맞음)
    func groundFit(_ p0: Pose, _ gr: Growth) -> (paws: [Float], tail: Float, body: Float) {
        var p = p0
        let (R, T, S) = fkAll(p, gr)
        let lift = -lowest(R, T, S)
        var body: Float = 9
        for v in ground {
            var y: Float = 0
            for k in 0..<4 {
                let w = bw[v * 4 + k]
                if w <= 0 { continue }
                let b = Int(bi[v * 4 + k])
                if b >= T.count { continue }
                y += w * (T[b] + R[b] * ((pos[v] - restAll[b]) * S[b])).y
            }
            body = min(body, y + groundSquash + lift)
        }
        tailRest(&p, gr, lift: lift)
        let (R2, T2, S2) = fkAll(p, gr, lift: lift)
        var paws: [Float] = []
        for k in 0..<4 { paws.append(sole(k, R2, T2, S2).y) }
        var tail = min(T2[J.tail2].y, T2[J.tail3].y, T2[J.tail4].y)
        tail = min(tail, (T2[J.tail4] + R2[J.tail4] * ((tailTip - rest[J.tail4]) * S2[J.tail4])).y)
        return (paws, tail, body)
    }

    /// 땅에 닿는지 볼 겉면 점들 (다리·귀·꼬리 점은 뺌)
    let ground: [Int]
    /// 땅 맞춤 점 가운데 머리·턱 점 (0.14.37 — 선 자세에선 머리가 몸을 들어 올리지 않고 고개를 듦: DogAnimator)
    let groundHead: [Bool]
    /// 0.14.36 몸 겉면이 바닥에 눌려도 되는 깊이 (털 길이로, 성견 몸 단위)
    let groundSquash: Float
    let cheekZ: Float
    /// 0.14.32 꼬리 끝 (쉬는 자세, 꼬리 마지막 마디 뼈 점 가운데 가장 먼 점) · 꼬리 굵기 반지름 (성견 단위)
    let tailTip: SIMD3<Float>
    let tailR: Float
    /// 0.14.36 손·빗이 닿는 자리 — 몸통·머리 굵기(털 끝까지)를 몸 그물에서 잼 (FamCore TouchZone)
    let touch: TouchZone

    /// 0.14.32 꼬리가 바닥(이 팸 자리의 땅 높이 0) 밑으로 들어가면, 꼬리 마디를 뿌리부터 차례로 위로 접어 바닥 위에 눕힘.
    /// 몸 맞춤(lowest)에서 꼬리를 빼므로 꼬리는 몸을 들어 올리지 않고 바닥을 따라 늘어짐 — 실제 개·고양이가 앉거나 엎드릴 때처럼.
    /// 마디마다 그 마디 끝(다음 마디 또는 꼬리 끝)이 바닥 위 반지름 높이에 오도록, 지금 뻗은 옆 방향은 그대로 두고 위아래로만 돌림. 바꿨으면 true
    @discardableResult
    func tailRest(_ p: inout Pose, _ gr: Growth, lift: Float) -> Bool {
        let chain = [J.tail1, J.tail2, J.tail3, J.tail4]
        var changed = false
        var (R, T, S) = fk(p, gr, lift: lift)               // 바꾼 뒤에만 다시 셈 (대부분의 장면은 꼬리가 바닥 위라 한 번)
        for (i, j) in chain.enumerated() {
            if changed { (R, T, S) = fk(p, gr, lift: lift) }
            let end: SIMD3<Float> = i + 1 < chain.count ? T[chain[i + 1]] : T[j] + R[j] * ((tailTip - rest[j]) * S[j])
            let floorY = tailR * S[j].y
            guard end.y < floorY - 0.002 else { continue }
            let v = end - T[j]
            let len = simd_length(v)
            guard len > 1e-5 else { continue }
            let ty = min(len, max(-len, floorY - T[j].y))
            var h = SIMD2<Float>(v.x, v.z)
            let hl = simd_length(h)
            h = hl > 1e-6 ? h / hl : SIMD2<Float>(0, -1)
            let nh = (max(0, len * len - ty * ty)).squareRoot()
            let nv = SIMD3<Float>(h.x * nh, ty, h.y * nh)
            let w = simd_quatf(from: v / len, to: nv / len)
            let qp = parent[j] >= 0 ? simd_quatf(R[parent[j]]) : Q.id
            p.q[j] = simd_normalize((qp.inverse * w * qp) * p.q[j])
            changed = true
        }
        return changed
    }
    /// 품종 빛깔·얼굴 값 (0.14.16, 파일에 없으면 빈 값 = 종류 기본)
    private(set) var paint = DogPaint()

    private static func v3(_ a: Any?) -> SIMD3<Float> {
        guard let l = a as? [Any], l.count >= 3 else { return .zero }
        func f(_ x: Any) -> Float { Float((x as? NSNumber)?.doubleValue ?? 0) }
        return SIMD3<Float>(f(l[0]), f(l[1]), f(l[2]))
    }

    private static func chunk(_ name: String, _ magic: String) -> (json: [String: Any], body: Foundation.Data)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "Model"),
              let d = try? Foundation.Data(contentsOf: url), d.count > 8,
              String(data: d.subdata(in: 0..<4), encoding: .ascii) == magic else { return nil }
        let len = d.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        guard d.count >= 8 + len, let js = try? JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + len))) as? [String: Any] else { return nil }
        return (js, d.subdata(in: (8 + len)..<d.count))
    }

    private static func load(_ model: String, _ k: Kind) -> DogData? {
        guard let c1 = chunk(model, "AFD1"), let c2 = chunk(model + "_anim", "AFA1") else { return nil }
        let m = c1.json, body = c1.body, am = c2.json, ab = c2.body
        let nv = (m["nv"] as? NSNumber)?.intValue ?? 0, nt = (m["nt"] as? NSNumber)?.intValue ?? 0
        guard nv > 0, nt > 0, body.count >= nv * 84 + nt * 12, let js = m["joints"] as? [[String: Any]], js.count == J.count else { return nil }
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], comb: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        var fur: [Float] = [], lng: [Float] = [], bi: [Int32] = [], bw: [Float] = [], idx: [UInt32] = []
        pos.reserveCapacity(nv); nrm.reserveCapacity(nv); comb.reserveCapacity(nv); uv.reserveCapacity(nv)
        body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            func f(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            for v in 0..<nv {
                let o = v * 84
                pos.append(SIMD3<Float>(f(o), f(o + 4), f(o + 8)))
                nrm.append(SIMD3<Float>(f(o + 12), f(o + 16), f(o + 20)))
                uv.append(SIMD2<Float>(f(o + 24), f(o + 28)))
                comb.append(SIMD3<Float>(f(o + 32), f(o + 36), f(o + 40)))
                fur.append(f(o + 44)); lng.append(f(o + 48))
                for k in 0..<4 { bi.append(Int32(f(o + 52 + k * 4).rounded())) }
                for k in 0..<4 { bw.append(f(o + 68 + k * 4)) }
            }
            let o = nv * 84
            idx.reserveCapacity(nt * 3)
            for i in 0..<(nt * 3) { idx.append(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + i * 4, as: UInt32.self))) }
        }
        var parent: [Int] = [], rest: [SIMD3<Float>] = [], group: [Int] = []
        for j in js {
            parent.append((j["p"] as? NSNumber)?.intValue ?? -1)
            rest.append(v3(j["r"]))
            group.append((j["g"] as? NSNumber)?.intValue ?? 0)
        }
        let stride = (am["stride"] as? NSNumber)?.intValue ?? 103
        var frames: [Int16] = []
        let nfr = ab.count / 2
        frames.reserveCapacity(nfr)
        ab.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<nfr { frames.append(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) }
        }
        var clips: [String: Clip] = [:]
        for c in (am["clips"] as? [[String: Any]]) ?? [] {
            guard let name = c["name"] as? String else { continue }
            var ev: [(t: Float, name: String)] = []
            for e in (c["events"] as? [[Any]]) ?? [] where e.count == 2 {
                ev.append((Float((e[0] as? NSNumber)?.doubleValue ?? 0), (e[1] as? String) ?? ""))
            }
            let cl = Clip(name: name, n: (c["n"] as? NSNumber)?.intValue ?? 1, loop: (c["loop"] as? NSNumber)?.boolValue ?? false,
                          speed: Float((c["speed"] as? NSNumber)?.doubleValue ?? 0), events: ev, mask: ((c["mask"] as? String) ?? "") == "head",
                          tag: (c["tag"] as? String) ?? "", off: (c["off"] as? NSNumber)?.intValue ?? 0,
                          fps: max(1, Float((c["fps"] as? NSNumber)?.doubleValue ?? Double(DogData.fps))))
            guard cl.off / 2 + cl.n * stride <= frames.count else { continue }
            clips[name] = cl
        }
        var zones = ((m["zones"] as? [NSNumber]) ?? []).map(\.intValue)
        if zones.reduce(0, +) != nt { zones = [nt] }
        func v3d(_ key: String, _ d: SIMD3<Float>) -> SIMD3<Float> { m[key] == nil ? d : v3(m[key]) }
        func v3o(_ key: String) -> SIMD3<Float>? { m[key] == nil ? nil : v3(m[key]) }
        var paint = DogPaint()
        paint.zoneRGB = ((m["zoneRGB"] as? [Any]) ?? []).map { v3($0) }
        paint.zoneRGBYoung = ((m["zoneRGBYoung"] as? [Any]) ?? []).map { v3($0) }
        if paint.zoneRGB.count != zones.count { paint.zoneRGB = [] }
        if paint.zoneRGBYoung.count != paint.zoneRGB.count { paint.zoneRGBYoung = paint.zoneRGB }
        if let r = m["rootK"] as? NSNumber { paint.rootK = r.floatValue }
        paint.eyeRGB = v3o("eyeRGB"); paint.eyeRGBYoung = v3o("eyeRGBYoung"); paint.noseRGB = v3o("noseRGB")
        paint.eyeShape = v3o("eyeShape")
        if let r = m["eyeTilt"] as? NSNumber { paint.eyeTilt = r.floatValue }
        if let r = m["eyeYaw"] as? NSNumber { paint.eyeYaw = r.floatValue }
        if let r = m["eyePitch"] as? NSNumber { paint.eyePitch = r.floatValue }
        if let r = m["eyeGaze"] as? [NSNumber], r.count == 3 { paint.eyeGaze = SIMD3<Float>(r[0].floatValue, r[1].floatValue, r[2].floatValue) }
        if let r = m["furRough"] as? NSNumber { paint.furRough = r.floatValue }
        paint.tipTint = v3o("tipTint")
        paint.vol = FurVol(m["furVol"] as? [String: Any])
        // 0.14.90 홍채·동공·코 그물 (tools/face_parts.py 가 씀)
        if let ir = m["iris"] as? [String: Any], let r = ir["r"] as? [NSNumber], let c = ir["c"] as? [Any], r.count >= 2, c.count == r.count {
            paint.irisR = r.map(\.floatValue); paint.irisC = c.map { v3($0) }
            if let k = ir["streak"] as? NSNumber { paint.irisStreak = k.floatValue }
            if let rd = ir["round"] as? [NSNumber], rd.count == 3 { paint.irisRound = SIMD3<Float>(rd[0].floatValue, rd[1].floatValue, rd[2].floatValue) }
            else if let rd = ir["round"] as? [NSNumber], rd.count == 2 { paint.irisRound = SIMD3<Float>(rd[0].floatValue, rd[1].floatValue, 0) }      // 앞뒤 0 = 눈알 평면에서 잼 (타샤)
            let y = (ir["y"] as? [Any]) ?? []
            paint.irisY = y.count == c.count ? y.map { v3($0) } : paint.irisC
        }
        if let p = v3o("pupil") { paint.pupil = p }
        if let g = m["glint"] as? [NSNumber], g.count == 4 { paint.glint = SIMD4<Float>(g[0].floatValue, g[1].floatValue, g[2].floatValue, g[3].floatValue) }
        if let g = m["glintSoft"] as? [[NSNumber]] { paint.glintSoft = g.filter { $0.count == 6 }.map { $0.map { $0.floatValue } } }
        if let gl = m["glint"] as? [[NSNumber]] { paint.glintDots = gl.filter { $0.count == 5 }.map { $0.map(\.floatValue) } }
        if let g = m["mouthWall"] as? NSNumber { paint.mouthWall = max(0.2, min(1, g.floatValue)) }
        if let g = m["irisGlow"] as? NSNumber { paint.irisGlow = max(0, min(0.02, g.floatValue)) }
        if let nm = m["noseMesh"] as? [String: Any], let p = nm["p"] as? [NSNumber], let n = nm["n"] as? [NSNumber], let t = nm["t"] as? [NSNumber],
           p.count >= 9, p.count % 3 == 0, n.count == p.count, t.count >= 3, t.count % 3 == 0, t.allSatisfy({ $0.intValue >= 0 && $0.intValue < p.count / 3 }) {
            let pf = p.map(\.floatValue), nf = n.map(\.floatValue)
            for i in Swift.stride(from: 0, to: pf.count, by: 3) {
                paint.nosePos.append(SIMD3<Float>(pf[i], pf[i + 1], pf[i + 2]))
                paint.noseNrm.append(SIMD3<Float>(nf[i], nf[i + 1], nf[i + 2]))
            }
            paint.noseIdx = t.map { UInt32($0.intValue) }
            if let q = nm["s"] as? [NSNumber], q.count == p.count / 3 { paint.noseShade = q.map(\.floatValue) }
            paint.noseHoles = ((nm["holes"] as? [[NSNumber]]) ?? []).map { h in h.map(\.floatValue) }.filter { $0.count == 6 }
        }
        var ex: [ExtraJoint] = []
        for e in (m["extra"] as? [[String: Any]]) ?? [] {
            func fl(_ k: String) -> Float { Float((e[k] as? NSNumber)?.doubleValue ?? 0) }
            func il(_ k: String) -> Int { (e[k] as? NSNumber)?.intValue ?? 0 }
            var x = ExtraJoint(mid: (e["k"] as? String) == "mid")
            x.a = il("a"); x.b = il("b"); x.t = fl("t"); x.p = il("p"); x.src = il("src"); x.amp = fl("amp"); x.grav = fl("grav")
            x.r = v3(e["r"]); x.d = v3(e["d"]); x.group = il("g")
            // 앞의 뼈만 가리켜야 (24 뼈, 또는 앞에 나온 덧뼈) — 아니면 파일이 틀린 것: 덧뼈를 다 버림 (몸은 24 뼈로만)
            let n = J.count + ex.count
            let ok = x.mid ? (x.a >= 0 && x.a < J.count && x.b >= 0 && x.b < J.count) : (x.p >= 0 && x.p < n && x.src >= 0 && x.src < J.count)
            if !ok || x.group < 0 || x.group > 5 { ex = []; break }
            ex.append(x)
        }
        // 점 무게가 가리키는 뼈 번호가 24 뼈 + 덧뼈 안에 있어야 (아니면 이 파일은 못 씀)
        if bi.contains(where: { $0 < 0 || Int($0) >= J.count + ex.count }) { return nil }
        ex += Toes.hinges(pos: pos, bi: &bi, bw: &bw, rest: rest, pawFront: v3(m["pawFront"]), pawHind: v3(m["pawHind"]), first: J.count + ex.count)
        ex += Toes.split(pos: pos, bi: &bi, bw: &bw, rest: rest, pawFront: v3(m["pawFront"]), pawHind: v3(m["pawHind"]), first: J.count + ex.count)
        let data = DogData(kind: k, look: (m["look"] as? String) ?? model, zones: zones,
                       mouthP: v3d("mouth", SIMD3<Float>(0, 0.2165, 0.176)), mouthS: v3d("mouthS", SIMD3<Float>(0.0135, 0.0055, 0.017)),
                       tongueP: v3d("tongue", SIMD3<Float>(0, 0.2215, 0.176)), tongueS: v3d("tongueS", SIMD3<Float>(0.0078, 0.0028, 0.014)),
                       furTex: (m["fur"] as? String) ?? "fur",
                       nv: nv, nt: nt, pos: pos, nrm: nrm, comb: comb, uv: uv, fur: fur, lng: lng, bi: bi, bw: bw, idx: idx,
                       parent: parent, rest: rest, group: group, eye: v3(m["eye"]), eyeR: Float((m["eyeR"] as? NSNumber)?.doubleValue ?? 0.01),
                       nose: v3(m["nose"]), noseS: v3(m["noseS"]), pawFront: v3(m["pawFront"]), pawHind: v3(m["pawHind"]),
                       hipY: Float((m["hipY"] as? NSNumber)?.doubleValue ?? 0.137), stride: stride, frames: frames, clips: clips, extras: ex)
        data.paint = paint
        if m["mouthLow"] != nil, m["mouthLowS"] != nil { data.mouthLow = (v3(m["mouthLow"]), v3(m["mouthLowS"])) }
        if let d = m["lipDrop"] as? [String: Any], let i = d["i"] as? [NSNumber], let y = d["d"] as? [NSNumber], i.count == y.count, !i.isEmpty {
            var a = [Float](repeating: 0, count: nv)
            for (k, v) in zip(i, y) where k.intValue >= 0 && k.intValue < nv { a[k.intValue] = max(0, min(0.006, v.floatValue)) }
            data.lipDrop = a
            if let w = d["a"] as? NSNumber { data.lipDropA = max(0.05, w.floatValue) }
        }
        if let a = m["tongueArch"] as? NSNumber { data.tongueArch = max(0, min(0.02, a.floatValue)) }
        if let b = m["mouthBag"] as? NSNumber { data.mouthBag = b.intValue == 1 }
        if let z = m["mouthZone"] as? NSNumber, z.intValue >= 0, z.intValue < zones.count, zones.count > 1 { data.mouthZone = z.intValue }
        for e in (m["zoneShade"] as? [[NSNumber]]) ?? [] where e.count == 3 || e.count == 4 {
            let z = e[0].intValue, b = e[1].intValue
            if z >= 0, z < zones.count, b >= 0, b < zones.count, b != z, b != data.mouthZone { data.zoneShade[z] = (b, max(0, min(1, e[2].floatValue)), e.count == 4 && e[3].intValue == 1) }
        }
        if m["lipRGB"] != nil { data.lipRGB = v3(m["lipRGB"]) }
        if m["lidRGB"] != nil { data.lidRGB = v3(m["lidRGB"]) }
        if let l = m["lids"] as? [String: Any] { data.lids = LidSet(l, nv: nv) }
        if let w = m["whiskers"] as? [String: Any], w["pad"] != nil, let l = w["len"] as? NSNumber, l.floatValue > 0.005, l.floatValue < 0.15 {
            let thin: Float = (w["thin"] as? NSNumber)?.floatValue ?? 1
            data.whisker = (v3(w["pad"]), l.floatValue, w["rgb"] != nil ? v3(w["rgb"]) : SIMD3<Float>(0.95, 0.94, 0.90), max(0.2, min(2, thin)))
        }
        // uv1: 삼각형 뒤 nv × 2 float (0.14.40). 옛 파일엔 없음
        let o1 = nv * 84 + nt * 12
        if (m["uv1"] as? NSNumber)?.intValue == 1, body.count >= o1 + nv * 8 {
            var u1: [SIMD2<Float>] = []
            u1.reserveCapacity(nv)
            body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                func f(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
                // 0.14.47 파일 값 그대로 (v 가 위로): 기본 재질은 그림 줄 = (1 − v) × 높이 로 읽음 (도구 그림·털 무늬와 같음).
                // 0.14.40b~0.14.46 의 셰이더 그래프 재질은 거꾸로 v 가 아래로라 1 − v 로 뒤집어 넣었음 — 재질을 바꾸고 뒤집은 채 두면 샴·벵갈이 383 처럼 위장 무늬가 됨 (화면 찍기로 확인)
                for v in 0..<nv { u1.append(SIMD2<Float>(f(o1 + v * 8), f(o1 + v * 8 + 4))) }
            }
            data.uv1 = u1
            data.paintTex = m["paint"] as? String
        }
        data.cut = ShellCut(nv: nv, idx: idx, fur: fur, zones: zones, mouthZone: data.mouthZone)
        return data
    }

    private func read(_ c: Clip, _ f: Int, _ p: inout Pose) {
        let o = c.off / 2 + f * stride
        p.root = SIMD3<Float>(Float(frames[o]), Float(frames[o + 1]), Float(frames[o + 2])) / 20000
        for j in 0..<J.count {
            let k = o + 3 + j * 4
            let w = Float(frames[k]) / 32767, x = Float(frames[k + 1]) / 32767, y = Float(frames[k + 2]) / 32767, z = Float(frames[k + 3]) / 32767
            p.q[j] = simd_quatf(ix: x, iy: y, iz: z, r: w)
        }
        let e = o + 3 + J.count * 4
        p.lid = Float(frames[e]) / 8000; p.tongue = Float(frames[e + 1]) / 8000; p.wag = Float(frames[e + 2]) / 8000; p.sq = Float(frames[e + 3]) / 8000
    }

    /// 동작의 t 초 자세 (장 사이는 이어 줌). 되풀이 동작은 끝과 처음을 이음
    func sample(_ c: Clip, _ t: Float) -> Pose {
        var a = Pose(), b = Pose()
        let x = max(0, t) * c.fps
        var f0 = Int(x)
        let u = x - Float(f0)
        var f1 = f0 + 1
        if c.loop { f0 %= c.n; f1 %= c.n } else { f0 = min(f0, c.n - 1); f1 = min(f1, c.n - 1) }
        read(c, f0, &a)
        if f1 == f0 || u < 0.001 { return a }
        read(c, f1, &b)
        return Pose.mix(a, b, u)
    }

    /// 뼈 세계 행렬 (개 기준, 성견 단위 × 나이 비율). R 돌림, T 자리, S 배율
    func fk(_ p: Pose, _ gr: Growth, lift: Float = 0) -> (R: [simd_float3x3], T: [SIMD3<Float>], S: [SIMD3<Float>]) {
        var R = [simd_float3x3](repeating: matrix_identity_float3x3, count: J.count)
        var T = [SIMD3<Float>](repeating: .zero, count: J.count)
        var S = [SIMD3<Float>](repeating: SIMD3<Float>(1, 1, 1), count: J.count)
        let ly = gr.legY
        for i in 0..<J.count {
            S[i] = gr.scale[group[i]]
            let m = simd_matrix3x3(p.q[i])
            let pa = parent[i]
            if pa < 0 {
                R[i] = m
                let y0: Float = (rest[i].y - hipY) * S[i].y + hipY * ly
                T[i] = SIMD3<Float>(p.root.x, y0 + p.root.y * ly + lift, rest[i].z + p.root.z)
            } else {
                R[i] = R[pa] * m
                let d: SIMD3<Float> = (rest[i] - rest[pa]) * S[pa]
                T[i] = T[pa] + R[pa] * d
            }
        }
        return (R, T, S)
    }

    /// 24 뼈 + 덧뼈 세계 행렬 (몸 그물을 옮길 때 — 점 무게가 덧뼈를 가리킬 수 있음). 덧뼈가 없으면 fk 와 같음
    func fkAll(_ p: Pose, _ gr: Growth, lift: Float = 0) -> (R: [simd_float3x3], T: [SIMD3<Float>], S: [SIMD3<Float>]) {
        var (R, T, S) = fk(p, gr, lift: lift)
        if extras.isEmpty { return (R, T, S) }
        R.reserveCapacity(J.count + extras.count); T.reserveCapacity(J.count + extras.count); S.reserveCapacity(J.count + extras.count)
        for e in extras {
            if e.toe {
                let t: SIMD3<Float> = T[e.p] + R[e.p] * ((e.r - restAll[e.p]) * S[e.p])
                R.append(R[e.p] * simd_matrix3x3(Q.rx(Toes.bend(R[e.p], t.y - e.sole * S[e.p].y))))
                T.append(t); S.append(S[e.p])
            } else if e.mid {
                let r = simd_matrix3x3(simd_slerp(simd_quatf(R[e.a]), simd_quatf(R[e.b]), e.t))
                let pa: SIMD3<Float> = T[e.a] + R[e.a] * ((e.r - restAll[e.a]) * S[e.a])
                let pb: SIMD3<Float> = T[e.b] + R[e.b] * ((e.r - restAll[e.b]) * S[e.b])
                R.append(r); T.append(pa + (pb - pa) * e.t); S.append(S[e.a] + (S[e.b] - S[e.a]) * e.t)
            } else {
                let r0: simd_float3x3 = R[e.p] * simd_matrix3x3(simd_slerp(Q.id, p.q[e.src], e.amp))
                let cur = r0 * e.d
                var r = r0
                if simd_length(cur) > 1e-6, simd_length(e.d) > 1e-6, e.grav > 0 {
                    let qg = simd_slerp(Q.id, simd_quatf(from: simd_normalize(cur), to: simd_normalize(e.d)), e.grav)
                    r = simd_matrix3x3(qg) * r0
                }
                R.append(r); T.append(T[e.p] + R[e.p] * ((e.r - restAll[e.p]) * S[e.p])); S.append(S[e.p])
            }
        }
        return (R, T, S)
    }

    /// 가장 낮은 곳 (발바닥 넷 + 몸통 아랫면 셋) — 땅에 맞출 때. R·T·S 는 fkAll 로 (덧뼈 포함)
    /// 발바닥·몸통 점·머리(머리·턱) 점 따로 가장 낮은 곳 (몸통·머리 점은 털 눌림 더함)
    /// 0.14.49 발바닥 닿는 점 (k: J.paws 차례) — 발가락 마디가 굽은 대로. 서 있을 땐 전과 같음. 덧뼈 없이(fk) 부르면 발 뼈로만
    func sole(_ k: Int, _ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>]) -> SIMD3<Float> {
        let i = J.paws[k], pw = k < 2 ? pawFront : pawHind
        let e = J.count + extras.count - 4 + k
        guard extras.count >= 4, extras[extras.count - 4 + k].toe, R.count > e else { return T[i] + R[i] * (pw * S[i]) }
        var q: SIMD3<Float> = T[e] + R[e] * ((rest[i] + pw - restAll[e]) * S[e])
        // 발등이 누운 만큼 발바닥 쪽 살(발가락 마디 뒤)이 먼저 닿음 — 서 있으면(기울기 0) 발바닥 그대로
        let x = extras[extras.count - 4 + k]
        let lean: Float = atan2(R[i][2].y, R[i][1].y)
        let tilt: Float = sin(max(0, min(Float.pi / 2, lean)))
        let down: Float = x.sole + (x.lay - x.sole) * tilt
        q.y = min(q.y, T[e].y - down * S[e].y)
        return q
    }
    /// 발(발가락 밑·손목 뒤 살)에서 가장 낮은 높이
    func footLow(_ k: Int, _ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>]) -> Float {
        let y = sole(k, R, T, S).y
        guard extras.count >= 4 else { return y }
        let e = extras[extras.count - 4 + k], i = J.paws[k]
        return e.toe ? min(y, T[i].y - e.heel * S[i].x) : y
    }

    func lowestParts(_ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>]) -> (paw: Float, trunk: Float, head: Float, headV: Int) {
        var pl: Float = 9, tl: Float = 9, hl: Float = 9, hv = -1
        for k in 0..<4 {
            pl = min(pl, sole(k, R, T, S).y)
        }
        for (n, v) in ground.enumerated() {
            var y: Float = 0
            for k in 0..<4 {
                let w = bw[v * 4 + k]
                if w <= 0 { continue }
                let b = Int(bi[v * 4 + k])
                if b >= T.count { continue }
                y += w * (T[b] + R[b] * ((pos[v] - restAll[b]) * S[b])).y
            }
            y += groundSquash
            if groundHead[n] { if y < hl { hl = y; hv = v } } else { tl = min(tl, y) }
        }
        return (pl, tl, hl, hv)
    }

    /// 땅 맞춤 점(몸통·머리·턱 겉면)을 지금 뼈로 옮겨 머리·목인지와 함께 하나씩 넘김 (몸 기준, 성견 단위) — 그릇 테두리에 닿는지 보는 데 씀 (0.14.56)
    func eachGround(_ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>], _ body: (_ q: SIMD3<Float>, _ head: Bool) -> Void) {
        for (n, v) in ground.enumerated() {
            var q = SIMD3<Float>(0, 0, 0), sum: Float = 0
            for k in 0..<4 {
                let w = bw[v * 4 + k]
                let b = Int(bi[v * 4 + k])
                if w <= 0 || b >= T.count { continue }
                q += w * (T[b] + R[b] * ((pos[v] - restAll[b]) * S[b]))
                sum += w
            }
            if sum > 0.9 { body(q / sum, groundHead[n]) }
        }
    }

    func lowest(_ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>]) -> Float {
        var lo: Float = 9
        for k in 0..<4 {
            lo = min(lo, sole(k, R, T, S).y)
        }
        // 몸 겉면 점들을 실제로 옮겨 가장 낮은 곳 (0.7.0 까지는 몸통 뼈 아래 5cm 로 어림해서, 배를 보이고 눕거나
        // 옆으로 누우면 등·머리가 바닥 속으로 최대 9cm 파묻혔음 — 머리는 아예 셈에 없었음)
        // 몸통·머리·꼬리 겉면은 털 길이만큼(최대 2.5cm, 성견 몸 단위 — 0.14.36 groundSquash)까지 바닥에 눌려도 됨 — 엎드리면 가슴·배 털이 바닥에 닿아 납작해지는 만큼.
        // 그 이상 내려가면(배를 보이고 눕기·옆으로 눕기에서 등·옆구리) 그만큼 들어 올림
        let squash: Float = groundSquash
        for v in ground {
            var y: Float = 0
            for k in 0..<4 {
                let w = bw[v * 4 + k]
                if w <= 0 { continue }
                let b = Int(bi[v * 4 + k])
                if b >= T.count { continue }
                y += w * (T[b] + R[b] * ((pos[v] - restAll[b]) * S[b])).y
            }
            lo = min(lo, y + squash)
        }
        return lo
    }
}
