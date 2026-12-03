//
// SPDX-FileCopyrightText: 2025 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct RoomInfoSharedItemsSection: View {
    let hostingWrapper: HostingControllerWrapper

    @Binding var room: NCRoom

    var body: (some View)? {
        guard !room.isFederated, NCDatabaseManager.sharedInstance().serverHasTalkCapability(.richObjectListMedia) else {
            return Body.none
        }

        return Section(header: Text("Shared items", tableName: "Talk")) {
            Button(action: {
                hostingWrapper.pushViewController(RoomSharedItemsViewController(room: room), animated: true)
            }, label: {
                // Add disclosure chevron on button
                NavigationLink(destination: EmptyView(), label: {
                    ImageSublabelView(image: Image(systemName: "photo.on.rectangle.angled")) {
                        Text("Images, files, voice messages…", tableName: "Talk")
                    }
                })
            }).foregroundStyle(.primary)
        }
    }
}
