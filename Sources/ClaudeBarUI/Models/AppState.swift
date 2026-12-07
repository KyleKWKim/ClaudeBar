import SwiftUI

@MainActor
@Observable
public final class AppState {
    // MARK: - Auth State
    public var credentials: OAuthCredentials?
    public var isAuthenticated: Bool { credentials != nil }
    public var accounts: [Account] = []
    public var activeID: String?

    // MARK: - Usage State
    public var usage: UsageResponse?
    public var organizationDetails: OrganizationDetails?
    public var lastUpdated: Date?
    public var isLoading = false
    public var error: AppError?

    // platform.claude.com prepaid balance. `platformSessionKey` is that host's
    // cookie, not the claude.ai token.
    public var platformSessionKey: String?
    public var platformCredits: PlatformCredits?
    public var platformCreditsIsStale: Bool = false
    public var cachedPlatformOrgId: String?

    /// Tier from the profile when present, otherwise a guess from the usage payload.
    public var tier: SubscriptionTier {
        if let details = organizationDetails { return details.tier }
        return (usage?.isMaxTier ?? false) ? .max5x : .pro
    }

    // MARK: - UI State
    public var showingSettings = false
    /// True until the new account's usage arrives. The old layout stays, redacted,
    /// so the panel does not collapse and spring back.
    public var isSwitchingAccount = false

    // MARK: - Services
    private let keychain: any KeychainServicing
    /// Claude Code CLI login. Read-only — refreshing it logs the CLI out.
    private let claudeCodeKeychain: any KeychainServicing
    private var pollTimer: Timer?
    public var pollInterval: TimeInterval = 300 // 5 minutes

    /// `loadNow: false` skips the Keychain. The app calls `start()` once the status item exists.
    public init(keychain: any KeychainServicing = KeychainService(),
                claudeCodeKeychain: any KeychainServicing = SecurityToolKeychain(),
                loadNow: Bool = true) {
        self.keychain = keychain
        self.claudeCodeKeychain = claudeCodeKeychain
        guard loadNow else { return }
        loadCredentials()
        if isAuthenticated {
            // Next turn: publishing from init warns.
            Task { @MainActor [weak self] in
                self?.startPolling()
            }
        }
    }

    /// Launch path. A Keychain password prompt blocks, so the read leaves the main thread.
    public func start() async {
        let keychain = self.keychain
        apply(await Task.detached { Self.readCredentials(from: keychain) }.value)
        if isAuthenticated { startPolling() }
    }

    // MARK: - Computed Display Values

    public var menuBarText: String {
        guard let usage else { return "—%" }
        let pct = Int((usage.fiveHour?.utilization ?? usage.sevenDay.utilization) * 100)
        return "\(pct)%"
    }

    public var menuBarUtilization: Double {
        usage?.fiveHour?.utilization ?? usage?.sevenDay.utilization ?? 0
    }

    public var usageColor: UsageColor {
        UsageColor.forUtilization(menuBarUtilization)
    }

    // MARK: - Lifecycle

    nonisolated private static let legacyCredentialsAccount = "credentials"
    nonisolated private static let platformCredentialsAccount = "platform_credentials"

    public func loadCredentials() {
        apply(Self.readCredentials(from: keychain))
    }

    /// What `loadCredentials` reads, with nothing published, so `start()` can leave the main thread.
    private struct StoredCredentials: Sendable {
        var accounts: [Account] = []
        var activeID: String?
        var platformSessionKey: String?
        /// Keychain denied access. That is not the same as having no credentials yet.
        var locked = false
    }

    nonisolated private static func readCredentials(from keychain: any KeychainServicing) -> StoredCredentials {
        // The old pasted claude.ai sessionKey is unused.
        try? keychain.delete(account: legacyCredentialsAccount)
        var stored = StoredCredentials()
        stored.platformSessionKey = try? keychain.retrieve(account: platformCredentialsAccount)
        do {
            let set = try AccountStore.load(from: keychain)
            stored.accounts = set.accounts
            stored.activeID = set.activeID
        } catch {
            stored.locked = true
        }
        return stored
    }

    private func apply(_ stored: StoredCredentials) {
        accounts = stored.accounts
        activeID = stored.activeID
        // Accounts but no active pointer: use the first. Don't look like a first run.
        if activeAccount == nil { activeID = accounts.first?.id }
        loadActiveCredentials()
        platformSessionKey = stored.platformSessionKey
        if stored.locked { error = .keychainLocked }
    }

    var activeAccount: Account? {
        accounts.first { $0.id == activeID }
    }

    /// Point the session at the active account. Stale usage is the redacted mid-switch layout.
    private func resetSession(keepStaleUsage: Bool) {
        if keepStaleUsage {
            isSwitchingAccount = true
        } else {
            usage = nil
        }
        organizationDetails = nil
        lastUpdated = nil
        error = nil
        loadActiveCredentials()
    }

    /// Active account's tokens, or none when that session is already dead.
    private func loadActiveCredentials() {
        guard let acct = activeAccount else { credentials = nil; return }
        if acct.expiredAt == nil {
            credentials = acct.credentials
        } else {
            credentials = nil
            usage = nil
            isSwitchingAccount = false
            error = .sessionExpired
        }
    }

    private func persistAccounts() throws {
        try AccountStore.save(AccountSet(accounts: accounts, activeID: activeID), to: keychain)
    }

    public func saveCredentials(_ credentials: OAuthCredentials) throws {
        let id = activeID ?? AccountStore.legacyDefaultID
        let label = accounts.first { $0.id == id }?.label ?? ""
        upsert(Account(id: id, label: label, credentials: credentials))
        activeID = id
        self.credentials = credentials
        try persistAccounts()
    }

    /// Insert or replace an account by id, preserving list order on replace.
    func upsert(_ account: Account) {
        if let i = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[i] = account
        } else {
            accounts.append(account)
        }
    }

    // MARK: - Account switching

    public func switchTo(id: String) {
        guard id != activeID, accounts.contains(where: { $0.id == id }) else { return }
        activeID = id
        // Keep the old usage so the panel doesn't resize twice. It is shown redacted.
        resetSession(keepStaleUsage: true)
        try? persistAccounts()
        if isAuthenticated { startPolling() } else { stopPolling() }   // expired: no fetch
    }

    public func removeAccount(id: String) {
        accounts.removeAll { $0.id == id }
        if activeID == id {
            activeID = accounts.first?.id
            resetSession(keepStaleUsage: false)
        }
        try? persistAccounts()
        if isAuthenticated { startPolling() } else { stopPolling() }
    }

    /// Replace a migrated account id with `account.uuid` and its email. No-op once that is done.
    func reconcileActiveIdentity(_ identity: AccountIdentity) {
        guard let i = accounts.firstIndex(where: { $0.id == activeID }) else { return }
        var acct = accounts[i]
        let needsRekey = acct.id != identity.uuid
        acct.label = identity.email
        if needsRekey {
            // An entry for this uuid may already exist.
            accounts.removeAll { $0.id == identity.uuid }
            acct = Account(id: identity.uuid, label: identity.email, credentials: acct.credentials)
        }
        // Removal above may have shifted the index.
        if let j = accounts.firstIndex(where: { $0.id == (needsRekey ? activeID : identity.uuid) }) {
            accounts[j] = acct
        } else {
            accounts.append(acct)
        }
        activeID = identity.uuid
        try? persistAccounts()
    }

    /// Test teardown. The UI removes accounts one at a time.
    func wipeAllState() {
        AccountStore.clear(from: keychain)
        OAuthService.clear(from: keychain)
        try? keychain.delete(account: Self.legacyCredentialsAccount)
        try? keychain.delete(account: Self.platformCredentialsAccount)
        stopPolling()
        accounts = []
        activeID = nil
        credentials = nil
        usage = nil
        organizationDetails = nil
        error = nil
        platformSessionKey = nil
        platformCredits = nil
        platformCreditsIsStale = false
        cachedPlatformOrgId = nil
    }

    /// Mark the active account expired and drop its tokens. The other accounts stay.
    func handleSessionExpired() {
        if let i = accounts.firstIndex(where: { $0.id == activeID }) {
            accounts[i].expiredAt = Date()
            try? persistAccounts()
        }
        stopPolling()
        credentials = nil
        usage = nil
        error = .sessionExpired
    }

    // MARK: - Claude Code session

    public static let claudeCodeAccountID = "claude-code"

    var activeIsClaudeCode: Bool { activeAccount?.isClaudeCode == true }
    public var hasClaudeCodeAccount: Bool { accounts.contains { $0.id == Self.claudeCodeAccountID } }

    /// Off the main thread. The first read of another app's item can prompt.
    private func readClaudeCodeCredentials() async -> OAuthCredentials? {
        let cli = claudeCodeKeychain
        return await Task.detached { ClaudeCodeSession.load(from: cli) }.value
    }

    /// Add the entry that borrows the CLI login, and make it active.
    public func addClaudeCodeAccount() async {
        isLoading = true
        defer { isLoading = false }
        error = nil
        guard let tokens = await readClaudeCodeCredentials(), tokens.expiresAt > Date() else {
            error = .claudeCodeStale
            return
        }
        do {
            let profile = try await ClaudeAPIClient.fetchOAuthProfile(accessToken: tokens.accessToken)
            insertClaudeCodeAccount(tokens: tokens, identity: profile.account)
            organizationDetails = profile.organization
            usage = nil
            lastUpdated = nil
            try persistAccounts()
            startPolling()
        } catch {
            self.error = .network(error.localizedDescription)
        }
    }

    /// One login, one entry. Replaces an own-OAuth account for the same person.
    func insertClaudeCodeAccount(tokens: OAuthCredentials, identity: AccountIdentity) {
        accounts.removeAll { $0.id == Self.claudeCodeAccountID }
        dropAccounts(matching: identity)
        accounts.append(Account(id: Self.claudeCodeAccountID, label: identity.email,
                                credentials: tokens, isClaudeCode: true))
        activeID = Self.claudeCodeAccountID
        credentials = tokens
    }

    /// Own-OAuth entries for this person, matched by uuid or email.
    private func dropAccounts(matching identity: AccountIdentity) {
        accounts.removeAll { $0.id != Self.claudeCodeAccountID
            && ($0.id == identity.uuid || $0.label.caseInsensitiveCompare(identity.email) == .orderedSame) }
    }

    /// Never refreshed — rotating the refresh token logs the CLI out.
    /// A dead token keeps the last numbers; the next poll picks up a CLI renewal.
    private func refreshClaudeCodeUsage() async {
        isLoading = true
        defer { isLoading = false; isSwitchingAccount = false }
        guard let creds = await readClaudeCodeCredentials(), creds.expiresAt > Date() else {
            error = .claudeCodeStale
            return
        }
        if let i = accounts.firstIndex(where: { $0.id == activeID }), accounts[i].credentials != creds {
            // New login or a CLI-side refresh. Re-fetch the profile if the account changed.
            if accounts[i].credentials.refreshToken != creds.refreshToken { organizationDetails = nil }
            accounts[i].credentials = creds
            try? persistAccounts()
        }
        credentials = creds
        do {
            usage = try await ClaudeAPIClient.fetchOAuthUsage(accessToken: creds.accessToken)
            error = nil
            lastUpdated = Date()
            if organizationDetails == nil,
               let profile = try? await ClaudeAPIClient.fetchOAuthProfile(accessToken: creds.accessToken) {
                dropAccounts(matching: profile.account)
                guard let i = accounts.firstIndex(where: { $0.id == activeID }) else { return }
                organizationDetails = profile.organization
                accounts[i].label = profile.account.email
                try? persistAccounts()
            }
            Task { @MainActor [weak self] in await self?.refreshPlatformCredits() }
        } catch APIError.sessionExpired {
            error = .claudeCodeStale
        } catch APIError.rateLimited {
            error = .rateLimited
        } catch {
            self.error = .network(error.localizedDescription)
        }
    }

    // MARK: - API Calls

    /// Browser consent, then add the account from its profile.
    public func signIn() async {
        isLoading = true
        error = nil
        do {
            let tokens = try await OAuthService.signIn()
            let profile = try await ClaudeAPIClient.fetchOAuthProfile(accessToken: tokens.accessToken)
            let account = Account(id: profile.account.uuid,
                                  label: profile.account.email,
                                  credentials: tokens)
            upsert(account)
            activeID = account.id
            credentials = tokens
            organizationDetails = profile.organization
            usage = nil
            lastUpdated = nil
            try persistAccounts()
            startPolling()
        } catch let oauthError as OAuthError {
            error = .oauth(oauthError)
        } catch {
            self.error = .network(error.localizedDescription)
        }
        isLoading = false
    }

    public func refreshUsage() async {
        if activeIsClaudeCode { return await refreshClaudeCodeUsage() }
        guard var creds = credentials else { return }
        isLoading = true
        error = nil
        do {
            if OAuthService.needsRefresh(creds) {
                creds = try await refreshAndSave(creds)
            }
            do {
                usage = try await ClaudeAPIClient.fetchOAuthUsage(accessToken: creds.accessToken)
            } catch APIError.sessionExpired {
                // Token died early. Refresh once and retry once.
                creds = try await refreshAndSave(creds)
                usage = try await ClaudeAPIClient.fetchOAuthUsage(accessToken: creds.accessToken)
            }
            lastUpdated = Date()
            // Profile once per session. Org name and tier don't move.
            if organizationDetails == nil {
                if let profile = try? await ClaudeAPIClient.fetchOAuthProfile(accessToken: creds.accessToken) {
                    organizationDetails = profile.organization
                    reconcileActiveIdentity(profile.account)
                }
            }
            // No-op without a platform key.
            Task { @MainActor [weak self] in
                await self?.refreshPlatformCredits()
            }
        } catch APIError.sessionExpired {
            handleSessionExpired()
        } catch is OAuthError {
            // The refresh token itself failed.
            handleSessionExpired()
        } catch APIError.rateLimited {
            error = .rateLimited
        } catch {
            self.error = .network(error.localizedDescription)
        }
        isLoading = false
        isSwitchingAccount = false
    }

    private func refreshAndSave(_ creds: OAuthCredentials) async throws -> OAuthCredentials {
        let refreshed = try await OAuthService.refresh(creds)
        try saveCredentials(refreshed)
        return refreshed
    }

    // MARK: - Platform Credits

    /// Store a credits response and clear the stale flag.
    func applyPlatformCreditsSuccess(_ credits: PlatformCredits) {
        platformCredits = credits
        platformCreditsIsStale = false
    }

    /// Keep the last balance and flag it stale. No flag when there is no balance.
    func markPlatformCreditsFetchFailed() {
        if platformCredits != nil {
            platformCreditsIsStale = true
        }
    }

    /// Platform 401/403. Clears the platform key only, not the claude.ai session.
    func applyPlatformSessionExpired() {
        try? keychain.delete(account: Self.platformCredentialsAccount)
        platformSessionKey = nil
        platformCredits = nil
        platformCreditsIsStale = false
        cachedPlatformOrgId = nil
    }

    /// Store a platform sessionKey and refresh the balance.
    public func connectPlatform(sessionKey: String) async {
        do {
            try keychain.save(account: Self.platformCredentialsAccount, value: sessionKey)
        } catch {
            self.error = .network(error.localizedDescription)
            return
        }
        platformSessionKey = sessionKey
        cachedPlatformOrgId = nil
        await refreshPlatformCredits()
    }

    /// Drop the platform key and its cached balance.
    public func disconnectPlatform() {
        try? keychain.delete(account: Self.platformCredentialsAccount)
        platformSessionKey = nil
        platformCredits = nil
        platformCreditsIsStale = false
        cachedPlatformOrgId = nil
    }

    /// Fetch the prepaid balance. No-op without a platform key.
    /// Network errors keep the last value. 401/403 clears the platform key only.
    func refreshPlatformCredits() async {
        guard let key = platformSessionKey else { return }

        if cachedPlatformOrgId == nil {
            do {
                let orgs = try await ClaudeAPIClient.fetchPlatformOrganizations(platformSessionKey: key)
                let apiOrgs = orgs.filter { $0.capabilities?.contains("api") == true }
                cachedPlatformOrgId = apiOrgs.first?.uuid
                if apiOrgs.count > 1 {
                    NSLog("ClaudeBar: multiple platform API orgs found, using first (%@)", apiOrgs.first?.uuid ?? "?")
                }
            } catch is PlatformAuthError {
                applyPlatformSessionExpired()
                return
            } catch {
                markPlatformCreditsFetchFailed()
                return
            }
        }
        guard let orgId = cachedPlatformOrgId else { return }

        do {
            if let credits = try await ClaudeAPIClient.fetchPlatformCredits(
                platformSessionKey: key, platformOrgId: orgId
            ) {
                applyPlatformCreditsSuccess(credits)
            } else {
                // permission_error 200: the cached org id is stale.
                cachedPlatformOrgId = nil
                markPlatformCreditsFetchFailed()
            }
        } catch is PlatformAuthError {
            applyPlatformSessionExpired()
        } catch {
            markPlatformCreditsFetchFailed()
        }
    }

    // MARK: - Polling

    public func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in await self.refreshUsage() }
        }
        // And once right now.
        Task { await refreshUsage() }
    }

    public func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

}

public enum AppError: Equatable {
    case api(APIError)
    case oauth(OAuthError)
    case sessionExpired
    case rateLimited
    case network(String)
    case keychainLocked
    case claudeCodeStale

    public var message: String {
        switch self {
        case .sessionExpired: return String(localized: "error.sessionExpired", bundle: .module)
        case .rateLimited: return String(localized: "error.rateLimited", bundle: .module)
        case .api(let e): return String(localized: "error.api \(e.displayMessage)", bundle: .module)
        case .oauth(let e): return e.displayMessage
        case .network(let msg): return msg
        case .keychainLocked: return String(localized: "error.keychainLocked", bundle: .module)
        case .claudeCodeStale: return String(localized: "error.claudeCodeStale", bundle: .module)
        }
    }
}
