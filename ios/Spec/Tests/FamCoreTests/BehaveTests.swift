import XCTest
import Foundation
@testable import FamCore

/// 0.14.31 나이·종·몸 꼴 표 (FamCore/Behave.swift — 앱 Dog.begin · DogAnimator 가 같은 표를 봄). 형선님 12/20 5번
final class BehaveTests: XCTestCase {
    /// 모든 종에 몸 비율이 있음 (새 종을 넣고 비율을 빠뜨리면 실패) · 닥스훈트만 뒷발로 서지 않음
    func testEveryBreedHasProportion() {
        for b in Breeds.all {
            XCTAssertNotNil(Proportion.ratio(b.id), "\(b.name)(\(b.id)): 몸 비율(Proportion.table)이 없음")
        }
        XCTAssertFalse(Proportion.hindOK("dachshund"), "닥스훈트(다리가 짧고 허리가 긺)가 뒷발로 섬")
        for id in ["maltese", "cocker", "persian_chinchilla", "siamese", "bengal"] { XCTAssertTrue(Proportion.hindOK(id), "\(id): 뒷발로 서지 못함") }
        XCTAssertFalse(Proportion.hindOK("unknown_breed"), "모르는 종은 서지 않아야 함")
        // 0.14.32 재주도 같은 몸 꼴 (닥스훈트는 애교·일어서를 하지 않음, 다른 재주는 그대로)
        XCTAssertFalse(Behave.trickOK("hind", breed: "dachshund")); XCTAssertFalse(Behave.trickOK("beg", breed: "dachshund"))
        XCTAssertTrue(Behave.trickOK("sit", breed: "dachshund")); XCTAssertTrue(Behave.trickOK("beg", breed: "maltese"))
    }

    /// 3주차(생후 21~27일 — 눈을 뜬 지 1주) 아기는 어느 종이든 놀이·긁기·맞서기·뒷발 서기·오르기를 하지 않음
    func testThirdWeekBabiesDoNoAdultPlay() {
        for b in Breeds.all {
            for age in stride(from: 21.0, to: 28.0, by: 1) {
                for x in Behave.allCases {
                    XCTAssertFalse(Behave.allowed(x, cat: b.kind == .cat, age: age, breed: b.id), "\(b.name) 생후 \(Int(age))일: \(x) 를 함")
                }
            }
        }
    }

    /// 발달 차례: 건드리기 → 물어 나르기 · 쫓기 놀이 → 맞서기. 개는 뒷발 서기가 4달부터
    func testOrder() {
        for cat in [false, true] {
            XCTAssertLessThanOrEqual(Behave.toyPlay.minAge(cat: cat), Behave.toyCarry.minAge(cat: cat))
            XCTAssertLessThanOrEqual(Behave.toyPlay.minAge(cat: cat), Behave.chasePlay.minAge(cat: cat))
            XCTAssertLessThanOrEqual(Behave.chasePlay.minAge(cat: cat), Behave.quarrel.minAge(cat: cat))
            XCTAssertGreaterThanOrEqual(Behave.quarrel.minAge(cat: cat), 63, "사회화기(9주) 전에 맞섬")
        }
        XCTAssertGreaterThanOrEqual(Behave.hindStand.minAge(cat: false), 120)
        // 다 자란 팸은 모두 됨 (닥스훈트 뒷발 서기만 빼고)
        for b in Breeds.all {
            for x in Behave.allCases {
                let ok = Behave.allowed(x, cat: b.kind == .cat, age: 400, breed: b.id)
                XCTAssertEqual(ok, !(x == .hindStand && b.id == "dachshund"), "\(b.name) 어른: \(x)")
            }
        }
    }

    /// 뒷발로 서는 동작 이름 (고양이의 greet_jump 는 다리에 몸 비비기라 아님, 내려서는 이음 동작은 됨)
    func testHindClips() {
        XCTAssertTrue(Behave.isHindClip("hind", cat: false))
        XCTAssertTrue(Behave.isHindClip("stand>hind", cat: false))
        XCTAssertTrue(Behave.isHindClip("hind_paw", cat: false))
        XCTAssertTrue(Behave.isHindClip("greet_jump", cat: false))
        XCTAssertTrue(Behave.isHindClip("swat_up", cat: true))
        XCTAssertFalse(Behave.isHindClip("greet_jump", cat: true))
        XCTAssertFalse(Behave.isHindClip("hind>stand", cat: false))
        XCTAssertFalse(Behave.isHindClip("beg_paws", cat: false))
        // 0.14.36 앉아 몸을 세우는 조르기는 몸 비율로만 막음
        XCTAssertTrue(Behave.isSitUpClip("beg")); XCTAssertTrue(Behave.isSitUpClip("beg_paws")); XCTAssertTrue(Behave.isSitUpClip("sit>beg"))
        XCTAssertFalse(Behave.isSitUpClip("beg>sit")); XCTAssertFalse(Behave.isSitUpClip("sit"))
    }

    /// 앱의 일과(Dog.pickRoutine 의 add("이름", …))가 모두 표(Behave.routines)에 있음 — 새 일과를 넣고 나이·몸 꼴을 정하지 않으면 실패
    func testEveryRoutineIsInTable() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../AnotherFam/Dog.swift").standardized
        let src = try String(contentsOf: url, encoding: .utf8)
        guard let a = src.range(of: "private func pickRoutine("), let b = src.range(of: "let total = c.reduce", range: a.upperBound..<src.endIndex) else {
            return XCTFail("Dog.swift 에서 pickRoutine 을 찾지 못함")
        }
        let body = String(src[a.upperBound..<b.lowerBound])
        let re = try NSRegularExpression(pattern: #"add\("([a-z_]+)""#)
        let keys = Set(re.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap { m in Range(m.range(at: 1), in: body).map { String(body[$0]) } })
        XCTAssertGreaterThan(keys.count, 10, "일과 이름을 읽지 못함")
        for k in keys { XCTAssertNotNil(Behave.routines.index(forKey: k), "일과 '\(k)' 의 나이·몸 꼴이 표(Behave.routines)에 없음") }
    }
}
