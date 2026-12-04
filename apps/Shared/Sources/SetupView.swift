import SwiftUI

/// The setup and token form. Right by reading: the decisions are in
/// SetupViewModel and EarshotCore.
struct SetupView: View {
    @Bindable var model: SetupViewModel
    @State private var checkTask: Task<Void, Never>?

    var body: some View {
        Form {
            if let notice = model.noticeText {
                Section { Text(notice) }
            }
            Section("earmark address") {
                if model.isAddressEditable {
                    addressField
                } else {
                    Text(model.addressText)
                }
                if let linkNotice = model.linkNoticeText {
                    Text(verbatim: linkNotice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Token") {
                tokenField
            }
            #if os(macOS)
            if model.needsMeetingsFolder {
                Section {
                    MeetingsFolderRow(path: model.meetingsFolderPath) { model.chooseMeetingsFolder() }
                }
            }
            #endif
            Section {
                HStack {
                    Button("Check") {
                        checkTask = Task { await model.check() }
                    }
                    .disabled(!model.canCheck)
                    if model.isChecking {
                        ProgressView()
                    }
                }
                if let accepted = model.acceptedText {
                    Text(accepted)
                }
                if let message = model.message {
                    Text(message).foregroundStyle(.red)
                }
                Button("Save") {
                    Task { _ = await model.save() }
                }
                .disabled(!model.canSave)
            }
        }
        .formStyle(.grouped)
        .onDisappear { checkTask?.cancel() }
    }

    @ViewBuilder private var addressField: some View {
        #if os(iOS)
        TextField("https://earmark.example.invalid", text: $model.addressText)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        TextField("https://earmark.example.invalid", text: $model.addressText)
            .autocorrectionDisabled()
        #endif
    }

    @ViewBuilder private var tokenField: some View {
        #if os(iOS)
        SecureField(tokenPlaceholder, text: $model.tokenText)
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .privacySensitive()
        #else
        SecureField(tokenPlaceholder, text: $model.tokenText)
            .textContentType(.password)
            .autocorrectionDisabled()
            .privacySensitive()
        #endif
    }

    private var tokenPlaceholder: String {
        model.isTokenOptional ? "Leave empty to keep the stored token" : "Token from the operator"
    }
}
