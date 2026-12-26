import SwiftUI
import RealityKit

/// 아이폰 화면: 지금의 팸(손가락으로 돌려 보는 3D) + 하고 있는 일 + 상태 + 다음 알림. 보기만 하는 화면
struct PhoneView: View {
    private var m: PhoneModel { PhoneModel.shared }
    /// 넘겨 보기 (0.13.44): 무대 셋을 돌려 씀 — 가운데(지금 팸)·왼쪽(앞 팸)·오른쪽(다음 팸). 0.14.60: 3D 화면은 하나 (PetScene)
    @State private var scene3 = PetScene()
    private var stages: [DogStage] { scene3.stages }
    @State private var base = 0
    /// 페이지 자리 (0.14.60): 손가락을 따라 바뀌는 값은 여기 — 페이지를 옮기는 곳(PageShift)만 이것을 읽어, 미는 동안 화면 전체를 다시 셈하지 않음
    @State private var pager = Pager()
    /// 손가락이 페이지를 잡고 있는지 — 시스템이 끌기를 거둬 가면(전화·알림 센터) 놓은 것으로 치고 제자리로
    @GestureState private var held = false
    private var bodies: DogBodies { DogBodies.shared }
    @State private var info: (key: String, text: String)?
    @State private var settings = false
    @State private var inviteNote: String?

    private let ground = Color(red: 0.105, green: 0.110, blue: 0.120)
    private let card = Color.white.opacity(0.06)

    var body: some View {
        // 0.13.9: 스크롤 없이 한 화면 — 위: 팸 이름들 + 오른쪽 설정, 가운데: 3D 팸(남는 높이 전부), 아래: 상태 고리.
        // 고리를 눌러 나오는 글·건강 관리 알림은 새 자리를 차지하지 않고 3D 위 아래쪽에 겹쳐 보임. 알림 설정·버전은 설정 화면으로
        let _ = PagerProbe.body()
        ZStack {
            ground.ignoresSafeArea()
            VStack(spacing: 12) {
                topBar
                if m.pet != nil {
                    pagerView
                } else {
                    emptyCard
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $settings) { settingsSheet }
        .sheet(isPresented: Binding(get: { m.showSitter }, set: { m.showSitter = $0 })) {
            SitterView().presentationDetents([.medium, .large])
        }
        .task {
            // 열어 둔 동안 1분마다 새로 (시간이 흐르면 상태도 바뀜)
            while !Task.isCancelled {
                await m.update()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .task {
            // '지금 함께 있어요' 같은 표시가 오래된 채 남지 않게 15초마다 다시 그림
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                m.clock = Date().timeIntervalSince1970
            }
        }
        .onChange(of: m.pet) { _, _ in refreshStages() }
        .onChange(of: m.pets.map(\.id)) { _, _ in refreshStages() }
        .onChange(of: held) { _, h in
            guard !h else { return }
            DispatchQueue.main.async { if pager.dragging, !held { release(0, 0) } }
        }
        .onChange(of: bodies.ready.count) { _, _ in refreshStages() }      // 뒤에서 몸을 다 지었을 때
        .onChange(of: m.clock) { _, _ in refreshStages() }                  // 하는 일이 시간 따라 바뀔 때
    }

    // MARK: 위 줄: 팸 이름들(둘 이상일 때) + 오른쪽 설정
    private var topBar: some View {
        // 0.14.19: 팸 이름표는 늘 한 줄 — 넘치면 좌우로 밀어 봄(이름표 크기 그대로). 0.14.17 의 두 줄 넘김은 형선님이 되돌림
        // ('우측으로 안 보여도 이어져 있어야지', 아이폰 앱 관례). 설정은 오른쪽 그대로
        HStack(spacing: 8) {
            if let p = m.pet, m.pets.count > 1 { petRow(p.id) } else { Spacer(minLength: 0) }
            // 0.14.32 펫시터 (설정 옆, 같은 크기). 패드·모래가 다 찼으면 작은 점. 이름표 줄은 남는 폭에서 좌우로 밀어 봄(0.14.19 그대로)
            if m.pet != nil {
                Button { m.showSitter = true } label: {
                    Image(systemName: "figure.wave").font(.title3).foregroundStyle(.secondary)
                        .frame(width: 40, height: 40).background(.white.opacity(0.07), in: Circle())
                        .overlay(alignment: .topTrailing) {
                            if sitterDue { Circle().fill(.orange).frame(width: 10, height: 10).offset(x: -3, y: 3) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("펫시터")
            }
            Button { settings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 40, height: 40).background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 44)
    }

    /// 펫시터에게 부탁할 일이 있는지 (보이는 서비스 중 다 찬 것)
    private var sitterDue: Bool {
        Sitter.services.contains { s in (s.kind.map { m.kinds.contains($0) } ?? true) && Sitter.due(s, m.home) }
    }

    // MARK: 넘겨 보기 (0.13.44)
    // 팸이 둘 이상이면 좌우로 밀어 다음·앞 팸으로 — 끝없이 돎(마지막 다음은 처음). 미는 동안 옆 팸 페이지가 함께 따라 들어옴.
    // 미는 곳: 아래 상태 고리 칸·3D 화면 양쪽 가장자리(28pt). 3D 화면 가운데의 한 손가락 끌기는 지금처럼 팸 돌려 보기,
    // 고리 누르기는 그대로 (10pt 넘게 옆으로 밀 때만 넘김)
    // 0.13.45: ① 끌기 거리를 '같이 움직이는 페이지' 안의 좌표로 재서, 페이지가 손을 따라 움직일 때마다 거리가 줄었다 늘었다
    //   → 천천히 밀면 화면이 떨리고 반대쪽으로 넘어가기도 했음 → 화면 전체(global) 좌표로 잼.
    // ② 고리(버튼) 위에서 밀기 시작하면 손을 뗄 때 버튼이 눌린 것으로 쳤음 → 넘기기 끌기가 버튼보다 먼저(highPriority),
    //   넘긴 직후 0.35초는 고리 누르기를 받지 않음. 위 이름 줄은 이름이 많으면 옆으로 밀려 움직이는 줄이라 넘기기에서 뺌
    private var multi: Bool { m.pets.count > 1 }
    /// 지금 팸 기준 k 칸 옆 팸 (−1 앞 · 0 지금 · 1 다음, 끝없이 돎)
    private func petAt(_ k: Int) -> PetState? {
        guard let cur = m.pet, let i = m.pets.firstIndex(where: { $0.id == cur.id }) else { return m.pet }
        let n = m.pets.count
        return m.pets[((i + k) % n + n) % n]
    }
    /// 쓰는 무대 수: 팸 하나면 하나, 둘이면 둘(왼쪽으로 밀든 오른쪽으로 밀든 같은 팸이라 하나로), 그보다 많으면 셋
    private var stageN: Int { max(1, min(3, m.pets.count)) }
    /// 무대 si 가 지금 몇 칸 옆을 맡는지 (−1·0·1)
    private func slot(_ si: Int) -> Int { let n = stageN, k = ((si - base) % n + n) % n; return k == 2 ? -1 : k }

    /// 무대마다 맡을 팸을 맞춤. 넘기는 동안에는 미루었다가 멈춘 뒤에 (0.14.60)
    private func refreshStages() {
        guard !pager.moving else { pager.stale = true; return }
        arrange()
    }
    private func arrange() {
        let t0 = PagerProbe.now
        defer { PagerProbe.span("refresh", t0) }
        pager.stale = false
        guard let cur = m.pet else { return }
        let n = stageN
        // 이름표로 고른 팸이 이미 옆 무대에 있으면 그 무대를 가운데로 (다시 붙이지 않게)
        if base >= n || stages[base].petID != cur.id { base = (0..<n).first { stages[$0].petID == cur.id } ?? base % n }
        for si in 0..<3 where si >= n { stages[si].drop(); stages[si].focus(false, live: false) }
        aim()
        for si in 0..<n {
            let k = slot(si)
            stages[si].focus(k == 0 || (pager.moving && k == pager.side(n)), live: k == 0)
            if let p = petAt(k) { stages[si].show(p, m.doing(of: p)) }
        }
        // 몸을 미리 지을 차례: 지금 팸 → 다음 → 앞 → 그다음…
        let c = m.pets.count
        var order: [Int] = [0]
        for d in 1..<max(2, c) { order += [d, -d] }
        var list: [(pet: PetState, doing: Doing)] = []
        for k in order { if let p = petAt(k), !list.contains(where: { $0.pet.id == p.id }) { list.append((pet: p, doing: m.doing(of: p))) } }
        bodies.order(list)
    }

    private struct Page: Identifiable { let id: Int, k: Int, pet: PetState }
    private var pages: [Page] { (0..<stageN).compactMap { si in petAt(slot(si)).map { Page(id: si, k: slot(si), pet: $0) } } }

    private var pagerView: some View {
        let ps = pages, two = stageN == 2
        return VStack(spacing: 12) {
            GeometryReader { geo in
                stageArea(ps, two)
                    .onAppear { fit(geo.size); refreshStages() }
                    .onChange(of: geo.size) { _, z in fit(z) }
            }
            ZStack {
                ForEach(ps) { q in
                    needsCard(q.pet, current: q.k == 0)
                        .modifier(PageShift(pager: pager, k: q.k, two: two))
                        .allowsHitTesting(q.k == 0).accessibilityHidden(q.k != 0)
                }
            }
        }
    }
    private func fit(_ z: CGSize) { pager.w = z.width + 16; scene3.height = z.height }

    // MARK: 지금 모습 — 페이지마다: 바탕 카드와 글. 3D 는 그 사이에 하나 (카드 자리만큼만 보임)
    private func stageArea(_ ps: [Page], _ two: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let sc = scene3, pg = pager
        return ZStack {
            ForEach(ps) { q in
                shape.fill(LinearGradient(colors: [Color(red: 0.30, green: 0.27, blue: 0.25), Color(red: 0.16, green: 0.15, blue: 0.15)],
                                          startPoint: .top, endPoint: .bottom))
                    .modifier(PageShift(pager: pager, k: q.k, two: two))
            }
            RealityView { content in
                content.camera = .virtual                       // 카메라 화면(AR)이 아니라 화면 안의 무대
                content.add(sc.root)
                sc.sub = content.subscribe(to: SceneEvents.Update.self) { e in sc.tick(Float(e.deltaTime), pg) }
            }
            .padding(.horizontal, -16)                          // 미는 동안 화면 끝까지
            .mask {
                ZStack { ForEach(ps) { q in shape.modifier(PageShift(pager: pager, k: q.k, two: two)) } }
            }
            .contentShape(Rectangle())
            // 한 손가락으로 돌리고, 두 손가락으로 당겨 보기
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { sc.front.drag($0.translation.width, $0.translation.height) }
                .onEnded { _ in sc.front.dragEnd() })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { sc.front.pinch($0.magnification) }
                .onEnded { _ in sc.front.pinchEnd() })
            // 톡 건드리면 지금 상태에 맞게 작게 반응 (소리와 함께)
            .simultaneousGesture(SpatialTapGesture().onEnded { _ in sc.front.poke() })
            ForEach(ps) { q in
                stageText(q.pet, current: q.k == 0)
                    .modifier(PageShift(pager: pager, k: q.k, two: two))
                    .allowsHitTesting(false).accessibilityHidden(q.k != 0)
            }
            if multi {
                // 양쪽 가장자리: 밀어 넘기기 (가운데는 돌려 보기)
                HStack {
                    Color.clear.frame(width: 28).contentShape(Rectangle()).gesture(pageDrag)
                    Spacer()
                    Color.clear.frame(width: 28).contentShape(Rectangle()).gesture(pageDrag)
                }
            }
        }
    }

    // 0.14.60: 손가락이 간 만큼 그대로 페이지가 움직이고(1:1), 놓으면 그 빠르기를 이어받아 자리에 섬. 서기 전에 다시 밀어도 지금 자리에서 이어짐.
    //   팸은 놓는 순간 바로 바뀌고(이름표·고리), 다음다음 팸을 무대에 올리는 일은 멈춘 뒤에 함
    private var pageDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($held) { _, s, _ in s = true }
            .onChanged { v in
                guard multi, abs(v.translation.width) > abs(v.translation.height) * 1.2 || pager.dragging else { return }
                PagerProbe.drag(v.translation.width)
                if !pager.dragging {
                    if pager.stale { pager.stop(); arrange() }              // 앞서 넘긴 뒤 미뤄 둔 것
                    pager.begin()
                    bodies.hold = true
                    if info != nil { info = nil }
                }
                pager.drag(v.translation.width)
                wakeSide()
            }
            .onEnded { v in
                guard pager.dragging else { return }
                let W = pager.w, dx = v.translation.width, vx = v.velocity.width
                // 충분히 밀었거나 빠르게 튕겼으면 넘김. 놓기 직전에 반대로 튕겼으면 제자리
                let go = abs(dx) > W * 0.22 ? vx * dx > -350 * abs(dx) : vx * dx > 350 * abs(dx)
                release(go && dx != 0 ? (dx < 0 ? 1 : -1) : 0, vx)
            }
    }
    /// 손을 놓음: dir 쪽 팸으로 (0 = 제자리)
    private func release(_ dir: Int, _ vx: CGFloat) {
        PagerProbe.mark("release")
        let W = pager.w
        if dir != 0, let next = petAt(dir) {
            let n = stageN
            stages[base].focus(true, live: false)
            base = ((base + (n == 2 ? 1 : dir)) % n + n) % n
            pager.x = max(-W, min(W, pager.x + CGFloat(dir) * W))
            stages[base].focus(true, live: true)
            aim()
            m.sel = next.id
        }
        pager.settle(velocity: vx) {
            PagerProbe.mark("done \(dir)")
            bodies.hold = false
            arrange()
        }
        pager.stale = true
    }
    /// 미는 쪽 옆 무대만 켬
    private func wakeSide() {
        aim()
        for si in 0..<stageN where slot(si) != 0 { stages[si].focus(stages[si] === scene3.beside, live: false) }
    }
    /// 3D 화면에 가운데 팸과 드러나는 옆 팸을 알림
    private func aim() {
        let n = stageN, s = pager.side(n)
        scene3.front = stages[base]
        scene3.beside = s == 0 ? nil : (0..<n).first { slot($0) == s }.map { stages[$0] }
    }

    // MARK: 우리 집 팸들 (0.10.15): 둘 이상이면 위에 이름 줄 — 누르면 그 팸을 봄 (알림은 모든 팸 것)
    // 0.14.19: 한 줄 좌우 스크롤. 고른 팸 이름표는 늘 보이게 밀어 줌(처음 열 때·바꿀 때), 오른쪽 끝은 살짝 흐리게 해 뒤에 더 있음을 알림.
    // 끝까지 밀면 마지막 이름표가 흐린 곳을 벗어나도록 오른쪽 여백. (0.14.16 까지: 한 줄이었지만 고른 이름표가 가려져도 그대로였고 끝이 딱 잘림)
    private func petRow(_ sel: String) -> some View {
        // 0.14.22: 줄 놓기는 공통 틀 PetStrip 으로 (비전 상점 살림 줄과 같은 틀) — 모습·스크롤·흐린 끝·고른 이름표 밀어 주기는 0.14.19 그대로
        PetStrip(m.pets, key: \.id, selected: sel) { q, _ in
            let on = q.id == sel
            Button {
                PagerProbe.mark("tag \(q.name)")
                info = nil
                pager.stop()
                pager.x = 0
                bodies.hold = false
                m.sel = q.id
                arrange()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: Breeds.of(q.species).icon).font(.footnote)
                    Text(q.name).font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.white.opacity(on ? 0.22 : 0.07), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(on ? 0.5 : 0), lineWidth: 1.2))
                .foregroundStyle(on ? Color.primary : Color.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func stageText(_ p: PetState, current: Bool) -> some View {
        let doing = m.doing(of: p)
        let info = current ? self.info : nil
        return ZStack {
            if bodies.ready[p.id] == nil { ProgressView().controlSize(.large).tint(.white) }      // 켜자마자 몸을 짓는 잠깐
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(p.name).font(.system(size: 32, weight: .bold))
                    Text(PetState.ageText(p.age())).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    PetTag(pet: p, font: .caption.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                Spacer()
                if let info {
                    // 고리를 눌러 본 글: 3D 아래쪽에 겹쳐 (자리를 새로 차지하지 않게). 다시 누르거나 글을 누르면 닫힘
                    Text(info.text).font(.subheadline).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity)
                } else {
                    HStack {
                        Label(doing.text(baby: p.age() < 21), systemImage: doing.icon)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.black.opacity(0.35), in: Capsule())
                        Spacer()
                        Image(systemName: "rotate.3d").font(.footnote).foregroundStyle(.white.opacity(0.4))
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 상태
    private func needsCard(_ p: PetState, current: Bool) -> some View {
        let items = needs(p)
        let shown = current ? self.info : nil
        return VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
                ForEach(0..<items.count, id: \.self) { i in
                    let k = NeedInfo.key(items[i].0)
                    Button {
                        // 고리를 누르면 그 욕구의 지금과 앞으로 (비전의 카드·메인 메뉴와 같은 글)
                        guard !pager.moving, Date().timeIntervalSince1970 - pager.endAt > 0.35 else { return }
                        if self.info?.key == k { self.info = nil } else { self.info = (k, NeedInfo.text(p, k)) }
                    } label: {
                        VStack(spacing: 5) {
                            // 건강 고리: 앓거나 챙길 때가 되면 점 표시 (빨강 = 앓음, 주황 = 챙길 때) — 누르면 무엇인지 나옴
                            Ring(icon: items[i].1, value: items[i].2, badge: PetNote.badge(p, k))
                                .overlay(Circle().stroke(.white.opacity(shown?.key == k ? 0.5 : 0), lineWidth: 2).padding(-4))
                            Text(items[i].0).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .background(card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .highPriorityGesture(pageDrag)
        .animation(.easeOut(duration: 0.2), value: shown?.key)
    }

    private func needs(_ p: PetState) -> [(String, String, Float)] {
        var out: [(String, String, Float)] = [("밥", "fork.knife", p.food)]
        if p.age() >= 21 { out.append(("물", "drop.fill", p.water)) }
        out.append(("기운", "moon.zzz.fill", p.energy))
        out.append(("배변", "toilet.fill", p.potty))
        if p.age() >= 21 { out.append(("놀이", "tennisball.fill", p.fun)) }
        out.append(("사랑", "heart.fill", p.love))
        out.append(("청결", "sparkles", p.clean))
        out.append(("건강", "cross.case.fill", p.health))
        return out
    }

    // MARK: 설정 (오른쪽 위 톱니) — 알림·소식·버전
    private var settingsSheet: some View {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return NavigationStack {
            Form {
                Section("알림") {
                    if m.allowed == false {
                        Button("알림 허용하기") { m.askPermission() }
                    }
                    Toggle("밤(23~7시)에도 알림", isOn: Binding(get: { m.night }, set: { m.night = $0 }))
                }
                // 가족 (0.13.37): 비전 프로가 한 대라도 가족이 각자 아이폰으로 소식·알림을 받게
                Section {
                    if m.source == .shared {
                        Label("가족이 나눠 준 팸 소식을 받고 있어요", systemImage: "person.2.fill")
                    } else if m.source == .own {
                        Button {
                            Task { inviteNote = await FamilyInvite.present() }
                        } label: { Label("가족 초대하기", systemImage: "person.badge.plus") }
                    }
                    if let n = inviteNote ?? m.shareNote { Text(n).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                } header: { Text("가족") } footer: {
                    if m.source == .own {
                        Text("가족의 아이폰에 어나더 팸을 설치하고 보낸 링크를 열면, 같은 팸 소식과 알림을 받아요. 가족은 보기만 해요")
                    } else if m.source == .none {
                        Text("가족에게 받은 초대 링크를 열면 그 팸 소식과 알림을 받아요")
                    }
                }
                Section {
                    if m.pet != nil { LabeledContent("비전 프로 소식", value: ago(m.seenAt)) }
                    Button("지금 새로 받기") { Task { await m.update() } }
                    LabeledContent("버전", value: "\(v) (\(b))")
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { settings = false } } }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }

    private var emptyCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "dog.fill").font(.system(size: 52)).foregroundStyle(.secondary)
            Text("비전 프로에서 가족을 맞이하면\n여기서 만날 수 있어요").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text(m.shareNote ?? "가족에게 받은 초대 링크를 열어도 돼요").font(.footnote).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 70)
        .background(card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func ago(_ t: Double) -> String {
        let s = Date().timeIntervalSince1970 - t
        if s < 90 { return "방금" }
        if s < 3600 { return "\(Int(s / 60))분 전" }
        if s < 86400 { return "\(Int(s / 3600))시간 전" }
        return "\(Int(s / 86400))일 전"
    }

}

/// 넘겨 보기의 페이지 자리와 움직임 (0.14.60)
@MainActor @Observable
final class Pager {
    /// 가운데에서 얼마나 옮겨 있는지 (pt)
    var x: CGFloat = 0
    @ObservationIgnored var w: CGFloat = 400
    @ObservationIgnored private(set) var dragging = false
    /// 끄는 중이거나 자리에 서는 중
    @ObservationIgnored var moving: Bool { dragging || link != nil }
    /// 멈춘 뒤 무대를 다시 맞춰야 함
    @ObservationIgnored var stale = false
    @ObservationIgnored private(set) var endAt: Double = 0
    @ObservationIgnored private var x0: CGFloat = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var done: (() -> Void)?
    @ObservationIgnored private var v: CGFloat = 0
    @ObservationIgnored private var last: Double = 0

    /// 지금 드러나는 옆 (−1 왼쪽 팸 · 1 오른쪽 팸 · 0 없음). 팸이 둘이면 늘 1
    func side(_ n: Int) -> Int { abs(x) < 0.5 || n < 2 ? 0 : (n == 2 || x < 0 ? 1 : -1) }

    func begin() { stop(); dragging = true; x0 = x }
    func drag(_ dx: CGFloat) { x = max(-w, min(w, x0 + dx)) }
    /// 움직임만 멈춤 (있던 자리 그대로)
    func stop() { link?.invalidate(); link = nil; done = nil }

    /// 놓은 빠르기를 이어받아 가운데(0)로 — 넘치지 않는 용수철 (약 0.3초)
    func settle(velocity: CGFloat, _ then: @escaping () -> Void) {
        dragging = false
        endAt = Date().timeIntervalSince1970
        // 가운데 쪽으로 가는 빠르기만 이어받음
        v = velocity * x < 0 ? max(-6000, min(6000, velocity)) : 0
        done = then
        last = 0
        let l = CADisplayLink(target: Step(self), selector: #selector(Step.tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func step(_ l: CADisplayLink) {
        let dt = last == 0 ? l.targetTimestamp - l.timestamp : l.timestamp - last
        last = l.timestamp
        // 임계 감쇠 용수철의 정확한 해 (화면 간격이 들쭉날쭉해도 같은 움직임)
        let o: CGFloat = 20, h = CGFloat(min(0.05, max(0.001, dt))), e = exp(-o * h), c = v + o * x
        let from = x
        var nx = (x + c * h) * e
        v = (v - o * c * h) * e
        if from * nx < 0 { nx = 0; v = 0 }                    // 가운데를 지나치지 않음
        if abs(nx) < 0.5, abs(v) < 40 {
            x = 0
            let f = done
            stop()
            f?()
        } else { x = nx }
    }

    private final class Step: NSObject {
        weak var p: Pager?
        init(_ p: Pager) { self.p = p }
        @objc func tick(_ l: CADisplayLink) {
            MainActor.assumeIsolated { if let p { p.step(l) } else { l.invalidate() } }
        }
    }
}

/// 페이지 조각 하나를 제자리로 (k = −1 왼쪽 · 0 가운데 · 1 오른쪽). 팸이 둘이면 옆 페이지 하나가 미는 쪽 반대편에서 들어옴
private struct PageShift: ViewModifier {
    let pager: Pager
    let k: Int
    let two: Bool
    func body(content: Content) -> some View {
        content.offset(x: CGFloat(two && k == 1 && pager.x > 0 ? -1 : k) * pager.w + pager.x)
    }
}

struct Ring: View {
    let icon: String
    let value: Float
    var badge: Color? = nil

    var body: some View {
        let v = CGFloat(min(1, max(0, value)))
        let col: Color = value < 0.25 ? .red : (value < 0.5 ? .orange : .green)
        ZStack {
            Circle().stroke(value < 0.25 ? Color.red.opacity(0.35) : .white.opacity(0.12), lineWidth: 5)
            Circle().trim(from: 0, to: v).stroke(col, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(value < 0.25 ? Color.red : .primary)
        }
        .frame(width: 54, height: 54)
        .overlay(alignment: .topTrailing) {
            if let badge { Circle().fill(badge).frame(width: 13, height: 13).overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1.5)).offset(x: 3, y: -3) }
        }
    }
}
