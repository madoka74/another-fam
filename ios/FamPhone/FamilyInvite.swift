import UIKit
import CloudKit

/// 가족 초대 (0.13.37): 주인 아이폰에서 애플 기본 공유 화면(UICloudSharingController)을 띄워 링크를 보냄.
/// 받는 사람은 읽기만 (팸 소식·알림). 같은 화면에서 누가 받고 있는지 보고, 공유를 끊을 수도 있음
@MainActor
enum FamilyInvite {
    private static var keep: Delegate?

    static func present() async -> String? {
        let share: CKShare
        do { share = try await CloudSync.zoneShare() } catch {
            return "초대를 만들지 못했어요. 아이클라우드 로그인과 인터넷 연결을 확인해 주세요"
        }
        let c = UICloudSharingController(share: share, container: CloudSync.container)
        c.availablePermissions = [.allowPrivate, .allowReadOnly]
        let d = Delegate()
        keep = d
        c.delegate = d
        guard let top = topController() else { return "화면을 열지 못했어요" }
        top.present(c, animated: true)
        return nil
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var v = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = v?.presentedViewController { v = p }
        return v
    }

    final class Delegate: NSObject, UICloudSharingControllerDelegate {
        func itemTitle(for csc: UICloudSharingController) -> String? { "어나더 팸" }
        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {}
        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {}
    }
}
