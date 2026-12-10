// swift-tools-version:5.9
// 어나더 팸 자동 검사 (0.13.90): 물건·팸 정의서(FamCore)와 저장·상점 규칙(Sim.swift — CI 가 복사해 넣음)을
// 모든 물건 × 모든 몸 크기로 검사함. 실패하면 TestFlight 빌드를 하지 않음 (.github/workflows/ios.yml 의 spec 일)
import PackageDescription

let package = Package(
    name: "FamSpec",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FamCore", path: "Sources/FamCore"),
        .testTarget(name: "FamCoreTests", dependencies: ["FamCore"], path: "Tests/FamCoreTests"),
    ]
)
