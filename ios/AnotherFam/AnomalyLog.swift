import Foundation

/// 0.14.11 이상 동작 기록 파일 (Documents/fam-anomaly.txt) — 설정 › 시험 › '이상 동작 기록 보내기' 로 보냄.
/// 맨 위에 이번에 함께한 기록(요약 + 일어난 일 한 줄씩, 시각은 기기 시계), 그 아래 지난 기록들 (모두 120KB 까지).
/// 일이 생기면 2초 안에, 없어도 30초마다 파일을 새로 씀 (요약의 잰 시간이 맞게)
/// 0.14.25: 일어난 일 줄 아래에 '이상 장면'(SceneRecorder — 이상 순간 앞 4초·뒤 3초, 다시 돌릴 자리 한 줄)을 이번에 8개까지(모두 70KB 까지) 덧붙임.
/// 지난 기록은 100KB 까지 (장면이 들어가 이번 기록이 길어진 만큼 줄임 — 파일이 모두 200KB 남짓을 넘지 않게)
@MainActor
final class AnomalyLog {
    static let shared = AnomalyLog()
    nonisolated static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("fam-anomaly.txt")
    }
    nonisolated static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    private var older = ""
    private var header = ""
    private var lines: [String] = []
    private var scenes: [[String]] = []
    private weak var watch: AnomalyWatch?
    private var dirty = false
    private var writeAt: Double = 0
    private var fullAt: Double = 0
    private let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// 함께하기 시작 (팸들을 놓은 뒤)
    func begin(_ w: AnomalyWatch, pets: [String], now: Double) {
        if let old = try? String(contentsOf: AnomalyLog.url, encoding: .utf8) {
            var o = String(old.prefix(100_000))
            if let cut = o.range(of: "\n", options: .backwards), o.count == 100_000 { o = String(o[..<cut.lowerBound]) }
            // 0.14.73: 폰 알림 칸은 늘 가장 새것 하나만 (지난 기록에 겹쳐 쌓여 다른 기록을 밀어내지 않게)
            var skip = false
            older = o.split(separator: "\n", omittingEmptySubsequences: false).filter { l in
                if l.hasPrefix("-- 폰 알림") { skip = true } else if l.isEmpty || l.hasPrefix("-- ") || l.hasPrefix("== ") { skip = false }
                return !skip
            }.joined(separator: "\n")
        }
        watch = w
        lines = []
        scenes = []
        notes = [:]
        for (sec, l) in early { note(sec, l) }
        early = []
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd HH:mm"
        header = "== 어나더 팸 \(v) (\(b)) · \(day.string(from: Date())) 시작 · \(pets.joined(separator: ", ")) =="
        dirty = true
        writeAt = 0
        tick(now: now)
    }

    // 0.14.27 칸별 기록 (이상 동작과 따로): 돌봄·배변 / 들은 말·재주 / 물건 자리. 칸마다 200줄까지
    static let care = "돌봄·배변 (젖병·볼일 한 번마다, 안 켠 동안 포함)"
    static let voice = "들은 말·재주 (말 한 번마다 누가 어떻게 했는지)"
    static let place = "물건 자리 (켤 때 고정점 · 옮긴 물건)"
    /// 0.14.102 화면 속도 (형선님 1/2 '속도가 좀 느려진것같아'): 1분마다 한 줄, 화면에는 아무것도 안 띄움
    static let speed = "화면 속도 (눈높이마다 1분씩 · 화면 사이 시간 · 메인에서 쓴 시간 · 털)"
    private static let order = [speed, care, voice, place]
    private var notes: [String: [String]] = [:]
    private var early: [(String, String)] = []
    /// 기록을 시작하기 전(함께하기 준비 중)에 생긴 줄 — begin 에서 넣음
    func pending(_ ls: [String], section: String) { for l in ls { early.append((section, l)) } }
    func note(_ section: String, _ line: String) {
        var a = notes[section] ?? []
        a.append(clock.string(from: Date()) + " " + line)
        if a.count > 200 { a.removeFirst(a.count - 200) }
        notes[section] = a
        dirty = true
    }

    private struct Pace { var gaps: [Float] = [], time: Float = 0, work: Double = 0, eye: Float = 0, near: Float = 0, move: Double = 0, moves = 0, skin: Double = 0, skins = 0, late = 0 }
    private var paces: [Bool: Pace] = [:]          // 낮은 눈높이(앉음·누움)와 선 눈높이를 따로 모음 (형선님 1/2 '서서보면 조금 덜한데 앉아서 보면 팸들이 흐릿하게')
    /// 화면 하나: gap 앞 화면부터 걸린 초 · work 이 앱이 그 화면에서 메인에 쓴 초 · near 가장 가까운 팸까지 m · eye 바닥에서 눈까지 m
    func frame(gap: Float, work: Double, pets: Int, near: Float, eye: Float) {
        guard watch != nil, gap > 0, gap < 1 else { FurTime.clear(); return }
        let low = eye < 1.35
        var p = paces.removeValue(forKey: low) ?? Pace()        // 꺼내서 고쳐야 모은 목록을 화면마다 베끼지 않음
        p.gaps.append(gap); p.time += gap; p.work += work; p.eye += eye; p.near += near
        p.move += FurTime.move; p.moves += FurTime.moves; p.skin += FurTime.skin; p.skins += FurTime.skins; p.late += FurTime.late
        FurTime.clear()
        guard p.time >= 60 else { paces[low] = p; return }
        p.gaps.sort()
        let n = p.gaps.count, f = Float(n)
        func ms(_ s: Double) -> String { String(format: "%.1f", s * 1000) }
        let heat = ["식음", "따뜻함", "뜨거움", "아주 뜨거움"][min(3, max(0, ProcessInfo.processInfo.thermalState.rawValue))]
        note(AnomalyLog.speed, "\(low ? "낮은" : "선") 눈높이 \(String(format: "%.1f", p.eye / f))m · 팸 \(pets) · 가장 가까운 팸 \(String(format: "%.1f", p.near / f))m · 초당 \(Int((f / p.time).rounded()))장"
             + " · 사이 보통 \(ms(Double(p.gaps[n / 2]))) 느린 5% \(ms(Double(p.gaps[n * 95 / 100]))) 가장 긴 \(ms(Double(p.gaps[n - 1])))ms · 33ms 넘음 \(p.gaps.filter { $0 > 0.033 }.count)번"
             + " · 메인 \(ms(p.work / Double(n)))ms · 한 팸 털 셈 \(ms(p.skin / Double(max(1, p.skins))))ms 옮기기 \(ms(p.move / Double(max(1, p.moves))))ms · 털이 몸보다 늦음 \(p.late)번 · 기기 \(heat)")
    }

    func add(_ line: String) {
        lines.append(clock.string(from: Date()) + " " + line)
        if lines.count > 800 { lines.removeFirst(lines.count - 800) }
        dirty = true
    }

    /// 0.14.25 이상 장면 하나 (줄 묶음). 8개·70KB 를 넘으면 오래된 것부터 뺌
    func addScene(_ l: [String]) {
        guard let head = l.first else { return }
        scenes.append([clock.string(from: Date()) + " " + head] + Array(l.dropFirst()))      // 시각 = 장면이 끝난 때 (이상이 잡힌 지 3초 뒤)
        while scenes.count > 8 { scenes.removeFirst() }
        while scenes.count > 1 && sceneBytes() > 70_000 { scenes.removeFirst() }
        dirty = true
    }

    private func sceneBytes() -> Int {
        var n = 0
        for sc in scenes { for l in sc { n += l.utf8.count + 1 } }
        return n
    }

    func tick(now: Double) {
        guard watch != nil else { return }
        if (dirty && now > writeAt) || now > fullAt {
            write()
            writeAt = now + 2
            fullAt = now + 30
        }
    }

    /// 끝낼 때 (함께하기를 닫음)
    func finish() {
        guard watch != nil else { return }
        write()
        watch = nil
    }

    private func write() {
        dirty = false
        var t = header + "\n"
        if let w = watch { t += w.summary().joined(separator: "\n") + "\n" }
        t += lines.isEmpty ? "(일어난 일 없음)\n" : lines.joined(separator: "\n") + "\n"
        for sec in AnomalyLog.order { if let a = notes[sec], !a.isEmpty { t += "-- " + sec + " --\n" + a.joined(separator: "\n") + "\n" } }
        let phone = AlertLog.fromPhone()                     // 0.14.73 폰이 받은 소식과 울린 알림 (폰이 아이클라우드에 올려 둔 것)
        if !phone.isEmpty { t += "-- 폰 알림 (받은 소식 · 울린 알림과 근거) --\n" + phone.joined(separator: "\n") + "\n" }
        if !scenes.isEmpty {
            t += "-- 이상 장면 (앞 4초 · 뒤 3초, 자리 cm · 몸 기준 높이 cm) --\n"
            for sc in scenes { t += sc.joined(separator: "\n") + "\n" }
        }
        if !older.isEmpty { t += "\n" + older }
        try? t.write(to: AnomalyLog.url, atomically: true, encoding: .utf8)
    }
}
