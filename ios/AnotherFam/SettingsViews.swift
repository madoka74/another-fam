import SwiftUI

// MARK: - 설정 (0.14.38 단계별로 정리)
/// 형선님 12/22: '팸 수가 많아져서 설정이 뎁스 없이 리스트로 나열돼 너무 복잡하고 길어 보기 안 좋다. 6마리는 임시지만 앞으로는 알 수 없으니
/// 보기 쉽고 관리하기 수월하게'. 전엔 한 화면에 소리·목소리 + 팸마다 '재주와 배운 말' 칸(팸 수만큼) + 공간 + 시험 + 팸마다 '헤어지기'가 이어져,
/// 팸이 늘수록 끝없이 길어졌음. 이제 첫 화면은 짧은 목록 하나:
/// · 팸 — 종류(강아지·고양이)마다 묶어 한 줄씩. 누르면 그 팸 화면(재주·배운 말·헤어지기). 팸이 몇이 되어도 한 줄씩만 늘어남
/// · 소리와 목소리 · 산책 및 탐험 공간 — 누르면 각 화면 (공간 화면에서 공간마다 들어가 이름·쓰기·공간·가구 편집·지우기)
/// · 이상 동작 기록 · 정보는 첫 화면에 그대로 (자주 보내는 것이라 한 번에)
struct SettingsTab: View {
    enum Route: Hashable { case pet(String), sound, spaces, space(String) }
    @State private var path: [Route] = ScreenDemo.settingsPath
    private var model: AppModel { AppModel.shared }

    var body: some View {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let fam = model.family
        NavigationStack(path: $path) {
            Form {
                ForEach(SettingsTab.groups(fam.pets), id: \.title) { g in
                    Section {
                        ForEach(g.pets, id: \.id) { p in
                            NavigationLink(value: Route.pet(p.id)) { PetSettingRow(pet: fam.view(p)) }
                        }
                    } header: {
                        Text("\(g.title) \(g.pets.count)")
                    }
                }
                Section {
                    NavigationLink(value: Route.sound) {
                        LabeledContent {
                            Text(VoiceEar.enabled ? "말 알아듣기 켬" : "말 알아듣기 끔")
                        } label: {
                            Label("소리와 목소리", systemImage: "speaker.wave.2.fill")
                        }
                    }
                    NavigationLink(value: Route.spaces) {
                        LabeledContent {
                            Text(WalkStore.shared.list.first { $0.id == WalkStore.shared.selected }?.name ?? "없음")
                        } label: {
                            Label("산책 및 탐험 공간", systemImage: "map")
                        }
                    }
                }
                Section {
                    // 0.14.11 이상 동작 기록: 함께하는 동안 앱이 스스로 잰 것 (AnomalyLog) — 영상 대신 이 글을 보내면 됨
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        if AnomalyLog.exists {
                            ShareLink(item: AnomalyLog.url) { Label("이상 동작 기록 보내기", systemImage: "square.and.arrow.up") }
                        } else {
                            LabeledContent("이상 동작 기록", value: "함께하면 적기 시작해요")
                        }
                    }
                } header: {
                    Text("시험")
                } footer: {
                    Text("함께하는 동안 팸끼리 겹침·물건에 묻힘·뜸·발 없이 미끄러짐·짧은 동작 되풀이·멈춤을 앱이 스스로 재어 적어 둬요. 이상한 걸 보셨다면 영상 대신 이 기록을 보내 주세요.")
                }
                Section("정보") {
                    LabeledContent("버전", value: "\(v) (\(b))")
                    LabeledContent("만든 곳", value: "Blankish works")
                }
            }
            .navigationTitle("설정")
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .pet(let id): PetSettingsView(pid: id)
                case .sound: SoundSettingsView()
                case .spaces: SpacesSettingsView()
                case .space(let id): SpaceSettingsView(spaceId: id)
                }
            }
        }
        .onAppear { SoundBank.shared.master = UserDefaults.standard.object(forKey: "af.volume") as? Double ?? 0 }
        .padding(.top, 8)
    }

    /// 팸을 종류마다 묶음 (강아지 → 고양이 → 그 밖, 안에서는 맞이한 차례) — 새 종류가 생겨도 따로 고칠 곳 없이 '팸' 묶음으로
    struct PetGroup { let title: String; let pets: [PetState] }
    static func groups(_ pets: [PetState]) -> [PetGroup] {
        var out: [PetGroup] = []
        let dogs = pets.filter { $0.breed.kind == .dog }, cats = pets.filter { $0.breed.kind == .cat }
        let rest = pets.filter { $0.breed.kind != .dog && $0.breed.kind != .cat }
        if !dogs.isEmpty { out.append(PetGroup(title: "강아지", pets: dogs)) }
        if !cats.isEmpty { out.append(PetGroup(title: "고양이", pets: cats)) }
        if !rest.isEmpty { out.append(PetGroup(title: "팸", pets: rest)) }
        return out
    }
}

/// 설정 첫 화면의 팸 한 줄: 품종 아이콘 · 이름 · 성별·품종 · 나이 · 재주·배운 말 수
struct PetSettingRow: View {
    let pet: PetState

    var body: some View {
        let tricks = pet.tricks.values.filter { $0 > 0 }.count
        let words = pet.words.values.filter { ($0.values.max() ?? 0) >= 0.2 }.count
        HStack(spacing: 14) {
            Image(systemName: pet.breed.icon)
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(pet.name).font(.headline)
                    PetTag(pet: pet, font: .subheadline).foregroundStyle(.secondary)
                }
                Text("\(PetState.ageText(pet.age())) · 재주 \(tricks) · 배운 말 \(words)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// 팸 하나 (설정 › 팸): 재주 · 배운 말(지우기) · 헤어지기
struct PetSettingsView: View {
    let pid: String
    @State private var askRemove = false
    @Environment(\.dismiss) private var dismiss
    private var model: AppModel { AppModel.shared }

    var body: some View {
        let fam = model.family
        if let p0 = fam.pet(pid) {
            let p = fam.view(p0)
            Form {
                Section {
                    HStack(spacing: 16) {
                        Image(systemName: p.breed.icon).font(.largeTitle).frame(width: 64, height: 64).background(.white.opacity(0.12), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.name).font(.title2.weight(.bold))
                            PetTag(pet: p).foregroundStyle(.secondary)
                            Text(PetState.ageText(p.age())).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section { TrickChips(pet: p) }
                Section {
                    // 0.10.10 잘못 배운 말은 지울 수 있게
                    let list = p.words.compactMap { w, m -> (String, String, Float)? in
                        guard let b = m.max(by: { $0.value < $1.value }), b.value >= 0.2 else { return nil }
                        return (w, Dog.trickTitle(b.key, cat: p.breed.kind == .cat), b.value)
                    }.sorted { $0.2 > $1.2 }
                    if list.isEmpty { Text("아직 없음").foregroundStyle(.secondary) }
                    ForEach(list.prefix(30), id: \.0) { it in
                        HStack {
                            LabeledContent("'\(it.0)' → \(it.1)", value: "\(Int(it.2 * 100))%")
                            Button(role: .destructive) { model.forgetWord(it.0, pet: p.id) } label: { Label("지우기", systemImage: "trash").labelStyle(.iconOnly) }
                                .buttonStyle(.borderless)
                                .padding(.leading, 12)
                        }
                    }
                } header: {
                    Text("배운 말")
                } footer: {
                    Text("재주를 할 때 그 말을 하고 15초 안에 간식을 주면 그 말로도 하게 돼요. 이름을 부르면 그 팸만 해요.")
                }
                Section {
                    // 팸마다 따로 헤어질 수 있음 (그 팸 이름이 붙은 물건도 함께 정리). 함께하는 동안은 안 됨
                    Button("\(p.name)\(Josa.wa(p.name)) 헤어지기", role: .destructive) { askRemove = true }
                        .disabled(model.playOpen)
                } footer: {
                    if model.playOpen { Text("팸들과 함께하는 동안은 헤어질 수 없어요") }
                }
            }
            .navigationTitle(p.name)
            .confirmationDialog("\(p.name)\(Josa.wa(p.name)) 헤어질까요? 입양 선물(\(Sim.startPoints)P·물그릇·담요)은 사라져요. 따로 산 물건은 보관함에 남아, 다음 \(p.breed.name)\(Josa.batchim(p.breed.name) ? "이" : "가") 물려받아요.",
                                isPresented: $askRemove, titleVisibility: .visible) {
                Button("헤어지기", role: .destructive) { model.remove(p.id); dismiss() }
                Button("취소", role: .cancel) {}
            }
        } else {
            Text("이 팸은 이제 없어요").foregroundStyle(.secondary)
        }
    }
}

/// 설정 › 소리와 목소리
struct SoundSettingsView: View {
    @State private var volume: Double = UserDefaults.standard.object(forKey: "af.volume") as? Double ?? 0
    @State private var voice = VoiceEar.enabled
    private var model: AppModel { AppModel.shared }

    var body: some View {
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
            Section {
                Toggle("말 알아듣기", isOn: Binding(get: { voice }, set: { voice = $0; VoiceEar.enabled = $0; model.session?.setVoice($0) }))
                // 마이크 상태와 들은 말을 1초마다 새로 (0.12.2: 듣고 있는지·안 들으면 왜인지 보이게)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(spacing: 10) {
                        LabeledContent("마이크", value: model.session == nil ? "함께하는 동안 켜져요" : VoiceEar.status)
                        LabeledContent("최근 들은 말", value: VoiceEar.recent.isEmpty ? "없음" : VoiceEar.recent.prefix(5).joined(separator: " · "))
                    }
                }
            } header: {
                Text("목소리")
            } footer: {
                Text("이름을 부르면 그 팸만 해요. 이름이 없으면 바라보는 팸이 해요. 팸마다 배운 말은 설정 › 팸에서 봐요.")
            }
        }
        .navigationTitle("소리와 목소리")
    }
}

/// 설정 › 산책 및 탐험 공간 (0.13.0, 0.14.13 이름, 0.14.38 공간마다 한 화면): 새 공간(스캔·어나더 스페이스에서 가져오기) · 저장된 공간 목록
struct SpacesSettingsView: View {
    @State private var store = WalkStore.shared
    @State private var asList: [ASShare.Entry] = []
    @State private var asNote: String?
    @State private var showAS = false
    @State private var scanName = "우리 집"
    private var model: AppModel { AppModel.shared }

    var body: some View {
        Form {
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
                    Label("공간 스캔하기", systemImage: "viewfinder").foregroundStyle(.secondary)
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
            } header: {
                Text("새 공간")
            } footer: {
                if model.session == nil { Text("공간 스캔은 '팸들과 함께하기'를 켠 뒤에 할 수 있어요. 어나더 스페이스에서 다시 가져와도 팸에서 고친 가구·바닥은 그대로 남아요.") }
                else { Text("어나더 스페이스에서 다시 가져와도 팸에서 고친 가구·바닥은 그대로 남아요.") }
            }
            Section {
                ForEach(store.list) { e in
                    NavigationLink(value: SettingsTab.Route.space(e.id)) { SpaceRow(entry: e, used: store.selected == e.id) }
                }
                if store.list.isEmpty { Text("저장된 산책 공간이 없어요").foregroundStyle(.secondary) }
            } header: {
                Text("저장된 공간")
            } footer: {
                Text("가상 산책과 고양이 탐험은 체크한 공간의 바닥·벽·가구에 맞춰 만들어요. 공간을 누르면 공간과 가구를 고칠 수 있어요.")
            }
        }
        .navigationTitle("산책 및 탐험 공간")
    }
}

/// 저장된 공간 한 줄: 쓰는 공간이면 체크 · 이름 · 출처·넓이·가구
struct SpaceRow: View {
    let entry: WalkStore.Entry
    let used: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: used ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(used ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.headline)
                Text((entry.source == "scan" ? "직접 스캔" : "어나더 스페이스") + String(format: " · %.1fm²", entry.area) + (entry.furniture ? " · 가구" : "")
                     + " · " + Date(timeIntervalSince1970: entry.at).formatted(date: .numeric, time: .omitted))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 공간 하나 (설정 › 산책 및 탐험 공간 › 공간): 이름 · 산책·탐험에 쓰기 · 공간·가구 편집 · 지우기
struct SpaceSettingsView: View {
    let spaceId: String
    @State private var store = WalkStore.shared
    @State private var name = ""
    @State private var edits = SpaceEdits()
    @State private var askDelete = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    private var model: AppModel { AppModel.shared }

    var body: some View {
        if let e = store.list.first(where: { $0.id == spaceId }) {
            let used = store.selected == e.id
            let inUse = (model.session?.walkPid != nil || model.session?.explorePid != nil) && used
            Form {
                Section {
                    TextField("이름", text: $name)
                        .onSubmit { store.rename(e.id, name) }
                    LabeledContent("만든 곳", value: e.source == "scan" ? "직접 스캔" : "어나더 스페이스")
                    LabeledContent("팸이 다닐 바닥", value: String(format: "%.1f m²", e.area))
                    LabeledContent("가구", value: e.furniture ? "있음" : "없음")
                    LabeledContent("손으로 고친 것", value: edits.summary)
                }
                Section {
                    if used {
                        Label("산책·탐험에 쓰는 공간이에요", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button { store.selected = e.id } label: { Label("산책·탐험에 이 공간 쓰기", systemImage: "checkmark.circle") }
                            .disabled(model.session?.walkPid != nil || model.session?.explorePid != nil)
                    }
                }
                Section {
                    Button { openWindow(id: "spaceEdit", value: e.id) } label: { Label("공간·가구 편집", systemImage: "square.and.pencil") }
                } footer: {
                    Text("위에서 본 지도에서 가구를 옮기고 크기를 바꾸거나, 바닥을 넓히고 막을 수 있어요. 산책·탐험 중에 열면 현실 위에 가구 상자를 보여 줘요.")
                }
                Section {
                    Button(role: .destructive) { askDelete = true } label: { Label("이 공간 지우기", systemImage: "trash") }
                        .disabled(inUse)
                } footer: {
                    if inUse { Text("산책·탐험 중인 공간은 지울 수 없어요") }
                }
            }
            .navigationTitle(e.name)
            .onAppear { name = e.name }
            .onDisappear { if name != e.name { store.rename(e.id, name) } }
            .task {
                // 편집 창에서 고치면 여기도 바뀌게 (2초마다 다시 읽음)
                while !Task.isCancelled {
                    let x = WalkStore.edits(spaceId)
                    if x != edits { edits = x }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            .confirmationDialog("'\(e.name)' 공간을 지울까요?", isPresented: $askDelete, titleVisibility: .visible) {
                Button("지우기", role: .destructive) {
                    if let s = model.session { s.deleteWalkSpace(e.id) } else { store.delete(e.id) }
                    dismiss()
                }
                Button("취소", role: .cancel) {}
            }
        } else {
            Text("이 공간은 이제 없어요").foregroundStyle(.secondary)
        }
    }
}
