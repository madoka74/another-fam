import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.25 이상 장면 기록 (FamCore/AnomalyScene.swift): 앞 4초·뒤 3초를 모으는지, 같은 일은 한 번만·12개까지인지, 다시 돌릴 자리 줄을 되읽는지
final class SceneRecorderTests: XCTestCase {
    private func fr(_ id: String, _ t: Double, x: Float, act: String = "wander", clip: String = "walk") -> SceneRecorder.Frame {
        var f = SceneRecorder.Frame(t: t, id: id, name: id, act: act, phase: 0, clip: clip, posture: "stand", gait: clip == "walk" ? "walk" : nil,
                                    pos: SIMD3<Float>(x, 0, 0), yaw: 0, floor: 0, support: 0)
        f.goal = SIMD2<Float>(1, 0)
        f.goalWhat = "해먹"
        f.near = [SceneRecorder.Near(what: "해먹", d: 0.3, pen: nil)]
        return f
    }

    private func replayJSON() -> String? {
        ReplayCase(kind: "overlap", floorY: 0.01,
                   pets: [ReplayCase.Pet(species: "bengal", name: "a", male: true, age: 300, p: [0, 0, -1], yaw: 0.5, act: "wander", phase: 0, goal: [0.4, -1.2], focus: true)],
                   props: [ReplayCase.Item(id: "hammock", p: [0.5, 0, -2], yaw: 0)],
                   nav: ReplayCase.Nav(ox: 0, oz: 0, cell: 0.08, n: 160, i0: 70, j0: 70, rows: ["..#", "_.#"]),
                   user: [0, 1.5, 0]).json()
    }

    /// 앞 4초 표본과 뒤 3초 표본이 한 장면에 들고, 끝에 다시 돌릴 자리 줄이 붙음
    func testSceneHasBeforeAndAfter() {
        let r = SceneRecorder()
        var t = 0.0
        var scenes: [[String]] = []
        while t < 12 {
            if r.due(t) { scenes += r.push([fr("a", t, x: Float(t) * 0.1), fr("b", t, x: Float(t) * 0.1 + 0.4)], t: t) }
            if abs(t - 6) < 1e-6 {
                XCTAssertTrue(r.trigger(kind: "overlap", title: "팸끼리 겹침", ids: ["a"], line: "a · 팸끼리 겹침", t: t, replay: replayJSON))
            }
            t += 1.0 / 60
            t = (t * 600).rounded() / 600
        }
        XCTAssertEqual(scenes.count, 1)
        let s = scenes[0]
        XCTAssertTrue(s[0].hasPrefix("### 장면 1 · 팸끼리 겹침"), s[0])
        XCTAssertTrue(s.contains { $0.hasPrefix(" -4.00") || $0.hasPrefix(" -3.75") }, "앞 4초 표본이 없음:\n" + s.joined(separator: "\n"))
        XCTAssertTrue(s.contains { $0.hasPrefix(" +2.75") || $0.hasPrefix(" +3.00") }, "뒤 3초 표본이 없음:\n" + s.joined(separator: "\n"))
        XCTAssertTrue(s.contains("b (곁):"), "1m 안의 팸이 함께 들지 않음")
        XCTAssertTrue(s.contains { $0.contains("목표 해먹") }, "목표가 없음")
        let cases = ReplayCase.parse(s.joined(separator: "\n"))
        XCTAssertEqual(cases.count, 1)
        XCTAssertEqual(cases.first?.props.first?.id, "hammock")
        XCTAssertEqual(cases.first?.nav?.rows, ["..#", "_.#"])
        XCTAssertLessThanOrEqual(s.count, SceneRecorder.maxLines)
    }

    /// 같은 종류·같은 팸은 90초에 한 번, 모두 12개까지 — 기록 파일이 커지지 않게
    func testLimits() {
        let r = SceneRecorder()
        var opened = 0
        var t = 0.0
        for k in 0..<40 {
            _ = r.push([fr("a\(k % 20)", t, x: 0)], t: t)
            if r.trigger(kind: "stuck", title: "멈춤", ids: ["a\(k % 20)"], line: "x", t: t, replay: { nil }) { opened += 1 }
            t += 4
            _ = r.push([fr("a\(k % 20)", t, x: 0)], t: t)
        }
        XCTAssertEqual(opened, SceneRecorder.maxScenes)
        let r2 = SceneRecorder()
        XCTAssertTrue(r2.trigger(kind: "loop", title: "되풀이", ids: ["a"], line: "x", t: 0, replay: { nil }))
        _ = r2.push([], t: 5)
        XCTAssertFalse(r2.trigger(kind: "loop", title: "되풀이", ids: ["a"], line: "x", t: 60, replay: { nil }), "90초 안에 같은 일을 또 열었음")
        XCTAssertTrue(r2.trigger(kind: "loop", title: "되풀이", ids: ["a"], line: "x", t: 100, replay: { nil }))
    }

    /// 가만있는 동안은 '같음'으로 묶어 줄을 아낌
    func testStillFramesCollapse() {
        let r = SceneRecorder()
        var out: [[String]] = []
        var t = 0.0
        while t < 9 {
            out += r.push([fr("a", t, x: 0.5, act: "idle", clip: "stand")], t: t)
            if t == 5 { _ = r.trigger(kind: "stuck", title: "멈춤", ids: ["a"], line: "a 멈춤", t: t, replay: { nil }) }
            t += 0.25
        }
        XCTAssertEqual(out.count, 1)
        XCTAssertLessThan(out[0].count, 8, out[0].joined(separator: "\n"))
        XCTAssertTrue(out[0].contains { $0.contains("번 같음") })
    }

    /// 앞에 시각이 붙은 기록 줄에서도 다시 돌릴 자리를 읽음, 깨진 줄은 건너뜀
    func testParseWithPrefix() {
        guard let js = replayJSON() else { return XCTFail("JSON 못 만듦") }
        let text = "12:00:01 깨몽 · 멈춤\n" + "  " + ReplayCase.mark + js + "\n" + ReplayCase.mark + "{깨진 줄\n"
        let c = ReplayCase.parse(text)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c.first?.pets.first?.species, "bengal")
        XCTAssertEqual(c.first?.floorY ?? 0, 0.01, accuracy: 1e-6)
    }
}
