import SwiftTLA
import Testing

struct WithdrawalActionExpectationTests {
    private typealias Machine = WithdrawalAccount.Machine

    private func scenario(shortDebit: Bool) -> CheckRequest<Machine> {
        let exactDebit = Machine.Expect("exactDebit", sending: .withdraw(amount: 10),
            from: .init(balance: 20), toProduce: .init(balance: 10))
        let configuration = WithdrawalAccount.Configuration(shortDebit: shortDebit)
        return .init("Withdrawal", configuration: configuration, checking: [.nonNegativeBalance],
            deadlock: nil, interactions: .init([exactDebit], configuration: configuration))
    }

    @Test("The exact public send catches a short debit that the balance invariant permits",
          arguments: [false, true])
    func checksRequestedAmount(shortDebit: Bool) throws {
        let scenario = scenario(shortDebit: shortDebit)
        var machine = try Machine.makeMachine(configuration: scenario.configuration)
        try machine.send(.withdraw(amount: 10))
        #expect(machine.state.balance == (shortDebit ? 11 : 10))

        let report = try scenario.checkReport(maximumStates: 8)
        guard case .exhausted = report.outcome else {
            Issue.record("Expected the balance invariant search to exhaust. \(report)")
            return
        }
        #expect(report.coverage.propertyResults[.nonNegativeBalance]?.observed == .satisfied)
        #expect(report.publicActions.map(\.name) == ["exactDebit"])
        #expect(report.publicActions.map(\.verdict) == [shortDebit ? .failed : .passed])
    }

    @Test("The configured TLA interaction checks the same requested amount",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredWithdrawal(shortDebit: Bool) throws {
        let compiled = try compiledFixture(WithdrawalAccount.self, in: "WithdrawalActionExpectationFixtures.swift")
        let rendered = try compiled.render(validation: scenario(shortDebit: shortDebit))
        try #require(rendered.publicActionChecks.count == 1)
        let check = rendered.publicActionChecks[0]
        #expect(check.name == "exactDebit")
        let checkID = shortDebit ? "short-withdrawal" : "exact-withdrawal"
        let result = try pinnedTLCRun(bundle: check.bundle, id: checkID)
        #expect(result.outcome == (shortDebit ? .safetyViolation : .completed), "\(result.output)")
        if shortDebit {
            #expect(result.output.contains("Invariant \(check.invariant) is violated"))
        }
        print("Semantic probe · \(checkID) · TLC=\(result.outcome)")
    }
}
