// 리눅스 검사용 simd (0.14.50): 애플의 simd 모듈이 리눅스엔 없어, 검사하는 코드가 쓰는 셈만 같은 이름·같은 뜻으로 둠.
// 맥 검사와 앱은 이 파일을 쓰지 않음 (Package.swift 의 #if os(Linux)). SIMD2·SIMD3·SIMD4 자체는 스위프트에 들어 있음
import Foundation

public func simd_dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * b).sum() }
public func simd_length<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_dot(v, v).squareRoot() }
public func simd_distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { simd_length(a - b) }
public func simd_normalize<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint { v / simd_length(v) }
public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: FloatingPoint { pointwiseMin(a, b) }
public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: FloatingPoint { pointwiseMax(a, b) }
public func simd_abs<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint { v.replacing(with: -v, where: v .< 0) }
public func simd_cross<S: FloatingPoint>(_ a: SIMD3<S>, _ b: SIMD3<S>) -> SIMD3<S> {
    let x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x
    return SIMD3<S>(x, y, z)
}

public struct simd_quatf: Equatable, Sendable {
    public var vector: SIMD4<Float>
    public init() { vector = .zero }
    public init(vector: SIMD4<Float>) { self.vector = vector }
    public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = SIMD4(ix, iy, iz, r) }
    public init(real: Float, imag: SIMD3<Float>) { vector = SIMD4(imag.x, imag.y, imag.z, real) }
    public init(angle: Float, axis: SIMD3<Float>) { self.init(real: cos(angle / 2), imag: axis * sin(angle / 2)) }
    public var real: Float { get { vector.w } set { vector.w = newValue } }
    public var imag: SIMD3<Float> { SIMD3(vector.x, vector.y, vector.z) }
    public var length: Float { simd_length(vector) }
    public var angle: Float { 2 * atan2(simd_length(imag), real) }
    public var axis: SIMD3<Float> { simd_normalize(imag) }
    public var conjugate: simd_quatf { simd_quatf(real: real, imag: -imag) }
    public var inverse: simd_quatf { simd_quatf(vector: conjugate.vector / simd_dot(vector, vector)) }
    public var normalized: simd_quatf { simd_normalize(self) }
    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let t: SIMD3<Float> = simd_cross(imag, v) * 2
        return v + t * real + simd_cross(imag, t)
    }
    public static func * (p: simd_quatf, q: simd_quatf) -> simd_quatf {
        let im: SIMD3<Float> = q.imag * p.real + p.imag * q.real + simd_cross(p.imag, q.imag)
        return simd_quatf(real: p.real * q.real - simd_dot(p.imag, q.imag), imag: im)
    }
}
public func simd_normalize(_ q: simd_quatf) -> simd_quatf { simd_quatf(vector: simd_normalize(q.vector)) }
/// 가까운 쪽으로 도는 구면 보간 (애플 simd_slerp 과 같게)
public func simd_slerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    var q = b.vector, d = simd_dot(a.vector, b.vector)
    if d < 0 { q = -q; d = -d }
    let th = acos(min(1, d))
    guard th > 1e-4 else { return simd_quatf(vector: simd_normalize(a.vector * (1 - t) + q * t)) }
    return simd_quatf(vector: a.vector * (sin((1 - t) * th) / sin(th)) + q * (sin(t * th) / sin(th)))
}
