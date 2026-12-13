import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

private typealias Shapes = ArgumentDomainShapes

/// Each shaped action with the number it records and a plain Swift statement of its domain.
private func shapedActions(limit: Int, skip: Int, wide: Bool) -> [(action: Shapes.Action, number: Int, member: Bool)] {
    var all: [(action: Shapes.Action, number: Int, member: Bool)] = []
    let probes = Array(-5...(limit + 5)) + [39, 40, 41, .min, .max]
    for value in probes {
        let attempt = 1 <= value && value <= limit
        all.append((.inRange(value: value), 1, attempt))
        all.append((.inUnion(value: value), 2, attempt || value == -3 || value == 40))
        all.append((.inConditional(value: value), 3, wide ? attempt : value == 2 || value == 3))
        all.append((.inFiltered(value: value), 4, attempt && value != skip))
        all.append((.inDifference(value: value), 5, attempt && value != skip && 0 <= value && value <= 4))
        all.append((.inFailingUnion(value: value), 13, attempt || 1 <= value && value <= 6 / skip))
        all.append((.doubled(value: value), 10, value % 2 == 0 && 1 <= value / 2 && value / 2 <= limit))
        for verdict in Shapes.Action.Verdict.allCases {
            let report = Shapes.Action.Report(attempt: value, verdict: verdict)
            all.append((.report(report: report), 6, attempt))
            all.append((.acceptedReport(report: report), 7, attempt && verdict == .accepted))
            all.append((.nestedReport(report: report), 8,
                        attempt && value != skip || -2 <= value && value <= 0 && verdict == .rejected))
        }
        for second in probes {
            let span = Shapes.Action.Span(first: value, second: second)
            all.append((.span(span: span), 9, attempt && 1 <= second && second <= value))
            all.append((.repeated(span: span), 11, attempt && second == value))
        }
    }
    return all
}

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

    @Test("each domain shape accepts exactly the members of the domain the checker enumerates",
          arguments: [0, 1, 3], [9, 2, 3])
    func acceptsExactlyTheDomain(limit: Int, skip: Int) throws {
        for wide in [true, false] {
            let machine = try Shapes.Machine.makeMachine(configuration: .init(limit: limit, skip: skip, wide: wide))
            let built = Set(try machine.actionCandidates()).subtracting([.probeUnion])
            let yielded = Dictionary(grouping: try machine.successors()) { $0.action }
            var context = CheckingContext(registers: try machine.initialCheckingRegisters())
            var members = 0
            for (action, number, member) in shapedActions(limit: limit, skip: skip, wide: wide) {
                let expected = member ? [number] : []
                #expect(built.contains(action) == member, "\(action)")
                #expect(try machine.isEnabled(action) == member, "\(action)")
                #expect(yielded[action, default: []].map { $0.machine.state.last } == expected, "\(action)")
                var visited: [Shapes.Machine.Snapshot] = []
                #expect(try machine.visitSuccessors(for: action, checking: &context) {
                    visited.append($0.snapshot)
                    return true
                } == member, "\(action)")
                #expect(visited.map(\.state.last) == expected, "\(action)")
                var sent = machine
                if member {
                    try sent.send(action)
                    #expect(sent.snapshot == visited.first, "\(action)")
                    members += 1
                } else {
                    #expect(throws: GeneratedMachineError.noMatchingSuccessor, "\(action)") { try sent.send(action) }
                    #expect(sent.snapshot == machine.snapshot)
                }
            }
            // Every member of every domain was probed.
            #expect(members == built.count)
        }
    }

    @Test("The first argument above a huge upper bound stays outside the action")
    func hugeRangeChecksTheFirstExcludedArgument() throws {
        let machine = try Shapes.Machine.makeMachine(configuration: .init(limit: .max - 1, skip: 7, wide: true))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        let last = Shapes.Action.inRange(value: .max - 1)
        let afterLast = Shapes.Action.inRange(value: .max)
        #expect(try machine.isEnabled(last))
        #expect(try !machine.isEnabled(afterLast))
        var visited: [Shapes.Machine.Snapshot] = []
        #expect(try machine.visitSuccessors(for: last, checking: &context) {
            visited.append($0.snapshot)
            return true
        })
        #expect(try !machine.visitSuccessors(for: afterLast, checking: &context) { _ in
            Issue.record("An excluded argument reached the successor visitor")
            return true
        })
        #expect(visited.map(\.state.last) == [1])
        var sent = machine
        try sent.send(last)
        #expect(sent.snapshot == visited.first)
        let beforeRejection = sent.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try sent.send(afterLast) }
        #expect(sent.snapshot == beforeRejection)
    }

    @Test("a shaped domain over a range up to Int.max is decided from the argument")
    func decidesUnboundedShapes() throws {
        let machine = try Shapes.Machine.makeMachine(configuration: .init(limit: .max, skip: 7, wide: true))
        let inside: [Shapes.Action] = [
            .inRange(value: .max), .inUnion(value: -3), .inUnion(value: 9), .inConditional(value: .max),
            .inFiltered(value: 8), .inDifference(value: 4), .report(report: .init(attempt: .max, verdict: .rejected)),
            .acceptedReport(report: .init(attempt: 5, verdict: .accepted)),
            .nestedReport(report: .init(attempt: -2, verdict: .rejected)),
            .nestedReport(report: .init(attempt: 6, verdict: .accepted)),
            .span(span: .init(first: .max, second: .max - 1))
        ]
        let outside: [Shapes.Action] = [
            .inRange(value: 0), .inUnion(value: -4), .inConditional(value: .min), .inFiltered(value: 7),
            .inDifference(value: 5), .inDifference(value: 7), .report(report: .init(attempt: 0, verdict: .rejected)),
            .acceptedReport(report: .init(attempt: 5, verdict: .rejected)),
            .nestedReport(report: .init(attempt: 7, verdict: .accepted)),
            .nestedReport(report: .init(attempt: -2, verdict: .accepted)),
            .span(span: .init(first: 3, second: 4))
        ]
        for action in inside {
            var sent = machine
            try sent.send(action)
            #expect(try machine.isEnabled(action), "\(action)")
        }
        for action in outside {
            var sent = machine
            #expect(throws: GeneratedMachineError.noMatchingSuccessor, "\(action)") { try sent.send(action) }
            #expect(try !machine.isEnabled(action), "\(action)")
        }
    }

    @Test("an operand of the domain that fails still fails for an argument the other operand holds")
    func keepsOperandFailure() throws {
        let machine = try Shapes.Machine.makeMachine(configuration: .init(limit: 3, skip: 0, wide: true))
        // Building the domain divides by zero. The check gave that error before, for every argument.
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.actionCandidates() }
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        for value in [1, 4] {
            let action = Shapes.Action.inFailingUnion(value: value)
            #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.isEnabled(action) }
            #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                try machine.visitSuccessors(for: action, checking: &context) { _ in
                    Issue.record("A failing argument domain reached the successor visitor")
                    return true
                }
            }
            var sent = machine
            #expect(throws: NativeMachineEvaluationError.divisionByZero) { try sent.send(action) }
            #expect(sent.snapshot == machine.snapshot)
        }
        var other = machine
        try other.send(.inRange(value: 3))
        #expect(other.state.last == 1)
    }

    @Test("enabledness for one selected argument is decided from the argument")
    func decidesSelectedEnabledness() throws {
        var machine = try Shapes.Machine.makeMachine(configuration: .init(limit: .max, skip: 7, wide: true))
        // Zero is not an argument of `inUnion`.
        #expect(try !machine.isEnabled(.probeUnion))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.probeUnion) }
        try machine.send(.inUnion(value: -3))
        // Two, the number `inUnion` records, is in the range.
        #expect(try machine.isEnabled(.probeUnion))
        try machine.send(.probeUnion)
        #expect(machine.state.last == 12)
        try machine.send(.inFiltered(value: 8))
        try machine.send(.probeUnion)
        try machine.send(.inFailingUnion(value: .max))
        #expect(machine.state.last == 13)
        try machine.send(.probeUnion)
        #expect(machine.state.last == 12)
    }

    @Test("the execution report names the arguments whose check builds a domain holding a range")
    func reportsEnumeratingChecks() throws {
        let fixtures = "ArgumentDomainMembershipFixtures.swift"
        let shapes = try compiledFixture(Shapes.self, in: fixtures).executionReport
        let enumerating = shapes.actions.filter { !$0.argumentChecksEnumeratingDomain.isEmpty }
        #expect(enumerating.map(\.name) == ["doubled", "repeated"])
        #expect(enumerating.map(\.argumentChecksEnumeratingDomain) == [["value"], ["span"]])
        let records = try compiledFixture(Model.self, in: fixtures).executionReport
        #expect(records.actions.allSatisfy { $0.argumentChecksEnumeratingDomain.isEmpty })
    }
}
