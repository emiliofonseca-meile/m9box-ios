//
// SPDX-FileCopyrightText: 2023 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

// M9: SwiftUI literals read the Talk table (Text tableName:, TalkLocalizedString); the default table has no Conversas strings.
import SwiftUI
import NextcloudKit

struct UserStatusMessageSwiftUIView: View {

    @Environment(\.dismiss) var dismiss
    @Binding var changed: Bool
    @State var showClearAtAlert: Bool = false

    @State private var selectedPredefinedMessageId: String?
    @State private var predefinedStatuses: [NKUserStatus] = []

    @State private var selectedIcon: String = ""
    @State private var selectedMessage: String = ""
    @State private var selectedClearAt: Double = 0
    @State private var selectedClearAtString: String = ""

    @State private var userHasStatusSet: Bool = false

    @State private var isLoading: Bool = true
    @FocusState private var textFieldIsFocused: Bool
    @State private var showErrorAlert = false
    @State private var errorAlertTitle = ""
    @State private var errorAlertMessage = ""

    var body: some View {
        VStack(alignment: .center) {
            if isLoading {
                ProgressView()
                    .tint(.secondary)
            } else {
                List {
                    Section(header: Text(TalkLocalizedString("What is your status?", comment: ""))) {
                        HStack(spacing: 10) {
                            SingleEmojiTextFieldWrapper(placeholder: "😀", text: $selectedIcon)
                                .frame(maxWidth: 23)
                                .opacity(selectedIcon.isEmpty ? 0.5 : 1.0)
                                .onChange(of: selectedIcon) { _ in
                                    selectedPredefinedMessageId = nil
                                }
                                .focused($textFieldIsFocused)
                            Divider()
                            TextField(TalkLocalizedString("What is your status?", comment: ""), text: $selectedMessage)
                                .onChange(of: selectedMessage) { _ in
                                    selectedPredefinedMessageId = nil
                                }
                                .focused($textFieldIsFocused)
                        }
                    }
                    .tint(.primary)

                    Section {
                        ForEach(predefinedStatuses, id: \.id) { status in
                            Button(action: {
                                selectedPredefinedMessageId = status.id
                                selectedIcon = status.icon ?? ""
                                selectedMessage = status.message ?? ""
                                selectedClearAt = status.clearAt?.timeIntervalSince1970 ?? 0
                                selectedClearAtString = getPredefinedClearStatusText(clearAt: status.clearAt, clearAtTime: status.clearAtTime, clearAtType: status.clearAtType)
                                setClearAt(clearAt: selectedClearAtString)
                            }) {
                                HStack(spacing: 20) {
                                    Text(verbatim: status.icon ?? " ")
                                    VStack(alignment: .leading) {
                                        Text(verbatim: status.message ?? "")
                                            .foregroundColor(.primary)

                                        let displayedString = getPredefinedClearStatusText(clearAt: status.clearAt, clearAtTime: status.clearAtTime, clearAtType: status.clearAtType)
                                        Text(verbatim: displayedString)
                                            .font(.subheadline)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                    Section {
                        Button(action: {
                            showClearAtAlert.toggle()
                        }) {
                            VStack(alignment: .leading) {
                                Text(TalkLocalizedString("Clear status message after", comment: ""))
                                    .foregroundColor(.primary)
                                Text(selectedClearAtString)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                ButtonContainerSwiftUI {
                    NCButtonSwiftUI(title: TalkLocalizedString("Clear status message", comment: ""),
                                    action: clearActiveUserStatus,
                                    style: .tertiary,
                                    disabled: Binding.constant(!userHasStatusSet))
                    NCButtonSwiftUI(title: TalkLocalizedString("Set status message", comment: ""),
                                    action: setActiveUserStatus,
                                    style: .primary,
                                    disabled: Binding.constant(selectedMessage.isEmpty && selectedIcon.isEmpty))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitle(Text(TalkLocalizedString("Status message", comment: "")), displayMode: .inline)
        .navigationBarHidden(false)
        .onAppear {
            getStatus()
        }
        .confirmationDialog(TalkLocalizedString("Clear status message after", comment: ""), isPresented: $showClearAtAlert, titleVisibility: .visible) {
            Button(TalkLocalizedString("Don't clear", comment: "")) {
                selectedClearAtString = "Don't clear"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("Don't clear", comment: ""))
            }
            Button(TalkLocalizedString("30 minutes", comment: "")) {
                selectedClearAtString = "30 minutes"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("30 minutes", comment: ""))
            }
            Button(TalkLocalizedString("1 hour", comment: "")) {
                selectedClearAtString = "1 hour"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("1 hour", comment: ""))
            }
            Button(TalkLocalizedString("4 hours", comment: "")) {
                selectedClearAtString = "4 hours"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("4 hours", comment: ""))
            }
            Button(TalkLocalizedString("Today", comment: "")) {
                selectedClearAtString = "Today"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("Today", comment: ""))
            }
            Button(TalkLocalizedString("This week", comment: "")) {
                selectedClearAtString = "This week"
                showClearAtAlert = false
                setClearAt(clearAt: TalkLocalizedString("This week", comment: ""))
            }
        }
        .tint(.blue)
        .alert(isPresented: $showErrorAlert) {
            Alert(title: Text(errorAlertTitle), message: Text(errorAlertMessage), dismissButton: .cancel())
        }
    }

    func getStatus() {
        isLoading = true
        NCAPIController.sharedInstance().setupNCCommunication(forAccount: .activeAccount)
        NextcloudKit.shared.getUserStatus(account: M9TalkAccountBridge.hostAccount) { _, clearAt, icon, message, messageId, _, _, _, _, _, error in
            if error.errorCode == 0 {
                userHasStatusSet = !(icon?.isEmpty ?? true) || !(message?.isEmpty ?? true)
                selectedIcon = icon ?? ""
                selectedMessage = message ?? ""
                selectedPredefinedMessageId = messageId
                selectedClearAt = clearAt?.timeIntervalSince1970 ?? 0
                selectedClearAtString = getPredefinedClearStatusText(clearAt: clearAt, clearAtTime: nil, clearAtType: nil)
            }
        }
        NextcloudKit.shared.getUserStatusPredefinedStatuses(account: M9TalkAccountBridge.hostAccount) { _, userStatuses, _, error in
            if error.errorCode == 0 {
                predefinedStatuses = userStatuses ?? []
                withAnimation {
                    isLoading = false
                }
            }
        }
    }

    func setActiveUserStatus() {
        if let selectedPredefinedMessageId {
            NextcloudKit.shared.setCustomMessagePredefined(messageId: selectedPredefinedMessageId, clearAt: selectedClearAt, account: M9TalkAccountBridge.hostAccount) { _, _, error in
                if error.errorCode == 0 {
                    dismiss()
                    changed.toggle()
                    AppStoreReviewController.recordAction(AppStoreReviewController.updateStatus)
                } else {
                    triggerErrorAlert(title: TalkLocalizedString("Could not set status message", comment: ""),
                                         message: TalkLocalizedString("An error occurred while setting status message", comment: ""))
                }
            }
        } else {
            let statusIcon = selectedIcon.isEmpty ? nil : selectedIcon
            NextcloudKit.shared.setCustomMessageUserDefined(statusIcon: statusIcon, message: selectedMessage, clearAt: selectedClearAt, account: M9TalkAccountBridge.hostAccount) { _, _, error in
                if error.errorCode == 0 {
                    dismiss()
                    changed.toggle()
                    AppStoreReviewController.recordAction(AppStoreReviewController.updateStatus)
                } else {
                    triggerErrorAlert(title: TalkLocalizedString("Could not set status message", comment: ""), message: TalkLocalizedString("An error occurred while setting status message", comment: ""))

                }
            }
        }
    }

    func clearActiveUserStatus() {
        NextcloudKit.shared.clearMessage(account: M9TalkAccountBridge.hostAccount) { _, _, error in
            if error.errorCode == 0 {
                dismiss()
                changed.toggle()
            } else {
                triggerErrorAlert(title: TalkLocalizedString("Could not clear status message", comment: ""), message: TalkLocalizedString("An error occurred while clearing status message", comment: ""))
            }
        }
    }

    func triggerErrorAlert(title: String, message: String) {
        errorAlertTitle = title
        errorAlertMessage = message
        showErrorAlert.toggle()
    }

    func getClearAt(_ clearAtString: String) -> Double {
        let now = Date()
        let calendar = Calendar.current
        let gregorian = Calendar(identifier: .gregorian)
        let midnight = calendar.startOfDay(for: now)

        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: midnight) else { return 0 }
        guard let startweek = gregorian.date(from: gregorian.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) else { return 0 }
        guard let endweek = gregorian.date(byAdding: .day, value: 6, to: startweek) else { return 0 }

        switch clearAtString {
        case TalkLocalizedString("Don't clear", comment: ""):
            return 0
        case TalkLocalizedString("30 minutes", comment: ""):
            let date = now.addingTimeInterval(1800)
            return date.timeIntervalSince1970
        case TalkLocalizedString("1 hour", comment: ""), TalkLocalizedString("an hour", comment: ""):
            let date = now.addingTimeInterval(3600)
            return date.timeIntervalSince1970
        case TalkLocalizedString("4 hours", comment: ""):
            let date = now.addingTimeInterval(14400)
            return date.timeIntervalSince1970
        case TalkLocalizedString("Today", comment: ""):
            return tomorrow.timeIntervalSince1970
        case TalkLocalizedString("This week", comment: ""):
            return endweek.timeIntervalSince1970
        default:
            return 0
        }
    }

    func setClearAt(clearAt: String) {
        selectedClearAt = getClearAt(clearAt)
        selectedClearAtString = clearAt
    }

    func getPredefinedClearStatusText(clearAt: Date?, clearAtTime: String?, clearAtType: String?) -> String {
        if clearAt != nil {
            let from = Date()
            let to = clearAt!

            let day = Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0
            let hour = Calendar.current.dateComponents([.hour], from: from, to: to).hour ?? 0
            let minute = Calendar.current.dateComponents([.minute], from: from, to: to).minute ?? 0

            if day > 0 {
                if day == 1 { return TalkLocalizedString("Today", comment: "") }
                return String.localizedStringWithFormat(TalkLocalizedString("%ld days", comment: "Time until the user status is cleared"), day)
            }

            if hour > 0 {
                if hour == 1 { return TalkLocalizedString("an hour", comment: "") }
                if hour == 4 { return TalkLocalizedString("4 hours", comment: "") }
                return String.localizedStringWithFormat(TalkLocalizedString("%ld hours", comment: "Time until the user status is cleared"), hour)
            }

            if minute > 0 {
                if minute >= 25 && minute <= 30 { return TalkLocalizedString("30 minutes", comment: "") }
                if minute > 30 { return TalkLocalizedString("an hour", comment: "") }
                return String.localizedStringWithFormat(TalkLocalizedString("%ld minutes", comment: "Time until the user status is cleared"), minute)
            }
        }

        // Period
        // TODO: Use calendar here...
        if clearAtTime != nil && clearAtType == "period" {
            switch clearAtTime {
            case "14400":
                return TalkLocalizedString("4 hours", comment: "")
            case "3600":
                return TalkLocalizedString("an hour", comment: "")
            case "1800":
                return TalkLocalizedString("30 minutes", comment: "")
            case "900":
                return TalkLocalizedString("15 minutes", comment: "")
            default:
                return clearAtTime!
            }
        }

        // End of
        if clearAtTime != nil && clearAtType == "end-of" {
            switch clearAtTime {
            case "day":
                return TalkLocalizedString("Today", comment: "")
            case "week":
                return TalkLocalizedString("This week", comment: "")
            default:
                return clearAtTime!
            }
        }

        return TalkLocalizedString("Don't clear", comment: "")
    }
}
