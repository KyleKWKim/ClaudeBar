import Testing
import Foundation

/// SwiftUI glass styles crash this panel. Removing one call site is not enough,
/// so this scans Sources for every spelling.
@Suite
struct NoLiquidGlassTests {
    static let bannedAPIs = ["glassEffect", ".glass", ".glassProminent", "GlassEffectContainer"]

    @Test func noSourceFileUsesLiquidGlass() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Sources")

        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        #expect(!files.isEmpty, "found no Swift sources to scan -- the path above is wrong")

        for file in files {
            // Comments name the banned APIs. Scan code only.
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")

            for api in Self.bannedAPIs {
                let message: Comment = """
                    \(file.lastPathComponent) uses \(api). Liquid Glass segfaults \
                    this app's panel.
                    """
                #expect(!code.contains(api), message)
            }
        }
    }
}
