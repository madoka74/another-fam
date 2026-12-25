// 리눅스 검사용 (0.14.50): 애플 Foundation 에만 있는 둘 — 맥 검사에선 진짜를 씀
import Foundation

/// 아이클라우드 키-값 저장소: 서명 없는 맥 검사에서처럼 이 실행 안에만 남는 저장
final class NSUbiquitousKeyValueStore: @unchecked Sendable {
    static let `default` = NSUbiquitousKeyValueStore()
    private var d: [String: Any] = [:]
    var dictionaryRepresentation: [String: Any] { d }
    func set(_ v: Any?, forKey k: String) { d[k] = v }
    func data(forKey k: String) -> Data? { d[k] as? Data }
    func object(forKey k: String) -> Any? { d[k] }
    func removeObject(forKey k: String) { d[k] = nil }
    @discardableResult func synchronize() -> Bool { true }
}

extension String {
    /// `String(format: "%@ …", 글자, 숫자)` — 리눅스에선 글자(String)를 %@ 에 바로 못 넣음. %@ 만 글자로 바꾸고 숫자는 원래 함수에 맡김
    init(format: String, _ args: Any...) {
        var out = "", i = format.startIndex, k = 0
        while i < format.endIndex {
            guard format[i] == "%" else { out.append(format[i]); i = format.index(after: i); continue }
            var j = format.index(after: i)
            while !"@%dDuUxXoOfFeEgGaAcCsSp".contains(format[j]) { j = format.index(after: j) }
            let spec = String(format[i...j])
            i = format.index(after: j)
            if spec == "%%" { out.append("%"); continue }
            let a = args[k]; k += 1
            if spec.hasSuffix("@") { out.append("\(a)") }
            else if let c = a as? CVarArg { out.append(withVaList([c]) { NSString(format: spec, arguments: $0) as String }) }
            else { fatalError("String(format:) \(spec) 에 못 넣는 값: \(a)") }
        }
        self = out
    }
}
