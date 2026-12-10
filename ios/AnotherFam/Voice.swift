import Foundation
import AVFoundation
import Speech

/// 사람 목소리 듣기 (함께하는 동안만). 기기 안 음성 인식으로 짧은 말을 낱말로 잘라 넘김.
/// 강아지는 낱말 자체를 외우는 게 아니라 '이 소리가 들린 뒤 이 재주를 해서 간식을 받았다'를 쌓아 가며 배움 (Dog.hear·Dog.associate)
/// 0.10.0: 마이크·음성 인식 시작과 다시 시작은 모두 따로 도는 일꾼(SpeechWorker)이 맡음 — 0.9 까지는 말이 끝날 때마다·50초마다
/// 화면을 그리는 줄(메인)에서 인식을 새로 시작해, 그때마다 몇 초씩 멈추는 원인이 됐음
@MainActor
final class VoiceEar {
    /// 알아들은 낱말, 그 말을 하는 동안 앱이 소리(팸 목소리 등)를 냈는지
    var onWord: ((String, Bool) -> Void)?
    private(set) var running = false
    private let worker = SpeechWorker()
    private var text = ""                 // 지금 말(한 번 말한 것)의 글자 (부분 결과)
    private var gen = -1                  // 일꾼의 묶음 번호 (바뀌면 새 말)
    private var changedAt: Double = 0
    private var startedAt: Double = 0     // 이번 말의 첫 글자가 나온 때

    /// 앱이 소리를 낸 때 (0.12.7): 스피커 소리(짖음·낑낑 등)가 마이크로 들어가 사람 말과 섞이면 인식기가 엉뚱한 말을 적어
    /// 팸이 그 말을 배웠음 → 그때 들은 말은 '섞인 말'로 표시해, 이미 아는 말·재주 말·이름이 아니면 버림 (PlaySession.heardWord)
    private static var noise: [(from: Double, to: Double)] = []
    static func noted(from a: Double, to b: Double) {
        noise.append((a, b))
        noise.removeAll { b - $0.to > 30 }
    }
    private static func noisy(_ a: Double, _ b: Double) -> Bool { noise.contains { $0.to > a && $0.from < b } }

    /// 사람이 지금 말하는 중 (글자가 나오고 있음) — 팸이 '달라는 짖음'을 이 동안 참음
    var speaking: Bool { !text.isEmpty && CACurrentMediaTime() - changedAt < 1.0 }

    /// 최근 알아들은 낱말 (설정에서 마이크가 듣고 있는지 확인용)
    static var recent: [String] = []

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "af.voice") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "af.voice") }
    }

    /// 허락을 받고 듣기 시작. 실패하면 이유를 돌려줌
    /// 지금 마이크 상태 (설정 '목소리'에 보임) — 0.12.2: 듣고 있는지 아닌지, 아니면 왜 아닌지
    static var status = "꺼짐"
    private var starting = false

    func start() async -> String? {
        guard VoiceEar.enabled else { VoiceEar.status = "꺼짐 (말 알아듣기 끔)"; return nil }
        guard !running, !starting else { return nil }
        starting = true
        defer { starting = false }
        VoiceEar.status = "켜는 중…"
        let sp = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard sp == .authorized else { VoiceEar.status = "음성 인식 허락 안 됨 (기기 설정 › 개인정보 보호 › 음성 인식)"; return "음성 인식을 허락하면 말로 부를 수 있어요." }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard mic else { VoiceEar.status = "마이크 허락 안 됨 (기기 설정 › 개인정보 보호 › 마이크)"; return "마이크를 허락하면 말로 부를 수 있어요." }
        let r = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR")) ?? SFSpeechRecognizer()
        guard let r, r.isAvailable else { VoiceEar.status = "이 기기에서 음성 인식을 쓸 수 없음"; return "이 기기에서 음성 인식을 쓸 수 없어요." }
        worker.onText = VoiceEar.handler(self)
        let w = worker
        let err = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in w.start(r) { c.resume(returning: $0) } }
        if let err { VoiceEar.status = "마이크를 켜지 못함 — " + err; return "마이크를 켜지 못했어요. 잠시 뒤 다시 켜 볼게요." }
        running = true
        VoiceEar.status = "듣는 중"
        return nil
    }

    func stop() {
        running = false
        worker.stop()
        VoiceEar.status = "꺼짐"
    }

    /// 일꾼이 마이크가 멈춘 것을 알아채고 다시 켰는지 (설정 표시용)
    func refreshStatus() {
        guard running else { return }
        VoiceEar.status = worker.live ? "듣는 중" : "마이크 다시 켜는 중…"
    }

    /// 일꾼 쪽(다른 스레드)에서 부르는 함수 — 메인 격리 밖에서 만든 클로저로만 닿음
    nonisolated private static func handler(_ me: VoiceEar) -> @Sendable (Int, String, Bool) -> Void {
        { [weak me] g, s, fin in Task { @MainActor in me?.got(g, s, final: fin) } }
    }

    private func got(_ g: Int, _ s: String, final: Bool) {
        if g != gen {
            // 새 묶음: 지난 말이 남아 있으면 마저 넘김
            if !text.isEmpty { emit(text) }
            gen = g; text = ""
        }
        if !s.isEmpty && s != text {
            if text.isEmpty { startedAt = CACurrentMediaTime() }
            text = s; changedAt = CACurrentMediaTime()
        }
        if final, !text.isEmpty { emit(text); text = "" }
    }

    /// 매 화면: 글자가 0.9초 넘게 그대로면 '한 번 말한 것'이 끝난 것 → 통째로 낱말로 넘기고 듣기를 새로 시작.
    /// 0.10.4 까지: 4분 동안 한 인식 묶음에 말을 계속 이어 붙이고 '몇 번째 낱말까지 넘겼는지'만 셌음 →
    /// ① 말하는 도중의 부분 결과('엎')를 낱말로 넘겨 버리고 ② 같은 말을 되풀이하거나 인식기가 앞의 글자를 고쳐 쓰면
    /// 낱말 수가 늘지 않아 그 뒤의 말을 하나도 넘기지 못했음 ('엎'·'자' 한 번 뒤로 아무것도 안 나온 까닭)
    /// 0.10.10: 0.9초는 인식기가 '앉자'를 '안'까지만 적고 잠시 멈춘 사이에 끝난 것으로 쳐 '안'만 넘기고, 이어진 '자'는
    /// 새 묶음에서 따로 넘겨 한 글자 말을 자주 배웠음 → 1.3초, 글자가 한 자뿐이면 2초까지 기다림
    func tick(now: Double) {
        guard running, !text.isEmpty, now - changedAt > (text.count <= 1 ? 2.0 : 1.3) else { return }
        emit(text)
        text = ""
        worker.restart()
    }

    /// 알아듣기 쉽게 인식기에 미리 알려 줄 말 (재주 말·이름·배운 말)
    func hint(_ words: [String]) { worker.setHints(words) }

    /// 팸 이름들 (소문자·띄어쓰기 없앰) — 한 번 말한 것을 낱말로 나눌 때 이름은 따로 떼어 냄 (0.11.0 여러 팸)
    var names: [String] = []
    /// 바로잡을 때 쓸 아는 말 (재주 말 먼저, 그다음 잘 배운 말) — 0.13.1
    var vocab: [String] = []

    private func emit(_ t: String) {
        // 말소리는 첫 글자가 나오기 0.6초쯤 전부터 — 그 사이·말하는 동안 앱 소리가 났으면 섞인 말
        let mixed = VoiceEar.noisy(startedAt - 0.6, changedAt + 0.1)
        for w in VoiceEar.utterance(t, names: names, vocab: vocab) {
            onWord?(w, mixed)
            VoiceEar.recent.insert(mixed ? w + "(소리 섞임)" : w, at: 0)
            if VoiceEar.recent.count > 8 { VoiceEar.recent.removeLast() }
        }
    }

    /// 한 글자로도 쓰는 재주 말 (그 밖의 한 글자는 말 조각으로 보고 넘기지 않음)
    static let single: Set<String> = ["손", "빵", "코", "서", "앉", "와"]

    /// 한 번 말한 것 → 넘길 낱말들 (0.10.10):
    /// ① 두 글자 이상 낱말은 그대로 (지금까지 배운 말 그대로 알아들음)
    /// ② 한 글자 조각('안'·'자')은 버리고, 여러 낱말이 짧으면(이름 빼고 6자 이하) 붙인 말('안 자' → '안자')도 넘김
    /// ③ 같은 말 되풀이('엎드려 엎드려')는 한 번으로
    /// ④ (0.12.1) 이름: 인식기가 이름과 말을 붙여 적어도('깨몽앉아'·'깨몽아앉아') 이름과 말을 나눔 — 0.12.0 까지는 덩어리째
    ///    이름으로만 넘겨 '앉아'가 사라졌음. 비슷하게 들린 이름('개몽'·'께몽')도 그 이름으로. 이름은 names 에 있는 모양 그대로 넘김
    static func utterance(_ t: String, names: [String], vocab: [String] = []) -> [String] {
        var ws = words(t)
        var out: [String] = []
        let ns = names.filter { $0.count >= 2 }.sorted { $0.count > $1.count }
        var rest: [String] = []
        for w in ws {
            var hit = false
            for name in ns {
                guard let r = nameSplit(w, name) else { continue }
                if !out.contains(name) { out.append(name) }
                if !r.isEmpty { rest.append(r) }
                hit = true
                break
            }
            if !hit { rest.append(w) }
        }
        // 0.13.1: 짧게 한 말(이름·칭찬 빼고 8자 이하)은 '한 말'로 하나만 넘김 — 띄어 적혀도('낮은 포복') 나누지 않음.
        // 0.13.0 까지는 낱말마다('낮은'·'포복')와 붙인 말('낮은포복')을 모두 넘겨 셋 다 배웠고, 그중 먼저 들린 '낮은'으로 주로 알아들었음
        let core = rest.filter { !Dog.praise.contains($0) }
        let joined = unrepeat(core.joined())
        if !core.isEmpty && joined.count <= 8 && (joined.count >= 2 || single.contains(joined)) {
            let w = snap(joined, vocab)
            if !out.contains(w) { out.append(w) }
        } else {
            for w in rest where w.count >= 2 || single.contains(w) {
                let u = snap(unrepeat(w), vocab)
                if !out.contains(u) { out.append(u) }
            }
        }
        return out
    }

    /// 아는 말(재주 말 먼저, 그다음 배운 말) 중 소리가 거의 같은 말로 바꿈 (0.13.1): 인식기가 흔한 낱말로 적은 것('기어' → '기억',
    /// '엎드려' → '업드려')을 바로잡음. 두 글자 이상, 글자 수가 같고 자모가 한 개(네 글자 이상은 두 개)만 다를 때만
    /// 0.13.46: 이름을 소리로 견줌 — 받아쓰기가 '도카'를 'toca'·'토끼'로, '깨몽'을 '계몽'으로 적어 이름 부른 걸 몰랐음.
    /// 한글·로마자를 같은 소리 열쇠(ㄱㄲㅋ/k·c·g→k, ㄷㄸㅌ/d·t→t, ㅐㅔㅒㅖ→e …, 받침 뺌)로 바꿔 같거나 한 소리만 다르면 그 이름
    static func soundKey(_ w: String) -> String {
        let ini = ["k","k","n","t","t","r","m","p","p","s","s","","c","c","c","k","t","p","h"]
        let med = ["a","e","a","e","o","e","o","e","o","a","e","e","o","u","o","e","u","u","u","u","i"]
        var out = ""
        let lat = Array(w.lowercased())
        var i = 0
        while i < lat.count {
            let ch = lat[i]
            if let v = ch.unicodeScalars.first?.value, v >= 0xAC00 && v <= 0xD7A3 {
                let x = Int(v - 0xAC00); out += ini[x / 588] + med[(x % 588) / 28]
            } else if ch.isLetter && ch.isASCII {
                let n2 = i + 1 < lat.count ? lat[i + 1] : " "
                switch ch {
                case "c": if n2 == "h" { out += "c"; i += 1 } else { out += "k" }
                case "k", "g", "q": out += "k"
                case "d", "t": out += "t"
                case "b", "p", "f", "v": out += "p"
                case "j", "z": out += "c"
                case "l", "r": out += "r"
                case "y", "w": break
                default: out += String(ch)
                }
            }
            i += 1
        }
        return out
    }
    static func callsName(_ w: String, _ name: String) -> Bool {
        let a = Array(soundKey(w)), b = Array(soundKey(name))
        guard b.count >= 3, a.count >= b.count - 1 else { return false }
        if String(a).contains(String(b)) { return true }
        // 같은 길이 조각에서 한 소리만 다름 (첫소리는 같아야)
        for st in 0...max(0, a.count - b.count) where a.count >= b.count {
            let seg = a[st..<st + b.count]
            if seg.first == b.first && zip(seg, b).filter({ $0 != $1 }).count <= 1 { return true }
        }
        return a.count == b.count - 1 && a.first == b.first && a.count >= 3 && b.dropLast().elementsEqual(a)
    }

    static func snap(_ w: String, _ vocab: [String]) -> String {
        guard w.count >= 2, !vocab.contains(w) else { return w }
        let a = jamo(w)
        var best: (String, Int)?
        for v in vocab where v.count == w.count && v.count >= 2 {
            let d = edit(a, jamo(v))
            let lim = w.count >= 4 ? 2 : 1
            if d <= lim && (best == nil || d < best!.1) { best = (v, d) }
        }
        return best?.0 ?? w
    }

    /// 한글을 자모(초성·중성·종성)로 — 받침 없음도 한 칸
    static func jamo(_ s: String) -> [Int] {
        var out: [Int] = []
        for u in s.unicodeScalars {
            let v = Int(u.value)
            if v >= 0xAC00 && v <= 0xD7A3 { let i = v - 0xAC00; out += [i / 588, 100 + (i % 588) / 28, 200 + i % 28] }
            else { out.append(1000 + v) }
        }
        return out
    }

    static func edit(_ a: [Int], _ b: [Int]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    /// 낱말이 이름으로 시작하면 이름 뒤에 붙은 말(부르는 '아'·'야'·'이'는 뺌)을, 아니면 nil.
    /// 이름 앞에 붙은 조각('우리깨몽')도 이름으로 봄
    static func nameSplit(_ w: String, _ name: String) -> String? {
        let a = Array(sound(w)), n = Array(sound(name))
        guard a.count >= n.count, n.count >= 2 else { return nil }
        for st in 0...(a.count - n.count) where Array(a[st..<(st + n.count)]) == n {
            var r = String(Array(w)[(st + n.count)...])
            if r == "아" || r == "야" || r == "이" || r == "이야" || r == "이가" { r = "" }
            else if (r.hasPrefix("아") || r.hasPrefix("야")) && r.count >= 3 { r.removeFirst() }
            return r
        }
        return nil
    }

    /// 소리가 같거나 비슷한 한글을 하나로 (이름 맞추기용): 된소리 → 예사소리(ㄲ→ㄱ…), ㅐ/ㅔ, ㅒ/ㅖ, ㅙ/ㅚ/ㅞ 를 하나로
    static func sound(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            let v = Int(u.value)
            guard v >= 0xAC00 && v <= 0xD7A3 else { out.unicodeScalars.append(u); continue }
            let i = v - 0xAC00
            var cho = i / 588, jung = (i % 588) / 28
            let jong = i % 28
            switch cho { case 1: cho = 0; case 4: cho = 3; case 8: cho = 7; case 10: cho = 9; case 13: cho = 12; default: break }
            switch jung { case 1: jung = 5; case 3: jung = 7; case 10, 11: jung = 15; default: break }
            if let c = Unicode.Scalar(0xAC00 + cho * 588 + jung * 28 + jong) { out.unicodeScalars.append(c) }
        }
        return out
    }

    /// 같은 말을 붙여 되풀이한 것 → 한 번 ('엎드려엎드려' → '엎드려')
    static func unrepeat(_ w: String) -> String {
        let c = Array(w)
        guard c.count >= 2 else { return w }
        for u in 1...(c.count / 2) where c.count % u == 0 {
            let unit = c[0..<u]
            if stride(from: 0, to: c.count, by: u).allSatisfy({ c[$0..<($0 + u)] == unit }) { return String(unit) }
        }
        return w
    }

    /// 낱말로 자르고 다듬음: 소문자, 문장부호·띄어쓰기 없앰
    /// 같은 말을 붙여 되풀이한 덩어리('엎드려엎드려엎드려')는 한 낱말로 나눔 (0.10.4 까지는 10자 넘는 덩어리를 버렸음)
    static func words(_ s: String) -> [String] {
        var out: [String] = []
        for t in s.lowercased().components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)) where !t.isEmpty {
            if t.count <= 10 { out.append(t); continue }
            let c = Array(t)
            for u in 1...6 where c.count % u == 0 {
                let unit = c[0..<u]
                if stride(from: 0, to: c.count, by: u).allSatisfy({ c[$0..<($0 + u)] == unit }) { out.append(String(unit)); break }
            }
        }
        return out
    }
}

/// 마이크 + 음성 인식 일꾼: 자기 줄(q)에서만 돎. 결과 글자는 onText 로 (묶음 번호, 글자, 끝남)
/// 0.12.2: 마이크(오디오 엔진)가 중간에 멈춰도 다시 켬 — 오디오 구성이 바뀌거나(소리를 내는 쪽이 오디오를 다시 잡을 때) 끊김(인터럽션)이
/// 오면 AVAudioEngine 은 스스로 멈추고 다시 켜지지 않음. 0.12.1 까지는 그 뒤로 마이크가 꺼진 채(주황 불 없음) 아무 말도 못 들었음.
/// 또 한 번 멈춘(stop) 일꾼은 다시 시작해도 '멈춤' 표시가 남아 듣기를 시작하지 않았음
final class SpeechWorker: @unchecked Sendable {
    var onText: (@Sendable (Int, String, Bool) -> Void)?
    private let q = DispatchQueue(label: "af.speech", qos: .utility)
    private let lock = NSLock()
    private var engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: DispatchSourceTimer?
    private var gen = 0
    private var stopped = false
    private var tapOn = false
    private var hints: [String] = []
    private var lastBegin = Date()
    private var engineAt = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var _live = false
    /// 마이크가 지금 켜져 소리를 받고 있는지
    var live: Bool { lock.lock(); defer { lock.unlock() }; return _live }
    private func setLive(_ v: Bool) { lock.lock(); _live = v; lock.unlock() }

    /// 지금 말이 끝났으니 다음 말은 새 묶음으로 (q 에서)
    func restart() { q.async { self.begin() } }
    func setHints(_ h: [String]) { q.async { self.hints = h } }

    func start(_ r: SFSpeechRecognizer, done: @escaping @Sendable (String?) -> Void) {
        q.async {
            self.stopped = false
            self.recognizer = r
            let rq = OperationQueue()
            rq.maxConcurrentOperationCount = 1
            rq.qualityOfService = .utility
            r.queue = rq                                   // 인식 결과도 메인이 아닌 곳에서 받음
            if let err = self.startEngine() { done(err); return }
            self.watch()
            self.begin()
            // 3초마다: 마이크가 멈췄으면 다시 켬. 듣기 묶음은 4분마다 새로 (기기 안 인식은 1분 제한이 없음)
            self.timer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: self.q)
            t.schedule(deadline: .now() + 3, repeating: 3)
            t.setEventHandler { [weak self] in
                guard let self, !self.stopped else { return }
                if !self.engine.isRunning { self.setLive(false); if self.startEngine() == nil { self.begin() } }
                else if Date().timeIntervalSince(self.lastBegin) > 240 { self.begin() }
            }
            t.resume()
            self.timer = t
            done(nil)
        }
    }

    /// 오디오 세션 + 엔진 + 마이크 탭 켜기 (q 에서). 실패하면 이유
    private func startEngine() -> String? {
        if engine.isRunning { engine.stop() }
        if tapOn { engine.inputNode.removeTap(onBus: 0); tapOn = false }
        // 0.13.86: 미러링(화면 공유)을 켜고 끄면 오디오 경로가 바뀌어 마이크 하드웨어 형식(샘플레이트)이 달라짐. 쓰던 엔진의 입력 노드는
        // 옛 형식을 그대로 들고 있어 installTap 이 '형식이 맞지 않음' 예외(NSException)를 던져 앱이 죽었음 (충돌 기록 2건: af.speech 줄 installTap).
        // → 다시 켤 때마다 엔진을 새로 만들어 지금 하드웨어 형식을 읽고, 입력 형식과 출력 형식이 다르면(경로가 바뀌는 중) 이번엔 건너뛰고 3초 뒤 다시
        engine = AVAudioEngine()
        do {
            let ses = AVAudioSession.sharedInstance()
            try ses.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers])
            try ses.setActive(true)
            let input = engine.inputNode
            let hw = input.inputFormat(forBus: 0)
            let fmt = input.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0, fmt.channelCount > 0, hw.sampleRate > 0, hw.channelCount > 0 else { setLive(false); return "마이크 입력이 아직 없음" }
            guard hw.sampleRate == fmt.sampleRate, hw.sampleRate == ses.sampleRate || ses.sampleRate <= 0 else { setLive(false); return "마이크 형식이 바뀌는 중" }
            input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in self?.feed(buf) }
            tapOn = true
            engine.prepare()
            try engine.start()
            engineAt = Date()
            setLive(true)
            return nil
        } catch {
            setLive(false)
            return error.localizedDescription
        }
    }

    /// 마이크를 멈추게 하는 일(오디오 구성 바뀜·끊김·미디어 서비스 재시작)을 들으면 곧 다시 켬
    private func watch() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        let again: @Sendable (Notification) -> Void = { [weak self] n in
            // 엔진을 새로 만들므로 특정 엔진이 아니라 모든 구성 바뀜 소식을 받고, 지금 쓰는 엔진 것(또는 엔진과 상관없는 소식)만 처리
            let oid = (n.object as AnyObject?).map { ObjectIdentifier($0) }
            let isCfg = n.name == .AVAudioEngineConfigurationChange
            self?.q.asyncAfter(deadline: .now() + 0.5) {
                guard let self else { return }
                if isCfg, let oid, oid != ObjectIdentifier(self.engine) { return }
                // 다시 켜면서 생기는 구성 바뀜 소식에 또 다시 켜는 되풀이를 막음 (2초 안엔 한 번만)
                guard !self.stopped, Date().timeIntervalSince(self.engineAt) > 2 || !self.engine.isRunning else { return }
                self.setLive(false)
                if self.startEngine() == nil { self.begin() }
            }
        }
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil, using: again))
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil, using: again))
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] n in
            let t = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            if t == .ended { again(n) } else { self?.setLive(false) }
        })
    }

    func stop() {
        q.async {
            self.stopped = true
            self.setLive(false)
            self.timer?.cancel()
            self.timer = nil
            for o in self.observers { NotificationCenter.default.removeObserver(o) }
            self.observers.removeAll()
            self.task?.cancel()
            self.task = nil
            self.lock.lock(); self.request?.endAudio(); self.request = nil; self.lock.unlock()
            if self.engine.isRunning { self.engine.stop() }
            if self.tapOn { self.engine.inputNode.removeTap(onBus: 0); self.tapOn = false }
        }
    }

    private func feed(_ b: AVAudioPCMBuffer) {
        lock.lock()
        let r = request
        lock.unlock()
        r?.append(b)
    }

    /// 새 듣기 묶음 (q 에서만)
    private func begin() {
        guard !stopped, let r = recognizer else { return }
        gen += 1
        let g = gen
        lastBegin = Date()
        task?.cancel()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.taskHint = .search                                    // 짧은 낱말 위주
        req.contextualStrings = hints                             // 재주 말·이름을 먼저 떠올리게 ('엎드려'를 '엎'으로 끊지 않게)
        req.addsPunctuation = false
        lock.lock(); request?.endAudio(); request = req; lock.unlock()
        task = r.recognitionTask(with: req) { [weak self] res, err in
            guard let self else { return }
            let s = res?.bestTranscription.formattedString ?? ""
            let fin = (res?.isFinal ?? false) || err != nil
            self.q.async {
                guard g == self.gen, !self.stopped else { return }          // 지난 묶음(취소된 것)의 소식은 버림
                self.onText?(g, s, fin)
                if fin { self.q.asyncAfter(deadline: .now() + (err != nil ? 1.0 : 0.05)) { if g == self.gen { self.begin() } } }
            }
        }
    }
}
