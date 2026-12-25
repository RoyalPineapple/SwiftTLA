import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

/// The model's own `Int`, `String` and support-type names shadow Swift's and SwiftTLA's, so generated code must spell
/// every library type it uses in full.
@TLAModel
struct DescribedIntegerState {
    typealias InitialEvaluationOutcomes = Int
    typealias InitialEvaluationFailure = Int
    typealias TLAStateProjection = Int
    typealias TLAValue = Int
    enum Int: Swift.Int, SwiftTLA.FiniteTLAValueDomain, Swift.CustomStringConvertible {
        case low = 1, high = 2
        static var defaultValue: Self { .low }
        static let finiteValues: [Self] = [.low, .high]
        var description: Swift.String { self == .low ? "Low priority" : "High priority" }
    }
    enum String: Swift.String, CaseIterable { case advance }

    private(set) var rank: Int = Int.low
    private(set) var literal: Swift.Int = 1

    @TLAName("describedIntegerState") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        rank = Int.high
        literal += 1
    }
}

/// The model's own `Bool` shadows Swift's.
@TLAModel
struct BoundedExecutionCounter {
    enum Bool: String, CaseIterable { case advance }

    private(set) var count: Int = 0

    @TLAName("boundedExecutionCounter") @Process
    private static func run() async throws {
        while true {
            try await advance()
        }
    }

    @Step private mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }
}

/// The model's own `Swift` shadows the standard library's module name.
@TLAModel
struct SavedValueExecutionSwap {
    enum Swift: String, CaseIterable { case swap }

    private(set) var left: Int = 1
    private(set) var right: Int = 2

    @TLAName("savedValueExecutionSwap") @Process
    private static func run() async throws {
        while true {
            try await swap()
        }
    }

    @Step private mutating func swap() {
        let originalLeft = left
        left = right
        right = originalLeft
    }
}

@TLAModel
struct ConstrainedExecutionChoice {
    private(set) var selected: Int = 0

    @TLAName("constrainedExecutionChoice") @Process
    private static func run() async throws {
        while true {
            try await select()
        }
    }

    @Step private mutating func select() throws {
        let chosen = try #oneOf(1...3)
        selected = chosen
    }

    @Constraint var withinOne: Bool { selected <= 1 }
}

@TLAModel
struct AmbiguousExecutionChoice {
    private(set) var selected: Int = #anyOf(0...1)

    @TLAName("ambiguousExecutionChoice") @Process
    private static func run() async throws {
        while true {
            try await select()
        }
    }

    @Step private mutating func select() throws {
        try #when(selected < 2)
        let chosen = try #oneOf(1...3)
        selected = chosen
    }

    @Constraint var withinTwo: Bool { selected <= 2 }
    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { selected < 2 }
}

@Suite("Generated transition contracts")
struct NativeMachineExecutionTests {
    @Test("Occupied scalar and support names preserve generated initialization and formal projection")
    func describedEnumsPreserveFormalEncoding() throws {
        typealias Rank = DescribedIntegerState.Int
        #expect(Rank.low.description == "Low priority")
        #expect(Rank.low.tlaValue == .int(1))
        #expect(Rank(formalValue: Rank.low.tlaValue) == .low)
        let rank = try #require(TLAStateProjection.Token(validating: "rank"))
        let outcomes = try DescribedIntegerState.Machine.initialOutcomes()
        #expect(outcomes.states.count == 1)
        #expect(outcomes.failures.isEmpty)
        var machine = try DescribedIntegerState.Machine.makeMachine()
        let initialLiteral: Swift.Int = machine.state.literal
        #expect(initialLiteral == 1)
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: rank) == .int(1))
        try machine.step(.advance)
        #expect(machine.state.rank == .high)
        let nextLiteral: Swift.Int = machine.state.literal
        #expect(nextLiteral == 2)
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: rank) == .int(2))
    }

    @Test("Bounded counter preserves exact steps and complete checking")
    func counterStepsAndChecking() throws {
        var machine = try BoundedExecutionCounter.Machine.makeMachine()
        var observed = Set<Int>()

        for expected in 0...3 {
            observed.insert(machine.state.count)
            #expect(machine.state.count == expected)
            #expect(try machine.isEnabled(.advance) == (expected < 3))
            #expect(try machine.enabledActions() == (expected < 3 ? [.advance] : []))
            if expected < 3 {
                let before = machine.state
                let transitionBefore = machine.state
                try machine.step(.advance)
                #expect(transitionBefore == before)
            }
        }
        let before = machine.state
        do {
            try machine.step(.advance)
            Issue.record("A disabled action must fail")
        } catch GeneratedMachineError.noMatchingSuccessor {}
        #expect(machine.state == before)
        var checked: Set<Int> = []
        let result = try MachineValidator.run(
            initialMachines: BoundedExecutionCounter.Machine.initialMachines(), maximumStates: 16,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false
        ) { event in
            if case .state(_, let snapshot, _, _, _) = event {
                checked.insert(snapshot.state.count)
            }
        }
        if case .exhausted = result.completion {} else { Issue.record("Native checking stopped early") }
        #expect(result.initialStates == 1)
        #expect(result.states == 4)
        #expect(result.edges == 3)
        #expect(checked == observed)
    }

    @Test("Saved values preserve a swap across a complete cycle")
    func swapsSavedValues() throws {
        let value = SavedValueExecutionSwap.Swift.swap
        #expect(Set([value, value]).count == 1)
        var machine = try SavedValueExecutionSwap.Machine.makeMachine()
        for _ in 0..<2 {
            let before = machine.state
            try machine.step(.swap)
            #expect(machine.state.left == before.right)
            #expect(machine.state.right == before.left)
        }
        #expect(machine.state.left == 1)
        #expect(machine.state.right == 2)
    }

    @Test("State constraints do not resolve executable choice ambiguity")
    func constrainedChoiceRemainsAmbiguous() throws {
        var machine = try ConstrainedExecutionChoice.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.select])
        #expect(try Set(machine.successors(for: .select).map { $0.state.selected }) == [1, 2, 3])
        do {
            try machine._step(.select)
            Issue.record("All three executable choices must remain ambiguous")
        } catch GeneratedMachineError.ambiguousAction {}
        let prior = machine.snapshot
        #expect(throws: GeneratedMachineError.ambiguousAction) { try machine._step(.select) }
        #expect(machine.snapshot == prior && machine.state.selected == 0)
        let graph = try ReachabilityGraph(initialMachines: ConstrainedExecutionChoice.Machine.initialMachines(), maximumStates: 4)
        #expect(Set(graph.transitions.keys.map { $0.state.selected }) == [0, 1])
        #expect(graph.transitions.values.flatMap { $0 }.allSatisfy { $0.target.state.selected == 1 })
        #expect(graph.transitions.values.flatMap { $0 }.count == 2)
        #expect(graph.safetyViolations.isEmpty)
    }

    @Test("Every initial state and executable branch retains disabled actions and invariant failures")
    func completeChoiceGraph() throws {
        let nativeInitial = try AmbiguousExecutionChoice.Machine.initialMachines()
        #expect(nativeInitial.count == 2)
        #expect(Set(nativeInitial.map { $0.state.selected }) == [0, 1])
        var pending = nativeInitial
        var visited: Set<AmbiguousExecutionChoice.Machine.Snapshot> = []
        var edges: Set<[Int]> = []
        var violations: Set<Int> = []
        var disabled: Set<Int> = []
        while let machine = pending.popLast() {
            guard visited.insert(machine.snapshot).inserted else { continue }
            let source = machine.state.selected
            let nativeNext = try machine.successors()
            #expect(nativeNext.allSatisfy { $0.action == .select })
            #expect(nativeNext.count == (source < 2 ? 3 : 0))
            #expect(Set(nativeNext.map { $0.machine.state.selected }) == Set(source < 2 ? [1, 2, 3] : []))
            #expect(try machine.enabledActions() == (source < 2 ? [.select] : []))
            #expect(try machine.isEnabled(.select) == (source < 2))
            let failed = try machine.violatedInvariants(atLevel: 1)
            #expect(failed == (source < 2 ? [] : [.BelowTwo]))
            if !failed.isEmpty { violations.insert(source) }
            var sending = machine
            if nativeNext.isEmpty {
                disabled.insert(source)
                do {
                    try sending.step(.select)
                    Issue.record("A disabled action must fail")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                #expect(sending.state == machine.state)
            } else {
                do {
                    try sending._step(.select)
                    Issue.record("An ambiguous action must fail in a check")
                } catch GeneratedMachineError.ambiguousAction {}
                #expect(sending.state == machine.state)
                try sending.step(.select)
                #expect(nativeNext.map(\.machine.state).contains(sending.state))
            }
            for successor in nativeNext {
                let target = successor.machine.state.selected
                edges.insert([source, target])
                pending.append(successor.machine)
            }
        }
        #expect(Set(visited.map { $0.state.selected }) == [0, 1, 2, 3])
        #expect(edges == [[0, 1], [0, 2], [0, 3], [1, 1], [1, 2], [1, 3]])
        #expect(disabled == [2, 3])
        #expect(violations == [2, 3])
        let graph = try ReachabilityGraph(initialMachines: nativeInitial, maximumStates: 4)
        #expect(Set(graph.transitions.keys.map { $0.state.selected }) == [0, 1, 2])
        #expect(graph.transitions.values.flatMap { $0 }.count == 4)
        #expect(Set(graph.deadlockedStates.map { $0.state.selected }) == [2])
        #expect(Set(graph.safetyViolations.keys.map { $0.state.selected }) == [2, 3])
        let excluded = try #require(graph.safetyViolations.keys.first { $0.state.selected == 3 })
        #expect(graph.transitions[excluded] == nil)
        #expect(graph.safetyViolations[excluded] == [.invariant(.BelowTwo)])
        #expect(try graph.trace(to: excluded).count == 2)
    }

}
