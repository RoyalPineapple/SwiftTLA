import Foundation
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct OrderedWriteOutcomeTests {
    private static let model = "OrderedWriteOutcomes"

    private func compile(first: Int) throws -> IRProgram {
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
        return try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
    }

    private func bindings(in program: IRProgram) throws -> [BinderID] {
        let action = try #require(program.behavior.actions.first)
        guard case .ifElse(_, let reached, _) = action.body else {
            throw TestFailure.missingWriteArm
        }
        var tail = reached
        var writes: [(binder: BinderID, target: VariableID)] = []
        while case .define(.write(let binder, let target, _), _, let body) = tail {
            writes.append((binder, target))
            tail = body
        }
        let x = try #require(program.layout.testVariableID(named: "x"))
        let y = try #require(program.layout.testVariableID(named: "y"))
        try #require(writes.map(\.target) == [x, x, y, x])
        let binders = writes.map(\.binder)
        try #require(Set(binders).count == 4)
        return binders
    }

    private enum TestFailure: Error { case missingWriteArm }

    @Test("Pinned TLC observes the selected final writes and fourth-site overflow in the same emitted action",
          .enabled(if: pinnedTLCIsInstalled), arguments: [1, 7])
    func configuredOrderedWrites(first: Int) throws {
        let program = try compile(first: first)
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
}
