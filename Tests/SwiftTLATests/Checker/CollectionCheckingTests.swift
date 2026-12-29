import ModelRunSupport
import Testing
@testable import SwiftTLA

struct CollectionCheckingTests {
    @Test("independent set steps preserve the complete generated graph")
    func checksSetSteps() throws {
        let graph = try ReachabilityGraph(initialMachines: SetStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.transitions.keys.map(\.state.seen)) == [Set<Int>(), Set<Int>([1])])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 3)
        #expect(graph.safetyViolations.isEmpty)
        let empty = try #require(graph.transitions.first { $0.key.state.seen.isEmpty }?.value)
        #expect(empty.count == 1)
        #expect(empty.contains { $0.action == .add && $0.target.state.seen == Set([1]) })
        let occupied = try #require(graph.transitions.first { $0.key.state.seen == Set([1]) }?.value)
        #expect(occupied.count == 2)
        #expect(occupied.contains { $0.action == .add && $0.target.state.seen == Set([1]) })
        #expect(occupied.contains { $0.action == .remove && $0.target.state.seen.isEmpty })
        let tla = try CheckedTurn(machine: SetStepMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle.tla
        #expect(tla.contains(#"seen' = seen \union {1}"#))
        #expect(tla.contains(#"seen' = seen \ {1}"#))
        #expect(tla.contains("VARIABLE seen\n"))
    }

    @Test("bounded array append has exactly one unfinished deadlock")
    func checksArraySteps() throws {
        let graph = try ReachabilityGraph(initialMachines: ArrayStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.initialStates.map(\.state.values)) == [[]])
        #expect(Set(graph.transitions.keys.map(\.state.values)) == [[], [1], [1, 1]])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 2)
        #expect(Set(graph.deadlockedStates.map(\.state.values)) == [[1, 1]])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.values == [1, 1])
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        for (source, target) in [([Int](), [1]), ([1], [1, 1])] {
            let outgoing = try #require(graph.transitions.first { $0.key.state.values == source }?.value)
            #expect(outgoing.count == 1)
            #expect(outgoing.contains { $0.action == .append && $0.target.state.values == target })
        }
        var committed = try ArrayStepMachine.Machine.makeMachine()
        for expected in [[1], [1, 1]] {
            var reached: [ArrayStepMachine.Machine.Snapshot] = []
            var yields: [NativeBranchYield] = []
            try committed.visitOutcomes(for: .append) { outcome in
                guard case .step(let step) = outcome else { return true }
                reached.append(step.successor.snapshot)
                yields.append(try #require(step.branch))
                return true
            }
            #expect(yields == [.init(arm: nil)])
            try committed.send(.append)
            #expect(reached == [committed.snapshot])
            #expect(committed.snapshot.state.values == expected)
        }
        let full = committed.snapshot
        var offered: [ArrayStepMachine.Action] = []
        try committed.visitOutcomes(for: .append) { outcome in
            switch outcome {
            case .attempt(let action): offered.append(action)
            case .step, .capacityRejected: Issue.record("A full collection must refuse")
            }
            return true
        }
        #expect(offered == [.append])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "values.count < 2 does not hold")) { try committed.send(.append) }
        #expect(committed.snapshot == full)
        let bundle = try CheckedTurn(machine: ArrayStepMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"values' = Append(values, 1)"#))
    }

    @Test("sequence concatenation preserves order, repeated values, and complete states")
    func checksSequenceConcatenation() throws {
        let graph = try ReachabilityGraph(
            initialMachines: SequenceConcatenationMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.initialStates.count == 1)
        #expect(Set(graph.transitions.keys.map(\.state.front)) == [[1], [1, 2, 2]])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 1)
        #expect(Set(graph.deadlockedStates.map(\.state.front)) == [[1, 2, 2]])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        for state in graph.transitions.keys { #expect(state.state.back == [2, 2]) }
        let outgoing = try #require(graph.transitions.first { $0.key.state.front == [1] }?.value)
        #expect(outgoing.count == 1)
        #expect(outgoing.contains {
            $0.action == .combine && $0.target.state.front == [1, 2, 2]
                && $0.target.state.back == [2, 2]
        })
        let bundle = try CheckedTurn(machine: SequenceConcatenationMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"front' = front \o back"#))
        #expect(bundle.tla.contains(#"UNCHANGED back"#))
    }

    @Test("sequence concatenation of in-range prefixes")
    func checksFallibleSequenceConcatenation() throws {
        let machines = try FallibleSequenceConcatenationMachine.Machine.initialMachines()
        #expect(machines.count == 4)
        let machine = try #require(machines.first { $0.state.frontLength == 1 && $0.state.backLength == 2 })
        let successor = try #require(machine.successors(for: .combine).first)
        #expect(successor.state.front == [1, 2, 2])
        #expect(successor.state.back == [2, 2])
        #expect(successor.state.frontLength == 1 && successor.state.backLength == 2)
        let bundle = try CheckedTurn(machine: FallibleSequenceConcatenationMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"combine_defined == frontLength <= Len(front) /\ backLength <= Len(back)"#))
        #expect(bundle.cfg.contains(#"INVARIANT combine_defined"#))
    }

    @Test("sequence append after an in-range prefix")
    func checksFallibleSequenceAppend() throws {
        let machines = try FallibleSequenceAppendMachine.Machine.initialMachines()
        #expect(machines.count == 2)
        for machine in machines {
            #expect(machine.state.values == [1])
        }
        let machine = try #require(machines.first { $0.state.length == 1 })
        let successors = try machine.successors(for: .append)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.state.values == [1, 3])
        #expect(successor.state.length == 1)
        let bundle = try CheckedTurn(machine: FallibleSequenceAppendMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"append_defined == length <= Len(values)"#))
        #expect(bundle.cfg.contains(#"INVARIANT append_defined"#))
    }

    @Test("sequence length of an in-range prefix")
    func checksFallibleSequenceLength() throws {
        let machines = try FallibleSequenceLengthMachine.Machine.initialMachines()
        #expect(machines.count == 2)
        for machine in machines {
            #expect(machine.state.values == [1])
            #expect(machine.state.result == 0)
        }
        let machine = try #require(machines.first { $0.state.length == 1 })
        let successors = try machine.successors(for: .measure)
        #expect(successors.count == 1)
        let successor = try #require(successors.first)
        #expect(successor.state.result == 1)
        #expect(successor.state.values == [1] && successor.state.length == 1)
        let bundle = try CheckedTurn(machine: FallibleSequenceLengthMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"measure_defined == length <= Len(values)"#))
        #expect(bundle.cfg.contains(#"INVARIANT measure_defined"#))
    }

    @Test("head of an in-range prefix")
    func checksFallibleSequenceHead() throws {
        let machines = try FallibleSequenceHeadMachine.Machine.initialMachines()
        #expect(machines.count == 3)
        for machine in machines {
            #expect(machine.state.values == [1] && machine.state.result == 0)
        }
        let machine = try #require(machines.first { $0.state.length == 1 })
        let successor = try #require(try machine.successors(for: .readHead).first)
        #expect(successor.state.result == 1)
        #expect(successor.state.values == [1] && successor.state.length == 1)
        let bundle = try CheckedTurn(machine: FallibleSequenceHeadMachine.Machine.self, in: "CollectionCheckingFixtures.swift").bundle
        #expect(bundle.tla.contains(#"firstEntry_defined(entries) == 0 \in 0..Len(entries) - 1"#))
        #expect(bundle.tla.contains(#"readHead_defined == length <= Len(values) /\ firstEntry_defined(SubSeq(values,"#))
        #expect(bundle.cfg.contains(#"INVARIANT readHead_defined"#))
    }

    @Test("finite initial domain retains both states and an unfinished deadlock")
    func checksFiniteInitialStates() throws {
        let graph = try ReachabilityGraph(initialMachines: FiniteInitialStepMachine.Machine.initialMachines(), maximumStates: 10)
        #expect(Set(graph.initialStates.map(\.state.phase)) == [1, 2])
        #expect(Set(graph.transitions.keys.map(\.state.phase)) == [1, 2])
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 1)
        #expect(Set(graph.deadlockedStates.map(\.state.phase)) == [2])
        #expect(graph.safetyViolations.count == 1)
        #expect(graph.safetyViolations.first?.key.state.phase == 2)
        #expect(graph.safetyViolations.first?.value == [.deadlock])
        let outgoing = try #require(graph.transitions.first { $0.key.state.phase == 1 }?.value)
        #expect(outgoing.count == 1)
        #expect(outgoing.contains { $0.action == .prepare && $0.target.state.phase == 2 })
    }

    #if os(macOS) || os(Linux)
    @Test("a prefix longer than its sequence stops the process")
    func outOfRangePrefixStopsTheProcess() async {
        expectTrap(.prefix, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard var machine = try FallibleSequenceAppendMachine.Machine.initialMachines()
                .first(where: { $0.state.length == 2 }) else { return }
            guard machine.state.values.count == 1 else { return }
            try atTrap { try machine.step(.append) }
        })
    }
    #endif
}
