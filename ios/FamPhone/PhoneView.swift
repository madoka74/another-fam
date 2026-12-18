import SwiftUI
import RealityKit

/// 아이폰 화면: 지금의 팸(손가락으로 돌려 보는 3D) + 하고 있는 일 + 상태 + 다음 알림. 보기만 하는 화면
struct PhoneView: View {
    private var m: PhoneModel { PhoneModel.shared }
    /// 넘겨 보기 (0.13.44): 무대 셋을 돌려 씀 — 가운데(지금 팸)·왼쪽(앞 팸)·오른쪽(다음 팸). 넘기면 이미 그려 둔 옆 무대가 가운데가 됨
    @State private var stages = [DogStage(), DogStage(), DogStage()]
    @State private var base = 0
    @State private var dragX: CGFloat = 0
    @State private var paging = false
    @State private var pageW: CGFloat = 400
    @State private var pageEndAt: Double = 0
    private var stage: DogStage { stages[base] }
    @State private var info: (key: String, text: String)?
    @State private var settings = false
    @State private var inviteNote: String?

    private let ground = Color(red: 0.105, green: 0.110, blue: 0.120)
    private let card = Color.white.opacity(0.06)

    var body: some View {
        // 0.13.9: 스크롤 없이 한 화면 — 위: 팸 이름들 + 오른쪽 설정, 가운데: 3D 팸(남는 높이 전부), 아래: 상태 고리.
        // 고리를 눌러 나오는 글·건강 관리 알림은 새 자리를 차지하지 않고 3D 위 아래쪽에 겹쳐 보임. 알림 설정·버전은 설정 화면으로
        ZStack {
            ground.ignoresSafeArea()
            VStack(spacing: 12) {
                topBar
                if m.pet != nil {
                    pager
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
    }

    // MARK: 위 줄: 팸 이름들(둘 이상일 때) + 오른쪽 설정
    private var topBar: some View {
        // 0.14.17: 팸이 넷 이상이면 한 줄에 다 안 들어가 마지막 이름표가 설정 단추 옆에서 반쯤 잘려 보였음(옆으로 밀리는 줄이라
        // 밀면 보였지만 그런 줄 모름). 이름표 크기는 그대로, 자리가 모자라면 다음 줄로 넘김 — 6마리(임시 한도)면 두 줄. 설정은 첫 줄 오른쪽 그대로
        HStack(alignment: .top, spacing: 8) {
            if let p = m.pet, m.pets.count > 1 { petRow(p.id) } else { Spacer(minLength: 0) }
            Button { settings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 40, height: 40).background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .frame(minHeight: 44)
    }

    // MARK: 넘겨 보기 (0.13.44)
    // 팸이 둘 이상이면 좌우로 밀어 다음·앞 팸으로 — 끝없이 돎(마지막 다음은 처음). 미는 동안 옆 팸 페이지가 함께 따라 들어옴.
    // 미는 곳: 아래 상태 고리 칸·3D 화면 양쪽 가장자리(28pt). 3D 화면 가운데의 한 손가락 끌기는 지금처럼 팸 돌려 보기,
    // 고리 누르기는 그대로 (14pt 넘게 옆으로 밀 때만 넘김)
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
    /// 무대 si 가 지금 몇 칸 옆을 맡는지 (−1·0·1)
    private func slot(_ si: Int) -> Int { let k = ((si - base) % 3 + 3) % 3; return k == 2 ? -1 : k }
    private func refreshStages() {
        for si in 0..<3 {
            let k = slot(si)
            if let p = petAt(k) { stages[si].show(p, m.doing(of: p)) }
            stages[si].focused = k == 0 || paging
        }
    }

    private var pager: some View {
        GeometryReader { geo in
            let W = geo.size.width + 16
            ZStack {
                ForEach(0..<3, id: \.self) { si in
                    let k = slot(si)
                    if let p = petAt(k), multi || k == 0 {
                        VStack(spacing: 12) {
                            stageCard(p, stages[si], current: k == 0)
                            needsCard(p, current: k == 0)
                        }
                        .offset(x: CGFloat(k) * W + dragX)
                        .allowsHitTesting(k == 0)
                    }
                }
            }
            .onAppear { pageW = W; refreshStages() }
            .onChange(of: geo.size.width) { _, w in pageW = w + 16 }
        }
    }

    private var pageDrag: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { v in
                guard multi, abs(v.translation.width) > abs(v.translation.height) * 1.2 || paging else { return }
                if !paging { paging = true; for st in stages { st.focused = true }; info = nil }
                dragX = v.translation.width
            }
            .onEnded { v in
                guard paging else { return }
                let W = pageW
                let goal = v.predictedEndTranslation.width
                let dir = (dragX < -W * 0.22 || goal < -W * 0.5) ? 1 : ((dragX > W * 0.22 || goal > W * 0.5) ? -1 : 0)
                withAnimation(.easeOut(duration: 0.26)) {
                    dragX = dir == 0 ? 0 : (dir > 0 ? -W : W)
                } completion: {
                    if dir != 0, let next = petAt(dir) {
                        base = ((base + dir) % 3 + 3) % 3
                        dragX = 0
                        m.sel = next.id
                    }
                    paging = false
                    pageEndAt = Date().timeIntervalSince1970
                    refreshStages()
                }
            }
    }

    // MARK: 우리 집 팸들 (0.10.15): 둘 이상이면 위에 이름 줄 — 누르면 그 팸을 봄 (알림은 모든 팸 것)
    private func petRow(_ sel: String) -> some View {
        WrapRow(spacing: 8, rowSpacing: 8) {
            ForEach(m.pets, id: \.id) { q in
                let on = q.id == sel
                Button {
                    m.sel = q.id
                    info = nil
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
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 지금 모습
    private func stageCard(_ p: PetState, _ stage: DogStage, current: Bool) -> some View {
        let doing = m.doing(of: p)
        let info = current ? self.info : nil
        return ZStack {
            RealityView { content in
                content.camera = .virtual                       // 카메라 화면(AR)이 아니라 화면 안의 무대
                stage.setup()
                content.add(stage.root)
                stage.sub = content.subscribe(to: SceneEvents.Update.self) { e in stage.tick(Float(e.deltaTime)) }
                stage.show(p, PhoneModel.shared.doing(of: p))
            }
            .background(LinearGradient(colors: [Color(red: 0.30, green: 0.27, blue: 0.25), Color(red: 0.16, green: 0.15, blue: 0.15)],
                                       startPoint: .top, endPoint: .bottom))
            // 한 손가락으로 돌리고, 두 손가락으로 당겨 보기
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { stage.drag($0.translation.width, $0.translation.height) }
                .onEnded { _ in stage.dragEnd() })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { stage.pinch($0.magnification) }
                .onEnded { _ in stage.pinchEnd() })
            // 톡 건드리면 지금 상태에 맞게 작게 반응 (소리와 함께)
            .simultaneousGesture(SpatialTapGesture().onEnded { _ in stage.poke() })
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
            .allowsHitTesting(false)
            if multi {
                // 양쪽 가장자리: 밀어 넘기기 (가운데는 돌려 보기)
                HStack {
                    Color.clear.frame(width: 28).contentShape(Rectangle()).gesture(pageDrag)
                    Spacer()
                    Color.clear.frame(width: 28).contentShape(Rectangle()).gesture(pageDrag)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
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
                        guard !paging, Date().timeIntervalSince1970 - pageEndAt > 0.35 else { return }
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

/// 0.14.17: 왼쪽부터 차례로 놓고 자리가 모자라면 다음 줄로 넘기는 줄 (팸 이름표). 이름표 크기는 바꾸지 않음
struct WrapRow: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let sz = v.sizeThatFits(.unspecified)
            if !out[out.count - 1].isEmpty && x + spacing + sz.width > width {
                out.append([]); x = 0
            }
            if !out[out.count - 1].isEmpty { x += spacing }
            x += sz.width
            out[out.count - 1].append((i, sz))
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // 0.14.17: 줄마다 높이·너비를 풀어 셈 (한 식으로 쓰면 컴파일러가 형을 제때 못 정해 아이폰 빌드가 실패했음)
        let w: CGFloat = proposal.width ?? .infinity
        let rs = rows(w, subviews)
        var h: CGFloat = 0
        var used: CGFloat = 0
        for (k, r) in rs.enumerated() {
            var rh: CGFloat = 0
            var rw: CGFloat = 0
            for (j, item) in r.enumerated() {
                rh = max(rh, item.1.height)
                rw += item.1.width
                if j > 0 { rw += spacing }
            }
            h += rh
            if k > 0 { h += rowSpacing }
            used = max(used, rw)
        }
        return CGSize(width: proposal.width ?? used, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(bounds.width, subviews) {
            var x = bounds.minX
            var rh: CGFloat = 0
            for item in r { rh = max(rh, item.1.height) }
            for (i, sz) in r {
                subviews[i].place(at: CGPoint(x: x, y: y + (rh - sz.height) / 2), proposal: ProposedViewSize(sz))
                x += sz.width + spacing
            }
            y += rh + rowSpacing
        }
    }
}
