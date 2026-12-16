import Foundation
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct OrderedWriteOutcomeTests {
    private static let model = "OrderedWriteOutcomes"

    private func compile(first: Int) throws -> MacroCompilation {
        let writes: [AlgorithmStatementModel] = [
            .set(target: .root("x"), value: .int(first)),
            .set(target: .root("x"), value: .int(1)),
            .set(target: .root("y"), value: .variable("x")),
            .set(target: .root("x"), value: .add(.variable("y"), .variable("delta")))
        ]
        let branch = AlgorithmStatementModel.ifElse(.lessThan(.variable("x"), .int(1)), writes, [
            .set(target: .root("y"), value: .int(8))
        ])
        var spec = TLASpec(name: Self.model, variables: [
            .init(name: "x", initial: .int(0)), .init(name: "y", initial: .int(0)),
            .init(name: "delta", initialization: .memberOf(.setLiteral([.int(1), .int(Int.max)])), origin: .source)
        ], actions: [], invariants: [])
        spec.sourceAtomicSteps = [.init(model: .init(label: .init(name: "advance"), statements: [branch]))]
        let program = try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        var surface = GeneratedSurface(typeName: Self.model)
        surface.namespace = true
        return try MacroCompilation(program: program, surface: surface)
    }

    private func bindings(in program: IRProgram) throws -> [BinderID] {
        let action = try #require(program.behavior.actions.first)
        let region = try #require(action.body.orderedAlternativeFailureRegions.first)
        let x = try #require(program.layout.testVariableID(named: "x"))
        let y = try #require(program.layout.testVariableID(named: "y"))
        try #require(region.armOrdinal == 0)
        try #require(region.bindings.map(\.target) == [x, x, y, x])
        let binders = region.bindings.map(\.binder)
        try #require(Set(binders).count == 4)
        return binders
    }

    @Test("Equal and unequal superseded writes preserve read identity and runtime outcomes", arguments: [1, 7])
    func nativeOrderedWrites(first: Int) throws {
        let compilation = try compile(first: first)
        let program = compilation.program
        let action = try #require(program.behavior.actions.first)
        let emitter = SwiftEmitter(model: compilation)
        guard case .tree(.recordsAssignmentFailure) = emitter.stepPath(for: action) else {
            Issue.record("The straight-line selector must retain the recorded branch failure")
            return
        }
        let names = try bindings(in: program).map { binder in
            "_\(try #require(program.binderNames[binder]))_\(binder.ordinal)"
        }
        let members = try generatedMemberSource(for: compilation)
        try #require(members.contains("let \(names[2]) = \(names[1])\n"))
        let lines = members.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let finalWrite = try #require(lines.firstIndex { $0.hasPrefix("let \(names[3]) = (try {") })
        try #require(Array(lines.dropFirst(finalWrite + 1).prefix(4)) == [
            "let _arithmetic0: SwiftTLA.TLAValue.IntegerLiteralType = \(names[2])",
            "let _arithmetic1: SwiftTLA.TLAValue.IntegerLiteralType = state.state.delta",
            "let _arithmetic2: SwiftTLA.TLAValue.IntegerLiteralType = try SwiftTLA._nativeIntAdd(_arithmetic0, _arithmetic1)",
            "return _arithmetic2",
        ])
        let generated = "import SwiftTLA\nenum \(Self.model) {\n\(members)\n}\n"
        let client = Self.client.replacingOccurrences(of: "FIRST_WRITE", with: String(first))
        let result = try runExternalGeneratedConsumer(generated + client, packageInternal: true)
        try #require(result.status == 0, "\(result.output)")
    }

    @Test("Pinned TLC observes the selected final writes and fourth-site overflow in the same emitted action",
          .enabled(if: pinnedTLCIsInstalled), arguments: [1, 7])
    func configuredOrderedWrites(first: Int) throws {
        let program = try compile(first: first).program
        let module = try program.renderModule()
        try #require(module.source.declaresConfiguredInt64)
        let pick = try #require(module.renderedActions.first { $0.sourceName == "advance" }).renderedName
        let header = "\(pick) == "
        let relation = try #require(module.renderedModuleSource.split(separator: "\n").first { $0.hasPrefix(header) })
        let binders = try bindings(in: program)
        let names = try binders.map { try #require(program.binderNames[$0]) }
        try #require(relation.contains("LET \(names[2]) == \(names[1]) IN"))
        try #require(relation.contains("__\(module.moduleName)_Int64Add(\(names[2]),"))
        let actionOrdinal = try #require(program.behavior.actions.first?.id.ordinal)
        let history = "__SwiftTLAActionFailureHistory\(actionOrdinal)"
        try #require(module.renderedModuleSource.contains("\(history) == "))
        let n = ConfiguredInt64.literal
        let probe = "OrderedWriteOutcomeProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(module.moduleName), TLC
            TestNext == FALSE /\ UNCHANGED <<x, y, delta>>
            CorrectDestination == x' = \#(n(2)) /\ y' = \#(n(1)) /\ UNCHANGED delta
            ExpectedRelation ==
                IF delta = \#(n(1)) THEN /\ ENABLED (\#(pick) /\ CorrectDestination)
                                       /\ ~ENABLED (\#(pick) /\ ~CorrectDestination)
                ELSE ~ENABLED \#(pick)
            ExpectedFailure(row) ==
                /\ row.branch = 0 /\ row.site = \#(binders[3].ordinal) /\ row.target = 0
                /\ row.payload = <<"integerOverflow", "addition", <<\#(n(1)), \#(n(Int.max))>>>>
                /\ row.before = <<[binding |-> \#(binders[0].ordinal), target |-> 0, value |-> \#(n(first))],
                                   [binding |-> \#(binders[1].ordinal), target |-> 0, value |-> \#(n(1))],
                                   [binding |-> \#(binders[2].ordinal), target |-> 1, value |-> \#(n(1))]>>
            ExpectedHistory == LET rows == \#(history) IN
                IF delta = \#(n(1)) THEN rows = <<>>
                ELSE IF Len(rows) = 1 THEN ExpectedFailure(rows[1]) ELSE FALSE
            AllStarts == TLCGet("stats").distinct = 2
            ====
            """#
        let cfg = "INIT Init\nNEXT TestNext\nINVARIANTS ExpectedRelation ExpectedHistory\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let files = [(module.moduleName, module.renderedModuleSource), (probe, body)] + module.imports.map { ($0.name, $0.tla) }
        let dependency = TLAModuleBundle.ModuleDependency(importingModule: probe, importedModule: module.moduleName, structuralPath: [])
        let result = try pinnedTLCRun(modules: files, root: probe, cfg: cfg, id: "ordered-write-outcomes-\(first)",
                                     dependencies: module.dependencies + [dependency])
        try #require(result.outcome == .completed, "\(result.output)")
    }

    private static let client = #"""

        @main struct ObserveOrderedWriteOutcomes {
            static func main() throws {
                let starts = try OrderedWriteOutcomes.Machine.initialMachines()
                precondition(starts.map(\.state.delta).sorted() == [1, Int.max])
                let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [1, Int.max])
                for machine in starts {
                    precondition(machine.state.x == 0 && machine.state.y == 0)
                    var context = CheckingContext(registers: try machine.initialCheckingRegisters())
                    context.startRecordingActionFailureHistory()
                    var successors: [OrderedWriteOutcomes.Machine.Snapshot] = []
                    var errors: [NativeMachineEvaluationError] = []
                    _ = try machine.visitValidationOutcomes(checking: &context) { action, next in
                        precondition(action == .advance)
                        successors.append(next.snapshot)
                        return true
                    } onEvaluationFailure: { action, reason in
                        precondition(action == .advance)
                        errors.append(reason)
                        return true
                    }
                    let history = context.finishRecordingActionFailureHistory()
                    var live = machine
                    if machine.state.delta == 1 {
                        precondition(errors.isEmpty && history.isEmpty && successors.count == 1)
                        try live.send(.advance)
                        precondition(live.state.x == 2 && live.state.y == 1 && live.state.delta == 1)
                        precondition(live.snapshot == successors[0])
                    } else {
                        precondition(successors.isEmpty && errors == [overflow] && history.count == 1)
                        let event = history[0]
                        precondition(event.reason == overflow && event.location == .arm(0) && event.target == 0)
                        precondition(event.before.map(\.target) == [0, 0, 1])
                        precondition(event.before.map(\.value) == [.int(FIRST_WRITE), .int(1), .int(1)])
                        precondition(Set(event.before.map(\.binding) + [event.site]).count == 4)
                        do {
                            try live.send(.advance)
                            fatalError("A failed assignment returned a successor")
                        } catch let failure as NativeMachineEvaluationError {
                            precondition(failure == overflow && live.snapshot == machine.snapshot)
                        }
                    }
                }
            }
        }
        """#
}
