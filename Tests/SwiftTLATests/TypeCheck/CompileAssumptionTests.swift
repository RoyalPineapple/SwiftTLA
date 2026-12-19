import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLAModelExpansion
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct CompileAssumptionTests {
    private typealias Source = CompileAssumptionFixtures

    // The machine runs the author's compiled methods, so a same-module overload changes it too. The attached macro
    // cannot see an extension in another file; the whole-file reader rejects one in the model's file.
    @Test("Hostile overloads change ordinary Swift calls and leave generated send and successor semantics intact",
          arguments: [false])
    func liveInsertionClient(hostile: Bool) throws {
        let result = try runClient(model: Source.model, hostile: hostile)
        try #require(result.status == 0, "\(result.output)")
        #expect(lines(result.output) == expectedClientLines(hostile: hostile))
    }

    @Test("A different declaration with the same Swift type changes the generated action's observed value")
    func sameTypeOperandHasDistinctMeaning() throws {
        let result = try runClient(model: alternateOperand(), hostile: false)
        try #require(result.status == 0, "\(result.output)")
        var expected = expectedClientLines(hostile: false)
        expected[1] = "ordered 1 [0, 47] false"
        #expect(lines(result.output) == expected)
    }

    @Test("Swift type-checks the actual emitted storage and operation witnesses in an unused body")
    func compileOnlyWitnesses() throws {
        let source = try expandedModel()
        let uses = CompileWitnessUses(viewMode: .sourceAccurate)
        uses.walk(Parser.parse(source: source))
        let baseline = try compileOnly(source)
        try #require(baseline.status == 0, "\(baseline.output)")

        for control in witnessControls {
            let operand = try #require(uses.operand(matching: control), "\(control)")
            let wrongType = replace(operand, with: control.replacement, in: source)
            let rejected = try compileOnly(wrongType)
            #expect(rejected.status != 0, "\(control)\n\(rejected.output)")
            #expect(rejected.output.contains("error:") && rejected.output.contains(control.function), "\(rejected.output)")
            #expect(rejected.output.contains("Int") && rejected.output.contains("Bool"), "\(rejected.output)")
        }

        // Replacing an Int read by a different Int field is still well typed. The executable
        // controls use separate inputs and expected values to detect that semantic change.
        let operand = try #require(uses.operand(matching: WitnessMutation(function: "_checkModelSetInsertion",
            receiver: #"\Self.seen"#, position: 1, original: #"\Self.count"#, replacement: #"\Self.spare"#)))
        let wrongDeclaration = replace(operand, with: #"\Self.spare"#, in: source)
        let accepted = try compileOnly(wrongDeclaration)
        #expect(accepted.status == 0, "\(accepted.output)")
    }

    private var witnessControls: [WitnessMutation] {
        let count = #"\Self.count"#
        let ready = #"\Self.ready"#
        let seen = #"\Self.seen"#
        return [
            .init(function: "_checkModelFieldTypes", receiver: count, position: 1, original: #"\State.count"#, replacement: #"\State.ready"#),
            .init(function: "_checkModelWritableFieldType", receiver: count, position: 0, original: count, replacement: ready),
            .init(function: "_checkModelReadType", receiver: ready, position: 0, original: ready, replacement: count),
            .init(function: "_checkModelIntegerAddition", receiver: count, position: 0, original: count, replacement: ready),
            .init(function: "_checkModelCopy", receiver: count, position: 1, original: #"\Self.spare"#, replacement: ready),
            .init(function: "_checkModelIntegerComparison", receiver: ready, position: 0, original: ready, replacement: count),
            .init(function: "_checkModelSetInsertion", receiver: seen, position: 1, original: count, replacement: ready),
            .init(function: "_checkModelSetInsertion", receiver: seen, position: 1, original: count, replacement: ready, occurrence: 1),
            .init(function: "_checkModelSetInsertion", receiver: #"\Self.flags"#, position: 1, original: ready, replacement: count)
        ]
    }

    @Test("The whole-file reader rejects a standard collection overload in the model's file")
    func hostileDeclarationsInModelFileAreRejected() throws {
        let error = try #require(throws: SourceParseDiagnostic.self) {
            try CompiledModel(source: Source.model + "\n\n" + Source.overloads, declarationNamed: Source.modelName)
        }
        #expect(error.message.contains("An extension of `Set` in a model file"), "\(error.message)")
    }

    @Test("A model file may extend a standard type only without a method, subscript or operator")
    func standardTypeExtensionRule() throws {
        let accepted = "extension Swift.Array where Element == Swift.Int {\n    var total: Swift.Int { reduce(0, +) }\n}"
        _ = try CompiledModel(source: Source.model + "\n\n" + accepted, declarationNamed: Source.modelName)

        let rejected = [
            ("Array", "extension [Int] {\n    mutating func append(_ value: Int) {}\n}"),
            ("Set", "extension Swift.Set<Int> {\n    subscript(at index: Int) -> Int { index }\n}"),
            ("Optional", "extension Optional {\n    static func + (lhs: Self, rhs: Self) -> Self { lhs }\n}")
        ]
        for (type, declaration) in rejected {
            let error = try #require(throws: SourceParseDiagnostic.self) {
                try CompiledModel(source: Source.model + "\n\n" + declaration, declarationNamed: Source.modelName)
            }
            #expect(error.message.hasPrefix("An extension of `\(type)` in a model file"), "\(error.message)")
        }
    }

    @Test("Pinned TLC distinguishes each labeled insertion, rollback and a different same-type operand",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredInsertion() throws {
        let original = try runProbe(model: Source.model, id: "insertion-assumption")
        try #require(original.outcome == .completed, "\(original.output)")
        let alternate = try runProbe(model: alternateOperand(), id: "insertion-assumption-wrong-declaration")
        try #require(alternate.outcome == .safetyViolation, "\(alternate.output)")
        try #require(alternate.output.contains("Invariant ExpectedStates is violated"), "\(alternate.output)")
        print("Semantic probe · insertion-assumption · three labeled commits and one disabled overflow action")
        print("Semantic probe · insertion-assumption-wrong-declaration · TLC=safetyViolation")
    }

    private func alternateOperand() throws -> String {
        let read = "count += 1\n        seen.insert(count)"
        let alternate = "count += 1\n        seen.insert(spare)"
        try #require(Source.model.components(separatedBy: read).count == 2)
        return Source.model.replacingOccurrences(of: read, with: alternate)
    }

    private func runClient(model: String, hostile: Bool) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [
            ("Model.swift", model), ("Overloads.swift", hostile ? Source.overloads : ""), ("Client.swift", Source.client)
        ])
    }

    private func lines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map(String.init)
    }

    private func expectedClientLines(hostile: Bool) -> [String] {
        [
            hostile ? "host [0, 11] false" : "host [0, 1] true",
            "ordered 1 [0, 1] false",
            "reordered 47 [0] false",
            "flag 0 [0] true"
        ]
    }

    private func expandedModel() throws -> String {
        let file = Parser.parse(source: Source.model)
        let context = BasicMacroExpansionContext(expansionDiscriminator: "__macro_local_", sourceFiles: [
            file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Model.swift")
        ])
        let source = try MacroExpansionHost.expandEngineModel(file, in: context)
        try #require(context.diagnostics.isEmpty, "\(context.diagnostics.map(\.message))")
        return source
    }

    private func compileOnly(_ source: String) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [
            ("Model.swift", source), ("Client.swift", "@main struct Client { static func main() {} }")
        ], run: false)
    }

    private func replace(_ expression: ExprSyntax, with replacement: String, in source: String) -> String {
        var bytes = Array(source.utf8)
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        return String(decoding: bytes, as: UTF8.self)
    }

    private func runProbe(model source: String, id: String) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let model = try CompiledModel(source: source, declarationNamed: Source.modelName)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            throw ProbeError.missingCompilerDependencies
        }

        func action(_ name: String) throws -> String {
            try #require(rendered.actions.first { $0.sourceName == name && $0.arguments.isEmpty }).emittedInvocationName
        }
        func number(_ integer: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
        }

        let failure = try #require(rendered.actions.first { $0.sourceName == "fails" && $0.arguments.isEmpty })
        let moduleOutput = try model.program.renderModule()
        let sites = try #require(moduleOutput.orderedActionFailures[failure.emittedBaseName])
        try #require(sites.count == 1)
        let overflow = sites[0]
        try #require(overflow.operation == "addition")
        let operands = try #require(overflow.operands)
        let name = "InsertionAssumptionProbe"
        let module = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLE arrived
            ProbeInit == Init /\ arrived = "entry"
            ProbeNext ==
                \/ \#(try action("ordered")) /\ arrived' = "ordered"
                \/ \#(try action("reordered")) /\ arrived' = "reordered"
                \/ \#(try action("flag")) /\ arrived' = "flag"
            ExpectedStates ==
                /\ spare = \#(number(47))
                /\ maximum = \#(number(Int.max))
                /\ ready = (arrived = "entry")
                /\ CASE arrived = "entry" -> count = \#(number(0)) /\ seen = {\#(number(0))} /\ flags = {FALSE}
                        [] arrived = "ordered" -> count = \#(number(1)) /\ seen = {\#(number(0)), \#(number(1))} /\ flags = {FALSE}
                        [] arrived = "reordered" -> count = \#(number(47)) /\ seen = {\#(number(0))} /\ flags = {FALSE}
                        [] arrived = "flag" -> count = \#(number(0)) /\ seen = {\#(number(0))} /\ flags = {FALSE, TRUE}
                        [] OTHER -> FALSE
            ExpectedOverflow ==
                /\ ~ENABLED \#(try action("fails"))
                /\ \#(overflow.predicate) = ready
                /\ (ready => \#(operands) = <<\#(number(Int.max)), \#(number(1))>>)
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedStates
            INVARIANT ExpectedOverflow
            POSTCONDITION ExpectedTotal
            """
        return try pinnedTLCRun(
            modules: bundle.files.map { ($0.name, $0.tla) } + [(name, module)],
            root: name, cfg: cfg, id: id,
            dependencies: dependencies + [.init(importingModule: name, importedModule: bundle.root.name, structuralPath: [])])
    }

    enum ProbeError: Error { case missingCompilerDependencies }
}

private struct WitnessMutation: CustomStringConvertible {
    let function: String
    let receiver: String
    let position: Int
    let original: String
    let replacement: String
    var occurrence = 0

    var description: String {
        "\(function) on \(receiver), operand \(position), occurrence \(occurrence): \(original) → \(replacement)"
    }
}

private final class CompileWitnessUses: SyntaxVisitor {
    private var calls: [FunctionCallExprSyntax] = []

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if node.calledExpression.trimmedDescription.hasPrefix("SwiftTLA._checkModel") {
            calls.append(node)
        }
        return .visitChildren
    }

    func operand(matching control: WitnessMutation) -> ExprSyntax? {
        calls.compactMap { call -> ExprSyntax? in
            guard call.calledExpression.trimmedDescription == "SwiftTLA.\(control.function)" else { return nil }
            let arguments = Array(call.arguments)
            guard arguments.first?.expression.trimmedDescription == control.receiver,
                  arguments.indices.contains(control.position),
                  arguments[control.position].expression.trimmedDescription == control.original else { return nil }
            return arguments[control.position].expression
        }.dropFirst(control.occurrence).first
    }
}
