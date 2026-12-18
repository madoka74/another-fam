import SwiftUI

/// 팸마다(또는 종마다) 하나씩 놓는 가로 줄 (0.14.22) — 팸 수가 늘어도 화면마다 따로 고치지 않게 한 틀로 씀.
/// 비전 상점 살림 줄(팸마다 사기 단추)·아이폰 팸 이름표 줄이 이것을 씀.
///
/// 놓는 법: 칸 너비(slots)를 넓은 것부터 차례로 대 보고, 모든 칸이 한 줄에 들어가는 가장 넓은 너비로 놓음.
/// 어느 너비로도 안 들어가면 가장 좁은 너비로 한 줄 좌우 스크롤 (오른쪽 끝을 살짝 흐리게 해 뒤에 더 있음을 알림).
/// 잘려 못 누르는 칸이나 두 줄 넘김은 생기지 않음 (0.14.17 두 줄 넘김은 형선님이 모바일 가이드 위반으로 되돌림).
/// slots 를 비우면 칸은 제 크기대로, 늘 스크롤 줄 (넘치지 않으면 스크롤 없이 그대로 보임).
/// selected 를 주면 그 칸이 늘 보이게 밀어 줌 (처음 열 때·바꿀 때).
///
/// 자동 검사 (ios/Spec/Tests/FamCoreTests/LayoutLintTests): 앱 화면 파일에서 팸·종 목록을 HStack·GridRow 안에 바로 늘어놓으면 실패 —
/// 그런 줄은 이 틀을 쓰거나, 세로로 쌓거나, 칸 수가 정해진 줄(Breeds.adoptRows)로 나눠야 함
struct PetStrip<Item, Key: Hashable, Cell: View>: View {
    let items: [Item]
    let key: KeyPath<Item, Key>
    var selected: Key? = nil
    var slots: [CGFloat] = []
    var spacing: CGFloat = 8
    var padV: CGFloat = 2
    var fade: CGFloat = 18
    let cell: (Item, CGFloat?) -> Cell

    init(_ items: [Item], key: KeyPath<Item, Key>, selected: Key? = nil, slots: [CGFloat] = [], spacing: CGFloat = 8, padV: CGFloat = 2,
         @ViewBuilder cell: @escaping (Item, CGFloat?) -> Cell) {
        self.items = items; self.key = key; self.selected = selected; self.slots = slots; self.spacing = spacing; self.padV = padV; self.cell = cell
    }

    var body: some View {
        Group {
            if slots.isEmpty {
                scroller(nil)
            } else {
                // 넓은 칸부터: 한 줄에 다 들어가면 그대로, 아니면 다음 너비, 끝내 안 들어가면 가장 좁은 칸으로 스크롤
                ViewThatFits(in: .horizontal) {
                    line(slots[0])
                    if slots.count > 1 { line(slots[1]) }
                    if slots.count > 2 { line(slots[2]) }
                    scroller(slots.last)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ w: CGFloat?) -> some View {
        HStack(spacing: spacing) {
            ForEach(items, id: key) { it in
                cell(it, w).frame(width: w).id(it[keyPath: key])
            }
        }
        .padding(.vertical, padV)
    }

    private func scroller(_ w: CGFloat?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                line(w)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.leading, 2, for: .scrollContent)
            .contentMargins(.trailing, fade, for: .scrollContent)
            .mask(HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: fade)
            })
            .onAppear { if let s = selected { DispatchQueue.main.async { proxy.scrollTo(s, anchor: nil) } } }      // 줄이 놓인 뒤에 밀어야 함
            .onChange(of: selected) { _, v in if let v { withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(v, anchor: nil) } } }
        }
    }
}
