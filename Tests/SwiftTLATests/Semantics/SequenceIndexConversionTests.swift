import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
import Testing
@testable import SwiftTLACompiler
@testable import SwiftTLA

struct SequenceIndexConversionTests {
    @Test("typed conversions preserve ordinary arrays through generated transitions and checking")
    func generatedConversions() throws {
        var renderedModules: Set<String> = []
        var importedModules: Set<String> = []
        let scenarios = try SequenceIndexConversionMachine.Machine.validationScenarios()
        #expect(scenarios.count == 3)
        for scenario in scenarios {
            var machine = try #require(scenario.initialMachines().first)
            var expected = scenario.configuration.input
            let graph = try scenario.explore(maximumStates: 10)
            #expect(graph.safetyViolations.isEmpty)
            for _ in 0...expected.count {
                let zero: SequenceIndexConversionMachine.Offsets = machine.state.zero
                let one: [Int] = machine.state.one
                let empty: [Int] = machine.state.empty
                let members: [SequenceIndexConversionMachine.Element] = machine.state.members
                let rootMembers: [SequenceIndexConversionMachine.Element] = machine.state.rootMembers
                #expect(expected.indices.map { zero.element(at: $0) } == expected.map(Optional.some))
                #expect(zero.element(at: expected.count) == nil)
                #expect(one == expected)
                #expect(empty.isEmpty)
                #expect(members == [.second, .first, .second])
                #expect(rootMembers == members)
                let before = machine.snapshot
                try machine.send(.rotate)
                #expect(try #require(graph.transitions[before]).contains {
                    $0.action == .rotate && $0.target == machine.snapshot
                })
                expected = Array(expected.dropFirst()) + Array(expected.prefix(1))
            }
            let rendered = try compiledFixture(SequenceIndexConversionMachine.self, in: "SequenceIndexConversionFixtures.swift").render(validation: scenario)
            renderedModules.insert(rendered.tlaBundle.tla)
            #expect(Set(rendered.tlaBundle.imports.map(\.name)) == ["ZSequences", "ZeroBasedSequenceOperators"])
            let imported = try #require(rendered.tlaBundle.imports.first { $0.name == "ZSequences" }).tla
            let typed = try #require(rendered.tlaBundle.imports.first { $0.name == "ZeroBasedSequenceOperators" }).tla
            #expect(typed.contains("DOMAIN sequence"))
            #expect(rendered.tlaBundle.tla.contains("ZeroBasedSequenceOperators!rotation("))
            importedModules.insert(imported)
            #expect(imported.contains("ZSeqFromSeq("))
            #expect(imported.contains("SeqFromZSeq("))
            #expect(rendered.tlaBundle.tla.contains(
                "__SwiftTLAParameter0 == \(scenario.configuration.input.tlaValue)"))
        }
        #expect(renderedModules.count == scenarios.count)
        #expect(importedModules.count == 1)
    }

    @Test("authored sequence aliases keep repeated elements through rotation and unrelated writes")
    func authoredSequenceAliasSurvivesRotation() throws {
        var machine = try AuthoredSequenceStorageModel.Machine.makeMachine()
        let input: AuthoredSequenceStorageModel.Offsets = machine.state.zero
        #expect((0..<3).compactMap { input.element(at: $0) } == [3, 1, 3])
        try machine.send(.rotate)
        let rotated = machine.state.zero
        let oneBased = machine.state.one
        #expect((0..<3).compactMap { rotated.element(at: $0) } == [1, 3, 3])
        #expect(oneBased == [1, 3, 3])
        #expect(!machine.state.marked)
        try machine.send(.mark)
        #expect(machine.state.marked)
        #expect(machine.state.zero == rotated)
        #expect(machine.state.one == oneBased)
    }

    @Test("direct Swift rotation preserves repeated values, negative offsets and empty input")
    func typedRotationInSwift() {
        let source: ZeroBasedSequence<Int> = [0: 3, 1: 1, 2: 3]
        let negative = ZeroBasedSequenceOperators.rotation(of: source, leftBy: -1)
        let wrapped = ZeroBasedSequenceOperators.rotation(of: source, leftBy: 4)
        #expect((0..<3).map { negative.element(at: $0) } == [3, 3, 1])
        #expect((0..<3).map { wrapped.element(at: $0) } == [1, 3, 3])
        #expect(ZeroBasedSequenceOperators.rotation(of: ZeroBasedSequence<Int>(), leftBy: Int.max).count == 0)
    }

    @Test("generated rotation checks overflow before storing a replacement")
    func typedRotationRetainsCheckedOverflow() throws {
        var machine = try AuthoredSequenceStorageModel.Machine.makeMachine()
        try machine.send(.reverse)
        #expect((0..<3).map { machine.state.zero.element(at: $0) } == [3, 3, 1])
        let before = machine.snapshot
        // Indices 1 and 2 both overflow; which one is reached first follows the domain's hash order.
        let error = #expect(throws: NativeMachineEvaluationError.self) {
            try machine.send(.overflowingRotation)
        }
        #expect([1, 2].contains { error == .integerOverflow(.addition, operands: [$0, Int.max]) }, "\(String(describing: error))")
        #expect(machine.snapshot == before)
    }

    @Test("a preferred zero-based sequence alias preserves all legal starts")
    func preferredSequenceAliasPreservesAllLegalStarts() throws {
        typealias Model = AuthoredSequenceStorageModel
        let starts = try Model.Machine.initialMachines()
        #expect(starts.count == 2)
        #expect(Set(starts.map(\.state.marked)) == [false, true])
        for start in starts {
            let sequence: Model.Offsets = start.state.zero
            #expect((0..<3).map { sequence.element(at: $0) } == [3, 1, 3])
            #expect(sequence.element(at: 3) == nil)
        }

        let preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == Model.State.initial)
        var other = Model.State.initial
        other.marked = true
        let selected = try Model.Machine.makeMachine(other)
        #expect(selected.state == other)
    }

    @Test("a zero-based sequence field keeps its authored storage form")
    func zeroBasedSequenceFieldKeepsStorageForm() throws {
        let path = testSourceFile("SequenceIndexConversionFixtures.swift")
        let fixture = Parser.parse(source: try String(contentsOf: path, encoding: .utf8))
        let declaration = try #require(fixture.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseAndVerify(declaration)
        _ = try SwiftBackend.members(for: compilation)
        let layout = compilation.program.layout
        let storage = try compilation.api.variables.map { field in
            (field: field.swiftIdentifier, form: layout.variables[field.id.ordinal].authoredSwiftType,
             type: try #require(compilation.program.variableTypes[field.id]))
        }
        #expect(storage.first { $0.field == "zero" }?.form == .zeroBasedSequence(.int))
    }

    @Test("typed conversion expressions retain array shape at the formal boundary")
    func typedExpressionRoundTrip() throws {
        let consumer = TLASpec("TypedSequenceIndexConversion") {
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: 3))
        }
        let functions = try ModuleLinker.resolve(root: consumer).linkedOperators.recursiveFunctions
        for input in [[], [7], [3, 1, 3]] as [[Int]] {
            let zero: Expr<ZeroBasedSequence<Int>> = ZSequences.zeroBased(from: input.expr)
            let one: Expr<[Int]> = ZSequences.oneBased(from: zero)
            #expect(try compiledValue(one.stateExpr, recursiveFunctions: functions) == input.tlaValue)
        }
    }

    @Test("sequence index conversion preserves empty inputs, order, and element identity")
    func preservesValuesInBothDirections() throws {
        let consumer = TLASpec("SequenceIndexConversion") {
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: 0))
        }
        let functions = try ModuleLinker.resolve(root: consumer).linkedOperators.recursiveFunctions
        let inputs: [[TLAValue]] = [
            [], [.int(7)], [.int(3), .int(-1), .int(3)],
            [.bool(false), .bool(true)],
            [.string("node"), .string(""), .string("é")],
            [.constant("node"), .constant("other"), .constant("node")]
        ]
        for elements in inputs {
            let oneBased = StateExpr.value(.tuple(elements))
            let zeroBased = StateExpr.value(elements.isEmpty ? .tuple([]) : .function(
                Dictionary(uniqueKeysWithValues: elements.enumerated().map { (.int($0.offset), $0.element) })
            ))
            let convertedZero = StateExpr.recursiveCall("ZSeqFromSeq", [oneBased])
            let convertedOne = StateExpr.recursiveCall("SeqFromZSeq", [zeroBased])
            for equality in [
                StateExpr.equal(convertedZero, zeroBased),
                .equal(convertedOne, oneBased),
                .equal(.recursiveCall("SeqFromZSeq", [convertedZero]), oneBased),
                .equal(.recursiveCall("ZSeqFromSeq", [convertedOne]), zeroBased)
            ] {
                #expect(try compiledValue(equality, recursiveFunctions: functions) == .bool(true))
            }
            #expect(try compiledValue(.domain(convertedZero), recursiveFunctions: functions)
                == .set(Set(elements.indices.map { .int($0) })))
            #expect(try compiledValue(.domain(convertedOne), recursiveFunctions: functions)
                == .set(Set(elements.indices.map { .int($0 + 1) })))
        }
    }
}
