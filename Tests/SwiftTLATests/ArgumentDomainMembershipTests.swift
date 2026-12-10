import Testing
@testable import SwiftTLA

/// `send` decides whether an argument is in its action's domain without building the domain.
struct ArgumentDomainMembershipTests {
    private typealias Model = RecordArgumentOverConfiguredRange

    /// Sends one record inside the domain and one outside it, and returns how long both took.
    private func sendInsideAndOutside(limit: Int) throws -> Duration {
        var machine = try Model.Machine.makeMachine(configuration: .init(limit: limit))
        let clock = ContinuousClock()
        let start = clock.now
        try machine.send(.complete(report: .init(attempt: 1, verdict: .accepted)))
        #expect(machine.state.accepted == 1)
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
            try machine.send(.complete(report: .init(attempt: 0, verdict: .accepted)))
        }
        #expect(machine.snapshot == before)
        return clock.now - start
    }

    @Test("a record argument over a fifty-million range is checked in well under a second")
    func checksLargeRecordDomainQuickly() throws {
        #expect(try sendInsideAndOutside(limit: 50_000_000) < .seconds(1))
    }

    @Test("a record argument over a range up to Int.max is accepted or rejected by send")
    func checksUnboundedRecordDomain() throws {
        #expect(try sendInsideAndOutside(limit: .max) < .seconds(1))
        let machine = try Model.Machine.makeMachine(configuration: .init(limit: .max))
        #expect(try machine.isEnabled(.complete(report: .init(attempt: 1, verdict: .rejected))))
        #expect(try !machine.isEnabled(.complete(report: .init(attempt: 0, verdict: .rejected))))
        #expect(try !machine.isEnabled(.complete(report: .init(attempt: 2, verdict: .rejected))))
    }
}
