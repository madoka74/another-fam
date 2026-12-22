import Foundation
import RealityKit
import QuartzCore

/// 소리: Sounds/*.wav (tools/dog_sounds.py 가 만든 것). 개 몸(머리)에 붙여 그 자리에서 들리게 함.
/// 목소리는 소리 크기 변화(초당 60칸)를 미리 뽑아 두고 그에 맞춰 입을 벌림. 나이에 맞춰 빠르기(높이)를 바꿔 냄
@MainActor
final class SoundBank {
    static let shared = SoundBank()
    private var res: [String: AudioFileResource] = [:]
    private var env: [String: [Float]] = [:]
    private var groups: [String: [String]] = [:]
    private var loaded = false
    /// 설정의 소리 크기 (dB)
    var master: Double = 0
    /// 지금 내고 있는 소리들
    private var live: [AudioPlaybackController] = []

    func preload() {
        guard !loaded else { return }
        loaded = true
        var urls = Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds") ?? []
        // 쓸 소리 목록(index.txt)이 있으면 그것만 — 저장소에 남은 예전 소리 파일은 무시 (GitHub 웹 업로드로는 파일을 지우기 번거로움)
        if let use = SoundBank.manifest() { urls = urls.filter { use.contains($0.deletingPathExtension().lastPathComponent) } }
        for u in urls {
            let name = u.deletingPathExtension().lastPathComponent
            guard let r = try? AudioFileResource.load(contentsOf: u, withName: name,
                                                      configuration: AudioFileResource.Configuration(loadingStrategy: .preload, shouldLoop: false)) else { continue }
            res[name] = r
            env[name] = SoundBank.envelope(u)
            var base = name
            while let l = base.last, l.isNumber { base.removeLast() }
            groups[base, default: []].append(name)
        }
        // 고양이 소리 (0.12.0): Sounds/cat 폴더의 소리는 모두 'cat/이름' 으로 (강아지 소리와 이름이 겹치지 않게).
        // 같은 이름 파일을 올리면 바뀌고, 끝 번호만 다르게 올리면 고를 소리가 늘어남 (meow1, meow2 …)
        for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds/cat") ?? [] {
            let name = "cat/" + u.deletingPathExtension().lastPathComponent
            guard let r = try? AudioFileResource.load(contentsOf: u, withName: name,
                                                      configuration: AudioFileResource.Configuration(loadingStrategy: .preload, shouldLoop: false)) else { continue }
            res[name] = r
            env[name] = SoundBank.envelope(u)
            var base = name
            while let l = base.last, l.isNumber { base.removeLast() }
            groups[base, default: []].append(name)
        }
        // 0.14.36 종 목소리 (tools/breed_voices.py): Sounds/voice/<종 id>/ 의 소리는 '<종 id>/이름' 으로 — Dog.say 가 그 종 소리가 있으면 그것을 냄
        let fm = FileManager.default
        if let root = Bundle.main.url(forResource: "voice", withExtension: nil, subdirectory: "Sounds"),
           let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for d in dirs {
                for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "wav" {
                    let name = d.lastPathComponent + "/" + u.deletingPathExtension().lastPathComponent
                    guard let r = try? AudioFileResource.load(contentsOf: u, withName: name,
                                                              configuration: AudioFileResource.Configuration(loadingStrategy: .preload, shouldLoop: false)) else { continue }
                    res[name] = r
                    env[name] = SoundBank.envelope(u)
                    var base = name
                    while let l = base.last, l.isNumber { base.removeLast() }
                    groups[base, default: []].append(name)
                }
            }
        }
        for k in Array(groups.keys) { groups[k]?.sort() }
    }

    nonisolated static func manifest() -> Set<String>? {
        guard let u = Bundle.main.url(forResource: "index", withExtension: "txt", subdirectory: "Sounds"),
              let t = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        let names = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : Set(names)
    }

    func has(_ base: String) -> Bool { groups[base] != nil || res[base] != nil }

    /// base 이름(끝 숫자 뺀 것)의 여러 소리 중 하나를 골라 냄. 반환: 고른 이름 (입 맞추기에 씀)
    @discardableResult
    func play(_ base: String, on e: Entity, gain: Double = 0, speed: Double = 1) -> String? {
        let list = groups[base] ?? (res[base] != nil ? [base] : [])
        guard let name = list.randomElement(), let r = res[name] else { return nil }
        // 동시에 나는 소리 수 제한 (0.13.5): RealityKit 은 재생 중인 소리(AudioPlaybackController)가 한도를 넘으면 앱을 끝냄
        // ('scene is too complex: AudioPlaybackController limit exceeded' — 고양이 분유 먹일 때 빠는 소리·골골·꾹꾹이가 겹쳐 쌓였던 충돌).
        // 끝난 것은 버리고, 한 몸에서 3개 넘으면 가장 오래된 것을 멈추고, 앱 전체 20개를 넘으면 새 소리를 내지 않음
        live.removeAll { !$0.isPlaying }
        let mine = live.filter { $0.entity === e }
        if mine.count >= 3, let old = mine.first { old.stop(); live.removeAll { $0 === old } }
        guard live.count < 20 else { return nil }
        let c = e.playAudio(r)
        live.append(c)
        c.gain = gain + master
        c.speed = speed
        // 마이크로 들어갈 만한 소리는 알려 둠 (말 알아듣기에서 섞인 말 거르기 — 0.12.7)
        if gain + master > -15 {                                   // 짖음·낑낑 등 큰 목소리만 (작은 숨소리·킁킁은 마이크에 거의 안 들어감)
            let now = CACurrentMediaTime()
            VoiceEar.noted(from: now, to: now + Double(duration(name)) / max(0.3, speed))
        }
        return name
    }

    func envelope(_ name: String) -> [Float] { env[name] ?? [] }
    func duration(_ name: String) -> Float { Float(env[name]?.count ?? 0) / 60 }

    /// WAV(16비트) → 1/60초마다 소리 크기 (0~1)
    private static func envelope(_ url: URL) -> [Float] {
        guard let d = try? Foundation.Data(contentsOf: url), d.count > 44 else { return [] }
        return d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Float] in
            var o = 12
            var rate = 44100, ch = 1
            var dataOff = -1, dataLen = 0
            while o + 8 <= raw.count {
                let id = String(bytes: [raw[o], raw[o + 1], raw[o + 2], raw[o + 3]], encoding: .ascii) ?? ""
                let len = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + 4, as: UInt32.self)))
                if id == "fmt ", o + 16 <= raw.count {
                    ch = Int(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: o + 10, as: UInt16.self)))
                    rate = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + 12, as: UInt32.self)))
                } else if id == "data" {
                    dataOff = o + 8; dataLen = min(len, raw.count - o - 8)
                    break
                }
                o += 8 + len + (len & 1)
            }
            guard dataOff > 0, rate > 0, ch > 0 else { return [] }
            let n = dataLen / (2 * ch)
            let win = max(1, rate / 60)
            var out: [Float] = []
            var peak: Float = 1e-6
            var i = 0
            while i < n {
                var s: Float = 0
                let m = min(win, n - i)
                for k in 0..<m {
                    let v = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: dataOff + (i + k) * 2 * ch, as: Int16.self))) / 32768
                    s += v * v
                }
                let r = (s / Float(m)).squareRoot()
                out.append(r)
                peak = max(peak, r)
                i += win
            }
            return out.map { min(1, $0 / peak) }
        }
    }
}
