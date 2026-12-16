import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Sequence domains and operations in plain Swift models")
struct StructSequenceInputTests {
    @Test("Sorted starts keep repeats, exclude reversals and fold from the right")
    func sortedStartsAndRightFold() throws {
        typealias Model = SortedSequenceInput
        let configuration = Model.Configuration(alphabet: [1, 3])
        let expected: Set<[Int]> = [[1, 1], [1, 3], [3, 3]]
        let starts = try Model.Machine.initialMachines(configuration: configuration)
        #expect(starts.count == expected.count)
        #expect(Set(starts.map { $0.state.row }) == expected)
        #expect(Array.allSorted(of: [3, 1, 3], counts: [2]) == expected)

        for var start in starts {
            let row = start.state.row
            try start.send(.fold)
            #expect(start.state.difference == row[0] - row[1])
            #expect(start.state.repeatedProduct == 4)
            #expect(try start.violatedInvariants(atLevel: 1).isEmpty)
        }

        let scenario = Model.Machine.ValidationScenario.run("Sorted", configuration: configuration, checking: [.Prefix])
        let source = try compiledFixture(Model.self, in: "StructSequenceInputFixtures.swift")
            .render(validation: scenario).tlaBundle.tla
        #expect(source.contains("FoldRight("))
        #expect(source.contains("SubSeq("))
    }

    @Test("A supplied start checks membership in Seq without bulk enumeration")
    func explicitSequenceInput() throws {
        typealias Model = UnboundedSequenceInput
        let configuration = Model.Configuration(alphabet: [1, 3])
        let row = [1, 3, 1, 3, 1]
        var machine = try Model.Machine.makeMachine(.init(row: row), configuration: configuration)
        try machine.send(.keep)
        #expect(machine.state.row == row)
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model.Machine.makeMachine(.init(row: [2]), configuration: configuration)
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try Model.Machine.initialMachines(configuration: configuration)
        }
        let source = try compiledFixture(Model.self, in: "StructSequenceInputFixtures.swift")
            .render(configuration: configuration).tlaBundle.tla
        #expect(source.contains("Seq(alphabet)"))
    }
}
