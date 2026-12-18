import XCTest
import Foundation
@testable import FamCore

/// 팸 수에 따라 늘어나는 화면 검사 (0.14.22)
/// 팸(또는 종)마다 하나씩 놓이는 줄이 가로(HStack·GridRow)에 그냥 늘어서면, 6마리에서 창 밖으로 밀려 잘리거나 끝 단추에 닿을 수 없음
/// (0.14.17 폰 이름 줄, 0.14.21 상점 살림 줄 — 형선님 '팸 수가 늘어나는 거에 맞춰 자동으로 조정이 안 돼?').
/// 규칙: 팸마다 가로로 늘어놓는 줄은 PetStrip(ios/AnotherFam/PetStrip.swift — 들어가면 한 줄, 넘치면 한 줄 가로 스크롤)으로만.
/// 세로(VStack·Form·List·ScrollView)로 쌓는 것은 몇 마리든 스크롤되니 그대로 됨.
final class LayoutLintTests: XCTestCase {
    static var iosDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 주석·문자열 속을 지운 소스 (괄호 세기가 문자열 속 { } 에 속지 않게)
    static func strip(_ s: String) -> [Character] {
        var out = [Character](); let c = Array(s); var i = 0
        var inStr = false, line = false, block = 0
        while i < c.count {
            let ch = c[i], nx: Character? = i + 1 < c.count ? c[i + 1] : nil
            if line { if ch == "\n" { line = false; out.append(ch) } else { out.append(" ") }; i += 1; continue }
            if block > 0 {
                if ch == "*" && nx == "/" { block -= 1; out += [" ", " "]; i += 2; continue }
                out.append(ch == "\n" ? ch : " "); i += 1; continue
            }
            if inStr {
                if ch == "\\" { out += [" ", " "]; i += 2; continue }
                if ch == "\"" { inStr = false; out.append(ch) } else { out.append(ch == "\n" ? ch : " ") }
                i += 1; continue
            }
            if ch == "/" && nx == "/" { line = true; out += [" ", " "]; i += 2; continue }
            if ch == "/" && nx == "*" { block += 1; out += [" ", " "]; i += 2; continue }
            if ch == "\"" { inStr = true }
            out.append(ch); i += 1
        }
        return out
    }

    static let perPet = ["pets", "Breeds.all", "orphanBreeds(", "adoptRows("]
    static let horizontal = ["HStack", "LazyHStack", "GridRow"]
    static let safe = ["PetStrip", "ScrollView(.horizontal", "VStack", "LazyVStack", "Form", "Section", "List", "ScrollView", "Menu", "Picker", "ZStack", "TabView", "LazyVGrid", "Grid("]

    /// 팸·종마다 하나씩 그리는 ForEach 를 감싼 가장 가까운 줄 틀이 가로 줄(HStack·GridRow)이면 실패
    func testPerPetRowsAdapt() throws {
        let dirs = ["AnotherFam", "FamPhone"].map { Self.iosDir.appendingPathComponent($0) }
        var checked = 0
        for d in dirs {
            let files = try FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
            for f in files {
                let src = Self.strip(try String(contentsOf: f, encoding: .utf8))
                let text = String(src)
                var search = text.startIndex
                while let r = text.range(of: "ForEach(", range: search..<text.endIndex) {
                    search = r.upperBound
                    let argEnd = text[r.upperBound...].firstIndex(of: "{") ?? text.endIndex
                    let arg = String(text[r.upperBound..<argEnd])
                    guard Self.perPet.contains(where: { arg.contains($0) }) else { continue }
                    checked += 1
                    // 밖으로 괄호를 거슬러 올라가며 감싼 틀 이름 찾기
                    var depth = 0; var i = text.distance(from: text.startIndex, to: r.lowerBound) - 1
                    var verdict: String? = nil
                    while i >= 0 && verdict == nil {
                        let ch = src[i]
                        if ch == "}" { depth += 1 } else if ch == "{" {
                            if depth == 0 {
                                // 여는 괄호 앞 머리 (같은 줄부터 이전 줄 하나까지)
                                var j = i - 1; var nl = 0
                                while j >= 0 && nl < 2 { if src[j] == "\n" { nl += 1 }; j -= 1 }
                                let head = String(src[(j + 1)..<i])
                                let last = head.components(separatedBy: "\n").last ?? head
                                let h = last.contains(where: { $0.isLetter }) ? last : head
                                if Self.horizontal.contains(where: { h.contains($0) }) && !h.contains("PetStrip") { verdict = "가로:" + h.trimmingCharacters(in: .whitespaces) }
                                else if Self.safe.contains(where: { h.contains($0) }) { verdict = "ok" }
                            } else { depth -= 1 }
                        }
                        i -= 1
                    }
                    if let v = verdict, v != "ok" {
                        let lineNo = text[..<r.lowerBound].filter { $0 == "\n" }.count + 1
                        XCTFail("\(f.lastPathComponent):\(lineNo) 팸마다 하나씩 가로 줄에 늘어놓음 (\(v)) — PetStrip 으로 (6마리에서 넘침)")
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 3, "팸마다 그리는 줄을 찾지 못함 — 검사가 소스를 못 읽음")
    }

    /// PetStrip 을 쓰는 곳이 둘 이상 (상점 살림 줄, 폰 팸 이름 줄) — 누가 지우고 HStack 으로 되돌리면 알림
    func testPetStripUsed() throws {
        let shop = try String(contentsOf: Self.iosDir.appendingPathComponent("AnotherFam/HomeView.swift"), encoding: .utf8)
        let phone = try String(contentsOf: Self.iosDir.appendingPathComponent("FamPhone/PhoneView.swift"), encoding: .utf8)
        XCTAssertTrue(shop.contains("PetStrip(fam.pets"), "상점 살림 줄이 PetStrip 이 아님")
        XCTAssertTrue(phone.contains("PetStrip(m.pets"), "폰 팸 이름 줄이 PetStrip 이 아님")
    }

    /// 보금자리: 종 수가 늘어도 줄마다 칸 수가 같고, 모든 종이 한 번씩, 한 줄에 강아지·고양이가 섞이지 않음
    func testAdoptRows() {
        for per in [3, 4] {
            let rows = Breeds.adoptRows(perRow: per)
            XCTAssertTrue(rows.allSatisfy { $0.count == per }, "보금자리 줄 칸 수가 \(per) 가 아님")
            let ids = rows.flatMap { $0.compactMap { $0?.id } }
            XCTAssertEqual(ids.sorted(), Breeds.all.map(\.id).sorted(), "보금자리에 빠지거나 두 번 나온 종")
            for r in rows { XCTAssertLessThanOrEqual(Set(r.compactMap { $0?.kind }).count, 1, "한 줄에 강아지·고양이가 섞임") }
        }
        // 종이 많아져도 (예: 강아지 7종) 줄이 늘 뿐 칸이 넘치지 않음
        let many = Array(repeating: Breeds.all[0], count: 7)
        let rows = Breeds.rows(many, perRow: 3)
        XCTAssertEqual(rows.count, 3); XCTAssertTrue(rows.allSatisfy { $0.count == 3 })
    }
}
