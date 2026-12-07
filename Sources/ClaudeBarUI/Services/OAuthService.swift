import AppKit
import CryptoKit
import Foundation

/// Browser sign-in failures. Not an API error, and not a dead platform cookie.
public enum OAuthError: Error, Equatable {
    /// The loopback listener could not bind.
    case listenerFailed(String)
    case timedOut
    case stateMismatch
    /// The consent page returned `error` instead of a code.
    case denied(String)
    case tokenExchangeFailed(Int)

    public var displayMessage: String {
        switch self {
        case .listenerFailed: return String(localized: "oauthError.listenerFailed", bundle: .module)
        case .timedOut: return String(localized: "oauthError.timedOut", bundle: .module)
        case .stateMismatch: return String(localized: "oauthError.stateMismatch", bundle: .module)
        case .denied: return String(localized: "oauthError.denied", bundle: .module)
        case .tokenExchangeFailed(let code): return String(localized: "oauthError.tokenExchangeFailed \(code)", bundle: .module)
        }
    }
}

/// One-shot handoff from the listener queue to `await`. First result wins.
private final class PortBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<UInt16, Error>?
    private var continuation: CheckedContinuation<Result<UInt16, Error>, Never>?

    func fulfill(_ result: Result<UInt16, Error>) {
        lock.lock()
        defer { lock.unlock() }
        if let continuation {
            continuation.resume(returning: result)
            self.continuation = nil
        } else if self.result == nil {
            self.result = result
        }
    }

    func wait() async -> Result<UInt16, Error> {
        lock.lock()
        if let result {
            lock.unlock()
            return result
        }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            lock.unlock()
        }
    }
}

public enum OAuthService {
    /// Claude Code's public client id. There is no third-party registration.
    public static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    /// Ephemeral port. A fixed port is rejected.
    static func redirectURI(port: UInt16) -> String { "http://localhost:\(port)/callback" }
    /// The CLI's scope set. A narrower scope is rejected for this client id.
    public static let scope = "org:create_api_key user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload"
    /// The CLI's authorize and token hosts. The public OAuth hosts reject this client.
    static let authorizeEndpoint = "https://claude.com/cai/oauth/authorize"
    static let tokenEndpoint = "https://platform.claude.com/v1/oauth/token"

    // MARK: - PKCE

    static func randomURLSafeString(byteCount: Int = 32) -> String {
        base64URL(Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max) }))
    }

    static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Authorize URL

    static func authorizeURL(codeChallenge: String, state: String, port: UInt16) throws -> URL {
        // Same parameter order as the CLI, with spaces encoded as `+`.
        let params: [(String, String)] = [
            ("code", "true"),
            ("client_id", clientID),
            ("response_type", "code"),
            ("redirect_uri", redirectURI(port: port)),
            ("scope", scope),
            ("code_challenge", codeChallenge),
            ("code_challenge_method", "S256"),
            ("state", state),
        ]
        let query = params
            .map { "\($0.0)=\(encodeURIComponent($0.1).replacingOccurrences(of: "%20", with: "+"))" }
            .joined(separator: "&")
        guard let url = URL(string: "\(authorizeEndpoint)?\(query)") else {
            throw APIError.invalidURL
        }
        return url
    }

    /// `encodeURIComponent`'s allowed set.
    static func encodeURIComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

// MARK: - Credentials

/// Stored OAuth tokens.
public struct OAuthCredentials: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

extension OAuthService {
    /// Refresh this far ahead of expiry.
    static let refreshWindow: TimeInterval = 300

    static func needsRefresh(_ credentials: OAuthCredentials, now: Date = Date()) -> Bool {
        credentials.expiresAt.timeIntervalSince(now) < refreshWindow
    }

    static func parseTokenResponse(
        data: Data,
        now: Date = Date(),
        previousRefreshToken: String? = nil
    ) throws -> OAuthCredentials {
        struct TokenResponse: Decodable {
            let accessToken: String
            let refreshToken: String?
            let expiresIn: Double
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(TokenResponse.self, from: data)
        guard let refreshToken = response.refreshToken ?? previousRefreshToken else {
            throw OAuthError.tokenExchangeFailed(200)
        }
        return OAuthCredentials(
            accessToken: response.accessToken,
            refreshToken: refreshToken,
            expiresAt: now.addingTimeInterval(response.expiresIn)
        )
    }

    // MARK: - Flow

    public static func signIn() async throws -> OAuthCredentials {
        let verifier = randomURLSafeString()
        // 32 bytes, same as the CLI.
        let state = randomURLSafeString()
        let server = OAuthCallbackServer()
        let portBox = PortBox()

        let callbackTask = Task {
            do {
                return try await server.waitForCallback { port in portBox.fulfill(.success(port)) }
            } catch {
                // A bind failure has to reach `wait()`, or it hangs.
                // Later errors rethrow from `callbackTask.value`.
                portBox.fulfill(.failure(error))
                throw error
            }
        }

        let port = try await portBox.wait().get()

        let url = try authorizeURL(codeChallenge: codeChallenge(for: verifier), state: state, port: port)
        NSWorkspace.shared.open(url)
        let params = try await callbackTask.value

        if let error = params["error"] { throw OAuthError.denied(error) }
        guard params["state"] == state else { throw OAuthError.stateMismatch }
        guard let code = params["code"] else { throw OAuthError.denied("missing_code") }

        return try await exchange(body: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI(port: port),
            "client_id": clientID,
            "code_verifier": verifier,
            "state": state,
        ])
    }

    public static func refresh(_ credentials: OAuthCredentials) async throws -> OAuthCredentials {
        try await exchange(
            body: [
                "grant_type": "refresh_token",
                "refresh_token": credentials.refreshToken,
                "client_id": clientID,
            ],
            previousRefreshToken: credentials.refreshToken
        )
    }

    private static func exchange(
        body: [String: String],
        previousRefreshToken: String? = nil
    ) async throws -> OAuthCredentials {
        guard let url = URL(string: tokenEndpoint) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard http.statusCode == 200 else { throw OAuthError.tokenExchangeFailed(http.statusCode) }
        return try parseTokenResponse(data: data, previousRefreshToken: previousRefreshToken)
    }

    // MARK: - Storage

    public static let keychainAccount = "oauth_credentials"

    public static func load(from keychain: any KeychainServicing) throws -> OAuthCredentials? {
        guard let json = try keychain.retrieve(account: keychainAccount) else { return nil }
        return try? JSONDecoder().decode(OAuthCredentials.self, from: Data(json.utf8))
    }

    public static func save(_ credentials: OAuthCredentials, to keychain: any KeychainServicing) throws {
        let data = try JSONEncoder().encode(credentials)
        try keychain.save(account: keychainAccount, value: String(decoding: data, as: UTF8.self))
    }

    public static func clear(from keychain: any KeychainServicing) {
        try? keychain.delete(account: keychainAccount)
    }
}

// MARK: - Multi-account storage

public struct Account: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var label: String
    public var credentials: OAuthCredentials
    /// Set when the refresh token died. Optional so older blobs still decode.
    public var expiredAt: Date?
    /// Borrows the CLI session. Optional so older blobs still decode.
    public var isClaudeCode: Bool?

    public init(id: String, label: String, credentials: OAuthCredentials,
                expiredAt: Date? = nil, isClaudeCode: Bool? = nil) {
        self.id = id
        self.label = label
        self.credentials = credentials
        self.expiredAt = expiredAt
        self.isClaudeCode = isClaudeCode
    }
}

public struct AccountSet: Codable, Equatable, Sendable {
    public var accounts: [Account]
    public var activeID: String?

    public init(accounts: [Account], activeID: String?) {
        self.accounts = accounts
        self.activeID = activeID
    }
}

/// The account set, as one Keychain item.
enum AccountStore {
    static let keychainAccount = "oauth_accounts"
    /// Id for an account migrated from the old single-credential blob, until the profile backfills the uuid.
    static let legacyDefaultID = "default"

    static func load(from keychain: any KeychainServicing) throws -> AccountSet {
        if let json = try keychain.retrieve(account: keychainAccount),
           let set = try? JSONDecoder().decode(AccountSet.self, from: Data(json.utf8)) {
            return set
        }
        // Old single-credential blob.
        if let legacy = try OAuthService.load(from: keychain) {
            let migrated = AccountSet(
                accounts: [Account(id: legacyDefaultID, label: "", credentials: legacy)],
                activeID: legacyDefaultID
            )
            try save(migrated, to: keychain)
            OAuthService.clear(from: keychain)
            return migrated
        }
        return AccountSet(accounts: [], activeID: nil)
    }

    static func save(_ set: AccountSet, to keychain: any KeychainServicing) throws {
        let data = try JSONEncoder().encode(set)
        try keychain.save(account: keychainAccount, value: String(decoding: data, as: UTF8.self))
    }

    static func clear(from keychain: any KeychainServicing) {
        try? keychain.delete(account: keychainAccount)
    }
}
