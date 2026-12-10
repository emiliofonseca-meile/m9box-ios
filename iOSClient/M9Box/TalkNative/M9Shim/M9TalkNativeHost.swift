import UIKit

/// M9: entry point of the native Conversas (the Talk code compiled inside the app).
enum M9TalkNativeHost {

    /// Set only by `makeViewController` (internal, not private, for the unit tests).
    weak static var host: UIViewController?

    /// The Talk split view while it is really on screen (nil otherwise); lets the account switch follow live.
    /// `NCUserInterfaceController.mainViewController` keeps the split alive after the dismissal, so the weak
    /// reference alone is not enough: it must still have a presenter and not be on its way out.
    static var presented: UIViewController? {
        guard let host, host.presentingViewController != nil, !host.isBeingDismissed else { return nil }
        return host
    }

    /// Builds the Talk's split view (conversation list + chat) for the host account, ready to be presented full screen.
    /// Returns nil when the account has no credential or the storyboard is missing.
    static func makeViewController(account: String) -> UIViewController? {
        // M9: every entry goes through the plan gate (the menu may hold a stale entry after the 24 h refresh)
        guard M9TalkPlanGate.shared.isAvailable(account: account),
              M9TalkAccountBridge.prepare(hostAccount: account) != nil else { return nil }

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
        host = split
        return split
    }

    /// Closes the Conversas. The host is the split view itself, whose own `dismiss` is a no-op when nothing sits on top
    /// of it, so it is the presenter that dismisses. Leaves the chat first (ends the long poll and the joined session).
    @MainActor
    static func close(animated: Bool = true, completion: (() -> Void)? = nil) {
        guard let host = presented else { completion?(); return }
        NCRoomsManager.shared.chatViewController?.leaveChat()
        (host as? NCSplitViewController)?.getActiveChatViewController()?.leaveChat()
        guard let presenter = host.presentingViewController else { completion?(); return }
        presenter.dismiss(animated: animated, completion: completion)
    }
}
