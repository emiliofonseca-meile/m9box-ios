//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoNotificationSection: View {
    @Binding var room: NCRoom

    var body: (some View)? {
        guard room.type != .changelog, room.type != .noteToSelf else {
            return Body.none
        }

        return Section(header: Text("Notifications", tableName: "Talk")) {
            if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.notificationLevels) {
                // TODO: Rework the layout into ActionPicker
                ImageSublabelView(image: Image(systemName: "bell")) {
                    HStack {
                        Text("Chat messages", tableName: "Talk")
                        Spacer()
                        ActionPicker(selection: $room.notificationLevel, action: { newValue in
                            await setNotificationLevel(toLevel: newValue)
                        }, label: {}, content: {
                            Text(verbatim: NCRoom.stringFor(notificationLevel: .always)).tag(NCRoomNotificationLevel.always)
                            Text(verbatim: NCRoom.stringFor(notificationLevel: .mention)).tag(NCRoomNotificationLevel.mention)
                            Text(verbatim: NCRoom.stringFor(notificationLevel: .never)).tag(NCRoomNotificationLevel.never)
                        })
                    }
                }
            }

            if NCDatabaseManager.sharedInstance().roomHasTalkCapability(.notificationCalls, for: room), room.supportsCalling {
                ActionToggle(isOn: $room.notificationCalls, action: { newValue in
                    await setCallNotifications(toEnabled: newValue)
                }, label: {
                    ImageSublabelView(image: Image(systemName: "phone")) {
                        Text("Calls", tableName: "Talk")
                    }
                })
            }

            if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.importantConversations) {
                ActionToggle(isOn: $room.isImportant, action: { newValue in
                    await setImportantConversation(toEnabled: newValue)
                }, label: {
                    ImageSublabelView(image: Image(systemName: "exclamationmark.bubble")) {
                        Text("Important conversation", tableName: "Talk")
                    } sublabel: {
                        Text("'Do not disturb' user status is ignored for important conversations", tableName: "Talk")
                    }
                })
            }

            if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.sensitiveConversations) {
                ActionToggle(isOn: $room.isSensitive, action: { newValue in
                    await setSensitiveConversation(toEnabled: newValue)
                }, label: {
                    ImageSublabelView(image: Image(systemName: "lock.shield")) {
                        Text("Sensitive conversation", tableName: "Talk")
                    } sublabel: {
                        Text("Message preview will be disabled in conversation list and notifications", tableName: "Talk")
                    }
                })
                // Classified conversations are always sensitive; the backend enforces this, so the toggle is locked on.
                .disabled(room.isClassified)
            }
        }
    }

    func setNotificationLevel(toLevel newLevel: NCRoomNotificationLevel) async {
        let success = await NCAPIController.sharedInstance().setNotificationLevel(level: newLevel, forRoom: room.token, forAccount: room.account!)
        if !success {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change notifications setting", comment: ""), withMessage: nil)
        }

        NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
    }

    func setCallNotifications(toEnabled newValue: Bool) async {
        let success = await NCAPIController.sharedInstance().setCallNotificationLevel(enabled: newValue, forRoom: room.token, forAccount: room.account!)
        if !success {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change call notifications setting", comment: ""), withMessage: nil)
        }

        NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
    }

    func setImportantConversation(toEnabled newValue: Bool) async {
        do {
            let updatedRoom = try await NCAPIController.sharedInstance().setImportantState(enabled: newValue, forRoom: room.token, forAccount: room.account!)
            self.room = updatedRoom!
        } catch {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change important conversation setting", comment: ""), withMessage: nil)
            NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
        }
    }

    func setSensitiveConversation(toEnabled newValue: Bool) async {
        if let updatedRoom = try? await NCAPIController.sharedInstance().setSensitiveState(enabled: newValue, forRoom: room.token, forAccount: room.account!) {
            self.room = updatedRoom
        } else {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change sensitive conversation setting", comment: ""), withMessage: nil)
            NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
        }
    }
}
