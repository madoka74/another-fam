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
    /// WMO 날씨 코드 + 바람(km/h) + 구름 양(%) → 날씨.
    /// 0.13.10: 구름 양을 함께 봄 — 날씨 코드만 보면 기상청 '구름많음'(하늘의 6~8할)이 코드 1(대체로 맑음)로 와서 맑음으로 그렸음
    /// 0.13.72: 밖에 비가 오는데 맑음·구름으로 그렸음 — 날씨 코드는 모델이 한 시간 단위로 정한 값이라 지금 내리는 약한 비를
    /// '흐림(3)'으로 주는 일이 잦음 → 지금 강수량(mm, 지난 15분~1시간)을 함께 봐서, 내리고 있으면 양에 맞춰 가랑비·비·폭우(눈이면 눈)로
    static func from(code: Int, wind: Double, cover: Double?, precip: Double? = nil, snow: Double? = nil) -> WalkWX {
        let base = from(code: code, wind: wind)
        if ([WalkWX.clear, .cloudy, .wind] as [WalkWX]).contains(base), let p = precip, p >= 0.1 {
            if let sn = snow, sn > 0 { return sn >= 1 ? .heavysnow : .snow }
            return p < 0.5 ? .drizzle : (p < 4 ? .rain : .storm)
        }
        if base == .clear, let c = cover, c >= 55 { return .cloudy }
        return base
    }
    static func from(code: Int, wind: Double) -> WalkWX {
        switch code {
        case 51...57: return .drizzle
        case 61, 63, 66, 67, 80, 81: return .rain       // 66·67 어는비 (0.13.72: 빠져 있어 맑음으로 그렸음)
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
    /// 그 날 그 곳의 해 뜨고 지는 시각으로 (있으면): 해 뜨기 1시간 전~뜬 뒤 40분 새벽, 11시까지 아침, 해 지기 1시간 전까지 오후,
    /// 해 진 뒤 40분까지 해질녘, 그 밖은 밤
    static func at(_ h: Double, sun: (rise: Double, set: Double)?) -> WalkTime {
        guard let s = sun, s.rise < s.set else { return at(h) }
        if h >= s.rise - 1 && h < s.rise + 0.67 { return .dawn }
        if h >= s.rise + 0.67 && h < max(s.rise + 1, 11) { return .morning }
        if h < s.set - 1 && h >= s.rise { return .afternoon }
        if h >= s.set - 1 && h < s.set + 0.67 { return .dusk }
        return .night
    }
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

/// 지금 계신 곳의 날씨 (받은 것만 15분 동안 기억 — 못 받은 결과는 기억하지 않고 다음 산책에서 다시 시도)
/// 0.13.6: 0.13.5 는 ① 위치를 '아직 모름(kCLErrorLocationUnknown)'이라는 잠깐의 알림에도 바로 포기했고 ② 그 실패를 15분 동안 기억해,
/// 권한을 허용한 뒤에도 계속 '위치를 알 수 없어'가 떴음. 이제 위치는 계속 받기(startUpdatingLocation)로 15초까지 기다리고,
/// 그래도 없으면 기기 시간대의 대표 도시(서울 등) 날씨를 씀. 해 뜨고 지는 시각도 그 날 그 곳 값으로 받아 시간대(새벽·해질녘…)를 정함
@MainActor
final class WalkWeather: NSObject, CLLocationManagerDelegate {
    static let shared = WalkWeather()
    private let lm = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var updating = false
    private(set) var last: (wx: WalkWX, at: Date)?
    /// 지금 구름 양 (0~100%, 못 받으면 nil) — 하늘에 흐르는 구름 수
    private(set) var cover: Double?
    /// 날씨를 받은 곳 (달 높이 계산)
    private(set) var coord: (lat: Double, lon: Double)?
    /// 오늘 해 뜨는·지는 시각 (그 곳 시각, 시 단위 — 못 받으면 nil)
    private(set) var sun: (rise: Double, set: Double)?

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 지금 날씨 (+ 알려 드릴 말: 위치 대신 시간대 도시를 썼거나 날씨를 못 받았을 때)
    func now() async -> (WalkWX, String?) {
        if let l = last, Date().timeIntervalSince(l.at) < 900 { return (l.wx, nil) }
        var note: String?
        var coord: (Double, Double)
        if let loc = await location() {
            coord = (loc.coordinate.latitude, loc.coordinate.longitude)
        } else if let c = WalkWeather.zoneCity() {
            coord = (c.lat, c.lon)
            note = lm.authorizationStatus == .denied || lm.authorizationStatus == .restricted
                ? "위치 권한이 꺼져 있어 \(c.name) 날씨로 보여요"
                : "지금 위치를 받지 못해 \(c.name) 날씨로 보여요"
        } else {
            return (.clear, "위치를 받지 못해 날씨는 맑음으로 보여요")
        }
        let u = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.3f&longitude=%.3f&current=weather_code,wind_speed_10m,cloud_cover,precipitation,snowfall&daily=sunrise,sunset&timezone=auto&forecast_days=1", coord.0, coord.1))!
        do {
            var rq = URLRequest(url: u)
            rq.timeoutInterval = 10
            let (d, _) = try await URLSession.shared.data(for: rq)
            struct R: Decodable {
                struct C: Decodable { let weather_code: Int; let wind_speed_10m: Double; let cloud_cover: Double?; let precipitation: Double?; let snowfall: Double? }
                struct D: Decodable { let sunrise: [String]; let sunset: [String] }
                let current: C
                let daily: D?
            }
            let r = try JSONDecoder().decode(R.self, from: d)
            let wx = WalkWX.from(code: r.current.weather_code, wind: r.current.wind_speed_10m, cover: r.current.cloud_cover,
                                 precip: r.current.precipitation, snow: r.current.snowfall)
            last = (wx, Date())
            cover = r.current.cloud_cover
            self.coord = (coord.0, coord.1)
            // "2026-11-25T07:21" → 7.35 (그 곳 시각)
            func hh(_ t: String?) -> Double? {
                guard let t, let i = t.firstIndex(of: "T") else { return nil }
                let p = t[t.index(after: i)...].split(separator: ":")
                guard p.count >= 2, let h = Double(p[0]), let m = Double(p[1]) else { return nil }
                return h + m / 60
            }
            if let a = hh(r.daily?.sunrise.first), let b = hh(r.daily?.sunset.first) { sun = (a, b) }
            return (wx, note)
        } catch {
            return (.clear, "날씨를 받아오지 못해 맑음으로 보여요 (인터넷 연결 확인)")
        }
    }

    /// 기기 시간대의 대표 도시 (위치를 못 받을 때)
    static func zoneCity() -> (name: String, lat: Double, lon: Double)? {
        let t: [String: (String, Double, Double)] = [
            "Asia/Seoul": ("서울", 37.566, 126.978), "Asia/Tokyo": ("도쿄", 35.68, 139.69), "Asia/Shanghai": ("상하이", 31.23, 121.47),
            "Asia/Taipei": ("타이베이", 25.03, 121.56), "Asia/Hong_Kong": ("홍콩", 22.32, 114.17), "Asia/Singapore": ("싱가포르", 1.35, 103.82),
            "America/Los_Angeles": ("로스앤젤레스", 34.05, -118.24), "America/New_York": ("뉴욕", 40.71, -74.01), "America/Chicago": ("시카고", 41.88, -87.63),
            "Europe/London": ("런던", 51.51, -0.13), "Europe/Paris": ("파리", 48.86, 2.35), "Europe/Berlin": ("베를린", 52.52, 13.40),
            "Australia/Sydney": ("시드니", -33.87, 151.21),
        ]
        guard let c = t[TimeZone.current.identifier] else { return nil }
        return (c.0, c.1, c.2)
    }

    private func location() async -> CLLocation? {
        switch lm.authorizationStatus {
        case .denied, .restricted: return nil
        default: break
        }
        if let l = lm.location, Date().timeIntervalSince(l.timestamp) < 3600 { return l }
        return await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            waiters.append(c)
            if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }   // 허용되면 아래 권한 바뀜에서 받기 시작
            else { begin() }
            Task { try? await Task.sleep(for: .seconds(15)); self.finish(nil) }
        }
    }

    private func begin() {
        guard !updating else { return }
        updating = true
        lm.startUpdatingLocation()
    }

    private func finish(_ l: CLLocation?) {
        guard !waiters.isEmpty else { return }
        let w = waiters
        waiters.removeAll()
        if updating { lm.stopUpdatingLocation(); updating = false }
        for c in w { c.resume(returning: l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.finish(l) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // '아직 모름'은 잠깐의 알림 — 계속 기다림. 거절만 포기
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in if denied { self.finish(nil) } }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let st = manager.authorizationStatus
            if st == .authorizedWhenInUse { if !self.waiters.isEmpty { self.begin() } }
            else if st == .denied || st == .restricted { self.finish(nil) }
        }
    }
}
