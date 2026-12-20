import XCTest
import Foundation
@testable import FamCore

/// 0.14.30 알림마다 소리 (FamCore/Cue.swift — 앱 Dog.tell 이 같은 표를 씀). 형선님 6번 '배부르다는 팝업에 소리가 없음'
final class CueTests: XCTestCase {
    /// 저장소의 소리 이름들 (index.txt 에 적힌 것만 앱이 실제로 읽음 — SoundBank.preload). 고양이는 Sounds/cat 폴더 전부
    private func soundNames() throws -> Set<String> {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("AnotherFam/Sounds")
        let idx = try String(contentsOf: root.appendingPathComponent("index.txt"), encoding: .utf8)
        var out = Set<String>()
        for l in idx.split(whereSeparator: \.isNewline) {
            var b = l.trimmingCharacters(in: .whitespaces)
            guard !b.isEmpty else { continue }
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(b + ".wav").path), "index.txt 의 \(b).wav 파일이 없음")
            while let c = b.last, c.isNumber { b.removeLast() }
            out.insert(b)
        }
        let cats = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("cat").path)
        for f in cats where f.hasSuffix(".wav") {
            var b = String(f.dropLast(4))
            while let c = b.last, c.isNumber { b.removeLast() }
            out.insert("cat/" + b)
        }
        return out
    }

    /// 모든 사건 × 강아지·고양이 × 아기·어른에 소리가 있고, 그 소리 파일이 앱에 들어감. 들릴 만큼 큼 (−20dB 보다 큼)
    func testEveryCueHasSound() throws {
        let have = try soundNames()
        for c in Cue.allCases {
            for cat in [false, true] {
                for baby in [false, true] {
                    let s = CueSound.of(c, cat: cat, baby: baby)
                    XCTAssertTrue(have.contains(s.name), "\(c) \(cat ? "고양이" : "강아지") \(baby ? "아기" : "어른"): 소리 '\(s.name)' 파일이 없음")
                    XCTAssertGreaterThan(s.gain, -20, "\(c): 소리가 너무 작아 안 들림 (\(s.gain)dB)")
                    // 고양이에게 강아지 소리를 내지 않음
                    if cat { XCTAssertTrue(s.name.hasPrefix("cat/") || ["sniff", "lick", "lap", "chomp"].contains(s.name), "\(c): 고양이에게 강아지 목소리 '\(s.name)'") }
                    else { XCTAssertFalse(s.name.hasPrefix("cat/"), "\(c): 강아지에게 고양이 목소리 '\(s.name)'") }
                }
            }
        }
    }
}
