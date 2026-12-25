// swift-tools-version:5.9
// 어나더 팸 자동 검사 (0.13.90): 물건·팸 정의서(FamCore)와 저장·상점 규칙(Sim.swift — CI 가 복사해 넣음)을
// 모든 물건 × 모든 몸 크기로 검사함. 실패하면 TestFlight 빌드를 하지 않음 (.github/workflows/ios.yml 의 spec 일)
import PackageDescription

// 0.14.50: 리눅스에서도 같은 검사를 돌림 (맥을 기다리지 않게). 애플에만 있는 simd·SwiftUI 는 검사용 빈 자리(Stubs/linux)로 — 맥에선 진짜를 씀
#if os(Linux)
let apple: [Target] = [
    .target(name: "simd", path: "Stubs/linux/simd"),
    .target(name: "SwiftUI", path: "Stubs/linux/SwiftUI"),
]
#else
let apple: [Target] = []
#endif
let appleDeps: [Target.Dependency] = apple.map { .byName(name: $0.name) }

let package = Package(
    name: "FamSpec",
    platforms: [.macOS(.v14)],
    targets: apple + [
        .target(name: "FamCore", dependencies: appleDeps, path: "Sources/FamCore"),
        .testTarget(name: "FamCoreTests", dependencies: ["FamCore"] + appleDeps, path: "Tests/FamCoreTests"),
    ]
)
