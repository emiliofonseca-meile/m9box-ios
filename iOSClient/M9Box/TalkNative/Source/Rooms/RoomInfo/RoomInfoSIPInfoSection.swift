//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoSIPInfoSection: View {
    @Binding var room: NCRoom

    var body: (some View)? {
        guard room.sipState != .disabled, !room.isClassified else {
            return Body.none
        }

        return Section(header: Text("SIP dial-in", tableName: "Talk")) {
            // TODO: SwiftUI Text does not support data detectors?
            let signalingConfig = NCSettingsController.sharedInstance().signalingConfiguration(forAccountId: room.account!.accountId)
            Text(signalingConfig?.sipDialinInfo ?? "")

            HStack {
                Text("Meeting ID", tableName: "Talk")
                Spacer()
                Text(verbatim: room.token).foregroundStyle(.secondary)
            }

            HStack {
                Text("Your PIN", tableName: "Talk")
                Spacer()
                Text(verbatim: room.attendeePin).foregroundStyle(.secondary)
            }
        }
    }
}
