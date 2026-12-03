import UIKit

/// M9: entry point of the native Conversas (the Talk code compiled inside the app).
enum M9TalkNativeHost {

    /// The Talk split view while it is on screen (nil otherwise); lets the account switch follow live.
    private(set) weak static var presented: UIViewController?

    /// Builds the Talk's split view (conversation list + chat) for the host account, ready to be presented full screen.
    /// Returns nil when the account has no credential or the storyboard is missing.
    static func makeViewController(account: String) -> UIViewController? {
        guard M9TalkAccountBridge.prepare(hostAccount: account) != nil else { return nil }

        // Same order as the upstream AppDelegate: settings (database) first, then the rooms manager.
        _ = NCSettingsController.sharedInstance()
        _ = NCRoomsManager.shared
        M9TalkRealm.assertDefaultRealmIsNotTheTalk()

        guard let split = UIStoryboard(name: "TalkMain", bundle: nil).instantiateInitialViewController() as? NCSplitViewController else { return nil }
        let ui = NCUserInterfaceController.sharedInstance()
        ui.mainViewController = split
        ui.roomsTableViewController = split.viewControllers.first?.children.first as? RoomsTableViewController
        split.displayModeButtonVisibility = .never
        split.modalPresentationStyle = .fullScreen

        NCConnectionController.shared.checkAppState()
        presented = split
        return split
    }
}
