// Draws the README's pictures from the app's own views, with made-up accounts and usage.
//
//   make screenshots        # compiles this with the app's sources and writes docs/screenshots/
//
// It is a program of its own (see Info.plist), so its settings are its own too: nothing of
// yours is read or changed. Nothing is fetched, and its windows never reach the screen.
import AppKit
import SwiftUI

let domain = "local.claudetracker-screenshots"
precondition(Bundle.main.bundleIdentifier == domain, "Run it with make screenshots: here it would use another app's settings.")
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

// MARK: - Made-up usage

let now = Date()
// Three in the afternoon, whenever this runs: the reset lines and the charts show the time of day.
let utcHour = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: now).hour!
let offset = (15 - utcHour + 36) % 24 - 12
setenv("TZ", offset > 0 ? "Etc/GMT-\(offset)" : "Etc/GMT+\(-offset)", 1)
NSTimeZone.resetSystemTimeZone()

let hoursToSessionReset = 1.57, hoursToWeekReset = 77.6
let sessionReset = now.addingTimeInterval(hoursToSessionReset * 3600)
let weekReset = now.addingTimeInterval(hoursToWeekReset * 3600)

/// The payload claude.ai answers with, so the rows go through the app's own decoding.
func usage() -> UsageResponse {
    let session = sessionReset.ISO8601Format(), week = weekReset.ISO8601Format()
    let json = """
    {"five_hour": {"utilization": 72, "resets_at": "\(session)"},
     "seven_day": {"utilization": 52, "resets_at": "\(week)"},
     "limits": [
       {"kind": "session", "percent": 72, "resets_at": "\(session)"},
       {"kind": "weekly_all", "percent": 52, "resets_at": "\(week)"},
       {"kind": "weekly_scoped", "percent": 94, "resets_at": "\(week)", "scope": {"model": {"display_name": "Fable"}}}],
     "weekly_scoped_shares": [{"limit_index": 2, "used_percent_of_weekly": 47, "allowance_percent_of_weekly": 50}]}
    """
    return try! JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
}

/// A week of samples, five minutes apart as the app keeps them and the same on every run: usage
/// climbs while someone works, stands still at night and starts again at each reset.
func history() -> [UsageDataPoint] {
    let ago = (0..<2016).reversed().map { Double($0) / 12 }
    let busy = ago.map { ago -> Double in
        let hour = (15 - ago).truncatingRemainder(dividingBy: 24)
        return (8..<23).contains(hour < 0 ? hour + 24 : hour) ? 1 + 0.7 * sin(ago * 5) * cos(ago * 1.7) : 0
    }
    /// Adds the work up since the last reset, on the scale that puts the latest sample at `value`.
    func climb(to value: Double, resetIn hours: Double, every length: Double) -> [Double] {
        var sums = busy
        for i in 1..<sums.count where Int((hours + ago[i]) / length) == Int((hours + ago[i - 1]) / length) { sums[i] += sums[i - 1] }
        return sums.map { min(100, $0 * value / sums.last!) }
    }
    let session = climb(to: 72, resetIn: hoursToSessionReset, every: 5)
    let week = climb(to: 52, resetIn: hoursToWeekReset, every: weeklyWindowHours)
    let model = climb(to: 94, resetIn: hoursToWeekReset, every: weeklyWindowHours)
    return ago.indices.map { i in
        let time = now.addingTimeInterval(-ago[i] * 3600)
        func pace(_ percent: Double) -> Double? { weeklyPace(utilization: percent, resetsAt: weekReset, now: time)?.rate }
        let rise = i == 0 ? 0 : session[i] - session[i - 1]
        return UsageDataPoint(timestamp: time, fiveHour: session[i], sevenDay: week[i],
                              fiveHourPace: rise > 0 ? rise * 12 : nil, sevenDayPace: pace(week[i]),
                              models: ["scoped.Fable": model[i]], modelPaces: pace(model[i]).map { ["scoped.Fable": $0] })
    }
}

@MainActor func model(tab: Int = 0) -> UsageViewModel {
    let settings = UserDefaults.standard
    settings.removePersistentDomain(forName: domain)
    settings.set(2, forKey: PrefKey.notificationDefaultsVersion)
    settings.set(true, forKey: PrefKey.notify7Day)
    settings.set(true, forKey: PrefKey.notifyPace)
    settings.set(tab, forKey: PrefKey.selectedTab)
    settings.set("seven_day", forKey: PrefKey.chartHiddenSeries)

    let work = Account(label: "Work", email: "alex@example.com", subscriptionLabel: "Max 5×")
    let studio = Account(label: "Studio", email: "alex@studio.example", subscriptionLabel: "Team", orgName: "Studio Example")
    var state = AccountState()
    state.usage = usage()
    state.lastUpdated = now
    state.subscription = SubscriptionDetails(status: "active", billingInterval: "monthly",
                                             nextChargeAt: now.addingTimeInterval(19 * 86400).ISO8601Format(), planEndingAt: nil)
    state.utilizationHistory["five_hour"] = [(now - 240, 70.7), (now - 120, 71.4), (now, 72)]
    state.usageHistory = history()

    let viewModel = UsageViewModel()
    viewModel.accounts = [work, studio]
    viewModel.statesByAccount[work.id] = state
    viewModel.activeAccountID = work.id
    return viewModel
}

// MARK: - Drawing

/// Settings asks for a Dock icon and to come forward; here nothing may.
final class Host: NSApplication {
    override func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool { true }
    override func activate() {}
}

/// A window that stays off every screen (Settings moves its own to the middle of one) and
/// draws its controls in colour, as the window in use does.
final class Stage: NSWindow {
    @objc func _hasActiveControls() -> Bool { true }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func setFrame(_ frame: NSRect, display: Bool, animate: Bool) {}
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

@MainActor func draw(_ view: some View, background: NSColor, to name: String) {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let host = NSHostingView(rootView: view
        .background(Color(nsColor: background))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1)))
    host.appearance = NSAppearance(named: .darkAqua)
    let window = Stage(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: host.fittingSize),
                       styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = host.appearance
    window.isOpaque = false
    window.backgroundColor = .clear
    window.contentView = host
    window.orderBack(nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
    let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    precondition(picture.pixelsWide == Int(host.bounds.width * 2), "Run it with a Retina screen: the pictures are drawn at twice their size.")
    host.cacheDisplay(in: host.bounds, to: picture)
    try! picture.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    window.orderOut(nil)
    print("\(name): \(picture.pixelsWide) x \(picture.pixelsHigh)")
}

let app = Host.shared
MainActor.assumeIsolated {
    let popover = popoverBackground(isDark: true)
    draw(MenuBarView(viewModel: model()), background: popover, to: "popover-usage.png")
    draw(MenuBarView(viewModel: model(tab: 1)), background: popover, to: "popover-charts.png")
    draw(SettingsView(viewModel: model()).fixedSize(horizontal: false, vertical: true),
         background: .windowBackgroundColor, to: "settings.png")
    UserDefaults.standard.removePersistentDomain(forName: domain)
}
