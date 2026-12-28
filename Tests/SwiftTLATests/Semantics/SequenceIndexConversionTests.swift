import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLAMacros
import ModelRunSupport
import Testing
@testable import SwiftTLACompiler
@testable import SwiftTLA

struct SequenceIndexConversionTests {
    @Test("Zero-based length counts positions, including repeated elements")
    func typedLengthInSwift() {
        #expect(ZeroBasedSequenceOperators.length(of: ZeroBasedSequence<Int>()) == 0)
        #expect(ZeroBasedSequenceOperators.length(of: AuthoredSequenceStorageModel.initial.zero) == 3)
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

    @Test("a rotation by a negative shift wraps around the start")
    func typedRotationByNegativeShift() throws {
        var machine = try AuthoredSequenceStorageModel.Machine.makeMachine()
        try machine.send(.reverse)
        #expect((0..<3).map { machine.state.zero.element(at: $0) } == [3, 3, 1])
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
        #expect(preferred.state == Model.initial)
        var other = Model.initial
        other.marked = true
        let selected = try Model.Machine.makeMachine(other)
        #expect(selected.state == other)
    }

    @Test("a zero-based sequence field keeps its authored storage form")
    func zeroBasedSequenceFieldKeepsStorageForm() throws {
        let path = testSourceFile("SequenceIndexConversionFixtures.swift")
        let fixture = Parser.parse(source: try String(contentsOf: path, encoding: .utf8))
        let declaration = try #require(fixture.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let compilation = try ModelSourceCompiler.parseForExpansion(declaration).model
        _ = try SwiftBackend.members(for: compilation)
        let layout = compilation.program.layout
        let storage = try compilation.api.variables.map { field in
            (field: field.swiftIdentifier, form: layout.variables[field.id.ordinal].authoredSwiftType,
             type: try #require(compilation.program.variableTypes[field.id]))
        }
        #expect(storage.first { $0.field == "zero" }?.form == .zeroBasedSequence(.int))
    }
}

// An overflow in the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension SequenceIndexConversionTests {
    @Test("a rotation whose index sum overflows stops the process")
    func overflowingRotationStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try AuthoredSequenceStorageModel.Machine.makeMachine()
            guard machine.state.zero[1] != nil else { return }
            try atTrap { try machine.send(.overflowingRotation) }
        })
    }
}
#endif
