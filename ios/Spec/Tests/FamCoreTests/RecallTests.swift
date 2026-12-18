import XCTest
import Foundation
@testable import FamCore

/// 0.14.7 '이리와' 부르기 · 툭툭 부르기 (FamCore/Recall.swift — 앱 Dog.recall · Dog.patCall 이 같은 함수를 씀)
final class RecallTests: XCTestCase {
    private func st(_ b: Recall.Breed, bond: Float = 0.5, love: Float = 0.6, energy: Float = 0.7) -> Recall.State {
        Recall.State(breed: b, energy: energy, love: love, bond: bond)
    }

    /// 0.14.16 사람을 따르는 종(샴 people 1.5)은 같은 고양이보다 잘 오고, 그래도 95% 를 넘지 않음. people 1(다른 종)은 그대로
    func testPeopleLovingBreed() {
        for bond: Float in [0, 0.5, 1] {
            let base = st(.cat, bond: bond, love: 0.6)
            var sia = base
            sia.people = 1.5
            XCTAssertGreaterThan(Recall.chance(sia), Recall.chance(base))
            XCTAssertLessThanOrEqual(Recall.chance(sia), Recall.hi)
            var one = base
            one.people = 1
            XCTAssertEqual(Recall.chance(one), Recall.chance(base))
        }
    }

    /// 무조건은 없음: 어떤 상태든 3~95% (하던 일 hard 면 0)
    func testNeverCertain() {
        let vals: [Float] = [0, 0.25, 0.5, 0.75, 1]
        for b in [Recall.Breed.maltese, .cocker, .cat] {
            for bond in vals { for love in vals { for e in vals { for busy in [Recall.Busy.free, .light] {
                for flags in 0..<16 {
                    var s = st(b, bond: bond, love: love, energy: e)
                    s.busy = busy
                    s.mood = love
                    s.patted = flags & 1 != 0; s.again = flags & 2 != 0; s.named = flags & 4 != 0; s.young = flags & 8 != 0
                    s.nature = bond
                    let c = Recall.chance(s)
                    XCTAssert(c >= Recall.lo && c <= Recall.hi, "\(b) bond \(bond) love \(love) 기운 \(e) → \(c)")
                }
            } } } }
        }
        var h = st(.maltese, bond: 1, love: 1, energy: 1)
        h.busy = .hard
        XCTAssertEqual(Recall.chance(h), 0)
        for r in stride(from: Float(0), to: 1, by: 0.05) { XCTAssertEqual(Recall.decide(h, roll: r, roll2: r), .ignore) }
    }

    /// 종: 같은 상태면 말티즈 > 코카 > 고양이
    func testBreedOrder() {
        for bond: Float in [0.1, 0.5, 0.9] {
            let m = Recall.chance(st(.maltese, bond: bond)), c = Recall.chance(st(.cocker, bond: bond)), t = Recall.chance(st(.cat, bond: bond))
            XCTAssertGreaterThan(m, c); XCTAssertGreaterThan(c, t)
        }
    }

    /// 친할수록·애정이 많을수록·기운이 있을수록 더 옴, 다시 부르거나 툭툭 치면 더 옴, 하던 일이 있으면 덜 옴
    func testFactors() {
        for b in [Recall.Breed.maltese, .cocker, .cat] {
            XCTAssertGreaterThan(Recall.chance(st(b, bond: 0.8)), Recall.chance(st(b, bond: 0.2)))
            XCTAssertGreaterThan(Recall.chance(st(b, love: 0.9)), Recall.chance(st(b, love: 0.2)))
            XCTAssertGreaterThan(Recall.chance(st(b, energy: 0.6)), Recall.chance(st(b, energy: 0.1)))
            var p = st(b); p.patted = true
            var a = st(b); a.again = true
            var l = st(b); l.busy = .light
            XCTAssertGreaterThan(Recall.chance(p), Recall.chance(st(b)))
            XCTAssertGreaterThan(Recall.chance(a), Recall.chance(st(b)))
            XCTAssertLessThan(Recall.chance(l), Recall.chance(st(b)))
        }
        // 코카는 하던 일(냄새·놀이)에 더 끌림
        var mc = st(.maltese); mc.busy = .light
        var cc = st(.cocker); cc.busy = .light
        XCTAssertLessThan(Recall.chance(cc) / Recall.chance(st(.cocker)), Recall.chance(mc) / Recall.chance(st(.maltese)))
    }

    /// 뽑기: 확률 안이면 오거나 반쯤 옴, 밖이면 돌아보거나 귀만. 반쯤 오는 몫은 고양이 > 코카 > 말티즈, 툭툭 치면 줄어듦
    func testDecide() {
        for b in [Recall.Breed.maltese, .cocker, .cat] {
            let s = st(b)
            let c = Recall.chance(s)
            for r2 in stride(from: Float(0), to: 1, by: 0.1) {
                let inR = Recall.decide(s, roll: c * 0.99, roll2: r2)
                XCTAssert(inR == .come || inR == .partway)
                let outR = Recall.decide(s, roll: min(0.999, c + 0.01), roll2: r2)
                XCTAssert(outR == .look || outR == .ignore)
            }
            var p = s; p.patted = true
            XCTAssertLessThan(Recall.partwayShare(p), Recall.partwayShare(s))
        }
        XCTAssertGreaterThan(Recall.partwayShare(st(.cat)), Recall.partwayShare(st(.cocker)))
        XCTAssertGreaterThan(Recall.partwayShare(st(.cocker)), Recall.partwayShare(st(.maltese)))
        // 같은 상태에서 여러 번 부르면 결과가 늘 같지 않음 (무작위)
        var seen = Set<String>()
        for i in 0..<200 {
            let r = Recall.decide(st(.maltese), roll: Float((i * 37) % 200) / 200, roll2: Float((i * 91) % 200) / 200)
            seen.insert("\(r)")
        }
        XCTAssertGreaterThanOrEqual(seen.count, 3)
    }

    /// 반쯤 올 때: 0.9m 밑으로는 안 다가오고, 멀면 거리의 35~65% 만큼 다가옴
    func testPartwayStop() {
        for d: Float in [1, 2, 3, 5] {
            for r: Float in [0, 0.5, 1] {
                let s = Recall.partwayStop(dist: d, roll: r)
                XCTAssertGreaterThanOrEqual(s, 0.9)
                if d >= 2 { XCTAssertLessThan(s, d * 0.66); XCTAssertGreaterThan(s, d * 0.34) }
            }
        }
    }

    func testCallWords() {
        for w in ["이리와", "이리 와", "깨몽 이리와", "깨몽아이리와봐", "일루와", "이리 온", "여기 와"] { XCTAssert(Recall.isCall(w), w) }
        for w in ["앉아", "기다려", "이리", "와", "손"] { XCTAssertFalse(Recall.isCall(w), w) }
    }
}
