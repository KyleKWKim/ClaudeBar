import SwiftUI
import ServiceManagement

public struct SettingsView: View {
    @Bindable public var state: AppState

    @State private var platformPasteDraft: String = ""
    @State private var platformPasteError: String?
    /// Account waiting for a second click before removal.
    @State private var pendingRemovalID: String?

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("settings.title", bundle: .module)
                    .font(.headline)
                Spacer()
                Button {
                    state.showingSettings = false
                } label: {
                    Text("action.done", bundle: .module)
                }
                .modifier(BorderedButtonModifier())
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 12) {
                    sessionGroup
                    platformAPISection

                    section(title: Text("settings.general", bundle: .module)) {
                        LaunchAtLoginToggle()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                    }
            }

            QuitButton()
        }
        .padding(12)
        // The panel follows this height.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Settings group: a small gray heading over a rounded, hairlined card.
    private func section<Content: View>(title: Text, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 1)
            .padding(.leading, 12)
    }

    @ViewBuilder
    private var sessionGroup: some View {
        section(title: Text("settings.accounts", bundle: .module)) {
            // One row per account, hairlines between rows, as in ChatGPTBar.
            VStack(alignment: .leading, spacing: 0) {
                if state.accounts.isEmpty {
                    row { connectionStatusLine }
                } else {
                    ForEach(Array(state.accounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 { rowDivider }
                        row { accountRow(account) }
                    }
                }
                rowDivider
                row {
                    Button {
                        Task { await state.signIn() }
                    } label: { Text("action.addAccount", bundle: .module) }
                    .modifier(BorderedButtonModifier())
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func accountRow(_ account: Account) -> some View {
        HStack {
            Circle()
                .fill(account.id == state.activeID ? .green : .secondary)
                .frame(width: 8, height: 8)
            let label = account.label.isEmpty
                ? String(localized: "settings.connected", bundle: .module)
                : account.label
            if account.id == state.activeID {
                Text(label)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Button {
                    state.switchTo(id: account.id)
                } label: { Text(label) }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
            Spacer()
            if pendingRemovalID == account.id {
                Button {
                    pendingRemovalID = nil
                } label: { Text("action.cancel", bundle: .module) }
                .modifier(BorderedButtonModifier())
                .controlSize(.small)
                Button(role: .destructive) {
                    pendingRemovalID = nil
                    state.removeAccount(id: account.id)
                } label: { Text("action.confirmRemove", bundle: .module) }
                .modifier(ProminentButtonModifier())
                .tint(.red)
                .controlSize(.small)
            } else {
                Button {
                    pendingRemovalID = account.id
                } label: { Text("action.remove", bundle: .module) }
                .modifier(BorderedButtonModifier())
                .controlSize(.small)
                .help(String(localized: "action.removeHelp", bundle: .module))
            }
        }
    }

    @ViewBuilder
    private var platformAPISection: some View {
        section(title: Text("settings.platformAPI", bundle: .module)) {
            VStack(alignment: .leading, spacing: 10) {
                platformStatusRow
                if state.platformSessionKey == nil {
                    platformPasteField
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var platformStatusRow: some View {
        HStack {
            Circle()
                .fill(state.platformSessionKey != nil ? .green : .secondary)
                .frame(width: 8, height: 8)
            if let credits = state.platformCredits, state.platformSessionKey != nil {
                Text("settings.platformAPI.connected", bundle: .module)
                    .font(.subheadline)
                Text(verbatim: "· \(credits.formatted())")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if state.platformSessionKey != nil {
                Text("settings.platformAPI.connected", bundle: .module)
                    .font(.subheadline)
            } else {
                Text("settings.platformAPI.notConnected", bundle: .module)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state.platformSessionKey != nil {
                Button {
                    state.disconnectPlatform()
                    platformPasteDraft = ""
                    platformPasteError = nil
                } label: {
                    Text("settings.platformAPI.disconnect", bundle: .module)
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var platformPasteField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("settings.platformAPI.pasteManually", bundle: .module)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                SecureField("", text: $platformPasteDraft, prompt: Text("setup.sessionKeyPlaceholder", bundle: .module))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                Button {
                    let trimmed = platformPasteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    platformPasteError = nil
                    Task {
                        await state.connectPlatform(sessionKey: trimmed)
                        platformPasteDraft = ""
                    }
                } label: {
                    Text("action.update", bundle: .module)
                }
                .modifier(BorderedButtonModifier())
                .controlSize(.small)
                .disabled(platformPasteDraft.isEmpty)
            }
            if let platformPasteError {
                Text(platformPasteError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var connectionStatusLine: some View {
        HStack {
            Circle()
                .fill(state.isAuthenticated ? .green : .red)
                .frame(width: 8, height: 8)
            if state.isAuthenticated, let orgName = state.organizationDetails?.displayName {
                Text("settings.connectedAs \(orgName)", bundle: .module)
                    .font(.subheadline)
            } else if state.isAuthenticated {
                Text("settings.connected", bundle: .module)
                    .font(.subheadline)
            } else {
                Text("settings.notConnected", bundle: .module)
                    .font(.subheadline)
            }
        }
    }

}

struct LaunchAtLoginToggle: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack {
            Text("settings.launchAtLogin", bundle: .module)
                .font(.subheadline)
            Spacer()
            Toggle(isOn: $launchAtLogin) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .onChange(of: launchAtLogin) { _, newValue in
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                launchAtLogin = !newValue
            }
        }
    }
}

#if DEBUG
#Preview("Settings - Connected") {
    let state = AppState(keychain: KeychainService(serviceName: "com.claudebar.preview"))
    state.credentials = OAuthCredentials(
        accessToken: "fake-token",
        refreshToken: "fake-refresh",
        expiresAt: Date().addingTimeInterval(3600)
    )
    state.organizationDetails = OrganizationDetails(uuid: "fake-org", name: "Acme Inc", rateLimitTier: "default_claude_max_5x")
    return SettingsView(state: state)
}

#Preview("Settings - Disconnected") {
    SettingsView(state: AppState(keychain: KeychainService(serviceName: "com.claudebar.preview")))
}
#endif
