import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import SwiftTLAModelExpansion
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct AssignmentFamilyTests {
    fileprivate typealias Expected = AssignmentFamilyExpectations

    private static let turns = Result {
        try CheckedTurn(source: AssignmentFamilyFixtures.turns, declaration: "AssignmentFamilyModel")
    }

    private static let initialization = Result {
        try CompiledModel(source: AssignmentFamilyFixtures.initialization, declarationNamed: "AssignmentFamilyInitialization")
    }

    private static let successfulTurns: [(String, Expected.Turn)] = [
        ("equalWrites", Expected.equalWrites), ("differentWrites", Expected.differentWrites),
        ("nested", Expected.nested), ("parenthesizedNested", Expected.parenthesizedNested),
        ("qualifiedNested", Expected.nested)
    ]

    private func assertReads(_ original: AssignmentFamilyBindings, _ changed: AssignmentFamilyBindings) throws {
        for (action, good, wrong) in [
            ("equalWrites", Expected.equalWrites, Expected.wrongEqualWrites),
            ("differentWrites", Expected.differentWrites, Expected.wrongDifferentWrites)
        ] {
            let expected = try #require(good.reads.last)
            let substituted = try #require(wrong.reads.last)
            try #require(try original.read(in: action) == expected)
            try #require(try changed.read(in: action) == substituted)
            #expect(try changed.read(in: action) != expected)
        }
    }

    @Test("The generated client observes authored assignments and initializer prefixes")
    func generatedClient() throws {
        let expanded = try expand(AssignmentFamilyFixtures.turns, fileName: "Turns.swift")

        // Compile both generated bodies in one external client, with no compiler imported by the client.
        let initialization = try expand(AssignmentFamilyFixtures.initialization, fileName: "Initialization.swift")
        let output = try runExternalGeneratedConsumer(files: [
            ("Turns.swift", expanded), ("Initialization.swift", initialization), ("Client.swift", Self.client)
        ])
        try #require(output.status == 0, "\(output.output)")
        var expected = try Self.successfulTurns.map { name, turn in
            "\(name)=\(try committed(turn).description),\(Expected.entryTail)"
        }

        guard case .initialized(let state) = Expected.initialSuccess.outcome else {
            Issue.record("Missing authored initializer state")
            return
        }
        expected.append("initial=\(state.description)")
        #expect(output.output.split(whereSeparator: \.isNewline).map(String.init) == expected)
    }

    @Test("A reached Swift overflow terminates the client before it returns any starts")
    func trappingClient() throws {
        let initialization = try expand(AssignmentFamilyFixtures.initialization, fileName: "Initialization.swift")
        let output = try runExternalGeneratedConsumer(files: [
            ("Initialization.swift", initialization), ("Client.swift", """
            import Foundation

            @main struct Client {
                static func main() {
                    FileHandle.standardError.write(Data("starting overflowing initializer\\n".utf8))
                    do {
                        _ = try AssignmentFamilyInitialization.Machine.initialMachines(configuration: .init(overflow: 1))
                    } catch { return }
                }
            }
            """)
        ])
        try #require(output.output.split(whereSeparator: \.isNewline).contains("starting overflowing initializer"),
                     "\(output.output)")
        #expect(output.status != 0, "\(output.output)")
    }

    @Test("The fourth read names the third assignment even when the first assignment has the same value")
    func checkedAssignmentReads() throws {
        let turn = try Self.turns.get()
        let original = try AssignmentFamilyBindings.tla(turn.bundle.tla, actionName: turn.action)
        let changed = try AssignmentFamilyBindings.tla(original.replacingReadWithFirstWrite(), actionName: turn.action)
        try assertReads(original, changed)
        try #require(try turn.arithmetic("overflow") == [.intAdd, .intAdd, .intAdd])
        #expect(try turn.before("overflow") != turn.failure("overflow"))
    }

    @Test("Pinned TLC observes ordered assignments and rejects the same distinct stale read as Swift",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredAssignments() throws {
        let rendered = try Self.turns.get()
        let bundle = rendered.bundle
        let original = try AssignmentFamilyBindings.tla(bundle.root.tla, actionName: rendered.action)
        let changed = try AssignmentFamilyBindings.tla(original.replacingReadWithFirstWrite(), actionName: rendered.action)
        try assertReads(original, changed)

        let successes = try Self.successfulTurns.map { ($0.0, try committed($0.1)) }
        let good = try assignmentProbe(
            rendered, rootText: original.text, successes: successes, checkOverflow: true,
            id: "assignment-family-ordered")
        try #require(good.outcome == .completed, "\(good.output)")
        print("Semantic probe · assignment-family-ordered · TLC=completed with five commits and an ordered failure")

        let equal = try assignmentProbe(rendered, rootText: changed.text, successes: [
            ("equalWrites", try committed(Expected.equalWrites))
        ], id: "assignment-family-equal-binder")
        try #require(equal.outcome == .completed, "\(equal.output)")
        print("Semantic probe · assignment-family-equal-binder · TLC=equal value; both physical reads reject the stale writer")

        let distinct = try assignmentProbe(rendered, rootText: changed.text, successes: [
            ("differentWrites", try committed(Expected.differentWrites))
        ], id: "assignment-family-distinct-binder")
        try #require(distinct.outcome == .safetyViolation, "\(distinct.output)")
        try #require(distinct.output.contains("Invariant ExpectedAssignment is violated"), "\(distinct.output)")
        let marker = try #require(distinct.output.range(of: "\nState ", options: .backwards))
        let arrival = distinct.output[marker.upperBound...].filter { !$0.isWhitespace }
        let wrong = try committed(Expected.wrongDifferentWrites)
        for (field, value) in [("x", wrong.x), ("y", wrong.y), ("z", wrong.z), ("tail", Expected.entryTail)] {
            let comparison = "\(field)=\(integer(value, encoded: bundle.usesConfiguredInt64))"
            try #require(arrival.contains(comparison.filter { !$0.isWhitespace }), "\(distinct.output)")
        }
        print("Semantic probe · assignment-family-distinct-binder · TLC=stale writer violates authored state")
    }

    @Test("Pinned TLC observes initialized dependencies and the first reached initializer failure",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredInitialization() throws {
        let model = try Self.initialization.get()
        func comparison(_ overflow: Int) throws -> TLAModuleBundle {
            let result = Gate.check(source: AssignmentFamilyFixtures.initialization, file: "Initialization.swift",
                values: ["overflow": String(overflow)])
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let checked = try #require(result.models.first)
            return try checked.exportedForComparison().comparisonBundle(
                checking: [], checkDeadlock: false, identity: model.program.identity)
        }
        let success = try comparison(0)
        guard case .initialized(let state) = Expected.initialSuccess.outcome,
              case .overflow(let initializer, let field, let operands) = Expected.initialOverflow.outcome else {
            Issue.record("Missing authored initializer outcomes")
            return
        }

        let good = try probe(success, id: "assignment-family-initial-success", body: #"""
            CheckNext == FALSE /\ UNCHANGED <<x, y, z>>
            ExpectedAssignment == \#(predicate(state, encoded: success.usesConfiguredInt64))
            CountMatches == TLCGet("stats").distinct = 1
            """#, checking: ["INIT Init", "NEXT CheckNext", "INVARIANT ExpectedAssignment", "POSTCONDITION CountMatches"])
        try #require(good.outcome == .completed, "\(good.output)")
        print("Semantic probe · assignment-family-initial-success · TLC=one initialized state")

        let bundle = try comparison(1)
        try #require(bundle.usesConfiguredInt64)
        try expectNoInitializedStates(bundle, id: "assignment-family-configured-no-start")

        let site = initializer - 1
        let declaration = try #require(model.program.layout.variables.first { $0.declaration.name == field.rawValue })
        try #require(declaration.id.ordinal == site)
        let prefix = Expected.initialOverflow.writes.map {
            "[name |-> \"\($0.field.rawValue)\", value |-> \(integer($0.value, encoded: bundle.usesConfiguredInt64))]"
        }.joined(separator: ", ")
        let record = "[site |-> \(site), kind |-> \"integerOverflow.addition\", "
            + "operands |-> \(tuple(operands, encoded: bundle.usesConfiguredInt64)), before |-> <<\(prefix)>>]"
        try #require(bundle.root.tla.contains("\n__SwiftTLAAnyInitialEvaluationFailure =="))
        try #require(bundle.root.tla.contains("\n__SwiftTLASelectedInitialFailureRecord =="))
        // With the ordinary assumptions already checked, only the exact emitted record falsifies this assumption.
        let failed = try probe(bundle, id: "assignment-family-initial-overflow", body: #"""
            ASSUME ~(IF __SwiftTLAAnyInitialEvaluationFailure THEN
                       __SwiftTLASelectedInitialFailureRecord = \#(record) ELSE FALSE)
            CheckNext == FALSE /\ UNCHANGED <<x, y, z>>
            """#, checking: ["INIT Init", "NEXT CheckNext"])
        try #require(failed.outcome == .assumptionViolation, "\(failed.output)")
        try #require(failed.output.contains("Assumption"), "\(failed.output)")
        print("Semantic probe · assignment-family-initial-overflow · TLC=first failure, before bindings and no start")
    }
}

private extension AssignmentFamilyTests {
    func expand(_ source: String, fileName: String) throws -> String {
        let file = Parser.parse(source: source)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: fileName)
        ])
        let expanded = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return expanded
    }

    func committed(_ turn: Expected.Turn) throws -> Expected.State {
        guard case .committed(let state) = turn.outcome else { throw ProbeError.missingAuthoredOutcome }
        return state
    }

    func overflow() throws -> (Int, [Int], Expected.State) {
        guard case .overflow(let assignment, let operands, let preserved) = Expected.overflow.outcome else {
            throw ProbeError.missingAuthoredOutcome
        }
        return (assignment, operands, preserved)
    }

    func integer(_ value: Int, encoded: Bool) -> String {
        encoded ? ConfiguredInt64.literal(value) : String(value)
    }

    func tuple(_ values: [Int], encoded: Bool) -> String {
        "<<" + values.map { integer($0, encoded: encoded) }.joined(separator: ", ") + ">>"
    }

    func predicate(_ state: Expected.State, encoded: Bool) -> String {
        zip(["x", "y", "z"], [state.x, state.y, state.z])
            .map { name, value in "\(name) = \(integer(value, encoded: encoded))" }.joined(separator: " /\\ ")
    }

    func assignmentProbe(
        _ rendered: CheckedTurn, rootText: String, successes: [(String, Expected.State)],
        checkOverflow: Bool = false, id: String
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let bundle = rendered.bundle
        let encoded = bundle.usesConfiguredInt64
        let arms = try successes.map { (name, state) in
            (name, "(variant = \"\(name)\" /\\ \(try rendered.action(name)))",
                "variant = \"\(name)\" -> \(predicate(state, encoded: encoded))")
        }
        var variants = successes.map(\.0)
        var next = arms.map(\.1)
        var failureCheck = "TRUE"
        if checkOverflow {
            variants.append("overflow")
            let action = try rendered.action("overflow")
            let safe = try rendered.safety("overflow")
            let failure = try rendered.failure("overflow")
            let before = try rendered.before("overflow")
            try #require(try rendered.arithmetic("overflow") == [.intAdd, .intAdd, .intAdd])
            next.append("(variant = \"overflow\" /\\ \(action))")
            let (_, operands, _) = try overflow()
            let prefix = Expected.overflow.writes.map(\.value)
            failureCheck = #"""
                variant = "overflow" =>
                  /\ ~\#(safe)
                  /\ \#(failure)[1] = "integerOverflow.addition"
                  /\ \#(failure)[2] = \#(tuple(operands, encoded: encoded))
                  /\ \#(before) = \#(tuple(prefix, encoded: encoded))
                  /\ \#(failure)[2][2] /= \#(integer(0, encoded: encoded))
                  /\ ~(3 \in DOMAIN \#(before))
                  /\ ~ENABLED \#(action)
                """#
        }
        return try probe(bundle, rootText: rootText, id: id, body: #"""
            VARIABLES variant, sent
            CheckInit == Init /\ sent = FALSE /\ variant \in {\#(variants.map { "\"\($0)\"" }.joined(separator: ", "))}
            CheckNext == ~sent /\ UNCHANGED variant /\ sent' = TRUE /\ (\#(next.joined(separator: " \\/ ")))
            ExpectedAssignment == (position = "overflow") /\ tail = \#(integer(Expected.entryTail, encoded: encoded)) /\
                (IF sent THEN CASE \#(arms.map(\.2).joined(separator: " [] ")) [] OTHER -> FALSE
                         ELSE (\#(predicate(Expected.entry, encoded: encoded))) /\ (\#(failureCheck)))
            CountMatches == TLCGet("stats").distinct = \#(variants.count + successes.count)
            """#, checking: ["INIT CheckInit", "NEXT CheckNext", "INVARIANT ExpectedAssignment", "POSTCONDITION CountMatches"])
    }

    func expectNoInitializedStates(_ bundle: TLAModuleBundle, id: String) throws {
        let zero = integer(0, encoded: bundle.usesConfiguredInt64)
        // The tagged control state lets TLC exhaust the check even when the real Init has no solutions.
        let result = try probe(bundle, id: id, body: #"""
            VARIABLES probeOnly
            CheckInit == (probeOnly = FALSE /\ Init)
                         \/ (probeOnly = TRUE /\ x = \#(zero) /\ y = \#(zero) /\ z = \#(zero))
            CheckNext == FALSE /\ UNCHANGED <<probeOnly, x, y, z>>
            NoInitializedState == probeOnly
            CountMatches == TLCGet("stats").distinct = 1
            """#, checking: ["INIT CheckInit", "NEXT CheckNext", "INVARIANT NoInitializedState", "POSTCONDITION CountMatches"])
        try #require(result.outcome == .completed, "\(result.output)")
    }

    func probe(
        _ bundle: TLAModuleBundle, rootText: String? = nil, id: String, body: String, checking: [String]
    ) throws -> (outcome: TLCExecutionOutcome, output: String) {
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            throw ProbeError.missingCompilerDependencies
        }
        let base = bundle.root.name
        let name = "AssignmentFamilyProbe"
        let module = """
            ---- MODULE \(name) ----
            EXTENDS \(base), TLC
            \(body)
            ====
            """
        let constants = bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }.map(String.init)
        let cfg = (checking + constants + ["CHECK_DEADLOCK FALSE"]).joined(separator: "\n") + "\n"
        let modules = bundle.files.map { ($0.name, $0.name == base ? rootText ?? $0.tla : $0.tla) } + [(name, module)]
        return try pinnedTLCRun(modules: modules, root: name, cfg: cfg, id: id,
            dependencies: dependencies + [.init(importingModule: name, importedModule: base, structuralPath: [])])
    }

    enum ProbeError: Error { case missingCompilerDependencies, missingAuthoredOutcome }
}

private extension AssignmentFamilyExpectations.State {
    var description: String { "\(x),\(y),\(z)" }
}
