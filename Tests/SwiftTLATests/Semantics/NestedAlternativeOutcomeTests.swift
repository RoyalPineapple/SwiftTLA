import Foundation
import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct NestedAlternativeOutcomeTests {
    private static let model = "NestedAlternativeOutcomes"

    private func compile() throws -> MacroCompilation {
        let gate = StateExpr.variable("gate")
        let open = AlgorithmStatementModel.when(.equal(gate, .int(0)))
        let division = AlgorithmStatementModel.set(target: .root("y"),
            value: .integerDivide(.int(1), .variable("divisor")))
        let beforeGuard: [AlgorithmStatementModel] = [
            .set(target: .root("unread"), value: .value(.bool(true))),
            .set(target: .root("x"), value: .int(7)), division, open
        ]
        let afterGuard: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .int(9)), open, division
        ]
        let sibling: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .int(4)), .set(target: .root("y"), value: .int(5))
        ]
        let otherwise: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .int(6)), .set(target: .root("y"), value: .int(7))
        ]
        let statement = AlgorithmStatementModel.ifElse(.lessThan(gate, .int(2)), [
            .either(beforeGuard, [.either(afterGuard, sibling)])
        ], otherwise)
        var spec = TLASpec(name: Self.model, variables: [
            .init(name: "gate", initialization: .memberOf(.setLiteral([.int(0), .int(1), .int(2)])), origin: .source),
            .init(name: "x", initial: .int(0)), .init(name: "y", initial: .int(0)),
            .init(name: "unread", initial: .bool(false)), .init(name: "divisor", initial: .int(0))
        ], actions: [], invariants: [])
        spec.sourceAtomicSteps = [.init(model: .init(label: .init(name: "pick"), statements: [statement]))]
        let program = try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        var surface = GeneratedSurface(typeName: Self.model)
        surface.namespace = true
        return try MacroCompilation(program: program, surface: surface)
    }

    @Test("Terminal routing stays observable independently of the reached write history", arguments: [false, true])
    func terminalRoutingIsIndependentOfFailureHistory(nested: Bool) throws {
        let program = try compile().program
        let first = BinderID(ordinal: 0)
        let second = BinderID(ordinal: 1)
        let written = try #require(program.layout.testVariableID(named: "x"))
        let other = try #require(program.layout.testVariableID(named: "y"))
        let renderer = TLAEmitter(moduleName: program.moduleName, reservedNames: [], layout: program.layout,
            bindings: .init(binders: [first: "firstValue", second: "secondValue"]),
            operators: .init(), actions: program.behavior.actions, functions: [])
        let one = IRExpr(operation: .value(.integer(1)), resultType: .int, children: [])
        let zero = IRExpr(operation: .value(.integer(0)), resultType: .int, children: [])
        let division = IRExpr(operation: .integerDivide, resultType: .int, children: [one, zero])
        let firstResult = IRExpr(operation: .boundValue(first), resultType: .int, children: [])
        let secondResult = IRExpr(operation: .boundValue(second), resultType: .int, children: [])
        let leftArm = nested ? 2 : 0
        let rightArm = leftArm + 1
        let sibling = IRAction.define(.write(second, target: written, failureArm: rightArm),
            division, .assign(written, secondResult))
        func action(with frame: IRAction) -> IRAction {
            let alternatives = IRAction.or(.define(.write(first, target: written, failureArm: leftArm), division, frame), sibling)
            return nested ? .or(alternatives, .guard_(.value(.boolean(true)))) : alternatives
        }

        let commit = IRAction.assign(written, firstResult)
        let original = action(with: commit)
        let wrongDestination = action(with: .assign(other, firstResult))
        let duplicate = action(with: .and(commit, commit))
        func usesExpectedSlotOnce(_ source: String) -> Bool {
            source.contains("x' = firstValue") && !source.contains("y' = firstValue")
                && source.components(separatedBy: "x' = firstValue").count == 2
        }
        try #require(try usesExpectedSlotOnce(renderer.action(original)))
        #expect(try !usesExpectedSlotOnce(renderer.action(wrongDestination)))
        #expect(try !usesExpectedSlotOnce(renderer.action(duplicate)))

        let history = try #require(try renderer.evaluationFailures(original, ordinal: 0).history)
        let entries = history.text.components(separatedBy: "[source |-> ").dropFirst()
        #expect(entries.count == 4)
        for (arm, binder) in [(leftArm, first), (rightArm, second)] {
            let route = "branch |-> \(arm), site |-> \(binder.ordinal), target |-> \(written.ordinal),"
            let sites = entries.filter { $0.contains(route) }
            try #require(sites.count == 2)
            #expect(sites[0].contains("payload |-> <<\"divisionByZero\">>, before |-> <<>>]"))
            #expect(sites[1].contains("payload |-> <<\"integerOverflow\", \"division\", <<1, 0>>>>, before |-> <<>>]"))
        }
        #expect(try renderer.evaluationFailures(wrongDestination, ordinal: 0).history == history)
        #expect(try renderer.evaluationFailures(duplicate, ordinal: 0).history == history)
    }

    @Test("Generated visitor retains reachable arm failures and the nested sibling, while send stays atomic")
    func nativeNestedAlternatives() throws {
        let members = try generatedMemberSource(for: compile())
        let source = "import SwiftTLA\nenum \(Self.model) {\n\(members)\n}\n"
        let run = try runExternalGeneratedConsumer(source + Self.client, packageInternal: true)
        try #require(run.status == 0, "\(run.output)")
    }

    @Test("Pinned TLC observes the guarded nested failures and exact surviving branches", .enabled(if: pinnedTLCIsInstalled))
    func configuredNestedAlternatives() throws {
        let program = try compile().program
        let module = try program.renderModule()
        let pick = try #require(module.renderedActions.first { $0.sourceName == "pick" }).renderedName
        let action = try #require(program.behavior.actions.first)
        let actionOrdinal = action.id.ordinal
        let history = "__SwiftTLAActionFailureHistory\(actionOrdinal)"
        try #require(module.renderedModuleSource.contains("\(history) == "))
        let x = try #require(program.layout.testVariableID(named: "x")).ordinal
        let y = try #require(program.layout.testVariableID(named: "y")).ordinal
        let unread = try #require(program.layout.testVariableID(named: "unread")).ordinal
        let probe = "NestedAlternativeOutcomeProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(module.moduleName), TLC
            TestNext == FALSE /\ UNCHANGED <<gate, x, y, unread, divisor>>
            Sibling == x' = 4 /\ y' = 5 /\ ~unread'
            Other == x' = 6 /\ y' = 7 /\ ~unread'
            ExpectedSuccessor == IF gate = 2 THEN Other ELSE Sibling
            ExpectedRelation ==
                /\ ENABLED (\#(pick) /\ ExpectedSuccessor)
                /\ ~ENABLED (\#(pick) /\ ~ExpectedSuccessor)
            First(row) ==
                /\ row.action = \#(actionOrdinal) /\ row.branch = 2 /\ row.target = \#(y)
                /\ row.payload = <<"divisionByZero">>
                /\ Len(row.before) = 2
                /\ row.before[1].target = \#(unread) /\ row.before[1].value = TRUE
                /\ row.before[2].target = \#(x) /\ row.before[2].value = 7
                /\ row.before[1].binding # row.before[2].binding
                /\ row.before[1].binding # row.site /\ row.before[2].binding # row.site
            Second(row) ==
                /\ row.action = \#(actionOrdinal) /\ row.branch = 4 /\ row.target = \#(y)
                /\ row.payload = <<"divisionByZero">>
                /\ Len(row.before) = 1
                /\ row.before[1].target = \#(x) /\ row.before[1].value = 9
                /\ row.before[1].binding # row.site
            ExpectedHistory == LET rows == \#(history) IN
                IF gate = 2 THEN rows = <<>>
                ELSE IF gate = 1 THEN IF Len(rows) = 1 THEN First(rows[1]) ELSE FALSE
                     ELSE IF Len(rows) = 2 THEN First(rows[1]) /\ Second(rows[2]) /\ rows[1].site # rows[2].site ELSE FALSE
            AllStarts == TLCGet("stats").distinct = 3
            ====
            """#
        let cfg = "INIT Init\nNEXT TestNext\nINVARIANTS ExpectedRelation ExpectedHistory\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let files = [(module.moduleName, module.renderedModuleSource), (probe, body)] + module.imports.map { ($0.name, $0.tla) }
        let dependency = TLAModuleBundle.ModuleDependency(importingModule: probe, importedModule: module.moduleName, structuralPath: [])
        let result = try pinnedTLCRun(modules: files, root: probe, cfg: cfg, id: "nested-alternative-outcomes",
                                     dependencies: module.dependencies + [dependency])
        try #require(result.outcome == .completed, "\(result.output)")
    }

    private static let client = #"""

        @main struct ObserveNestedAlternativeOutcomes {
            static func main() throws {
                let starts = try NestedAlternativeOutcomes.Machine.initialMachines()
                precondition(starts.map(\.state.gate).sorted() == [0, 1, 2])
                for machine in starts {
                    let gate = machine.state.gate
                    precondition(machine.state.x == 0 && machine.state.y == 0 && !machine.state.unread && machine.state.divisor == 0)
                    let expected = gate == 2 ? (6, 7) : (4, 5)
                    let arms = gate == 0 ? [2, 4] : (gate == 1 ? [2] : [])
                    var context = CheckingContext(registers: try machine.initialCheckingRegisters())
                    context.startRecordingActionFailureHistory()
                    var successors: [NestedAlternativeOutcomes.Machine.Snapshot] = []
                    var errors: [NativeMachineEvaluationError] = []
                    _ = try machine.visitValidationOutcomes(checking: &context) { action, next in
                        precondition(action == .pick)
                        successors.append(next.snapshot)
                        return true
                    } onEvaluationFailure: { action, failure in
                        precondition(action == .pick)
                        errors.append(failure)
                        return true
                    }
                    precondition(successors.count == 1)
                    let next = successors[0].state
                    precondition(next.x == expected.0 && next.y == expected.1 && next.gate == gate && !next.unread && next.divisor == 0)
                    precondition(errors == Array(repeating: .divisionByZero, count: arms.count))
                    let history = context.finishRecordingActionFailureHistory()
                    precondition(history.map(\.location) == arms.map { .arm($0) })
                    if let first = history.first {
                        precondition(first.reason == .divisionByZero && first.target == 2)
                        precondition(first.before.map(\.target) == [3, 1] && first.before.map(\.value) == [.bool(true), .int(7)])
                        precondition(Set(first.before.map(\.binding) + [first.site]).count == 3)
                    }
                    if history.count == 2 {
                        let second = history[1]
                        precondition(second.reason == .divisionByZero && second.target == 2 && second.site != history[0].site)
                        precondition(second.before.map(\.target) == [1] && second.before.map(\.value) == [.int(9)])
                        precondition(second.before.first?.binding != second.site)
                    }
                    var live = machine
                    if arms.isEmpty {
                        try live.send(.pick)
                        precondition(live.snapshot == successors[0])
                    } else {
                        do {
                            try live.send(.pick)
                            fatalError("A reached failure must take precedence over a successful sibling")
                        } catch NativeMachineEvaluationError.divisionByZero {
                            precondition(live.snapshot == machine.snapshot)
                        }
                    }
                }
            }
        }
        """#
}
