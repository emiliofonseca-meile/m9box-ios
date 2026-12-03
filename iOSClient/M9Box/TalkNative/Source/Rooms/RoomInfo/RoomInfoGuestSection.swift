//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoGuestSection: View {
    @Binding var room: NCRoom

    @State var passwordDialogShown: Bool = false
    @State var password: String = ""

    var body: (some View)? {
        // Guests / public access are not available in classified conversations.
        guard room.canModerate, !room.isClassified else { return Body.none }

        return Section(header: Text("Guests access", tableName: "Talk")) {
            let isPublic = Binding<Bool>(get: {
                self.room.type == .public
            }, set: {
                self.room.type = $0 ? .public : .group
            })

            ActionToggle(isOn: isPublic, action: { makePublic in
                setPublicPrivateState(to: makePublic)
            }, label: {
                ImageSublabelView(image: Image("link").renderingMode(.template)) {
                    Text("Allow guests to join this conversation via link", tableName: "Talk")
                }
            })

            if isPublic.wrappedValue {
                RoomInfoGuestPassword(room: $room)

                if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.sipSupport) {
                    Button(action: resendInvitations) {
                        ImageSublabelView(image: Image(systemName: "envelope")) {
                            Text("Resend invitations", tableName: "Talk")
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    func setPublicPrivateState(to makePublic: Bool) {
        let method = makePublic ? NCAPIController.sharedInstance().makeRoomPublic : NCAPIController.sharedInstance().makeRoomPrivate

        method(room.token, room.account!) { error in
            if error != nil {
                NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change sharing permissions of the conversation", comment: ""), withMessage: nil)
            } else if makePublic {
                NCUserInterfaceController.sharedInstance().presentShareLinkDialog(for: room, inViewContoller: nil, for: nil)
            }

            NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
        }
    }

    func resendInvitations() {
        Task {
            do {
                try await NCAPIController.sharedInstance().resendInvitation(toParticipant: nil, inRoom: room.token, forAccount: room.account!)
                NotificationPresenter.shared().present(text: TalkLocalizedString("Invitations resent", comment: ""), dismissAfterDelay: 5.0, includedStyle: .success)
                NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
            } catch {
                NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not resend email invitations", comment: ""), withMessage: nil)
            }
        }
    }
}
