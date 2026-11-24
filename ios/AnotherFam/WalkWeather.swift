import Foundation
import CoreLocation
import simd

// MARK: - 가상 산책의 시간·날씨 (0.13.5)
// 시간: 기기의 지금 시각. 날씨: 지금 계신 곳(기기 위치, 대략)의 현재 날씨를 Open-Meteo(무료·키 없음)에서 받음.
// 축과 값은 어나더 스페이스(Worlds.swift)와 같음 — 엠비언트 소리 카탈로그 id 와도 같아 소리를 그대로 씀.

enum WalkWX: String, Sendable {
    case clear, cloudy, wind, drizzle, rain, storm, snow, heavysnow
    var title: String {
        switch self {
        case .clear: return "맑음"
        case .cloudy: return "구름"
        case .wind: return "바람"
        case .drizzle: return "가랑비"
        case .rain: return "비"
        case .storm: return "폭우"
        case .snow: return "눈"
        case .heavysnow: return "함박눈"
        }
    }
    /// 하늘 그림 상태: 맑음·바람 → clear, 구름 → cloudy, 폭우 → storm, 나머지 → overcast
    var sky: String {
        switch self {
        case .clear, .wind: return "clear"
        case .cloudy: return "cloudy"
        case .storm: return "storm"
        default: return "overcast"
        }
    }
    /// 밝기 (weatherDim)
    var dim: Float {
        switch self {
        case .clear: return 1
        case .wind: return 0.97
        case .cloudy: return 0.86
        case .drizzle: return 0.78
        case .rain: return 0.7
        case .storm: return 0.52
        case .snow: return 0.92
        case .heavysnow: return 0.84
        }
    }
    /// 바깥 빛의 잿빛 섞기 (지평선 안개)
    var grey: Float {
        switch self {
        case .cloudy: return 0.3
        case .drizzle, .snow: return 0.6
        case .rain, .heavysnow: return 0.75
        case .storm: return 0.9
        default: return 0
        }
    }
    /// 비·눈 입자: (공기 1m³당 수, 떨어지는 빠르기 m/s, 송이 크기 m — 0 은 비)
    var precip: (n: Float, v: Float, size: Float)? {
        switch self {
        case .drizzle: return (7, 3.2, 0)
        case .rain: return (12, 5, 0)
        case .storm: return (20, 7, 0)
        case .snow: return (12, 0.75, 0.012)
        case .heavysnow: return (18, 0.55, 0.02)
        default: return nil
        }
    }
    /// WMO 날씨 코드 + 바람(km/h) → 날씨
    static func from(code: Int, wind: Double) -> WalkWX {
        switch code {
        case 51...57: return .drizzle
        case 61, 63, 80, 81: return .rain
        case 65, 82, 95...99: return .storm
        case 71, 73, 77, 85: return .snow
        case 75, 86: return .heavysnow
        case 2, 3, 45, 48: return wind > 30 ? .wind : .cloudy
        default: return wind > 30 ? .wind : .clear
        }
    }
}

/// 시간대 (빛 색·하늘)
enum WalkTime: String, Sendable {
    case dawn, morning, afternoon, dusk, night
    static func at(_ h: Double) -> WalkTime {
        switch h {
        case 5..<7: return .dawn
        case 7..<11: return .morning
        case 11..<17: return .afternoon
        case 17..<19.5: return .dusk
        default: return .night
        }
    }
    var title: String { ["dawn": "새벽", "morning": "아침", "afternoon": "오후", "dusk": "해질녘", "night": "밤"][rawValue] ?? "" }
    /// 바깥 빛 색 (timeTint)
    var tint: SIMD3<Float> {
        switch self {
        case .dawn: return SIMD3<Float>(0.58, 0.55, 0.80)
        case .morning: return SIMD3<Float>(1.06, 0.94, 0.78)
        case .afternoon: return SIMD3<Float>(1.02, 1.0, 0.96)
        case .dusk: return SIMD3<Float>(1.06, 0.62, 0.40)
        case .night: return SIMD3<Float>(0.30, 0.37, 0.62)
        }
    }
    /// 지평선 안개 색 (haze)
    var haze: SIMD3<Float> {
        switch self {
        case .dawn: return SIMD3<Float>(0.95, 0.70, 0.66)
        case .morning: return SIMD3<Float>(1.0, 0.92, 0.80)
        case .afternoon: return SIMD3<Float>(0.80, 0.88, 0.98)
        case .dusk: return SIMD3<Float>(1.0, 0.56, 0.32)
        case .night: return SIMD3<Float>(0.16, 0.22, 0.38)
        }
    }
}

/// 지금 계신 곳의 날씨 (15분 동안 기억)
@MainActor
final class WalkWeather: NSObject, CLLocationManagerDelegate {
    static let shared = WalkWeather()
    private let lm = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation?, Never>] = []
    private(set) var last: (wx: WalkWX, at: Date, note: String?)?

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 지금 날씨 (못 알면 맑음 + 이유)
    func now() async -> (WalkWX, String?) {
        if let l = last, Date().timeIntervalSince(l.at) < 900 { return (l.wx, l.note) }
        guard let loc = await location() else {
            let n = "위치를 알 수 없어 날씨는 맑음으로 보여요 (설정 › 개인정보 보호 › 위치 서비스에서 어나더 팸을 허용하면 지금 날씨로)"
            last = (.clear, Date(), n)
            return (.clear, n)
        }
        let lat = loc.coordinate.latitude, lon = loc.coordinate.longitude
        let u = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.3f&longitude=%.3f&current=weather_code,wind_speed_10m", lat, lon))!
        do {
            let (d, _) = try await URLSession.shared.data(from: u)
            struct R: Decodable { struct C: Decodable { let weather_code: Int; let wind_speed_10m: Double }; let current: C }
            let r = try JSONDecoder().decode(R.self, from: d)
            let wx = WalkWX.from(code: r.current.weather_code, wind: r.current.wind_speed_10m)
            last = (wx, Date(), nil)
            return (wx, nil)
        } catch {
            let n = "날씨를 받아오지 못해 맑음으로 보여요 (인터넷 연결 확인)"
            last = (.clear, Date(), n)
            return (.clear, n)
        }
    }

    private func location() async -> CLLocation? {
        switch lm.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: lm.requestWhenInUseAuthorization()
        default: break
        }
        if let l = lm.location, Date().timeIntervalSince(l.timestamp) < 3600 { return l }
        return await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            waiters.append(c)
            lm.requestLocation()
            Task { try? await Task.sleep(for: .seconds(8)); self.finish(nil) }
        }
    }

    private func finish(_ l: CLLocation?) {
        let w = waiters
        waiters.removeAll()
        for c in w { c.resume(returning: l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.finish(l) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let st = manager.authorizationStatus
            if st == .authorizedWhenInUse || st == .authorizedAlways { manager.requestLocation() }
            else if st == .denied || st == .restricted { self.finish(nil) }
        }
    }
}
