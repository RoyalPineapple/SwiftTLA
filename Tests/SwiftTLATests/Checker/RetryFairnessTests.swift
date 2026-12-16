import SwiftTLA
import Testing
import UpstreamParity

struct RetryFairnessTests {
    private typealias Family = RetryFairnessFamily.Machine
    private typealias Toggle = IntermittentRetryFairness.Machine

    private enum Member: CaseIterable, Hashable {
        case quiet, pulsing, done

        var position: String { self == .done ? "Done" : "attempt" }
        var flipped: Self { self == .quiet ? .pulsing : .quiet }
    }

    private struct FamilyState: Hashable {
        var left: Member
        var right: Member

        init(_ left: Member, _ right: Member) {
            self.left = left
            self.right = right
        }
    }

    private struct Edge<Node: Hashable, Action: Hashable>: Hashable {
        let from: Node
        let action: Action
        let to: Node

        init(_ from: Node, _ action: Action, _ to: Node) {
            self.from = from
            self.action = action
            self.to = to
        }
    }

    @Test("global weak scheduling allows starvation; member weak scheduling does not require completion",
          arguments: [false, true])
    func processFamily(perMember: Bool) throws {
        let run = Family.ValidationScenario.run("retryFamily", checking: [.RightPulses, .AllFinish],
            deadlock: nil, fairness: perMember ? nil : .globalOnly)
        let graph = try run.explore(maximumStates: 10, stateComparison: .exact)
        let start = try #require(try run.initialMachines().first)
        let scopes = try run.fairnessConditions(on: start)
        let left: Family.Action = .attempt(process: 1)
        let right: Family.Action = .attempt(process: 2)
        #expect(scopes.count == (perMember ? 3 : 1))
        #expect(scopes.allSatisfy { !$0.isStrong })
        #expect(scopes.filter { $0.matches(left) && $0.matches(right) }.count == 1)
        #expect(scopes.filter { !$0.matches(left) && $0.matches(right) }.count == (perMember ? 1 : 0))
        #expect(scopes.filter { $0.matches(left) && !$0.matches(right) }.count == (perMember ? 1 : 0))

        let snapshots = try familyGraph(graph, machine: start)
        #expect(graph.initialStates == [start.snapshot])
        #expect(snapshots[.init(.quiet, .quiet)] == start.snapshot)
        let pulse = try #require(graph.temporalResults[.RightPulses])
        #expect(pulse.status == (perMember ? .satisfied : .violated))
        if !perMember {
            let starvation = try #require(pulse.witness)
            let cycle = try replay(starvation, from: start) { try $0.successor(for: $1, matching: $2) }
            #expect(starvation.prefix.allSatisfy { !$0.state.pulsing.contains(2) })
            #expect(cycle.allSatisfy { !$0.state.pulsing.contains(2) })
            #expect(starvation.cycleActions.contains(left))
            #expect(starvation.cycleActions.allSatisfy { $0 != right })
            #expect(try unmetScopes(scopes, loop: cycle, actions: starvation.cycleActions).isEmpty)
            let fullScopes = try start.fairnessConditions()
            let starved = try #require(fullScopes.first { !$0.matches(left) && $0.matches(right) })
            #expect(try unmetScopes(fullScopes, loop: cycle, actions: starvation.cycleActions) == [starved.name])
        }

        let allFinish = try #require(graph.temporalResults[.AllFinish])
        #expect(allFinish.status == .violated)
        let incomplete = try #require(allFinish.witness)
        let reportedCycle = try replay(incomplete, from: start) { try $0.successor(for: $1, matching: $2) }
        #expect(reportedCycle.allSatisfy { $0.state.finished.count < 2 })
        #expect(try unmetScopes(scopes, loop: reportedCycle, actions: incomplete.cycleActions).isEmpty)
        let reportedActions = incomplete.prefixActions + incomplete.cycleActions
        let firstSend = try #require(reportedActions.firstIndex { $0 != nil }) + 1
        do {
            _ = try graph.replayFairCycle(for: .AllFinish, from: start)
            Issue.record("Public send cannot choose the checked pending successor of an ambiguous attempt")
        } catch CounterexampleReplayError.ambiguousAction(let step) {
            #expect(step == firstSend)
        }

        // Choose a hand-derived counterexample with both members scheduled and always pending.
        let alternatingKeys: [FamilyState] = [
            .init(.quiet, .quiet), .init(.pulsing, .quiet), .init(.pulsing, .pulsing),
            .init(.quiet, .pulsing), .init(.quiet, .quiet)
        ]
        let alternatingSnapshots = try alternatingKeys.map { try #require(snapshots[$0]) }
        let alternating = FairLassoWitness<Family.Snapshot, Family.Action?>(
            prefix: [start.snapshot], cycle: alternatingSnapshots,
            prefixActions: [], cycleActions: [left, right, left, right])
        let cycle = try replay(alternating, from: start) { try $0.successor(for: $1, matching: $2) }
        #expect(cycle.allSatisfy { $0.state.finished.isEmpty })
        #expect(try unmetScopes(start.fairnessConditions(), loop: cycle, actions: alternating.cycleActions).isEmpty)
    }

    private func familyGraph(
        _ graph: ReachabilityGraph<Family>, machine: Family
    ) throws -> [FamilyState: Family.Snapshot] {
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        func key(_ snapshot: Family.Snapshot) throws -> FamilyState {
            func member(_ id: Int) -> Member {
                if snapshot.state.finished.contains(id) { return .done }
                return snapshot.state.pulsing.contains(id) ? .pulsing : .quiet
            }
            let key = FamilyState(member(1), member(2))
            let projection = try machine.formalProjection(of: snapshot)
            #expect(projection.value(for: pc) == .function([
                .int(1): .string(key.left.position), .int(2): .string(key.right.position)
            ]))
            #expect(snapshot.state.pulsing.isSuperset(of: snapshot.state.finished))
            return key
        }

        var snapshots: [FamilyState: Family.Snapshot] = [:]
        for snapshot in graph.states {
            let state = try key(snapshot)
            try #require(snapshots.updateValue(snapshot, forKey: state) == nil)
        }
        let done = FamilyState(.done, .done)
        var expected: Set<Edge<FamilyState, Family.Action>> = [.init(done, .Terminating, done)]
        for left in Member.allCases {
            for right in Member.allCases {
                let source = FamilyState(left, right)
                if left != .done {
                    expected.insert(.init(source, .attempt(process: 1), .init(left.flipped, right)))
                    expected.insert(.init(source, .attempt(process: 1), .init(.done, right)))
                }
                if right != .done {
                    expected.insert(.init(source, .attempt(process: 2), .init(left, right.flipped)))
                    expected.insert(.init(source, .attempt(process: 2), .init(left, .done)))
                }
            }
        }
        let observed = try graph.transitions.flatMap { source, transitions in
            try transitions.map { try Edge(key(source), $0.action, key($0.target)) }
        }
        #expect(snapshots.count == 9)
        #expect(observed.count == 25)
        #expect(Set(observed) == expected)
        return snapshots
    }

    private enum ToggleState: Hashable { case quiet, eligible, completed, done }

    @Test("strong completion fairness rejects the same replayable retry cycle that weak fairness permits")
    func intermittentCompletion() throws {
        var weakWitness: FairLassoWitness<Toggle.Snapshot, Toggle.Action?>?
        var weakGraph: ReachabilityGraph<Toggle>?
        for strong in [0, 1] {
            let configuration = try IntermittentRetryFairness.Configuration(strong: strong)
            let run = Toggle.ValidationScenario.run("intermittentRetry", configuration: configuration,
                checking: [.Finishes], deadlock: nil)
            let graph = try run.explore(maximumStates: 5, stateComparison: .exact)
            let start = try #require(try run.initialMachines().first)
            let scopes = try run.fairnessConditions(on: start)
            try toggleGraph(graph, machine: start, finish: strong == 0 ? .finishWeak : .finishStrong)
            let result = try #require(graph.temporalResults[.Finishes])
            #expect(result.status == (strong == 0 ? .violated : .satisfied))
            if strong == 0 {
                weakWitness = result.witness
                weakGraph = graph
                let replay = try #require(try graph.replayFairCycle(for: .Finishes, from: start))
                #expect(replay.witness == weakWitness)
                #expect(replay.machine.snapshot == weakWitness?.cycle.first)
                #expect(replay.fairness.map(\.name) == scopes.map(\.name))
                #expect(replay.fairness.map(\.isStrong) == scopes.map(\.isStrong))
            } else {
                #expect(result.witness == nil)
                #expect(try graph.replayFairCycle(for: .Finishes, from: start) == nil)
                let checkedUnderWeakFairness = try #require(weakGraph)
                do {
                    _ = try checkedUnderWeakFairness.replayFairCycle(for: .Finishes, from: start)
                    Issue.record("Issued replay evidence using a configuration outside the original fairness check")
                } catch CounterexampleReplayError.configurationMismatch(step: 0) {}
            }

            let witness = try #require(weakWitness)
            let cycle = try replay(witness, from: start) { machine, action, _ in
                var next = machine
                try next.send(action)
                return next
            }
            #expect(Set(cycle.map(\.state.eligible)) == [false, true])
            #expect(cycle.allSatisfy { !$0.state.completed })
            #expect(witness.cycleActions.allSatisfy { $0 == .retry })
            let finish: Toggle.Action = strong == 0 ? .finishWeak : .finishStrong
            let active = try #require(scopes.first { $0.matches(finish) })
            #expect(active.isStrong == (strong == 1))
            for machine in cycle {
                #expect(try machine.isEnabled(finish) == machine.state.eligible)
            }
            #expect(try unmetScopes(scopes, loop: cycle, actions: witness.cycleActions)
                == (strong == 0 ? [] : [active.name]))

            var finishing = start
            try finishing.send(.retry)
            try finishing.send(finish)
            try finishing.send(.retry)
            let terminal = try #require(try finishing.successor(for: .Terminating, matching: finishing.snapshot))
            #expect(terminal.snapshot == finishing.snapshot)
        }
    }

    private func toggleGraph(_ graph: ReachabilityGraph<Toggle>, machine: Toggle, finish: Toggle.Action) throws {
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        func key(_ snapshot: Toggle.Snapshot) throws -> ToggleState {
            let position = try machine.formalProjection(of: snapshot).value(for: pc)
            if position == .string("Done") {
                #expect(snapshot.state.eligible && snapshot.state.completed)
                return .done
            }
            #expect(position == .string("retry"))
            if snapshot.state.completed {
                #expect(snapshot.state.eligible)
                return .completed
            }
            return snapshot.state.eligible ? .eligible : .quiet
        }

        let expected: Set<Edge<ToggleState, Toggle.Action>> = [
            .init(.quiet, .retry, .eligible), .init(.eligible, .retry, .quiet),
            .init(.eligible, finish, .completed), .init(.completed, .retry, .done),
            .init(.done, .Terminating, .done)
        ]
        let observed = try graph.transitions.flatMap { source, transitions in
            try transitions.map { try Edge(key(source), $0.action, key($0.target)) }
        }
        #expect(graph.states.count == 4)
        #expect(observed.count == 5)
        #expect(Set(observed) == expected)
        #expect(try graph.initialStates.map(key) == [.quiet])
    }

    @Test("pinned TLC checks the selected property and fairness configuration independently",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLC() throws {
        let family = try compiledFixture(RetryFairnessFamily.self, in: "RetryFairnessFixtures.swift")
        let properties: [Family.Property] = [.RightPulses, .AllFinish]
        for perMember in [false, true] {
            for property in properties {
                let run = Family.ValidationScenario.run("retryFamily", checking: [property],
                    deadlock: nil, fairness: perMember ? nil : .globalOnly)
                let bundle = try family.render(validation: run).tlaBundle
                let result = try pinnedTLCRun(bundle: bundle, id: "retry-family-\(perMember)-\(property)")
                #expect(result.outcome == (perMember && property == .RightPulses ? .completed : .livenessViolation),
                    "\(result.output)")
                print("Semantic probe · retry-family-\(perMember)-\(property) · TLC=\(result.outcome)")
            }
        }

        let toggle = try compiledFixture(IntermittentRetryFairness.self, in: "RetryFairnessFixtures.swift")
        for strong in [0, 1] {
            let configuration = try IntermittentRetryFairness.Configuration(strong: strong)
            let run = Toggle.ValidationScenario.run("intermittentRetry", configuration: configuration,
                checking: [.Finishes], deadlock: nil)
            let result = try pinnedTLCRun(bundle: toggle.render(validation: run).tlaBundle, id: "retry-toggle-\(strong)")
            #expect(result.outcome == (strong == 0 ? .livenessViolation : .completed), "\(result.output)")
            print("Semantic probe · retry-toggle-\(strong) · TLC=\(result.outcome)")
        }
    }

    // Return the concrete loop including its repeated endpoint, after checking every edge.
    private func replay<Machine: StateMachine>(
        _ witness: FairLassoWitness<Machine.Snapshot, Machine.Action?>, from initial: Machine,
        using step: (Machine, Machine.Action, Machine.Snapshot) throws -> Machine?
    ) throws -> [Machine] {
        try #require(witness.prefix.first == initial.snapshot)
        try #require(witness.prefixActions.count + 1 == witness.prefix.count)
        try #require(witness.prefix.last == witness.cycle.first)
        try #require(!witness.cycleActions.isEmpty)
        try #require(witness.cycleActions.count + 1 == witness.cycle.count)
        try #require(witness.cycle.first == witness.cycle.last)
        var current = initial
        func advance(_ action: Machine.Action?, to target: Machine.Snapshot) throws {
            if let action {
                current = try #require(try step(current, action, target))
            }
            try #require(current.snapshot == target)
        }
        for (action, target) in zip(witness.prefixActions, witness.prefix.dropFirst()) {
            try advance(action, to: target)
        }
        var loop = [current]
        for (action, target) in zip(witness.cycleActions, witness.cycle.dropFirst()) {
            try advance(action, to: target)
            loop.append(current)
        }
        return loop
    }

    private func unmetScopes<Machine: StateMachine>(
        _ scopes: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        loop: [Machine], actions: [Machine.Action?]
    ) throws -> [String] {
        try scopes.compactMap { scope in
            func changes(_ before: Machine.Snapshot, _ after: Machine.Snapshot) throws -> Bool {
                try scope.changes?(before, after) ?? (before != after)
            }
            var enabledAt = [Bool]()
            var taken = false
            for (index, action) in actions.enumerated() {
                let before = loop[index]
                let enabled = try before.successors().contains { successor in
                    guard scope.matches(successor.action) else { return false }
                    return try changes(before.snapshot, successor.machine.snapshot)
                }
                enabledAt.append(enabled)
                if let action, scope.matches(action), try changes(before.snapshot, loop[index + 1].snapshot) {
                    taken = true
                }
            }
            let required = scope.isStrong ? enabledAt.contains(true) : enabledAt.allSatisfy { $0 }
            return required && !taken ? scope.name : nil
        }
    }
}
