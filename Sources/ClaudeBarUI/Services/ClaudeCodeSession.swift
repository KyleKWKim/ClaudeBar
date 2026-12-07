import Foundation

/// Claude Code's own login. Never refresh or write it — that logs the CLI out.
public enum ClaudeCodeSession {
    public static let serviceName = "Claude Code-credentials"

    static func parse(_ json: String) -> OAuthCredentials? {
        struct Blob: Decodable {
            struct OAuth: Decodable {
                let accessToken: String
                let refreshToken: String
                let expiresAt: Double   // Unix milliseconds
            }
            let claudeAiOauth: OAuth
        }
        guard let o = try? JSONDecoder().decode(Blob.self, from: Data(json.utf8)).claudeAiOauth else { return nil }
        return OAuthCredentials(accessToken: o.accessToken, refreshToken: o.refreshToken,
                                expiresAt: Date(timeIntervalSince1970: o.expiresAt / 1000))
    }

    /// Filed under the login user's name.
    static func load(from keychain: any KeychainServicing) -> OAuthCredentials? {
        guard let json = try? keychain.retrieve(account: NSUserName()) else { return nil }
        return parse(json)
    }
}

/// Reads the CLI item via `/usr/bin/security`, not SecItem.
/// `security add-generic-password -U` resets the ACL on every refresh, so a
/// direct read prompts again. `save` and `delete` throw.
public struct SecurityToolKeychain: KeychainServicing {
    public let serviceName: String

    public init(serviceName: String = ClaudeCodeSession.serviceName) {
        self.serviceName = serviceName
    }

    public func retrieve(account: String) throws -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", serviceName, "-a", account, "-w"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 44 { return nil }   // errSecItemNotFound
        guard process.terminationStatus == 0 else {
            throw KeychainError.retrieveFailed(OSStatus(process.terminationStatus))
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
    }

    public func save(account: String, value: String) throws {
        throw KeychainError.saveFailed(errSecWrPerm)
    }

    public func delete(account: String) throws {
        throw KeychainError.deleteFailed(errSecWrPerm)
    }
}
