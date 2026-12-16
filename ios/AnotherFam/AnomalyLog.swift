import Foundation

/// 0.14.11 이상 동작 기록 파일 (Documents/fam-anomaly.txt) — 설정 › 시험 › '이상 동작 기록 보내기' 로 보냄.
/// 맨 위에 이번에 함께한 기록(요약 + 일어난 일 한 줄씩, 시각은 기기 시계), 그 아래 지난 기록들 (모두 120KB 까지).
/// 일이 생기면 2초 안에, 없어도 30초마다 파일을 새로 씀 (요약의 잰 시간이 맞게)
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
            var o = String(old.prefix(120_000))
            if let cut = o.range(of: "\n", options: .backwards), o.count == 120_000 { o = String(o[..<cut.lowerBound]) }
            older = o
        }
        watch = w
        lines = []
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd HH:mm"
        header = "== 어나더 팸 \(v) (\(b)) · \(day.string(from: Date())) 시작 · \(pets.joined(separator: ", ")) =="
        dirty = true
        writeAt = 0
        tick(now: now)
    }

    func add(_ line: String) {
        lines.append(clock.string(from: Date()) + " " + line)
        if lines.count > 800 { lines.removeFirst(lines.count - 800) }
        dirty = true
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
        if !older.isEmpty { t += "\n" + older }
        try? t.write(to: AnomalyLog.url, atomically: true, encoding: .utf8)
    }
}
