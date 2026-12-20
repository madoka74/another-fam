import Foundation

/// 0.14.30 팸이 알림(팝업)을 띄우는 순간마다 함께 내는 소리 (형선님 12/20 6번 '아기 팸이 분유를 다 먹어 배부르다고 팝업이 뜰 땐 왜 아무 소리도 안 나?').
///
/// 전엔 젖병을 다 먹거나 배가 차면 한숨(sigh)을 −22dB 로 냈는데, 고양이는 한숨을 내지 않게 막혀 있어(Dog.fx) 아기 고양이는 아무 소리가 없었고
/// 강아지도 너무 작아 거의 들리지 않았음. 이제 팸이 띄우는 알림은 모두 이 표의 사건 하나로 띄우고(Dog.tell(_:cue:)), 사건마다 종류(강아지·고양이)와
/// 나이(아기·어른)에 맞는 소리가 반드시 있음 — 자동 검사(CueTests)가 모든 사건 × 종류 × 나이에 소리 이름이 있고 그 파일이 Sounds 에 있는지 봄.
/// 새 알림을 넣을 때 사건을 고르지 않으면 앱이 컴파일되지 않음 (tell 이 cue 를 꼭 받음)
enum Cue: String, CaseIterable, Sendable {
    /// 젖병을 먹다 배가 다 참 (알림 '배불러해요')
    case full
    /// 젖병 1회분을 다 먹음 (알림 없음 — 만족한 소리만)
    case bottleDone
    /// 배가 찬 채 젖병을 또 댐 (알림 '배불러해요')
    case fullAgain
    /// 다른 팸 이름이 붙은 젖병 (알림 '○○ 젖병이에요')
    case wrongBottle
    /// 젖뗀 팸에게 젖병 (알림 '이제 젖병은 안 먹어요')
    case weaned
    /// 분유가 없음 (알림 '분유가 없어요')
    case noFormula
}

enum CueSound {
    /// 소리 이름(Sounds 폴더의 이름에서 끝 번호를 뺀 것 · 고양이는 'cat/이름')과 크기(dB).
    /// baby = 젖먹이(생후 5주 전 — 젖병을 먹는 나이)
    static func of(_ c: Cue, cat: Bool, baby: Bool) -> (name: String, gain: Double) {
        switch c {
        case .full, .fullAgain, .bottleDone:
            // 배부름: 고양이는 골골(아기 고양이도 젖을 먹으며 골골거림), 강아지는 입맛 다시기 (아기 강아지 한숨은 어른 목소리라 어색)
            return cat ? ("cat/purr", c == .bottleDone ? -16 : -12) : ("lick", c == .bottleDone ? -16 : -11)
        case .wrongBottle, .noFormula:
            // 배고픈 아기가 보챔
            return cat ? ("cat/mew", -12) : (baby ? "mewl" : "whine", -12)
        case .weaned:
            // 젖병 냄새만 맡고 고개를 돌림
            return ("sniff", -16)
        }
    }
}
