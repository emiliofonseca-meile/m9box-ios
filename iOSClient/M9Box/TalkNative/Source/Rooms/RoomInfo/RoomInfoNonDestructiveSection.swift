//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoNonDestructiveSection: View {
    @Binding var room: NCRoom

    private let archiveConversationText = TalkLocalizedString("Archive conversation", comment: "")
    private let unarchiveConversationText = TalkLocalizedString("Unarchive conversation", comment: "")

    var body: (some View)? {
        guard NCDatabaseManager.sharedInstance().serverHasTalkCapability(.archivedConversationsV2) else {
            return Body.none
        }

        return Section {
            Button(action: archiveConversation) {
                ImageSublabelView(image: Image(systemName: "archivebox")) {
                    Text(room.isArchived ? unarchiveConversationText : archiveConversationText)
                }
            }.foregroundStyle(.primary)
        } footer: {
            if room.isArchived {
                Text("Once a conversation is unarchived, it will be shown by default again.", tableName: "Talk")
            } else {
                Text("Archived conversations are hidden from the conversation list by default. They will only be shown when you open archived conversations list.", tableName: "Talk")
            }
        }
    }

    func archiveConversation() {
        guard let account = room.account else { return }

        let method = room.isArchived ? NCAPIController.sharedInstance().unarchiveRoom : NCAPIController.sharedInstance().archiveRoom

        method(room.token, account) { success in
            if !success {
                NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change archived conversation setting", comment: ""), withMessage: nil)
            }

            NCRoomsManager.shared.updateRoom(room.token, forAccount: account )
        }
    }
}
