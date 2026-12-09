import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import UpstreamParity

private enum InvalidInitialFailureShape: Error { case unexpected }

@Suite("Initial branch failures")
struct InitialBranchFailureTests {
    @Test("A failed dependent expression does not discard its valid initial sibling")
    func preservesValidInitialSibling() throws {
        let generated = try DependentDivisionInitialModel.Machine.initialOutcomes()
        #expect(generated.states.map(\.state) == [.init(divisor: 1, quotient: 1)])
        #expect(generated.firstFailure == .divisionByZero)

        let compilation = try syntaxSpecification(DependentDivisionInitialModel.self, in: "InitialBranchFailureFixtures.swift")
        let compiled = try CompiledRuntime(compilation: compilation).initialOutcomes()
        #expect(compiled.states.count == 1)
        #expect(compiled.firstFailure == generated.firstFailure)
        let quotient = try #require(compilation.layout.testVariableID(named: "quotient"))
        #expect(try compiled.states[0].value(for: quotient) == .integer(1))

        let firstField = Var<Int>("first")
        let spec = TLASpec("InitialSibling") {
            Variable(firstField, in: IntRange(0, through: 2))
            Variable(Var<Int>("second"), firstField + Int.max)
        }
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let outcomes = try CompiledRuntime(program: program).initialOutcomes()
        try #require(outcomes.states.count == 1)
        let first = try #require(TLAStateProjection.Token(validating: "first"))
        let second = try #require(TLAStateProjection.Token(validating: "second"))
        let state = try outcomes.states[0].projection(using: program.layout)
        #expect(state.value(for: first) == .int(0))
        #expect(state.value(for: second) == .int(.max))
        try #require(outcomes.failures.count == 2)
        for (failure, value) in zip(outcomes.failures, [1, 2]) {
            #expect(failure.site == .initializer(1))
            #expect(failure.failure == .integerOverflow(.addition, operands: [value, Int.max]))
            #expect(try failure.formalBindingsBeforeFailure() == TLAStateProjection(validating: [
                .init(token: first, value: .int(value))
            ]))
        }
        let module = try program.renderModule().renderedModuleSource
        #expect(module.split(separator: "\n").contains { $0.hasPrefix("__SwiftTLAInitialFailureEvents == ") })
        #expect(!module.contains("__SwiftTLASelectedInitialFailureRecord"))
    }

    @Test("A selected invariant failure retains its valid initial sibling")
    func preservesValidSiblingWhenSelectedInvariantFails() throws {
        let generated = try SelectedInitialInvariantFailureModel.Machine.initialOutcomes()
        #expect(generated.states.map(\.state) == [.init(divisor: 1, quotient: 1)])
        #expect(generated.firstFailure == .divisionByZero)

        let compilation = try syntaxSpecification(SelectedInitialInvariantFailureModel.self, in: "InitialBranchFailureFixtures.swift")
        let compiled = try CompiledRuntime(compilation: compilation).initialOutcomes()
        #expect(compiled.states.count == 1)
        #expect(compiled.firstFailure == generated.firstFailure)
        let divisor = try #require(compilation.layout.testVariableID(named: "divisor"))
        #expect(try compiled.states[0].value(for: divisor) == .integer(1))
    }

    @Test("An earlier branch's invariant failure precedes a later initializer failure")
    func preservesFirstFailureOrderAcrossBranches() throws {
        let generated = try InitialFailureOrderModel.Machine.initialOutcomes()
        #expect(generated.states.isEmpty)
        #expect(generated.firstFailure == .negativeModuloDivisor(-1))

        let compiled = try CompiledRuntime(compilation: syntaxSpecification(InitialFailureOrderModel.self, in: "InitialBranchFailureFixtures.swift")).initialOutcomes()
        #expect(compiled.states.isEmpty)
        #expect(compiled.firstFailure == generated.firstFailure)
        func prefix(_ entries: [(String, TLAValue)]) throws -> TLAStateProjection {
            try TLAStateProjection(validating: entries.map { name, value in
                .init(token: try #require(TLAStateProjection.Token(validating: name)), value: value)
            })
        }
        let beforeInvariant = try prefix([("pc", .string("stay")), ("divisor", .int(0)), ("quotient", .int(1))])
        let beforeInitializer = try prefix([("divisor", .int(1))])
        for failures in [generated.failures, compiled.failures] {
            #expect(failures.count == 2)
            guard failures.count == 2 else { continue }
            #expect(failures.map(\.failure) == [.negativeModuloDivisor(-1), .divisionByZero])
            #expect(failures.map(\.site) == [.selectedInvariant, .initializer(1)])
            #expect(try failures[0].formalBindingsBeforeFailure() == beforeInvariant)
            #expect(try failures[1].formalBindingsBeforeFailure() == beforeInitializer)
        }
    }

    @Test("An out-of-domain function read retains the valid initial branch")
    func preservesValidFunctionReadSibling() throws {
        let generated = try DependentFunctionReadInitialModel.Machine.initialOutcomes()
        #expect(generated.states.count == 1)
        #expect(generated.states[0].state.key == 0)
        #expect(generated.states[0].state.result == 42)
        #expect(generated.firstFailure == .functionArgumentOutsideDomain)

        let compilation = try syntaxSpecification(DependentFunctionReadInitialModel.self, in: "InitialBranchFailureFixtures.swift")
        let compiled = try CompiledRuntime(compilation: compilation).initialOutcomes()
        #expect(compiled.states.count == 1)
        #expect(compiled.firstFailure == generated.firstFailure)
        let key = try #require(compilation.layout.testVariableID(named: "key"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        #expect(try compiled.states[0].value(for: key) == .integer(0))
        #expect(try compiled.states[0].value(for: result) == .integer(42))
    }

    @Test("A later initial overflow remains visible after an earlier checked addition")
    func preservesFailureAfterFallibleInitialPrefix() throws {
        let sourceCompilation = try syntaxSpecification(CheckedAdditionPrefixInitialModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
        let sourceFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift")
            .standardizedFileURL
        let syntax = Parser.parse(source: try String(contentsOf: sourceFile, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first { $0.name.text == "CheckedAdditionPrefixInitialModel" })
        let parsedModel = try TLASpecVerifier.parseAndVerify(declaration)
        for layout in [sourceCompilation.layout, parsedModel.program.layout] {
            let intNames = Set(layout.variables.filter {
                $0.resolvedValueType.map { $0 == .int } ?? ($0.generatedSwiftType == "Int")
            }.map { $0.declaration.name })
            #expect(intNames == ["first", "second", "last"])
        }
        #expect(InitialIntFailureObservation.required(
            parsedModel.program.behavior, layout: parsedModel.program.layout).selected)
        let generated = try CheckedAdditionPrefixInitialModel.Machine.initialOutcomes()
        #expect(generated.states.isEmpty)
        #expect(generated.firstFailure == .integerOverflow(.addition,
            operands: [3, Int.max]))

        let rendered = try compiledFixture(CheckedAdditionPrefixInitialModel.self, in: "../../Sources/UpstreamParity/ValidationModels/CheckedAdditionPrefixInitialModel.swift").render().tlaBundle.root.tla
        let selectedRecordName = "__SwiftTLASelectedInitialFailureRecord"
        let selectedRecord = try #require(rendered.split(separator: "\n").first {
            $0.hasPrefix("\(selectedRecordName) == ")
        })
        #expect(selectedRecord.contains("site |-> 2"))
        #expect(selectedRecord.contains("kind |-> \"integerOverflow.addition\""))
        #expect(selectedRecord.contains("operands |-> <<"))
        let aggregateName = "__SwiftTLAAnyInitialEvaluationFailure"
        let aggregate = try #require(rendered.split(separator: "\n").first {
            $0.hasPrefix("\(aggregateName) == ")
        })
        let predicates = String(aggregate.dropFirst("\(aggregateName) == ".count))
            .components(separatedBy: " \\/ ").map { String($0.dropFirst().dropLast()) }
        guard predicates.count == 2 else { throw InvalidInitialFailureShape.unexpected }
        #expect(!rendered.contains("ASSUME ~\(aggregateName)"))
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: sourceCompilation))
        let requiresRecord = InitialIntFailureObservation.required(
            program.behavior, layout: program.layout).selected
        #expect(requiresRecord)
        let failures = rendered.split(separator: "\n").filter {
            $0.hasPrefix("__SwiftTLAInitialOverflowFailure2(")
        }
        let failure = try #require(failures.count == 1 ? failures[0] : nil)
        #expect(failure.contains("THEN (LET __SwiftTLAInitialValue1 =="))
        #expect(rendered.contains("__SwiftTLAInitialOverflowOperation2 == \"addition\""))

        let last = try #require(program.layout.variables.first { $0.declaration.name == "last" })
        #expect(generated.firstFailureInitializerOrdinal == last.id.ordinal)
        let compiledOutcome = try CompiledRuntime(program: program).initialOutcomes()
        #expect(compiledOutcome.firstFailureInitializerOrdinal == last.id.ordinal)
        #expect(compiledOutcome.firstFailure == generated.firstFailure)
    }

    @Test("Generated validation reports an initial overflow when no state exists")
    func checksFailureOnlyInitialOutcome() throws {
        let scenario = try #require(CheckedAdditionPrefixInitialModel.Machine.validationScenarios().first)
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
