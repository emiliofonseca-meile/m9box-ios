import Foundation
import Intents

/// M9: Siri intents are out of the first phase (design doc, section 8). The upstream Siri/NCIntentController.swift
/// stays in Unused/, this stand-in keeps the call sites of the chat and of the notifications compiling and does nothing.
final class NCIntentController: NSObject {
    private static let shared = NCIntentController()

    static func sharedInstance() -> NCIntentController { shared }

    func getInteractionFor(_ room: NCRoom, withTitle title: String, withCompletionBlock block: @escaping (INSendMessageIntent?) -> Void) {
        block(nil)
    }

    func donateSendMessageIntent(for room: NCRoom) {}
}
