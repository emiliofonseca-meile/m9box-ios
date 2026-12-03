import Foundation

// M9: end-to-end encryption of calls (vodozemac / "TalkOlm" package) is not part of the first phase.
// The upstream file WebRTC/CallEncryptionVodozemac.swift stays in the tree but is not compiled; this stand-in keeps the
// `OlmAccountProtocol` seam, so a Box that turned call E2EE on simply gets no encrypted session (design doc, section 8).
struct M9OlmUnavailableError: Error {}

final class VodozemacOlmAccount: OlmAccountProtocol {
    let identityKey: String = ""

    func createOneTimeKey() -> String? { nil }

    func createOutboundSession(theirIdentityKey: String, theirOneTimeKey: String) throws -> OlmSessionProtocol {
        throw M9OlmUnavailableError()
    }

    func createInboundSession(preKeyMessage: OlmMessage) throws -> (session: OlmSessionProtocol, plaintext: String) {
        throw M9OlmUnavailableError()
    }
}
