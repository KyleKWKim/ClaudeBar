import SwiftUI

public struct PopoverView: View {
    @Bindable public var state: AppState

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            if state.showingSettings {
                SettingsView(state: state)
            } else if state.error == .sessionExpired {
                // Before !isAuthenticated. An expired session has no credentials,
                // but it keeps the account menu instead of the first-run setup.
                UsageDetailView(state: state)
            } else if state.error == .keychainLocked {
                // A locked Keychain also leaves the user unauthenticated.
                KeychainLockedView(state: state)
            } else if !state.isAuthenticated {
                SetupView(state: state)
            } else {
                UsageDetailView(state: state)
            }
        }
        .frame(width: 320)
        .onDisappear {
            state.showingSettings = false
        }
    }
}

// MARK: - Previews

private extension AppState {
    static var previewWithUsage: AppState {
        let state = AppState(keychain: KeychainService(serviceName: "com.claudebar.preview"))
        state.credentials = OAuthCredentials(
            accessToken: "fake-token",
            refreshToken: "fake-refresh",
            expiresAt: Date().addingTimeInterval(3600)
        )
        state.usage = UsageResponse(
            fiveHour: WindowUsage(utilization: 0.42, resetsAt: Date().addingTimeInterval(3600 * 2)),
            sevenDay: WindowUsage(utilization: 0.65, resetsAt: Date().addingTimeInterval(86400 * 3)),
            sevenDaySonnet: WindowUsage(utilization: 0.30, resetsAt: Date().addingTimeInterval(86400 * 3)),
            sevenDayOpus: WindowUsage(utilization: 0.78, resetsAt: Date().addingTimeInterval(86400 * 3)),
            extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: 200, usedCredits: 45, utilization: 0.225)
        )
        state.lastUpdated = Date()
        return state
    }

    static var previewNotAuthenticated: AppState {
        AppState(keychain: KeychainService(serviceName: "com.claudebar.preview"))
    }

    static var previewSessionExpired: AppState {
        let state = AppState(keychain: KeychainService(serviceName: "com.claudebar.preview"))
        state.error = .sessionExpired
        return state
    }
}

#if DEBUG
#Preview("Usage Detail") {
    PopoverView(state: .previewWithUsage)
}

#Preview("Setup") {
    PopoverView(state: .previewNotAuthenticated)
}

#Preview("Session Expired") {
    PopoverView(state: .previewSessionExpired)
}
#endif
