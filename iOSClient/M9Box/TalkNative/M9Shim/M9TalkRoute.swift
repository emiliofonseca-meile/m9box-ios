import UIKit

/// M9: internal route to Conversas. Replaces the `nextcloudtalk://` deep links (that scheme belongs to the official Talk
/// app, which a Box user does not have) and every place that used to open a Talk link. Everything goes through the plan
/// gate first: an account without Conversas opens nothing.
@MainActor
enum M9TalkRoute {

    enum Target {
        case room(token: String)
        case user(id: String)
        /// `/call/<token>` of the Box: the call itself (the WebView one while native calls are off), else the chat.
        case call(token: String)
        /// A web link of the Box (`/apps/spreed...` or `/call/<token>`).
        case link(URL)
        case home

        var roomToken: String? {
            switch self {
            case .room(let token), .call(let token): return token
            default: return nil
            }
        }
    }

    /// `/call/<token>` or `/apps/spreed...` of the same server as the account.
    static func target(for url: URL, account: String) -> Target? {
        let session = NCSession.shared.getSession(account: account)
        guard let base = URL(string: session.urlBase), url.host?.lowercased() == base.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if let call = parts.firstIndex(of: "call"), call + 1 < parts.count { return .call(token: parts[call + 1]) }
        return parts.contains("spreed") ? .home : nil
    }

    static func open(account: String, target: Target) {
        Task { @MainActor in
            guard await M9TalkPlanGate.shared.ensure(account: account) else { return }
            // M9: native calls off: a call link is the call of today (WebView), over whatever is on screen
            if case .call(let token) = target, !NCBrandOptions.shared.talk_native_calls_enabled {
                presentWebCall(account: account, token: token)
                return
            }
            guard let window = UIApplication.shared.mainAppWindow,
                  var top = window.rootViewController else { return }
            while let next = top.presentedViewController, !next.isBeingDismissed, M9TalkNativeHost.presented == nil || next !== M9TalkNativeHost.presented { top = next }

            if NCBrandOptions.shared.talk_native_enabled {
                openNative(account: account, target: target, over: top)
            } else if let tab = window.rootViewController as? NCMainTabBarController {
                openWebView(account: account, target: target, tab: tab)
            }
        }
    }

    /// The call of the WebView (`/call/<token>`) over whatever is on screen, the native Conversas included: the tab
    /// navigation sits under that full screen host, so a push there would show nothing. Used while
    /// `talk_native_calls_enabled` is off, by the call button of the chat and by "Answer" of the ring.
    nonisolated static func presentWebCall(account: String, token: String) {
        Task { @MainActor in
            guard await M9TalkPlanGate.shared.ensure(account: account),
                  let base = URL(string: NCSession.shared.getSession(account: account).urlBase),
                  let web = M9BoxTalkViewController.make(account: account, url: base.appendingPathComponent("call/\(token)")),
                  var top = UIApplication.shared.mainAppWindow?.rootViewController else { return }
            while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
            let navigation = UINavigationController(rootViewController: web)
            navigation.modalPresentationStyle = .fullScreen
            web.navigationItem.leftBarButtonItem = UIBarButtonItem(title: NSLocalizedString("_close_", comment: ""), primaryAction: UIAction { [weak navigation] _ in
                navigation?.dismiss(animated: true)
            })
            top.present(navigation, animated: true)
        }
    }

    private static func openNative(account: String, target: Target, over top: UIViewController) {
        let session = NCSession.shared.getSession(account: account)
        var components = URLComponents()
        components.scheme = "nextcloudtalk" // only the parameter format of the upstream, it is never opened by the system
        components.host = "open-conversation"
        let server = session.urlBase.hasSuffix("/") ? String(session.urlBase.dropLast()) : session.urlBase
        components.queryItems = [URLQueryItem(name: "server", value: server), URLQueryItem(name: "user", value: session.userId)]
        switch target {
        case .room(let token), .call(let token): components.queryItems?.append(URLQueryItem(name: "withRoomToken", value: token))
        case .user(let id): components.queryItems?.append(URLQueryItem(name: "withUser", value: id))
        case .link, .home: break
        }
        let hasChat = components.queryItems?.contains { $0.name.hasPrefix("with") } == true
        let go = {
            if hasChat, let url = components.url, let comps = NSURLComponents(url: url, resolvingAgainstBaseURL: false) {
                NCUserInterfaceController.sharedInstance().presentChatForURL(comps)
            }
        }
        if M9TalkNativeHost.presented != nil, M9TalkAccountBridge.hostAccount == account {
            go()
            return
        }
        // M9: close the host of the other account first (and only then present), the host itself ignores dismiss
        M9TalkNativeHost.close(animated: false) {
            guard let native = M9TalkNativeHost.makeViewController(account: account) else { return }
            var presenter = top
            if presenter === M9TalkNativeHost.presented || presenter.presentedViewController != nil {
                presenter = UIApplication.shared.mainAppWindow?.rootViewController ?? top
                while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
            }
            presenter.present(native, animated: true) { go() }
        }
    }

    private static func openWebView(account: String, target: Target, tab: NCMainTabBarController) {
        var url: URL?
        if let token = target.roomToken, let base = URL(string: NCSession.shared.getSession(account: account).urlBase) {
            url = base.appendingPathComponent("call/\(token)")
        }
        guard let talk = M9BoxTalkViewController.make(account: account, url: url),
              let navigation = tab.currentNavigationController() else { return }
        navigation.pushViewController(talk, animated: true)
    }
}
