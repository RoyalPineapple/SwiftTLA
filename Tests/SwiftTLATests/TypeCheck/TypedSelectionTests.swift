import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSelectionTests {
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
        let compilation = try syntaxSpecification(IncreasingSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(compilation.semantics.behavior.actions.first)
        guard case .define(_, let choice, _) = action.body,
              case .choose = choice.operation else {
            Issue.record("The authored selection no longer lowers to the proved choice rule")
            return
        }
        #expect(choice.children.count == 2)
        let turn = try selection(IncreasingSelection.Machine.self, step: "advance")
        let safe = try turn.safety("advance")
        #expect(turn.bundle.tla.contains(#"SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y"#))
        #expect(turn.bundle.tla.contains(#"\#(safe) == position2 = "advance" => {each \in {1, 2, 3} : each > position} /= {}"#))
        #expect(turn.bundle.tla.contains(#"advance == IF \#(safe) THEN position2 = "advance" /\ position' = SwiftMin({each \in {1, 2, 3} : each > position}) /\ position2' = "advance" ELSE FALSE"#))
    }

    @Test("Boolean selection prefers false in both generated outputs")
    func booleanSelectionUsesLeastMember() throws {
        let model = try compiledFixture(BooleanSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(model.program.behavior.actions.first)
        guard case .and(.guard_(let control), let body) = action.body,
              case .equal = control.operation,
              case .define(_, let choice, _) = body,
              case .choose = choice.operation else {
            Issue.record("The authored Boolean selection no longer lowers to the proved choice rule")
            return
        }
        #expect(choice.children.count == 2)
        guard choice.children.count == 2 else { return }
        guard let members = closedLiteralMembers(choice.children[0].computation),
              case .value(.boolean(true)) = choice.children[1].computation.operation else {
            Issue.record("The authored Boolean domain and predicate did not survive lowering")
            return
        }
        #expect(members == Set([.boolean(false), .boolean(true)]))

        var machine = try BooleanSelection.Machine.makeMachine()
        #expect(machine.state.flag)
        #expect(try machine.enabledActions() == [.select])
        try machine.step(.select)
        #expect(!machine.state.flag)
        #expect(try machine.enabledActions() == [.Terminating])
        let completed = machine.snapshot
        try machine.step(.Terminating)
        #expect(machine.snapshot == completed)

        let turn = try selection(BooleanSelection.Machine.self)
        let safe = try turn.safety("select")
        #expect(turn.bundle.tla.contains(#"\#(safe) == position = "select" => {each \in {TRUE, FALSE} : TRUE} /= {}"#))
        #expect(turn.bundle.tla.contains(#"select == IF \#(safe) THEN position = "select" /\ flag' = (IF FALSE \in {each \in {TRUE, FALSE} : TRUE} THEN FALSE ELSE TRUE) /\ position' = "finished" ELSE FALSE"#))
    }

    @Test("Enum selection uses the same canonical case order in Swift and TLA+")
    func enumSelectionUsesLeastMember() throws {
        let model = try compiledFixture(EnumSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(model.program.behavior.actions.first)
        guard case .and(.guard_, let body) = action.body,
              case .define(_, let choice, _) = body,
              case .choose = choice.operation else {
            Issue.record("The authored enum selection no longer lowers to the compiled choice rule")
            return
        }
        switch choice.resultType {
        case .finite(let members):
            #expect(members == [.string("alpha"), .string("zed")])
        case .named: break
        default:
            Issue.record("The enum selection lost its finite type during lowering: \(choice.resultType)")
            return
        }

        var machine = try EnumSelection.Machine.makeMachine()
        #expect(machine.state.selected == .zed)
        try machine.step(.select)
        #expect(machine.state.selected == .alpha)

        let turn = try selection(EnumSelection.Machine.self)
        #expect(try definition(turn).contains(#"selected' = (LET candidates == {each \in {"zed", "alpha"} : TRUE} IN IF "alpha" \in candidates THEN "alpha" ELSE "zed")"#))
    }

    @Test("Closed String selection uses the same least value in Swift and TLA+")
    func stringSelectionUsesLeastMember() throws {
        let model = try compiledFixture(StringSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(model.program.behavior.actions.first)
        guard case .and(.guard_, let body) = action.body,
              case .define(_, let choice, _) = body,
              case .choose = choice.operation,
              let domain = choice.children.first,
              let members = closedLiteralMembers(domain.computation) else {
            Issue.record("The authored String selection no longer lowers to a closed choice")
            return
        }
        #expect(members == Set([.string("alpha"), .string("zed")]))

        var machine = try StringSelection.Machine.makeMachine()
        #expect(machine.state.selected == "zed")
        try machine.step(.select)
        #expect(machine.state.selected == "alpha")

        let turn = try selection(StringSelection.Machine.self)
        try checkStringOrder(turn, domain: #"{"zed", "alpha"}"#)
    }

    @Test("Canonical Unicode selection has the same least value in Swift and TLA+")
    func canonicalUnicodeSelectionUsesLeastMember() throws {
        let model = try compiledFixture(CanonicalUnicodeStringSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(model.program.behavior.actions.first)
        guard case .and(.guard_, let body) = action.body,
              case .define(_, let choice, _) = body,
              case .choose = choice.operation,
              let domain = choice.children.first,
              let members = closedLiteralMembers(domain.computation) else {
            Issue.record("The authored Unicode String selection no longer lowers to a closed choice")
            return
        }
        #expect(members == Set([.string("z"), .string("é")]))

        var machine = try CanonicalUnicodeStringSelection.Machine.makeMachine()
        try machine.step(.select)
        #expect(machine.state.selected == "z")

        let turn = try selection(CanonicalUnicodeStringSelection.Machine.self)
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
        let compilation = try syntaxSpecification(SequenceSelection.self, in: "TypedSelectionFixtures.swift")
        let action = try #require(compilation.semantics.behavior.actions.first)
        guard case .and(.guard_, let body) = action.body,
              case .define(_, let choice, _) = body,
              case .choose = choice.operation else {
            Issue.record("The authored sequence selection no longer lowers to a choice")
            return
        }

        var machine = try SequenceSelection.Machine.makeMachine()
        #expect(machine.state.selected == [2])
        try machine.step(.select)
        #expect(machine.state.selected == [1])

        let turn = try selection(SequenceSelection.Machine.self)
        let safe = try turn.safety("select")
        #expect(try definition(turn).contains(#"select == IF \#(safe) THEN position = "select" /\ selected' = (LET candidates == {each \in {<<2>>, <<1, 0>>, <<1>>} : TRUE} IN CHOOSE first \in candidates : \A other \in candidates : (\E index \in DOMAIN first \intersect DOMAIN other : first[index] < other[index] /\ (\A earlier \in 1..index - 1 : first[earlier] = other[earlier])) \/ (DOMAIN first \subseteq DOMAIN other /\ (\A index \in DOMAIN first \intersect DOMAIN other : first[index] = other[index]))) /\ position' = "finished" ELSE FALSE"#))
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
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension TypedSelectionTests {
    @Test("A selection with no member above the position stops the process")
    func selectionWithoutMatchStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? IncreasingSelection.Machine.makeMachine()
            for _ in 0..<4 { _ = try? machine?.step(.advance) }
        }
    }

    @Test("An empty selection stops the process when the machine takes the step")
    func closedMissingSelectionStopsOnSend() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ClosedMissingSelection.Machine.makeMachine()
            _ = try? machine?.step(.advance)
        }
    }

    @Test("An empty selection stops the process when a check explores the step")
    func closedMissingSelectionStopsDuringChecking() async {
        await #expect(processExitsWith: .failure) {
            guard let machine = try? ClosedMissingSelection.Machine.makeMachine() else { return }
            _ = try? MachineValidator.run(initialMachines: [machine], maximumStates: 2,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        }
    }

    @Test("A missing String selection stops the process")
    func missingStringSelectionStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? MissingStringSelection.Machine.makeMachine()
            _ = try? machine?.step(.select)
        }
    }

    @Test("A nested empty selection stops the process")
    func nestedMissingSelectionStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? NestedMissingSelection.Machine.makeMachine()
            _ = try? machine?.step(.advance)
        }
    }

    @Test("An empty choice inside a sequence stops the process")
    func aggregateMissingSelectionStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? AggregateMissingSelection.Machine.makeMachine()
            _ = try? machine?.step(.select)
        }
    }

    @Test("An addition past Int.max after a successful selection stops the process")
    func nestedSelectionOverflowStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? NestedOverflowSelection.Machine.makeMachine()
            _ = try? machine?.step(.advance)
        }
    }

    @Test("The branch that reaches an empty choice stops the process")
    func conditionalSelectionFailureStops() async {
        await #expect(processExitsWith: .failure) {
            let machines = (try? ConditionalSelectionFailure.Machine.initialMachines()) ?? []
            for var machine in machines where machine.state.attempt {
                _ = try? machine.step(.select)
            }
        }
    }

    @Test("An empty choice in an If condition stops the process")
    func conditionalChoiceConditionFailureStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ConditionalChoiceConditionFailure.Machine.makeMachine()
            _ = try? machine?.step(.select)
        }
    }
}
#endif

/// The members of a closed literal domain in the checked program: either one set constant or a
/// set literal whose elements are all constants. The parser produces both forms.
private func closedLiteralMembers(_ domain: IRExpr) -> Set<CompiledValue>? {
    switch domain.operation {
    case .value(.set(let members)):
        return members
    case .setLiteral:
        var members: Set<CompiledValue> = []
        for element in domain.children {
            guard case .value(let value) = element.operation else { return nil }
            members.insert(value)
        }
        return members
    default:
        return nil
    }
}
