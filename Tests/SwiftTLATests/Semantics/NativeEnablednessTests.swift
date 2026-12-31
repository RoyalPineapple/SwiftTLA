import SwiftTLACheckedModel
import SwiftTLAExport
import ModelRunSupport
import Testing
import UpstreamParity
@testable import SwiftTLA

struct NativeEnablednessTests {
    private func guardedTurn() throws -> CheckedTurn {
        try CheckedTurn(machine: GuardedEnabledness.self, in: "EnablednessFixtures.swift")
    }

    @Test("bound independent steps share enabledness and fairness across configuration, checking, and export")
    func boundSteps() throws {
        let scenario = try #require(BoundStepEnabledness.scenarios().first)
        let graph = try scenario.explore(maximumStates: 10)
        #expect(graph.transitions.count == 4)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.temporalResults[.Finished]?.status == .satisfied)
        let rendered = try checkedScenario(scenario, in: "EnablednessFixtures.swift").tlaBundle.tla
        #expect(rendered.contains("ENABLED"))
        #expect(rendered.contains("WF_count(\\E amount \\in choices : advance(amount))"))
        #expect(rendered.contains("SF_count(finish)"))
        let configuration = BoundStepEnabledness.Configuration(choices: [])
        let empty = try BoundStepEnabledness(configuredWith: configuration)
        #expect(try empty.enabledActions().isEmpty)
        #expect(try empty.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Native action guards evaluate enabledness only when demanded")
    func actionGuards() throws {
        let machine = try GuardedEnabledness(configuredWith: .init())
        #expect(try machine.successors(for: .blocked).isEmpty)
        let next = try machine.successors(for: .guardedStay)
        #expect(next.count == 1)
        #expect(next.first == machine)
    }

    @Test("State predicates preserve short-circuit enabledness")
    func statePredicates() throws {
        let machine = try GuardedEnabledness(configuredWith: .init())
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.violatedInvariants(checking: [.guardedInvariant], atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties(checking: [.guardedReachable]) == [.guardedReachable])
        let rendered = try guardedTurn()
        #expect(try rendered.definition("blocked").contains("IF count > 0 THEN ENABLED divide ELSE FALSE"))
        #expect(try rendered.definition("guardedStay").contains("IF count = 0 THEN TRUE ELSE ENABLED divide"))
    }

    @Test("A state constraint alone queries a renamed input through a renamed state view")
    func constraintOnlyEnabledness() throws {
        typealias Machine = ConstraintOnlyEnabledness
        var machine = try Machine(configuredWith: .init())
        #expect(machine.ticket == 2)
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.successors(for: .inspect(requested: 2)).count == 1)
        #expect(try machine.successors(for: .inspect(requested: 1)).isEmpty)

        try machine.send(.switchTicket)
        #expect(machine.ticket == 1)
        #expect(try machine.successors(for: .inspect(requested: 2)).isEmpty)
        #expect(try machine.successors(for: .inspect(requested: 1)).count == 1)
        #expect(try !machine.satisfiesStateConstraint())

        let turn = try CheckedTurn(machine: Machine.self, in: "EnablednessFixtures.swift")
        let model = turn.checked
        let dependencies = try #require(model.claimDependencies.first)
        #expect(model.claims.count == 1)
        #expect(dependencies.name.tla == "Admitted")
        #expect(dependencies.role == .constraint)
        #expect(dependencies.requirements.needsMachine)

        let action = try #require(model.actions.firstIndex { $0.name.swift == "inspect" })
        let field = try #require(model.fields.firstIndex { $0.name.swift == "ticket" })
        let view = try #require(model.helpers.firstIndex { $0.name.swift == "canInspect" })
        let helper = try #require(model.helpers.firstIndex { $0.name.swift == "mayProceed" })
        let input = SwiftTLACheckedModel.ActionID(action)
        #expect(model.actions[action].name.tla == "InspectTicket")
        #expect(model.helpers[view].isStateView)
        #expect(model.helpers[view].name.tla == "SelectedTicketEnabled")
        #expect(dependencies.inputs.enabled == [input])
        #expect(dependencies.inputs.fields == [SwiftTLACheckedModel.FieldID(field)])
        let origin = try #require(dependencies.origins[.enabled(input)])
        #expect(origin.via == [
            .helper(SwiftTLACheckedModel.HelperID(helper)),
            .helper(SwiftTLACheckedModel.HelperID(view)),
        ])

        let module = try model.exported()
        #expect(module.tla.contains("SelectedTicketEnabled == IF 2 \\in 1..2 THEN ENABLED InspectTicket(2) ELSE FALSE"))
        #expect(module.tla.contains("mayProceed == SelectedTicketEnabled"))
        #expect(module.tla.contains("Admitted == mayProceed"))
        #expect(module.configuration.contains("CONSTRAINT Admitted\n"))
    }

    @Test("An action constraint queries current enabledness and the successor's state")
    func transitionOnlyEnabledness() throws {
        typealias Machine = TransitionOnlyEnabledness
        let initial = try Machine(configuredWith: .init())
        var successor = initial
        try successor.send(.switchTicket)
        #expect(initial.ticket == 2)
        #expect(successor.ticket == 1)
        #expect(Machine.actionConstraintNames == ["Admitted"])

        // The same successor is admitted only from the current state where ticket 2 is enabled.
        #expect(try initial.satisfiesActionConstraint(to: successor))
        #expect(try !successor.satisfiesActionConstraint(to: successor))
        // With ticket 2 enabled in the current state, the successor must still have ticket 1.
        #expect(try !initial.satisfiesActionConstraint(to: initial))

        let turn = try CheckedTurn(machine: Machine.self, in: "EnablednessFixtures.swift")
        let model = turn.checked
        let dependencies = try #require(model.claimDependencies.first)
        #expect(model.claims.count == 1)
        #expect(dependencies.name.tla == "Admitted")
        #expect(dependencies.role == .actionConstraint)
        #expect(dependencies.requirements.needsMachine)

        let action = try #require(model.actions.firstIndex { $0.name.swift == "inspect" })
        let field = try #require(model.fields.firstIndex { $0.name.swift == "ticket" })
        let view = try #require(model.helpers.firstIndex { $0.name.swift == "canInspect" })
        let helper = try #require(model.helpers.firstIndex { $0.name.swift == "mayProceed" })
        let input = SwiftTLACheckedModel.ActionID(action)
        let ticket = SwiftTLACheckedModel.FieldID(field)
        #expect(model.actions[action].name.tla == "InspectTicket")
        #expect(model.helpers[view].isStateView)
        #expect(model.helpers[view].name.tla == "SelectedTicketEnabled")
        #expect(dependencies.inputs.enabled == [input])
        #expect(dependencies.inputs.fields == [ticket])
        #expect(dependencies.inputs.nextFields == [ticket])
        let origin = try #require(dependencies.origins[.enabled(input)])
        #expect(origin.via == [
            .helper(SwiftTLACheckedModel.HelperID(helper)),
            .helper(SwiftTLACheckedModel.HelperID(view)),
        ])

        let module = try model.exported()
        #expect(module.tla.contains("SelectedTicketEnabled == IF 2 \\in 1..2 THEN ENABLED InspectTicket(2) ELSE FALSE"))
        #expect(module.tla.contains("mayProceed == SelectedTicketEnabled"))
        #expect(module.tla.contains("Admitted == mayProceed /\\ ticket' = 1"))
        #expect(module.configuration.contains("ACTION_CONSTRAINT Admitted\n"))
    }

    @Test("The exporter skips a division on the unused side of a guard")
    func shortCircuitsGuard() throws {
        let turn = try guardedTurn()
        let exported = try turn.checked.exported()
        #expect(exported.tla.contains("IF count = 0 THEN TRUE ELSE ENABLED divide"))
        #expect(!exported.tla.contains(#"count = 0 \/ ENABLED divide"#))
    }

    @Test("Short circuiting also guards a query through two computed properties")
    func shortCircuitsHelper() throws {
        let model = try checkedModel(source: """
            @TLAModel
            struct Indirect {
                private(set) var count = 0
                var divides: Bool { isEnabled(.action(.divide)) }
                var available: Bool { divides }
                @Action mutating func divide() { count = 1 / count }
                @Action mutating func stay() throws { try #when(count == 0 || available) }
            }
            """, declaration: "Indirect")
        #expect(try model.exported().tla.contains("IF count = 0 THEN TRUE ELSE available"))
    }

    @Test("Pinned TLC runs only the guarded action without evaluating the skipped divide", .enabled(if: pinnedTLCIsInstalled))
    func configuredShortCircuit() throws {
        let turn = try guardedTurn()
        let exported = try turn.checked.exported()
        // The ordinary export leaves the actual division in the action. Asking about it
        // eagerly at count zero makes TLC fail, even though the guard already succeeded.
        let cfg = "INIT Init\nNEXT guardedStay\nCHECK_DEADLOCK FALSE\n"
        let name = "GuardedEnabledness"
        let result = try pinnedTLCRun(modules: [(name, exported.tla)], root: name, cfg: cfg, id: "guarded-enabledness")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}

extension BoundStepEnabledness {
    static func scenarios() throws -> [CheckRequest<Self>] {
        [.init("choicesValidation", label: "Choices", configuration: .init(choices: [1, 2]),
              checking: Set(Self.Property.allCases))]
    }
}

// `divide` divides by zero from the first state: the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension NativeEnablednessTests {
    @Test("the action that divides by zero stops the process when it is asked for its successors")
    func divisionStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try GuardedEnabledness(configuredWith: .init())
            try atTrap { try machine.successors(for: .divide) }
        })
    }
}
#endif

extension NativeEnablednessTests {
    @Test("Leaf enabledness searches past refusal independently of strict and live choices")
    func isolatedLeafQuery() throws {
        let machine = try EnabledChoiceLeaf(configuredWith: .init())
        var answers: [Int] = []
        func probe(_ picker: ChoicePicker?) throws {
            try forEachSuccessor(of: machine, resuming: .init(picking: picker), { model, choices in
                #expect(try model.isEnabled(.choose))
                #expect(model.ready)
                #expect(!choices.ambiguous)
                #expect(choices.run.withLock { $0.taken.isEmpty })
                // The caller's own next draw still obeys its original policy.
                answers.append(try _oneOf(0...3, choices: choices))
            }, { _, _ in })
        }
        #expect(throws: GeneratedMachineError.ambiguousAction) { try probe(nil) }
        #expect(answers.isEmpty)
        var seed = SeededGenerator(state: 119)
        var controlSeed = seed
        let live = ChoicePicker(using: &seed)
        let control = ChoicePicker(using: &controlSeed)
        try probe(live)
        #expect(answers == [control.shuffled(4)[0]])
        #expect(live.shuffled(16) == control.shuffled(16))
    }

    @Test("An authored getter supplies its actual prefix to the declared or sampled visit", arguments: [false, true])
    func resumesLeafChoice(sampled: Bool) throws {
        let machine = try EnabledChoiceLeaf(configuredWith: .init())
        let source = PendingSource(machine, order: sampled ? .sampled : .declared)
        var values: [Int] = []
        var receipts: [RecordedChoice] = []
        #expect(try machine.violatedInvariants(checking: [.ready], atLevel: 1, reading: source.query).isEmpty)
        let repeated = try _AuthoredCursor.enabled(on: machine, for: .choose, query: source.query) { _, _ in
            Issue.record("The admission getter did not leave its first choice on this source")
        }
        #expect(repeated)
        try source.visit(for: sampled ? .choose : nil) { outcome in
            if case .step(let step) = outcome {
                values.append(step.successor.value)
                receipts.append(try #require(step.recordedBinding().choice))
                #expect(try machine.isEnabled(.choose))
                let query = _AuthoredCursor.Query.authored(choices: step.sender, assertions: nil)
                #expect(try _AuthoredCursor.enabled(on: machine, for: .choose, query: query) { _, _ in
                    Issue.record("A nested query must reuse the pending successful arm")
                })
            }
            return true
        }
        #expect(values == [1, 1, 2])
        #expect(receipts == (1...3).map { RecordedChoice(taken: [$0], sizes: [4], values: [.int($0)]) })
        // An intervening probe cannot spend the selected attempt, even before
        // the producer has started it. The sampled row must keep its prefix.
        let last = try #require(receipts.last)
        let pending = PendingSource(machine, order: .sampled)
        var selected: [Int] = []
        try withRecordedChoice(last) { cursor in
            #expect(try machine.isEnabled(.choose))
            #expect(try machine._bindingEnabled(.choose, query: pending.query))
            try machine.visitOutcomes(for: .choose, resuming: cursor) { event in
                if case .step(let step) = event {
                    selected.append(step.successor.value)
                    #expect(step.recordedBinding().choice == last)
                }
                return true
            }
        }
        #expect(selected == [2])
        var resumed: [RecordedChoice] = []
        try pending.visit(for: .choose) { event in
            if case .step(let step) = event { resumed.append(try #require(step.recordedBinding().choice)) }
            return true
        }
        #expect(resumed == receipts)
        for (index, receipt) in receipts.enumerated() {
            var replay: [Int] = []
            try machine.replayOccurrence(.choose, choice: receipt) { step in
                #expect(step.recordedBinding().choice == receipt)
                let holds = try machine.isEnabled(.choose)
                #expect(holds)
                #expect(step.recordedBinding().choice == receipt)
                replay.append(step.successor.value)
                return true
            }
            #expect(replay == [values[index]])
        }
    }

    @Test("Repeated probes, early stop and a later evaluation fault consume exactly the demanded arms",
          arguments: [false, true])
    func countedLeafPrefix(stop: Bool) throws {
        enum Abort: Error { case stop }
        let machine = try EnabledChoiceLeaf(configuredWith: .init())
        var attempts: [Int] = []
        var delivered: [[Int]] = []
        func produce(_ cursor: _AuthoredCursor?,
                     _ emit: (EnabledChoiceLeaf, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws {
            try _forEachAuthoredSuccessor(of: machine, resuming: cursor, { _, choices, _ in
                let choice = try _oneOf(0...3, choices: choices)
                attempts.append(choice)
                try _when(choice > 0, "first arm refuses")
                if choice == 2 { throw NativeMachineEvaluationError.divisionByZero }
            }, { try emit($0, nil, $1) })
        }
        let pending = PendingSource(machine)
        for _ in 0..<2 {
            let ready = try _AuthoredCursor.enabled(on: machine, for: .choose, query: pending.query, produce)
            #expect(ready)
        }
        #expect(attempts == [0, 1])
        do {
            try _AuthoredCursor.visit(on: machine, for: .choose, selected: false, resuming: pending.cursor, produce) { _, _, choices in
                delivered.append(try #require(choices.recorded()).taken)
                if stop { throw Abort.stop }
            }
            Issue.record("Expected an early stop or the first evaluation fault")
        } catch Abort.stop {
            #expect(stop)
        } catch NativeMachineEvaluationError.divisionByZero {
            #expect(!stop)
        }
        #expect(delivered == [[1]])
        #expect(attempts == (stop ? [0, 1] : [0, 1, 2]))
    }

    @Test("Each attempted choice reports its first failed site before refusal and resumes only on demand",
          arguments: [false, true])
    func processAssertionPrefix(stop: Bool) throws {
        enum Stop: Error { case selected }
        let machine = try EnabledChoiceLeaf(configuredWith: .init())
        func site(_ line: Int) -> AuthoredBranchLocation {
            .init(file: "Controlled.swift", line: line, column: 1, endLine: line, endColumn: 3)
        }
        let a = site(1), b = site(2)
        var attempts: [Int] = []
        var delivered: [[Int]] = []
        func produce(_ cursor: _AuthoredCursor?,
                     _ emit: (EnabledChoiceLeaf, TransitionEffectObservation?, ChoiceScript) throws -> Void) throws {
            try _forEachAuthoredSuccessor(of: machine, sites: [a, b], resuming: cursor, { _, choices, assertions in
                let choice = try _oneOf(0...4, choices: choices)
                attempts.append(choice)
                if choice == 0 {
                    _authoredAssertionFailed("A", file: "Controlled.swift", line: 1, column: 1, assertions: assertions)
                    _authoredAssertionFailed("B", file: "Controlled.swift", line: 2, column: 1, assertions: assertions)
                    throw Refusal(reason: "after A")
                }
                if choice == 2 { _authoredAssertionFailed("B", file: "Controlled.swift", line: 2, column: 1, assertions: assertions) }
                if choice == 3 { throw NativeMachineEvaluationError.divisionByZero }
            }, { try emit($0, nil, $1) })
        }
        let pending = PendingSource(machine)
        func holds(_ site: AuthoredBranchLocation) throws -> Bool {
            try _AuthoredCursor.holds(at: site, on: machine, for: .choose, query: pending.query) { _, cursor, emit in
                try produce(cursor, emit)
            }
        }
        #expect(try !holds(a))
        #expect(attempts == [0])
        #expect(try _AuthoredCursor.enabled(on: machine, for: .choose, query: pending.query, produce))
        #expect(attempts == [0, 1])
        #expect(try !holds(b))
        #expect(try !holds(a))
        #expect(attempts == [0, 1, 2])
        do {
            try _AuthoredCursor.visit(on: machine, for: .choose, selected: false, resuming: pending.cursor, produce) { _, _, choices in
                delivered.append(try #require(choices.recorded()).taken)
                if stop { throw Stop.selected }
            }
            Issue.record("Expected an early stop or the first evaluation fault")
        } catch Stop.selected {
            #expect(stop)
        } catch NativeMachineEvaluationError.divisionByZero {
            #expect(!stop)
        }
        #expect(delivered == [[1]])
        #expect(attempts == (stop ? [0, 1, 2] : [0, 1, 2, 3]))
    }

    @Test("Short circuiting does not probe a leaf, and an exhausted refusal is reused only at its source")
    func refusedLeaf() throws {
        let guarded = try GuardedEnabledness(configuredWith: .init())
        let source = PendingSource(guarded)
        #expect(try guarded.satisfiesStateConstraint(reading: source.query))
        #expect(try guarded.violatedInvariants(checking: [.guardedInvariant], atLevel: 1, reading: source.query).isEmpty)
        let leaf = try #require(LeafSource.collecting(guarded, in: source.query.binding))
        #expect(leaf.bindings.withLock { $0.isEmpty })
        let machine = try BoundStepEnabledness(configuredWith: .init(choices: [1, 2]))
        let other = try BoundStepEnabledness(configuredWith: .init(choices: []))
        let pending = PendingSource(machine)
        #expect(try machine.violatedInvariants(atLevel: 1, reading: pending.query).isEmpty)
        #expect(LeafSource.collecting(other, in: pending.query.binding) == nil)
        try _AuthoredCursor.visit(on: machine, for: .finish, selected: false, resuming: pending.cursor, { _, _ in
            Issue.record("The exhausted finish binding ran again")
        }, { _, _, _ in Issue.record("An unavailable finish succeeded") })
        var probes = 0
        let enabled = try _AuthoredCursor.enabled(on: machine, for: .finish, query: .observation) { _, _ in
            probes += 1
        }
        #expect(!enabled && probes == 1)
    }
}

extension NativeEnablednessTests {
    @Test("The validity check drains the same leaf row regardless of which observation comes first",
          arguments: [false, true])
    func arrivalValidity(probeFirst: Bool) throws {
        let machine = try EnabledChoiceLeaf(configuredWith: .init())
        let pending = PendingSource(machine)
        if probeFirst {
            #expect(try machine.violatedInvariants(checking: [.ready], atLevel: 1, reading: pending.query).isEmpty)
        }
        try pending.inspectArrival()
        let available = try _AuthoredCursor.enabled(on: machine, for: .choose, query: pending.query) { _, _ in
            Issue.record("The exhausted arrival must supply the answer")
        }
        #expect(available)
        let valid = try _AuthoredCursor.holds(at: nil, on: machine, for: .choose, query: pending.query) { _, _, _ in
            Issue.record("Inspecting the arrival left an unvisited choice")
        }
        #expect(valid)
    }

    @Test("A stuttering fair witness cannot borrow the excluded choice of a later finite sibling")
    func stutterHasNoExcludedChoice() throws {
        let request = CheckRequest<EnabledChoiceLeaf>("outsideChoice", checking: [.fairFirst, .finiteFirst], deadlock: nil)
        let graph = try request.explore(maximumStates: 3)
        #expect(graph.states.map(\.value) == [0])
        let fair = try #require(graph.temporalResults[.fairFirst])
        #expect(fair.reason == .violatingFairLasso)
        #expect(fair.witness != nil)
        #expect(graph.temporalReceipts[.fairFirst]?.isEmpty != false)
        let finite = try #require(graph.temporalResults[.finiteFirst]?.safetyPrefix)
        #expect(finite.isOutsideRetainedGraph)
        #expect(finite.states.map(\.value) == [0, 1])
        #expect(graph.temporalReceipts[.finiteFirst]?[1]?.choice?.taken == [1])
    }

    @Test("An enabled action can have every destination excluded from the retained row")
    func excludedLeafActions() throws {
        let request = CheckRequest<EnabledChoiceLeaf>("excluded", checking: [.ready, .available], deadlock: nil)
        let graph = try request.explore(maximumStates: 3)
        #expect(graph.states.map(\.value) == [0])
        #expect(graph.transitions.values.allSatisfy { $0.isEmpty })
        #expect(graph.temporalResults[.available]?.status == .satisfied)
    }

    @Test("Both endpoints lend collected answers without invoking the operation", arguments: [false, true])
    func delayedEnabledness(sealed: Bool) throws {
        typealias Machine = BoundStepEnabledness
        let machine = try Machine(configuredWith: .init(choices: [1, 2]))
        var next = machine
        try next.send(.advance(amount: 2))
        let predicate = _TemporalPredicate<Machine> { before, after, query in
            func available(_ action: Machine.Action, on state: Machine) throws -> Bool {
                try _AuthoredCursor.enabled(on: state, for: action, query: query) { _, _ in
                    Issue.record("A collected transition ran again")
                }
            }
            return try available(.advance(amount: 1), on: before) && available(.advance(amount: 2), on: before)
                && !available(.finish, on: before) && available(.finish, on: after) && !available(.advance(amount: 1), on: after)
        }
        let target = next
        if sealed {
            var rows = ClaimRows<Machine>(topology: .init(count: 2, offsets: [0, 1, 2], targets: [2, 2], initial: [1]),
                snapshots: [machine.snapshot, target.snapshot], actions: [.advance(amount: 2), .finish],
                redirects: [], fairness: [], firstFairVisit: nil, visits: [:])
            rows.bindCompletedRows(omitting: [0: [.advance(amount: 1)]])
            let projected = predicate.project(collecting: rows.observation) { _, _ in (machine, target) }
            #expect(try projected(0, 1, reading: .observation))
        } else {
            let from = PendingSource(machine)
            let to = PendingSource(target)
            try from.visit { _ in true }
            try to.visit { _ in true }
            let query = to.query(from: from)
            let holds = try predicate(machine, target, reading: query)
            #expect(holds)
            #expect(LeafSource.collecting(machine, in: to.query.binding) == nil)
            #expect(LeafSource.collecting(target, in: from.query.binding) == nil)
        }
    }
}
