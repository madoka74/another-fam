import Foundation
import UIKit
import RealityKit
import simd
import Metal
import ImageIO

/// 말티즈 몸 그리기: 뼈를 따라 휜 몸 그물을 여러 겹(껍데기)으로 부풀려 털을 냄.
/// - 겹마다 털 높이 무늬(fur_h, 흰색 = 높음)를 '불투명도'로 쓰고 문턱을 올림 → 위로 갈수록 가닥이 가늘어짐 (오려 내기라 앞뒤가 정확하고 깊이도 씀)
/// - 털은 결(빗어 내린 방향) + 중력으로 처지고, 움직이면 뒤따라 출렁이며, 바닥·앉은 면 아래로는 내려가지 않음(눌림)
/// - 휘는 계산(점 4천 × 겹)은 메인 스레드 밖에서, 끝나면 몸·머리·턱 자리와 함께 한꺼번에 놓음 (따로 놓으면 눈·코가 털과 어긋남 — 어나더 스페이스 0.5.67 교훈)
struct DogVert {
    var p: SIMD3<Float>
    var n: SIMD3<Float>
    /// 털 가닥 무늬 좌표 — 0.14.47 빛깔 그림으로 칠한 몸(샴·벵갈)은 몸을 펼친 그림 좌표(uv1)
    var uv: SIMD2<Float>
}

/// 0.14.102 털 겹 점 하나 (20바이트): 자리 + 법선(16비트). 무늬 좌표는 움직이지 않아 따로 한 번만 담음 — 전엔 좌표까지 48바이트를 화면마다 겹마다 다시 옮겼음
struct ShellVert {
    var x: Float, y: Float, z: Float
    var nx: Int16, ny: Int16, nz: Int16, nw: Int16
}

/// 0.14.102 털에 든 시간 (이상 기록의 '화면 속도' 칸이 1분마다 모아 적고 비움): 메인에서 그릇에 옮긴 시간 · 뒤에서 셈한 시간 · 앞 셈이 안 끝나 밀린 번 수
@MainActor enum FurTime {
    static var move: Double = 0, moves = 0, skin: Double = 0, skins = 0, late = 0
    static func clear() { move = 0; moves = 0; skin = 0; skins = 0; late = 0 }
}

struct SkinJob: Sendable {
    var pose = Pose()
    var growth = Growth.at(400)
    var lift: Float = 0
    var gravity = SIMD3<Float>(0, -1, 0)           // 개 기준 아래 방향
    var floorN = SIMD3<Float>(0, 1, 0)             // 바닥(앉은 면) — 개 기준, 성견 단위
    var floorD: Float = 0
    /// 바닥 면이 있는 곳 (개 기준 xz 직사각형: 가운데·가로 방향·가로/세로 반) — 반이 음수면 끝없는 바닥 (0.13.39).
    /// 높은 곳(의자·스툴) 가장자리에 누우면 면 밖으로 나간 엉덩이·배 털까지 면 높이로 눌려 허공에 납작한 판이 생겼음
    var floorC = SIMD2<Float>(0, 0)
    var floorAx = SIMD2<Float>(1, 0)
    var floorHalf = SIMD2<Float>(-1, -1)
    /// 그 면 밖의 바닥 높이 (개 기준, 방 바닥) — 방석·침대 가장자리 밖으로 나간 몸은 방 바닥에서 눌림
    var floorOut: Float = -9
    /// 터널 (0.14.9): 개 기준 → 터널 기준 좌표 (tunM · q + tunO) 와 그 거꾸로. tunOn 이면 털·몸 점을 터널 안쪽 단면(Specs.tunnelClamp 와 같은 계산) 안으로 누름.
    /// 0.14.1 은 바닥 폭(±10.4cm)의 세로 판으로 옆만 눌러, 판이 원보다 넓은 위쪽(25cm 위)에서 등 털이 천 위로 나왔고,
    /// 터널 놀이(scratch) 동안 몸이 터널에서 멀리 있어도(입구로 걸어가는 중) 켜져 온몸이 터널 길이 쪽으로 납작하게 끌려가 길게 늘어났음
    var tunOn = false
    var tunM = matrix_identity_float3x3
    var tunO = SIMD3<Float>(0, 0, 0)
    var tunMinv = matrix_identity_float3x3
    /// 터널 단면 원의 가운데 높이 · 안쪽 반지름(천에서 띄운 만큼 뺀 값) · 길이 반 (터널 기준 m, Specs 에서 채움 — 아이폰 앱은 FamCore 가 없어 값으로 받음)
    var tunCY: Float = 0.125, tunR: Float = 0.157, tunHalfLen: Float = 0.5
    var sway = SIMD3<Float>(0, 0, 0)               // 움직임에 뒤따르는 털 출렁임 (개 기준)
    var shells = 18
    var eyeOpen: Float = 1                         // 나이 (갓난 강아지는 감김)
}

/// 0.14.30: 껍데기 점을 담는 그릇을 팸마다 하나 두고 되씀 (전엔 화면마다 점 수 × 겹(벵갈 약 30만 개, 10MB)을 새로 만들고 버려
/// 아이폰이 금방 뜨거워졌음). 한 팸의 계산은 늘 하나씩만 돌아(busy) 그릇 하나로 충분함
final class SkinBuf: @unchecked Sendable {
    var v: [ShellVert] = []
}

private final class SkinResult: @unchecked Sendable {
    let buf: SkinBuf
    let ks: [Int], at: [Int]                       // 겹 번호 · 그릇에서 그 겹이 시작하는 자리
    var sec: Double = 0                            // 셈한 시간 (초)
    let R: [simd_float3x3], T: [SIMD3<Float>], S: [SIMD3<Float>]
    let job: SkinJob
    let lo: SIMD3<Float>, hi: SIMD3<Float>
    let painted: Bool                              // 0.14.47 점 좌표가 빛깔 그림 좌표인지 (재질과 같은 때에 바꿈)
    init(_ v: SkinBuf, _ ks: [Int], _ at: [Int], _ R: [simd_float3x3], _ T: [SIMD3<Float>], _ S: [SIMD3<Float>], _ j: SkinJob, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>, _ painted: Bool) {
        self.painted = painted; buf = v; self.ks = ks; self.at = at; self.R = R; self.T = T; self.S = S; job = j; self.lo = lo; self.hi = hi
    }
}

/// 겹 수 (어느 스레드에서나 읽음)
enum SkinK {
    static let N = 18
    /// 0.14.87 깊이 숨 쉴 때 갈비·배가 부푸는 비율 (옆, 위아래) — tools/preview.py BREATH 와 같은 값
    static let ribs = SIMD2<Float>(0.045, 0.030), gut = SIMD2<Float>(0.070, 0.050)
}

/// 0.14.30: 여러 팸의 털 계산이 한 줄로 서서 기다리지 않고 나란히 돎 (팸 여섯이면 전엔 한 팸이 다섯 팸의 계산이 끝나길 기다려
/// 털이 몸보다 늦게 따라왔음). 한 팸 안의 계산은 busy 로 늘 하나씩
private let skinQueue = DispatchQueue(label: "dog.skin", qos: .userInitiated, attributes: .concurrent)

@MainActor
final class DogSkin {
    static let N = SkinK.N
    /// 0.14.47 자동 시험(SimTests)만: 털 겹을 그리지 않음 — 뼈·자리·이상 감시는 그대로 셈. 앱에서는 늘 false.
    /// 가상 맥의 그래픽이 실제보다 몇 배 빨리 도는 시험의 몸 그리기를 못 버티고 죽어(고양이 점프) 시험이 끝나지 못했음
    static var noDraw = false
    let entity = Entity()
    private let D: DogData
    var data: DogData { D }
    private let sortGroup = ModelSortGroup(depthPass: nil)       // 0.14.91
    private var meshes: [LowLevelMesh?] = []           // 안 그리는 겹(ShellCut.draws)은 nil
    private var shells: [ModelEntity] = []
    private let headPivot = Entity(), jawPivot = Entity()
    private var eyes: [ModelEntity] = [], eyeRest: [SIMD3<Float>] = []
    private var eyeS = SIMD3<Float>(1, 1, 1)          // 눈 크기 (고양이 0.85·아몬드 꼴)
    private var eyeHolders: [Entity] = []
    private var eyeInner: [[ModelEntity]] = []           // 고양이: 홍채·동공
    /// 0.14.44 수염 (한쪽씩, 패드가 원점): 어린 팸은 머리를 크게 그리는 만큼 수염이 길어지지 않게 머리 배율의 제곱근으로 되돌림
    private var whiskerEnts: [ModelEntity] = []
    private var tongueMesh: LowLevelMesh?, tongueShape: TongueShape?
    private var tongueNow = SIMD2<Float>(repeating: -9)              // 지금 그물의 (혀 값, 턱 벌림)
    private var mouthWall: ModelEntity?
    private var palate: ModelEntity?, throatBall: ModelEntity?, palateK: Float = 1      // 0.14.53
    private var busy = false
    private var pending: SkinJob?
    private let buf = SkinBuf()
    private var first = true
    private var tone: Float = -1
    /// 마지막으로 놓은 뼈 자리 (개 기준, 성견 단위) — 머리·입 자리를 물을 때
    private(set) var T = [SIMD3<Float>](repeating: .zero, count: J.count)
    private(set) var R = [simd_float3x3](repeating: matrix_identity_float3x3, count: J.count)
    private(set) var S = [SIMD3<Float>](repeating: SIMD3<Float>(1, 1, 1), count: J.count)

    static func texture(_ name: String, raw: Bool) -> TextureResource? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Model"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return try? TextureResource.generate(from: cg, options: .init(semantic: raw ? .raw : .color))
    }

    static let repeatSampler: MaterialParameters.Texture.Sampler = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.sAddressMode = .repeat
        d.tAddressMode = .repeat
        d.maxAnisotropy = 4
        return MaterialParameters.Texture.Sampler(d)
    }()

    /// 털 무늬 (종류마다: 말티즈 fur_*, 친칠라 cat_fur_* — 0.12.0)
    private static var texC: [String: TextureResource] = [:]
    private static var texH: [String: TextureResource] = [:]
    private static var hBytes: [String: [UInt8]] = [:], hW: [String: Int] = [:], hH: [String: Int] = [:]
    private static var masks: [String: TextureResource] = [:]

    /// 높이 무늬(fur_h)를 문턱으로 자른 흑백 무늬 (문턱 0.01 단위로 한 번만 만듦)
    static func mask(_ thr: Float, _ fur: String = "fur") -> TextureResource? {
        let key = Int((thr * 100).rounded())
        let mk = "\(fur)|\(key)"
        if let t = masks[mk] { return t }
        if hBytes[fur] == nil {
            guard let r = heightBytes(fur) else { return nil }
            hBytes[fur] = r.p; hW[fur] = r.w; hH[fur] = r.h
        }
        guard let hb = hBytes[fur], let W = hW[fur], let H = hH[fur],
              let img = maskImage(hb, W, H, key),
              let tex = try? TextureResource.generate(from: img, options: .init(semantic: .raw)) else { return nil }
        masks[mk] = tex
        return tex
    }

    /// 0.14.91 가는 털 무늬 (겹 k 한 장): 몸 파일 furVol 의 그림을 겹마다 오려 씀. loose 만큼 옅은 곳을 덜어 내면(더러움·노년) 가닥이 뭉치고 성겨짐
    private static var volBytes: [String: (p: [UInt8], w: Int, h: Int)] = [:]
    private static func volKey(_ v: FurVol, _ k: Int, _ loose: Float) -> String { "\(v.tex)|\(k)|\(Int((loose * 100).rounded()))" }
    private static func volTexture(_ v: FurVol, _ k: Int, _ loose: Float) -> TextureResource? {
        let key = volKey(v, k, loose)
        if let t = masks[key] { return t }
        if volBytes[v.tex] == nil { volBytes[v.tex] = grayBytes(v.tex) }
        guard let b = volBytes[v.tex], let img = volImage(b, v, k, loose), let t = try? TextureResource.generate(from: img, options: .init(semantic: .raw)) else { return nil }
        masks[key] = t
        return t
    }
    /// 깨끗함·노년에 따라 덜어 낼 양 (cutoff 의 clean·thin 몫과 같은 뜻)
    nonisolated private static func volLoose(_ k: Int, clean: Float, thin: Float) -> Float {
        let t = Float(k) / Float(SkinK.N - 1)
        let g = Q.interp(clean, [0, 0.25, 0.5, 0.75, 1], [0.86, 0.64, 0.34, 0.06, 0])
        return min(0.6, thin * 0.20 * t + g * g * 0.50 * t)
    }
    nonisolated private static func volImage(_ b: (p: [UInt8], w: Int, h: Int), _ v: FurVol, _ k: Int, _ loose: Float) -> CGImage? {
        let n = v.size, i = k - 1, x0 = (i % v.cols) * n, y0 = (i / v.cols) * n
        guard i >= 0, i < v.n, x0 + n <= b.w, y0 + n <= b.h else { return nil }
        var lut = [UInt8](repeating: 0, count: 256)
        for q in 0..<256 { lut[q] = UInt8(max(0, min(255, (Float(q) / 255 - loose) / (1 - loose) * 255 + 0.5))) }
        var out = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { out[y * n + x] = lut[Int(b.p[(y0 + y) * b.w + x0 + x])] } }
        guard let prov = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    nonisolated private static func heightBytes(_ fur: String) -> (p: [UInt8], w: Int, h: Int)? { grayBytes(fur + "_h") }
    nonisolated private static func grayBytes(_ name: String) -> (p: [UInt8], w: Int, h: Int)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Model"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (buf, w, h) : nil
    }

    nonisolated private static func maskImage(_ hb: [UInt8], _ W: Int, _ H: Int, _ key: Int) -> CGImage? {
        let cut = UInt8(min(255, max(0, Float(key) * 2.55)))
        var out = [UInt8](repeating: 0, count: W * H)
        for i in 0..<out.count where hb[i] >= cut { out[i] = 255 }
        guard let prov = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: W,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 겹 k 의 털 가닥 문턱 (구역 재질 shellMat 과 같은 식 — 미리 만들기 warm 도 이것을 씀)
    nonisolated private static func cutoff(_ k: Int, clean: Float, thin: Float) -> Float {
        let t = Float(k) / Float(SkinK.N - 1)
        let g = Q.interp(clean, [0, 0.25, 0.5, 0.75, 1], [0.86, 0.64, 0.34, 0.06, 0])
        return min(0.95, 0.08 + 0.84 * t * t + thin * 0.12 * t + g * g * 0.22 * t)
    }

    /// 0.14.60 (아이폰): 이 몸이 이 깨끗함·성김으로 그려질 때 쓸 무늬를 메인 스레드 밖에서 미리 만들어 둠.
    /// 전엔 처음 그리는 순간 메인 스레드가 무늬 17장을 한꺼번에 만들며 화면을 세웠음
    static func warm(_ d: DogData, clean: Float, thin: Float, age: Double) async {
        let fur = d.furTex
        if texC[fur] == nil { texC[fur] = await textureLater(fur + "_c", raw: false) }
        if texH[fur] == nil { texH[fur] = await textureLater(fur + "_h", raw: true) }
        let cq = Float(PetState.cleanStep(clean)) / 20
        if let a = FurPaint.Ask(d, dark: darkOf(d, age), clean: cq), await FurPaint.bake(a) != nil { return }       // 빛깔 그림 몸은 문턱 무늬를 쓰지 않음
        if let v = d.paint.vol {                                   // 0.14.91 가는 털: 겹 무늬를 미리
            if volBytes[v.tex] == nil { volBytes[v.tex] = await Task.detached(priority: .userInitiated, operation: { DogSkin.grayBytes(v.tex) }).value }
            guard let b = volBytes[v.tex] else { return }
            for k in 1..<N where d.cut.draws(k) {
                let lo = volLoose(k, clean: cq, thin: thin), key = volKey(v, k, lo)
                if masks[key] != nil { continue }
                guard let img = await Task.detached(priority: .userInitiated, operation: { DogSkin.volImage(b, v, k, lo) }).value else { continue }
                if let t = try? await TextureResource(image: img, options: .init(semantic: .raw)) { masks[key] = t }
            }
            return
        }
        if hBytes[fur] == nil, let r = await Task.detached(priority: .userInitiated, operation: { DogSkin.heightBytes(fur) }).value {
            hBytes[fur] = r.p; hW[fur] = r.w; hH[fur] = r.h
        }
        guard let hb = hBytes[fur], let W = hW[fur], let H = hH[fur] else { return }
        for k in 1..<N where d.cut.draws(k) {
            let key = Int((cutoff(k, clean: cq, thin: thin) * 100).rounded()), mk = "\(fur)|\(key)"
            if masks[mk] != nil { continue }
            guard let img = await Task.detached(priority: .userInitiated, operation: { DogSkin.maskImage(hb, W, H, key) }).value else { continue }
            if let t = try? await TextureResource(image: img, options: .init(semantic: .raw)) { masks[mk] = t }
        }
    }

    private static func textureLater(_ name: String, raw: Bool) async -> TextureResource? {
        let img: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Model"),
                  let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        guard let img else { return nil }
        return try? await TextureResource(image: img, options: .init(semantic: raw ? .raw : .color))
    }

    /// 단색 재질 (아이폰 앱에도 들어가는 파일이라 Props 의 Geo 를 쓰지 않음)
    static func plain(_ c: SIMD3<Float>, rough: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color(c))
        m.roughness = .init(floatLiteral: rough)
        return m
    }

    static func color(_ c: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(min(1, max(0, c.x))), green: CGFloat(min(1, max(0, c.y))), blue: CGFloat(min(1, max(0, c.z))), alpha: 1)
    }

    /// 친칠라 털 끝 물듦 (tools/preview.py catColor 와 같은 식): 구역(0 흰색 ~ 3 진함)마다 이 높이(겹 비율)부터 끝까지 은회색으로.
    /// 아기 고양이는 끝털이 조금 더 짙음(친칠라 새끼는 짙게 태어나 옅어짐)
    /// 0.12.6: 사진처럼 따뜻한 상아빛 털에 은회색이 아닌 옅은 회갈색(토프) 끝털, 끝털이 조금 더 아래부터 물듦
    /// 친칠라 끝털 (0.12.8, tools/preview.py 와 같음): 털 끝 30% 쯤만 은회색으로 — 0.12.7 까지는 끝털이 길고 갈색빛이 짙어(아기는 더)
    /// 어두운 방에서 몸이 회갈색으로 보였음(사진 1). 구역 4 = 크림빛(눈 안쪽·콧등·귀 끝)
    private static let tipStart: [Float] = [2, 0.70, 0.60, 0.50, 2]
    /// 0.13.6: 사용자가 준 친칠라 사진처럼 끝털이 은회색이 아닌 옅은 베이지·크림빛 (얼굴·귀·등·꼬리가 따뜻하게 물듦)
    private static let tipColor: [SIMD3<Float>] = [SIMD3<Float>(1, 1, 1), SIMD3<Float>(0.86, 0.82, 0.77), SIMD3<Float>(0.79, 0.75, 0.70), SIMD3<Float>(0.70, 0.66, 0.61), SIMD3<Float>(1, 1, 1)]   // 0.13.27: 끝털을 덜 누렇게 (실내 빛에서 몸 전체가 황금빛으로 보였음 — 사진은 흰 털에 옅은 회갈색 끝)

    /// 겹 k·구역 z 의 재질. clean(0~1)이 낮으면 누렇게, thin(노견)이면 털이 성김
    /// 코카스패니얼 빛깔 구역 (0.12.6, tools/preview.py 와 같음): 0 옅은 크림(주둥이·턱·가슴 아래), 1 황금빛(몸), 2 짙은 황금빛(귀·등·머리 위).
    /// 뿌리는 조금 짙고 끝으로 갈수록 밝음
    private static let cockerZone: [SIMD3<Float>] = [SIMD3<Float>(0.94, 0.80, 0.58), SIMD3<Float>(0.90, 0.70, 0.44), SIMD3<Float>(0.82, 0.52, 0.25)]

    private static func shellMat(_ k: Int, clean: Float, thin: Float, kind: Kind = .dog, zone: Int = 0, dark: Float = 0, fur: String = "fur", look: String = "", paint: DogPaint = DogPaint(),
                                 lip: SIMD3<Float> = .zero, lipAmt: Float = 0) -> RealityKit.Material {
        let t: Float = paint.vol?.height(k, of: N) ?? Float(k) / Float(N - 1)
        // 0.13.85 더러움 20단계 (clean 은 setTone 에서 0.05 단위로 맞춰 옴): 전엔 가장 더러워도 흰 털이 살짝 누레지는 정도(10단계)라 거의 구분이 안 갔음.
        // 이제 더러울수록 ① 흙빛(회갈색)으로 어두워지고 ② 털끝이 뭉쳐 듬성해 보이며(가닥 문턱 ↑) ③ 끝으로 갈수록 덜 밝아짐(먼지가 앉은 끝털)
        let dirty = max(0, min(1, 1 - clean))
        // 0.13.97 체감 곡선: 게이지가 초록(0.5 위)일 땐 거의 그대로, 주황(0.5~0.25)부터 뚜렷이 칙칙·누렇게, 빨강(0.25 아래)은 흙먼지에 절어
        // 확 어둡고 뭉친 털. 전엔 더러움만큼 고르게(곱하기) 섞어, 빨강에 와도 흰 털이 조금 누레진 정도 · 갈색 코카는 거의 그대로였음
        let grimeA = Q.interp(clean, [0, 0.25, 0.5, 0.75, 1], [0.86, 0.64, 0.34, 0.06, 0])
        var base = SIMD3<Float>(0.80 + 0.20 * t, 0.75 + 0.24 * t, 0.70 + 0.27 * t)
        if kind == .cat {
            // 페르시안 털: 뿌리는 그늘진 크림, 끝으로 갈수록 밝은 흰색 (0.12.8: 뿌리를 조금 어둡게 해 털 속 깊이가 보이게)
            let w = SIMD3<Float>(0.80 + 0.18 * t, 0.76 + 0.21 * t, 0.71 + 0.24 * t)
            base = w
            let z = max(0, min(4, zone))
            if z == 4 {
                // 0.13.26: 눈 둘레·콧등 줄·귀 끝 크림 구역도 흰 털 그대로 — 살구빛(0.12.8~)은 실제로 주황·분홍 얼룩으로 보였고
                // 사용자가 준 친칠라 정면 사진들엔 없음 (흰 얼굴에 분홍 코, 눈가 검은 테만)
                base = w
            } else {
                let st = tipStart[z] - 0.04 * dark
                if t > st {
                    let u = min(1, (t - st) / 0.30)
                    let tc = tipColor[z] * (1 - 0.12 * dark)
                    base = w + (tc - w) * u
                }
            }
        }
        if look == "cocker" { base = cockerZone[max(0, min(2, zone))] * (0.82 + 0.18 * t) }
        // 0.14.16 품종 빛깔 값이 몸 파일에 있으면 (샴): 구역 빛깔을 새끼(dark 1)~다 자란(dark 0) 사이로 섞고, 뿌리는 rootK 만큼 그늘
        var painted: SIMD3<Float>?
        if !paint.zoneRGB.isEmpty {
            let z = max(0, min(paint.zoneRGB.count - 1, zone))
            painted = paint.zoneRGB[z] + (paint.zoneRGBYoung[z] - paint.zoneRGB[z]) * dark
            base = painted! * (paint.rootK + (1 - paint.rootK) * t)
            // 0.14.28 털 끝 빛 (닥스훈트 푸르스름한 광택 · 벵갈 금빛 글리터): 끝으로 갈수록 (t²) 곱함
            if let tt = paint.tipTint { base = base * (SIMD3<Float>(1, 1, 1) + (tt - SIMD3<Float>(1, 1, 1)) * (t * t)) }
        }
        if let v = paint.vol { base = v.color(t, zone: zone, dark: dark) }
        // 흙먼지 빛: 흰·밝은 털은 누런 잿빛 흙색으로 어두워지고, 짙은 털(코카)은 윤기가 빠져 잿빛으로 칙칙해짐 — 털 끝일수록 조금 더
        func grimed(_ b: SIMD3<Float>, _ tt: Float) -> SIMD3<Float> {
            let lum = simd_dot(b, SIMD3<Float>(0.3, 0.59, 0.11))
            let grime: SIMD3<Float> = lum > 0.5 ? SIMD3<Float>(0.47, 0.40, 0.31) : SIMD3<Float>(0.36, 0.31, 0.26)
            return b + (grime - b) * (grimeA * (0.85 + 0.15 * tt))
        }
        // 0.14.42 입 둘레 구역: 본래 빛깔을 입술 빛(lip) 쪽으로 섞음
        func lipped(_ b: SIMD3<Float>) -> SIMD3<Float> { lipAmt > 0 ? b + (lip - b) * lipAmt : b }
        let c: SIMD3<Float> = grimed(lipped(base), t)
        var m = PhysicallyBasedMaterial()
        // 0.14.28: 품종 털 거칠기 (짧고 매끈한 털은 윤기) — 뿌리 쪽은 그대로 거칠고 끝으로 갈수록 그 값
        let fr: Float = (paint.vol?.rough ?? paint.furRough).map { 0.92 + ($0 - 0.92) * t } ?? 0.92
        m.roughness = .init(floatLiteral: fr)
        m.metallic = .init(floatLiteral: 0)
        if let v = paint.vol {
            // 0.14.91 가는 털: 속 겹은 오려 내기(깊이도 씀), blendFrom 부터는 털이 덮은 만큼만 비치게 섞음 (깊이는 재기만, 겹 차례는 addShell 의 ModelSortGroup)
            m.baseColor = .init(tint: color(c))
            guard k > 0 else { return m }
            if let tc = texC[fur] { var pc = MaterialParameters.Texture(tc); pc.sampler = repeatSampler; m.baseColor = .init(tint: color(c), texture: pc) }
            guard let tx = volTexture(v, k, volLoose(k, clean: clean, thin: thin)) else { return m }
            var pm = MaterialParameters.Texture(tx)
            pm.sampler = repeatSampler
            m.blending = .transparent(opacity: .init(scale: 1, texture: pm))
            if k < v.blendFrom { m.opacityThreshold = 0.5 } else {
                m.writesDepth = false
                // 투명 섞기에서도 반사광은 비치는 만큼 줄지 않고 겹마다 그대로 더해짐 → 비껴 보이는 털(볼 아래, 다리 사이, 꼬리 가장자리)이
                // 겹 수만큼 하얗게 번쩍였음 (0.14.91 앱 화면). 섞는 겹은 반사광을 끔 — 윤기는 속 겹에만
                m.specular = .init(floatLiteral: 0)
                m.roughness = .init(floatLiteral: 1)
            }
            return m
        }
        if k == 0 {
            var skin0: SIMD3<Float> = look == "cocker" ? cockerZone[max(0, min(2, zone))] * 0.82 : (kind == .cat ? SIMD3<Float>(0.80, 0.76, 0.71) : SIMD3<Float>(0.90, 0.86, 0.82))
            if let pc = painted { skin0 = pc * paint.rootK }
            m.baseColor = .init(tint: color(grimed(lipped(skin0), 0)))
            return m
        }
        if let tc = texC[fur], let th = texH[fur] {
            var pc = MaterialParameters.Texture(tc)
            pc.sampler = repeatSampler
            // 털 가닥 = 높이 무늬가 문턱을 넘는 곳. 그 자리는 완전히 불투명(0 아니면 1인 겹마다의 무늬)
            // 0.5.0 까지: 높이 무늬를 그대로 불투명도로 써서, 문턱을 넘은 가닥도 높이값(0.1~0.9)만큼 반투명 → 몸이 비쳐 보였음
            // 더러우면 털이 뭉쳐 가닥이 듬성해 보임 (빨강에선 뚜렷이 엉킨 털)
            let thr = cutoff(k, clean: clean, thin: thin)
            _ = dirty
            m.baseColor = .init(tint: color(c), texture: pc)
            if let mk = mask(thr, fur) {
                var pm = MaterialParameters.Texture(mk)
                pm.sampler = repeatSampler
                m.blending = .transparent(opacity: .init(scale: 1, texture: pm))
                m.opacityThreshold = 0.5
            } else {
                var ph = MaterialParameters.Texture(th)
                ph.sampler = repeatSampler
                m.blending = .transparent(opacity: .init(scale: 1, texture: ph))
                m.opacityThreshold = thr
            }
        } else {
            m.baseColor = .init(tint: color(c))
        }
        return m
    }

    /// 이 몸의 재질 (겹마다 구역 수만큼)
    /// 0.14.40: 입 안 구역은 털 없는 살빛 · 빛깔 그림이 있는 몸(샴·벵갈)은 그림 재질 하나를 모든 구역에 — 그림이 아직 안 구워졌거나 못 쓰면 구역 빛깔
    private func mats(_ k: Int, clean: Float, thin: Float) -> [RealityKit.Material] {
        let painted = paintMat(k, thin: thin)
        return (0..<max(1, D.zones.count)).map { z in
            if z == D.mouthZone { return DogSkin.mouthMat(k, clean: clean) }
            if let pm = painted { return pm }
            if let sh = D.zoneShade[z] {
                return DogSkin.shellMat(k, clean: clean, thin: thin, kind: D.kind, zone: sh.base, dark: dark, fur: D.furTex, look: D.look, paint: D.paint, lip: sh.lid ? D.lidRGB : D.lipRGB, lipAmt: sh.amt)
            }
            return DogSkin.shellMat(k, clean: clean, thin: thin, kind: D.kind, zone: z, dark: dark, fur: D.furTex, look: D.look, paint: D.paint)
        }
    }

    /// 입 안 살빛 (0.14.40): 입천장·잇몸·입바닥 — 털 없음(맨살 겹만 그림). 살짝 촉촉하게
    static let mouthRGB = SIMD3<Float>(0.80, 0.50, 0.52)
    private static func mouthMat(_ k: Int, clean: Float) -> RealityKit.Material {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color(mouthRGB * (0.92 + 0.08 * min(1, clean * 2))))
        m.roughness = .init(floatLiteral: 0.45)
        if k > 0 {
            // 0.14.49 털 겹에서는 그리지 않음: 입술 끝 점은 털이 있어, 겹마다 입 안 살이 얼굴 밖으로 넓은 판처럼 번져 나왔음 (벌린 입 옆 납작한 조각)
            m.blending = .transparent(opacity: .init(floatLiteral: 0))
            m.opacityThreshold = 0.5
        }
        return m
    }

    /// 빛깔 그림 재질 (겹 k): 털 가닥(높이 무늬 문턱)·뿌리 그늘·털끝 빛은 구역 재질(shellMat)과 같은 식, 빛깔만 그림에서.
    /// 0.14.47: 셰이더 그래프(FurPaint.usda) 대신 구역 재질과 같은 기본 재질(PhysicallyBasedMaterial) — 셰이더 그래프로 칠한 털 겹을
    /// 시스템이 창 유리 흐림 단계에서 그리다 화면 그리기 프로그램(backboardd)이 죽었음. 기본 재질은 무늬 좌표가 하나라, 털 가닥 높이 무늬를 몸을 펼친 좌표에 미리 깔아 둠(FurPaint)
    private func paintMat(_ k: Int, thin: Float) -> RealityKit.Material? {
        guard shownPaint, let pc = paintC, let ph = paintH else { return nil }
        let t = Float(k) / Float(DogSkin.N - 1)
        let g = FurPaint.grime(lastPaintClean)
        let rk = D.paint.rootK
        var mul = SIMD3<Float>(repeating: rk + (1 - rk) * t)
        if let tt = D.paint.tipTint { mul = mul * (SIMD3<Float>(1, 1, 1) + (tt - SIMD3<Float>(1, 1, 1)) * (t * t)) }
        let rough: Float = D.paint.furRough.map { 0.92 + ($0 - 0.92) * t } ?? 0.92
        var m = PhysicallyBasedMaterial()
        var bc = MaterialParameters.Texture(pc)
        bc.sampler = DogSkin.repeatSampler
        m.baseColor = .init(tint: DogSkin.color(mul), texture: bc)
        m.roughness = .init(floatLiteral: rough)
        m.metallic = .init(floatLiteral: 0)
        if k > 0 {
            var op = MaterialParameters.Texture(ph)
            op.sampler = DogSkin.repeatSampler
            m.blending = .transparent(opacity: .init(scale: 1, texture: op))
            let loose: Float = thin * 0.12 * t + g * g * 0.22 * t
            m.opacityThreshold = min(0.95, 0.08 + 0.84 * t * t + loose)
        }
        return m
    }

    /// 0.14.47 빛깔 그림 (구운 것): 높이 무늬 paintH · 빛깔 paintC. 아직 없으면 구역 빛깔로 그리다가 다 구워지면 바꿈
    private var paintH: TextureResource?, paintC: TextureResource?
    private var paintKey = ""
    private var lastPaintClean: Float = 1
    private var shownPaint = false
    private var paintReady: Bool { paintH != nil && paintC != nil }
    private var lastJob: SkinJob?

    /// 이 깨끗함·나이의 빛깔 그림을 부탁함 — 구워 둔 것이 있으면 바로, 없으면 다 구워진 뒤 다시 그림
    private func askPaint(clean: Float) {
        guard D.paintTex != nil, let p = FurPaint.Ask(D, dark: dark, clean: clean), p.key != paintKey else { return }
        paintKey = p.key
        if let h = FurPaint.heights[p.hKey], let c = FurPaint.cached(p.key) { paintH = h; paintC = c; lastPaintClean = clean; return }
        Task { [weak self] in
            guard let t = await FurPaint.bake(p), let self, self.paintKey == p.key else { return }
            self.paintH = t.h; self.paintC = t.c; self.lastPaintClean = clean
            if self.shownPaint { self.dress() } else if let j = self.lastJob { self.update(j) }
        }
    }

    /// 겹마다 지금 빛깔의 재질을 입힘
    private func dress() {
        for k in shells.indices { shells[k].model?.materials = mats(k, clean: lastClean, thin: lastThin) }
    }
    /// 아기 고양이 끝털 짙음 (0 ~ 1)
    private var dark: Float = 0

    /// 0.14.60 (아이폰): 화면을 세우지 않고 몸을 짓기 — 무늬·재료는 warm 이 미리 만들고, 겹은 한 장씩 사이사이 화면에 자리를 내주며 지음.
    /// 빛깔·눈도 그 팸 것으로 맞춰 두고 첫 자세까지 놓은 뒤 돌려줌 (붙이는 순간 할 일이 남지 않게)
    static func make(_ d: DogData, clean: Float, thin: Float, age: Double, pose: SkinJob) async -> DogSkin? {
        await warm(d, clean: clean, thin: thin, age: age)
        guard let s = DogSkin(d, later: true) else { return nil }
        s.dark = darkOf(d, age)
        s.setTone(clean: clean, thin: thin, age: age)               // 겹이 아직 없어 값과 빛깔 그림만 맞춤
        s.shownPaint = s.paintReady
        for k in 0..<N {
            guard s.addShell(k) else { return nil }
            await Task.yield()
        }
        s.finish()
        s.setEyeAge(Growth.old(Float(age), d.kind), age: age)
        await s.prime(pose)
        return s
    }

    /// 첫 자세를 메인 스레드 밖에서 셈해 놓음
    func prime(_ job: SkinJob) async {
        guard !busy else { return }
        first = false; busy = true; lastJob = job
        let d = D, b = buf, pr = paintReady
        let r: SkinResult = await withCheckedContinuation { c in skinQueue.async { c.resume(returning: Self.compute(d, job, b, pr)) } }
        apply(r)
        busy = false
        if let p = pending { pending = nil; update(p) }
    }

    /// 화면에 없는 동안 털 점을 담는 그릇(벵갈 14MB)을 비움 — 다시 움직이면 새로 만듦
    func rest() { if !busy { buf.v = [] } }

    /// 재질을 다시 입혀야 하는지 (그렇다면 먼저 warm)
    func toneChanges(clean: Float, thin: Float, age: Double) -> Bool { toneKey(clean, thin, age) != tone }

    init?(_ d: DogData, later: Bool = false) {
        D = d
        if DogSkin.texC[d.furTex] == nil { DogSkin.texC[d.furTex] = DogSkin.texture(d.furTex + "_c", raw: false) }
        if DogSkin.texH[d.furTex] == nil { DogSkin.texH[d.furTex] = DogSkin.texture(d.furTex + "_h", raw: true) }
        if later { return }
        for k in 0..<DogSkin.N where !addShell(k) { return nil }
        finish()
    }

    private func finish() {
        entity.addChild(headPivot)
        entity.addChild(jawPivot)
        buildFace()
    }

    /// 털 겹 하나 (k 차례로 불러야 함). 0.14.102: 그 겹에 그릴 점·삼각형만 담음 (ShellCut), 무늬 좌표는 둘째 그릇에 한 번만
    private func addShell(_ k: Int) -> Bool {
        if !D.cut.draws(k) {
            let e = ModelEntity()
            meshes.append(nil); shells.append(e); partsOf.append([])
            return true
        }
        let attrs = [LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: 0),
                     LowLevelMesh.Attribute(semantic: .normal, format: .short4Normalized, offset: MemoryLayout<ShellVert>.offset(of: \ShellVert.nx) ?? 12),
                     LowLevelMesh.Attribute(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0)]
        let need = D.cut.need(k), tris = D.cut.triLev.reduce(0) { $0 + (Int($1) >= need ? 1 : 0) }
        let desc = LowLevelMesh.Descriptor(vertexCapacity: max(3, D.cut.verts(k)), vertexAttributes: attrs,
                                           vertexLayouts: [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: MemoryLayout<ShellVert>.stride),
                                                           LowLevelMesh.Layout(bufferIndex: 1, bufferStride: MemoryLayout<SIMD2<Float>>.stride)],
                                           indexCapacity: max(3, tris * 3))
        guard let m = try? LowLevelMesh(descriptor: desc) else { return false }
        lay(m, k, BoundingBox(min: SIMD3<Float>(-0.25, -0.05, -0.4), max: SIMD3<Float>(0.25, 0.45, 0.35)))
        guard let res = try? MeshResource(from: m) else { return false }
        let e = ModelEntity(mesh: res, materials: mats(k, clean: lastClean, thin: lastThin))
        if k == (D.paint.vol.map { $0.blendFrom - 1 } ?? 10) { e.components.set(GroundingShadowComponent(castsShadow: true)) }
        // 0.14.91 투명하게 섞는 겹은 안에서 바깥 차례로 그려야 함 (모두 같은 자리라 거리로는 차례가 안 정해짐)
        if let v = D.paint.vol, k >= v.blendFrom { e.components.set(ModelSortGroupComponent(group: sortGroup, order: Int32(k))) }
        meshes.append(m); shells.append(e)
        entity.addChild(e)
        return true
    }

    /// 겹 k 의 삼각형과 무늬 좌표를 담음: 처음 지을 때와, 빛깔 그림이 다 구워져 좌표가 바뀔 때만.
    /// 털 끝 빛깔 구역마다 한 덩어리 (구역마다 재질이 다름). 빛깔 그림을 입은 몸은 모든 구역이 같은 재질이라 입 안만 빼고 한 덩어리로 (0.14.102 — 전엔 겹마다 구역 수만큼 따로 그렸음)
    private func lay(_ m: LowLevelMesh, _ k: Int, _ bb: BoundingBox) {
        let c = D.cut, need = D.cut.need(k), whole = shownPaint && paintReady
        var ids: [UInt32] = [], ps: [(off: Int, n: Int, mat: Int)] = [], t = 0
        for (z, n) in D.zones.enumerated() {
            let from = ids.count
            for i in t..<(t + n) where Int(c.triLev[i]) >= need { ids.append(c.idx[i * 3]); ids.append(c.idx[i * 3 + 1]); ids.append(c.idx[i * 3 + 2]) }
            t += n
            if ids.count == from { continue }
            if whole, z != D.mouthZone, let l = ps.last, l.mat != D.mouthZone { ps[ps.count - 1].n += ids.count - from } else { ps.append((from, ids.count - from, z)) }
        }
        m.replaceUnsafeMutableIndices { raw in
            ids.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        let uv: [SIMD2<Float>] = (whole ? D.uv1 : nil) ?? D.uv
        let us: [SIMD2<Float>] = (0..<c.verts(k)).map { uv[Int(c.order[$0])] }
        m.replaceUnsafeMutableBytes(bufferIndex: 1) { raw in
            us.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        while partsOf.count <= k { partsOf.append([]) }
        partsOf[k] = ps
        m.parts.replaceAll(parts(k, bb))
    }
    private var partsOf: [[(off: Int, n: Int, mat: Int)]] = []

    /// 겹 k 의 덩어리들. indexOffset 은 바이트.
    /// bounds = 지금 몸(털 끝까지)을 꼭 감싸는 상자 (0.12.1). 0.12.0 까지는 사방 0.7(성견 단위)의 큰 상자라, 팸을 안아 얼굴 가까이 들거나
    /// 팸 곁에 얼굴을 가까이 대면 내 눈이 그 상자 안에 들어가 몸·털 그물이 통째로 그려지지 않고 따로 붙은 눈알·혀만 보였음
    private func parts(_ k: Int, _ bb: BoundingBox) -> [LowLevelMesh.Part] {
        partsOf[k].map { LowLevelMesh.Part(indexOffset: $0.off * MemoryLayout<UInt32>.stride, indexCount: $0.n, topology: .triangle, materialIndex: $0.mat, bounds: bb) }
    }
    private var bbLo = SIMD3<Float>(repeating: 9), bbHi = SIMD3<Float>(repeating: -9)

    /// 털 빛깔 (깨끗함·노견 성김)이 눈에 띄게 달라졌을 때만 재질을 다시 만듦
    private var eyeOld: Float = -1
    /// 노견의 눈: 수정체가 뿌옇게 푸른 잿빛으로 (핵경화).
    /// 고양이: 아기 때는 짙은 파란 눈 → 7주쯤부터 맑은 하늘빛 파란 눈 (사용자 사진의 친칠라), 늙으면 조금 흐려짐
    func setEyeAge(_ old: Float, age: Double = 400) {
        let baby: Float = D.kind == .cat ? Q.interp(Float(age), [0, 35, 70], [1, 1, 0]) : 0
        let k = (old * 10).rounded() / 10 + ((baby * 10).rounded() / 10) * 100
        guard k != eyeOld else { return }
        eyeOld = k
        let o = (old * 10).rounded() / 10
        var em = PhysicallyBasedMaterial()
        if D.kind == .cat {
            // 0.13.6: 사용자가 준 친칠라 사진(다 자란 고양이)처럼 맑은 하늘빛 파란 눈 — 아기 땐 조금 짙은 파랑. (0.13.5 까지 다 자라면 올리브빛 초록)
            // 0.14.16: 몸 파일에 눈 빛깔(eyeRGB·eyeRGBYoung)이 있으면 그 빛깔 (샴: 깊은 파랑)
            let green = D.paint.eyeRGB ?? SIMD3<Float>(0.42, 0.60, 0.74), blue = D.paint.eyeRGBYoung ?? (D.paint.eyeRGB ?? SIMD3<Float>(0.33, 0.47, 0.66)), cloud = SIMD3<Float>(0.55, 0.60, 0.64)
            let b = (baby * 10).rounded() / 10
            let c0 = green + (blue - green) * b
            if let tx = DogSkin.irisTexture(D.paint, baby: b, cloud: cloud, old: 0.35 * o) {
                em.baseColor = .init(tint: .white, texture: MaterialParameters.Texture(tx))      // 0.14.90 가운데 → 바깥 그라데이션
                if D.paint.irisGlow > 0 {
                    // 앱 화면(455, 어두운 방)에서 잰 스스로 내는 빛이 세 고양이 모두 같은 잿빛(약 .07)이라 홍채 그림이 아니라 흰빛이 더해진 것으로 봄 → 홍채 가운데 빛깔 하나로
                    var g = SIMD3<Float>(0, 0, 0)
                    let pc = D.paint.irisC, py = D.paint.irisY
                    for i in pc.indices { g += pc[i] + (py[i] - pc[i]) * b }
                    em.emissiveColor = .init(color: DogSkin.color(g / Float(max(1, pc.count))))
                    em.emissiveIntensity = D.paint.irisGlow
                }
            } else {
                em.baseColor = .init(tint: DogSkin.color(c0 + (cloud - c0) * (0.35 * o)))
            }
            em.roughness = .init(floatLiteral: 0.08)
            em.clearcoat = .init(scale: 1)
            em.clearcoatRoughness = .init(scale: 0.02 + 0.1 * o)
            for e in eyes { e.model?.materials = [em] }
            return
        }
        // 말티즈는 거의 검은 눈, 코카스패니얼은 짙은 밤색 눈 (0.12.6)
        // 0.14.18: 몸 파일에 눈 빛깔(eyeRGB)이 있으면 개도 그 빛깔 (닥스훈트: 짙은 밤색 — 검은 털 위에서 보이게)
        let young = D.paint.eyeRGB ?? (D.look == "cocker" ? SIMD3<Float>(0.10, 0.055, 0.03) : SIMD3<Float>(0.035, 0.022, 0.016)), cloud = SIMD3<Float>(0.34, 0.38, 0.44)
        if let tx = DogSkin.irisTexture(D.paint, baby: ((baby * 10).rounded() / 10), cloud: cloud, old: 0.6 * o) {
            em.baseColor = .init(tint: .white, texture: MaterialParameters.Texture(tx))      // 0.14.97 눈동자·홍채·테 (몸 파일 iris)
        } else {
            em.baseColor = .init(tint: DogSkin.color(young + (cloud - young) * (0.6 * o)))
        }
        em.roughness = .init(floatLiteral: 0.06 + 0.25 * o)
        em.clearcoat = .init(scale: 1)
        em.clearcoatRoughness = .init(scale: 0.03 + 0.2 * o)
        for e in eyes { e.model?.materials = [em] }
    }

    /// 0.14.90 홍채 그라데이션 그림 (몸 파일 iris 값, 없으면 nil): 가운데에서 거리로만 빛깔이 바뀜. 새끼·늙은 눈은 섞은 값마다 한 번만 만듦
    private static var irisTex: [String: TextureResource] = [:]
    private static func irisTexture(_ p: DogPaint, baby: Float, cloud: SIMD3<Float>, old: Float) -> TextureResource? {
        let rs = p.irisR
        guard rs.count >= 2, p.irisC.count == rs.count, p.irisY.count == rs.count else { return nil }
        var cs: [SIMD3<Float>] = []
        for i in rs.indices {
            let c: SIMD3<Float> = p.irisC[i] + (p.irisY[i] - p.irisC[i]) * baby
            cs.append(c + (cloud - c) * old)
        }
        let key = cs.map { "\(Int($0.x * 255)),\(Int($0.y * 255)),\(Int($0.z * 255))" }.joined(separator: "|") + "/\(p.irisStreak)"
        if let t = irisTex[key] { return t }
        let n = 128
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let dx: Float = (Float(x) + 0.5) / Float(n) * 2 - 1
                let dy: Float = (Float(y) + 0.5) / Float(n) * 2 - 1
                let r = min(1, (dx * dx + dy * dy).squareRoot())
                var k = 0
                while k < rs.count - 2 && r > rs[k + 1] { k += 1 }
                let u = max(0, min(1, (r - rs[k]) / max(1e-4, rs[k + 1] - rs[k])))
                // 0.14.98 홍채 결 (형선님 1/1 '기준은 실제 사진'): 눈동자에서 바깥으로 뻗는 밝고 어두운 가는 줄 — 눈동자 가까이와 테두리에서는 사라짐
                let ang: Float = atan2(dy, dx)
                let w1: Float = 0.5 * cos(23 * ang + 1.3)
                let w2: Float = 0.3 * cos(37 * ang + 0.7)
                let w3: Float = 0.2 * cos(61 * ang)
                let inR: Float = max(0, min(1, (r - 0.3) / 0.2))
                let outR: Float = max(0, min(1, (1 - r) / 0.15))
                let streak: Float = 1 + p.irisStreak * (w1 + w2 + w3) * inR * outR
                let mixed: SIMD3<Float> = (cs[k] + (cs[k + 1] - cs[k]) * u) * streak
                let c: SIMD3<Float> = simd_clamp(mixed, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1)) * Float(255)
                let o = (y * n + x) * 4
                px[o] = UInt8(c.x); px[o + 1] = UInt8(c.y); px[o + 2] = UInt8(c.z)
            }
        }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let t = try? TextureResource.generate(from: img, options: .init(semantic: .color)) else { return nil }
        irisTex[key] = t
        return t
    }

    /// 0.14.90 홍채 그물: 반지름 R 공의 앞쪽 (뒤로 조금 더) — 그림 좌표를 앞에서 본 자리로 폄 (generateSphere 의 그림 좌표는 앞에서 보면 줄이 짐)
    /// 0.15.0 round·at 이 있으면 홍채는 눈동자 자리(at)를 가운데로 한 원 (몸 파일 iris.round), 바깥은 그림 가장자리의 짙은 빛
    private static func irisMesh(_ R: Float, round: SIMD3<Float>? = nil, at: SIMD3<Float> = .zero, turn: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))) -> MeshResource? {
        let rings = round == nil ? 14 : 28, seg = 40
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        for i in 0...rings {
            let a: Float = 1.75 * Float(i) / Float(rings)             // 앞 0 ~ 뒤쪽 100°
            for j in 0..<seg {
                let b: Float = 2 * .pi * Float(j) / Float(seg)
                let n = SIMD3<Float>(sin(a) * cos(b), sin(a) * sin(b), cos(a))
                pos.append(n * R); nrm.append(n)
                var q = SIMD2<Float>(n.x, n.y)
                if let rd = round {
                    // 얼굴 정면에서 본 평면에서 잼: 눈알을 비스듬히 눌러도 앞에서 본 홍채가 동그람
                    let e: SIMD3<Float> = (SIMD3<Float>(n.x, n.y, 0.6 * n.z) - at) * rd
                    let f: SIMD3<Float> = rd.z == 0 ? e : turn.act(e)
                    q = SIMD2<Float>(f.x, f.y)
                    let l: Float = simd_length(q)
                    if n.z <= 0 || l > 1 { q = l > 1e-4 ? q / l : SIMD2<Float>(1, 0) }
                }
                uv.append(SIMD2<Float>(0.5 + 0.49 * q.x, 0.5 + 0.49 * q.y))
            }
        }
        for i in 0..<rings {
            for j in 0..<seg {
                let p = UInt32(i * seg + j), q = UInt32(i * seg + (j + 1) % seg)
                let r = p + UInt32(seg), s = q + UInt32(seg)
                idx += [p, r, s, p, s, q]
            }
        }
        var d = MeshDescriptor(name: "iris")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 0.15.0 눈 반짝임의 비침 그림: 가운데 1, 반지름 1/4 부터 가장자리로 부드럽게 0
    private static var glowTex: TextureResource?
    private static func glowTexture() -> TextureResource? {
        if let t = glowTex { return t }
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let dx: Float = (Float(x) + 0.5) / Float(n) * 2 - 1, dy: Float = (Float(y) + 0.5) / Float(n) * 2 - 1
                let u: Float = max(0, min(1, (simd_length(SIMD2<Float>(dx, dy)) - 0.25) / 0.75))
                px[y * n + x] = UInt8((1 - u * u * (3 - 2 * u)) * 255)
            }
        }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let t = try? TextureResource.generate(from: img, options: .init(semantic: .raw)) else { return nil }
        glowTex = t
        return t
    }

    /// 0.15.0 눈 속 반사빛 그물: 얼굴 정면에서 본 원 (동공 가운데에서 mm) 을 눈알(앞뒤 .6)과 동공 가운데 더 앞에 있는 겉면에 얹음.
    /// 좌표는 눈 받침(holder) 안 — 받침 크기(scale)와 돌림(turn)을 되돌려 앞에서 동그랗게 보임
    private static func glintMesh(_ R: Float, scale: SIMD3<Float>, turn: simd_quatf, gaze: simd_quatf, pupil: SIMD3<Float>, at g: [Float]) -> MeshResource? {
        let inv = turn.inverse, gi = gaze.inverse
        let pc: SIMD3<Float> = gaze.act(SIMD3<Float>(0, 0, R * 0.52))
        let mid: SIMD3<Float> = turn.act(pc * scale)
        let dir: SIMD3<Float> = inv.act(SIMD3<Float>(0, 0, 1)) / scale
        // 앞(+z)으로 그은 줄이 공(반지름 1 로 편 좌표)에서 나오는 자리
        func far(_ o: SIMD3<Float>, _ d: SIMD3<Float>) -> Float? {
            let a = simd_dot(d, d), b = simd_dot(o, d), c = simd_dot(o, o) - 1
            let q = b * b - a * c
            return q > 0 ? (-b + q.squareRoot()) / a : nil
        }
        let ball = SIMD3<Float>(R, R, R * 0.6), pup = pupil * R
        let rings = 8, seg = 32
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        let n: SIMD3<Float> = simd_normalize(inv.act(SIMD3<Float>(0, 0, 1)))
        for i in 0...rings {
            let r = Float(i) / Float(rings)
            for j in 0..<seg {
                let b: Float = 2 * .pi * Float(j) / Float(seg)
                let x: Float = mid.x + (g[0] + g[2] * r * cos(b)) * 0.001
                let y: Float = mid.y + (g[1] + g[3] * r * sin(b)) * 0.001
                let o: SIMD3<Float> = inv.act(SIMD3<Float>(x, y, 0)) / scale
                let t1 = far(o / ball, dir / ball)
                let t2 = far(gi.act(o - pc) / pup, gi.act(dir) / pup)
                guard t1 != nil || t2 != nil else { return nil }
                let t: Float = max(t1 ?? -1, t2 ?? -1) + 0.00012
                pos.append(o + dir * t); nrm.append(n)
                uv.append(SIMD2<Float>(0.5 + 0.49 * r * cos(b), 0.5 + 0.49 * r * sin(b)))
            }
        }
        for i in 0..<rings {
            for j in 0..<seg {
                let p = UInt32(i * seg + j), q = UInt32(i * seg + (j + 1) % seg)
                let r = p + UInt32(seg), s = q + UInt32(seg)
                idx += [p, r, s, p, s, q]
            }
        }
        var d = MeshDescriptor(name: "glint")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    private static var glintTex: TextureResource?
    private static func glintMat(_ alpha: Float) -> RealityKit.Material? {
        if glintTex == nil {
            let n = 64
            var px = [UInt8](repeating: 0, count: n * n)
            for y in 0..<n {
                for x in 0..<n {
                    let dx: Float = (Float(x) + 0.5) / Float(n) * 2 - 1, dy: Float = (Float(y) + 0.5) / Float(n) * 2 - 1
                    let q: Float = max(0, min(1, (0.98 - (dx * dx + dy * dy).squareRoot()) / 0.6))
                    px[y * n + x] = UInt8(255 * q * q * (3 - 2 * q))
                }
            }
            guard let prov = CGDataProvider(data: Data(px) as CFData),
                  let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
                  let t = try? TextureResource.generate(from: img, options: .init(semantic: .raw)) else { return nil }
            glintTex = t
        }
        guard let t = glintTex else { return nil }
        var m = DogSkin.plain(SIMD3<Float>(0.95, 0.95, 0.95), rough: 0.9)
        m.blending = .transparent(opacity: .init(scale: alpha, texture: MaterialParameters.Texture(t)))
        return m
    }

    /// 0.15.0 혀 그림 (mouthBag 인 몸만): tools/tongue.py tint 와 같은 셈. 가로 0.02~0.48 이 윗면 왼~오른쪽, 세로가 뿌리 → 끝
    private static var tongueTex: TextureResource?
    private static func tongueTexture() -> TextureResource? {
        if let t = tongueTex { return t }
        let base = SIMD3<Float>(0.69, 0.39, 0.41), groove = SIMD3<Float>(0.46, 0.23, 0.26), root = SIMD3<Float>(0.25, 0.085, 0.09)
        let n = 128
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let fx: Float = (Float(x) + 0.5) / Float(n), fy: Float = (Float(y) + 0.5) / Float(n)
                let c: Float = max(-1, min(1, (fx - 0.25) / 0.23))
                let u: Float = max(0, min(1, (fy - 0.02) / 0.96))
                let gs: Float = exp(-(c / 0.085) * (c / 0.085))
                let g: Float = 0.75 * gs * min(1, u / 0.15) * max(0, min(1, (0.96 - u) / 0.14))
                let r: Float = pow(max(0, min(1, (0.62 - u) / 0.55)), 1.3)
                let f1: Float = 0.045 * sin(u * 95 + 3 * sin(c * 9)) * cos(c * 41)
                let f2: Float = 0.03 * sin(u * 61 + c * 23)
                let e: Float = 1 - 0.12 * max(0, min(1, (abs(c) - 0.6) / 0.4))
                var q: SIMD3<Float> = base + (groove - base) * g
                q = q + (root - q) * r
                let k: Float = (1 + f1 + f2) * e
                if fx > 0.5 { q = SIMD3<Float>(0.30, 0.115, 0.12) / k }                 // 밑면: 입 바닥 빛 (혀가 떠 보이지 않게)
                q = simd_clamp(q * k, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1)) * Float(255)
                let o = ((n - 1 - y) * n + x) * 4                                   // 그림 첫 줄이 위 (v = 1)
                px[o] = UInt8(q.x); px[o + 1] = UInt8(q.y); px[o + 2] = UInt8(q.z)
            }
        }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let t = try? TextureResource.generate(from: img, options: .init(semantic: .color)) else { return nil }
        tongueTex = t
        return t
    }

    /// 0.14.90 코 그물 (몸 파일 noseMesh) — 머리 뼈(hr) 기준
    private static func noseMesh(_ p: DogPaint, _ hr: SIMD3<Float>) -> MeshResource? {
        guard p.noseIdx.count >= 3, p.nosePos.count == p.noseNrm.count else { return nil }
        var d = MeshDescriptor(name: "nose")
        d.positions = MeshBuffers.Positions(p.nosePos.map { $0 - hr })
        d.normals = MeshBuffers.Normals(p.noseNrm)
        if p.noseShade.count == p.nosePos.count {      // 점마다 밝기 → 그림(noseTexture) 가로 자리
            d.textureCoordinates = MeshBuffers.TextureCoordinates(p.noseShade.map { SIMD2<Float>(0.01 + 0.98 * max(0, min(1, $0)), 0.5) })
        }
        d.primitives = .triangles(p.noseIdx)
        return try? MeshResource.generate(from: [d])
    }

    /// 0.14.98 콧구멍 속 어둠 그림: 가로 0 = 구멍 속(검정) ~ 1 = 코 빛 그대로 (tools/nose_mesh.py shade 와 같은 셈). gray 면 코 빛 대신 거칠기 (구멍 속은 번들거리지 않게)
    private static var noseTex: [String: TextureResource] = [:]
    private static func noseTexture(_ c: SIMD3<Float>, rough: Float? = nil) -> TextureResource? {
        let key = "\(Int(c.x * 255)),\(Int(c.y * 255)),\(Int(c.z * 255)),\(rough ?? -1)"
        if let t = noseTex[key] { return t }
        let n = 64, h = 4
        var px = [UInt8](repeating: 255, count: n * h * 4)
        for y in 0..<h {
            for x in 0..<n {
                let s: Float = Float(x) / Float(n - 1)
                var v: SIMD3<Float> = c * s
                if let r = rough { v = SIMD3<Float>(repeating: s > 0.6 ? r : 0.95) }
                v = simd_clamp(v, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1)) * Float(255)
                let o = (y * n + x) * 4
                px[o] = UInt8(v.x); px[o + 1] = UInt8(v.y); px[o + 2] = UInt8(v.z)
            }
        }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: n, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                space: CGColorSpace(name: rough == nil ? CGColorSpace.sRGB : CGColorSpace.linearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let t = try? TextureResource.generate(from: img, options: .init(semantic: rough == nil ? .color : .raw)) else { return nil }
        noseTex[key] = t
        return t
    }
    /// 몸 파일 코 그물이 밝기(s)를 가지면 그 그림을 입힘
    private static func shadeNose(_ m: inout PhysicallyBasedMaterial, _ p: DogPaint, _ c: SIMD3<Float>, rough: Float) {
        guard !p.noseShade.isEmpty, let t = noseTexture(c) else { return }
        m.baseColor = .init(tint: .white, texture: .init(t))
        if let r = noseTexture(c, rough: rough) { m.roughness = .init(scale: 1, texture: .init(r)) }
    }

    /// 털 빛깔 (깨끗함·노견 성김·아기 고양이 끝털 짙음)
    private var lastClean: Float = 1, lastThin: Float = 0
    private static func darkOf(_ d: DogData, _ age: Double) -> Float {
        d.kind == .cat ? (Q.interp(Float(age), [0, 90, 365], [1, 0.5, 0]) * 4).rounded() / 4 : 0
    }
    private func toneKey(_ clean: Float, _ thin: Float, _ age: Double) -> Float {
        Float(PetState.cleanStep(clean)) + (thin * 4).rounded() * 100 + DogSkin.darkOf(D, age) * 10000                 // 0.13.85: 게이지와 같은 20단계 (전엔 10단계)
    }
    func setTone(clean: Float, thin: Float, age: Double = 400) {
        let dk = DogSkin.darkOf(D, age)
        let key = toneKey(clean, thin, age)
        guard key != tone else { return }
        let cq = Float(PetState.cleanStep(clean)) / 20
        tone = key
        dark = dk
        lastClean = cq; lastThin = thin
        askPaint(clean: cq)
        dress()
    }

    /// 0.14.42 수염 선 (한쪽 s = ±1): 세 줄 × 네 가닥 — 줄마다 위아래 각(.35 · .08 · −.22 rad), 앞 가닥일수록 앞을 봄(바깥으로 .85 → 1.25 rad),
    /// 끝으로 갈수록 아래(길이의 0.26)·뒤(0.08)로 휨. 점 7개. tools/softrender.py whisker_lines 와 같은 식
    static func whiskerLines(_ pad: SIMD3<Float>, _ len: Float, _ s: Float) -> [[SIMD3<Float>]] {
        let el: [Float] = [0.35, 0.08, -0.22], rowY: [Float] = [0.0021, 0, -0.0021], rowL: [Float] = [0.85, 1.0, 0.9]
        var out: [[SIMD3<Float>]] = []
        for r in 0..<3 {
            for c in 0..<4 {
                let az = 0.85 + 0.4 * Float(c) / 3
                let root = SIMD3<Float>(s * pad.x - s * 0.0007 * Float(c), pad.y + rowY[r], pad.z + 0.0030 - 0.0020 * Float(c))
                let d = SIMD3<Float>(s * sin(az) * cos(el[r]), sin(el[r]), cos(az) * cos(el[r]))
                let L = len * rowL[r] * (1 - 0.05 * Float(c))
                out.append((0...6).map { (k: Int) -> SIMD3<Float> in
                    let t = Float(k) / 6
                    return root + d * (L * t) + SIMD3<Float>(0, -0.26 * L * t * t, -0.08 * L * t * t)
                })
            }
        }
        return out
    }

    /// 수염 그물: 선마다 세모 단면 관 (굵기 뿌리 0.20mm → 끝 0.04mm)
    static func whiskerMesh(_ pad: SIMD3<Float>, _ len: Float, sides: [Float] = [1, -1], origin: SIMD3<Float> = .zero, thin: Float = 1) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        for s: Float in sides {
            for line0 in whiskerLines(pad, len, s) {
                let line = line0.map { $0 - origin }
                let base = UInt32(pos.count)
                for (k, p) in line.enumerated() {
                    let tg = simd_normalize(line[min(k + 1, line.count - 1)] - line[max(k - 1, 0)])
                    var u = simd_cross(tg, SIMD3<Float>(0, 1, 0))
                    if simd_length(u) < 1e-4 { u = simd_cross(tg, SIMD3<Float>(1, 0, 0)) }
                    u = simd_normalize(u)
                    let v = simd_cross(tg, u)
                    let t = Float(k) / Float(line.count - 1)
                    let rad: Float = (0.00020 * (1 - t) + 0.00004) * thin
                    for a in 0..<3 {
                        let ang = Float(a) * 2 * .pi / 3
                        let n = u * cos(ang) + v * sin(ang)
                        pos.append(p + n * rad); nrm.append(n)
                    }
                }
                for k in 0..<(line.count - 1) {
                    for a in 0..<3 {
                        let a0 = base + UInt32(k * 3 + a), a1 = base + UInt32(k * 3 + (a + 1) % 3)
                        let b0 = a0 + 3, b1 = a1 + 3
                        idx += [a0, b0, a1, a1, b0, b1, a1, b0, a0, b1, b0, a1]      // 양면 (가는 관이라 감김 방향과 상관없이 보이게)
                    }
                }
            }
        }
        guard !idx.isEmpty else { return nil }
        var d = MeshDescriptor(name: "whiskers")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    // MARK: 얼굴 (눈·눈꺼풀·코·입 안·혀)
    private func buildFace() {
        let hr = D.rest[J.head], jr = D.rest[J.jaw]
        var em = PhysicallyBasedMaterial()
        em.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.035, 0.022, 0.016)))
        em.roughness = .init(floatLiteral: 0.06)
        em.clearcoat = .init(scale: 1)
        em.clearcoatRoughness = .init(scale: 0.03)
        let cat = D.kind == .cat
        for s: Float in [1, -1] {
            // 고양이 눈은 1.2mm 안으로 (0.13.26: 얼굴 면 위에 붙어 튀어나와 보였음 — 사진은 눈이 눈두덩 안에 들어가 있음)
            let c = SIMD3<Float>(s * D.eye.x, D.eye.y, D.eye.z - (cat ? 0.0012 : 0)) - hr
            // 눈 하나 = 받침(holder): 감을 때 받침을 위아래로 누름
            let holder = Entity()
            holder.position = c
            headPivot.addChild(holder)
            if cat {
                // 고양이 눈 (0.12.0, tools/preview.py 와 같음): 앞이 납작한 초록 홍채 + 세로로 긴 검은 동공 + 눈 둘레 검은 테(친칠라의 '아이라인').
                // 홍채·동공은 감을 때 더 빨리 납작해져, 다 감으면 검은 테만 가는 선으로 남음
                holder.orientation = Q.ry(s * D.paint.eyeYaw) * Q.rx(-D.paint.eyePitch) * Q.rz(s * D.paint.eyeTilt)      // 0.14.16 눈꼬리 올림 (샴 아몬드 눈 — 다른 고양이 0)
                // 0.13.26: 눈을 85% 크기로 — 사진 속 친칠라보다 눈이 얼굴에서 너무 커 보였음 (눈 자리·감기 계산은 그대로)
                // 0.13.81: 85%·아몬드 꼴 → 92%·거의 둥글게 (사진 2장: 친칠라 눈은 얼굴에서 크고 동그랗게 앞을 봄 — 작은 아몬드 눈이 털에 묻혀
                // 옆을 보는 구슬처럼 보였음). 눈 지름도 tools/dogrig.py EYE_R .0115 → .0128
                eyeS = SIMD3<Float>(0.92, 0.9, 0.92)                   // 지름 ≈ 털 포함 얼굴 너비의 15% (사진 비율). 감기 계산(매 화면 holder 크기)에 곱함
                if let es = D.paint.eyeShape { eyeS *= es }            // 0.14.16 품종 눈 꼴 (샴: 가로로 긴 아몬드)
                let gz = Q.ry(s * D.paint.eyeGaze.x) * Q.rx(-D.paint.eyeGaze.y) * Q.rz(s * D.paint.eyeGaze.z)
                let look: SIMD3<Float> = gz.act(SIMD3<Float>(0, 0, 0.6))                    // 0.15.0 눈동자가 보는 자리 = 둥근 홍채의 가운데
                let irisM: MeshResource = (D.paint.irisR.isEmpty ? nil : DogSkin.irisMesh(D.eyeR, round: D.paint.irisRound, at: look, turn: holder.orientation))
                    ?? .generateSphere(radius: D.eyeR)      // 0.14.90
                let iris = ModelEntity(mesh: irisM, materials: [em])
                iris.scale = SIMD3<Float>(1, 1, 0.6)
                holder.addChild(iris)
                // 0.15.0 glintSoft 가 있는 몸은 동공을 윤기 없게: 동공에 따로 생기던 세로 흰 줄 없이 반사빛이 하나로 보이게
                var pm = DogSkin.plain(SIMD3<Float>(0.02, 0.02, 0.02), rough: D.paint.glintSoft.isEmpty ? 0.1 : 1)
                if !D.paint.glintSoft.isEmpty { pm.specular = .init(floatLiteral: 0) }
                let pupil = ModelEntity(mesh: .generateSphere(radius: 1), materials: [pm])
                // 0.14.67 눈알을 얼굴 비탈만큼 기울인 대신 눈동자는 정면을 보게 되돌림 (tools/eyelids.py gaze)
                pupil.orientation = gz
                pupil.position = gz.act(SIMD3<Float>(0, 0, D.eyeR * 0.52))
                pupil.scale = D.paint.pupil * D.eyeR                       // 0.14.90 몸 파일 pupil (기본 .30·.62·.16)      // 0.14.44 .44 → .62: 전엔 매 화면 감기 계산이 .62 로 덮어써 실제론 .62 였음 (이제 감기가 눈을 누르지 않음)      // 0.13.84: 0.13.81 의 큰 동공(.40·.50)은 테가 얇게 남아 장난감 눈처럼 보였음 → 홍채가 더 보이게      // 0.13.26: 사진처럼 작은 동공 (밝은 곳의 고양이)      // 0.13.6: 실내 사진처럼 둥근 편 (가는 세로 동공은 뱀눈처럼 보였음)
                holder.addChild(pupil)
                // 0.14.101 눈 반짝임 점 (형선님 1/1 사진 기준): 어두운 방에서도 보이게 스스로 밝은 작은 흰 점. 두 눈 모두 같은 쪽 위
                // 0.15.0 몸 파일에 glintSoft 가 있으면 가장자리가 흐린 반짝임 (tools/shellrender.py 와 같은 셈)
                if !D.paint.glintSoft.isEmpty, let glow = DogSkin.glowTexture() {
                    for g in D.paint.glintSoft {
                        var gm = UnlitMaterial(color: UIColor(white: 0.96, alpha: 1))
                        gm.blending = .transparent(opacity: .init(scale: g[5], texture: MaterialParameters.Texture(glow)))
                        let gl = ModelEntity(mesh: .generatePlane(width: 2 * g[3] * D.eyeR, height: 2 * g[4] * D.eyeR), materials: [gm])
                        gl.orientation = gz
                        gl.position = gz.act(SIMD3<Float>(g[0], g[1], g[2]) * D.eyeR)
                        holder.addChild(gl)
                    }
                } else if let g = D.paint.glint {
                    let gl = ModelEntity(mesh: .generateSphere(radius: 1), materials: [UnlitMaterial(color: UIColor(white: 0.96, alpha: 1))])
                    gl.orientation = gz
                    gl.position = gz.act(SIMD3<Float>(g.x, g.y, g.z) * D.eyeR)
                    gl.scale = SIMD3<Float>(g.w, g.w * 1.2, g.w * 0.45) * D.eyeR
                    holder.addChild(gl)
                }
                // 0.15.0 눈 속 반사빛 (몸 파일 glint): 눈알·동공 겉면을 따라 얹은 가장자리가 흐린 흰 원 — 사진처럼 순한 눈 (눈꺼풀이 감기면 같이 가려짐)
                for gl in D.paint.glintDots {
                    if let gm = DogSkin.glintMesh(D.eyeR, scale: eyeS, turn: holder.orientation, gaze: gz, pupil: D.paint.pupil, at: gl), let mat = DogSkin.glintMat(gl[4]) {
                        holder.addChild(ModelEntity(mesh: gm, materials: [mat]))
                    }
                }
                // 0.14.46 눈 둘레 검은 테 공은 몸 파일에 눈꺼풀(lids)이 없을 때만 — 이제 테는 눈꺼풀 가장자리 살의 짙은 띠 (형선님 12/24 '떴을 땐 눈 테두리가 흐린 검정')
                if D.lids == nil {
                    let rim = ModelEntity(mesh: .generateSphere(radius: D.eyeR * 1.13), materials: [DogSkin.plain(SIMD3<Float>(0.08, 0.075, 0.075), rough: 0.5)])
                    rim.position = SIMD3<Float>(0, 0, -D.eyeR * 0.32)
                    rim.scale = SIMD3<Float>(1, 1, 0.6)
                    holder.addChild(rim)
                }
                eyes.append(iris)
                eyeInner.append([iris, pupil])
            } else {
                // 0.14.97 몸 파일에 iris 가 있는 개: 까만 눈동자·밤색 홍채·짙은 테를 한 그림(irisTexture)으로 두른 눈알, eyeGaze 쪽을 봄 (눈꺼풀 틈 가운데). 없으면 전처럼 한 빛 공
                let ball: MeshResource? = D.paint.irisR.isEmpty ? nil : DogSkin.irisMesh(D.eyeR)
                let e = ModelEntity(mesh: ball ?? .generateSphere(radius: D.eyeR), materials: [em])
                if ball != nil { e.orientation = Q.ry(s * D.paint.eyeGaze.x) * Q.rx(-D.paint.eyeGaze.y) * Q.rz(s * D.paint.eyeGaze.z) }
                holder.addChild(e)
                eyeS = SIMD3<Float>(repeating: D.look == "cocker" ? 0.74 : 0.86)      // 말티즈 눈은 코보다 작게 (사진 비율: 눈 지름 ≈ 코 너비의 2/3). 0.13.55: 코카도 작게 (너무 커서 만화 같았음)
                // 0.13.26: 눈가 검은 테(말티즈·코카의 눈 둘레 검은 피부) — 눈이 털 위에 붙은 구슬처럼 보이지 않고 눈두덩에 박혀 보이게
                if D.lids == nil {
                    let rim = ModelEntity(mesh: .generateSphere(radius: D.eyeR * 1.16), materials: [DogSkin.plain(D.look == "cocker" ? SIMD3<Float>(0.10, 0.06, 0.04) : SIMD3<Float>(0.05, 0.045, 0.045), rough: 0.6)])
                    rim.position = SIMD3<Float>(0, 0, -D.eyeR * 0.30)
                    rim.scale = SIMD3<Float>(1, 1, 0.65)
                    holder.addChild(rim)
                }
                eyes.append(e)
                eyeInner.append([])
            }
            eyeHolders.append(holder)
            eyeRest.append(c)
        }
        var nm = PhysicallyBasedMaterial()
        // 코: 말티즈는 검은 코, 친칠라는 장밋빛 분홍 코
        nm.baseColor = .init(tint: DogSkin.color(cat ? SIMD3<Float>(0.79, 0.54, 0.53) : SIMD3<Float>(0.06, 0.055, 0.055)))   // 0.13.26: 짙은 먹색 (콧구멍이 보이게 — 아주 검으면 콧구멍과 구분 안 됨)      // 친칠라 코: 장밋빛 분홍 (0.12.6)
        nm.roughness = .init(floatLiteral: cat ? 0.32 : 0.48)          // 0.13.26: 개 코는 촉촉한 가죽 — 매끈한 플라스틱 구슬처럼 번들거리지 않게
        let nose = ModelEntity(mesh: .generateSphere(radius: 1), materials: [nm])
        nose.position = D.nose - hr
        nose.scale = D.noseS
        headPivot.addChild(nose)
        if !cat, let shape = DogSkin.noseMesh(D.paint, hr) {
            // 0.14.96 몸 파일이 코 모양을 정한 개(말티즈·코카): 매끈한 공 대신 콧방울·콧구멍이 파인 그물 (tools/dog_photo.py nose)
            nose.model?.mesh = shape
            DogSkin.shadeNose(&nm, D.paint, SIMD3<Float>(0.085, 0.078, 0.076), rough: 0.38)      // 0.14.98 그물에 파인 콧구멍: 검은 공은 옛 몸 파일(holes)만
            nose.model?.materials = [nm]
            nose.position = .zero
            nose.scale = SIMD3<Float>(1, 1, 1)
            let hole = DogSkin.plain(SIMD3<Float>(0.004, 0.004, 0.004), rough: 0.95)
            for q in D.paint.noseHoles {
                let h = ModelEntity(mesh: .generateSphere(radius: 1), materials: [hole])
                h.position = SIMD3<Float>(q[0], q[1], q[2]) - hr
                h.scale = SIMD3<Float>(q[3], q[4], q[5])
                headPivot.addChild(h)
            }
        } else if !cat {
            // 콧구멍 둘 (앞 아래, 바깥으로 휜 쉼표 꼴) + 코 아래 가운데 홈 — 0.13.25 까지는 매끈한 검은 공 하나였음
            let ns = D.noseS
            let hole = DogSkin.plain(SIMD3<Float>(0.004, 0.004, 0.004), rough: 0.95)
            for sx: Float in [1, -1] {
                let h = ModelEntity(mesh: .generateSphere(radius: 1), materials: [hole])
                h.position = D.nose - hr + SIMD3<Float>(sx * ns.x * 0.42, -ns.y * 0.12, ns.z * 0.78)
                h.scale = SIMD3<Float>(ns.x * 0.24, ns.y * 0.20, ns.z * 0.26)
                h.orientation = Q.rz(sx * 0.5)
                headPivot.addChild(h)
            }
            let g = ModelEntity(mesh: .generateSphere(radius: 1), materials: [hole])
            g.position = D.nose - hr + SIMD3<Float>(0, -ns.y * 0.62, ns.z * 0.62)
            g.scale = SIMD3<Float>(ns.x * 0.06, ns.y * 0.40, ns.z * 0.12)
            headPivot.addChild(g)
        }
        if cat {
            // 친칠라 코 (0.12.8, tools/preview.py 와 같음): 위가 넓고 아래가 좁은 둥근 세모 + 콧구멍 둘 + 코 밑 인중 선.
            // 0.12.7 까지는 작은 타원 하나라 '코가 너무 작고 이상'했음
            let noseC = D.paint.noseRGB ?? SIMD3<Float>(0.85, 0.55, 0.58)      // 0.14.16 품종 코 빛깔 (샴: 짙은 밤색)
            nm.baseColor = .init(tint: DogSkin.color(noseC))
            nose.model?.materials = [nm]
            let ns = D.noseS
            nose.scale = SIMD3<Float>(ns.x, ns.y * 0.71, ns.z)
            nose.position = D.nose - hr + SIMD3<Float>(0, ns.y * 0.34, 0)
            let dk = DogSkin.plain(D.paint.noseRGB.map { $0 * 0.45 } ?? SIMD3<Float>(0.54, 0.29, 0.32), rough: 0.5)
            if let shape = DogSkin.noseMesh(D.paint, hr) {
                // 0.14.90 몸 파일이 코 모양을 정한 종: 공 둘 대신 그 그물 + 콧구멍
                nose.model?.mesh = shape
                DogSkin.shadeNose(&nm, D.paint, noseC, rough: 0.32)      // 0.14.98
                nose.model?.materials = [nm]
                nose.position = .zero
                nose.scale = SIMD3<Float>(1, 1, 1)
                for q in D.paint.noseHoles {
                    let h = ModelEntity(mesh: .generateSphere(radius: 1), materials: [dk])
                    h.position = SIMD3<Float>(q[0], q[1], q[2]) - hr
                    h.scale = SIMD3<Float>(q[3], q[4], q[5])
                    headPivot.addChild(h)
                }
            } else {
            let lo = ModelEntity(mesh: .generateSphere(radius: 1), materials: [nm])
            lo.position = D.nose - hr + SIMD3<Float>(0, -ns.y * 0.375, -ns.z * 0.1)
            lo.scale = SIMD3<Float>(ns.x * 0.55, ns.y * 0.71, ns.z * 0.86)
            headPivot.addChild(lo)
            for sx: Float in [1, -1] {
                let h = ModelEntity(mesh: .generateSphere(radius: 1), materials: [dk])
                h.position = D.nose - hr + SIMD3<Float>(sx * ns.x * 0.40, -ns.y * 0.11, ns.z * 0.71)
                h.scale = SIMD3<Float>(ns.x * 0.20, ns.y * 0.20, ns.z * 0.29)
                headPivot.addChild(h)
            }
            let ph = ModelEntity(mesh: .generateSphere(radius: 1), materials: [dk])
            ph.position = D.nose - hr + SIMD3<Float>(0, -ns.y * 1.21, -ns.z * 0.24)
            ph.scale = SIMD3<Float>(ns.x * 0.08, ns.y * 0.57, ns.z * 0.24)
            headPivot.addChild(ph)
            }
        }
        // 0.14.42 수염 (형선님 12/23 391 '샴·벵갈 수염 어딨어?'): 수염 패드에서 옆·앞으로 부채꼴로 뻗어 끝이 살짝 처지는 가는 털 — 머리를 따라 움직임
        if let w = D.whisker {
            var wm = PhysicallyBasedMaterial()
            wm.baseColor = .init(tint: DogSkin.color(w.rgb))
            wm.roughness = .init(floatLiteral: 0.38)
            for s: Float in [1, -1] {
                let o = SIMD3<Float>(s * w.pad.x, w.pad.y, w.pad.z)
                guard let mesh = DogSkin.whiskerMesh(w.pad, w.len, sides: [s], origin: o, thin: w.thin) else { continue }
                let e = ModelEntity(mesh: mesh, materials: [wm])
                e.position = o - hr
                headPivot.addChild(e)
                whiskerEnts.append(e)
            }
        }
        // 입 안 색 (0.14.38, 형선님 12/22 20:36 4번 '하품할 때 위쪽 검정 구멍은 뭐야'): 입천장·입바닥을 거의 검정(0.16, 0.05, 0.06)으로 칠해
        // 벌린 입 위쪽이 뚫린 구멍처럼 보였음. 실제 개·고양이 입천장은 분홍빛 살색(주름진 점막), 목구멍 쪽만 어두움 —
        // 입천장은 분홍 살색, 입바닥은 조금 어둡게, 목구멍 쪽(입천장 뒤 끝)에만 작은 어두운 덩어리
        var mm = PhysicallyBasedMaterial()
        mm.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.62, 0.32, 0.34)))
        mm.roughness = .init(floatLiteral: 0.55)
        var fm = PhysicallyBasedMaterial()
        fm.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.48, 0.21, 0.23)))
        fm.roughness = .init(floatLiteral: 0.55)
        var thm = PhysicallyBasedMaterial()
        thm.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.20, 0.06, 0.07)))
        thm.roughness = .init(floatLiteral: 0.7)
        let mouth = ModelEntity(mesh: .generateSphere(radius: 1), materials: [mm])
        mouth.position = D.mouthP - hr
        mouth.scale = D.mouthS
        if !D.mouthBag { headPivot.addChild(mouth); palate = mouth }              // 0.15.0 입 안이 몸 그물에 있으면 덩어리를 붙이지 않음
        let throat = ModelEntity(mesh: .generateSphere(radius: 1), materials: [thm])
        throat.position = D.mouthP - hr - SIMD3<Float>(0, 0, D.mouthS.z * 0.62)
        throat.scale = SIMD3<Float>(D.mouthS.x * 0.6, D.mouthS.y * 1.08, D.mouthS.z * 0.36)
        if !D.mouthBag { headPivot.addChild(throat); throatBall = throat }
        // 벌린 입 안 벽 (0.14.38): 위턱·아래턱 사이 틈을 입꼬리 쪽부터 메우는 납작 공 — 턱을 벌린 만큼 키우고 두 턱 가운데 각으로 기울임 (update).
        // 없으면 크게 벌린 입(하품) 옆·뒤로 목과 바깥이 들여다보여, 아래턱이 얼굴에서 떨어져 매달린 조각처럼 보였음 (형선님 12/22 20:36 1번)
        var wm = PhysicallyBasedMaterial()
        wm.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.24, 0.09, 0.10)))       // 0.14.44 짙게 (형선님 12/24 '혀가 위아래로 통통해 세로로 긴 느낌'): 전 .50·.20·.22 분홍 벽이 벌린 만큼 위아래로 커져 세로로 긴 혀처럼 보였음
        wm.roughness = .init(floatLiteral: 0.6)
        let wall = ModelEntity(mesh: .generateSphere(radius: 1), materials: [wm])
        wall.isEnabled = false
        if !D.mouthBag { headPivot.addChild(wall); mouthWall = wall }
        if let lo = D.mouthLow, !D.mouthBag {
            let floor = ModelEntity(mesh: .generateSphere(radius: 1), materials: [fm])
            floor.position = lo.p - jr
            floor.scale = lo.s
            jawPivot.addChild(floor)
        }
        var tm = PhysicallyBasedMaterial()
        tm.baseColor = .init(tint: DogSkin.color(SIMD3<Float>(0.92, 0.50, 0.55)))
        tm.roughness = .init(floatLiteral: 0.35)
        if D.mouthBag, let tx = DogSkin.tongueTexture() {
            tm.baseColor = .init(tint: .white, texture: MaterialParameters.Texture(tx))      // 0.15.0 은은한 분홍, 가운데 홈, 잔돌기 결
            tm.roughness = .init(floatLiteral: 0.72)
        }
        // 0.14.87 휘는 혀 (FamCore TongueShape): 아랫입술 테두리를 타고 넘음. 점은 턱 뼈 좌표
        var jawV: [SIMD3<Float>] = []
        for v in 0..<D.nv {
            var w: Float = 0
            for k in 0..<4 where Int(D.bi[v * 4 + k]) == J.jaw { w += D.bw[v * 4 + k] }
            if w > 0.5 { jawV.append(D.pos[v] - SIMD3<Float>(0, D.lipDrop.isEmpty ? 0 : D.lipDrop[v], 0)) }
        }
        let shape = TongueShape(p: D.tongueP, s: D.tongueS, floorTop: D.mouthLow.map { $0.p.y + $0.s.y } ?? D.tongueP.y,
                                lipFront: D.mouthP.z + D.mouthS.z + 0.0016, rim: TongueShape.measure(jawV, p: D.tongueP, s: D.tongueS), arch: D.tongueArch)
        let ids = TongueShape.triangles()
        let attrs = [LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: MemoryLayout<DogVert>.offset(of: \DogVert.p) ?? 0),
                     LowLevelMesh.Attribute(semantic: .normal, format: .float3, offset: MemoryLayout<DogVert>.offset(of: \DogVert.n) ?? 16),
                     LowLevelMesh.Attribute(semantic: .uv0, format: .float2, offset: MemoryLayout<DogVert>.offset(of: \DogVert.uv) ?? 32)]
        let desc = LowLevelMesh.Descriptor(vertexCapacity: TongueShape.count, vertexAttributes: attrs,
                                           vertexLayouts: [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: MemoryLayout<DogVert>.stride)],
                                           indexCapacity: ids.count)
        guard let tmesh = try? LowLevelMesh(descriptor: desc) else { return }
        tmesh.withUnsafeMutableIndices { raw in
            ids.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        // 다 내밀어도 드는 넉넉한 상자
        let bl = D.tongueS.z * 3
        let bb = BoundingBox(min: D.tongueP - jr - SIMD3<Float>(repeating: bl), max: D.tongueP - jr + SIMD3<Float>(repeating: bl))
        tmesh.parts.replaceAll([LowLevelMesh.Part(indexCount: ids.count, topology: .triangle, bounds: bb)])
        tongueMesh = tmesh; tongueShape = shape
        shapeTongue(tv: 0, jaw: 0)
        guard let res = try? MeshResource(from: tmesh) else { return }
        jawPivot.addChild(ModelEntity(mesh: res, materials: [tm]))
    }

    /// 0.14.87 혀 값이나 턱 벌림이 눈에 띄게 달라졌을 때만 혀 그물을 고쳐 씀 (점 368개, 입을 다물고 있으면 셈 없음)
    private func shapeTongue(tv: Float, jaw: Float) {
        guard let m = tongueMesh, let sh = tongueShape else { return }
        let j = tv > 0.4 ? jaw : 0                               // 턱 벌림은 내민 혀 끝이 처지는 데만 씀
        if abs(tv - tongueNow.x) < 0.012 && abs(j - tongueNow.y) < 0.02 { return }
        tongueNow = SIMD2<Float>(tv, j)
        let g = sh.build(tv: tv, jaw: j)
        let jr = D.rest[J.jaw]
        let nc = TongueShape.nc, ns = TongueShape.ns
        var vs: [DogVert] = []
        vs.reserveCapacity(g.pos.count)
        for i in g.pos.indices {
            // 그림 자리: 가로 = 옆 자리 (윗면 0.02~0.48, 밑면은 짙은 분홍 한 빛 칸), 세로 = 뿌리 → 끝
            let a: Float = 2 * .pi * Float(i % nc) / Float(nc)
            let c: Float = cos(a), top = sin(a) > -0.01
            let u: Float = 0.5 - 0.5 * cos(.pi * Float(i / nc) / Float(ns))
            vs.append(DogVert(p: g.pos[i] - jr, n: g.nrm[i], uv: SIMD2<Float>(top ? 0.25 + 0.23 * c : 0.75, 0.02 + 0.96 * u)))
        }
        m.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            vs.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
    }

    // MARK: 자세 놓기
    func update(_ job: SkinJob) {
        if first {
            first = false
            lastJob = job
            apply(Self.compute(D, job, buf, paintReady))
            return
        }
        // 0.14.56 자동 시험만: 뼈 자리를 그 장면에서 바로 냄. 시험은 화면을 기다리지 않고 0.5초치를 한꺼번에 돌려, 뒤에서 만든 몸이 늘 0.3~0.5초 늦었고
        // 그 늦은 입 높이를 보고 고개를 맞추느라 입이 위아래로 크게 출렁였음 (기기는 한두 장면만 늦음 — tools/mouth_check.py 로 같은 출렁임 확인)
        if DogSkin.noDraw {
            (R, T, S) = D.fkAll(job.pose, job.growth, lift: job.lift)
            headPivot.transform = DogSkin.xform(R[J.head], S[J.head], T[J.head])
            jawPivot.transform = DogSkin.xform(R[J.jaw], S[J.jaw], T[J.jaw])
            return
        }
        if busy { if pending != nil { FurTime.late += 1 }; pending = job; return }
        busy = true
        lastJob = job
        let d = D, b = buf, pr = paintReady
        skinQueue.async { [weak self] in
            let r = Self.compute(d, job, b, pr)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(r)
                    self.busy = false
                    if let p = self.pending {
                        self.pending = nil
                        self.update(p)
                    }
                }
            }
        }
    }

    private static func xform(_ R: simd_float3x3, _ S: SIMD3<Float>, _ T: SIMD3<Float>) -> Transform {
        var t = Transform()
        t.rotation = simd_quatf(R)
        t.scale = S
        t.translation = T
        return t
    }

    private func apply(_ r: SkinResult) {
        T = r.T; R = r.R; S = r.S
        // 0.14.47 빛깔 그림이 다 구워졌으면(앱을 켜고 처음 잠깐) 무늬 좌표·덩어리·재질을 함께 그림 것으로 바꿈
        let bb = BoundingBox(min: r.lo - 0.02, max: r.hi + 0.02)
        if r.painted != shownPaint {
            shownPaint = r.painted
            for k in meshes.indices { if let m = meshes[k] { lay(m, k, bb) } }
            dress()
        }
        let stride = MemoryLayout<ShellVert>.stride, t0 = CACurrentMediaTime()
        var on = [Bool](repeating: false, count: DogSkin.N)
        for (i, k) in r.ks.enumerated() where !DogSkin.noDraw {
            on[k] = true
            let lo = r.at[i] * stride, hi = lo + D.cut.verts(k) * stride
            // 0.14.102 replace: 통째로 새로 쓰므로 앞 내용을 옮겨 올 까닭이 없음
            meshes[k]?.replaceUnsafeMutableBytes(bufferIndex: 0) { raw in
                r.buf.v.withUnsafeBytes { src in
                    guard hi <= src.count else { return }
                    raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[lo..<min(hi, lo + raw.count)]))
                }
            }
        }
        FurTime.move += CACurrentMediaTime() - t0; FurTime.moves += 1
        FurTime.skin += r.sec; FurTime.skins += 1
        for k in 0..<DogSkin.N where shells[k].isEnabled != on[k] { shells[k].isEnabled = on[k] }
        // 몸을 감싸는 상자: 1cm 넘게 달라졌을 때만 고쳐 씀 (2cm 여유)
        if simd_reduce_max(simd_abs(r.lo - bbLo)) > 0.01 || simd_reduce_max(simd_abs(r.hi - bbHi)) > 0.01 {
            bbLo = r.lo; bbHi = r.hi
            for k in meshes.indices { meshes[k]?.parts.replaceAll(parts(k, bb)) }
        }
        headPivot.transform = DogSkin.xform(r.R[J.head], r.S[J.head], r.T[J.head])
        jawPivot.transform = DogSkin.xform(r.R[J.jaw], r.S[J.jaw], r.T[J.jaw])
        if let wall = mouthWall {
            // 머리 기준 턱 돌림 (턱 크기 = 머리 크기라 머리 쉬는 자세 좌표에서 바로 셈)
            let Rrel = simd_transpose(r.R[J.head]) * r.R[J.jaw]
            let a = atan2(Rrel[1][2], Rrel[1][1])
            // 0.14.53 입을 다물면 입천장·목구멍 덩어리를 위로 접음: 다문 입술 사이로 분홍이 비치던 것 (preview.mouth_parts 와 같은 셈)
            let ko = min(1, max(0.05, abs(a) / 0.12))
            if abs(ko - palateK) > 0.01 {
                palateK = ko
                let c = D.mouthP - D.rest[J.head] + SIMD3<Float>(0, D.mouthS.y * (1 - ko), 0)
                palate?.position = c
                palate?.scale = D.mouthS * SIMD3<Float>(1, ko, 1)
                throatBall?.position = c - SIMD3<Float>(0, 0, D.mouthS.z * 0.62)
                throatBall?.scale = SIMD3<Float>(D.mouthS.x * 0.6, D.mouthS.y * 1.08 * ko, D.mouthS.z * 0.36)
            }
            if abs(a) < 0.06 { if wall.isEnabled { wall.isEnabled = false } }
            else {
                let jr = D.rest[J.jaw], hr = D.rest[J.head]
                let lipY = D.mouthP.y - D.mouthS.y * 0.5
                let Lm = max(0.005, D.mouthP.z + D.mouthS.z + 0.0016 - jr.z)
                let d = Lm * 0.30 * D.paint.mouthWall                                       // 0.14.44 조금 더 안쪽 (전 .38)
                let U = SIMD3<Float>(0, lipY, jr.z + d)
                let Lw = jr + Rrel * (U - jr)
                let gap = simd_length(U - Lw)
                let w = max(D.mouthS.x, D.mouthLow?.s.x ?? 0)
                wall.position = (U + Lw) * 0.5 - hr
                wall.orientation = simd_slerp(simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0)), simd_quatf(Rrel), 0.5)
                wall.scale = SIMD3<Float>(w * 0.92, max(0.0006, gap * 0.62), d * 0.95)
                if !wall.isEnabled { wall.isEnabled = true }
            }
        }
        // 눈 감기: 검은 눈을 위아래로 눌러 가는 선으로 (말티즈 눈가는 검은 테라 감으면 검은 선으로 보임)
        // 0.4.0 까지는 밝은 살색 눈꺼풀 뚜껑(눈보다 큼)이 덮어, 감거나 반쯤 감으면 흰 눈알처럼 보여 무서웠음
        let lidv = min(1, max(r.job.pose.lid, 1 - r.job.eyeOpen))
        let open: Float = 1 - lidv
        let h: Float = 0.14 + 0.86 * open
        // 0.14.46 눈꺼풀 = 얼굴 피부 (compute 에서 눈 둘레 몸 그물을 위아래로 펴 덮음) — 눈·홍채·동공 모양은 그대로.
        // 몸 파일에 눈꺼풀이 없을 때만 옛 방식 (눈 받침을 위아래로 누름)
        for (i, e) in eyeHolders.enumerated() {
            if D.lids == nil {
                e.scale = eyeS * SIMD3<Float>(1, h, 1)
                e.position = eyeRest[i] - SIMD3<Float>(0, D.eyeR * 0.35 * (1 - h) * eyeS.y, 0)
            } else if e.scale != eyeS {
                e.scale = eyeS
                e.position = eyeRest[i]
            }
        }
        if !whiskerEnts.isEmpty {
            let k = 1 / max(0.6, r.S[J.head].x).squareRoot()
            for w in whiskerEnts where w.scale.x != k { w.scale = SIMD3<Float>(repeating: k) }
        }
        if tongueMesh != nil {
            let Rj = simd_transpose(r.R[J.head]) * r.R[J.jaw]
            shapeTongue(tv: min(1, max(0, r.job.pose.tongue)), jaw: abs(atan2(Rj[1][2], Rj[1][1])))
        }
    }

    private nonisolated static func compute(_ D: DogData, _ job: SkinJob, _ buf: SkinBuf, _ painted: Bool) -> SkinResult {
        let t0 = CACurrentMediaTime()
        let (R, T, S) = D.fkAll(job.pose, job.growth, lift: job.lift)      // 0.14.28: 덧뼈(닥스훈트 등뼈 7마디·귀 3마디)까지
        let nj = R.count
        var A = [simd_float3x3](repeating: matrix_identity_float3x3, count: nj)
        var B = [SIMD3<Float>](repeating: .zero, count: nj)
        // 0.14.87 숨 (형선님 12/31 '몸통들도 … 호흡할때도 잠잘때도 조금씩'): 전엔 가슴 뼈가 0.7° 까딱하는 것뿐이라 몸통이 그대로였음.
        // 갈비(가슴 뼈)·배(허리 뼈)를 따르는 살만 옆·위아래로 부풀림. 뼈 자리(T)는 그대로라 다리·발·머리는 움직이지 않음 — 더 드는 셈 없음
        let sqv = max(-1, min(1, job.pose.sq)), blv = max(-1, min(1, job.pose.belly))
        let ribs = SIMD3<Float>(1 + SkinK.ribs.x * sqv, 1 + SkinK.ribs.y * sqv, 1)
        let gut = SIMD3<Float>(1 + SkinK.gut.x * blv, 1 + SkinK.gut.y * blv, 1)
        let nJ = J.count, ex = D.extras
        for i in 0..<nj {
            var br = SIMD3<Float>(1, 1, 1)
            if i == J.chest { br = ribs } else if i == J.spine { br = gut }
            else if i >= nJ, i - nJ < ex.count, ex[i - nJ].mid, ex[i - nJ].group == 0 {      // 닥스훈트 등뼈 마디: 양 끝 뼈 사이로
                let e = ex[i - nJ]
                var u = br, w = br
                if e.a == J.chest { u = ribs } else if e.a == J.spine { u = gut }
                if e.b == J.chest { w = ribs } else if e.b == J.spine { w = gut }
                br = u + (w - u) * e.t
            }
            let sc = simd_float3x3(diagonal: S[i] * br)
            A[i] = R[i] * sc
            B[i] = T[i] - A[i] * D.restAll[i]
        }
        let n = D.nv
        let M = max(4, min(SkinK.N, job.shells))
        var ks: [Int] = []
        for i in 0..<M {
            let k = Int((Float(i) * Float(SkinK.N - 1) / Float(M - 1)).rounded())
            if ks.last != k, D.cut.draws(k) { ks.append(k) }
        }
        // 그릇 되쓰기 (겹 수가 바뀔 때만 새로) — 아래에서 모든 칸을 다시 씀
        let cut = D.cut
        var at: [Int] = [], total = 0
        for k in ks { at.append(total); total += cut.verts(k) }
        if buf.v.count != total { buf.v = [ShellVert](repeating: ShellVert(x: 0, y: 0, z: 0, nx: 0, ny: 0, nz: 0, nw: 0), count: total) }
        let cb = job.growth.coatBody, cl = job.growth.coatLong, g = max(0.2, job.growth.g)
        let fn = job.floorN, fd = job.floorD
        let fc = job.floorC, fax = job.floorAx, faz = SIMD2<Float>(-job.floorAx.y, job.floorAx.x), fh = job.floorHalf, fo = job.floorOut
        let vol = D.paint.vol, dr = vol?.droop ?? SIMD2<Float>(0.20, 0.12), keep: Float = vol?.keep ?? 0
        let ts: [Float] = ks.map { k in vol?.height(k, of: SkinK.N) ?? Float(k) / Float(SkinK.N - 1) }      // 겹마다 털 높이
        // 0.14.102 점의 단계마다 셈할 겹 (그릇 자리, 털 높이)
        let plan: [[(at: Int, t: Float)]] = (0...3).map { s in ks.indices.filter { cut.need(ks[$0]) <= s }.map { (at[$0], ts[$0]) } }
        let tunOn = job.tunOn, tunM = job.tunM, tunO = job.tunO, tunMinv = job.tunMinv, tcy = job.tunCY, tr = job.tunR, thl = job.tunHalfLen
        var lo = SIMD3<Float>(repeating: 9), hi = SIMD3<Float>(repeating: -9)
        // 0.14.46 눈꺼풀 = 얼굴 피부: 감은 만큼 눈 둘레 쉬는 자세 점·법선을 옮긴 뒤 뼈로 옮김 (tools/eyelids.py lid_apply 와 같은 셈)
        let lidv = min(1, max(job.pose.lid, 1 - job.eyeOpen))
        var lidP: [SIMD3<Float>] = [], lidN: [SIMD3<Float>] = [], lidW: [Float] = []
        let LS = D.lids
        if let ls = LS, lidv > 1e-4 {
            lidP.reserveCapacity(ls.vid.count); lidN.reserveCapacity(ls.vid.count); lidW.reserveCapacity(ls.vid.count)
            for j in 0..<ls.vid.count {
                let v = Int(ls.vid[j])
                let q = ls.pos(j, D.pos[v], lidv)
                lidP.append(q)
                lidN.append(ls.normal(j, D.nrm[v], lidv))
                // 움직인 만큼 머리 뼈만 따름 (tools/eyelids.py lid_rigid): 새끼는 목·머리 크기가 달라, 목 무게가 있는 눈 둘레 살이
                // 눈알(머리를 따름)보다 덜 커져 다 감아도 눈이 반쯤 보였음
                lidW.append(min(1, simd_length(q - D.pos[v]) / (ls.rigid * ls.R)))
            }
        }
        let hj = J.head
        let lidOn = !lidP.isEmpty
        // 0.15.0 벌린 만큼 아랫입술 가운데를 곧게 내림 (tools/preview.py shells 와 같은 셈)
        let jawRel = simd_transpose(R[J.head]) * R[J.jaw]
        let lipK: Float = D.lipDrop.isEmpty ? 0 : min(1, abs(atan2(jawRel[1][2], jawRel[1][1])) / D.lipDropA)
        buf.v.withUnsafeMutableBufferPointer { out in
        for j in 0..<n {
            let v = Int(cut.order[j])
            var p = SIMD3<Float>(0, 0, 0), nn = SIMD3<Float>(0, 0, 0), cc = SIMD3<Float>(0, 0, 0)
            var rp = D.pos[v], rn = D.nrm[v]
            let rc = D.comb[v]
            var lj = -1
            if lidOn, let ls = LS {
                lj = Int(ls.of[v])
                if lj >= 0 { rp = lidP[lj]; rn = lidN[lj] }
            }
            if lipK > 0 { rp.y -= D.lipDrop[v] * lipK }
            for k in 0..<4 {
                let w = D.bw[v * 4 + k]
                if w <= 0 { continue }
                let b = Int(D.bi[v * 4 + k])
                let pp: SIMD3<Float> = A[b] * rp + B[b]
                p += pp * w
                nn += (R[b] * rn) * w
                cc += (R[b] * rc) * w
            }
            // 0.14.40b 다리 경첩 둘레 (형선님 '접힐 때 종이 접히듯'): 선형 섞기는 굽힐수록 바깥 살이 관절 둘레 호 안쪽 직선으로 와 납작하게 꺼짐 →
            // 부모·자식 뼈로 옮긴 두 자리를 자식 관절에서 본 방향으로 구면 보간(길이는 선형). tools/preview.py hinge_arc 와 같은 셈
            let hg = D.hinge[v]
            if hg >= 0 {
                let ka = Int(hg & 15), kc = Int((hg >> 4) & 15), jc = Int(hg >> 8)
                let ba = Int(D.bi[v * 4 + ka]), bc = Int(D.bi[v * 4 + kc])
                let wa = D.bw[v * 4 + ka], wc = D.bw[v * 4 + kc]
                let pa = A[ba] * rp + B[ba], pc = A[bc] * rp + B[bc]
                let jp = T[jc]
                let va = pa - jp, vc = pc - jp
                let la = simd_length(va), lc = simd_length(vc)
                if la > 1e-6 && lc > 1e-6 {
                    let t = wc / (wa + wc)
                    let ua = va / la, uc = vc / lc
                    let th = acos(max(-1, min(1, simd_dot(ua, uc))))
                    let st = sin(th)
                    let dir: SIMD3<Float> = st > 1e-3 ? (ua * sin((1 - t) * th) + uc * sin(t * th)) / st : ua * (1 - t) + uc * t
                    let arc = jp + dir * ((1 - t) * la + t * lc)
                    p += (arc - (pa * (wa / (wa + wc)) + pc * t)) * (wa + wc)
                }
            }
            if lj >= 0 {
                let w = lidW[lj]
                let ph: SIMD3<Float> = A[hj] * rp + B[hj]
                p += (ph - p) * w
                nn = simd_normalize(nn) * (1 - w) + (R[hj] * rn) * w
            }
            let nl = simd_length(nn)
            if nl > 1e-6 { nn /= nl }
            var d: SIMD3<Float> = nn + cc
            let dl = simd_length(d)
            if dl > 1e-6 { d /= dl }
            let lg = D.lng[v]
            let L: Float = D.fur[v] * (cb + (cl - cb) * lg) / g
            var droop: SIMD3<Float> = job.gravity * (dr.x + dr.y * lg)
            if keep > 0 { droop -= nn * (min(0, simd_dot(droop, nn)) * keep) }      // 0.14.91 등 위 털이 살 속으로 파묻히지 않게
            droop += job.sway * (0.25 + 0.75 * lg)
            var nq: SIMD3<Float> = simd_clamp(nn, SIMD3<Float>(repeating: -1), SIMD3<Float>(repeating: 1)) * 32767
            if !(nq.x + nq.y + nq.z).isFinite { nq = .zero }               // 수가 아닌 값을 정수로 바꾸면 앱이 멈춤
            let nx = Int16(nq.x), ny = Int16(nq.y), nz = Int16(nq.z)
            var onFloor = true
            if fh.x > 0 {
                let dv = SIMD2<Float>(p.x, p.z) - fc
                onFloor = abs(simd_dot(dv, fax)) <= fh.x && abs(simd_dot(dv, faz)) <= fh.y
            }
            for (from, t) in plan[Int(cut.lev[j])] {
                var q: SIMD3<Float> = p + (d * t + droop * (t * t)) * L
                let h: Float = simd_dot(q, fn) - (onFloor ? fd : fo) - 0.0015 * t
                if h < 0 { q -= fn * h }
                if tunOn {
                    // Specs.tunnelClamp 와 같은 계산 (FamCore 검사가 그쪽을 봄): 길이 안 · 원 밖 · 벽에서 8cm 안인 점만 원 가운데 쪽으로
                    let tq = tunM * q + tunO
                    if abs(tq.z) <= thl {
                        let v = SIMD2<Float>(tq.x, tq.y - tcy), l = simd_length(v)
                        if l > tr && l < tr + 0.088 {
                            let k = v * (tr / l)
                            q = tunMinv * (SIMD3<Float>(k.x, tcy + k.y, tq.z) - tunO)
                        }
                    }
                }
                out[from + j] = ShellVert(x: q.x, y: q.y, z: q.z, nx: nx, ny: ny, nz: nz, nw: 0)
                lo = simd_min(lo, q); hi = simd_max(hi, q)
            }
        }
        }
        let r = SkinResult(buf, ks, at, R, T, S, job, lo, hi, painted)
        r.sec = CACurrentMediaTime() - t0
        return r
    }
}


/// 0.14.47 빛깔 그림 굽기 (샴·벵갈). 기본 재질은 무늬 좌표가 하나뿐이라 '털 가닥 무늬(6cm 마다 되풀이)'와 '몸 전체 그림'을 같은 좌표(uv1)에 맞춰 두 장을 만듦:
/// · 높이 무늬: 털 가닥 무늬(<털>_h)를 몸을 펼친 좌표에 깔음 (4096², 종마다 한 장 — 나이·깨끗함과 상관없음)
/// · 빛깔: 다 자란 그림과 새끼 그림을 나이로 섞고 더러움을 얹은 뒤 털 가닥 사이 그늘을 곱함 (2048²)
/// 셈은 앞 셰이더 그래프와 같음 (섞기는 선형 빛깔에서). 굽는 일은 메인 스레드 밖에서, 다 될 때까지는 구역 빛깔.
/// **팸 몸을 셰이더 그래프 재질(.usda)로 칠하지 말 것** — 시스템 화면 프로그램이 죽음 (docs/WORKLOG-0.14.md 0.14.47, tools/mat_check.py 가 막음)
@MainActor enum FurPaint {
    static let hSize = 4096, cSize = 2048
    static var heights: [String: TextureResource] = [:]
    private static var hTask: [String: Task<TextureResource?, Never>] = [:]
    private static var cTask: [String: Task<TextureResource?, Never>] = [:]
    private struct Weak { weak var t: TextureResource? }
    private static var colors: [String: Weak] = [:]
    private static var recent: [TextureResource] = []
    /// 화면 찍기(FaceDemo)가 보여 주는 한 줄
    private(set) static var status: String?
    /// 털 가닥 밝기 바닥 (tools/*_build.py fur_texture 의 lum0 — 가닥 사이 그늘)
    nonisolated static let lum0: [String: Float] = ["siamese_fur": 0.93, "bengal_fur": 0.92]

    nonisolated static func grime(_ clean: Float) -> Float { Q.interp(clean, [0, 0.25, 0.5, 0.75, 1], [0.86, 0.64, 0.34, 0.06, 0]) }

    /// 굽기 부탁: 그림 이름 · 털 무늬 · 되풀이 수(uv0 = rep × uv1 — tools/dog_build.paint_step) · 새끼 섞는 양 · 더러움
    struct Ask: Sendable {
        let paint: String, fur: String, rep: Float, dark: Float, grime: Float, mid: SIMD3<Float>
        var hKey: String { "\(fur)|\(Int(rep * 1000))" }
        var key: String { "\(paint)|\(Int(dark * 100))|\(Int(grime * 1000))" }
        init?(_ d: DogData, dark: Float, clean: Float) {
            guard let p = d.paintTex, let u1 = d.uv1, u1.count == d.uv.count else { return nil }
            var a: Float = 0, b: Float = 0
            for v in 0..<u1.count { a += d.uv[v].x; b += u1[v].x }
            guard b > 0, a / b > 1, a / b < 32 else { return nil }
            paint = p; fur = d.furTex; rep = a / b; self.dark = dark
            // 겹마다 조금 다른 더러움(뿌리 .85 ~ 끝 1)과 뿌리 그늘은 가운데 겹 값으로 한 번만 구움 (그늘은 겹마다 다시 곱함)
            grime = FurPaint.grime(clean) * 0.925
            var m = SIMD3<Float>(repeating: d.paint.rootK + (1 - d.paint.rootK) * 0.5)
            if let tt = d.paint.tipTint { m = m * (SIMD3<Float>(1, 1, 1) + (tt - SIMD3<Float>(1, 1, 1)) * 0.25) }
            mid = simd_min(m, SIMD3<Float>(1, 1, 1))
        }
    }

    static func cached(_ key: String) -> TextureResource? { colors[key]?.t }

    static func bake(_ a: Ask) async -> (h: TextureResource, c: TextureResource)? {
        let ht = hTask[a.hKey] ?? Task { await make(raw: true) { heightImage(a) } }
        hTask[a.hKey] = ht
        guard let h = await ht.value else { status = "빛깔 그림 못 씀: 높이 무늬"; return nil }
        heights[a.hKey] = h
        if let c = cached(a.key) { return (h, c) }
        let ct = cTask[a.key] ?? Task { await make(raw: false) { colorImage(a) } }
        cTask[a.key] = ct
        let c = await ct.value
        cTask[a.key] = nil
        guard let c else { status = "빛깔 그림 못 씀: 빛깔"; return nil }
        colors[a.key] = Weak(t: c)
        recent.append(c)
        if recent.count > 3 { recent.removeFirst() }
        status = "빛깔 그림 구움"
        return (h, c)
    }

    /// 여섯 종 다 자란·새끼 빛깔을 미리 (화면 찍기·시험)
    static func warm() async {
        for b in Breeds.all { if let d = DogData.of(b), let a = Ask(d, dark: 0, clean: 1) { _ = await bake(a) } }
    }

    private static func make(raw: Bool, _ f: @escaping @Sendable () -> CGImage?) async -> TextureResource? {
        guard let img = await Task.detached(priority: .userInitiated, operation: f).value else { return nil }
        return try? await TextureResource(image: img, options: .init(semantic: raw ? .raw : .color))
    }

    /// 그림 파일의 값 그대로 (빛깔 공간을 바꾸지 않음) — RGBA 8비트
    nonisolated private static func pixels(_ name: String) -> (p: [UInt8], w: Int, h: Int)? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Model"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = cg.width, h = cg.height
        var p = [UInt8](repeating: 255, count: w * h * 4)
        let sp = cg.colorSpace?.model == .rgb ? cg.colorSpace! : CGColorSpaceCreateDeviceRGB()
        let ok = p.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sp,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (p, w, h) : nil
    }

    nonisolated private static func image(_ p: [UInt8], _ w: Int, _ h: Int, gray: Bool) -> CGImage? {
        guard let prov = CGDataProvider(data: Data(p) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: gray ? 8 : 32, bytesPerRow: gray ? w : w * 4,
                       space: gray ? CGColorSpaceCreateDeviceGray() : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()),
                       bitmapInfo: CGBitmapInfo(rawValue: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// 털 가닥 높이 무늬를 몸을 펼친 좌표(uv1)에 깐 흑백 값 (size²). uv0 = rep × uv1(세로 뒤집기 전) 이라, 무늬 줄 0 이 그림 맨 아래에서 시작해 위로 되풀이
    nonisolated private static func strands(_ fur: String, _ rep: Float, _ size: Int) -> [UInt8]? {
        guard let t = pixels(fur + "_h") else { return nil }
        let n = Int(rep.rounded(.up)), W = t.w * n, H = t.h * n
        var big = [UInt8](repeating: 0, count: W * H)
        var one = [UInt8](repeating: 0, count: t.w * t.h)
        t.p.withUnsafeBufferPointer { s in one.withUnsafeMutableBufferPointer { d in for i in 0..<d.count { d[i] = s[i * 4] } } }
        big.withUnsafeMutableBytes { b in one.withUnsafeBytes { o in
            for y in 0..<H {
                let row = (H - 1 - y) % t.h
                for k in 0..<n { memcpy(b.baseAddress! + y * W + k * t.w, o.baseAddress! + row * t.w, t.w) }
            }
        } }
        guard let img = image(big, W, H, gray: true) else { return nil }
        var out = [UInt8](repeating: 0, count: size * size)
        let f = CGFloat(size) / (CGFloat(rep) * CGFloat(t.w))
        let ok = out.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(img, in: CGRect(x: 0, y: 0, width: CGFloat(W) * f, height: CGFloat(H) * f))
            return true
        }
        return ok ? out : nil
    }

    nonisolated private static func heightImage(_ a: Ask) -> CGImage? {
        guard let g = strands(a.fur, a.rep, hSize) else { return nil }
        return image(g, hSize, hSize, gray: true)
    }

    nonisolated private static func colorImage(_ a: Ask) -> CGImage? {
        guard var p = pixels(a.paint) else { return nil }
        let y = a.dark > 0 ? pixels(a.paint + "_young") : nil
        if let y, y.p.count != p.p.count { return nil }
        // 0~255 sRGB ↔ 선형
        func ln(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        func un(_ c: Float) -> UInt8 {
            let v: Float = c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
            return UInt8(max(0, min(255, v * 255 + 0.5)))
        }
        var lin = [Float](repeating: 0, count: 256), enc = [UInt8](repeating: 0, count: 4097)
        for i in 0..<256 { lin[i] = ln(Float(i) / 255) }
        for i in 0...4096 { enc[i] = un(Float(i) / 4096) }
        let mid = SIMD3<Float>(ln(a.mid.x), ln(a.mid.y), ln(a.mid.z))
        let gl: SIMD3<Float> = SIMD3<Float>(0.47, 0.40, 0.31) / mid
        let gd: SIMD3<Float> = SIMD3<Float>(0.36, 0.31, 0.26) / mid
        if a.dark > 0 || a.grime > 0 {
            let dk = a.dark, gr = a.grime
            p.p.withUnsafeMutableBufferPointer { d in
                for i in stride(from: 0, to: d.count, by: 4) {
                    var c = SIMD3<Float>(lin[Int(d[i])], lin[Int(d[i + 1])], lin[Int(d[i + 2])])
                    if let y {
                        let yc = SIMD3<Float>(lin[Int(y.p[i])], lin[Int(y.p[i + 1])], lin[Int(y.p[i + 2])])
                        c += (yc - c) * dk
                    }
                    if gr > 0 {
                        let b = c * mid
                        let lum: Float = simd_dot(b, SIMD3<Float>(0.2126, 0.7152, 0.0722))
                        let g: SIMD3<Float> = lum > 0.214 ? gl : gd
                        c += (g - c) * gr
                    }
                    let q: SIMD3<Float> = simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1)) * Float(4096)
                    d[i] = enc[Int(q.x)]; d[i + 1] = enc[Int(q.y)]; d[i + 2] = enc[Int(q.z)]
                }
            }
        }
        guard let small = image(p.p, p.w, p.h, gray: false), let g = strands(a.fur, a.rep, cSize) else { return nil }
        let n = cSize
        var out = [UInt8](repeating: 255, count: n * n * 4)
        let ok = out.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(small, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        // 털 가닥 사이 그늘: 1 − (1 − 높이) × (1 − lum0) 을 sRGB 값에 곱함 (선형에서 2.2 제곱을 곱하는 것과 거의 같음)
        let l0 = lum0[a.fur] ?? 0.9
        var sh = [Int](repeating: 256, count: 256)
        for i in 0..<256 {
            let gap: Float = (1 - Float(i) / 255) * (1 - l0)
            sh[i] = Int(((1 - gap) * 256).rounded())
        }
        out.withUnsafeMutableBufferPointer { d in g.withUnsafeBufferPointer { h in
            for i in 0..<h.count {
                let k = sh[Int(h[i])], o = i * 4
                d[o] = UInt8((Int(d[o]) * k) >> 8); d[o + 1] = UInt8((Int(d[o + 1]) * k) >> 8); d[o + 2] = UInt8((Int(d[o + 2]) * k) >> 8)
            }
        } }
        return image(out, n, n, gray: false)
    }
}
