import SwiftUI
import RealityKit

/// 메인 창: 입양 → 홈(상태)·상점·보관함·설정
struct HomeView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    private var model: AppModel { AppModel.shared }

    var body: some View {
        // 보금자리(입양소) · 홈 · 보관함 · 상점 · 설정
        TabView(selection: Binding(get: { model.tab }, set: { model.tab = $0 })) {
            ForEach(MenuTab.order) { t in
                t.view.tabItem { Label(t.title, systemImage: t.icon) }.tag(t.rawValue)
            }
        }
        // 팸과 함께하는 동안엔 메뉴를 닫아 팸에 집중 (닫아도 팸을 바라보고 집으면 카드의 '메뉴'로 다시 엶)
        .ornament(visibility: model.playOpen ? .visible : .hidden, attachmentAnchor: .scene(.topTrailing), contentAlignment: .bottomTrailing) {
            Button { dismissWindow(id: "main") } label: { Label("닫기", systemImage: "xmark") }
                .buttonBorderShape(.capsule)
                .padding(8)
                .glassBackgroundEffect()
        }
        // 알림 (0.13.9): 창 안 아래쪽에 겹쳐 놀기·쉬기 단추를 가리던 것을, 창 바깥 아래에 따로 띄움. 8초 뒤 저절로 닫힘.
        // 팸 하나에 대한 알림(건강 관리·사고)은 여기 띄우지 않고 그 팸의 고리에 점으로 — 고리를 누르면 내용
        .ornament(visibility: model.notice != nil ? .visible : .hidden, attachmentAnchor: .scene(.bottom), contentAlignment: .top) {
            if let n = model.notice {
                HStack(spacing: 12) {
                    Text(n).font(.callout)
                    Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonBorderShape(.circle)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .glassBackgroundEffect()
                .padding(.top, 12)
                .task(id: n) {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    if model.notice == n { model.notice = nil }
                }
            }
        }
        .onAppear {
            let open = openImmersiveSpace, close = dismissImmersiveSpace
            model.openAction = {
                switch await open(id: "play") {
                case .opened: return true
                default: return false
                }
            }
            model.closeAction = { await close() }
            let ow = openWindow, dw = dismissWindow
            model.openMain = { ow(id: "main") }
            model.closeMain = { dw(id: "main") }
            model.mainOpen = true
            if model.family.pets.isEmpty { model.tab = MenuTab.adopt.rawValue }
            model.session?.closeCard()
            model.wake()
        }
        .onDisappear { model.mainOpen = false }
        .task {
            // 공간을 열지 않은 동안에도 시간은 흐름
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                model.wake()
            }
        }
    }
}

// MARK: - 메뉴 탭 (창·공간 안 메뉴판이 함께 씀)
enum MenuTab: Int, Identifiable {
    case adopt = 4, home = 0, storage = 1, shop = 2, settings = 3
    static let order: [MenuTab] = [.adopt, .home, .storage, .shop, .settings]
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .adopt: return "보금자리"
        case .home: return "홈"
        case .storage: return "보관함"
        case .shop: return "상점"
        case .settings: return "설정"
        }
    }
    var icon: String {
        switch self {
        case .adopt: return "heart.circle.fill"
        case .home: return "pawprint.fill"
        case .storage: return "archivebox.fill"
        case .shop: return "cart.fill"
        case .settings: return "gearshape.fill"
        }
    }
    @MainActor var view: AnyView {
        if self != .adopt && AppModel.shared.family.pets.isEmpty { return AnyView(NoPetView()) }
        switch self {
        case .adopt: return AnyView(AdoptTab())
        case .home: return AnyView(HomeTab())
        case .storage: return AnyView(StorageTab())
        case .shop: return AnyView(ShopTab())
        case .settings: return AnyView(SettingsTab())
        }
    }
}

/// 아직 팸이 없을 때 (보금자리 말고 다른 탭)
struct NoPetView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "heart.circle").font(.system(size: 54)).foregroundStyle(.secondary)
            Text("보금자리에서 가족을 맞이해 주세요").font(.title3).foregroundStyle(.secondary)
            Button("보금자리로") { AppModel.shared.tab = MenuTab.adopt.rawValue }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 보금자리 (입양소)
/// 입양할 수 있는 팸들을 모아 보여 줌. 같은 종류도 여러 번 입양할 수 있음 (이름·성별·나이가 다른 새 팸).
/// 0.14.13: 종류(강아지·고양이 …)마다 한 줄, 한 줄에 3칸 — 아직 없는 종 자리는 빈 칸으로 둠. 카드엔 그 종이 다 자란 모습 — 0.14.15부터 tools/portraits.py 로 앱의 몸·털을 미리 그린 그림(Model/portrait_<종 id>.png).
/// 새 종은 Breeds.all 에 한 줄만 더하면 제 줄의 빈 칸에 들어감 (종마다 따로 둔 화면 코드 없음). 스크롤 없이 기본 창(900×660)에 맞춤
struct AdoptTab: View {
    @State private var name = ""
    @State private var male = false
    @State private var pick = Breeds.all[0].id
    private var model: AppModel { AppModel.shared }
    /// 한 줄 칸 수
    static let perRow = 3
    /// 줄 차례: 강아지 위, 고양이 아래 (Kind 에 새 종류가 생기면 그 뒤에)
    /// 0.14.22: 종류마다 3칸씩 끊은 줄 (Breeds.adoptRows) — 한 종류가 셋을 넘으면 그 종류 줄이 하나 더 (전엔 한 줄에 다 넣어 창 밖으로 나갔을 것)
    static var rows: [[Breed?]] { Breeds.adoptRows(perRow: perRow) }

    var body: some View {
        let b = Breeds.of(pick)
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text("보금자리").font(.largeTitle.weight(.bold))
                Text("최대 \(Sim.maxPets)마리 입양 가능해요").font(.title3).foregroundStyle(.secondary)
            }
            // 0.14.22: 줄이 늘어 창 높이를 넘으면 카드 칸만 위아래로 스크롤 (지금 두 줄은 스크롤 없이 그대로)
            ViewThatFits(in: .vertical) {
                breedGrid
                ScrollView { breedGrid.padding(.vertical, 4) }
            }
            // 고른 팸 설명: 한 줄로 (줄바꿈 없이 — 길면 조금 줄여 맞춤)
            Text(b.about).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: 740)
            HStack(spacing: 16) {
                TextField("이름", text: $name).textFieldStyle(.roundedBorder).frame(width: 240)
                Picker("", selection: $male) {
                    Text("여자아이").tag(false)
                    Text("남자아이").tag(true)
                }
                .pickerStyle(.segmented).frame(width: 240)
            }
            Button {
                model.adopt(b, name: name, male: male)
                name = ""
            } label: {
                Text("\(b.name) 입양하기").font(.title3.weight(.semibold)).padding(.horizontal, 36).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.family.full)
        }
        .padding(.horizontal, 28).padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static let cardW: CGFloat = 236, cardH: CGFloat = 150

    private var breedGrid: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(AdoptTab.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, x in
                        if let x { card(x) } else { emptySlot }
                    }
                }
            }
        }
    }

    private func card(_ x: Breed) -> some View {
        Button { pick = x.id } label: {
            VStack(spacing: 2) {
                // 다 자란 모습 — 고른 성별로 (0.14.13: 암컷은 조금 작게). 0.14.15: 미리 그린 그림
                AdultPortrait(breed: x, male: male).frame(width: AdoptTab.cardW - 24, height: 92)
                Text(x.name).font(.headline).lineLimit(1)
                Text(x.adultNote(male: male)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
            .frame(width: AdoptTab.cardW, height: AdoptTab.cardH)
            .background(.white.opacity(pick == x.id ? 0.22 : 0.08), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(pick == x.id ? 0.55 : 0), lineWidth: 1.5))
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 24))
            .hoverEffect(.highlight)
            .hoverEffect(isEnabled: true) { e, on, _ in e.scaleEffect(on ? 1.04 : 1) }      // 고리·재주 단추와 같은 바라보기 효과
        }
        .buttonStyle(RingPress())
    }

    /// 아직 없는 종 자리: 자리만 차지 (흐린 테두리)
    private var emptySlot: some View {
        RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.10), style: StrokeStyle(lineWidth: 1.2, dash: [6, 6]))
            .frame(width: AdoptTab.cardW, height: AdoptTab.cardH)
    }
}

/// 보금자리 카드의 다 자란 모습 (0.14.15, 형선님 1번): 미리 그린 그림 (Model/portrait_<종 id>.png — tools/portraits.py 가
/// 앱과 같은 몸·털 겹을 선 자세로 그려 둠). 0.14.13 엔 카드마다 공간 속 팸과 같은 3D 몸(털 겹 18장)을 RealityView 로 띄워,
/// 비전에선 몸이 창 밖으로 튀어나와 엉뚱한 자리·크기로 보이고(페르시안은 털 덩어리만) 보금자리를 열 때마다 몸 셋을 새로 지어 느렸음.
/// 그림은 수컷(다 자란 크기 1) 기준으로 칸에 맞춰 그렸고, 암컷은 그 종의 크기 비(sizeMul)만큼 아래를 기준으로 작게.
/// 그림이 없는 종(새로 더했는데 아직 안 그림)은 종 그림 기호
struct AdultPortrait: View {
    let breed: Breed
    let male: Bool

    var body: some View {
        if let im = AdultPortrait.image(breed.id) {
            Image(uiImage: im).resizable().scaledToFit()
                .scaleEffect(CGFloat(breed.sizeMul(male: male)), anchor: .bottom)
                .animation(.easeOut(duration: 0.2), value: male)
        } else {
            Image(systemName: breed.icon).font(.system(size: 44)).foregroundStyle(.secondary)
        }
    }

    /// 한 번 읽은 그림은 다시 읽지 않음 (보금자리를 열 때마다 파일을 읽지 않게)
    @MainActor private static var cache: [String: UIImage] = [:]
    @MainActor static func image(_ id: String) -> UIImage? {
        if let im = cache[id] { return im }
        guard let url = Bundle.main.url(forResource: "portrait_" + id, withExtension: "png", subdirectory: "Model"),
              let im = UIImage(contentsOfFile: url.path) else { return nil }
        cache[id] = im
        return im
    }
}

// MARK: - 홈
/// 우리 집 팸들의 상태 카드를 한 번에 (0.11.0). '함께하기'를 누르면 모든 팸이 함께 나옴. 산책은 팸마다
struct HomeTab: View {
    private var model: AppModel { AppModel.shared }
    @State private var info: (pid: String, key: String, text: String)?

    var body: some View {
        let fam = model.family
        // 0.12.2: 위 = 제목·포인트, 가운데 = 팸 카드(3마리까지 스크롤 없이), 아래 = 크게 '팸들과 함께하기' (가장 많이 쓰는 단추라 눈에 띄게).
        // 0.12.1 은 함께하기를 제목 줄에 넣고 카드를 줄여 아래가 휑하게 비었음
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Text("우리 집").font(.largeTitle.weight(.bold))
                Text("팸 \(fam.pets.count)").font(.title3).foregroundStyle(.secondary)
                if !fam.full {
                    Button { model.tab = MenuTab.adopt.rawValue } label: { Label("보금자리", systemImage: "plus").frame(minHeight: 44) }
                        .padding(.leading, 8)
                }
                Spacer()
                Label("\(fam.home.points)", systemImage: "p.circle.fill").font(.title2.weight(.semibold))
            }
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(fam.pets, id: \.id) { p in petCard(fam.view(p)) }
                }
                .padding(.horizontal, 28)
            }
            Button { model.playOpen ? model.rest() : model.play() } label: {
                Label(model.playOpen ? "팸들 쉬기" : "팸들과 함께하기", systemImage: model.playOpen ? "house.fill" : "pawprint.fill")
                    .font(.title2.weight(.bold)).frame(width: 440, height: 58)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 14).padding(.bottom, 24)
        }
    }

    /// 지금 산책을 못 하는 까닭 (nil 이면 산책 가능)
    private func walkBlock(_ p: PetState) -> String? {
        guard let s = model.session else { return "'팸들과 함께하기'를 누르면 산책할 수 있어요" }
        if let w = s.walkPid, w != p.id { return "다른 팸이 산책 중이에요" }
        if s.explorePid != nil { return "고양이가 탐험 중이에요" }
        if s.scan != nil { return "공간 스캔 중이에요" }
        return nil
    }

    /// 고양이 탐험 (0.13.40)을 지금 못 하는 까닭
    private func exploreBlock(_ p: PetState) -> String? {
        guard let s = model.session else { return "'팸들과 함께하기'를 누르면 탐험할 수 있어요" }
        if s.walkPid != nil { return "산책 중이에요" }
        if let e = s.explorePid, e != p.id { return "다른 팸이 탐험 중이에요" }
        if s.scan != nil { return "공간 스캔 중이에요" }
        return nil
    }

    /// 팸 하나: 이름·나이·시기, 고리 8개(누르면 그 욕구 안내), 산책
    private func petCard(_ p: PetState) -> some View {
        let age = p.age()
        let days = ((Date().timeIntervalSince1970 - p.born) / 86400).formatted(.number.precision(.fractionLength(0...1)))
        let items = Needs.list(p)
        let walkingMe = model.session?.walkPid == p.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: p.breed.icon).font(.title3)
                Text(p.name).font(.title2.weight(.bold))
                Text(PetState.ageText(age)).font(.headline).foregroundStyle(.secondary)
                PetTag(pet: p).padding(.horizontal, 10).padding(.vertical, 3).background(.white.opacity(0.12), in: Capsule())
                if p.asleep { Label("자는 중", systemImage: "zzz").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Text("함께한 지 \(days)일").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, age / p.maxAge))
            HStack(alignment: .top, spacing: 14) {   // 0.13.72: 오른쪽 버튼 칸 높이가 바뀌어도 고리 줄이 위아래로 움직이지 않게
                ForEach(0..<items.count, id: \.self) { i in
                    let k = NeedInfo.key(items[i].0)
                    Button {
                        if info?.pid == p.id && info?.key == k { info = nil } else { info = (p.id, k, NeedInfo.text(p, k)) }
                    } label: {
                        NeedRing(label: items[i].0, icon: items[i].1, value: items[i].2, size: 48, tappable: true, badge: PetNote.badge(p, k))
                    }
                    .buttonStyle(RingPress())
                }
                Spacer(minLength: 0)
                // 산책 (0.13.8): 고양이는 산책 대신 탐험(위, 0.13.40). '팸들과 함께하기'로 팸들이 나와 있을 때만 누를 수 있고, 다른 팸이 산책 중이면 끝난 뒤에
                // 0.14.27 (형선님 4번 '고양이는 탐험이 흐리게라도 보이는데 강아지 산책은 아예 안 나옴'): 하네스가 없으면 산책 칸을 통째로 숨겼음
                // (어린 닥스훈트는 하네스를 아직 살 수 없어 늘 없음). 이제 고양이 탐험처럼 늘 보이고, 못 하는 동안은 흐린 버튼과 까닭을 보여 줌
                if p.breed.kind == .dog && (age < 70 || !p.has("leash")) {
                    VStack(spacing: 4) {
                        OffCardBtn(title: "산책", icon: "figure.walk")
                        Text(age < 70 ? "생후 70일부터 · \(max(1, Int((70 - age).rounded(.up))))일 남음" : "하네스와 줄이 있어야 해요 · 상점")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // 탐험 (0.13.40): 고양이는 산책 대신 온실 정원 — 오르기·사냥. 생후 8주(사냥 놀이를 하는 때)부터
                if p.breed.kind == .cat {
                    VStack(spacing: 4) {
                        if age < 56 {
                            OffCardBtn(title: "탐험", icon: "leaf")
                            Text("생후 8주부터 · \(max(1, Int((56 - age).rounded(.up))))일 남음").font(.caption).foregroundStyle(.secondary)
                        } else if model.session?.explorePid == p.id {
                            Button {
                                model.session?.endExplore()
                            } label: {
                                Label("탐험 끝", systemImage: "leaf.fill").frame(width: PetCardBtn.w, height: PetCardBtn.h)
                            }
                            .overlay(alignment: .leading) { NoteDot(note: model.session?.exploreNote).offset(x: -24) }
                            Text(WalkPlace.greenhouse.title).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button {
                                guard let s = model.session else { model.notice = "먼저 '팸들과 함께하기'를 눌러 주세요"; return }
                                if let n = s.startExplore(p.id) { model.notice = n }
                            } label: {
                                Label("탐험", systemImage: "leaf").frame(width: PetCardBtn.w, height: PetCardBtn.h)
                            }
                            .disabled(exploreBlock(p) != nil)
                            Text(WalkPlace.greenhouse.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if p.breed.kind == .dog && p.has("leash") && age >= 70 {
                    VStack(spacing: 4) {
                        if walkingMe {
                            Button {
                                model.session?.endWalk()
                            } label: {
                                Label("산책 끝", systemImage: "figure.walk").frame(width: PetCardBtn.w, height: PetCardBtn.h)
                            }
                            .overlay(alignment: .leading) { NoteDot(note: model.session?.walkNote).offset(x: -24) }
                            // 산책을 끝내지 않고 다른 장소로 (0.13.8)
                            WalkMenu(pid: p.id, current: model.session?.walkPlace, off: false).equatable()
                        } else {
                            // 어디를 산책할지 (0.13.0): 현실 / 집 앞 / 공원 / 바닷가
                            WalkMenu(pid: p.id, current: nil, off: walkBlock(p) != nil).equatable()      // 못 할 땐 흐리게만
                        }
                        Text("오늘 \(Int(p.walkM))m").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let info, info.pid == p.id { Text(info.text).font(.callout).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22))
    }
}

// MARK: - 상점
/// 가족 지갑으로 삼. 물건마다 쓰는 범위 표시(개별·종류 전용·공용). 개별 물건은 어느 팸 것인지 골라 삼 (이름이 붙음)
struct ShopTab: View {
    @State private var cat: ItemCat = .food
    /// 설명에 이미 나이가 적혀 있음 ('3주~1살', '7살부터', '생후 4주까지')
    static func saysAge(_ n: String) -> Bool { n.contains("살") || n.contains("생후") || n.range(of: "[0-9]주", options: .regularExpression) != nil }
    private var model: AppModel { AppModel.shared }

    var body: some View {
        let fam = model.family
        VStack(spacing: 16) {
            HStack {
                Picker("", selection: $cat) {
                    ForEach(ItemCat.allCases, id: \.self) { c in Text(c.rawValue).tag(c) }
                }
                .pickerStyle(.segmented)
                Label("\(fam.home.points)", systemImage: "p.circle.fill").font(.title3.weight(.semibold)).frame(width: 130, alignment: .trailing)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Catalog.items.filter { $0.cat == cat && $0.price > 0 }) { it in
                        let who = fam.pets.filter { it.fits($0) }
                        let fits = who.contains { $0.age() >= it.ageMin - 14 && $0.age() <= it.ageMax }
                        // 0.14.22: 팸마다 사는 물건은 팸 단추 줄을 물건 이름 아래 한 줄로 (PetStrip) — 전엔 이름 오른쪽에 팸마다 150pt 칸을 늘어놓아,
                        // 팸 여섯이면 줄이 창보다 넓어져 물건 이름·그림이 왼쪽 밖으로, 마지막 팸 단추가 오른쪽 밖으로 잘려 못 눌렀음 (형선님 화면)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 14) {
                                Image(systemName: it.icon).font(.title2).frame(width: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(it.name + (it.permanent ? "" : " \(it.qty)\(it.unit)")).font(.headline)
                                        ScopeBadge(it)
                                    }
                                    // 0.13.21: 흐린 줄은 이유(나이)를 같이 — 흐리기만 하면 못 사는 줄로 보였음 (살 수는 있음)
                                    Text(it.note + (fits || who.isEmpty || ShopTab.saysAge(it.note) ? "" : (who.contains { $0.age() > it.ageMax } ? " · 생후 \(Int(it.ageMax))일까지" : " · 생후 \(Int(it.ageMin))일부터"))).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !it.personal {
                                    if fam.home.count(it.id) > 0 {
                                        Text(it.permanent ? "있음" : "\(fam.home.count(it.id))\(it.unit)").font(.callout).foregroundStyle(.secondary)
                                    }
                                    Button { model.buy(it) } label: { Text("\(it.price)").frame(width: 70) }
                                        .disabled(!model.canBuy(it) || who.isEmpty)
                                }
                            }
                            if it.personal {
                                // 팸마다: 이미 있으면 '있음', 없으면 그 팸 이름으로 사기.
                                // 0.12.2: 팸마다 자리를 정해 두고(가족 순서), 그 물건을 못 쓰는 팸 자리는 비워 둠 — 줄마다 같은 팸이 같은 칸에.
                                // 0.14.22: 칸 너비는 150 → 124 → 104 중 한 줄에 다 들어가는 가장 넓은 것 (모든 줄이 같은 팸 수·같은 창 너비라 같은 너비가 됨),
                                // 104 로도 안 들어가면 한 줄 좌우 스크롤
                                PetStrip(fam.pets, key: \.id, slots: [150, 124, 104], spacing: 8, padV: 6) { p, w in
                                    if it.fits(p) {
                                        let have = fam.home.has(Own.key(it.id, p.key))
                                        Button { model.buy(it, for: p.key) } label: {
                                            Text(have ? "\(p.name) 있음" : "\(p.name) \(it.price)")
                                                .font((w ?? 150) < 140 ? .callout : .body)
                                                .lineLimit(1).minimumScaleFactor(0.75)
                                                .frame(maxWidth: .infinity)
                                        }
                                        .disabled(!model.canBuy(it, for: p.key))
                                    } else { Color.clear.frame(height: 1) }
                                }
                            }
                        }
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                        .opacity(fits ? 1 : 0.45)
                    }
                }
            }
        }
        .padding(32)
    }
}

/// 쓰는 범위 표시: 개별(이름표) · ○○ 전용 · 공용
struct ScopeBadge: View {
    let it: Item
    init(_ it: Item) { self.it = it }
    var body: some View {
        Text(it.scopeText)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background((it.personal ? Color.orange : (it.kinds != nil || it.breeds != nil ? Color.blue : Color.gray)).opacity(0.3), in: Capsule())
    }
}

// MARK: - 보관함
/// 위: 공용 살림(상점과 같은 갈래). 아래: 팸마다 따로 쓰는 물건(이름 붙은 그릇·잠자리·줄·젖병) — 0.11.0
struct StorageTab: View {
    private var model: AppModel { AppModel.shared }

    // 상점과 같은 갈래로 나눠 보여 줌 (0.10.7: 한 줄로 이어져 사료는 위·물병은 맨 아래라 오가기 번거로웠음)
    @State private var cat: ItemCat = .food

    var body: some View {
        let fam = model.family
        let h = fam.home
        let shared = Catalog.items.filter { !$0.personal && (h.count($0.id) > 0 || model.session?.isOut($0.id) == true) }
        let own = shared.filter { $0.cat == cat }
        let grown = fam.pets.contains { $0.age() >= 21 }
        let jug = cat == .food && model.session != nil && grown
        VStack(spacing: 16) {
            Picker("", selection: $cat) {
                ForEach(ItemCat.allCases, id: \.self) { c in
                    let n = shared.filter { $0.cat == c }.count + (c == .food && model.session != nil && grown ? 1 : 0) + personalItems(c).count
                    Text(n > 0 ? "\(c.rawValue) \(n)" : c.rawValue).tag(c)
                }
            }
            .pickerStyle(.segmented)
            ScrollView {
                VStack(spacing: 10) {
                    // 물병: 물은 공짜라 보관함 물건이 아니지만 꺼내고 넣을 수 있어야 함.
                    // 0.14.30 (형선님 2번): 먹을 것 갈래의 맨 위 — 전엔 사료·분유·간식 목록 아래라 가장 자주 쓰는데도 내려 찾아야 했음
                    if jug {
                        let out = model.session?.isOut("jug") == true
                        row("waterbottle.fill", "물병", "", nil, out ? nil : take("jug", true), out ? put("jug") : nil)
                    }
                    ForEach(own) { it in
                        let (a, b) = buttons(it.id, it)
                        row(it.icon, it.name, it.permanent ? "" : "\(h.count(it.id))\(it.unit)", it, a, b)
                    }
                    if own.isEmpty && !jug && personalItems(cat).isEmpty { Text("이 갈래엔 아직 물건이 없어요").foregroundStyle(.secondary).padding(24) }
                    // 팸마다 따로 쓰는 물건 — 고른 갈래의 것만 (0.12.0 까지 모든 갈래에 똑같이 나왔음)
                    ForEach(fam.pets, id: \.id) { p in
                        let mine = mineOf(p, cat)
                        if !mine.isEmpty {
                            HStack {
                                Label("\(p.name) 것", systemImage: p.breed.icon).font(.headline).foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.top, 10)
                            ForEach(mine) { it in
                                let k = Own.key(it.id, p.key)
                                let (a, b) = buttons(k, it)
                                row(it.icon, "\(p.name) " + it.name, "", it, a, b)
                            }
                        }
                    }
                    // 헤어진 팸이 남긴 물건 (0.12.6): 종 이름 몫 — 같은 종을 새로 입양하면 그 팸이 물려받음 (꺼내 쓸 팸이 없어 단추 없음)
                    ForEach(orphanBreeds(cat), id: \.id) { b in
                        HStack {
                            Label("\(b.name) 것 · 헤어진 팸이 남긴 물건", systemImage: b.icon).font(.headline).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.top, 10)
                        ForEach(orphanItems(b, cat)) { it in
                            row(it.icon, "\(b.name) " + it.name, "\(b.name)\(Josa.eul(b.name)) 새로 입양하면 그 팸 것이 돼요", it, nil, nil)
                        }
                    }
                }
            }
        }
        .padding(32)
    }
}

extension StorageTab {
    struct Act { let title: String; let on: Bool; let run: () -> Void }

    /// 이 팸이 따로 가진(또는 꺼내 둔) 물건 중 이 갈래의 것
    func mineOf(_ p: PetState, _ c: ItemCat) -> [Item] {
        let h = model.family.home
        return Catalog.items.filter { $0.personal && $0.cat == c && (h.has(Own.key($0.id, p.key)) || model.session?.isOut(Own.key($0.id, p.key)) == true) }
    }
    /// 모든 팸의 이 갈래 개별 물건 (갈래 이름 옆 개수) — 헤어진 팸이 남긴 것 포함
    func personalItems(_ c: ItemCat) -> [Item] { model.family.pets.flatMap { mineOf($0, c) } + orphanBreeds(c).flatMap { orphanItems($0, c) } }
    /// 헤어진 팸이 남긴 물건이 있는 종 (이 갈래에)
    func orphanBreeds(_ c: ItemCat) -> [Breed] { Breeds.all.filter { !orphanItems($0, c).isEmpty } }
    func orphanItems(_ b: Breed, _ c: ItemCat) -> [Item] {
        let h = model.family.home
        return Catalog.items.filter { $0.personal && $0.cat == c && h.has(Own.key($0.id, Family.orphan(b.id))) }
    }

    /// 단추 두 칸: 왼쪽 칸은 늘 '꺼내기'·'쓰기', 오른쪽 칸은 늘 '넣기' — 같은 글자는 같은 자리, 단추 크기는 모두 같게 (0.10.1).
    /// key = 보관함 열쇠 (공용 = 물건 이름, 개별 = 물건:팸)
    func buttons(_ key: String, _ it: Item) -> (Act?, Act?) {
        let s = model.session
        let h = model.family.home
        // 0.13.90: 어떤 단추를 보일지는 Catalog.storageRoute 하나로 (자동 검사가 모든 물건에 길이 있는지 봄 — 레이저·발톱깎이처럼 단추가 빠지지 않게)
        switch Catalog.storageRoute(it.id) {
        case .instant:
            // 건강 관리(접종·약·물티슈 등, 0.13.10): 손에 들고 필요한 팸에게 직접 씀
            let out = s?.isOut(key) == true
            return (out ? nil : take(key, h.count(key) > 0), out ? put(key) : nil)
        case .litterbag:
            // 고양이 모래: 모래 봉지를 손 앞에 꺼냄(화장실 위에서 기울여 부음) / 꺼낸 봉지를 넣음 (0.12.0)
            let out = s?.isOut("litterbag") == true
            return (out ? nil : take("litter", h.count("litter") > 0), out ? put("litter") : nil)
        case .foodbag:
            // 사료: 사료 봉지를 손 앞에 꺼냄 / 꺼낸 봉지를 넣음
            let out = s?.isOut("foodbag") == true
            return (out ? nil : take(key, h.count(key) > 0), out ? put(key) : nil)
        case .pad:
            // 패드: 새 한 장을 손 앞에 꺼냄 / 깔린 패드(와 손에 든 패드)를 걷어 넣음
            let held = s?.isOut("padsheet") == true
            let out = s?.isOut("pad") == true || held
            return (take("pad", h.count("pad") > 0 && !held), out ? put("pad") : nil)
        case .bag:
            let out = s?.isOut("bag") == true
            return (out ? nil : take("bag", h.count("bag") > 0), out ? put("bag") : nil)
        case .takeOut:
            let out = s?.isOut(key) == true
            // 0.14.12 (4): 가상 세계(산책 테마·탐험)에 나가 있는 동안엔 바닥 물건·장난감을 꺼낼 수 없음 — 단추를 꺼 둠 (전엔 누르면 글로 알림)
            let away = s?.virtualOut == true && Catalog.placeable.contains(it.id)
            return (out ? nil : take(key, !away), out ? put(key) : nil)
        case .elsewhere, nil:
            return (nil, nil)
        }
    }

    func take(_ key: String, _ on: Bool) -> Act? { Act(title: "꺼내기", on: on, run: { model.takeOut(key) }) }
    func put(_ key: String) -> Act? { Act(title: "넣기", on: true, run: { model.putBack(key) }) }

    func row(_ icon: String, _ name: String, _ count: String, _ it: Item?, _ a: Act?, _ b: Act?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).frame(width: 44)
                Text(name).font(.headline)
                if let it { ScopeBadge(it) }
                Text(count).font(.callout).foregroundStyle(.secondary)
                Spacer()
                slot(a)
                slot(b)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder func slot(_ x: Act?) -> some View {
        Group {
            if let x { Button(action: x.run) { Text(x.title).frame(width: 84) }.disabled(!x.on) }
            else { Color.clear.frame(width: 84, height: 1) }
        }
        .frame(width: 124)
    }
}

/// 고리 단추: 시스템의 네모난 포커스 대신 고리 둘레만 은은하게 밝아짐 (0.10.1)
struct RingPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 설정
/// 재주 목록 (0.10.13): 단추 모양 이름표로 한눈에 — 나이가 되어 가르칠 수 있는 재주는 밝게, 아직이면 흐리게.
/// 누르면 아래에 언제부터·어떻게 가르치는지 한두 줄. 익힌 만큼 % 표시
struct TrickChips: View {
    let pet: PetState
    @State private var sel: String?

    struct Info { let key: String; let title: String; let from: Double; let how: String }
    // 0.13.26: 설명을 '간식을 어디로 → 팸이 무엇을 하면 → 간식'으로 짧게 (예전 글은 조건이 겹쳐 읽어도 무슨 말인지 알기 어려웠음)
    static let all: [Info] = [
        Info(key: "sit", title: "앉아", from: 42, how: "선 팸의 머리 바로 위로 간식을 들어요. 앉아서 1초 버티면 간식을 줘요."),
        Info(key: "down", title: "엎드려", from: 42, how: "간식을 코앞 바닥까지 내려요. 엎드려서 1초 버티면 간식을 줘요."),
        Info(key: "roll", title: "굴러", from: 42, how: "엎드린 팸의 머리 옆에서 간식을 어깨 너머로 넘겨요. 구르면 간식을 줘요. '엎드려'를 25% 익힌 뒤에 배워요."),
        Info(key: "paw", title: "손", from: 56, how: "한 손엔 간식, 다른 손은 펼쳐서 앉은 팸 가슴 앞에 낮게 내밀어요. 앞발을 올리면 간식을 줘요."),
        Info(key: "speak", title: "짖어", from: 56, how: "간식을 머리 바로 위가 아니라 내 얼굴 높이로 번쩍 들고 기다려요. 짖으면 6초 안에 간식을 줘요."),
        Info(key: "crawl", title: "기어", from: 90, how: "엎드린 팸 코앞 바닥에 간식을 대고 천천히 앞으로 끌어요. 엎드린 채 따라오면 간식을 줘요. '엎드려'를 25% 익힌 뒤에 배워요."),
        Info(key: "spin", title: "돌아", from: 90, how: "선 팸 코 높이에서 간식으로 머리 둘레를 크게 한 바퀴 그려요. 따라 돌면 간식을 줘요."),
        Info(key: "beg", title: "애교", from: 120, how: "앉은 팸 머리 위로 '앉아'보다 조금 더 높이 간식을 들어요. 앞발을 들고 1초 버티면 간식을 줘요."),
        Info(key: "hind", title: "일어서", from: 150, how: "간식을 머리보다 훨씬 높이 들어요. 뒷발로 서면 간식을 줘요. 노견은 하지 않아요."),
    ]
    /// 고양이가 배우는 재주 (0.12.0, 0.12.3 코 → 하이파이브): 앉아·손·하이파이브·야옹·돌아·일어서 — 엎드려·굴러·애교는 고양이에게 억지스러워 뺌
    static let cat: [Info] = [
        Info(key: "sit", title: "앉아", from: 42, how: "선 고양이의 머리 바로 위로 간식을 들어요. 앉아서 1초 버티면 간식을 줘요."),
        Info(key: "paw", title: "손", from: 56, how: "한 손엔 간식, 다른 손은 펼쳐서 앉은 고양이 가슴 앞에 낮게 내밀어요. 앞발을 올리면 간식을 줘요."),
        Info(key: "five", title: "하이파이브", from: 56, how: "앉은 고양이 코앞, 한 뼘 위에 간식을 1초 가만히 들어요. 앞발로 톡 치면 간식을 줘요."),
        Info(key: "speak", title: "야옹", from: 56, how: "간식을 머리 바로 위가 아니라 내 얼굴 높이로 번쩍 들고 기다려요. 야옹 하면 6초 안에 간식을 줘요."),
        Info(key: "spin", title: "돌아", from: 90, how: "선 고양이 코 높이에서 간식으로 머리 둘레를 크게 한 바퀴 그려요. 따라 돌면 간식을 줘요."),
        Info(key: "hind", title: "일어서", from: 150, how: "간식을 머리보다 훨씬 높이 들어요. 뒷발로 서면 간식을 줘요. 나이 든 고양이는 하지 않아요."),
    ]
    static func list(_ k: Kind) -> [Info] { k == .cat ? cat : all }

    static func ageText(_ d: Double) -> String { d < 60 ? "생후 \(Int(d / 7))주" : "생후 \(Int((d / 30.4).rounded()))개월" }

    var body: some View {
        let age = pet.age()
        VStack(alignment: .leading, spacing: 10) {
            Text("재주").font(.callout).foregroundStyle(.secondary)
            // 0.12.2: 모든 단추를 같은 크기·두 줄(위 재주 이름, 아래 익힌 정도)·가운데 정렬로. 아직 % 가 없으면 아래 줄은 비워 둠
            // (0.12.1 까지: % 가 붙은 것만 길어지거나 두 줄로 넘어가 줄이 들쭉날쭉했음)
            // 0.14.31: 몸 꼴상 뒷발로 서지 않는 종(닥스훈트)은 '일어서' 재주가 없음 (FamCore Proportion)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 10)], alignment: .center, spacing: 10) {
                ForEach(TrickChips.list(pet.breed.kind).filter { $0.key != "hind" || Proportion.hindOK(pet.breed.id) }, id: \.key) { t in
                    let open = age >= t.from && !(t.key == "hind" && Stage.of(age, pet.breed.kind) == .senior)
                    let skill = pet.tricks[t.key] ?? 0
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    Button { sel = sel == t.key ? nil : t.key } label: {
                        VStack(spacing: 2) {
                            Text(t.title).font(.callout.weight(.semibold))
                            Text(skill > 0 ? "\(Int(skill * 100))%" : " ").font(.caption.monospacedDigit())
                                .foregroundStyle(open ? Color.secondary : Color.secondary.opacity(0.6))
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(open ? Color.white.opacity(sel == t.key ? 0.32 : 0.16) : Color.white.opacity(0.05), in: shape)
                        .overlay(shape.stroke(.white.opacity(sel == t.key ? 0.6 : 0), lineWidth: 1.5))
                        .foregroundStyle(open ? Color.primary : Color.secondary.opacity(0.6))
                        // 바라보면 고리와 똑같이: 단추 모양 그대로 밝아지고 조금 커짐 (0.10.14) — 시스템 단추 모양은 쓰지 않음
                        .contentShape(.hoverEffect, shape)
                        .hoverEffect(.highlight)
                        .hoverEffect(isEnabled: true) { e, on, _ in e.scaleEffect(on ? 1.08 : 1) }
                    }
                    .buttonStyle(RingPress())                      // 시스템 단추 모양 없이 (한 줄 안 단추마다 따로 눌림)
                }
            }
            if let k = sel, let t = TrickChips.list(pet.breed.kind).filter { $0.key != "hind" || Proportion.hindOK(pet.breed.id) }.first(where: { $0.key == k }) {
                let open = age >= t.from && !(t.key == "hind" && Stage.of(age, pet.breed.kind) == .senior)
                VStack(alignment: .leading, spacing: 4) {
                    if !open { Text("\(TrickChips.ageText(t.from))부터 배워요").font(.footnote.weight(.semibold)) }
                    Text(t.how).font(.footnote)
                    Text("재주를 할 때 '\(t.title)' 하고 말한 뒤 15초 안에 간식을 주면, 그 말로도 하게 돼요.").font(.footnote).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}

struct SettingsTab: View {
    @State private var volume: Double = UserDefaults.standard.object(forKey: "af.volume") as? Double ?? 0
    @State private var askRemove: PetState?
    @State private var voice = VoiceEar.enabled
    private var model: AppModel { AppModel.shared }

    var body: some View {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let fam = model.family
        Form {
            Section("소리") {
                HStack {
                    Image(systemName: "speaker.fill")
                    Slider(value: $volume, in: -24...6)
                    Image(systemName: "speaker.wave.3.fill")
                }
                .onChange(of: volume) { _, x in
                    SoundBank.shared.master = x
                    UserDefaults.standard.set(x, forKey: "af.volume")
                }
            }
            // 말로 부르기·시키기: 간식으로 재주를 가르치며 말하면 그 말을 배움 (팸마다·사람마다 다른 말도 각각).
            // 이름을 부르고 말하면 그 팸만, 이름 없이 말하면 모두가 들음 (0.11.0)
            Section("목소리") {
                Toggle("말 알아듣기", isOn: Binding(get: { voice }, set: { voice = $0; VoiceEar.enabled = $0; model.session?.setVoice($0) }))
                // 마이크 상태와 들은 말을 1초마다 새로 (0.12.2: 듣고 있는지·안 들으면 왜인지 보이게)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(spacing: 10) {
                        LabeledContent("마이크", value: model.session == nil ? "함께하는 동안 켜져요" : VoiceEar.status)
                        LabeledContent("최근 들은 말", value: VoiceEar.recent.isEmpty ? "없음" : VoiceEar.recent.prefix(5).joined(separator: " · "))
                    }
                }
                Text("이름을 부르면 그 팸만 해요. 이름이 없으면 바라보는 팸이 해요.").font(.footnote).foregroundStyle(.secondary)
            }
            // 팸마다 재주·배운 말 (한 화면에 모두)
            ForEach(fam.pets, id: \.id) { p in
                Section("\(p.name) · 재주와 배운 말") {
                    TrickChips(pet: p)
                    let list = p.words.compactMap { w, m -> (String, String, Float)? in
                        guard let b = m.max(by: { $0.value < $1.value }), b.value >= 0.2 else { return nil }
                        return (w, Dog.trickTitle(b.key, cat: p.breed.kind == .cat), b.value)
                    }.sorted { $0.2 > $1.2 }
                    if list.isEmpty { LabeledContent("배운 말", value: "아직 없음") }
                    ForEach(list.prefix(20), id: \.0) { it in
                        // 잘못 배운 말은 지울 수 있게 (0.10.10) — 한 줄에 단추가 있으니 .borderless (줄 전체가 눌리지 않게)
                        HStack {
                            LabeledContent("'\(it.0)' → \(it.1)", value: "\(Int(it.2 * 100))%")
                            Button(role: .destructive) { model.forgetWord(it.0, pet: p.id) } label: { Label("지우기", systemImage: "trash").labelStyle(.iconOnly) }
                                .buttonStyle(.borderless)
                                .padding(.leading, 12)
                        }
                    }
                }
            }
            WalkSpaceSection()
            Section("시험") {
                // 0.14.13: 테스트 모드(머리 위 글) 옵션 없앰 — 이제 이상 동작 기록으로 봄
                // 0.14.11 이상 동작 기록: 함께하는 동안 앱이 스스로 잰 것 (AnomalyLog) — 영상 대신 이 글을 보내면 됨
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    if AnomalyLog.exists {
                        ShareLink(item: AnomalyLog.url) { Label("이상 동작 기록 보내기", systemImage: "square.and.arrow.up") }
                    } else {
                        LabeledContent("이상 동작 기록", value: "함께하면 적기 시작해요")
                    }
                }
                Text("함께하는 동안 팸끼리 겹침·물건에 묻힘·뜸·발 없이 미끄러짐·짧은 동작 되풀이·멈춤을 앱이 스스로 재어 시각과 함께 적어 둬요. 이상한 걸 보셨다면 영상 대신 이 기록을 보내 주세요.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("가족") {
                ForEach(fam.pets, id: \.id) { p in
                    // 팸마다 따로 헤어질 수 있음 (그 팸 이름이 붙은 물건도 함께 정리). 함께하는 동안은 안 됨
                    Button("\(p.name)\(Josa.wa(p.name)) 헤어지기", role: .destructive) { askRemove = p }
                        .disabled(model.playOpen)
                }
                if fam.pets.isEmpty { Text("아직 가족이 없어요").foregroundStyle(.secondary) }
            }
            Section("정보") {
                LabeledContent("버전", value: "\(v) (\(b))")
                LabeledContent("만든 곳", value: "Blankish works")
            }
        }
        .onAppear { SoundBank.shared.master = volume }
        .confirmationDialog(askRemove.map { "\($0.name)\(Josa.wa($0.name)) 헤어질까요? 입양 선물(\(Sim.startPoints)P·물그릇·담요)은 사라져요. 따로 산 물건은 보관함에 남아, 다음 \($0.breed.name)\(Josa.batchim($0.breed.name) ? "이" : "가") 물려받아요." } ?? "",
                            isPresented: Binding(get: { askRemove != nil }, set: { if !$0 { askRemove = nil } }), titleVisibility: .visible) {
            Button("헤어지기", role: .destructive) { if let p = askRemove { model.remove(p.id) }; askRemove = nil }
            Button("취소", role: .cancel) { askRemove = nil }
        }
        .padding(24)
    }
}

/// 설정 > 산책 및 탐험 공간 (0.13.0, 0.14.13 이름): 공간 스캔하기 · 어나더 스페이스에서 가져오기 · 저장된 공간 (산책에 쓸 공간 고르기·이름 바꾸기·지우기)
struct WalkSpaceSection: View {
    @State private var store = WalkStore.shared
    @State private var asList: [ASShare.Entry] = []
    @State private var asNote: String?
    @State private var showAS = false
    @State private var renameId: String?
    @State private var renameText = ""
    @State private var askDelete: WalkStore.Entry?
    @State private var scanName = "우리 집"
    private var model: AppModel { AppModel.shared }

    var body: some View {
        Section {
            if let s = model.session {
                if let sc = s.scan {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("스캔 중 · 천천히 걸으며 바닥과 벽을 둘러봐 주세요. 본 바닥은 초록 칸으로 보여요.").font(.callout)
                        LabeledContent("본 바닥", value: String(format: "%.1f m²", sc.area))
                        LabeledContent("본 벽", value: String(format: "%.0f m", sc.walls))
                        TextField("공간 이름", text: $scanName)
                        if let r = sc.result { Text(r).font(.footnote).foregroundStyle(.orange) }
                        HStack {
                            Button(sc.building ? "만드는 중…" : "완료") { s.finishScan(scanName.isEmpty ? "우리 집" : scanName) }
                                .buttonStyle(.borderedProminent).disabled(sc.building)
                            Button("취소", role: .cancel) { s.cancelScan() }.disabled(sc.building)
                        }
                    }
                } else {
                    Button { s.startScan() } label: { Label("공간 스캔하기", systemImage: "viewfinder") }
                }
            } else {
                Text("'팸들과 함께하기'를 켠 뒤에 스캔할 수 있어요").font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                let r = WalkStore.sharedSpaces()
                asList = r.list; asNote = r.note; showAS = true
            } label: { Label("어나더 스페이스에서 가져오기", systemImage: "square.and.arrow.down") }
            if showAS {
                if let n = asNote { Text(n).font(.footnote).foregroundStyle(.secondary) }
                ForEach(asList, id: \.id) { e in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(e.name)
                            Text("방 \(e.rooms)개 · " + (e.furniture ? "가구 있음" : "가구 없음 (어나더 스페이스에서 한 번 탐험하면 생김)")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("가져오기") { Task { model.notice = await store.importAS(e); showAS = false } }
                            .buttonStyle(.bordered)
                    }
                }
            }
            if let b = store.busy { Text(b).font(.footnote) }
            ForEach(store.list) { e in
                HStack(spacing: 12) {
                    Button { store.selected = e.id } label: {
                        Image(systemName: store.selected == e.id ? "checkmark.circle.fill" : "circle").font(.title3)
                    }.buttonStyle(.borderless)
                    VStack(alignment: .leading, spacing: 2) {
                        if renameId == e.id {
                            TextField("이름", text: $renameText).onSubmit { store.rename(e.id, renameText); renameId = nil }
                        } else {
                            Text(e.name).font(.headline)
                        }
                        Text((e.source == "scan" ? "직접 스캔" : "어나더 스페이스") + String(format: " · %.1fm²", e.area) + (e.furniture ? " · 가구" : "") + " · " + Date(timeIntervalSince1970: e.at).formatted(date: .numeric, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { if renameId == e.id { store.rename(e.id, renameText); renameId = nil } else { renameId = e.id; renameText = e.name } } label: {
                        Image(systemName: renameId == e.id ? "checkmark" : "pencil")
                    }.buttonStyle(.borderless)
                    Button(role: .destructive) { askDelete = e } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).padding(.leading, 18)
                        .disabled((model.session?.walkPid != nil || model.session?.explorePid != nil) && store.selected == e.id)
                }
            }
            if store.list.isEmpty { Text("저장된 산책 공간이 없어요").foregroundStyle(.secondary) }
        } header: {
            Text("산책 및 탐험 공간")
        } footer: {
            Text("가상 산책과 고양이 탐험은 체크한 공간의 바닥·벽·가구에 맞춰 만들어요. 가구를 옮겼으면 다시 스캔해 주세요.")
        }
        .confirmationDialog(askDelete.map { "'\($0.name)' 공간을 지울까요?" } ?? "", isPresented: Binding(get: { askDelete != nil }, set: { if !$0 { askDelete = nil } }), titleVisibility: .visible) {
            Button("지우기", role: .destructive) {
                if let e = askDelete { if let s = model.session { s.deleteWalkSpace(e.id) } else { store.delete(e.id) } }
                askDelete = nil
            }
            Button("취소", role: .cancel) { askDelete = nil }
        }
    }
}

/// 팸 카드의 산책·탐험·장소 바꾸기 버튼 크기 (0.13.72): 글(산책/산책 끝/장소 바꾸기)에 따라 버튼 크기가 달라져 줄이 흔들렸음 → 모두 같은 크기
enum PetCardBtn { static let w: CGFloat = 150, h: CGFloat = 40 }

/// 아직 못 하는 산책·탐험 버튼 (0.14.30, 형선님 3번): '팸들과 함께하기' 전의 꺼진 버튼과 똑같은 모양(꺼진 시스템 버튼).
/// 전엔 너무 어리거나 하네스가 없을 때 버튼 틀 없이 흐린 글자만 있어, 함께하기 전 꺼진 버튼과 모양이 달랐음. 까닭은 버튼 아래 글로만
struct OffCardBtn: View {
    let title: String
    let icon: String
    var body: some View {
        Button {} label: {
            Label(title, systemImage: icon).frame(width: PetCardBtn.w, height: PetCardBtn.h)
        }
        .disabled(true)
    }
}

/// 산책·탐험 중 알림 점 (0.13.72): 버튼 아래에 글('위치를 가져오는 중…' 등)이 나타났다 사라지며 카드 줄이 흔들렸음 →
/// 버튼 앞 고정 자리의 작은 위치 아이콘으로 (알릴 게 없으면 투명 — 자리는 그대로). 아이콘을 바라보면 내용이 뜸
struct NoteDot: View {
    let note: String?
    var body: some View {
        Image(systemName: "location.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .symbolEffect(.pulse, isActive: note != nil)
            .opacity(note == nil ? 0 : 1)
            .frame(width: 18)
            .help(note ?? "")
            .accessibilityLabel(note ?? "")
    }
}

/// 산책 장소 메뉴 (0.13.26): 따로 떼어 낸 뷰 — 입력(팸·지금 장소·흐림)이 그대로면 다시 그리지 않음.
/// 예전엔 팸 카드 안에 있어, 게이지가 0.5초마다 바뀌어 카드가 다시 그려질 때마다 열린 메뉴도 새로 만들어져 깜빡였음
struct WalkMenu: View, Equatable {
    let pid: String
    let current: WalkPlace?          // 산책 중이면 지금 장소 (장소 바꾸기), 아니면 nil (산책 시작)
    let off: Bool
    private var model: AppModel { AppModel.shared }
    nonisolated static func == (a: WalkMenu, b: WalkMenu) -> Bool { a.pid == b.pid && a.current == b.current && a.off == b.off }

    var body: some View {
        Menu {
            ForEach(WalkPlace.dogPlaces.filter { $0 != current }) { pl in
                Button {
                    if current != nil {
                        if let n = model.session?.switchWalk(to: pl) { model.notice = n }
                    } else {
                        guard let s = model.session else { model.notice = "먼저 '팸들과 함께하기'를 눌러 주세요"; return }
                        if let n = s.startWalk(pid, place: pl) { model.notice = n }
                    }
                } label: {
                    Text(pl.title)
                    Text(pl.note)
                    Image(systemName: pl.icon)
                }
            }
        } label: {
            if current != nil { Label("장소 바꾸기", systemImage: "arrow.triangle.2.circlepath").frame(width: PetCardBtn.w, height: PetCardBtn.h) }
            else { Label("산책", systemImage: "figure.walk").frame(width: PetCardBtn.w, height: PetCardBtn.h) }
        }
        .disabled(off)
    }
}
