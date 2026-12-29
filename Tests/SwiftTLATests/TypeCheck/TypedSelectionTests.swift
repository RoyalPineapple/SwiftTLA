import Foundation
import SwiftTLACheckedModel
import ModelRunSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSelectionTests {
    private typealias CheckedExpr = SwiftTLACheckedModel.Expr

    private func selection<Machine: StateMachine>(_ machine: Machine.Type, step: String = "select") throws -> CheckedTurn {
        let turn = try CheckedTurn(machine: machine, in: "TypedSelectionFixtures.swift")
        let safe = try turn.safety(step)
        let failure = try turn.failure(step)
        #expect(turn.bundle.cfg.contains("INVARIANT \(step)_defined"))
        #expect(turn.bundle.tla.contains("\(step) == IF \(safe) THEN "))
        #expect(turn.bundle.tla.contains("\(failure) == "))
        #expect(turn.bundle.tla.contains(#"<<"noSatisfyingChoice", <<>>>>"#))
        #expect(!turn.bundle.tla.contains("Cardinality("))
        return turn
    }

    private func checkedChoice(_ turn: CheckedTurn, step: String = "select", destination: String) throws
        -> (field: FieldID, type: ModelType, member: LocalID, domain: CheckedExpr, predicate: CheckedExpr) {
        let model = turn.checked
        let action = try #require(model.actions.first { $0.name.swift == step })
        let process = try #require(model.processes.first)
        if case .when(let control, _) = action.body.first, case .apply(.equal, _) = control.kind {
            #expect(control.readFields == [process.position.index])
        } else {
            Issue.record("Expected the checked process entry guard")
        }
        let field = FieldID(try #require(model.fields.firstIndex { $0.name.swift == destination }))
        let choices = action.body.compactMap { statement -> (CheckedExpr, LocalID, CheckedExpr, CheckedExpr)? in
            guard case .assign(let target, let value, _) = statement, target == field,
                  case .quantified(.choose, let member, let domain, let predicate) = value.kind else { return nil }
            return (value, member, domain, predicate)
        }
        try #require(choices.count == 1, "Expected one checked choice assigned to \(destination)")
        let (choice, member, domain, predicate) = try #require(choices.first)
        #expect(choice.type == model.fields[field.index].type)
        #expect(choice.children.count == 2)
        #expect(domain.type == .set(choice.type))
        #expect(predicate.type == .bool)
        return (field, choice.type, member, domain, predicate)
    }

    private func literalMembers(_ domain: CheckedExpr) -> Set<CheckedExpr.Kind>? {
        guard case .setLiteral(let members) = domain.kind else { return nil }
        return Set(members.map(\.kind))
    }

    /// Comparison also names the start probes. These consume fresh names
    /// before the action. Keep one distinct binder for each role in a pick.
    private func definition(_ turn: CheckedTurn, named name: String = "select") throws -> String {
        let line = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(name) == ") })
        var normalized = String(line)
        for role in ["candidates", "first", "other", "index", "earlier"] {
            let suffix = try Regex(#"\b"# + role + #"[0-9]+\b"#)
            let names = Set(line.matches(of: suffix).map { String(line[$0.range]) })
            try #require(names.count <= 1, "The same role has different binders: \(names)")
            if let bound = names.first { normalized = normalized.replacingOccurrences(of: bound, with: role) }
        }
        return normalized
    }

    private func checkStringOrder(_ turn: CheckedTurn, domain: String) throws {
        let action = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("select == ") })
        #expect(action.contains(#"\in \#(domain) : TRUE}"#))
        #expect(action.contains(#"\A other"#))
        #expect(action.contains("SwiftUTF8(first"))
        #expect(action.contains("SwiftUTF8(other"))
        #expect(action.contains("] < right"))
        #expect(action.contains(#"\subseteq DOMAIN right"#))
    }

    @Test("Selection reads the current generated state")
    func selectionUsesCurrentState() throws {
        var machine = try IncreasingSelection.Machine.makeMachine()
        for _ in 0..<3 {
            guard machine.state.cursor < 3 else { break }
            let previous = machine.state.cursor
            #expect(try machine.enabledActions() == [.advance])
            try machine.step(.advance)
            #expect(machine.state.cursor == previous + 1)
        }
        #expect(machine.state.cursor == 3)
    }

    @Test("Integer selection retains its compiled choice and exact formal output")
    func renderedSelectionUsesLeastMember() throws {
        let turn = try selection(IncreasingSelection.Machine.self, step: "advance")
        let choice = try checkedChoice(turn, step: "advance", destination: "cursor")
        #expect(choice.type == .int)
        #expect(literalMembers(choice.domain) == [.int(1), .int(2), .int(3)])
        if case .apply(.intGreater, let operands) = choice.predicate.kind {
            #expect(operands.map(\.kind) == [.local(choice.member), .field(choice.field)])
        } else {
            Issue.record("Expected the choice predicate to compare each member with the current cursor")
        }
        let safe = try turn.safety("advance")
        #expect(turn.bundle.tla.contains(#"SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y"#))
        #expect(turn.bundle.tla.contains(#"\#(safe) == position2 = "advance" => {each \in {1, 2, 3} : each > position} /= {}"#))
        #expect(turn.bundle.tla.contains(#"advance == IF \#(safe) THEN position2 = "advance" /\ position' = SwiftMin({each \in {1, 2, 3} : each > position}) /\ position2' = "advance" ELSE FALSE"#))
    }

    @Test("Boolean selection prefers false in both generated outputs")
    func booleanSelectionUsesLeastMember() throws {
        let turn = try selection(BooleanSelection.Machine.self)
        let choice = try checkedChoice(turn, destination: "flag")
        #expect(choice.type == .bool)
        #expect(literalMembers(choice.domain) == [.bool(false), .bool(true)])
        #expect(choice.predicate.kind == .bool(true))

        var machine = try BooleanSelection.Machine.makeMachine()
        #expect(machine.state.flag)
        #expect(try machine.enabledActions() == [.select])
        try machine.step(.select)
        #expect(!machine.state.flag)
        #expect(try machine.enabledActions() == [.Terminating])
        let completed = machine.snapshot
        try machine.step(.Terminating)
        #expect(machine.snapshot == completed)

        let safe = try turn.safety("select")
        #expect(turn.bundle.tla.contains(#"\#(safe) == position = "select" => {each \in {TRUE, FALSE} : TRUE} /= {}"#))
        #expect(turn.bundle.tla.contains(#"select == IF \#(safe) THEN position = "select" /\ flag' = (IF FALSE \in {each \in {TRUE, FALSE} : TRUE} THEN FALSE ELSE TRUE) /\ position' = "Done" ELSE FALSE"#))
    }

    @Test("Enum selection uses the same canonical case order in Swift and TLA+")
    func enumSelectionUsesLeastMember() throws {
        let turn = try selection(EnumSelection.Machine.self)
        let choice = try checkedChoice(turn, destination: "selected")
        if case .enumeration(let family) = choice.type {
            #expect(family.name == "Mode")
            #expect(family.cases.map(\.name) == ["zed", "alpha"])
            #expect(family.cases.map(\.text) == ["zed", "alpha"])
            #expect(literalMembers(choice.domain) == [.enumCase(0, []), .enumCase(1, [])])
        } else {
            Issue.record("The checked enum selection lost its finite nominal type: \(choice.type)")
        }

        var machine = try EnumSelection.Machine.makeMachine()
        #expect(machine.state.selected == .zed)
        try machine.step(.select)
        #expect(machine.state.selected == .alpha)

        #expect(try definition(turn).contains(#"selected' = (LET candidates == {each \in {"zed", "alpha"} : TRUE} IN IF "alpha" \in candidates THEN "alpha" ELSE "zed")"#))
    }

    @Test("Closed String selection uses the same least value in Swift and TLA+")
    func stringSelectionUsesLeastMember() throws {
        let turn = try selection(StringSelection.Machine.self)
        let choice = try checkedChoice(turn, destination: "selected")
        #expect(choice.type == .string)
        #expect(literalMembers(choice.domain) == [.string("alpha"), .string("zed")])

        var machine = try StringSelection.Machine.makeMachine()
        #expect(machine.state.selected == "zed")
        try machine.step(.select)
        #expect(machine.state.selected == "alpha")

        try checkStringOrder(turn, domain: #"{"zed", "alpha"}"#)
    }

    @Test("Canonical Unicode selection has the same least value in Swift and TLA+")
    func canonicalUnicodeSelectionUsesLeastMember() throws {
        let turn = try selection(CanonicalUnicodeStringSelection.Machine.self)
        let choice = try checkedChoice(turn, destination: "selected")
        #expect(choice.type == .string)
        #expect(literalMembers(choice.domain) == [.string("z"), .string("é")])

        var machine = try CanonicalUnicodeStringSelection.Machine.makeMachine()
        try machine.step(.select)
        #expect(machine.state.selected == "z")

        try checkStringOrder(turn, domain: #"{"__SwiftTLA_UTF8_V1__C3A9", "z"}"#)
    }

    @Test("String selection from a state set selects its least UTF-8 member")
    func stateDependentStringSelectionUsesLeastMember() throws {
        var machine = try StateDependentUnicodeStringSelection.Machine.makeMachine()
        try machine.step(.select)
        #expect(machine.state.selected == "z")

        let turn = try selection(StateDependentUnicodeStringSelection.Machine.self)
        try checkStringOrder(turn, domain: "candidates")
        let module = turn.bundle.root
        Attachment.record(Array(module.tla.utf8), named: "\(module.name).tla")
        Attachment.record(Array(try #require(module.cfg).utf8), named: "\(module.name).cfg")
    }

    @Test("Closed sequence selection retains the lexicographically first complete value")
    func sequenceSelectionUsesLeastMember() throws {
        let turn = try selection(SequenceSelection.Machine.self)
        let choice = try checkedChoice(turn, destination: "selected")
        #expect(choice.type == .array(.int))
        if case .setLiteral(let members) = choice.domain.kind {
            let sequences = members.compactMap { member -> [CheckedExpr.Kind]? in
                guard case .arrayLiteral(let items) = member.kind else { return nil }
                return items.map(\.kind)
            }
            #expect(sequences.count == members.count)
            #expect(Set(sequences) == [[.int(2)], [.int(1), .int(0)], [.int(1)]])
        } else {
            Issue.record("Expected a closed set of checked sequences")
        }

        var machine = try SequenceSelection.Machine.makeMachine()
        #expect(machine.state.selected == [2])
        try machine.step(.select)
        #expect(machine.state.selected == [1])

        let safe = try turn.safety("select")
        #expect(try definition(turn).contains(#"select == IF \#(safe) THEN position = "select" /\ selected' = (LET candidates == {each \in {<<2>>, <<1, 0>>, <<1>>} : TRUE} IN CHOOSE first \in candidates : \A other \in candidates : (\E index \in DOMAIN first \intersect DOMAIN other : first[index] < other[index] /\ (\A earlier \in 1..index - 1 : first[earlier] = other[earlier])) \/ (DOMAIN first \subseteq DOMAIN other /\ (\A index \in DOMAIN first \intersect DOMAIN other : first[index] = other[index]))) /\ position' = "Done" ELSE FALSE"#))
    }

    @Test("An empty matching domain fails when the choice is evaluated")
    func missingSelectionFailsDuringEvaluation() throws {
        let choice = StateExpr.choose(.setLiteral([.int(1)]), "member", .bool(false))
        #expect(throws: EvalError.noSatisfyingChoice) { try evaluateClosed(choice) }
    }

    @Test("A missing String selection is an evaluation failure in TLA+")
    func missingStringSelectionHasMatchingFailure() throws {
        let turn = try selection(MissingStringSelection.Machine.self)
        #expect(turn.bundle.tla.contains(#"{each \in {"alpha"} : FALSE} /= {}"#))
    }

    @Test("A nested empty selection emits a TLA failure check")
    func nestedMissingSelectionHasNoTransition() throws {
        let turn = try selection(NestedMissingSelection.Machine.self, step: "advance")
        #expect(turn.bundle.tla.contains(#"{each \in {1} : FALSE} /= {}"#))
        #expect(turn.bundle.tla.contains(#"position' = SwiftMin({each \in {1} : FALSE}) + 1"#))
    }

    @Test("An empty choice inside a sequence fails the TLA check")
    func aggregateMissingSelectionHasMatchingFailure() throws {
        let turn = try selection(AggregateMissingSelection.Machine.self)
        #expect(turn.bundle.tla.contains(#"selected' = <<SwiftMin({each \in {1} : FALSE}), 0>>"#))
        #expect(turn.bundle.tla.contains(#"{each \in {1} : FALSE} /= {}"#))
    }

    @Test("A successful nested selection emits a check for subsequent addition overflow")
    func nestedSelectionOverflowHasNoTransition() throws {
        let turn = try selection(NestedOverflowSelection.Machine.self, step: "advance")
        let failure = try turn.failure("advance")
        let branch = try definition(turn, named: failure)
        #expect(branch.hasPrefix("\(failure) == IF "))
        #expect(branch.contains(#"TRUE} /= {} THEN <<"integerOverflow.addition", <<LET candidates =="#))
        #expect(branch.contains("32767, 65535, 65535, 65535"))
        #expect(branch.contains(#"0, 0, 0, 1>>>>>> ELSE <<"noSatisfyingChoice", <<>>>>"#))
        #expect(turn.bundle.tla.contains("__SwiftIntCanAdd("))
    }

    @Test("The branch that skips an empty choice takes its step")
    func conditionalSelectionFailureIsBranchScoped() throws {
        let machines = try ConditionalSelectionFailure.Machine.initialMachines()
        #expect(machines.count == 2)
        // The start with `attempt` set reaches the empty choice: `conditionalSelectionFailureStops` covers it.
        for var machine in machines where !machine.state.attempt {
            try machine.step(.select)
            #expect(machine.state.selected == 2)
        }

        let turn = try selection(ConditionalSelectionFailure.Machine.self)
        #expect(turn.bundle.tla.contains(#"attempt => {each \in {1} : FALSE} /= {}"#))
        #expect(turn.bundle.tla.contains("ELSE selected' = 2"))
    }

    @Test("An empty choice in an If condition is an evaluation failure in TLA+")
    func conditionalChoiceConditionFailureHasNoTransition() throws {
        #expect(try ConditionalChoiceConditionFailure.Machine.makeMachine().state.selected == 0)

        let turn = try selection(ConditionalChoiceConditionFailure.Machine.self)
        #expect(turn.bundle.tla.contains(#"{each \in {TRUE} : FALSE} /= {}"#))
    }

    @Test("Selection from a state-held sequence set uses the same lexicographic order")
    func dynamicSequenceSelectionUsesLexicographicOrder() throws {
        var machine = try DynamicSequenceSelection.Machine.makeMachine()
        try machine.step(.select)
        #expect(machine.state.selected == [1])

        let turn = try selection(DynamicSequenceSelection.Machine.self)
        #expect(try definition(turn).contains(#"first[index] < other[index]"#))
        #expect(try definition(turn).contains(#"DOMAIN first \subseteq DOMAIN other"#))
    }

    @Test("Selection from state-held Boolean sequences uses the native lexicographic order")
    func dynamicBooleanSequenceSelectionUsesLexicographicOrder() throws {
        var machine = try DynamicBooleanSequenceSelection.Machine.makeMachine()
        try machine.step(.select)
        #expect(machine.state.selected == [false])

        let turn = try selection(DynamicBooleanSequenceSelection.Machine.self)
        #expect(try definition(turn).contains(#"first[index] = FALSE /\ other[index] = TRUE"#))
        #expect(try definition(turn).contains(#"DOMAIN first \subseteq DOMAIN other"#))
    }
}

// `#choose(from:) { }` with no passing member, and an addition past `Int.max`, stop the program in the author's Swift.
#if os(macOS) || os(Linux)
extension TypedSelectionTests {
    @Test("A selection with no member above the position stops the process")
    func selectionWithoutMatchStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try IncreasingSelection.Machine.makeMachine()
            for expected in 1...3 {
                try machine.step(.advance)
                guard machine.state.cursor == expected else { return }
            }
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("An empty selection stops the process when the machine takes the step")
    func closedMissingSelectionStopsOnSend() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ClosedMissingSelection.Machine.makeMachine()
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("An empty selection stops the process when a check explores the step")
    func closedMissingSelectionStopsDuringChecking() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try ClosedMissingSelection.Machine.makeMachine()
            try atTrap {
                try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
            }
        })
    }

    @Test("A missing String selection stops the process")
    func missingStringSelectionStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try MissingStringSelection.Machine.makeMachine()
            try atTrap { try machine.step(.select) }
        })
    }

    @Test("A nested empty selection stops the process")
    func nestedMissingSelectionStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try NestedMissingSelection.Machine.makeMachine()
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("An empty choice inside a sequence stops the process")
    func aggregateMissingSelectionStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try AggregateMissingSelection.Machine.makeMachine()
            try atTrap { try machine.step(.select) }
        })
    }

    @Test("An addition past Int.max after a successful selection stops the process")
    func nestedSelectionOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try NestedOverflowSelection.Machine.makeMachine()
            guard machine.state.cursor == 0 else { return }
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("The branch that reaches an empty choice stops the process")
    func conditionalSelectionFailureStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let starts = try ConditionalSelectionFailure.Machine.initialMachines()
            guard var machine = starts.first(where: { $0.state.attempt }) else { return }
            try atTrap { try machine.step(.select) }
        })
    }

    @Test("An empty choice in an If condition stops the process")
    func conditionalChoiceConditionFailureStops() async {
        expectTrap(.choice, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ConditionalChoiceConditionFailure.Machine.makeMachine()
            try atTrap { try machine.step(.select) }
        })
    }
}
#endif
