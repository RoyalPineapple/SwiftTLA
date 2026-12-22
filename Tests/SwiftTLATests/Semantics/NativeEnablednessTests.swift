import SwiftTLACheckedModel
import SwiftTLAExport
import Testing
import UpstreamParity
@testable import SwiftTLA

struct NativeEnablednessTests {
    private func guardedTurn() throws -> CheckedTurn {
        try CheckedTurn(machine: GuardedEnabledness.Machine.self, in: "EnablednessFixtures.swift")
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
        let empty = try BoundStepEnabledness.Machine.makeMachine(configuration: configuration)
        #expect(try empty.enabledActions().isEmpty)
        #expect(try empty.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Native action guards evaluate enabledness only when demanded")
    func actionGuards() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.successors(for: .blocked).isEmpty)
        let next = try machine.successors(for: .guardedStay)
        #expect(next.count == 1)
        #expect(next.first?.state == machine.state)
    }

    @Test("State predicates preserve short-circuit enabledness")
    func statePredicates() throws {
        let machine = try GuardedEnabledness.Machine.makeMachine()
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.violatedInvariants(checking: [.guardedInvariant], atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties(checking: [.guardedReachable]) == [.guardedReachable])
        let rendered = try guardedTurn()
        #expect(try rendered.definition("blocked").contains("IF count > 0 THEN ENABLED divide ELSE FALSE"))
        #expect(try rendered.definition("guardedStay").contains("IF count = 0 THEN TRUE ELSE ENABLED divide"))
    }

    @Test("A state constraint alone queries a renamed input through a renamed state view")
    func constraintOnlyEnabledness() throws {
        typealias Machine = ConstraintOnlyEnabledness.Machine
        var machine = try Machine.makeMachine()
        #expect(machine.state.ticket == 2)
        #expect(try machine.satisfiesStateConstraint())
        #expect(try machine.successors(for: .inspect(requested: 2)).count == 1)
        #expect(try machine.successors(for: .inspect(requested: 1)).isEmpty)

        try machine.send(.switchTicket)
        #expect(machine.state.ticket == 1)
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
        typealias Machine = TransitionOnlyEnabledness.Machine
        let initial = try Machine.makeMachine()
        var successor = initial
        try successor.send(.switchTicket)
        #expect(initial.state.ticket == 2)
        #expect(successor.state.ticket == 1)
        #expect(Machine.actionConstraintNames == ["Admitted"])

        var checking = CheckingContext(registers: try initial.initialCheckingRegisters())
        // The same successor is admitted only from the current state where ticket 2 is enabled.
        #expect(try initial.satisfiesActionConstraint(to: successor, checking: &checking))
        #expect(try !successor.satisfiesActionConstraint(to: successor, checking: &checking))
        // With ticket 2 enabled in the current state, the successor must still have ticket 1.
        #expect(try !initial.satisfiesActionConstraint(to: initial, checking: &checking))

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
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("choicesValidation", label: "Choices", configuration: .init(choices: [1, 2]),
              checking: Set(Machine.Property.allCases))]
    }
}

// `divide` divides by zero from the first state: the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension NativeEnablednessTests {
    @Test("the action that divides by zero stops the process when it is asked for its successors")
    func divisionStops() async {
        await #expect(processExitsWith: .failure) {
            let machine = try? GuardedEnabledness.Machine.makeMachine()
            _ = try? machine?.successors(for: .divide)
        }
    }
}
#endif
