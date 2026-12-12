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
    /// `lenient`: an answered call must open even when the gate has no answer yet (app just woken); only a stored "no" refuses.
    static func makeViewController(account: String, lenient: Bool = false) -> UIViewController? {
        // M9: every entry goes through the plan gate (the menu may hold a stale entry after the 24 h refresh)
        guard lenient ? !M9TalkPlanGate.shared.isKnownUnavailable(account: account) : M9TalkPlanGate.shared.isAvailable(account: account),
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
        openedOnlyForCall = false
        guard let host = presented else { completion?(); return }
        NCRoomsManager.shared.chatViewController?.leaveChat()
        (host as? NCSplitViewController)?.getActiveChatViewController()?.leaveChat()
        guard let presenter = host.presentingViewController else { completion?(); return }
        presenter.dismiss(animated: animated, completion: completion)
    }

    // MARK: - Opening the host for a call (answer from CallKit, push, any state of the app)

    #if DEBUG || M9_CALLS_TEST
    /// Test only: the call screen present is swallowed as UIKit does when it refuses (no completion ever).
    static var refuseCallPresentForTest = false
    #endif

    /// True when `ensurePresented` had to open the host (the user was not in Conversas): closes after the call.
    static var openedOnlyForCall = false

    /// Runs `attempt`, and calls `completion` exactly once: with the attempt's answer, or false after `timeout`.
    /// UIKit refuses a present from a view that is not in the window and then never calls the completion; this is the
    /// seam that turns that silence into a failure.
    static func guarded(_ step: String, timeout: TimeInterval, attempt: (@escaping (Bool) -> Void) -> Void, completion: @escaping (Bool) -> Void) {
        var finished = false
        let finish: (Bool) -> Void = { ok in
            guard !finished else { return }
            finished = true
            NCLog.log("M9 answer: \(step) \(ok ? "ok" : "failed or timed out")")
            completion(ok)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(false) }
        attempt(finish)
    }

    /// Topmost view controller of the app window (nil while there is no window yet).
    static func topPresenter() -> UIViewController? {
        guard var top = UIApplication.shared.mainAppWindow?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    /// Opens the Conversas host for the account of a Talk push (`user@server`), from any state, and calls back (main
    /// thread, once) with true when the host is on screen, false when it could not be (no account, gate says no, no
    /// window, present refused: `timeout`). The host account is resolved from the Talk account id, not taken from
    /// the global `hostAccount`, which a later push may have changed.
    static func ensurePresented(talkAccountId: String, timeout: TimeInterval = 8, completion: @escaping (Bool) -> Void) {
        let started = Date()
        var settled: Bool? // the guarded answer: a present that completes after a false must not leave an orphan host
        NCLog.log("M9 answer: ensure host for \(talkAccountId), presented=\(presented != nil) hostAccountSet=\(!M9TalkAccountBridge.hostAccount.isEmpty)")
        guarded("ensure host", timeout: timeout, attempt: { done in
            guard let account = M9TalkAccountBridge.hostAccount(forTalkAccountId: talkAccountId) else {
                NCLog.log("M9 answer: no host account for \(talkAccountId)")
                return done(false)
            }
            if presented != nil, M9TalkAccountBridge.hostAccount == account { return done(true) }
            MainActor.assumeIsolated { close(animated: false) { // main thread: ensurePresented is called from it
                func open() {
                    guard let top = topPresenter() else {
                        // push woke the app without a window yet: wait for the scene
                        return DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if Date().timeIntervalSince(started) < timeout { open() } }
                    }
                    guard let native = makeViewController(account: account, lenient: true) else {
                        NCLog.log("M9 answer: host not built (credential missing or plan says no)")
                        return done(false)
                    }
                    top.present(native, animated: false) {
                        if settled == false {
                            NCLog.log("M9 answer: host presented after the timeout, closing it")
                            return close(animated: false) // also resets openedOnlyForCall
                        }
                        openedOnlyForCall = true
                        done(true)
                    }
                }
                open()
            } }
        }, completion: { ok in settled = ok; completion(ok) })
    }

    /// After a call that opened the host only for itself: back to where the user was (Files).
    static func closeIfOpenedForCall() {
        guard openedOnlyForCall else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard NCRoomsManager.shared.callViewController == nil, openedOnlyForCall else { return }
            NCLog.log("M9 answer: call ended, closing the host opened for it")
            MainActor.assumeIsolated { close(animated: true) }
        }
    }
}
