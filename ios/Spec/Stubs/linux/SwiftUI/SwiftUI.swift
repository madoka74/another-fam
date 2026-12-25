// 리눅스 검사용 SwiftUI 빈 자리 (0.14.50): Sim.swift 끝의 색 점(badge)과 성별 표(PetTag) 모양이 컴파일만 되게. 검사는 화면을 그리지 않음.
// Sim.swift 가 새 화면 기능을 쓰면 여기 한 줄을 더함 — 빠뜨리면 검사가 컴파일부터 멈추므로 조용히 지나가지 않음
@_exported import Foundation

public struct Color: Equatable, Sendable {
    let name: String
    init(name: String) { self.name = name }
    public init(red: Double, green: Double, blue: Double) { name = "\(red),\(green),\(blue)" }
    public static let red = Color(name: "red"), orange = Color(name: "orange"), primary = Color(name: "primary"), secondary = Color(name: "secondary")
}
public struct Font: Sendable {
    public enum Weight: Sendable { case regular, medium, semibold, bold, heavy }
    public static let callout = Font(), caption = Font(), body = Font(), headline = Font()
}
public protocol View { associatedtype Body: View; @ViewBuilder var body: Body { get } }
extension Never: View { public var body: Never { fatalError() } }
@resultBuilder public enum ViewBuilder {
    public static func buildExpression<V: View>(_ v: V) -> V { v }
    public static func buildBlock(_ v: any View...) -> Blank { Blank() }
    public static func buildBlock<V: View>(_ v: V) -> V { v }
}
public struct Blank: View { public init() {}; public var body: Never { fatalError() } }
public struct Text: View { public init<S: StringProtocol>(_ s: S) {}; public var body: Never { fatalError() } }
public struct HStack: View { public init<C: View>(spacing: Double? = nil, @ViewBuilder content: () -> C) {}; public var body: Never { fatalError() } }
public struct Capsule { public init() {} }
public extension View {
    func fontWeight(_ w: Font.Weight?) -> Blank { Blank() }
    func font(_ f: Font?) -> Blank { Blank() }
    func foregroundStyle(_ c: Color) -> Blank { Blank() }
    func accessibilityLabel(_ s: String) -> Blank { Blank() }
    func lineLimit(_ n: Int?) -> Blank { Blank() }
    func minimumScaleFactor(_ f: Double) -> Blank { Blank() }
}
