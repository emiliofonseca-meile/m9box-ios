import Foundation

/// M9: User-Agent of the whole Conversas code (HTTP, image downloads, signaling, push proxy).
/// It is the one of the embedded Talk code, with the version of the upstream it was copied from (talk-ios), never
/// the app version: the server (spreed `CanUseTalkMiddleware`) refuses with 426 a Talk client older than its minimum,
/// and it only marks the session as alive on the chat long poll (`isMobileApp`, no push for the open chat) when the
/// User-Agent is the Talk one (design 03/12, section 9). Keep in sync with the talk-ios tag in `import-talk.sh`.
enum M9TalkUserAgent {
    static let upstreamVersion = "25.1.0"
    static let value = "Mozilla/5.0 (iOS) Nextcloud-Talk v\(upstreamVersion)"
}
