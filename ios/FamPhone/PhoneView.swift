import SwiftUI
import RealityKit

/// 아이폰 화면: 지금의 팸(손가락으로 돌려 보는 3D) + 하고 있는 일 + 상태 + 다음 알림. 보기만 하는 화면
struct PhoneView: View {
    private var m: PhoneModel { PhoneModel.shared }
    @State private var stage = DogStage()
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
                if let p = m.pet {
                    stageCard(p)
                    needsCard(p)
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
        .onChange(of: m.pet) { _, p in
            if let p { stage.show(p, m.doing) }
        }
    }

    // MARK: 위 줄: 팸 이름들(둘 이상일 때) + 오른쪽 설정
    private var topBar: some View {
        HStack(spacing: 8) {
            if let p = m.pet, m.pets.count > 1 { petRow(p.id) } else { Spacer(minLength: 0) }
            Button { settings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 40, height: 40).background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 44)
    }

    // MARK: 우리 집 팸들 (0.10.15): 둘 이상이면 위에 이름 줄 — 누르면 그 팸을 봄 (알림은 모든 팸 것)
    private func petRow(_ sel: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(m.pets, id: \.id) { q in
                    let on = q.id == sel
                    Button {
                        m.sel = q.id
                        info = nil
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: Breeds.of(q.species).icon).font(.footnote)
                            Text(q.name).font(.subheadline.weight(.semibold))
                            if m.togetherNow(q) { Image(systemName: "visionpro").font(.caption2) }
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
        }
    }

    // MARK: 지금 모습
    private func stageCard(_ p: PetState) -> some View {
        let doing = m.doing
        return ZStack {
            RealityView { content in
                content.camera = .virtual                       // 카메라 화면(AR)이 아니라 화면 안의 무대
                stage.setup()
                content.add(stage.root)
                stage.sub = content.subscribe(to: SceneEvents.Update.self) { e in stage.tick(Float(e.deltaTime)) }
                if let now = PhoneModel.shared.pet { stage.show(now, PhoneModel.shared.doing) }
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
                    Text(p.stageTitle).font(.caption.weight(.medium))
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
        }
        .frame(maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: 상태
    private func needsCard(_ p: PetState) -> some View {
        let items = needs(p)
        return VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
                ForEach(0..<items.count, id: \.self) { i in
                    let k = NeedInfo.key(items[i].0)
                    Button {
                        // 고리를 누르면 그 욕구의 지금과 앞으로 (비전의 카드·메인 메뉴와 같은 글)
                        if info?.key == k { info = nil } else { info = (k, NeedInfo.text(p, k)) }
                    } label: {
                        VStack(spacing: 5) {
                            // 건강 고리: 앓거나 챙길 때가 되면 점 표시 (빨강 = 앓음, 주황 = 챙길 때) — 누르면 무엇인지 나옴
                            Ring(icon: items[i].1, value: items[i].2, badge: PetNote.badge(p, k))
                                .overlay(Circle().stroke(.white.opacity(info?.key == k ? 0.5 : 0), lineWidth: 2).padding(-4))
                            Text(items[i].0).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .background(card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: info?.key)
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
