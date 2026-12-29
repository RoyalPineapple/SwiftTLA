import SwiftTLACompilerSupport
import SwiftTLAGateCore
import SwiftTLAExport
import Foundation
import ModelRunSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import UpstreamParity

@Suite("Initial branch failures")
struct InitialBranchFailureTests {
    @Test("A later initial overflow remains visible after an earlier checked addition")
    func preservesFailureAfterFallibleInitialPrefix() throws {
        let file = "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift"
        let program = try compiledFixture(CheckedAdditionPrefixInitialModel.self, in: file).program
        let sourceFile = testSourceFile(file).standardizedFileURL
        let source = try String(contentsOf: sourceFile, encoding: .utf8)
        let intNames = Set(program.layout.variables.filter {
            $0.resolvedValueType.map { $0 == .int } ?? ($0.generatedSwiftType == "Int")
        }.map { $0.declaration.name })
        #expect(intNames == ["first", "second", "last"])
        let checked = Gate.check(source: source, file: sourceFile.path)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let exported = try #require(checked.models.first).exportedForComparison()
        let recording = try #require(exported.initialProbe(capturingRecord: true))
        #expect(recording.tla.contains("PrintT(__SwiftTLASelectedInitialFailureRecord)"))
        // A checked domain can throw before Swift enters init. Preserve its typed site and captured prefix.
        let prefix = try TLAStateProjection(validating: [
            .init(token: try #require(TLAStateProjection.Token(validating: "first")), value: .int(1)),
            .init(token: try #require(TLAStateProjection.Token(validating: "second")), value: .int(3))
        ])
        do {
            _ = try _checkedInitialValue(at: 2, projectingBefore: { prefix }) {
                try _nativeIntAdd(3, Int.max)
            }
            Issue.record("The checked initial binding produced a value after overflow")
        } catch let event as InitialEvaluationFailure {
            #expect(event.failure == .integerOverflow(.addition, operands: [3, Int.max]))
            #expect(event.site == .initializer(2))
            #expect(try event.formalBindingsBeforeFailure() == prefix)
        }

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
        let last = try #require(program.layout.variables.first { $0.declaration.name == "last" })
        #expect(record.components(separatedBy: "site |-> \(last.id.ordinal)").count == 2)
    }

    #if os(macOS) || os(Linux)
    @Test("The authored addition traps before it can return a starting state")
    func checksFailureOnlyInitialOutcome() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try atTrap { try CheckedAdditionPrefixInitialModel.Machine.initialMachines() }
        })
    }
    #endif

    @Test("Internal errors and collection capacity limits are not relabeled as model failures")
    func rejectsUnmappedFailure() {
        #expect(throws: EvalError.expected(.integer, actual: [])) {
            try _checkedInitialValue(at: 0, projectingBefore: { try _nativeFormalProjection([]) }) {
                throw EvalError.expected(.integer, actual: [])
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
                try _checkedInitialValue(at: 0, projectingBefore: { try _nativeFormalProjection([]) }, entry.operation)
            }
            #expect(throws: entry.compiled) {
                try _checkedInitialValue(at: 0, projectingBefore: { try _nativeFormalProjection([]) }) {
                    _ = try compiledValue(entry.expression)
                }
            }
        }
    }
}
