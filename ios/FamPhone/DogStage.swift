import SwiftUI
import RealityKit
import AVFoundation
import simd

/// 폰에서 보는 지금의 팸: 비전 앱과 같은 그물·털·움직임 코드(DogSkin·DogAnimator)로 그려, 손가락으로 돌려 봄.
/// 무엇을 하고 있는지(Doing)에 맞는 자세·작은 동작을 되풀이함. 보기만 하는 화면 — 여기서 상태를 바꾸지 않음
@MainActor
final class DogStage {
    let root = Entity()
    private let dog = Entity()
    private let cam = PerspectiveCamera()
    private var anim: DogAnimator?
    private var skin: DogSkin?
    var sub: EventSubscription?
    private(set) var ready = false

    // 보는 방향 (손가락으로 바꿈)
    private var yaw: Float = 0.55
    private var pitch: Float = 0.28
    private var zoom: Float = 1
    private var yaw0: Float = 0.55, pitch0: Float = 0.28, zoom0: Float = 1
    private var camPos = SIMD3<Float>(0, 0.3, 1)

    private var pet = PetState()
    private var doing: Doing = .calm
    private var started = false
    private var holdNext: String?
    private var nextAt: Float = 2
    private var t: Float = 0

    /// 지금 몸의 종류 (팸을 바꾸면 종류에 맞는 몸으로 — 0.12.0 고양이)
    private var kind: Kind?
    private var model = ""
    private var cat: Bool { kind == .cat }

    /// 이 무대에서 한 번 만든 몸 (0.14.30): 이름표를 누르거나 넘길 때마다 털 몸(껍데기 18겹 그물·재질)을 새로 만들어
    /// 팸이 여섯(여섯 종)이면 누를 때마다 무대 셋이 저마다 몸을 다시 만들며 화면이 멈칫했음 → 한 번 만든 몸은 종마다 두고 다시 씀
    private var built: [String: (anim: DogAnimator, skin: DogSkin)] = [:]

    /// 종류에 맞는 몸을 놓음 (이미 그 종류면 그대로)
    private func body(_ b: Breed) {
        guard ready, b.model != model else { return }
        let pair: (anim: DogAnimator, skin: DogSkin)
        if let c = built[b.model] { pair = c }
        else {
            let t0 = PagerProbe.now
            defer { PagerProbe.span("build \(b.model)", t0) }
            guard let d = DogData.of(b), let sk = DogSkin(d) else { return }
            pair = (DogAnimator(d), sk)
            built[b.model] = pair
        }
        model = b.model
        skin?.entity.removeFromParent()
        kind = b.kind
        anim = pair.anim
        skin = pair.skin
        dog.addChild(pair.skin.entity)
        skinAcc = 1
        started = false
    }

    func setup() {
        guard !ready else { return }
        ready = true
        root.addChild(dog)
        // 깔개 (그림자가 떨어질 바닥)
        var mm = PhysicallyBasedMaterial()
        mm.baseColor = .init(tint: UIColor(red: 0.50, green: 0.43, blue: 0.37, alpha: 1))
        mm.roughness = .init(floatLiteral: 1)
        let mat = ModelEntity(mesh: .generateBox(width: 0.62, height: 0.012, depth: 0.62, cornerRadius: 0.006), materials: [mm])
        mat.position = SIMD3<Float>(0, -0.006, 0)
        root.addChild(mat)
        // 빛: 앞 왼쪽 위에서 (그림자 있음) — 둘레 빛은 RealityView 기본값
        let sun = DirectionalLight()
        sun.light.intensity = 1400
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 3, depthBias: 2)
        sun.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(0.7, 1.6, 0.9), relativeTo: nil)
        root.addChild(sun)
        cam.camera.fieldOfViewInDegrees = 34
        root.addChild(cam)
        placeCamera()
    }

    func show(_ p: PetState, _ d: Doing) {
        pet = p
        body(p.breed)
        if d != doing || !started {
            doing = d
            // 무대가 준비되기 전에 불리면 시작한 것으로 치지 않음
            // (0.4.0~0.5.0: 준비 전 호출로 '시작함'만 남고 자세를 안 잡아, 자는 중인데 서 있었음)
            guard anim != nil else { return }
            started = true
            begin()
        }
    }

    // MARK: 손가락
    func drag(_ dx: CGFloat, _ dy: CGFloat) {
        yaw = yaw0 - Float(dx) * 0.011
        pitch = min(1.25, max(0.03, pitch0 + Float(dy) * 0.008))
    }
    func dragEnd() { yaw0 = yaw; pitch0 = pitch }
    func pinch(_ m: CGFloat) { zoom = min(2.2, max(0.6, zoom0 / Float(m))) }
    func pinchEnd() { zoom0 = zoom }

    private func placeCamera() {
        let g = anim?.growth.g ?? 1
        let size: Float = 0.30 + 0.70 * g                      // 강아지가 작으면 가까이
        let dist: Float = 1.05 * size * zoom
        let target = SIMD3<Float>(0, 0.13 * g, 0)
        let p = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * dist + target
        camPos = p
        cam.look(at: target, from: p, relativeTo: nil)
    }

    // MARK: 하고 있는 일에 맞는 자세
    private var baby: Bool { pet.age() < 21 }

    private func begin() {
        guard let a = anim else { return }
        a.sizeMul = pet.breed.sizeMul(male: pet.male)        // 0.14.13 암컷은 조금 작게 (같은 몸을 팸마다 돌려 씀)
        a.age = pet.age()
        a.overlay(nil)
        a.stop()
        holdNext = nil
        nextAt = t + 2.5
        if baby {
            a.setPosture("newborn")
            if doing == .sleeping { holdNext = "nb_sleep" }
            return
        }
        switch doing {
        case .sleeping:
            // 자는 자세 (0.13.8): 늘 웅크린 자세 하나였던 것을, 비전 앱처럼 웅크리기·옆으로 눕기·엎드려 턱 괴기(고양이는 식빵도) 중에서
            // 팸마다·시간마다 바뀌게 (한 잠 동안은 같은 자세). 늙으면 옆으로 눕기를 더 자주
            let senior = Stage.of(pet.age(), pet.breed.kind) == .senior
            let opts: [(String, String)] = cat ? [("curl", "sleep_curl"), ("side", "sleep_side"), ("rest", "sleep_rest"), ("loaf", "sleep_loaf")]
                                               : [("curl", "sleep_curl"), ("side", "sleep_side"), ("rest", "sleep_rest")]
            let h = Int(Date().timeIntervalSince1970 / 5400) &+ pet.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            let pick = senior && h % 2 == 0 ? ("side", "sleep_side") : opts[h % opts.count]
            a.setPosture(pick.0)
            holdNext = pick.1
        case .bored: a.setPosture(cat ? "loaf" : "rest")
        case .potty, .together, .happy: a.setPosture("stand")
        default: a.setPosture("sit")
        }
    }

    /// 톡 건드림: 지금 상태에 맞게 짧게 반응하고 소리를 냄 (자면 귀만 쫑긋, 배고프면 낑낑, 기분 좋으면 갸웃·꼬리)
    func poke() {
        guard let a = anim, !a.busy else { return }
        let age = pet.age()
        nextAt = t + 5
        if baby {
            if doing != .sleeping { a.play("nb_squirm", then: "newborn") }
            PhoneSound.shared.play(cat ? "cat/mew" : "mewl", age: age, gain: 0.7)
            return
        }
        if cat {
            // 고양이: 자면 귀만, 배고프면 야옹, 심심하면 엉덩이 씰룩, 기분 좋으면 천천히 눈 깜빡이며 골골
            switch doing {
            case .sleeping: a.overlay("ear_perk")
            case .hungry, .thirsty, .lonely: a.overlay("meow"); PhoneSound.shared.play("cat/meow", age: age, gain: 0.8)
            case .bored: a.setPosture("stand"); a.play("bow_wiggle", then: "stand"); PhoneSound.shared.play("cat/chirp", age: age, gain: 0.7)
            default: a.overlay("blink_slow"); pokeAt = t; PhoneSound.shared.play(Bool.random() ? "cat/purr" : "cat/trill", age: age, gain: 0.7)
            }
            return
        }
        switch doing {
        case .sleeping:
            a.overlay("ear_perk")
            PhoneSound.shared.play("sigh", age: age, gain: 0.6)
        case .hungry, .thirsty, .lonely:
            a.overlay("whine")
            PhoneSound.shared.play(Bool.random() ? "whine" : "whimper", age: age, gain: 0.8)
        case .bored:
            a.setPosture("stand")
            a.play("bow_wiggle", then: "stand")
            PhoneSound.shared.play(age < 56 ? "yip" : "bark", age: age, gain: 0.8)
        default:
            a.overlay(Bool.random() ? "tilt_lr" : "ear_perk")
            pokeAt = t
            PhoneSound.shared.play(age < 56 ? "yip" : (Bool.random() ? "woof" : "sniff"), age: age, gain: 0.7)
        }
    }
    private var pokeAt: Float = -9

    /// 몇 초마다 그 상태다운 작은 동작 하나
    private func fidget() {
        guard let a = anim, !a.busy else { return }
        if baby {
            if doing == .sleeping { return }
            a.play(doing == .hungry || Bool.random() ? "nb_root" : "nb_squirm", then: "newborn")
            return
        }
        let r = Int.random(in: 0..<6)
        if cat {
            switch doing {
            case .sleeping: break
            case .hungry, .thirsty: if r < 3 { a.overlay("meow") } else { a.overlay("lick_lips") }
            case .potty: a.play("sniff_ground", then: "stand")
            case .lonely: if r < 3 { a.overlay("look_up") } else { a.overlay("meow") }
            case .bored: if r < 2 { a.overlay("yawn") } else if r < 4 { a.overlay("blink_slow") } else { a.overlay(Bool.random() ? "look_l" : "look_r") }
            default:
                switch r {
                case 0: a.setPosture(["sit", "loaf", "down"].randomElement() ?? "sit")
                case 1: if a.posture == "sit" { a.play("groom_face", then: "sit") } else { a.overlay("yawn") }
                case 2: a.overlay("blink_slow")
                case 3: a.overlay(Bool.random() ? "look_l" : "look_r")
                case 4: a.overlay("ear_perk")
                default: a.overlay(Bool.random() ? "tilt_l" : "tilt_r")
                }
            }
            return
        }
        switch doing {
        case .sleeping: break
        case .hungry:
            if r < 2 { a.overlay("whine") } else if r < 4, a.posture == "sit" { a.play("paw_at", then: "sit") } else { a.overlay("lick_lips") }
        case .thirsty:
            if r < 3 { a.overlay("lick_lips") } else { a.overlay("pant", hold: true) }
        case .potty:
            if r < 3 { a.play("sniff_ground", then: "stand") } else { a.play(Bool.random() ? "spin_l" : "spin_r", then: "stand") }
        case .lonely:
            if r < 2 { a.overlay("whine") } else if r < 4 { a.overlay("look_up") } else { a.overlay(Bool.random() ? "tilt_l" : "tilt_r") }
        case .bored:
            if r < 2 { a.overlay("yawn") } else if r < 4 { a.overlay("blink_slow") } else { a.overlay(Bool.random() ? "look_l" : "look_r") }
        case .happy, .together:
            switch r {
            case 0: a.setPosture(a.posture == "stand" ? "sit" : "stand")
            case 1: if a.posture == "stand" { a.play("shake") } else { a.overlay("tilt_lr") }
            case 2: if a.posture == "stand" { a.play("stretch_front") } else { a.overlay("ear_perk") }
            case 3: a.overlay("tilt_lr")
            case 4: a.overlay("pant", hold: true)
            default: a.overlay("ear_perk")
            }
        case .calm:
            switch r {
            case 0: a.setPosture(["sit", "down", "rest", "sploot"].randomElement() ?? "sit")
            case 1: a.overlay("yawn")
            case 2: a.overlay(Bool.random() ? "look_l" : "look_r")
            case 3: if a.posture == "sit" { a.play(Bool.random() ? "scratch_l" : "scratch_r", then: "sit") } else { a.overlay("blink_slow") }
            case 4: a.overlay("ear_perk")
            default: a.overlay(Bool.random() ? "tilt_l" : "tilt_r")
            }
        }
    }

    /// 화면 가운데 페이지인지 (0.13.44 넘겨 보기): 옆 페이지는 넘기는 동안만 보임.
    /// 0.14.30 (형선님 1번 '켜자마자 폰이 뜨거움'): 옆 페이지는 넘기지 않는 동안 아예 그리지도 셈하지도 않음 — 전엔 화면 밖에서도
    /// 무대 셋이 다 그려지고 옆 둘도 0.15초마다 털 18겹을 다시 셈했음. 넘기기 시작하면(focused) 바로 다시 그림
    var focused = true { didSet { root.isEnabled = focused; if focused, !oldValue { waking = true } } }
    private var waking = false                           // 0.14.59 재기용: 켠 뒤 첫 그림까지
    /// 털 다시 셈하기 간격 (0.14.30): 몸 움직임은 화면마다 셈하되 털(점 수 × 18겹)은 1/30초마다 — 화면마다(60번) 셈해 한 코어가 쉬지 못했음.
    /// 카메라(손가락으로 돌려 보기)는 화면마다 그대로라 돌려 볼 때 부드러움
    private var skinAcc: Float = 1
    private static let skinEvery: Float = 1.0 / 30

    func tick(_ dt0: Float) {
        guard focused, let a = anim, let sk = skin else { return }
        let dt = min(0.1, dt0)
        if waking { waking = false; PagerProbe.mark("wake \(pet.name)") }
        let probe0 = PagerProbe.now
        defer { PagerProbe.span("tick", probe0) }
        t += dt
        a.sizeMul = pet.breed.sizeMul(male: pet.male)        // 0.14.13 암컷은 조금 작게 (같은 몸을 팸마다 돌려 씀)
        a.age = pet.age()
        let g = a.growth.g
        if let h = holdNext, a.settled { a.hold(h); holdNext = nil }
        if t > nextAt {
            nextAt = t + Float.random(in: 4...9)
            fidget()
        }
        let sleeping = doing == .sleeping
        a.asleep = sleeping && holdNext == nil
        a.wagBoost = sleeping ? 0 : (0.3 + 1.1 * pet.mood + (doing == .together ? 0.7 : 0) + (t - pokeAt < 3 ? 0.9 : 0))
        a.tailUp = cat && !sleeping && (doing == .happy || doing == .together || t - pokeAt < 3) ? 1 : 0
        a.breathRate = 0.38
        // 깨어 있으면 가끔 나(카메라)를 봄
        a.look = (sleeping || baby) ? nil : camPos / max(0.2, g)
        a.lookOn = sleeping ? 0 : 1
        let job = a.tick(dt)
        skinAcc += dt
        if skinAcc >= DogStage.skinEvery {
            skinAcc = 0
            sk.update(job)
        }
        let old = Growth.old(Float(pet.age()), pet.breed.kind)
        sk.setTone(clean: pet.clean, thin: old, age: pet.age())
        sk.setEyeAge(old, age: pet.age())
        dog.scale = SIMD3<Float>(repeating: g)
        placeCamera()
    }
}

/// 폰에서 내는 강아지 소리 (비전 앱과 같은 녹음: Sounds 폴더). 무음 스위치를 따름
@MainActor
final class PhoneSound {
    static let shared = PhoneSound()
    private var groups: [String: [URL]] = [:]
    private var players: [AVAudioPlayer] = []
    private var loaded = false

    private func load() {
        guard !loaded else { return }
        loaded = true
        var use: Set<String>?
        if let u = Bundle.main.url(forResource: "index", withExtension: "txt", subdirectory: "Sounds"), let t = try? String(contentsOf: u, encoding: .utf8) {
            let n = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !n.isEmpty { use = Set(n) }
        }
        for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds") ?? [] where use?.contains(u.deletingPathExtension().lastPathComponent) ?? true {
            var base = u.deletingPathExtension().lastPathComponent
            while let l = base.last, l.isNumber { base.removeLast() }
            groups[base, default: []].append(u)
        }
        // 고양이 소리 (0.12.0): Sounds/cat 폴더 — 'cat/이름' 으로 (강아지 소리와 이름이 겹치지 않게). 폴더의 소리는 모두 씀
        for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds/cat") ?? [] {
            var base = u.deletingPathExtension().lastPathComponent
            while let l = base.last, l.isNumber { base.removeLast() }
            groups["cat/" + base, default: []].append(u)
        }
    }

    func play(_ base: String, age: Double, gain: Float = 1) {
        load()
        var name = base
        if age < 90, groups[base + "_pup"] != nil { name = base + "_pup" }
        else if age >= 3650, groups[base + "_old"] != nil { name = base + "_old" }
        guard let u = (groups[name] ?? groups[base])?.randomElement(), let p = try? AVAudioPlayer(contentsOf: u) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        p.volume = gain
        p.play()
        players.removeAll { !$0.isPlaying }
        players.append(p)
    }
}
