import SwiftUI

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
/// 입양할 수 있는 팸들을 모아 보여 줌. 같은 종류도 여러 번 입양할 수 있음 (이름·성별·나이가 다른 새 팸)
struct AdoptTab: View {
    @State private var name = ""
    @State private var male = false
    @State private var pick = Breeds.all[0].id
    private var model: AppModel { AppModel.shared }

    var body: some View {
        let b = Breeds.of(pick)
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text("보금자리").font(.extraLargeTitle)
                    Text(model.family.pets.isEmpty ? "가족을 기다리는 팸들이에요"
                         : (model.family.full ? "우리 집 팸 \(model.family.pets.count) · 지금은 \(Sim.maxPets)마리까지 함께 키울 수 있어요"
                            : "우리 집 팸 \(model.family.pets.count) · 새 가족을 더 맞이할 수 있어요 (\(Sim.maxPets)마리까지)"))
                        .font(.title3).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 16)], spacing: 16) {
                    ForEach(Breeds.all) { x in
                        Button { pick = x.id } label: {
                            VStack(spacing: 10) {
                                Image(systemName: x.icon).font(.system(size: 54))
                                Text(x.name).font(.title3.weight(.semibold))
                                Text(x.note).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 230, height: 170)
                            .background(.white.opacity(pick == x.id ? 0.22 : 0.08), in: RoundedRectangle(cornerRadius: 24))
                            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(pick == x.id ? 0.55 : 0), lineWidth: 1.5))
                            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 24))
                            .hoverEffect(.highlight)
                            .hoverEffect(isEnabled: true) { e, on, _ in e.scaleEffect(on ? 1.04 : 1) }      // 고리·재주 단추와 같은 바라보기 효과
                        }
                        .buttonStyle(RingPress())
                    }
                }
                .frame(maxWidth: 760)
                Text(b.about).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 620)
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
                    Text("\(b.name) 입양하기").font(.title3.weight(.semibold)).padding(.horizontal, 36).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.family.full)
                Text("입양할 때마다 가족 지갑에 \(Sim.startPoints)P와 이 팸 이름이 붙은 물그릇·담요가 들어와요").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(36)
            .frame(maxWidth: .infinity)
        }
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
                Text(p.breed.name + " · " + p.stageTitle).font(.callout).padding(.horizontal, 10).padding(.vertical, 3).background(.white.opacity(0.12), in: Capsule())
                if p.asleep { Label("자는 중", systemImage: "zzz").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Text("함께한 지 \(days)일").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, age / p.maxAge))
            HStack(spacing: 14) {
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
                // 산책 (0.13.8): 고양이는 산책하지 않음(따로 구상 중). '팸들과 함께하기'로 팸들이 나와 있을 때만 누를 수 있고, 다른 팸이 산책 중이면 끝난 뒤에
                if p.breed.kind == .dog && p.has("leash") && age >= 70 {
                    VStack(spacing: 4) {
                        if walkingMe {
                            Button {
                                model.session?.endWalk()
                            } label: {
                                Label("산책 끝", systemImage: "figure.walk").frame(minWidth: 110, minHeight: 40)
                            }
                            // 산책을 끝내지 않고 다른 장소로 (0.13.8)
                            Menu {
                                ForEach(WalkPlace.allCases.filter { $0 != model.session?.walkPlace }) { pl in
                                    Button {
                                        if let n = model.session?.switchWalk(to: pl) { model.notice = n }
                                    } label: {
                                        Label(pl.title + " — " + pl.note, systemImage: pl.icon)
                                    }
                                }
                            } label: {
                                Label("장소 바꾸기", systemImage: "arrow.triangle.2.circlepath").frame(minWidth: 110, minHeight: 34)
                            }
                        } else {
                            // 어디를 산책할지 (0.13.0): 현실 / 집 앞 / 공원 / 바닷가
                            Menu {
                                ForEach(WalkPlace.allCases) { pl in
                                    Button {
                                        guard let s = model.session else { model.notice = "먼저 '팸들과 함께하기'를 눌러 주세요"; return }
                                        if let n = s.startWalk(p.id, place: pl) { model.notice = n }
                                    } label: {
                                        Label(pl.title + " — " + pl.note, systemImage: pl.icon)
                                    }
                                }
                            } label: {
                                Label("산책", systemImage: "figure.walk").frame(minWidth: 110, minHeight: 40)
                            }
                            .disabled(walkBlock(p) != nil)          // 못 할 땐 흐리게만 (설명 글로 줄이 길어지지 않게)
                        }
                        if walkingMe, let n = model.session?.walkNote { Text(n).font(.caption).foregroundStyle(.orange).frame(maxWidth: 220) }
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
                        HStack(spacing: 14) {
                            Image(systemName: it.icon).font(.title2).frame(width: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(it.name + (it.permanent ? "" : " \(it.qty)\(it.unit)")).font(.headline)
                                    ScopeBadge(it)
                                }
                                Text(it.note).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if it.personal {
                                // 팸마다: 이미 있으면 '있음', 없으면 그 팸 이름으로 사기.
                                // 0.12.2: 팸마다 자리를 정해 두고(가족 순서), 그 물건을 못 쓰는 팸 자리는 비워 둠 — 줄마다 같은 팸이 같은 칸에
                                ForEach(fam.pets, id: \.id) { p in
                                    Group {
                                        if it.fits(p) {
                                            let have = fam.home.has(Own.key(it.id, p.key))
                                            Button { model.buy(it, for: p.key) } label: { Text(have ? "\(p.name) 있음" : "\(p.name) \(it.price)").lineLimit(1).frame(width: 112) }
                                                .disabled(!model.canBuy(it, for: p.key))
                                        } else { Color.clear.frame(height: 1) }
                                    }
                                    .frame(width: 150)
                                }
                            } else {
                                if fam.home.count(it.id) > 0 {
                                    Text(it.permanent ? "있음" : "\(fam.home.count(it.id))\(it.unit)").font(.callout).foregroundStyle(.secondary)
                                }
                                Button { model.buy(it) } label: { Text("\(it.price)").frame(width: 70) }
                                    .disabled(!model.canBuy(it) || who.isEmpty)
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
    private static let instant: Set<String> = ["vaccine", "checkup", "joint", "wipes", "toothpaste", "heartworm", "probiotic", "deworm"]
    private static let handy: Set<String> = ["bottle", "brush", "treat", "dental", "shampoo", "wand"]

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
                    ForEach(own) { it in
                        let (a, b) = buttons(it.id, it)
                        row(it.icon, it.name, it.permanent ? "" : "\(h.count(it.id))\(it.unit)", it, a, b)
                    }
                    // 물병: 물은 공짜라 보관함 물건이 아니지만 꺼내고 넣을 수 있어야 함 — 사료 바로 아래
                    if jug {
                        let out = model.session?.isOut("jug") == true
                        row("waterbottle.fill", "물병", "", nil, out ? nil : take("jug", true), out ? put("jug") : nil)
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
        if StorageTab.instant.contains(it.id) { return (nil, nil) }          // 바로 쓰는 것은 줄 아래 팸 이름 단추로
        if it.id == "leash" || Catalog.isFormula(it.id) { return (nil, nil) }
        if it.id == "litter" {
            // 고양이 모래: 모래 봉지를 손 앞에 꺼냄(화장실 위에서 기울여 부음) / 꺼낸 봉지를 넣음 (0.12.0)
            let out = s?.isOut("litterbag") == true
            return (out ? nil : take("litter", h.count("litter") > 0), out ? put("litter") : nil)
        }
        if it.cat == .food && !Catalog.isTreat(it.id) {
            // 사료: 사료 봉지를 손 앞에 꺼냄 / 꺼낸 봉지를 넣음
            let out = s?.isOut("foodbag") == true
            return (out ? nil : take(key, h.count(key) > 0), out ? put(key) : nil)
        }
        if it.id == "pad" {
            // 패드: 새 한 장을 손 앞에 꺼냄 / 깔린 패드(와 손에 든 패드)를 걷어 넣음
            let held = s?.isOut("padsheet") == true
            let out = s?.isOut("pad") == true || held
            return (take("pad", h.count("pad") > 0 && !held), out ? put("pad") : nil)
        }
        if it.id == "bag" {
            let out = s?.isOut("bag") == true
            return (out ? nil : take("bag", h.count("bag") > 0), out ? put("bag") : nil)
        }
        if Catalog.placeable.contains(it.id) || StorageTab.handy.contains(Catalog.base(it.id)) {
            let out = s?.isOut(key) == true
            return (out ? nil : take(key, true), out ? put(key) : nil)
        }
        return (nil, nil)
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
            // 건강 관리(접종·약·물티슈 등, 0.13.9): 누구 몫으로 꺼낼지 팸 이름 단추 — 손에 들고 그 팸에게 직접 씀 (다른 팸에겐 효과 없음).
            // 꺼내 둔 팸은 '넣기'(쓰지 않았으면 보관함으로). 예전엔 메뉴에서 바로 적용되어 아무 움직임도 없었음
            if let it, StorageTab.instant.contains(it.id) {
                HStack(spacing: 8) {
                    Text("꺼내기").font(.callout).foregroundStyle(.secondary).frame(width: 56)
                    // 팸마다 같은 칸 (못 쓰는 팸은 빈칸) — 0.12.2
                    ForEach(model.family.pets, id: \.id) { p in
                        let key = Own.key(it.id, p.key)
                        let out = model.session?.isOut(key) == true
                        Group {
                            if it.fits(p) {
                                Button { out ? model.putBack(key) : model.takeOut(key) } label: {
                                    Text(out ? "\(p.name) 넣기" : p.name).lineLimit(1).frame(width: 96)
                                }
                                .disabled(!out && model.family.home.count(it.id) == 0)
                            } else { Color.clear.frame(height: 1) }
                        }
                        .frame(width: 130)
                    }
                    Spacer()
                }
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
    static let all: [Info] = [
        Info(key: "sit", title: "앉아", from: 42, how: "서 있는 팸 코보다 조금 위(머리 바로 위)로 간식 → 앉아서 1초 있으면 간식"),
        Info(key: "down", title: "엎드려", from: 42, how: "간식을 팸 코앞 바닥 가까이로 내림 → 엎드려서 1초 있으면 간식"),
        Info(key: "roll", title: "굴러", from: 42, how: "엎드린 팸 머리 옆에서 간식을 어깨 쪽으로 → 구르면 간식 (엎드려를 25% 익힌 뒤)"),
        Info(key: "paw", title: "손", from: 56, how: "간식은 한 손에 들고, 앉은 팸 가슴 앞에 다른 빈 손바닥을 낮게 → 앞발을 올리면 간식"),
        Info(key: "speak", title: "짖어", from: 56, how: "간식을 팸 머리 위가 아닌 내 얼굴·어깨 앞으로 번쩍 들고 기다림 → 앉아 올려다보다 짖으면 6초 안에 내려서 간식"),
        Info(key: "crawl", title: "기어", from: 90, how: "엎드린 팸 코앞 바닥에 간식을 대고 바닥을 따라 천천히 앞으로 끌면 → 엎드린 채 배를 끌며 따라옴, 4초 안에 간식 (엎드려를 25% 익힌 뒤)"),
        Info(key: "spin", title: "돌아", from: 90, how: "선 팸 코 높이에서 간식으로 머리 둘레에 원을 그림(앉아서 손 닿는 만큼) → 따라 한 바퀴 돌면 간식"),
        Info(key: "beg", title: "애교", from: 120, how: "앉은 팸 머리 위로 간식을 조금 더 높게 → 앞발을 들고 1초 있으면 간식"),
        Info(key: "hind", title: "일어서", from: 150, how: "팸 바로 위, 머리보다 훨씬 높게 → 뒷발로 서면 간식 (노견은 안 함)"),
    ]
    /// 고양이가 배우는 재주 (0.12.0, 0.12.3 코 → 하이파이브): 앉아·손·하이파이브·야옹·돌아·일어서 — 엎드려·굴러·애교는 고양이에게 억지스러워 뺌
    static let cat: [Info] = [
        Info(key: "sit", title: "앉아", from: 42, how: "서 있는 고양이 코보다 조금 위(머리 바로 위)로 간식 → 앉아서 1초 있으면 간식"),
        Info(key: "paw", title: "손", from: 56, how: "간식은 한 손에 들고, 앉은 팸 가슴 앞에 다른 빈 손바닥을 낮게 → 앞발을 올리면 간식"),
        Info(key: "five", title: "하이파이브", from: 56, how: "앉은 고양이 코보다 한 뼘쯤 위·코앞에 간식을 가만히 1초 → 앞발을 높이 들어 톡 치면 간식"),
        Info(key: "speak", title: "야옹", from: 56, how: "간식을 고양이 머리 위가 아닌 내 얼굴·어깨 앞으로 번쩍 들고 기다림 → 앉아 올려다보다 야옹 하면 6초 안에 내려서 간식"),
        Info(key: "spin", title: "돌아", from: 90, how: "선 팸 코 높이에서 간식으로 머리 둘레에 원을 그림(앉아서 손 닿는 만큼) → 따라 한 바퀴 돌면 간식"),
        Info(key: "hind", title: "일어서", from: 150, how: "팸 바로 위, 머리보다 훨씬 높게 → 뒷발로 서면 간식 (노묘는 안 함)"),
    ]
    static func list(_ k: Kind) -> [Info] { k == .cat ? cat : all }

    static func ageText(_ d: Double) -> String { d < 60 ? "생후 \(Int(d / 7))주" : "생후 \(Int((d / 30.4).rounded()))개월" }

    var body: some View {
        let age = pet.age()
        VStack(alignment: .leading, spacing: 10) {
            Text("재주").font(.callout).foregroundStyle(.secondary)
            // 0.12.2: 모든 단추를 같은 크기·두 줄(위 재주 이름, 아래 익힌 정도)·가운데 정렬로. 아직 % 가 없으면 아래 줄은 비워 둠
            // (0.12.1 까지: % 가 붙은 것만 길어지거나 두 줄로 넘어가 줄이 들쭉날쭉했음)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 10)], alignment: .center, spacing: 10) {
                ForEach(TrickChips.list(pet.breed.kind), id: \.key) { t in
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
            if let k = sel, let t = TrickChips.list(pet.breed.kind).first(where: { $0.key == k }) {
                let open = age >= t.from && !(t.key == "hind" && Stage.of(age, pet.breed.kind) == .senior)
                Text((open ? "" : "\(TrickChips.ageText(t.from))부터 · ") + t.how + " · 할 때 말을 하고 15초 안에 간식을 주면 그 말도 배워요")
                    .font(.footnote).foregroundStyle(.secondary)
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
                Text("이름을 넣어 말하면 그 팸, 이름 없이 말하면 바라보는 팸(그 말을 알 때) 또는 그 말을 아는 팸 모두가 해요").font(.footnote).foregroundStyle(.secondary)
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
        .confirmationDialog(askRemove.map { "\($0.name)\(Josa.wa($0.name)) 헤어질까요? 입양 때 함께 온 \(Sim.startPoints)P와 물그릇·담요는 사라지고, 따로 산 \($0.name) 물건은 '\($0.breed.name)' 몫으로 보관함에 남아 다음에 \($0.breed.name)\(Josa.eul($0.breed.name)) 입양하면 그 팸이 물려받아요. 다른 팸들은 그대로예요." } ?? "",
                            isPresented: Binding(get: { askRemove != nil }, set: { if !$0 { askRemove = nil } }), titleVisibility: .visible) {
            Button("헤어지기", role: .destructive) { if let p = askRemove { model.remove(p.id) }; askRemove = nil }
            Button("취소", role: .cancel) { askRemove = nil }
        }
        .padding(24)
    }
}

/// 설정 > 산책 공간 (0.13.0): 공간 스캔하기 · 어나더 스페이스에서 가져오기 · 저장된 공간 (산책에 쓸 공간 고르기·이름 바꾸기·지우기)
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
                        Text("스캔 중 — 집 안의 걸을 수 있는 곳을 천천히 걸으며 바닥과 벽을 둘러봐 주세요. 본 바닥은 초록 칸으로 보여요.").font(.callout)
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
                Text("공간 스캔은 '팸들과 함께하기'를 켠 뒤에 할 수 있어요").font(.footnote).foregroundStyle(.secondary)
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
                        .disabled(model.session?.walkPid != nil && store.selected == e.id)
                }
            }
            if store.list.isEmpty { Text("저장된 산책 공간이 없어요").foregroundStyle(.secondary) }
        } header: {
            Text("산책 공간")
        } footer: {
            Text("가상 산책(집 앞·공원·바닷가)은 체크한 공간의 바닥·벽·가구 자리에 맞춰 환경을 만들어요. 가구를 옮겼으면 다시 스캔해 주세요.")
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
