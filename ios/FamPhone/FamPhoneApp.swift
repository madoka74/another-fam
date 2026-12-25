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

struct PlannedAlert: Identifiable {
    let kind: String
    var at: Double
    let text: String
    var n = 0
    var pet = ""                         // 어느 팸의 알림인지 (0.10.15 여러 팸)
    var name = ""
    var id: String { "\(pet)\(kind)\(at)" }
    var key: String { pet + "|" + kind }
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

    static func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: refreshID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(r)
    }

    static func backgroundRefresh() async {
        scheduleRefresh()
        await shared.update()
    }

    func update() async {
        if PagerProbe.on { await PagerProbe.fill(self); return }
        NSUbiquitousKeyValueStore.default.synchronize()
        let center = UNUserNotificationCenter.current()
        var st = await center.notificationSettings()
        if st.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            st = await center.notificationSettings()
        }
        allowed = st.authorizationStatus == .authorized || st.authorizationStatus == .provisional
        center.removeAllPendingNotificationRequests()
        if let d = await CloudSync.pull() { PhoneModel.cloudData = d }      // 켤 때·깨어날 때 클라우드킷에서도 한 번
        if let d = await CloudSync.pullShared() { PhoneModel.sharedData = d } // 가족이 나눠 준 것 (0.13.37)
        let kv = CloudPet.pull()
        let ck = PhoneModel.cloudData.flatMap { Family.decode($0) }
        let sh = PhoneModel.sharedData.flatMap { Family.decode($0) }
        let newest = { (f: Family) in f.pets.map(\.lastSim).max() ?? 0 }
        // 0.13.65: 주인 폰도 가족 폰과 같은 클라우드킷 기록을 먼저 씀 — 키-값 저장소는 저장할 때마다 올라가 몇 분 더 새것일 수 있는데,
        // 알림 계획은 소식이 셈한 때(lastSim)를 기준으로 세우므로 소식이 조금만 달라도 두 폰의 알림 때·문구가 달라졌음.
        // 키-값 쪽이 10분 넘게 새것일 때만(클라우드킷 올리기가 늦거나 실패) 그것을 씀
        var own: Family?
        if let c = ck, !c.pets.isEmpty { own = c; if let k = kv, !k.pets.isEmpty, newest(k) > newest(c) + 600 { own = k } }
        else if let k = kv, !k.pets.isEmpty { own = k }
        // 내 비전 프로 소식이 있으면 그것, 없으면 가족이 나눠 준 것 (둘 다 있으면 더 새것)
        let fresh: Family?
        if let o = own, let s = sh, !s.pets.isEmpty { fresh = newest(s) > newest(o) ? s : o; source = newest(s) > newest(o) ? .shared : .own }
        else if let o = own { fresh = o; source = .own }
        else if let s = sh, !s.pets.isEmpty { fresh = s; source = .shared }
        else { fresh = nil; source = .none }
        guard let fam = fresh, !fam.pets.isEmpty else {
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
        let r = await Task.detached(priority: .userInitiated) { PhoneModel.plan(fam, asks, t0, night) }.value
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
        guard allowed == true else { return }
        for (i, a) in res.enumerated() {
            let c = UNMutableNotificationContent()
            c.title = a.name
            c.body = a.text
            c.sound = .default
            c.threadIdentifier = "pet." + a.pet
            if a.pet == Forecast.homeKey { c.userInfo = ["open": "sitter"] }          // 0.14.32: 누르면 펫시터 화면
            let trig = UNTimeIntervalNotificationTrigger(timeInterval: max(5, a.at - t0), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "af.\(a.pet).\(a.kind).\(i)", content: c, trigger: trig))
        }
    }
}

extension PhoneModel {
    /// 화면에 보일 지금 모습과 알림 계획 (어느 스레드에서나)
    nonisolated static func plan(_ fam: Family, _ asks: [Sitter.Request], _ t0: Double, _ night: Bool) -> (list: [PetState], home: Household, res: [PlannedAlert]) {
        var list: [PetState] = []
        var plan: [PlannedAlert] = []
        // 지금까지 따라잡기 (팸마다, 패드·똥은 가족이 함께 씀 — 0.11.0). 부탁은 부탁한 때에 맞춰 (비전과 같은 계산)
        var caught = fam
        caught.catchUp(t0, risk: false, sitter: asks.filter { $0.at <= t0 })
        for saved in fam.pets {
            guard let c = caught.pet(saved.id) else { continue }
            var now = caught.view(c)
            if saved.together { now.together = true }
            list.append(now)
            // 비전에서 함께하는 동안은 그 팸의 폰 알림을 울리지 않음 (알릴 일은 비전 안에서). 비전 소식이 끊겨도 2시간 뒤부터는 다시 알림
            // 방금 비전에서 나왔으면 30분은 쉬었다가 (나오자마자 폰이 울리지 않게)
            let quiet = saved.together ? saved.lastSim + 2 * 3600 : (t0 - saved.lastSim < 1800 ? saved.lastSim + 1800 : 0)
            // 0.13.65: 소식 그대로(그 소식이 셈한 때부터) 앞으로를 셈 — 같은 소식을 받은 폰은 언제 다시 셈해도 같은 알림 (지난 것은 뺌)
            plan += Forecast.plan(from: fam.view(saved), now: t0, night: night, quietUntil: quiet).map { var a = $0; a.pet = saved.id; a.name = saved.name; return a }
        }
        // 0.14.32: 패드·모래가 다 찼을 때 알림은 가족 살림 하나로 (팸마다 따로 셈하면 함께 쓰는 패드를 저마다 따로 써서 때가 어긋났음).
        // 함께하는 중이거나 막 나왔으면 쉬었다가 (팸 알림과 같은 규칙)
        let quietHome = fam.pets.map { $0.together ? $0.lastSim + 2 * 3600 : (t0 - $0.lastSim < 1800 ? $0.lastSim + 1800 : 0) }.max() ?? 0
        plan += Forecast.household(from: fam, sitter: asks, now: t0, night: night, quietUntil: quietHome)
        // 여러 팸 알림을 한데 모아 때 순서로 (같은 때 몰리지 않게 10분 간격, iOS 예약 한도 64 안)
        plan.sort { $0.at < $1.at }
        var res: [PlannedAlert] = []
        var lastAt = -1e9
        for var a in plan {
            if a.at - lastAt < 600 { a.at = lastAt + 600 }
            lastAt = a.at
            res.append(a)
            if res.count >= 60 { break }
        }
        return (list, caught.home, res)
    }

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

/// 알림 계획: 앞으로 하루(30시간)를 10분씩 흘려 보며, 무슨 일이 언제 생기고 그대로 두면 얼마나 이어지는지 미리 셈.
/// 처음 그렇게 될 때 알리고, 그대로 두면 몇 시간마다 다시(점점 간절하게) 알림 — 0.9 까지는 종류마다 처음 한 번만 울려,
/// 새벽에 밥을 준 뒤 오후까지 알림이 하나뿐이었음. 비전 앱이 새 상태를 올릴 때마다 처음부터 다시 셈
enum Forecast {
    // 0.14.32: 패드·모래 다 참('potty')은 팸마다가 아니라 가족 살림으로 (household)
    static let kinds = ["food", "water", "fun", "love", "mess", "health", "care"]
    /// 다시 알리는 간격 (시간)
    private static let again: [String: Double] = ["food": 3, "water": 3, "fun": 4, "love": 4, "mess": 3, "potty": 5, "health": 6, "care": 12]
    private static let maxAgain = 3

    private static func bad(_ k: String, _ p: PetState) -> Bool {
        let st = Stage.of(p.age(), p.breed.kind)
        let grown = st.rawValue >= Stage.social.rawValue
        switch k {
        case "food": return p.food < 0.25
        case "water": return grown && p.water < 0.25
        case "fun": return grown && !p.asleep && p.fun < 0.2
        case "love": return !p.asleep && p.love < 0.2
        case "mess": return p.poops > 0
        case "potty": return p.breed.kind == .cat ? p.placed.contains("litterbox") && p.litterUses == 0 : p.placed.contains("pad") && p.padUses == 0
        case "care": return Care.summary(p) != nil          // 접종·약·양치·검진 때 / 앓는 병 (0.13.8)
        default: return p.health < 0.5
        }
    }

    private static func text(_ k: String, _ p: PetState, _ n: Int, _ r: Double) -> String {
        let pick = { (l: [String]) in l[min(l.count - 1, Int(r * Double(l.count)))] }
        let nm = p.name + josa(p.name)
        if k == "care" {
            // 앓으면 모습과 낫는 법, 아니면 챙길 것 (늦었으면 늦었다고)
            if let i = Care.ills[p.ill] { return "\(nm) \(i.name)에 걸린 것 같아요 · \(i.sign) · \(i.cure)이 필요해요" }
            let d = Care.dues(p)
            guard let f = d.first else { return "\(p.name) 건강 관리" }
            let more = d.count > 1 ? " 외 \(d.count - 1)가지" : ""
            return "\(p.name) · \(f.text)" + (f.late ? " (늦었어요)" : "") + more          // 0.14.8: 늘 붙던 '늦어지면 병에…' 뺌
        }
        let baby = Stage.of(p.age(), p.breed.kind).rawValue < Stage.social.rawValue
        // 같은 상황도 그때그때 다르게, 다시 알릴수록 더 간절하게
        var say: [String]
        if p.breed.kind == .cat {
            // 고양이 (0.12.0): 낑낑 대신 야옹, 놀자고 엉덩이 대신 장난감·창밖
            switch k {
            case "food":
                say = baby ? (n == 0 ? ["젖을 찾아요", "가늘게 울며 젖을 찾고 있어요", "배가 고픈지 꼬물거려요"] : ["아직도 젖을 찾아요", "배고파서 크게 울어요"])
                           : (n == 0 ? ["배고파해요", "밥그릇 앞에 앉아 기다리고 있어요", "야옹 하며 밥을 찾아요"] : ["아직 배고파해요", "빈 밥그릇 옆에서 기다리고 있어요", "배고파서 자꾸 야옹거려요"])
            case "water": say = n == 0 ? ["목말라해요", "빈 물그릇 앞에 앉아 있어요"] : ["아직 목말라해요", "물그릇을 앞발로 건드려요"]
            case "fun": say = n == 0 ? ["심심해해요", "창밖을 보며 꼬리를 까딱여요", "장난감을 앞발로 툭 치다 멈췄어요"] : ["많이 심심해해요", "낚싯대를 기다리고 있어요"]
            case "love": say = n == 0 ? ["보고 싶어 해요", "문 쪽을 바라보며 기다려요", "작게 야옹 하며 기다리고 있어요"] : ["아직 기다리고 있어요", "많이 보고 싶어 해요"]
            case "mess": say = n == 0 ? ["실수를 했어요. 치워 주세요", "바닥에 실수를 했어요"] : ["치울 것이 남아 있어요"]
            case "potty": say = ["모래 화장실이 더러워요. 모래를 갈아 주세요"]
            default: say = n == 0 ? ["기운이 없어 보여요", "웅크린 채 꼼짝하지 않아요"] : ["아직 기운이 없어요"]
            }
            return "\(p.name + josa(p.name)) " + pick(say)
        }
        switch k {
        case "food":
            say = baby ? (n == 0 ? ["젖을 찾아요", "낑낑대며 젖을 찾고 있어요", "배가 고픈지 꼬물거려요"] : ["아직도 젖을 찾아요", "배고파서 크게 울어요"])
                       : (n == 0 ? ["배고파해요", "밥그릇 앞을 서성이고 있어요", "빈 밥그릇을 코로 밀고 있어요"]
                                 : ["아직 배고파해요", "빈 밥그릇 옆에서 기다리고 있어요", "배고파서 낑낑대요"])
        case "water": say = n == 0 ? ["목말라해요", "빈 물그릇을 핥고 있어요", "물을 찾고 있어요"] : ["아직 목말라해요", "물그릇 앞에서 기다려요"]
        case "fun": say = n == 0 ? ["심심해해요", "놀자고 엉덩이를 들고 있어요", "혼자 장난감을 굴리다 멈췄어요"] : ["많이 심심해해요", "장난감을 물고 문 앞에서 기다려요"]
        case "love": say = n == 0 ? ["보고 싶어 해요", "문 쪽을 바라보며 기다려요", "작게 낑낑대며 기다리고 있어요"] : ["아직 기다리고 있어요", "많이 보고 싶어 해요"]
        case "mess": say = n == 0 ? ["실수를 했어요. 치워 주세요", "바닥에 실수를 했어요"] : ["치울 것이 남아 있어요"]
        case "potty": say = ["패드가 가득 찼어요. 갈아 주세요"]
        default: say = n == 0 ? ["기운이 없어 보여요", "축 처져 있어요"] : ["아직 기운이 없어요"]
        }
        return "\(nm) " + pick(say)
    }

    /// 이름 끝 글자에 받침이 있으면 '이가'(깨몽이가), 없으면 '가'(몽이가) — 받침 있는 이름은 부를 때 '이'를 붙임
    static func josa(_ name: String) -> String {
        guard let c = name.unicodeScalars.last, c.value >= 0xAC00, c.value <= 0xD7A3 else { return "가" }
        return (c.value - 0xAC00) % 28 == 0 ? "가" : "이가"
    }

    /// 같은 소식이면 어느 폰에서 셈해도 같은 값 (0.13.65) — 전엔 알림 때(±10분)·문구·아침 미룸(7시 0~20분)을 폰마다 따로 무작위로 골랐고,
    /// '이미 울린 알림' 기록도 폰마다 달라(언제 깨어 다시 셈했는지에 따라) 남편·아내 폰의 알림이 서로 달랐음
    static func roll(_ key: String) -> Double {
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        h ^= h >> 29; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 32
        return Double(h % 1_000_000) / 1_000_000
    }

    /// 알림 계획: 소식이 셈한 때(cur.lastSim)부터 10분씩 흘려 보며 무슨 일이 언제 생기는지 셈하고, 지금 뒤의 것만 예약.
    /// 기준이 '지금'이 아니라 소식이라, 같은 소식을 받은 폰들은 언제 다시 셈해도 같은 계획이 나옴
    static func plan(from cur: PetState, now: Double, night: Bool, quietUntil: Double) -> [PlannedAlert] {
        var out: [PlannedAlert] = []
        var state: [String: (on: Bool, last: Double, n: Int)] = [:]
        for k in kinds { state[k] = (false, 0, 0) }
        var p = cur
        // 너무 오래된 소식이면 (이틀 넘게) 하루 단위로 건너뛰어 따라잡은 뒤부터 (그 사이 알림은 이미 지났음)
        var t = cur.lastSim
        if now - t > 48 * 3600 { t += floor((now - 36 * 3600 - t) / 86400) * 86400; p.catchUp(t, risk: false) }
        let start = t
        var poops = cur.poops
        let end = now + 30 * 3600
        let base = cur.id + "|" + String(Int(cur.lastSim))
        while t < end {
            let first = t == start
            for k in kinds {
                guard var st = state[k] else { continue }
                var isBad = bad(k, p)
                if k == "mess" { isBad = p.poops > poops || (first && p.poops > 0) }
                if !isBad && k != "mess" { st.on = false; st.n = 0; state[k] = st; continue }
                if !isBad { continue }
                let gap = (again[k] ?? 3) * 3600
                if !st.on || (st.n <= maxAgain && t - st.last >= gap) {
                    if st.on && st.n > maxAgain { continue }
                    let n = st.on ? st.n : 0
                    let key = base + "|" + k + "|" + String(Int(t))
                    var at = first ? start + 5 : t + (roll(key) - 0.5) * 1200
                    at = max(at, start + 5, quietUntil)
                    if !night { at = daytime(at, roll(key + "m")) }
                    out.append(PlannedAlert(kind: k, at: at, text: text(k, p, n, roll(key + "t")), n: n))
                    st = (true, t, n + 1)
                    state[k] = st
                }
            }
            poops = p.poops
            t += 600
            p.catchUp(t, risk: false)
        }
        // 같은 때 몰리지 않게 (20분 간격) + 밤에 미뤄진 같은 종류는 하나만 → 지난 것은 빼고 iOS 예약 한도(64) 안
        out.sort { $0.at < $1.at }
        var res: [PlannedAlert] = []
        var lastAt = -1e9
        var seen = Set<String>()
        for var a in out {
            let key = "\(a.kind)@\(Int(a.at / 1800))"
            if seen.contains(key) { continue }
            seen.insert(key)
            if a.at - lastAt < 20 * 60 { a.at = lastAt + 20 * 60 }
            lastAt = a.at
            if a.at <= now { continue }
            res.append(a)
            if res.count >= 48 { break }
        }
        return res
    }

    /// 가족 살림 알림의 이름표 (PlannedAlert.pet)
    static let homeKey = "home"

    /// 0.14.32 (형선님 12/20 '때맞춰 알림이 와야'): 패드·모래가 다 차는 때를 가족 살림 하나로 셈 — 함께 쓰는 패드를 모든 팸이 같이 쓰는 대로
    /// (Family.catchUp, 비전과 같은 계산 · 안 켠 동안의 주사위도 같은 값 PetState.det). 아직 반영 안 된 펫시터 부탁은 그 때에 넣어 셈.
    /// 다 차면 알리고, 그대로면 5시간마다 두 번 더. 보관함에 여분이 없으면 '미리 사 두세요'
    static func household(from fam: Family, sitter: [Sitter.Request], now: Double, night: Bool, quietUntil: Double) -> [PlannedAlert] {
        let dogs = fam.pets.contains { $0.breed.kind != .cat }, cats = fam.pets.contains { $0.breed.kind == .cat }
        guard dogs || cats else { return [] }
        var f = fam
        var t = fam.pets.map(\.lastSim).min() ?? now
        if now - t > 48 * 3600 { t += floor((now - 36 * 3600 - t) / 86400) * 86400; f.catchUp(t, risk: false, sitter: sitter.filter { $0.at <= t }) }
        let start = t, end = now + 30 * 3600
        let base = homeKey + "|" + String(Int(fam.pets.map(\.lastSim).max() ?? 0))
        var st: [String: (on: Bool, last: Double, n: Int)] = ["pad": (false, 0, 0), "litter": (false, 0, 0)]
        var out: [PlannedAlert] = []
        while t < end {
            for k in ["pad", "litter"] {
                let h = f.home
                let full = k == "pad" ? dogs && h.placed.contains("pad") && (h.padUses == 0 || h.padTears > 0)
                                      : cats && h.placed.contains("litterbox") && h.litterUses == 0
                guard var s = st[k] else { continue }
                if !full { st[k] = (false, 0, 0); continue }
                if s.on && (s.n > 2 || t - s.last < 5 * 3600) { continue }
                let key = base + "|" + k + "|" + String(Int(t))
                var at = t == start ? start + 5 : t + (roll(key) - 0.5) * 1200
                at = max(at, start + 5, quietUntil)
                if !night { at = daytime(at, roll(key + "m")) }
                let spare = h.count(k == "pad" ? "pad" : "litter") > 0
                let what = k == "pad" ? (h.padTears > 0 && h.padUses > 0 ? "배변 패드가 뜯겨서 못 써요" : "배변 패드가 다 찼어요")
                                      : "모래 화장실이 다 더러워졌어요"
                let tail = spare ? "펫시터에게 갈아 달라고 할 수 있어요"
                                 : "보관함에 새 \(k == "pad" ? "패드" : "모래")가 없어요 · 비전에서 미리 사 두세요"
                out.append(PlannedAlert(kind: k, at: at, text: what + " · " + tail, n: s.n, pet: homeKey, name: "어나더 팸"))
                s = (true, t, s.on ? s.n + 1 : 1)
                st[k] = s
            }
            t += 600
            f.catchUp(t, risk: false, sitter: sitter.filter { $0.at <= t })
        }
        return out.filter { $0.at > now }.sorted { $0.at < $1.at }
    }

    /// 밤 23시~7시면 아침 7시로 미룸
    private static func daytime(_ t: Double, _ r: Double) -> Double {
        let cal = Calendar.current
        let d = Date(timeIntervalSince1970: t)
        let h = cal.component(.hour, from: d)
        guard h >= 23 || h < 7 else { return t }
        var day = cal.startOfDay(for: d)
        if h >= 23 { day = cal.date(byAdding: .day, value: 1, to: day) ?? day }
        return (cal.date(bySettingHour: 7, minute: Int(r * 20.99), second: 0, of: day) ?? d).timeIntervalSince1970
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
