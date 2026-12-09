import XCTest
@testable import ClaudeTracker

final class ClaudeTrackerTests: XCTestCase {

    // MARK: - ISO 8601 date parsing

    func testResetsAtDateWithFractionalSeconds() {
        let w = UsageWindow(utilization: 50, resetsAt: "2025-01-15T10:00:00.000Z")
        XCTAssertNotNil(w.resetsAtDate)
    }

    func testResetsAtDateWithoutFractionalSeconds() {
        let w = UsageWindow(utilization: 50, resetsAt: "2025-01-15T10:00:00Z")
        XCTAssertNotNil(w.resetsAtDate)
    }

    func testResetsAtDateInvalid() {
        let w = UsageWindow(utilization: 50, resetsAt: "not-a-date")
        XCTAssertNil(w.resetsAtDate)
    }

    func testResetsAtDateParsesCorrectly() {
        let w = UsageWindow(utilization: 50, resetsAt: "2025-01-15T10:00:00Z")
        var comps = DateComponents()
        comps.year = 2025; comps.month = 1; comps.day = 15
        comps.hour = 10; comps.minute = 0; comps.second = 0
        comps.timeZone = TimeZone(identifier: "UTC")
        let expected = Calendar(identifier: .gregorian).date(from: comps)
        XCTAssertEqual(w.resetsAtDate, expected)
    }

    // MARK: - Utilization fraction clamping

    func testUtilizationFractionNormal() {
        XCTAssertEqual(UsageWindow(utilization: 50, resetsAt: "").utilizationFraction, 0.5)
    }

    func testUtilizationFractionAtZero() {
        XCTAssertEqual(UsageWindow(utilization: 0, resetsAt: "").utilizationFraction, 0.0)
    }

    func testUtilizationFractionAtHundred() {
        XCTAssertEqual(UsageWindow(utilization: 100, resetsAt: "").utilizationFraction, 1.0)
    }

    func testUtilizationFractionClampsAboveHundred() {
        XCTAssertEqual(UsageWindow(utilization: 110, resetsAt: "").utilizationFraction, 1.0)
    }

    // MARK: - Subscription label inference

    func testSubscriptionLabelMax20x() {
        XCTAssertEqual(makeInfo(caps: ["claude_max"], tier: "default_claude_max_20x").subscriptionLabel, "Max 20×")
    }

    func testSubscriptionLabelMax5x() {
        XCTAssertEqual(makeInfo(caps: ["claude_max"], tier: "default_claude_max_5x").subscriptionLabel, "Max 5×")
    }

    func testSubscriptionLabelMax() {
        XCTAssertEqual(makeInfo(caps: ["claude_max"], tier: "default_claude_max").subscriptionLabel, "Max")
    }

    func testSubscriptionLabelProViaCaps() {
        XCTAssertEqual(makeInfo(caps: ["claude_pro"], tier: "").subscriptionLabel, "Pro")
    }

    func testSubscriptionLabelProViaTier() {
        XCTAssertEqual(makeInfo(caps: [], tier: "default_pro").subscriptionLabel, "Pro")
    }

    func testSubscriptionLabelTeam() {
        XCTAssertEqual(makeInfo(caps: ["claude_team"], tier: "").subscriptionLabel, "Team")
    }

    func testSubscriptionLabelEnterprise() {
        XCTAssertEqual(makeInfo(caps: ["claude_enterprise"], tier: "").subscriptionLabel, "Enterprise")
    }

    func testSubscriptionLabelNilForFreeAccount() {
        XCTAssertNil(makeInfo(caps: [], tier: "").subscriptionLabel)
    }

    func testSubscriptionLabelNilWhenNoMemberships() {
        let info = AccountInfo(fullName: nil, emailAddress: "x@x.com", memberships: nil)
        XCTAssertNil(info.subscriptionLabel)
    }

    /// Settings shows the org name only for organization plans. The check reads the
    /// canonical persisted label, which display code localizes and must not compare.
    func testOrganizationPlanComesFromTheCanonicalLabel() {
        XCTAssertTrue(Account(label: "Work", subscriptionLabel: "Team").isOrganizationPlan)
        XCTAssertTrue(Account(label: "Work", subscriptionLabel: "Enterprise").isOrganizationPlan)
        XCTAssertFalse(Account(label: "Home", subscriptionLabel: "Max 5×").isOrganizationPlan)
        XCTAssertFalse(Account(label: "New").isOrganizationPlan)
    }

    // MARK: - Version comparison

    func testVersionIsNewer() {
        XCTAssertTrue(isNewerVersion("1.9.0", than: "1.8.0"))
    }

    func testVersionIsOlder() {
        XCTAssertFalse(isNewerVersion("1.7.0", than: "1.8.0"))
    }

    func testVersionIsSame() {
        XCTAssertFalse(isNewerVersion("1.8.0", than: "1.8.0"))
    }

    func testVersionMajorBump() {
        XCTAssertTrue(isNewerVersion("2.0.0", than: "1.9.9"))
    }

    func testVersionPatchLevel() {
        XCTAssertTrue(isNewerVersion("1.8.1", than: "1.8.0"))
    }

    func testVersionTwoDigitMinor() {
        // Ensures numeric comparison (not lexicographic): "1.10.0" > "1.9.0"
        XCTAssertTrue(isNewerVersion("1.10.0", than: "1.9.0"))
    }

    // MARK: - Pace calculation

    func testPaceNilWhenHistoryEmpty() {
        XCTAssertNil(computePace(history: []))
    }

    func testPaceNilWhenOnlyOneEntry() {
        XCTAssertNil(computePace(history: [(Date(), 10.0)]))
    }

    func testPaceNilWhenElapsedTooShort() {
        let now = Date()
        // 10 seconds elapsed — below the 15s minimum
        let history = [(now.addingTimeInterval(-10), 10.0), (now, 11.0)]
        XCTAssertNil(computePace(history: history))
    }

    func testPaceNilWhenRateNegligible() {
        let now = Date()
        // 1 hr elapsed, 0.05% delta → rate = 0.05 %/hr ≤ 0.1 threshold
        let history = [(now.addingTimeInterval(-3600), 10.0), (now, 10.05)]
        XCTAssertNil(computePace(history: history))
    }

    func testPaceReturnsCorrectRate() {
        let now = Date()
        // 1 hr elapsed, 10% delta → rate = 10 %/hr
        let history = [(now.addingTimeInterval(-3600), 50.0), (now, 60.0)]
        let result = computePace(history: history)
        XCTAssertNotNil(result)
        XCTAssertEqual(result!.rate, 10.0, accuracy: 0.01)
    }

    func testPaceProjectedHours() {
        let now = Date()
        // 1 hr elapsed, 10% delta → rate = 10 %/hr; 40% remaining (100-60) → projected = 4 hr
        let history = [(now.addingTimeInterval(-3600), 50.0), (now, 60.0)]
        let result = computePace(history: history)
        XCTAssertNotNil(result)
        XCTAssertEqual(result!.projectedHours!, 4.0, accuracy: 0.01)
    }

    func testPaceProjectedHoursNilAtFull() {
        let now = Date()
        // Already at 100% → remaining = 0 → projectedHours = nil
        let history = [(now.addingTimeInterval(-3600), 90.0), (now, 100.0)]
        let result = computePace(history: history)
        XCTAssertNotNil(result)
        XCTAssertNil(result!.projectedHours)
    }

    // MARK: - Adaptive update-check interval

    func testAdaptiveCheckIntervalDefaultsWithoutEnoughDates() {
        XCTAssertEqual(adaptiveCheckInterval(from: []), 12 * 3600, accuracy: 0.5)
        XCTAssertEqual(adaptiveCheckInterval(from: [Date()]), 12 * 3600, accuracy: 0.5)
    }

    func testAdaptiveCheckIntervalClampsToFloor() {
        // Two releases 8h apart → half = 4h (the floor).
        let now = Date()
        XCTAssertEqual(adaptiveCheckInterval(from: [now, now.addingTimeInterval(-8 * 3600)]),
                       4 * 3600, accuracy: 0.5)
    }

    func testAdaptiveCheckIntervalClampsToCeiling() {
        // ~10 days apart → half = 5 days, clamped to the 24h ceiling.
        let now = Date()
        XCTAssertEqual(adaptiveCheckInterval(from: [now, now.addingTimeInterval(-10 * 24 * 3600)]),
                       24 * 3600, accuracy: 0.5)
    }

    func testAdaptiveCheckIntervalAveragesGapsAndIgnoresOrder() {
        // Gaps of 20h and 40h → avg 30h → half = 15h. Input deliberately unsorted.
        let now = Date()
        let dates = [now.addingTimeInterval(-60 * 3600), now, now.addingTimeInterval(-20 * 3600)]
        XCTAssertEqual(adaptiveCheckInterval(from: dates), 15 * 3600, accuracy: 1)
    }

    // MARK: - Window reset detection

    func testIsWindowResetTrueOnLargeForwardJumpAndLowUtil() {
        let prev = Date()
        XCTAssertTrue(isWindowReset(previous: prev, next: prev.addingTimeInterval(5 * 3600), utilization: 2))
    }

    func testIsWindowResetFalseAtExactlyOneHour() {
        let prev = Date()
        XCTAssertFalse(isWindowReset(previous: prev, next: prev.addingTimeInterval(3600), utilization: 0))
    }

    func testIsWindowResetFalseWhenUtilizationStillHigh() {
        let prev = Date()
        XCTAssertFalse(isWindowReset(previous: prev, next: prev.addingTimeInterval(5 * 3600), utilization: 6))
    }

    // MARK: - Stale data detection

    func testWindowIsStaleWhenResetPassedAfterLastFetch() {
        let now = Date()
        XCTAssertTrue(windowIsStale(resetsAt: now.addingTimeInterval(-3600),
                                    lastUpdated: now.addingTimeInterval(-2 * 3600), now: now))
    }

    func testWindowIsStaleFalseWhenFetchedAfterReset() {
        let now = Date()
        XCTAssertFalse(windowIsStale(resetsAt: now.addingTimeInterval(-3600),
                                     lastUpdated: now.addingTimeInterval(-600), now: now))
    }

    func testWindowIsStaleFalseWhenResetInFuture() {
        let now = Date()
        XCTAssertFalse(windowIsStale(resetsAt: now.addingTimeInterval(3600),
                                     lastUpdated: now.addingTimeInterval(-600), now: now))
    }

    func testWindowIsStaleFalseWhenNilInputs() {
        let now = Date()
        XCTAssertFalse(windowIsStale(resetsAt: nil, lastUpdated: now, now: now))
        XCTAssertFalse(windowIsStale(resetsAt: now, lastUpdated: nil, now: now))
    }

    // MARK: - Construction / startup split

    /// A bare `UsageViewModel()` must stay constructible: `init()` only loads preferences,
    /// and all live work (observers, polling, update checks) waits for `start()`.
    @MainActor
    func testViewModelIsConstructibleWithoutSideEffects() {
        let vm = UsageViewModel()
        XCTAssertNil(vm.activeAccountID)
        XCTAssertNil(vm.usage)
        XCTAssertFalse(vm.isAuthenticated)
    }

    /// `make test` launches the app itself as the test host (same bundle id, same
    /// preferences), so `ClaudeTrackerApp.init` must recognise the run and skip the live
    /// startup — otherwise every test run polls claude.ai with the user's real sessions.
    func testTestHostIsRecognisedAsUnitTestRun() {
        XCTAssertTrue(ClaudeTrackerApp.isRunningUnitTests)
    }

    /// An active id missing from the roster (a placeholder reclaimed at launch, or a roster
    /// that failed to decode) must not read as signed in: it left the popover on a
    /// permanent "Loading…" with no sign-in button.
    @MainActor
    func testIsAuthenticatedRequiresTheActiveAccountInTheRoster() {
        let vm = UsageViewModel()
        vm.activeAccountID = UUID()
        XCTAssertFalse(vm.isAuthenticated)

        let account = Account(label: "Work")
        vm.accounts = [account]
        vm.activeAccountID = account.id
        XCTAssertTrue(vm.isAuthenticated)

        vm.statesByAccount[account.id, default: .init()].sessionExpired = true
        XCTAssertFalse(vm.isAuthenticated)
    }

    /// A rejected session must be signed back in on the same account: the expired state used
    /// to offer only "Add a Claude account" (a duplicate row that stranded the history), and a
    /// stale 401 count survived re-sign-in, so the next single 401 expired the new session.
    @MainActor
    func testSessionNeedsSignInFromTheFirst401UntilASessionIsFound() {
        let vm = UsageViewModel()
        let account = Account(label: "Work")
        vm.accounts = [account]
        vm.activeAccountID = account.id
        XCTAssertFalse(vm.sessionNeedsSignIn)

        vm.statesByAccount[account.id, default: .init()].consecutive401s = 1
        XCTAssertTrue(vm.sessionNeedsSignIn)
        vm.statesByAccount[account.id]?.consecutive401s = 2
        vm.statesByAccount[account.id]?.sessionExpired = true
        XCTAssertTrue(vm.sessionNeedsSignIn)

        vm.handleSessionFound()
        XCTAssertFalse(vm.sessionNeedsSignIn)
        XCTAssertEqual(vm.statesByAccount[account.id]?.consecutive401s, 0)
        XCTAssertTrue(vm.isAuthenticated)
    }

    /// The header badge must survive a failed `/api/account` fetch (e.g. launch at login before
    /// the network is up) by falling back to the plan the roster saved from an earlier session.
    @MainActor
    func testActiveSubscriptionLabelFallsBackToTheRosterCopy() {
        let vm = UsageViewModel()
        let account = Account(label: "Work", subscriptionLabel: "Max 5×")
        vm.accounts = [account]
        vm.activeAccountID = account.id
        XCTAssertEqual(vm.activeSubscriptionLabel, "Max 5×")

        vm.statesByAccount[account.id, default: .init()].accountInfo = makeInfo(caps: ["claude_pro"], tier: "default_claude_pro")
        XCTAssertEqual(vm.activeSubscriptionLabel, "Pro")
    }

    /// The pace history takes a window's one-decimal figure when the payload has one, and the
    /// whole number otherwise (CT-012): whole numbers move a point at a time, which left slow
    /// windows with no pace or a rate inflated by one step. Mac-only: the Windows suite
    /// references Core, not the view model that records the history.
    @MainActor
    func testThePaceHistoryRecordsTheDecimal() throws {
        let json = """
        {
          "five_hour": {"utilization": 22.0, "utilization_precise": 21.8, "resets_at": null},
          "seven_day": {"utilization": 23.0, "resets_at": null},
          "limits": [{"kind": "weekly_scoped", "percent": 43, "percent_precise": 42.5,
                      "scope": {"model": {"display_name": "Fable"}}}]
        }
        """
        let response = try JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
        let vm = UsageViewModel()
        let id = UUID()
        vm.recordHistory(accountID: id, response: response)

        let history = try XCTUnwrap(vm.statesByAccount[id]?.utilizationHistory)
        XCTAssertEqual(history["five_hour"]?.map { $0.1 }, [21.8])
        XCTAssertEqual(history["seven_day"]?.map { $0.1 }, [23])
        XCTAssertEqual(history["scoped.Fable"]?.map { $0.1 }, [42.5])
    }

    /// A weekly row shows the week's pace, so it reads while idle (CT-013). Mac-only, like the
    /// test above: the Windows suite references Core, not the view model.
    @MainActor
    func testAWeeklyRowShowsTheWeeksPace() throws {
        let vm = try viewModelIdleAt96PercentOfTheWeek()
        let pace = try XCTUnwrap(vm.pace(for: "seven_day"))
        XCTAssertEqual(pace.rate, 1.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(pace.projectedHours), 4.0, accuracy: 0.01)
    }

    /// The poll interval keeps every window's 5-minute pace (CT-013): an idle window at 96%
    /// polls on the 3 s fallback, where the week's pace (4 hours to full) would slow it to 10 s.
    @MainActor
    func testThePollIntervalKeepsTheRecentPaceOfAWeeklyWindow() throws {
        XCTAssertEqual(try viewModelIdleAt96PercentOfTheWeek().computeAdaptiveInterval(), 3)
    }

    // MARK: - Helpers

    /// One signed-in account whose 7-Day window is at 96%, 96 hours into its week, and has not
    /// moved over the last minute.
    @MainActor
    private func viewModelIdleAt96PercentOfTheWeek() throws -> UsageViewModel {
        let reset = ISO8601DateFormatter().string(from: Date().addingTimeInterval(72 * 3600))
        let json = #"{"seven_day": {"utilization": 96.0, "resets_at": "\#(reset)"}}"#
        let vm = UsageViewModel()
        let account = Account(label: "Work")
        vm.accounts = [account]
        vm.activeAccountID = account.id
        vm.statesByAccount[account.id, default: .init()].usage = try JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
        let now = Date()
        vm.statesByAccount[account.id]?.utilizationHistory["seven_day"] = [(now.addingTimeInterval(-60), 96), (now, 96)]
        return vm
    }

    private func makeInfo(caps: [String], tier: String) -> AccountInfo {
        let org = AccountOrganization(capabilities: caps, rateLimitTier: tier, ravenType: nil)
        return AccountInfo(fullName: nil, emailAddress: "t@t.com", memberships: [AccountMembership(organization: org)])
    }
}
