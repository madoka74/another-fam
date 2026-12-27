import SwiftUI
import UserNotifications
import BackgroundTasks
import CloudKit

/// 어나더 팸 아이폰 짝 앱: 비전 프로의 강아지 소식을 보고, 배고픔·목마름·심심함 등을 알림으로 받음.
/// 비전 앱이 아이클라우드(키-값)에 올린 상태를 읽어, 앱을 안 켠 동안의 시간 흐름(Sim.swift 의 catchUp — 비전 앱과 같은 코드)으로
/// '언제 그렇게 될지'를 미리 계산해 그 시각에 로컬 알림을 예약함. 서버 없음
@main
struct FamPhoneApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) private var delegate

    var body: some SwiftUI.Scene {
        WindowGroup {
            PhoneView()
        }
        .onChange(of: phase) { _, p in
            if p == .active { PhoneModel.shared.refresh() }
            if p == .background { PhoneModel.scheduleRefresh() }
        }
        // 가끔 백그라운드에서 깨어나 새 소식으로 알림을 다시 맞춤 (언제 깨울지는 iOS 가 정함)
        .backgroundTask(.appRefresh(PhoneModel.refreshID)) {
            await PhoneModel.backgroundRefresh()
        }
    }
}

/// 클라우드킷 조용한 푸시: 비전 앱이 상태를 올리면 iOS 가 이 앱을 백그라운드에서 깨움 → 새 상태로 알림을 다시 맞춤 (0.8.0)
final class PhoneDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if PagerProbe.on { return true }                    // 0.14.60 넘기기 재기(CI 시뮬레이터)에서는 클라우드·알림을 쓰지 않음
        application.registerForRemoteNotifications()
        UNUserNotificationCenter.current().delegate = self
        Task { await CloudSync.subscribe(); await CloudSync.subscribeShared() }
        return true
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        // 주인 폰은 내 구역, 가족 폰은 공유 받은 구역이 바뀌어 깨어남 (update 가 둘 다 읽음)
        await PhoneModel.shared.update()
        return await MainActor.run { PhoneModel.shared.pets.isEmpty } ? .noData : .newData
    }

    /// 0.14.32: 패드·모래 다 참 알림을 누르면 펫시터 화면을 엶
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let open = response.notification.request.content.userInfo["open"] as? String
        guard open == "sitter" else { return }
        await MainActor.run { PhoneModel.shared.showSitter = true }
    }

    /// 가족 초대 링크를 열면 이 장면 대리자가 받음 (0.13.37)
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        c.delegateClass = PhoneSceneDelegate.self
        return c
    }
}

/// 가족 초대 수락 (0.13.37): 앱이 꺼져 있을 때 링크로 열리면 연결 옵션에, 켜져 있으면 대리자 함수로 들어옴
final class PhoneSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let meta = connectionOptions.cloudKitShareMetadata { PhoneModel.shared.accept(meta) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        PhoneModel.shared.accept(cloudKitShareMetadata)
    }
}

@MainActor @Observable
final class PhoneModel {
    static let shared = PhoneModel()
    static let refreshID = "com.blankishworks.another-fam.refresh"
    /// 클라우드킷으로 받은 마지막 상태 (키-값 저장소보다 먼저 도착할 수 있음 — 둘 중 더 새것을 씀)
    static var cloudData: Foundation.Data? {
        get { UserDefaults.standard.data(forKey: "af.ckpet") }
        set { UserDefaults.standard.set(newValue, forKey: "af.ckpet") }
    }
    /// 가족이 나눠 준(공유 받은) 마지막 상태 (0.13.37)
    static var sharedData: Foundation.Data? {
        get { UserDefaults.standard.data(forKey: "af.ckshared") }
        set { UserDefaults.standard.set(newValue, forKey: "af.ckshared") }
    }
    /// 지금 보여 주는 소식이 어디서 왔는지: 내 비전 프로(내 아이클라우드) / 가족이 나눠 준 것
    enum Source { case none, own, shared }
    var source: Source = .none
    /// 가족 초대 받기 결과 (설정·빈 화면에 잠깐 보여 줌)
    var shareNote: String?

    /// 우리 집 팸들 (지금 시각까지 따라잡은 상태). 화면에는 고른 팸 하나 — 알림은 모든 팸 것 (0.10.15)
    var pets: [PetState] = []
    var sel: String = UserDefaults.standard.string(forKey: "af.sel") ?? "" {
        didSet { UserDefaults.standard.set(sel, forKey: "af.sel") }
    }
    var pet: PetState? { pets.first { $0.id == sel } ?? pets.first }
    private var seen: [String: Double] = [:]          // 팸마다 비전 앱이 마지막으로 셈한 때
    var seenAt: Double { pet.map { seen[$0.id] ?? 0 } ?? 0 }
    var upcoming: [PlannedAlert] = []
    /// 0.14.32 펫시터: 지금 시각까지 따라잡은 가족 살림 (아직 비전이 반영하지 않은 부탁도 넣어 셈 — 누르자마자 포인트·패드가 바뀌어 보이게)
    var home = Household()
    /// 우리 집에 강아지·고양이가 있는지 (펫시터 서비스 보이기)
    var kinds: Set<Kind> = []
    /// 방금 펫시터에게 부탁한 것 (화면 효과용 — 서비스 id 와 누른 때)
    var sitterJust: (id: String, at: Double)?
    /// 펫시터 화면 열기 (위 단추·알림 누르기)
    var showSitter = false
    @ObservationIgnored private var lastFam: Family?
    @ObservationIgnored private var updating: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var from = ""              // 지금 쓰는 소식이 온 곳 (기록용)
    @ObservationIgnored private var gen = 0                // 알림 계획 셈의 차례 (reckon)
    var allowed: Bool?
    var night: Bool = UserDefaults.standard.bool(forKey: "af.night") {
        didSet { UserDefaults.standard.set(night, forKey: "af.night"); refresh() }
    }
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// 비전에서 함께하는 중인지: 비전 앱이 올린 '함께 있음' 표시 + 그 소식이 너무 오래되지 않았을 때 (20분마다 다시 옴)
    var together: Bool {
        guard let p = pet else { return false }
        return togetherNow(p)
    }
    func togetherNow(_ p: PetState) -> Bool { p.together && Date().timeIntervalSince1970 - (seen[p.id] ?? 0) < 30 * 60 }
    /// 화면을 새로 그리게 하는 시계 (열어 둔 동안 15초마다)
    var clock: Double = Date().timeIntervalSince1970

    /// 지금 하고 있는 일 (비전 앱이 켜져 있지 않은 동안은 흘러간 시간으로 미루어 봄)
    var doing: Doing { pet.map { doing(of: $0) } ?? .calm }
    /// 그 팸이 지금 하고 있는 일 (0.13.44 넘겨 보기: 옆 페이지 팸도)
    func doing(of p: PetState) -> Doing {
        _ = clock
        if togetherNow(p) { return .together }
        if p.asleep { return .sleeping }
        let grown = p.age() >= 21
        if p.food < 0.25 { return .hungry }
        if grown && p.water < 0.25 { return .thirsty }
        if p.potty < 0.2 { return .potty }
        if p.love < 0.25 { return .lonely }
        if grown && p.fun < 0.25 { return .bored }
        return p.mood > 0.7 ? .happy : .calm
    }

    init() {
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: NSUbiquitousKeyValueStore.default, queue: .main) { _ in
            Task { @MainActor in PhoneModel.shared.refresh() }
        }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    func refresh() {
        Task { await update() }
    }

    /// 가족 초대 링크 수락 → 바로 소식 받기 (0.13.37)
    func accept(_ meta: CKShare.Metadata) {
        Task {
            let ok = await CloudSync.accept(meta)
            shareNote = ok ? "가족의 팸 소식을 받기 시작했어요" : "초대를 받지 못했어요. 링크를 다시 열어 주세요"
            if ok { await CloudSync.subscribeShared() }
            await update()
        }
    }

    func askPermission() {
        Task {
            let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            allowed = ok
            if !ok, let url = URL(string: UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(url) }
            await update()
        }
    }

    /// 0.14.73: 다음 알림이 울리기 20분 전쯤 깨어나 새 소식을 한 번 더 보도록 부탁 (15분~1시간 뒤). 실제로 언제 깨울지는 iOS 가 정함 — 안 깨울 수도 있음
    static func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: refreshID)
        let next = shared.upcoming.first.map { $0.at - Date().timeIntervalSince1970 - 1200 } ?? 3600
        r.earliestBeginDate = Date(timeIntervalSinceNow: min(3600, max(900, next)))
        try? BGTaskScheduler.shared.submit(r)
    }

    static func backgroundRefresh() async {
        scheduleRefresh()
        await shared.update()
        scheduleRefresh()
    }

    /// 0.14.73: 한 번에 하나씩. 비전이 나갈 때처럼 소식이 잇달아 오면 셈 둘이 겹쳐, 먼저 하던 쪽이 옛 소식의 알림을 뒤늦게 다시 걸 수 있었음.
    /// 하는 중에 또 부르면 끝난 뒤 한 번 더 (가장 새 소식으로)
    func update() async {
        if let u = updating { dirty = true; await u.value; return }
        let u = Task {
            repeat { dirty = false; await updateOnce() } while dirty
            updating = nil
        }
        updating = u
        await u.value
    }

    private func updateOnce() async {
        if PagerProbe.on { await PagerProbe.fill(self); return }
        NSUbiquitousKeyValueStore.default.synchronize()
        let center = UNUserNotificationCenter.current()
        var st = await center.notificationSettings()
        if st.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            st = await center.notificationSettings()
        }
        allowed = st.authorizationStatus == .authorized || st.authorizationStatus == .provisional
        if let d = await CloudSync.pull() { PhoneModel.cloudData = d }      // 켤 때·깨어날 때 클라우드킷에서도 한 번
        if let d = await CloudSync.pullShared() { PhoneModel.sharedData = d } // 가족이 나눠 준 것 (0.13.37)
        let kv = CloudPet.pull()
        let ck = PhoneModel.cloudData.flatMap { Family.decode($0) }
        let sh = PhoneModel.sharedData.flatMap { Family.decode($0) }
        let newest = { (f: Family) in Forecast.newest(f) }
        // 0.14.73: 클라우드킷 먼저(가족 폰과 같게), 그 사이 돌본 일이 키-값에만 있으면 키-값 (규칙은 Forecast.pick)
        let mine = Forecast.pick(cloud: ck, kv: kv)
        let own = mine?.fam
        from = mine?.from ?? ""
        // 내 비전 프로 소식이 있으면 그것, 없으면 가족이 나눠 준 것 (둘 다 있으면 더 새것)
        let fresh: Family?
        if let o = own, let s = sh, !s.pets.isEmpty { fresh = newest(s) > newest(o) ? s : o; source = newest(s) > newest(o) ? .shared : .own }
        else if let o = own { fresh = o; source = .own }
        else if let s = sh, !s.pets.isEmpty { fresh = s; source = .shared }
        else { fresh = nil; source = .none }
        if source == .shared { from = "가족" }
        guard let fam = fresh, !fam.pets.isEmpty else {
            center.removeAllPendingNotificationRequests()
            pets = []
            upcoming = []
            lastFam = nil
            return
        }
        await reckon(fam)
    }

    /// 0.14.60: 시간 따라잡기와 앞으로 하루 알림 계획(팸마다 10분씩 수백 번 흘려 봄)은 메인 스레드 밖에서 — 앱을 열 때와 1분마다 화면이 잠깐씩 멎던 것
    func reckon(_ fam: Family) async {
        let center = UNUserNotificationCenter.current()
        let t0 = Date().timeIntervalSince1970
        // 0.14.32 펫시터: 비전이 아직 반영하지 않은 부탁 (내 소식일 때만 — 가족이 나눠 준 소식엔 부탁할 수 없음)
        if source == .own { SitterBox.prune(fam) }
        let asks = source == .own ? SitterBox.pending(fam) : []
        gen += 1
        let g = gen, night = self.night
        let r = await Task.detached(priority: .userInitiated) { Forecast.plan(fam, asks, t0, night) }.value
        guard g == gen else { return }                       // 그 사이 더 새 소식(또는 펫시터 부탁)으로 다시 셈하는 중 — 그쪽이 끝냄
        lastFam = fam
        home = r.home
        kinds = Set(fam.pets.map { $0.breed.kind })
        for saved in fam.pets { seen[saved.id] = saved.lastSim }
        pets = r.list
        if !pets.contains(where: { $0.id == sel }) { sel = fam.active.isEmpty ? pets[0].id : fam.active }
        clock = t0
        let res = r.res
        upcoming = res
        AlertLog.news(fam, from: from, now: t0)
        await tidy(fam, asks, t0)
        guard g == gen else { return }
        guard allowed == true else { center.removeAllPendingNotificationRequests(); AlertLog.arm([], fam, from: from, now: t0); return }
        // 0.14.73: 새 계획이 다 나온 뒤에 옛 예약과 바꿈. 전엔 소식을 받기 전에 모두 지워, 받는 도중 iOS 가 앱을 멈추면 알림이 하나도 남지 않았음.
        // 이름(id)이 같은 알림은 자리를 바꾸므로, 새 계획에 없는 것만 지우면 됨
        let want = Set(res.map { "af." + $0.id })
        let old = await center.pendingNotificationRequests().map(\.identifier)
        guard g == gen else { return }
        center.removePendingNotificationRequests(withIdentifiers: old.filter { !want.contains($0) })
        AlertLog.arm(res, fam, from: from, now: t0)
        for a in res {
            let c = UNMutableNotificationContent()
            c.title = a.name
            c.body = a.text
            c.sound = .default
            c.threadIdentifier = "pet." + a.pet
            c.userInfo = ["pet": a.pet, "kind": a.kind]
            if a.kind == "pad" || a.kind == "litter" { c.userInfo["open"] = "sitter" }          // 0.14.32: 누르면 펫시터 화면
            let left = a.at - Date().timeIntervalSince1970
            guard left > 1 else { continue }
            try? await center.add(UNNotificationRequest(identifier: "af." + a.id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
            guard g == gen else { return }                   // 그 사이 더 새 셈이 시작됨 — 그쪽이 다시 맞춤
        }
    }

    /// 0.14.73: 이미 울려 알림 센터에 남은 것 가운데 지금은 아닌 것(비전에서 치우거나 갈아 줌)을 거둠
    private func tidy(_ fam: Family, _ asks: [Sitter.Request], _ t: Double) async {
        let center = UNUserNotificationCenter.current()
        let shown = await center.deliveredNotifications().map(\.request)
        guard !shown.isEmpty else { return }
        var f = fam
        f.catchUp(t, risk: false, sitter: asks.filter { $0.at <= t })
        let gone = shown.filter { r in
            var pet = r.content.userInfo["pet"] as? String, kind = r.content.userInfo["kind"] as? String
            if kind == nil {                                 // 0.14.72 까지의 이름: af.<팸>.<종류>.<번호>
                let c = r.identifier.split(separator: ".").map(String.init)
                if c.count == 4, c[0] == "af" { pet = c[1]; kind = c[2] }
            }
            guard let pet, let kind else { return false }
            return !Forecast.holds(kind, pet, f, t)
        }
        guard !gone.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: gone.map(\.identifier))
        AlertLog.line("지금은 아닌 알림 \(gone.count)개 거둠", now: t)
    }
}

extension PhoneModel {
    /// 0.14.32 펫시터에게 부탁할 수 없는 까닭 (nil = 부탁할 수 있음) — 화면 단추와 같은 셈
    func sitterBlocked(_ s: Sitter.Service) -> String? {
        guard var f = lastFam else { return "아직 비전 프로 소식이 없어요" }
        f.home = home
        let together = pets.contains { togetherNow($0) }
        return Sitter.blocked(s, f, together: together, owner: source == .own)
    }

    /// 펫시터에게 부탁: 키-값 저장소로 비전에 보내고(비전이 부탁한 때에 맞춰 반영), 이 폰 화면·알림은 바로 새것으로
    @discardableResult
    func askSitter(_ s: Sitter.Service) -> Bool {
        guard sitterBlocked(s) == nil else { return false }
        let r = Sitter.Request(id: UUID().uuidString, service: s.id, at: Date().timeIntervalSince1970)
        SitterBox.send(r)
        sitterJust = (s.id, r.at)
        gen += 1                                             // 이 부탁을 모른 채 셈하던 것은 버림
        // 화면은 바로 새것으로 (새로 셈하기 전에 또 눌려 두 번 부탁되지 않게)
        if var f = lastFam { f.home = home; _ = Sitter.apply(r, to: &f); home = f.home }
        Task { await update() }
        return true
    }
}

enum Doing: Equatable {
    case together, sleeping, hungry, thirsty, potty, lonely, bored, happy, calm

    func text(baby: Bool) -> String {
        switch self {
        case .together: return "지금 함께 있어요"
        case .sleeping: return "자는 중"
        case .hungry: return baby ? "젖을 찾아요" : "배고파해요"
        case .thirsty: return "목말라해요"
        case .potty: return "화장실이 급해요"
        case .lonely: return "보고 싶어 해요"
        case .bored: return "심심해해요"
        case .happy: return "기분이 좋아요"
        case .calm: return "편히 쉬고 있어요"
        }
    }

    var icon: String {
        switch self {
        case .together: return "visionpro"
        case .sleeping: return "zzz"
        case .hungry: return "fork.knife"
        case .thirsty: return "drop.fill"
        case .potty: return "toilet.fill"
        case .lonely: return "heart.fill"
        case .bored: return "tennisball.fill"
        case .happy: return "face.smiling"
        case .calm: return "leaf.fill"
        }
    }
}
