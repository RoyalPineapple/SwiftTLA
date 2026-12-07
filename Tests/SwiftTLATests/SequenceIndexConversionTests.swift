import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLANativeCompiler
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
            #expect(rendered.tlaBundle.imports.map(\.name) == ["ZSequences"])
            let imported = try #require(rendered.tlaBundle.imports.first).tla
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

    @Test("the generated update checker distinguishes sequence carry from replacement")
    func distinguishesSequenceCarryFromReplacement() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("SequenceIndexConversionFixtures.swift")
        let fixture = Parser.parse(source: try String(contentsOf: path, encoding: .utf8))
        let declaration = try #require(fixture.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first)
        let compilation = try TLASpecVerifier.parseAndVerify(declaration)
        let emitted = try SwiftNativeCompiler.members(for: compilation)
        let machine = try #require(emitted.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let updates = try #require(machine.memberBlock.members.map(\.decl).first {
            $0.as(StructDeclSyntax.self)?.name.text == "_Updates"
        })
        let layout = compilation.program.layout
        let slots = nativeVariableSlots(layout)
        let fields = try compilation.api.variables.map { field in
            (label: field.argumentLabel, field: field.swiftIdentifier, slot: try #require(slots[field.id]))
        }
        let publicIDs = Set(compilation.api.variables.map(\.id))
        let hidden = try layout.variables.filter { !publicIDs.contains($0.id) }.map { try #require(slots[$0.id]) }
        let storage = try compilation.api.variables.map { field in
            (field: field.swiftIdentifier, form: layout.variables[field.id.ordinal].authoredCollectionStorage,
             type: try #require(compilation.program.variableTypes[field.id]))
        }
        try #require(storage.first { $0.field == "zero" }?.form == .zeroBasedSequence)
        try verifyGeneratedUpdateApplyOutput(updates, publicFields: fields, hiddenSlots: hidden, storage: storage)

        for (before, after) in [
            ("? state.state.zero :", "? (try .init(_validatingOffsets: state.state.zero._indexedValues)) :"),
            ("try .init(_validatingOffsets: $0)", "state.state.zero"),
        ] {
            try #require(updates.description.components(separatedBy: before).count == 2)
            let corrupted = Parser.parse(source: updates.description.replacingOccurrences(of: before, with: after))
            let changed = try #require(corrupted.statements.first?.item.as(DeclSyntax.self))
            do {
                try verifyGeneratedUpdateApplyOutput(
                    changed, publicFields: fields, hiddenSlots: hidden, storage: storage)
                Issue.record("The generated update checker accepted a corrupted sequence update")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "native._Updates.applying")
            }
        }
    }

    @Test("typed conversion expressions retain array shape at the formal boundary")
    func typedExpressionRoundTrip() throws {
        let consumer = TLASpec("TypedSequenceIndexConversion") {
            Import(ZSequences.module, configuring: ZSequences.boundedNaturalNumbers(through: 3))
        }
        let functions = try FormalModuleClosure.resolve(root: consumer).linkedOperators.recursiveFunctions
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
        let functions = try FormalModuleClosure.resolve(root: consumer).linkedOperators.recursiveFunctions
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
