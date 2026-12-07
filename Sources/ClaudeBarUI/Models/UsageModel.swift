import SwiftUI

// MARK: - API Response Models

public struct UsageResponse: Codable {
    public let fiveHour: WindowUsage?
    public let sevenDay: WindowUsage
    public let extraUsage: ExtraUsage?
    /// Other window-shaped fields (per-model windows, codenamed pools). Nulls dropped.
    public let additionalWindows: [AdditionalWindow]
    /// Share of the week per surface, from `seven_day_breakdown.rows`.
    public let sevenDayBreakdown: [BreakdownRow]
    /// API `severity` for the session and weekly limits. Nil means derive it from the percent.
    public let sessionSeverity: String?
    public let weeklySeverity: String?

    /// Lookups into `additionalWindows` by the old camelCase key.
    public var sevenDaySonnet: WindowUsage? { typedWindow("sevenDaySonnet") }
    public var sevenDayOpus: WindowUsage? { typedWindow("sevenDayOpus") }
    public var sevenDayOmelette: WindowUsage? { typedWindow("sevenDayOmelette") }

    private func typedWindow(_ key: String) -> WindowUsage? {
        additionalWindows.first { $0.key == key }
            .map { WindowUsage(utilization: $0.utilization, resetsAt: $0.resetsAt) }
    }

    public init(
        fiveHour: WindowUsage?,
        sevenDay: WindowUsage,
        sevenDaySonnet: WindowUsage? = nil,
        sevenDayOpus: WindowUsage? = nil,
        sevenDayOmelette: WindowUsage? = nil,
        additionalWindows: [AdditionalWindow] = [],
        extraUsage: ExtraUsage? = nil,
        sevenDayBreakdown: [BreakdownRow] = [],
        sessionSeverity: String? = nil,
        weeklySeverity: String? = nil
    ) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.extraUsage = extraUsage
        self.sevenDayBreakdown = sevenDayBreakdown
        self.sessionSeverity = sessionSeverity
        self.weeklySeverity = weeklySeverity
        var windows = additionalWindows
        // Legacy init args, folded in so tests and previews keep compiling.
        if let s = sevenDaySonnet { windows.append(AdditionalWindow(key: "sevenDaySonnet", utilization: s.utilization, resetsAt: s.resetsAt)) }
        if let o = sevenDayOpus { windows.append(AdditionalWindow(key: "sevenDayOpus", utilization: o.utilization, resetsAt: o.resetsAt)) }
        if let d = sevenDayOmelette { windows.append(AdditionalWindow(key: "sevenDayOmelette", utilization: d.utilization, resetsAt: d.resetsAt)) }
        self.additionalWindows = AdditionalWindow.sorted(windows)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        self.fiveHour = try container.decodeIfPresent(WindowUsage.self, forKey: DynamicCodingKey("fiveHour"))
        self.sevenDay = try container.decode(WindowUsage.self, forKey: DynamicCodingKey("sevenDay"))
        self.extraUsage = try container.decodeIfPresent(ExtraUsage.self, forKey: DynamicCodingKey("extraUsage"))

        // Keys are camelCased (`.convertFromSnakeCase`).
        let structured: Set<String> = ["fiveHour", "sevenDay", "extraUsage", "limits", "spend", "sevenDayBreakdown", "weeklyScopedShares"]
        struct Breakdown: Decodable { let rows: [BreakdownRow] }
        self.sevenDayBreakdown = (try? container.decode(Breakdown.self, forKey: DynamicCodingKey("sevenDayBreakdown")))?.rows ?? []
        var windows: [AdditionalWindow] = []
        for key in container.allKeys where !structured.contains(key.stringValue) {
            if (try? container.decodeNil(forKey: key)) == true { continue }
            guard let raw = try? container.decode(AdditionalWindow.RawWindow.self, forKey: key) else { continue }
            windows.append(AdditionalWindow(
                key: key.stringValue,
                utilization: raw.utilization,
                resetsAt: raw.resetsAt,
                limitDollars: raw.limitDollars,
                usedDollars: raw.usedDollars,
                remainingDollars: raw.remainingDollars
            ))
        }

        // Model limits arrive as `limits[]` entries with kind `weekly_scoped`
        // and `scope.model.display_name`. Render those, not a hardcoded codename.
        let limits = (try? container.decode([UsageLimit].self, forKey: DynamicCodingKey("limits"))) ?? []
        let rawShares = (try? container.decode([ScopedShare].self, forKey: DynamicCodingKey("weeklyScopedShares"))) ?? []
        let shares = Self.scopedShares(limits: limits, shares: rawShares)
        for (index, limit) in limits.enumerated() where limit.kind == "weekly_scoped" {
            guard let name = limit.scope?.model?.displayName, !name.isEmpty else { continue }
            windows.append(AdditionalWindow(
                key: Self.modelWindowKey(name),
                utilization: limit.percent / 100.0,
                resetsAt: limit.resetsAt,
                explicitLabel: name,
                isModelScoped: true,
                severity: limit.severity,
                shareAllowance: shares[index]?.allowance,
                shareUsedOfWeekly: shares[index]?.used
            ))
        }
        self.additionalWindows = AdditionalWindow.sorted(windows)
        self.sessionSeverity = limits.first { $0.kind == "session" }?.severity
        self.weeklySeverity = limits.first { $0.kind == "weekly_all" }?.severity
    }

    /// How much of the week the model limit at `limitIndex` may use, and has used.
    struct ScopedShare: Decodable {
        let limitIndex: Int?
        let usedPercentOfWeekly: Double?
        let allowancePercentOfWeekly: Double?
    }

    /// Allowance capped at 100. Each used part is capped by its allowance and the
    /// weekly percent, and the shares together never exceed the week. Fractions of the week.
    static func scopedShares(limits: [UsageLimit], shares: [ScopedShare]) -> [Int: (used: Double, allowance: Double)] {
        guard let weekly = limits.first(where: { $0.kind == "weekly_all" })?.percent,
              weekly.isFinite else { return [:] }
        let weeklyPercent = max(0, min(100, weekly))
        var seen = Set<Int>()
        var parsed: [(index: Int, used: Double, allowance: Double)] = []
        for share in shares {
            guard let index = share.limitIndex, index >= 0, index < limits.count,
                  let used = share.usedPercentOfWeekly, used.isFinite, used >= 0,
                  let allowance = share.allowancePercentOfWeekly, allowance.isFinite, allowance > 0,
                  !seen.contains(index),
                  limits[index].kind == "weekly_scoped",
                  !(limits[index].scope?.model?.displayName ?? "").isEmpty
            else { continue }
            seen.insert(index)
            let cappedAllowance = min(100, allowance.rounded())
            parsed.append((index, min(used.rounded(), weeklyPercent, cappedAllowance), cappedAllowance))
        }
        parsed.sort { $0.index < $1.index }
        var remaining = weeklyPercent
        var result: [Int: (used: Double, allowance: Double)] = [:]
        for share in parsed {
            let used = min(share.used, remaining)
            remaining -= used
            result[share.index] = (used / 100, share.allowance / 100)
        }
        return result
    }

    /// `"Fable"` → `"sevenDayFable"`.
    static func modelWindowKey(_ displayName: String) -> String {
        let alnum = displayName.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return "sevenDay" + String(String.UnicodeScalarView(alnum))
    }

    enum CodingKeys: String, CodingKey {
        case fiveHour, sevenDay, extraUsage, additionalWindows, sevenDayBreakdown, sessionSeverity, weeklySeverity
    }

    /// Max plans have an enabled `extra_usage` pool. Pro plans don't.
    public var isMaxTier: Bool {
        guard let extra = extraUsage, extra.isEnabled else { return false }
        return (extra.monthlyLimit ?? 0) > 0
    }
}

/// One surface's share of the week. `percent` is 0–100; rows sum to 100.
public struct BreakdownRow: Codable, Equatable {
    public let key: String
    public let displayName: String
    public let percent: Int

    public init(key: String, displayName: String, percent: Int) {
        self.key = key
        self.displayName = displayName
        self.percent = percent
    }
}

/// One `/usage` limit. `weekly_scoped` entries name their model on `scope.model.display_name`.
public struct UsageLimit: Decodable {
    public let kind: String
    public let percent: Double
    /// `normal`, `warning`, or `critical`.
    public let severity: String?
    public let resetsAt: Date?
    public let isActive: Bool?
    public let scope: Scope?

    public struct Scope: Decodable {
        public let model: Model?
    }
    public struct Model: Decodable {
        public let id: String?
        public let displayName: String?
    }
}

/// A window without its own stored type: an old per-model key, a codenamed pool,
/// or a `weekly_scoped` limit carrying `explicitLabel`.
public struct AdditionalWindow: Codable, Equatable, Identifiable {
    /// CamelCased API key, e.g. `sevenDaySonnet`.
    public let key: String
    /// Fraction, 0–1.
    public let utilization: Double
    public let resetsAt: Date?
    /// Set on credit pools. Per-model windows leave these nil.
    public let limitDollars: Double?
    public let usedDollars: Double?
    public let remainingDollars: Double?
    /// API display name, when it sent one. Wins over a name derived from the key.
    public let explicitLabel: String?
    /// Came from a `weekly_scoped` limit, not a top-level window key.
    public let isModelScoped: Bool
    /// API `severity` for a `weekly_scoped` limit.
    public let severity: String?
    /// Fraction of the week this model limit may use, and how much of the week it has used.
    public let shareAllowance: Double?
    public let shareUsedOfWeekly: Double?

    public var id: String { key }
    public var isDollarPool: Bool { limitDollars != nil }

    public init(
        key: String,
        utilization: Double,
        resetsAt: Date?,
        limitDollars: Double? = nil,
        usedDollars: Double? = nil,
        remainingDollars: Double? = nil,
        explicitLabel: String? = nil,
        isModelScoped: Bool = false,
        severity: String? = nil,
        shareAllowance: Double? = nil,
        shareUsedOfWeekly: Double? = nil
    ) {
        self.key = key
        self.utilization = utilization
        self.resetsAt = resetsAt
        self.limitDollars = limitDollars
        self.usedDollars = usedDollars
        self.remainingDollars = remainingDollars
        self.explicitLabel = explicitLabel
        self.isModelScoped = isModelScoped
        self.severity = severity
        self.shareAllowance = shareAllowance
        self.shareUsedOfWeekly = shareUsedOfWeekly
    }

    /// API label, else a known name, else the key turned into words.
    public var displayName: String { explicitLabel ?? Self.friendlyNames[key] ?? Self.humanize(key) }

    // Confirmed names only. Unknown codenames are not guessed. A window with
    // dollar fields renders as "Usage Credits" regardless of its key.
    static let friendlyNames: [String: String] = [
        "sevenDaySonnet": "Sonnet",
        "sevenDayOpus": "Opus",
        "sevenDayOmelette": "Design",
        "sevenDayCowork": "Cowork",
        "sevenDayOauthApps": "Connected Apps",
    ]

    /// Known model windows, then model-scoped windows, then the rest by name.
    static func sorted(_ windows: [AdditionalWindow]) -> [AdditionalWindow] {
        let priority = ["sevenDaySonnet", "sevenDayOpus", "sevenDayOmelette", "sevenDayCowork", "sevenDayOauthApps"]
        func rank(_ w: AdditionalWindow) -> Int {
            if let i = priority.firstIndex(of: w.key) { return i }
            return w.isModelScoped ? priority.count : priority.count + 1
        }
        return windows.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : a.displayName < b.displayName
        }
    }

    /// `sevenDayFoo` → "Foo", `amberLadder` → "Amber Ladder".
    static func humanize(_ camel: String) -> String {
        var rest = Substring(camel)
        if rest.hasPrefix("sevenDay") { rest = rest.dropFirst("sevenDay".count) }
        var words: [String] = []
        var current = ""
        for ch in rest {
            if ch.isUppercase && !current.isEmpty {
                words.append(current)
                current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// `utilization` arrives as 0–100 and is stored as 0–1, like `WindowUsage`.
    struct RawWindow: Decodable {
        let utilization: Double
        let resetsAt: Date?
        let limitDollars: Double?
        let usedDollars: Double?
        let remainingDollars: Double?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.utilization = (try c.decode(Double.self, forKey: .utilization)) / 100.0
            self.resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
            self.limitDollars = try c.decodeIfPresent(Double.self, forKey: .limitDollars)
            self.usedDollars = try c.decodeIfPresent(Double.self, forKey: .usedDollars)
            self.remainingDollars = try c.decodeIfPresent(Double.self, forKey: .remainingDollars)
        }

        enum CodingKeys: String, CodingKey {
            case utilization, resetsAt, limitDollars, usedDollars, remainingDollars
        }
    }
}

/// Coding key for fields whose names are not known ahead of time.
struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
    init(_ string: String) { self.stringValue = string }
}

public struct WindowUsage: Codable {
    /// Fraction, 0–1. The API sends 0–100.
    public let utilization: Double
    public let resetsAt: Date?

    public init(utilization: Double, resetsAt: Date?) {
        self.utilization = utilization
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawUtilization = try container.decode(Double.self, forKey: .utilization)
        self.utilization = rawUtilization / 100.0
        self.resetsAt = try container.decodeIfPresent(Date.self, forKey: .resetsAt)
    }
}

public struct ExtraUsage: Codable {
    public let isEnabled: Bool
    public let monthlyLimit: Double?
    public let usedCredits: Double?
    public let utilization: Double?
    public let currency: String?
    public let overageBalance: Double?
    public let overageBalanceCurrency: String?

    public init(
        isEnabled: Bool,
        monthlyLimit: Double?,
        usedCredits: Double?,
        utilization: Double?,
        currency: String? = nil,
        overageBalance: Double? = nil,
        overageBalanceCurrency: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.monthlyLimit = monthlyLimit
        self.usedCredits = usedCredits
        self.utilization = utilization
        self.currency = currency
        self.overageBalance = overageBalance
        self.overageBalanceCurrency = overageBalanceCurrency
    }
}

public struct Organization: Codable, Equatable {
    public let uuid: String
    public let name: String
    public let capabilities: [String]?

    public init(uuid: String, name: String, capabilities: [String]? = nil) {
        self.uuid = uuid
        self.name = name
        self.capabilities = capabilities
    }

    /// Drops a trailing `'s Organization`.
    public var displayName: String {
        let suffix = "'s Organization"
        if name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// Paid-plan capability. Free orgs are hidden from the switcher.
    public var isPaidPlan: Bool {
        guard let caps = capabilities else { return false }
        let paidMarkers: Set<String> = [
            "claude_pro", "claude_max", "claude_max_5x", "claude_max_20x",
            "claude_team", "claude_enterprise", "raven",
        ]
        return caps.contains(where: paidMarkers.contains)
    }
}

public struct OrganizationDetails: Codable, Equatable {
    public let uuid: String
    public let name: String
    public let rateLimitTier: String?
    public let capabilities: [String]?
    public let apiDisabledUntil: Date?
    public let billableUsagePausedUntil: Date?

    public init(
        uuid: String,
        name: String,
        rateLimitTier: String?,
        capabilities: [String]? = nil,
        apiDisabledUntil: Date? = nil,
        billableUsagePausedUntil: Date? = nil
    ) {
        self.uuid = uuid
        self.name = name
        self.rateLimitTier = rateLimitTier
        self.capabilities = capabilities
        self.apiDisabledUntil = apiDisabledUntil
        self.billableUsagePausedUntil = billableUsagePausedUntil
    }

    public var tier: SubscriptionTier { .from(rateLimitTier: rateLimitTier, capabilities: capabilities) }

    /// Drops a trailing `'s Organization`.
    public var displayName: String {
        let suffix = "'s Organization"
        if name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }
}

public struct PlatformCredits: Codable, Equatable {
    public let amountCents: Int
    public let currency: String

    enum CodingKeys: String, CodingKey {
        case amountCents = "amount"
        case currency
    }

    public init(amountCents: Int, currency: String) {
        self.amountCents = amountCents
        self.currency = currency
    }

    public var amount: Double { Double(amountCents) / 100.0 }

    public func formatted(locale: Locale = .current) -> String {
        let decimal = Decimal(amountCents) / 100
        return decimal.formatted(.currency(code: currency).locale(locale))
    }
}

public enum SubscriptionTier: Equatable {
    case pro
    case max5x
    case max20x
    case team
    case enterprise
    case unknown(String?)

    /// Parse from Claude.ai's `rate_limit_tier` (e.g. `default_claude_max_5x`).
    /// Falls back to `capabilities` when the tier string is missing.
    public static func from(rateLimitTier: String?, capabilities: [String]?) -> SubscriptionTier {
        switch rateLimitTier {
        case "default_claude_pro", "default_claude_ai":
            return .pro
        case "default_claude_max_5x": return .max5x
        case "default_claude_max_20x": return .max20x
        case "default_claude_team": return .team
        case "default_raven":
            if capabilities?.contains("claude_enterprise") == true { return .enterprise }
            return .team
        case let other?:
            // Keep the raw suffix.
            if let raw = other.split(separator: "_").last.map(String.init) {
                return .unknown(raw)
            }
            return .unknown(other)
        case nil:
            // No tier string. Infer from capabilities.
            if let caps = capabilities {
                if caps.contains("claude_enterprise") { return .enterprise }
                if caps.contains("claude_max")        { return .max5x }
                if caps.contains("claude_team") ||
                   caps.contains("raven")             { return .team }
                if caps.contains("claude_pro")        { return .pro }
            }
            return .unknown(nil)
        }
    }

    public var localizationKey: String {
        switch self {
        case .pro: return "tier.pro"
        case .max5x: return "tier.max5x"
        case .max20x: return "tier.max20x"
        case .team: return "tier.team"
        case .enterprise: return "tier.enterprise"
        case .unknown: return "tier.unknown"
        }
    }
}

// MARK: - Display Helpers

public enum UsageColor {
    case green, yellow, orange, red

    public static func forUtilization(_ value: Double) -> UsageColor {
        switch value {
        case ..<0.51: return .green
        case ..<0.76: return .yellow
        case ..<0.91: return .orange
        default: return .red
        }
    }

    public var swiftUIColor: Color {
        switch self {
        case .green: return Color(red: 0.29, green: 0.87, blue: 0.50)   // #4ade80
        case .yellow: return Color(red: 0.85, green: 0.62, blue: 0.05)  // #d99e0d
        case .orange: return Color(red: 0.83, green: 0.65, blue: 0.46)  // #D4A574
        case .red: return Color(red: 0.94, green: 0.27, blue: 0.27)     // #ef4444
        }
    }
}

/// Bar color. The API `severity` wins; otherwise 75% is a warning and 90% is critical.
public enum UsageSeverity: String, Equatable {
    case normal, warning, critical

    public static func resolve(api: String?, utilization: Double) -> UsageSeverity {
        if let api, let known = UsageSeverity(rawValue: api) { return known }
        let percent = utilization * 100
        if percent >= 90 { return .critical }
        if percent >= 75 { return .warning }
        return .normal
    }
}

/// One bar of the menu bar icon.
public struct MenuBarGauge: Equatable {
    public let utilization: Double
    public let severity: UsageSeverity

    public init(utilization: Double, severity: UsageSeverity) {
        self.utilization = utilization
        self.severity = severity
    }
}

/// Menu bar icon: the weekly limit, and the detail limit closest to cutting the user off.
public struct MenuBarLimits: Equatable {
    public let total: MenuBarGauge
    public let detail: MenuBarGauge?
}

extension UsageSeverity {
    var rank: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }
}

extension UsageResponse {
    public var menuBarLimits: MenuBarLimits {
        let total = MenuBarGauge(
            utilization: sevenDay.utilization,
            severity: .resolve(api: weeklySeverity, utilization: sevenDay.utilization)
        )
        var candidates: [MenuBarGauge] = []
        if let session = fiveHour {
            candidates.append(MenuBarGauge(
                utilization: session.utilization,
                severity: .resolve(api: sessionSeverity, utilization: session.utilization)
            ))
        }
        // Credit pools are not a limit that cuts usage off.
        for window in additionalWindows where !window.isDollarPool {
            candidates.append(MenuBarGauge(
                utilization: window.utilization,
                severity: .resolve(api: window.severity, utilization: window.utilization)
            ))
        }
        // Most severe, then fullest. The session is first, so it wins a tie.
        let detail = candidates.enumerated().max { a, b in
            if a.element.severity.rank != b.element.severity.rank {
                return a.element.severity.rank < b.element.severity.rank
            }
            if a.element.utilization != b.element.utilization {
                return a.element.utilization < b.element.utilization
            }
            return a.offset > b.offset
        }?.element
        return MenuBarLimits(total: total, detail: detail)
    }
}
