import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSelectionTests {
    @Test("Selection reads the current generated state")
    func selectionUsesCurrentState() throws {
        var machine = try IncreasingSelection.Machine.makeMachine()
        for _ in 0..<3 {
            guard machine.state.cursor < 3 else { break }
            let previous = machine.state.cursor
            #expect(try machine.enabledActions() == [.advance])
            try machine.send(.advance)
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
        let module = try compiledFixture(IncreasingSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        // Binder names are normalised: the parser names them after the model's structure.
        let binder = try Regex(#"__binder_(?:TypedSelectionFixtures_[0-9]+_[0-9]+|(?:[0-9]+_)+[esm][0-9]+)"#)
        let renderedAction = try #require(module.replacing(binder, with: "__SELECT_MEMBER__").split(separator: "\n")
            .first { $0.hasPrefix("advance ==") })
        #expect(renderedAction == #"advance == (IF (\E __SELECT_MEMBER__ \in {1, 2, 3} : (__SELECT_MEMBER__ > position)) THEN (LET __atomic_0 == (LET __IncreasingSelection_choiceCandidates0 == {__SELECT_MEMBER__ \in {1, 2, 3} : (__SELECT_MEMBER__ > position)} IN (CHOOSE __SELECT_MEMBER__ \in __IncreasingSelection_choiceCandidates0 : (\A __IncreasingSelection_choiceOther1 \in __IncreasingSelection_choiceCandidates0 : __SELECT_MEMBER__ <= __IncreasingSelection_choiceOther1))) IN (TRUE /\ position' = __atomic_0)) ELSE FALSE)"#)
    }

    @Test("Authored PlusCal guards empty choice before evaluating it")
    func plusCalGuardsSelectionFailure() throws {
        let rendered = try compiledFixture(IncreasingSelection.self, in: "TypedSelectionFixtures.swift").render()
        let direct = rendered.tlaBundle.root.tla
        let plusCal = try rendered.plusCalBundle().root.tla
        let failure = try #require(direct.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLAChoiceFailure0 ==")
        })
        #expect(plusCal.split(separator: "\n").contains(failure))
        let action = try #require(direct.split(separator: "\n").first { $0.hasPrefix("advance ==") })
        let guardStart = try #require(action.range(of: "IF "))
        let guardEnd = try #require(action.range(of: " THEN "))
        let condition = action[guardStart.upperBound..<guardEnd.lowerBound]
        let lines = plusCal.split(separator: "\n")
        let choiceLine = try #require(lines.firstIndex { $0.contains("with (__atomic_0 =") && $0.contains("(CHOOSE ") })
        #expect(choiceLine > 0)
        if choiceLine > 0 {
            #expect(lines[choiceLine - 1].trimmingCharacters(in: .whitespaces) == "when \(condition);")
        }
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
        try machine.send(.select)
        #expect(!machine.state.flag)
        #expect(try machine.enabledActions() == [.Terminating])
        let completed = machine.snapshot
        try machine.send(.Terminating)
        #expect(machine.snapshot == completed)

        let module = try compiledFixture(BooleanSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        // Binder names are normalised: the parser names them after the model's structure.
        let binder = try Regex(#"__binder_(?:TypedSelectionFixtures_[0-9]+_[0-9]+|(?:[0-9]+_)+[esm][0-9]+)"#)
        let renderedAction = try #require(module.replacing(binder, with: "__SELECT_MEMBER__").split(separator: "\n")
            .first { $0.hasPrefix("select ==") })
        #expect(renderedAction == #"select == (((pc = "select")) = TRUE /\ (IF (\E __SELECT_MEMBER__ \in {FALSE, TRUE} : TRUE) THEN (LET __atomic_0 == (LET __BooleanSelection_choiceCandidates0 == {__SELECT_MEMBER__ \in {FALSE, TRUE} : TRUE} IN (CHOOSE __SELECT_MEMBER__ \in __BooleanSelection_choiceCandidates0 : (\A __BooleanSelection_choiceOther1 \in __BooleanSelection_choiceCandidates0 : (__SELECT_MEMBER__ = FALSE \/ __BooleanSelection_choiceOther1 = TRUE)))) IN ((TRUE /\ flag' = __atomic_0) /\ pc' = "Done")) ELSE FALSE))"#)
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
        try machine.send(.select)
        #expect(machine.state.selected == .alpha)

        let module = try compiledFixture(EnumSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        let renderedAction = try #require(module.split(separator: "\n").first { $0.hasPrefix("select ==") })
        #expect(renderedAction.contains("= \"alpha\" -> 0 []"))
        #expect(renderedAction.contains("= \"zed\" -> 1"))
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
        try machine.send(.select)
        #expect(machine.state.selected == "alpha")

        let module = try compiledFixture(StringSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        let renderedAction = try #require(module.split(separator: "\n").first { $0.hasPrefix("select ==") })
        #expect(renderedAction.contains("= \"alpha\" -> 0 []"))
        #expect(renderedAction.contains("= \"zed\" -> 1"))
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
        try machine.send(.select)
        #expect(machine.state.selected == "z")

        let module = try compiledFixture(CanonicalUnicodeStringSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        let renderedAction = try #require(module.split(separator: "\n").first { $0.hasPrefix("select ==") })
        #expect(renderedAction.contains("= \"z\" -> 0 []"))
        #expect(renderedAction.contains("= \"__SwiftTLA_UTF8_V1__C3A9\" -> 1"))
    }

    @Test("String selection from a state set selects its least UTF-8 member")
    func stateDependentStringSelectionUsesLeastMember() throws {
        var machine = try StateDependentUnicodeStringSelection.Machine.makeMachine()
        try machine.send(.select)
        #expect(machine.state.selected == "z")

        let module = try compiledFixture(StateDependentUnicodeStringSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root
        let action = try #require(module.tla.split(separator: "\n").first { $0.hasPrefix("select ==") })
        #expect(action.contains(#"\in candidates :"#))
        #expect(action.contains(#"\A "#) && action.contains("__SwiftTLAStringLE("))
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
        try machine.send(.select)
        #expect(machine.state.selected == [1])

        let module = try compiledFixture(SequenceSelection.self, in: "TypedSelectionFixtures.swift").render().tlaBundle.root.tla
        // Binder names are normalised: the parser names them after the model's structure.
        let binder = try Regex(#"__binder_(?:TypedSelectionFixtures_[0-9]+_[0-9]+|(?:[0-9]+_)+[esm][0-9]+)"#)
        let renderedAction = try #require(module.replacing(binder, with: "__SELECT_MEMBER__").split(separator: "\n")
            .first { $0.hasPrefix("select ==") })
        #expect(renderedAction == #"select == (((pc = "select")) = TRUE /\ (IF (\E __SELECT_MEMBER__ \in {<<1, 0>>, <<1>>, <<2>>} : TRUE) THEN (LET __atomic_0 == (LET __SequenceSelection_choiceCandidates0 == {__SELECT_MEMBER__ \in {<<1, 0>>, <<1>>, <<2>>} : TRUE} IN (CHOOSE __SELECT_MEMBER__ \in __SequenceSelection_choiceCandidates0 : (\A __SequenceSelection_choiceOther1 \in __SequenceSelection_choiceCandidates0 : (CASE __SELECT_MEMBER__ = <<1>> -> 0 [] __SELECT_MEMBER__ = <<1, 0>> -> 1 [] __SELECT_MEMBER__ = <<2>> -> 2) <= (CASE __SequenceSelection_choiceOther1 = <<1>> -> 0 [] __SequenceSelection_choiceOther1 = <<1, 0>> -> 1 [] __SequenceSelection_choiceOther1 = <<2>> -> 2)))) IN ((TRUE /\ selected' = __atomic_0) /\ pc' = "Done")) ELSE FALSE))"#)
    }

    @Test("An empty matching domain fails when the choice is evaluated")
    func missingSelectionFailsDuringEvaluation() throws {
        let choice = StateExpr.choose(.setLiteral([.int(1)]), "member", .bool(false))
        #expect(throws: EvalError.noSatisfyingChoice) { try evaluateClosed(choice) }
    }

    @Test("A missing String selection is an evaluation failure in TLA+")
    func missingStringSelectionHasMatchingFailure() throws {
        let rendered = try compiledFixture(MissingStringSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
    }

    @Test("A nested empty selection emits a TLA failure check")
    func nestedMissingSelectionHasNoTransition() throws {
        let rendered = try compiledFixture(NestedMissingSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        #expect(declarations.contains { $0.hasPrefix("__SwiftTLAChoiceFailure0 ==") })
    }

    @Test("An empty choice inside a sequence fails the TLA check")
    func aggregateMissingSelectionHasMatchingFailure() throws {
        let rendered = try compiledFixture(AggregateMissingSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
        let lines = rendered.tlaBundle.root.tla.split(separator: "\n")
        #expect(lines.contains { $0.hasPrefix("__SwiftTLAChoiceFailure0 ==") })
        #expect(lines.contains { $0.hasPrefix("select == (IF ") })
    }

    @Test("A successful nested selection emits a check for subsequent addition overflow")
    func nestedSelectionOverflowHasNoTransition() throws {
        let rendered = try compiledFixture(NestedOverflowSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        #expect(declarations.contains { $0.hasPrefix("__SwiftTLAChoiceFailure0 ==") })
        #expect(declarations.contains { $0.hasPrefix("__SwiftTLAOverflowFailure0 ==") })
        #expect(declarations.contains { $0.hasPrefix("__SwiftTLAOverflowOperands0 ==") })
    }

    @Test("The branch that skips an empty choice takes its step")
    func conditionalSelectionFailureIsBranchScoped() throws {
        let machines = try ConditionalSelectionFailure.Machine.initialMachines()
        #expect(machines.count == 2)
        // The start with `attempt` set reaches the empty choice: `conditionalSelectionFailureStops` covers it.
        for var machine in machines where !machine.state.attempt {
            try machine.send(.select)
            #expect(machine.state.selected == 2)
        }

        let rendered = try compiledFixture(ConditionalSelectionFailure.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
    }

    @Test("An empty choice in an If condition is an evaluation failure in TLA+")
    func conditionalChoiceConditionFailureHasNoTransition() throws {
        #expect(try ConditionalChoiceConditionFailure.Machine.makeMachine().state.selected == 0)

        let rendered = try compiledFixture(ConditionalChoiceConditionFailure.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
    }

    @Test("Selection from a state-held sequence set uses the same lexicographic order")
    func dynamicSequenceSelectionUsesLexicographicOrder() throws {
        var machine = try DynamicSequenceSelection.Machine.makeMachine()
        try machine.send(.select)
        #expect(machine.state.selected == [1])

        let rendered = try compiledFixture(DynamicSequenceSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
    }

    @Test("Selection from state-held Boolean sequences uses the native lexicographic order")
    func dynamicBooleanSequenceSelectionUsesLexicographicOrder() throws {
        var machine = try DynamicBooleanSequenceSelection.Machine.makeMachine()
        try machine.send(.select)
        #expect(machine.state.selected == [false])

        let rendered = try compiledFixture(DynamicBooleanSequenceSelection.self, in: "TypedSelectionFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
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
            for _ in 0..<4 { _ = try? machine?.send(.advance) }
        }
    }

    @Test("An empty selection stops the process when the machine takes the step")
    func closedMissingSelectionStopsOnSend() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ClosedMissingSelection.Machine.makeMachine()
            _ = try? machine?.send(.advance)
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
            _ = try? machine?.send(.select)
        }
    }

    @Test("A nested empty selection stops the process")
    func nestedMissingSelectionStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? NestedMissingSelection.Machine.makeMachine()
            _ = try? machine?.send(.advance)
        }
    }

    @Test("An empty choice inside a sequence stops the process")
    func aggregateMissingSelectionStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? AggregateMissingSelection.Machine.makeMachine()
            _ = try? machine?.send(.select)
        }
    }

    @Test("An addition past Int.max after a successful selection stops the process")
    func nestedSelectionOverflowStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? NestedOverflowSelection.Machine.makeMachine()
            _ = try? machine?.send(.advance)
        }
    }

    @Test("The branch that reaches an empty choice stops the process")
    func conditionalSelectionFailureStops() async {
        await #expect(processExitsWith: .failure) {
            let machines = (try? ConditionalSelectionFailure.Machine.initialMachines()) ?? []
            for var machine in machines where machine.state.attempt {
                _ = try? machine.send(.select)
            }
        }
    }

    @Test("An empty choice in an If condition stops the process")
    func conditionalChoiceConditionFailureStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ConditionalChoiceConditionFailure.Machine.makeMachine()
            _ = try? machine?.send(.select)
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
