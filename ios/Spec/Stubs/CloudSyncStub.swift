import Foundation

/// 검사용 빈 자리 (0.13.90): 앱의 Cloud.swift 는 UIKit·클라우드킷을 써서 맥 검사에선 못 씀 — Sim.swift 가 부르는 것만 비워 둠
enum CloudSync {
    static func push(_ f: Family, data: Foundation.Data, force: Bool = false) {}
}
