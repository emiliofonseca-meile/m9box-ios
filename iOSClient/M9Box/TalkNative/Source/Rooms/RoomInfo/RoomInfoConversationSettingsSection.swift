//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoConversationSettingsSection: View {
    let hostingWrapper: HostingControllerWrapper

    @Binding var room: NCRoom

    @State var bots: [Bot]?

    var body: (some View)? {
        Section(header: Text("Conversation settings", tableName: "Talk")) {
            if room.supportsMessageExpirationModeration {
                ActionPicker(selection: $room.messageExpiration, action: { newValue in
                    await setMessageExpiration(to: newValue)
                }, label: {
                    ImageSublabelView(image: Image(systemName: "timer")) {
                        Text("Message expiration", tableName: "Talk")
                    }
                }, content: {
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expirationOff)).tag(NCMessageExpiration.expirationOff)
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expiration4Weeks)).tag(NCMessageExpiration.expiration4Weeks)
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expiration1Week)).tag(NCMessageExpiration.expiration1Week)
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expiration1Day)).tag(NCMessageExpiration.expiration1Day)
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expiration8Hours)).tag(NCMessageExpiration.expiration8Hours)
                    Text(verbatim: NCRoom.stringFor(messageExpiration: .expiration1Hour)).tag(NCMessageExpiration.expiration1Hour)

                    // Fallback in case a value was set, that is not a default value
                    if NCRoom.stringFor(messageExpiration: room.messageExpiration).isEmpty {
                        Button(action: {}, label: {
                            Text("Custom", tableName: "Talk", comment: "Custom message expiration")
                            Text(verbatim: "\(room.messageExpiration.rawValue)s")
                        }).tag(room.messageExpiration)
                    }
                })
            }

            if room.supportsBanningModeration {
                Button(action: {
                    hostingWrapper.pushViewController(BannedActorTableViewController(room: room), animated: true)
                }, label: {
                    // Add disclosure chevron on button
                    NavigationLink(destination: EmptyView(), label: {
                        ImageSublabelView(image: Image(systemName: "person.badge.minus")) {
                            Text("Banned users and guests", tableName: "Talk")
                        }
                    })
                }).foregroundStyle(.primary)
            }

            if room.supportsBotsModeration, !room.isClassified {
                Button(action: {
                    hostingWrapper.pushViewController(BotsTableViewController(room: room, bots: bots ?? []), animated: true)
                }, label: {
                    if let bots {
                        // Add disclosure chevron on button
                        NavigationLink(destination: UserStatusSwiftUIView(userStatus: NCUserStatus()), label: {
                            ImageSublabelView(image: Image("custom.laptopcomputer.badge.person.crop")) {
                                HStack {
                                    Text("Bots", tableName: "Talk")
                                    Spacer()
                                    let activeBots = bots.count(where: { $0.state != .disabled })

                                    if activeBots == 0 {
                                        Text("No active bots", tableName: "Talk").foregroundStyle(.secondary)
                                    } else {
                                        let sublabelText = String.localizedStringWithFormat(TalkLocalizedString("%ld active bots", comment: "'5 active bots' in this conversation"), activeBots)
                                        Text(sublabelText).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        })
                    } else {
                        ImageSublabelView(image: Image("custom.laptopcomputer.badge.person.crop")) {
                            HStack {
                                Text("Bots", tableName: "Talk")
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                })
                .foregroundStyle(.primary)
                .task {
                    self.getBots()
                }
            }

            if room.canModerate {
                // Classified conversations cannot be opened up to other users.
                if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.listableRooms), !room.isClassified {
                    let listable = Binding<Bool>(get: {
                        self.room.listable != .participantsOnly
                    }, set: {
                        self.room.listable = $0 ? .regularUsersOnly : .participantsOnly
                    })

                    ActionToggle(isOn: listable, action: { newValue in
                        await setListableScope(to: newValue ? .regularUsersOnly : .participantsOnly)
                    }, label: {
                        ImageSublabelView(image: Image(systemName: "list.bullet")) {
                            Text("Open conversation to registered users", tableName: "Talk")
                        }
                    })

                    if listable.wrappedValue, NCSettingsController.sharedInstance().isGuestsAppEnabled() {
                        let listableEveryone = Binding<Bool>(get: {
                            self.room.listable == .everyone
                        }, set: {
                            self.room.listable = $0 ? .everyone : .regularUsersOnly
                        })

                        ActionToggle(isOn: listableEveryone, action: { newValue in
                            await setListableScope(to: newValue ? .everyone : .regularUsersOnly)
                        }, label: {
                            ImageSublabelView(image: Image(uiImage: UIImage())) {
                                Text("Also open to guest app users", tableName: "Talk")
                            }
                        })
                    }
                }

                if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.mentionPermissions) {
                    let mentionPermission = Binding<Bool>(get: {
                        self.room.mentionPermissions == .everyone
                    }, set: {
                        self.room.mentionPermissions = $0 ? .everyone : .moderatorsOnly
                    })

                    ActionToggle(isOn: mentionPermission, action: { newValue in
                        setMentionPermissions(to: newValue ? .everyone : .moderatorsOnly)
                    }, label: {
                        ImageSublabelView(image: Image(systemName: "at.circle")) {
                            Text("Allow participants to mention @all", tableName: "Talk", comment: "'@all' should not be translated")
                        }
                    })
                }

                if NCDatabaseManager.sharedInstance().serverHasTalkCapability(.readOnlyRooms) {
                    let readOnly = Binding<Bool>(get: {
                        self.room.readOnlyState == .readOnly
                    }, set: {
                        self.room.readOnlyState = $0 ? .readOnly : .readWrite
                    })

                    ActionToggle(isOn: readOnly, action: { newValue in
                        await setReadOnlyState(to: newValue ? .readOnly : .readWrite)
                    }, label: {
                        ImageSublabelView(image: Image(systemName: "lock.square")) {
                            Text("Lock conversation", tableName: "Talk")
                        }
                    })
                }
            }

            if room.type != .changelog, room.type != .noteToSelf {
                Button(action: {
                    NCUserInterfaceController.sharedInstance().presentShareLinkDialog(for: room, inViewContoller: nil, for: nil)
                }, label: {
                    ImageSublabelView(image: Image(systemName: "square.and.arrow.up")) {
                        Text("Share link", tableName: "Talk")
                    }
                }).foregroundStyle(.primary)
            }
        }
    }

    func setMessageExpiration(to newValue: NCMessageExpiration) async {
        do {
            try await NCAPIController.sharedInstance().setMessageExpiration(messageExpiration: newValue, forRoom: room.token, forAccount: room.account!)
        } catch {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not set message expiration time", comment: ""), withMessage: nil)
        }

        NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
    }

    func setListableScope(to newScope: NCRoomListableScope) async {
        do {
            try await NCAPIController.sharedInstance().setListableScope(scope: newScope, forRoom: room.token, forAccount: room.account!)
        } catch {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change listable scope of the conversation", comment: ""), withMessage: nil)
        }

        NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
    }

    func setMentionPermissions(to newPermission: NCRoomMentionPermissions) {
        NCAPIController.sharedInstance().setMentionPermissions(newPermission, forRoom: room.token, forAccount: room.account!) { error in
            if error != nil {
                NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change mention permissions of the conversation", comment: ""), withMessage: nil)
            }

            NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
        }
    }

    func setReadOnlyState(to newState: NCRoomReadOnlyState) async {
        do {
            try await NCAPIController.sharedInstance().setReadOnlyState(state: newState, forRoom: room.token, forAccount: room.account!)
        } catch {
            NCUserInterfaceController.sharedInstance().presentAlert(withTitle: TalkLocalizedString("Could not change read-only state of the conversation", comment: ""), withMessage: nil)
        }

        NCRoomsManager.shared.updateRoom(room.token, forAccount: room.account!)
    }

    func getBots() {
        Task {
            self.bots = try? await NCAPIController.sharedInstance().getBots(forRoom: room.token, forAccount: room.account!)
        }
    }
}
