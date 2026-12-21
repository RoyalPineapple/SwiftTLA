import SwiftTLACompilerSupport
import SwiftTLAGateCore
import SwiftTLAExport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import UpstreamParity

@Suite("Initial branch failures")
struct InitialBranchFailureTests {
    @Test("A later initial overflow remains visible after an earlier checked addition")
    func preservesFailureAfterFallibleInitialPrefix() throws {
        let sourceCompilation = try syntaxSpecification(CheckedAdditionPrefixInitialModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
        let sourceFile = testSourceFile("../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
            .standardizedFileURL
        let source = try String(contentsOf: sourceFile, encoding: .utf8)
        let syntax = Parser.parse(source: source)
        let declaration = try #require(syntax.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "CheckedAdditionPrefixInitialModel" })
        let parsedModel = try ModelSourceCompiler.parseForExpansion(declaration).model
        for layout in [sourceCompilation.layout, parsedModel.program.layout] {
            let intNames = Set(layout.variables.filter {
                $0.resolvedValueType.map { $0 == .int } ?? ($0.generatedSwiftType == "Int")
            }.map { $0.declaration.name })
            #expect(intNames == ["first", "second", "last"])
        }
        let checked = Gate.check(source: source, file: sourceFile.path)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let exported = try #require(checked.models.first).exportedForComparison()
        let recording = try #require(exported.initialProbe(capturingRecord: true))
        #expect(recording.tla.contains("PrintT(__SwiftTLASelectedInitialFailureRecord)"))
        let generated = try CheckedAdditionPrefixInitialModel.Machine.initialOutcomes()
        #expect(generated.states.isEmpty)
        #expect(generated.firstFailure == .integerOverflow(.addition,
            operands: [3, Int.max]))
        let event = try #require(generated.failures.count == 1 ? generated.failures.first : nil)
        #expect(event.site == .initializer(2))
        let prefix = try TLAStateProjection(validating: [
            .init(token: try #require(TLAStateProjection.Token(validating: "first")), value: .int(1)),
            .init(token: try #require(TLAStateProjection.Token(validating: "second")), value: .int(3))
        ])
        #expect(try event.formalBindingsBeforeFailure() == prefix)

        let rendered = exported.tla
        let record = try #require(rendered.split(separator: "\n").first {
            $0.hasPrefix("__SwiftTLASelectedInitialFailureRecord == ")
        })
        #expect(record.contains("site |-> 2"))
        #expect(record.contains("kind |-> ") && record.contains("\"integerOverflow.addition\""))
        #expect(record.contains("operands |-> ") && record.contains("<<initial_second"))
        #expect(record.contains("name |-> \"first\", value |-> initial_first"))
        #expect(record.contains("name |-> \"second\", value |-> initial_second"))
        let aggregateName = "__SwiftTLAAnyInitialEvaluationFailure"
        let aggregate = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("\(aggregateName) == ") })
        #expect(aggregate.components(separatedBy: "__SwiftIntCanAdd(").count == 3)
        #expect(aggregate.contains("IF __SwiftIntCanAdd(initial_first"))
        #expect(aggregate.contains("THEN LET initial_second"))
        #expect(aggregate.contains("__SwiftIntCanAdd(initial_second"))
        #expect(!rendered.contains("ASSUME ~\(aggregateName)"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: sourceCompilation))
        let site = try #require(parsedModel.program.layout.variables.first { $0.declaration.name == "last" })
        #expect(record.components(separatedBy: "site |-> \(site.id.ordinal)").count == 2)
        let last = try #require(program.layout.variables.first { $0.declaration.name == "last" })
        #expect(generated.firstFailureInitializerOrdinal == last.id.ordinal)
    }

    @Test("Generated validation reports an initial overflow when no state exists")
    func checksFailureOnlyInitialOutcome() throws {
        let scenario = try #require(CheckedAdditionPrefixInitialModel.scenarios().first)
        var emitted = false
        let result = try scenario.runValidation(maximumStates: 4, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false) { _ in emitted = true }
        #expect(!emitted)
        #expect(result.initialStates == 0 && result.states == 0 && result.edges == 0)
        #expect(result.firstEvaluationFailure == .integerOverflow(.addition, operands: [3, Int.max]))
        #expect(result.fairnessEnabledness == nil)
        #expect(result.completion == .evaluationFailure(.integerOverflow(.addition,
            operands: [3, Int.max])))
    }

    @Test("Internal errors and collection capacity limits are not relabeled as model failures")
    func rejectsUnmappedFailure() {
        #expect(throws: EvalError.expected(.integer, actual: [])) {
            try _visitNativeInitialBranch {
                throw EvalError.expected(.integer, actual: [])
            } onEvaluationFailure: { _ in
                Issue.record("An internal value-shape error must not become an initial outcome")
            }
        }
        let count = Int.bitWidth - 1
        let domain = StateExpr.setLiteral((0..<count).map { .int($0) })
        let cases: [(native: NativeMachineEvaluationError, compiled: EvalError,
                     expression: StateExpr, operation: () throws -> Void)] = [
            (.powerSetTooLarge(actualCount: count, maximumCount: Int.bitWidth - 2),
             .powerSetTooLarge(actualCount: count, maximumCount: Int.bitWidth - 2),
             .powerSet(domain), { _ = try _NativeMachineOperations.powerSet(Set(0..<count)) }),
            (.collectionCardinalityOverflow(.integerRange, operands: [0, Int.max]),
             .collectionCardinalityOverflow(.integerRange, operands: [0, Int.max]),
             .integerRange(.int(0), .int(Int.max)),
             { _ = try _NativeMachineOperations.integerRange(0, Int.max) }),
            (.collectionCardinalityOverflow(.functionSet, operands: [count, 2]),
             .collectionCardinalityOverflow(.functionSet, operands: [count, 2]),
             .functionSet(domain, .setLiteral([.int(0), .int(1)])),
             { _ = try _NativeMachineOperations.functionSet(Set(0..<count), Set([0, 1])) })
        ]
        for entry in cases {
            #expect(throws: entry.native) {
                try _visitNativeInitialBranch(entry.operation) { _ in
                    Issue.record("A native collection capacity limit became a completed model failure")
                }
            }
            #expect(throws: entry.compiled) {
                try _visitNativeInitialBranch {
                    _ = try compiledValue(entry.expression)
                } onEvaluationFailure: { _ in
                    Issue.record("A compiled collection capacity limit became a completed model failure")
                }
            }
        }
    }
}
