//
//  M9 Box - small switches of the native call, in one place.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

enum M9Calls {
    /// Sending the screen (ReplayKit broadcast extension) is wave 2 on iOS. Receiving a shared screen is not affected.
    static let canSendScreen = false

    /// Keep-alive of the signaling for calls (upstream AppDelegate, reduced): the app came to the front, or a call push
    /// arrived. Only with the native calls on; a dead websocket means an answered call that rings and never connects.
    static func resumeSignaling(forAccountId accountId: String? = nil) {
        guard NCBrandOptions.shared.talk_native_calls_enabled else { return }
        NCSettingsController.sharedInstance().forceConnectDisconnectedExternalSignalingControllers(forAccountId: accountId)
    }

    /// The app is being terminated with a call open: end it on the server instead of leaving a "ghost" for 30 s. The
    /// signaling session gets a "bye", then the call and the room session are left over REST. Everything is bounded
    /// (about 3 s): the process has little time, and a failure is only logged.
    @MainActor
    static func leaveCallOnTerminate() {
        guard NCBrandOptions.shared.talk_native_calls_enabled, let call = NCRoomsManager.shared.callViewController else { return }
        let room = call.room
        let account = call.account
        NCLog.log("App terminating inside the call of \(room.token ?? "(unknown)"): leaving it")
        NCSettingsController.sharedInstance().externalSignalingController(forAccountId: account.accountId)?.sendByeAndWait(timeout: 1)
        guard let token = room.token else { return }
        // both requests at once (not chained: the first answer may come on the main queue we are blocking)
        let left = DispatchSemaphore(value: 0)
        NCAPIController.shared.leaveCall(inRoom: token, forAllParticipants: false, forAccount: account) { _ in left.signal() }
        NCAPIController.shared.exitRoom(token, forAccount: account) { _ in left.signal() }
        _ = left.wait(timeout: .now() + 2)
        _ = left.wait(timeout: .now() + 1)
    }
}
