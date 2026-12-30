import ModelRunSupport
import Testing
@testable import SwiftTLA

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
        for verdict in Shapes.Verdict.allCases {
            let report = Shapes.Report(attempt: value, verdict: verdict)
            all.append((.report(report: report), 6, attempt))
            all.append((.acceptedReport(report: report), 7, attempt && verdict == .accepted))
            all.append((.nestedReport(report: report), 8,
                        attempt && value != skip || -2 <= value && value <= 0 && verdict == .rejected))
        }
        for second in probes {
            let span = Shapes.Span(first: value, second: second)
            all.append((.span(span: span), 9, attempt && 1 <= second && second <= value))
            all.append((.repeated(span: span), 11, attempt && second == value))
        }
    }
    return all
}

/// The values of an action parameter come from the author's own `@In` expression, evaluated on the author's struct:
/// the checker walks them, and `send` accepts exactly their members.
struct ArgumentDomainMembershipTests {
    private typealias Model = RecordArgumentOverConfiguredRange

    @Test("a record argument inside its domain is sent and one outside it is refused")
    func sendsOnlyMembers() throws {
        var machine = try Model.makeMachine(configuration: .init(limit: 3))
        #expect(try machine.isEnabled(.complete(report: .init(attempt: 1, verdict: .rejected))))
        #expect(try !machine.isEnabled(.complete(report: .init(attempt: 0, verdict: .rejected))))
        #expect(try !machine.isEnabled(.complete(report: .init(attempt: 4, verdict: .rejected))))
        try machine.send(.complete(report: .init(attempt: 1, verdict: .accepted)))
        #expect(machine.accepted == 1)
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "report is not one of its @In values")) {
            try machine.send(.complete(report: .init(attempt: 0, verdict: .accepted)))
        }
        #expect(machine.snapshot == before)
    }

    @Test("enumeration and direct dispatch agree on every record alternative of a small range")
    func enumeratesRecordAlternatives() throws {
        typealias Alternatives = RecordAlternativesOverConfiguredRange
        let initial = try Alternatives.makeMachine(configuration: .init(limit: 3))
        let expected = Set((1...3).flatMap { attempt -> [Alternatives.Action] in
            [
                .complete(report: .init(attempt: attempt, verdict: .accepted)),
                .complete(report: .init(attempt: attempt, verdict: .rejected))
            ]
        })
        let candidates = try initial.actionCandidates()
        #expect(candidates.count == expected.count)
        #expect(Set(candidates) == expected)
        let successors = try initial.successors()
        #expect(successors.count == expected.count)
        #expect(Set(successors.map(\.action)) == expected)
        for (action, successor) in successors {
            #expect(action == .complete(report: successor.last))
            #expect(try initial.isEnabled(action))
            var sent = initial
            try sent.send(action)
            #expect(sent.snapshot == successor.snapshot)
        }
    }

    @Test("each domain shape accepts exactly the members of the domain the checker enumerates",
          arguments: [0, 1, 3], [9, 2, 3])
    func acceptsExactlyTheDomain(limit: Int, skip: Int) throws {
        for wide in [true, false] {
            let machine = try Shapes.makeMachine(configuration: .init(limit: limit, skip: skip, wide: wide))
            let built = Set(try machine.actionCandidates()).subtracting([.probeUnion])
            let yielded = Dictionary(grouping: try machine.successors()) { $0.action }
            var members = 0
            for (action, number, member) in shapedActions(limit: limit, skip: skip, wide: wide) {
                let expected = member ? [number] : []
                #expect(built.contains(action) == member, "\(action)")
                #expect(try machine.isEnabled(action) == member, "\(action)")
                #expect(yielded[action, default: []].map { $0.machine.last } == expected, "\(action)")
                var visited: [Shapes] = []
                #expect(try machine.visitSuccessors(for: action) {
                    visited.append($0.snapshot)
                    return true
                } == member, "\(action)")
                #expect(visited.map(\.last) == expected, "\(action)")
                var sent = machine
                if member {
                    try sent.send(action)
                    #expect(sent.snapshot == visited.first, "\(action)")
                    members += 1
                } else {
                    #expect("\(action)") { try sent.send(action) } throws: { isRefusal($0) }
                    #expect(sent.snapshot == machine.snapshot)
                }
            }
            // Every member of every domain was probed.
            #expect(members == built.count)
        }
    }

    @Test("enabledness for one selected argument is decided by the argument's membership")
    func decidesSelectedEnabledness() throws {
        var machine = try Shapes.makeMachine(configuration: .init(limit: 3, skip: 7, wide: true))
        // Zero is not an argument of `inUnion`.
        #expect(try !machine.isEnabled(.probeUnion))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "isEnabled(.action(.inUnion(value: last))) does not hold; value is not one of its @In values")) { try machine.send(.probeUnion) }
        try machine.send(.inUnion(value: -3))
        // Two, the number `inUnion` records, is in the range.
        #expect(try machine.isEnabled(.probeUnion))
        try machine.send(.probeUnion)
        #expect(machine.last == 12)
        #expect(try !machine.isEnabled(.probeUnion))
        try machine.send(.inRange(value: 1))
        try machine.send(.probeUnion)
        #expect(machine.last == 12)
    }

    @Test("the checker offers a domain's values once each, in the order of formal values")
    func offersValuesOnceInFormalOrder() throws {
        typealias Unordered = UnorderedArgumentDomains
        let sizes: Set<Int> = [9, 1, 4, 7, 2]
        let machine = try Unordered.makeMachine(configuration: .init(sizes: sizes))
        let candidates = try machine.actionCandidates()
        let repeated = candidates.compactMap { action -> Int? in
            if case .repeated(let value) = action { value } else { nil }
        }
        #expect(repeated == [1, 2, 3])
        let sized = candidates.compactMap { action -> Int? in
            if case .sized(let size) = action { size } else { nil }
        }
        #expect(sized == [2, 4, 7, 9])
        let lit = candidates.compactMap { action -> Unordered.Light? in
            if case .lit(let light) = action { light } else { nil }
        }
        #expect(Set(lit) == [.green, .red])
        #expect(lit == lit.sorted { $0.tlaValue < $1.tlaValue })
        let picked = candidates.compactMap { action -> Unordered.Light? in
            if case .pick(let light) = action { light } else { nil }
        }
        #expect(Set(picked) == Set(Unordered.Light.allCases))
        #expect(picked == picked.sorted { $0.tlaValue < $1.tlaValue })
        // A set built again lists its members in another order; the machine's order does not follow it.
        for _ in 0..<8 {
            let again = try Unordered.makeMachine(configuration: .init(sizes: Set(sizes.shuffled())))
            #expect(try again.actionCandidates() == candidates)
        }
        // A value outside the domain is refused, one inside it is taken.
        var sent = machine
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "size is not one of its @In values")) { try sent.send(.sized(size: 1)) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "chosen is not one of its @In values")) { try sent.send(.lit(light: .amber)) }
        try sent.send(.sized(size: 7))
        #expect(sent.last == 7)
    }
}

// A domain the author's expression cannot compute stops the program, as it would in the app. Each check runs in a
// child process.
#if os(macOS) || os(Linux)
extension ArgumentDomainMembershipTests {
    @Test("a domain whose expression divides by zero stops the process")
    func failingDomainStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try ArgumentDomainShapes.makeMachine(configuration: .init(limit: 3, skip: 0, wide: true))
            try atTrap { try machine.isEnabled(.inFailingUnion(value: 1)) }
        })
    }
}
#endif

extension ArgumentDomainMembershipTests {
    @Test("An actor checks only the chosen input, even when a sibling domain would trap")
    func selectedActorDomain() async throws {
        let start = try Shapes.makeMachine(configuration: .init(limit: 3, skip: 0, wide: true))
        let actor = try await Shapes.Actor(machine: start, handler: nil)
        await #expect(throws: MachineActorError.outOfDomain) { try await actor.send(.inRange(value: 4)) }
        #expect(await actor.state.last == 0)
        try await actor.send(.inRange(value: 3))
        #expect(await actor.state.last == 1)
    }

    @Test func aNewSourceUsesItsOwnInputRange() throws {
        var machine = try MovingInputRange.makeMachine(configuration: .init(lower: 1))
        let before: [MovingInputRange.Action] = [.take(value: 1), .take(value: 2), .take(value: 3), .take(value: 4), .reset]
        #expect(try machine.enabledActions() == before)
        try machine.send(.take(value: 3))
        let after = Array(before.dropFirst(2))
        #expect(try machine.enabledActions() == after)
        var offered: [MovingInputRange.Action] = []
        try machine.visitOutcomes(for: nil) { event in
            if case .step(let step) = event { offered.append(step.action) }
            return true
        }
        #expect(offered == after)
        #expect(try machine.successors(for: .take(value: 2)).isEmpty)
        #expect(try !machine.isEnabled(.take(value: 2)))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "value >= first does not hold")) {
            try machine.send(.take(value: 2))
        }
        #expect(machine.first == 3)
        var narrowed = try MovingInputRange.makeMachine(configuration: .init(lower: 3))
        #expect(try narrowed.enabledActions() == after)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "value is not one of its @In values")) {
            try narrowed.send(.take(value: 2))
        }
        #expect(narrowed.first == 1)
        try machine.send(.reset)
        #expect(try machine.enabledActions() == before)
    }
}
