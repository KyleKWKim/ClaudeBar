import SwiftUI

struct UsageDetailView: View {
    let state: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            if let usage = state.usage {
                limitsSection(usage)
                if let extra = usage.extraUsage, extra.isEnabled,
                   let used = extra.usedCredits, let limit = extra.monthlyLimit, limit > 0 {
                    Divider()
                        .padding(.bottom, 12)
                    extraUsageSection(used: used, limit: limit, currency: extra.currency, overage: extra.overageBalance, overageCurrency: extra.overageBalanceCurrency)
                }
                if let credits = state.platformCredits {
                    Divider()
                        .padding(.bottom, 12)
                    apiCreditsSection(credits, isStale: state.platformCreditsIsStale)
                }
            } else if state.error == .sessionExpired {
                // Before isLoading. Sign-in has its own spinner.
                SessionExpiredView(state: state)
            } else if state.isLoading {
                ProgressView()
                    .padding(40)
            } else if let error = state.error {
                Text(error.message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(20)
            } else {
                Text("usage.noData", bundle: .module)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .padding(40)
            }
            // Full-width line above the footer, as in ChatGPTBar.
            Divider()
            footer
        }
        // Mid-switch the numbers still belong to the previous account, so hide their
        // values while keeping their layout — the panel stays exactly as tall as it was.
        .redacted(reason: state.isSwitchingAccount ? .placeholder : [])
    }

    private static let logoSize: CGFloat = 18
    private static let logoSpacing: CGFloat = 7

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: Self.logoSpacing) {
                    ClaudeLogo(size: Self.logoSize)
                    headerTitle
                }
                Spacer(minLength: 8)
                if let details = state.organizationDetails {
                    tierPill(for: details.tier)
                }
            }
            // Full width under the title, and it wraps rather than truncating:
            // the address is how accounts are told apart.
            accountLine
                .padding(.leading, Self.logoSize + Self.logoSpacing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// The active account under the title.
    @ViewBuilder
    private var accountLine: some View {
        if let account = state.activeAccount, !account.label.isEmpty {
            Text(verbatim: Self.menuLabel(for: account))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func tierPill(for tier: SubscriptionTier) -> some View {
        let label = Group {
            if case .unknown(let raw?) = tier {
                Text(verbatim: raw.capitalized)
            } else {
                Text(LocalizedStringKey(tier.localizationKey), bundle: .module)
            }
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)

        // Plain capsule. SwiftUI glass styles crash this panel.
        label.background(.quaternary).clipShape(Capsule())
    }

    /// Email, plus a Claude Code or expired suffix when those apply.
    static func menuLabel(for account: Account) -> String {
        var label = account.label
        if account.isClaudeCode == true {
            label += String(localized: "account.claudeCodeSuffix", bundle: .module)
        }
        if account.expiredAt != nil {
            label += String(localized: "account.expiredSuffix", bundle: .module)
        }
        return label
    }

    @ViewBuilder
    private var headerTitle: some View {
        Menu {
            ForEach(state.accounts) { account in
                Button {
                    state.switchTo(id: account.id)
                } label: {
                    if account.id == state.activeID {
                        Label(Self.menuLabel(for: account), systemImage: "checkmark")
                    } else {
                        Text(Self.menuLabel(for: account))
                    }
                }
            }
            if !state.accounts.isEmpty { Divider() }
            Button {
                Task { await state.signIn() }
            } label: {
                Text("action.addAccount", bundle: .module)
            }
            if !state.hasClaudeCodeAccount {
                Button {
                    Task { await state.addClaudeCodeAccount() }
                } label: {
                    Text("action.useClaudeCode", bundle: .module)
                }
            }
        } label: {
            // One Text, so the menu button keeps the chevron after the title.
            (Text("usage.title", bundle: .module)
                .font(.headline)
             + Text(verbatim: " ")
             + Text(Image(systemName: "chevron.down"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        // The menu button insets its label; line the title up with the email below.
        .padding(.leading, -3)
    }

    @State private var showsBreakdown = false

    /// Current session, then the weekly limit, then each model window.
    private func limitsSection(_ usage: UsageResponse) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if let session = usage.fiveHour {
                limitRow(
                    title: Text("usage.currentSession", bundle: .module),
                    lines: session.resetsAt.map { [Self.resetsInText($0)] } ?? [],
                    utilization: session.utilization,
                    severity: .resolve(api: usage.sessionSeverity, utilization: session.utilization)
                )
            }

            weeklyRow(usage)

            ForEach(usage.additionalWindows) { window in
                limitRow(
                    title: Text(verbatim: Self.windowLabel(window)),
                    lines: Self.windowLines(window),
                    utilization: window.utilization,
                    severity: .resolve(api: window.severity, utilization: window.utilization),
                    // A share of the week is drawn light while the limit is fine.
                    tone: window.shareAllowance != nil ? .share : .plain
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 14)
    }

    /// Weekly limit. Model-scoped usage is the lighter lead of the bar.
    /// The chevron expands which surfaces used the week.
    private func weeklyRow(_ usage: UsageResponse) -> some View {
        let breakdown = Self.breakdownText(usage.sevenDayBreakdown)
        let title = HStack(spacing: 4) {
            Text("usage.weeklyLimit", bundle: .module)
            Text(verbatim: "·")
            Text("usage.allModels", bundle: .module)
            if breakdown != nil {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(showsBreakdown ? 180 : 0))
                    .padding(.leading, 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if breakdown != nil { showsBreakdown.toggle() } }

        var lines: [String] = []
        if let reset = usage.sevenDay.resetsAt { lines.append(Self.resetsAtText(reset)) }
        if showsBreakdown, let breakdown { lines.append(breakdown) }

        return limitRow(
            title: title,
            lines: lines,
            utilization: usage.sevenDay.utilization,
            severity: .resolve(api: usage.weeklySeverity, utilization: usage.sevenDay.utilization),
            share: Self.scopedShareOfWeek(usage)
        )
    }

    private func limitRow(
        title: some View,
        lines: [String],
        utilization: Double,
        severity: UsageSeverity,
        share: Double? = nil,
        tone: UsageBar.Tone = .plain
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                title
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text("usage.percentUsed \(Self.percent(utilization))", bundle: .module)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ForEach(lines, id: \.self) { line in
                Text(verbatim: line)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            UsageBar(utilization: utilization, severity: severity, share: share, tone: tone)
                .padding(.top, 5)
        }
    }

    private func slimBar(label: String, utilization: Double, resetDate: Date?, detail: String? = nil) -> some View {
        var lines: [String] = []
        if let detail { lines.append(detail) }
        if let resetDate { lines.append(Self.resetsAtText(resetDate)) }
        return limitRow(title: Text(verbatim: label), lines: lines, utilization: utilization,
                        severity: .resolve(api: nil, utilization: utilization))
    }

    /// Non-zero surfaces, largest first. Nil when there is nothing to say.
    static func breakdownText(_ rows: [BreakdownRow]) -> String? {
        let used = rows.filter { $0.percent > 0 }.sorted { $0.percent > $1.percent }
        guard !used.isEmpty else { return nil }
        let list = used.map { "\($0.displayName) \($0.percent)%" }.joined(separator: " · ")
        return String(localized: "usage.usedBy \(list)", bundle: .module)
    }

    static func percent(_ utilization: Double) -> Int {
        Int((utilization * 100).rounded())
    }

    /// Model-scoped share of the week. Nil when the API reports none.
    static func scopedShareOfWeek(_ usage: UsageResponse) -> Double? {
        let parts = usage.additionalWindows.compactMap(\.shareUsedOfWeekly)
        guard !parts.isEmpty else { return nil }
        return min(parts.reduce(0, +), usage.sevenDay.utilization)
    }

    static func windowLines(_ window: AdditionalWindow) -> [String] {
        var lines: [String] = []
        if let detail = dollarDetail(window) { lines.append(detail) }
        if let share = window.shareAllowance {
            lines.append(String(localized: "usage.modelShare \(percent(share))", bundle: .module))
        }
        if let reset = window.resetsAt { lines.append(resetsAtText(reset)) }
        return lines
    }

    /// "Resets Mon 12:00 PM".
    static func resetsAtText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")
        formatter.setLocalizedDateFormatFromTemplate("EEE j:mm")
        return String(localized: "usage.resetsAt \(formatter.string(from: date))", bundle: .module)
    }

    static func resetsInText(_ date: Date) -> String {
        String(localized: "usage.resetsIn \(ResetDuration.string(from: date))", bundle: .module)
    }

    private func extraUsageSection(used: Double, limit: Double, currency: String?, overage: Double?, overageCurrency: String?) -> some View {
        let currencySymbol = Self.currencySymbol(for: currency)
        let usedDisplay = "\(currencySymbol)\(String(format: "%.2f", used / 100))"
        let limitDisplay = "\(currencySymbol)\(String(format: "%.0f", limit / 100))"
        return VStack(alignment: .leading, spacing: 6) {
            Text("usage.extraCredits", bundle: .module)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            slimBar(
                label: String(localized: "usage.creditsUsed \(usedDisplay) \(limitDisplay)", bundle: .module),
                utilization: min(used / limit, 1.0),
                resetDate: nil
            )

            if let overage, let overageCurrency {
                let overageSymbol = Self.currencySymbol(for: overageCurrency)
                HStack {
                    Text("usage.overageBalance", bundle: .module)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: "\(overageSymbol)\(String(format: "%.2f", overage / 100))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func apiCreditsSection(_ credits: PlatformCredits, isStale: Bool) -> some View {
        HStack {
            Text("section.apiCredits", bundle: .module)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: credits.formatted())
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .opacity(isStale ? 0.5 : 1.0)
    }

    private static func currencySymbol(for code: String?) -> String {
        switch code?.uppercased() {
        case nil, "USD": return "$"
        case "EUR": return "€"
        case "GBP": return "£"
        case "JPY": return "¥"
        case let other?: return "\(other) "
        }
    }

    // MARK: - Generic window presentation

    /// Translated label for known windows. `displayName` for the rest.
    static func windowLabel(_ window: AdditionalWindow) -> String {
        switch window.key {
        case "sevenDaySonnet": return String(localized: "usage.sonnet", bundle: .module)
        case "sevenDayOpus": return String(localized: "usage.opus", bundle: .module)
        case "sevenDayOmelette": return String(localized: "usage.design", bundle: .module)
        default:
            if window.isDollarPool {
                return String(localized: "usage.usageCredits", bundle: .module)
            }
            return window.displayName
        }
    }

    /// "$used / $limit" for a credit pool. Nil for a per-model window.
    static func dollarDetail(_ window: AdditionalWindow) -> String? {
        guard let limit = window.limitDollars else { return nil }
        return "\(money(window.usedDollars ?? 0)) / \(money(limit))"
    }

    private static func money(_ value: Double) -> String {
        if value == value.rounded() {
            return "$" + Int(value).formatted(.number.grouping(.automatic))
        }
        return "$" + value.formatted(.number.precision(.fractionLength(2)).grouping(.automatic))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if state.error == .claudeCodeStale, state.usage != nil {
                // The error row only shows when there is no usage.
                Text(state.error?.message ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let lastUpdated = state.lastUpdated {
                Text("usage.updatedAgo \(lastUpdated, style: .relative)", bundle: .module)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            if state.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            } else {
                Button {
                    Task { await state.refreshUsage() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body)
                }
                .modifier(FooterButtonModifier())
                .help(String(localized: "action.refresh", bundle: .module))
            }
            Button {
                state.showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.body)
            }
            .modifier(FooterButtonModifier())
            .help(String(localized: "settings.title", bundle: .module))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

}

private struct FooterButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(.blue)
            .buttonStyle(.plain)
    }
}

/// Pill track, a fill, and an optional lighter lead.
struct UsageBar: View {
    /// Plain limit, or a model limit that is a share of the week.
    enum Tone { case plain, share }

    let utilization: Double
    let severity: UsageSeverity
    /// Lighter lead: the model-scoped share of the week.
    var share: Double? = nil
    var tone: Tone = .plain

    @Environment(\.colorScheme) private var colorScheme

    private static let height: CGFloat = 8
    private static let minFill: CGFloat = 8

    var body: some View {
        let palette = UsageBarPalette(severity: severity, dark: colorScheme == .dark)
        let used = min(max(utilization, 0), 1)
        // A share-tone bar is all share. Otherwise the share cannot outrun the bar.
        let shareWidth = tone == .share ? used : min(max(share ?? 0, 0), used)
        let showsShare = shareWidth > 0 && (severity == .normal || tone == .plain)
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(used <= 0 && severity == .normal ? palette.emptyTrack : palette.track)
                if used > 0 {
                    Capsule()
                        .fill(palette.fill)
                        .frame(width: max(width * used, Self.minFill))
                }
                if showsShare {
                    Capsule()
                        .fill(palette.share)
                        .frame(width: max(width * shareWidth, Self.minFill))
                }
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 1))
        }
        .frame(height: Self.height)
    }
}

/// Fill, tinted track, and lighter share, per severity and appearance.
struct UsageBarPalette {
    let fill: Color
    let track: Color
    let share: Color
    let emptyTrack: Color
    let hairline: Color

    init(severity: UsageSeverity, dark: Bool) {
        let blue450 = Self.hex(0x257de0), blue300 = Self.hex(0x6aabf1)
        let yellow200 = Self.hex(0xfbb315)
        let red450 = Self.hex(0xdc3c3d), red500 = Self.hex(0xc83839), red300 = Self.hex(0xf17778)
        switch severity {
        case .normal:
            fill = blue450
            track = blue450.opacity(0.12)
            share = blue300
        case .warning:
            fill = yellow200
            track = yellow200.opacity(dark ? 0.08 : 0.12)
            share = dark ? Self.hex(0xf9dca4) : Self.hex(0xf9c967)
        case .critical:
            fill = dark ? red450 : red500
            track = red450.opacity(dark ? 0.20 : 0.12)
            share = red300
        }
        emptyTrack = (dark ? Color.white : Color.black).opacity(0.05)
        hairline = (dark ? Color.white : Color.black).opacity(0.05)
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255,
              green: Double((value >> 8) & 0xff) / 255,
              blue: Double(value & 0xff) / 255)
    }
}
