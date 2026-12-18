import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
import Testing
@testable import SwiftTLACompiler
@testable import SwiftTLA

struct SequenceIndexConversionTests {
    @Test("direct Swift rotation preserves repeated values, negative offsets and empty input")
    func typedRotationInSwift() {
        let source: ZeroBasedSequence<Int> = [0: 3, 1: 1, 2: 3]
        let negative = ZeroBasedSequenceOperators.rotation(of: source, leftBy: -1)
        let wrapped = ZeroBasedSequenceOperators.rotation(of: source, leftBy: 4)
        #expect((0..<3).map { negative.element(at: $0) } == [3, 3, 1])
        #expect((0..<3).map { wrapped.element(at: $0) } == [1, 3, 3])
        #expect(ZeroBasedSequenceOperators.rotation(of: ZeroBasedSequence<Int>(), leftBy: Int.max).count == 0)
    }

    @Test("authored sequence aliases keep repeated elements through rotation and unrelated writes")
    func authoredSequenceAliasSurvivesRotation() throws {
        var machine = try AuthoredSequenceStorageModel.Machine.makeMachine()
        let input: AuthoredSequenceStorageModel.Offsets = machine.state.zero
        #expect((0..<3).compactMap { input.element(at: $0) } == [3, 1, 3])
        try machine.send(.rotate)
        let rotated = machine.state.zero
        #expect((0..<3).compactMap { rotated.element(at: $0) } == [1, 3, 3])
        #expect(machine.state.one == [3, 1, 3])
        #expect(!machine.state.marked)
        try machine.send(.mark)
        #expect(machine.state.marked)
        #expect(machine.state.zero == rotated)
        #expect(machine.state.one == [3, 1, 3])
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
}
